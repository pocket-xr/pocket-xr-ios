import PocketXRCore
import QuartzCore
import simd
import UIKit

/// The Space drawn with Core Animation: every window is a live UIKit view (a web page, the launcher, the Control
/// Center) given a 3D transform each frame from the head's pose, so web pages, video and typing stay live at the
/// display's rate. A live web page cannot be drawn from two eye positions, so when the glasses are in 3D (a
/// side-by-side display such as 3840x1080) each part of the picture is shown twice by its own replicator layer, the
/// right eye's copy moved sideways by that part's depth (18 Dec 2026, Mike's choice: per-window depth): every window
/// at its own distance, the pointer at its, the wallpaper far away. The back (wallpaper, Desktop's screen), each
/// window, and the front (dock, pointer, notices) are separate replicators, drawn in that order.
final class SpaceView: UIView {
    /// The glasses' vertical field of view; the phone's preview uses the same so it shows what the glasses would.
    var fovYDeg = GlassesOptics.auraFovYDeg
    /// Steady mode: one wide picture across the whole display (Ultrawide's 3840 x 1080 is one canvas, not two eyes;
    /// learnt on the Mac, 16 Nov 2026).
    var steady = false {
        didSet {
            // Leaving Steady mode, the glasses stay in Ultrawide for a few seconds (about 4 s on Mike's iPhone + Aura,
            // 18 Dec 2026): its 3840 x 1080 canvas is one picture, not two eyes, so one picture is kept until the
            // display changes size.
            if oldValue, !steady { leftSteadyAtWidth = bounds.width }
            if steady { leftSteadyAtWidth = nil }
            setNeedsLayout()
        }
    }
    private var leftSteadyAtWidth: CGFloat?

    /// Desktop mode (17 Dec 2026): the windows drawn flat, as a computer's desktop, one picture, the head held
    /// still. A window's degrees become points by one scale (FlatDesktop).
    var flat = false {
        didSet { setNeedsLayout() }
    }

    /// Drawn flat: Desktop mode, or Steady mode's canvas, which the glasses hold as one flat screen.
    var drawsFlat: Bool { steady || (flat && !pinned) }

    /// Desktop mode pinned in the room by head tracking: drawn in 3D like the Space, the windows round you as a curved
    /// desktop, and the dock a plane at the desktop's foot. Set by the controller each frame.
    var pinned = false

    /// The desktop's own flat geometry (Desktop or Steady mode), pinned or not: sizes, tiling and the dock's places.
    private var desktopGeometry: Bool { flat || steady }

    /// The dock along the bottom: always in Desktop mode, in the Space when asked for.
    let dock = DockView()

    /// Desktop mode pinned in the room: the desktop's own screen behind its windows, so it reads as one large curved
    /// monitor and not the Space (Mike, build 18: pinned, Desktop mode looked like the Space and seemed not to start).
    private let desktopPanel = UIView()

    /// The pinned desktop's half width, degrees (ultrawide, wider than the view); nil out of Desktop mode.
    var desktopHalfXDeg: Double?
    /// The pinned desktop's half height, degrees (a little shorter than the view, so its screen shows top and bottom).
    var desktopHalfYDeg: Double?

    /// Pinned, the dock's plane is turned up so its bar sits at the foot of the desktop's screen, not the view's.
    private var dockPitchDeg: Double {
        guard flat, pinned, let y = desktopHalfYDeg else { return 0 }
        return max(halfFovDeg.1 - y, 0)
    }

    /// [v] turned about the x axis by [deg] (up positive, as a pitch).
    private static func pitched(_ v: SIMD3<Double>, _ deg: Double) -> SIMD3<Double> {
        let a = deg * .pi / 180
        return SIMD3(v.x, v.y * cos(a) - v.z * sin(a), v.y * sin(a) + v.z * cos(a))
    }

    /// Where a dragged window will snap (Desktop mode), desktop degrees; nil hides the preview.
    var snapRect: FlatDesktop.Rect?
    private let snapPreview = UIView()

    /// The pinned desktop's screen is drawn as upright strips round the head, so an ultrawide one curves round it.
    private var panelStrips = [UIView]()

    /// Draws side by side whatever the view's shape (the self-test).
    var forceSideBySide = false {
        didSet { setNeedsLayout() }
    }

    /// One eye's back: the wallpaper and Desktop's screen. Half the view in side by side, else all of it.
    private let eye = UIView()
    /// One eye's front: the dock, the pointer, notices and the snap preview, over the windows.
    private let front = UIView()
    private lazy var backStereo = StereoView(clip: eye)
    private lazy var frontStereo = StereoView(clip: front)
    /// The windows, each in its own StereoView, back to front.
    private let windowGroup = UIView()
    private var slots = [UUID: StereoView]()

    /// Eye separation (metres) and the distance drawn with no difference between the eyes (the glasses' own focus).
    static let ipdM = 0.063
    static var zeroParallaxM: Double { SpaceLayout.defaultDistance }

    /// How far the right eye's copy of something [distance] metres away moves sideways, points (negative is left,
    /// so nearer than the focus distance reads nearer). Zero out of side by side.
    func disparity(distance: Double) -> CGFloat {
        guard sideBySide else { return 0 }
        let (hx, _) = halfFovDeg
        let f = Double(eye.bounds.width) / 2 / tan(hx * .pi / 180)
        let inv = distance.isFinite && distance > 0.05 ? 1 / distance : 0
        return CGFloat(-Self.ipdM * f * (inv - 1 / Self.zeroParallaxM))
    }

    /// Side by side now: the view is at least 3.2 times as wide as tall (the Android rule), or forced.
    private(set) var sideBySide = false

    private var link: CADisplayLink?
    private let pointerLayer = CALayer()
    private let pointerRing = CALayer()
    private var hosts = [UUID: WindowHost]()
    private var order = [UUID]()
    /// One line notices in the middle of the view (Android's GlassesNotice), kept inside the view on glasses with a
    /// smaller one (Android 1.6.35).
    private let noticeLabel = PaddedLabel()
    private var noticeTimer: Timer?
    /// What is behind the windows (Android 1.6.37), drawn first.
    private let wallpaper = WallpaperLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        isUserInteractionEnabled = false
        eye.clipsToBounds = true
        eye.backgroundColor = .black
        eye.isUserInteractionEnabled = false
        front.clipsToBounds = true
        front.backgroundColor = .clear
        front.isUserInteractionEnabled = false
        windowGroup.isUserInteractionEnabled = false
        addSubview(backStereo)
        addSubview(windowGroup)
        addSubview(frontStereo)
        pointerRing.bounds = CGRect(x: 0, y: 0, width: 22, height: 22)
        pointerRing.cornerRadius = 11
        pointerRing.borderWidth = 2
        pointerRing.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        pointerRing.shadowColor = UIColor(red: 0.35, green: 0.58, blue: 1, alpha: 1).cgColor
        pointerRing.shadowOpacity = 0.9
        pointerRing.shadowRadius = 6
        pointerRing.shadowOffset = .zero
        pointerLayer.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
        pointerLayer.cornerRadius = 4
        pointerLayer.backgroundColor = UIColor.white.cgColor
        eye.layer.insertSublayer(wallpaper, at: 0)
        front.layer.addSublayer(pointerRing)
        front.layer.addSublayer(pointerLayer)
        pointerRing.zPosition = 1000
        pointerLayer.zPosition = 1001
        noticeLabel.numberOfLines = 0
        noticeLabel.textAlignment = .center
        noticeLabel.textColor = .white
        noticeLabel.font = .systemFont(ofSize: 26, weight: .semibold)
        noticeLabel.backgroundColor = UIColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 0.92)
        noticeLabel.layer.cornerRadius = 18
        noticeLabel.layer.masksToBounds = true
        noticeLabel.layer.zPosition = 2000
        noticeLabel.isHidden = true
        front.addSubview(noticeLabel)
        dock.layer.zPosition = 900
        dock.isHidden = true
        front.addSubview(dock)
        wallpaper.zPosition = -100
        desktopPanel.layer.zPosition = -50
        desktopPanel.isHidden = true
        desktopPanel.isUserInteractionEnabled = false
        // The panel itself holds only the strips (placePanel) and draws nothing.
        eye.addSubview(desktopPanel)
        snapPreview.backgroundColor = UIColor(red: 0.45, green: 0.65, blue: 1, alpha: 0.28)
        snapPreview.layer.borderColor = UIColor(red: 0.6, green: 0.78, blue: 1, alpha: 0.9).cgColor
        snapPreview.layer.borderWidth = 3
        snapPreview.layer.cornerRadius = 18
        snapPreview.layer.zPosition = 850
        snapPreview.isHidden = true
        snapPreview.isUserInteractionEnabled = false
        front.addSubview(snapPreview)
    }

    /// Shows [text] in the middle of the view for [seconds].
    func notice(_ text: String, seconds: Double = 4) {
        noticeLabel.text = text
        noticeLabel.isHidden = false
        layoutNotice()
        front.bringSubviewToFront(noticeLabel)
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.noticeLabel.isHidden = true }
        }
        AppLog.line("space: notice: \(text)")
    }

    private func layoutNotice() {
        let b = eye.bounds
        let maxW = min(b.width * 0.7, 900)
        let fit = noticeLabel.sizeThatFits(CGSize(width: maxW, height: b.height * 0.5))
        noticeLabel.bounds = CGRect(x: 0, y: 0, width: min(maxW, fit.width), height: min(b.height * 0.5, fit.height))
        // A little below the middle, never past the view's middle 60 % (Android 1.6.35).
        noticeLabel.center = CGPoint(x: b.midX, y: b.midY + b.height * 0.12)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let w = leftSteadyAtWidth, w != bounds.width { leftSteadyAtWidth = nil }
        let sbs = !steady && !flat && (forceSideBySide || (leftSteadyAtWidth == nil && GlassesOptics.isSideBySide(width: Int(bounds.width), height: Int(bounds.height))))
        if sbs != sideBySide { AppLog.line("space: \(sbs ? "side by side" : "one picture") at \(Int(bounds.width))x\(Int(bounds.height))") }
        sideBySide = sbs
        let eyeRect = sbs ? CGRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height) : bounds
        backStereo.place(in: bounds, eye: eyeRect, sbs: sbs)
        frontStereo.place(in: bounds, eye: eyeRect, sbs: sbs)
        windowGroup.frame = bounds
        for (_, v) in slots { v.place(in: bounds, eye: eyeRect, sbs: sbs) }
        // The wallpaper is far away.
        backStereo.disparity = disparity(distance: .infinity)
        wallpaper.frame = eye.bounds
        // Bounds and centre, not frame: the dock may carry a 3D transform (Desktop mode pinned in the room).
        dock.bounds = CGRect(origin: .zero, size: eye.bounds.size)
        dock.center = CGPoint(x: eye.bounds.midX, y: eye.bounds.midY)
        desktopPanel.bounds = CGRect(origin: .zero, size: CGSize(width: eye.bounds.width * 1.04, height: eye.bounds.height * 1.06))
        desktopPanel.center = dock.center
        wallpaper.contentsScale = window?.screen.scale ?? 1
        if !noticeLabel.isHidden { layoutNotice() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        guard let w = window else { return }
        // 18 Dec 2026, Mike's iPhone + Aura: the Space jittered with head tracking, on and off. A plain CADisplayLink
        // keeps time with the phone's own screen (ProMotion, which slows down when the phone is left alone), not with
        // the glasses' 60 Hz. On the glasses the link is the glasses' screen's own, so each frame lands on theirs.
        let onExternal = w.screen != UIScreen.main
        let l: CADisplayLink = onExternal
            ? (w.screen.displayLink(withTarget: self, selector: #selector(step(_:))) ?? CADisplayLink(target: self, selector: #selector(step(_:))))
            : CADisplayLink(target: self, selector: #selector(step(_:)))
        if !onExternal { l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120) }
        AppLog.line("space: drawing in step with \(onExternal ? "the glasses' screen, \(w.screen.maximumFramesPerSecond) Hz" : "the phone's screen")")
        l.add(to: .main, forMode: .common)
        link = l
    }

    /// The window views, kept in step with the controller's windows.
    func sync(hosts all: [UUID: WindowHost]) {
        for (id, h) in hosts where all[id] == nil {
            h.removeFromSuperview()
            slots[id]?.removeFromSuperview()
            slots[id] = nil
        }
        for (id, h) in all {
            let slot: StereoView
            if let v = slots[id] {
                slot = v
            } else {
                slot = StereoView(clip: UIView())
                slot.clip.clipsToBounds = true
                slot.clip.isUserInteractionEnabled = false
                slots[id] = slot
                windowGroup.insertSubview(slot, at: 0)
                slot.place(in: bounds, eye: eye.frame, sbs: sideBySide)
            }
            if h.superview !== slot.clip {
                h.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                slot.clip.addSubview(h)
            }
            hosts[id] = h
        }
        hosts = all
    }

    fileprivate var eyeBounds: CGRect { eye.bounds }
    fileprivate var wallpaperLayer: WallpaperLayer { wallpaper }
    fileprivate func host(_ id: UUID) -> WindowHost? { hosts[id] }

    /// Puts the window views in drawing order, back to front, when it changed.
    fileprivate func reorder(_ ids: [UUID]) {
        guard ids != order else { return }
        for id in ids { if let v = slots[id] { windowGroup.bringSubviewToFront(v) } }
        order = ids
    }

    fileprivate func setPointer(_ pt: CGPoint, visible: Bool, hovering: Bool) {
        pointerLayer.isHidden = !visible
        pointerRing.isHidden = !visible
        guard visible else { return }
        pointerLayer.position = pt
        pointerRing.position = pt
        pointerRing.opacity = hovering ? 1 : 0.55
    }

    @objc private func step(_ l: CADisplayLink) {
        let c = SpaceController.shared
        c.tick(now: l.timestamp, period: max(l.targetTimestamp - l.timestamp, 1.0 / 240), view: self)
        draw(head: c.head, windows: c.space.windows, focused: c.space.focused, pointer: c.pointer.aim,
             pointerDistance: c.pointerDistance, hovering: c.hover != nil)
    }

    /// Desktop mode: points per degree, so the view is the glasses' field of view tall.
    var pointsPerDeg: Double { Double(max(eye.bounds.height, 1)) / max(fovYDeg, 1) }

    /// The dock's room at the bottom of the view, degrees (Desktop mode keeps windows above it).
    var dockReserveDeg: Double { Double(DockView.reserve(viewHeight: eye.bounds.height)) / pointsPerDeg }

    /// Where the pointer at [aim] is on one eye's picture, points, or nil when it is behind the head.
    func screenPoint(_ aim: SpaceAim, head: Quat) -> CGPoint? {
        let centre = CGPoint(x: eye.bounds.midX, y: eye.bounds.midY)
        if desktopGeometry {
            let k = pointsPerDeg
            let p = FlatDesktop.point(aim)
            return CGPoint(x: centre.x + CGFloat(p.x * k), y: centre.y + CGFloat(p.y * k))
        }
        let pv = projection() * SpaceMath.view(head: head, eyeX: 0)
        let d = aim.direction
        let q = pv * SIMD4<Float>(Float(d.x), Float(d.y), Float(d.z), 1)
        guard q.w > 0.05 else { return nil }
        return CGPoint(x: centre.x + CGFloat(q.x / q.w), y: centre.y + CGFloat(q.y / q.w))
    }

    /// The dock item under the pointer, or nil (also nil when the dock is hidden).
    func dockIndex(_ aim: SpaceAim, head: Quat) -> Int? {
        guard !dock.isHidden, let p = dockPoint(aim, head: head) else { return nil }
        return dock.index(at: p)
    }

    /// Where [aim] meets the dock, in the dock's own points. Desktop mode pinned in the room draws the dock as a flat
    /// plane ahead (placeDock), where a turn of the head moves the pointer by the tangent of the angle, not the angle:
    /// 18 Dec 2026, Mike (build 19) saw a dock button light up with the pointer beside it, off by about 40 points
    /// towards the ends of a 1920 wide dock.
    private func dockPoint(_ aim: SpaceAim, head: Quat) -> CGPoint? {
        guard flat, pinned else { return screenPoint(aim, head: head) }
        let d = Self.pitched(aim.direction, -dockPitchDeg)
        guard -d.z > 0.05 else { return nil }
        let s = dockMetresPerPoint
        let t = SpaceLayout.defaultDistance / -d.z
        return CGPoint(x: eye.bounds.midX + CGFloat(d.x * t / s), y: eye.bounds.midY - CGFloat(d.y * t / s))
    }

    /// The pinned dock's plane: metres per point (the same plane as placeDock's).
    private var dockMetresPerPoint: Double {
        let (hx, _) = halfFovDeg
        let w = 2 * SpaceLayout.defaultDistance * tan(hx * .pi / 180)
        return w / Double(max(eye.bounds.width, 1))
    }

    /// The pointer is on the dock's bar (so not on a window under it).
    func onDock(_ aim: SpaceAim, head: Quat) -> Bool {
        guard !dock.isHidden, let p = dockPoint(aim, head: head) else { return false }
        return dock.covers(p)
    }

    /// The aim at the middle of dock item [i] (Desktop mode; the self-test).
    func aimAtDock(_ i: Int) -> SpaceAim? {
        guard desktopGeometry, let c = dock.centre(of: i) else { return nil }
        if flat, pinned {
            let m = dockMetresPerPoint
            return SpaceAim.of(Self.pitched(SIMD3(Double(c.x - eye.bounds.midX) * m, -Double(c.y - eye.bounds.midY) * m, -SpaceLayout.defaultDistance), dockPitchDeg))
        }
        let k = pointsPerDeg
        return FlatDesktop.aim(x: Double(c.x - eye.bounds.midX) / k, y: Double(c.y - eye.bounds.midY) / k)
    }

    /// The view's half field of view, degrees: (horizontal, vertical). In Desktop mode the half sizes on the flat
    /// desktop.
    var halfFovDeg: (Double, Double) {
        let b = eye.bounds
        if desktopGeometry {
            let k = pointsPerDeg
            return (Double(b.width) / 2 / k, Double(b.height) / 2 / k)
        }
        let aspect = Double(max(b.width, 1) / max(b.height, 1))
        let halfY = fovYDeg / 2
        let halfX = atan(tan(halfY * .pi / 180) * aspect) * 180 / .pi
        return (halfX, halfY)
    }

    private func projection() -> simd_float4x4 {
        let bounds = eye.bounds
        let aspect = Double(max(bounds.width, 1) / max(bounds.height, 1))
        let p = SpaceMath.perspective(fovYDeg: fovYDeg, aspect: aspect)
        // Clip space to this view's points, measured from its middle, y down. Depth is kept but shrunk (painter's
        // order does the layering): a zero would make the matrix singular, and WebKit inverts its view's transform
        // (a NaN scroll offset and a crash, seen in the Simulator on 22 Nov 2026).
        let s = simd_float4x4(diagonal: SIMD4(Float(bounds.width / 2), Float(-bounds.height / 2), 0.001, 1))
        return s * p
    }

    private func draw(head: Quat, windows: [SpaceWindow], focused: UUID?, pointer: SpaceAim, pointerDistance: Double, hovering: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let c = SpaceController.shared
        dock.isHidden = !c.dockShown
        if !dock.isHidden { dock.show(c.dockTiles(), hovered: c.dockHover) }
        if drawsFlat {
            drawFlat(windows: windows, focused: focused, pointer: pointer, hovering: hovering)
            CATransaction.commit()
            return
        }
        let pv = projection() * SpaceMath.view(head: head, eyeX: 0)
        let centre = CGPoint(x: eye.bounds.midX, y: eye.bounds.midY)
        let forward = head.rotate(SIMD3(0, 0, -1))
        placeDock(pv: pv, forward: forward)
        // Farthest first, so nearer windows draw over them.
        let sorted = windows.sorted { $0.distance > $1.distance }
        let ids = sorted.map { $0.id }
        if ids != order {
            for id in ids { if let v = slots[id] { windowGroup.bringSubviewToFront(v) } }
            order = ids
        }
        let faded = SpaceController.shared.space.faded
        for w in sorted {
            guard let h = hosts[w.id] else { continue }
            h.isActiveWindow = w.id == focused
            // Android 1.6.53: a window nearer than the open launcher fades out. Immersive fades the others itself.
            let immersive = SpaceController.shared.immersive.active
            let alpha: Float = faded.contains(w.id) ? 0 : (immersive ? SpaceController.shared.immersiveAlpha(w.id) : 1)
            if immersive {
                if h.layer.opacity != alpha { h.layer.opacity = alpha }
            } else if h.layer.opacity != alpha {
                CATransaction.begin()
                CATransaction.setDisableActions(false)
                CATransaction.setAnimationDuration(0.25)
                h.layer.opacity = alpha
                CATransaction.commit()
            }
            let p = w.placement
            // Behind the head or nearly so: hidden (Core Animation cannot clip a layer crossing the eye).
            let mid = PanelCurve.point(p, x: 0, y: 0)
            let len = (mid.x * mid.x + mid.y * mid.y + mid.z * mid.z).squareRoot()
            let cosAngle = (mid.x * forward.x + mid.y * forward.y + mid.z * forward.z) / max(len, 1e-9)
            var visible = cosAngle > 0.2
            let size = h.bounds.size
            // The layer's own points (from its middle, y down) to the unit quad, then into the Space.
            let local = simd_float4x4(diagonal: SIMD4(Float(1 / max(size.width, 1)), Float(-1 / max(size.height, 1)), 1, 1))
            let m = pv * p.modelMatrix * local
            if visible {
                for corner in [SIMD4<Float>(-0.5, -0.5, 0, 1), SIMD4<Float>(0.5, -0.5, 0, 1), SIMD4<Float>(-0.5, 0.5, 0, 1), SIMD4<Float>(0.5, 0.5, 0, 1)] {
                    let q = pv * p.modelMatrix * corner
                    if q.w < 0.05 { visible = false }
                }
            }
            h.isHidden = !visible
            guard visible else { continue }
            slots[w.id]?.disparity = disparity(distance: w.distance)
            h.center = centre
            h.layer.transform = CATransform3D(
                m11: CGFloat(m.columns.0.x), m12: CGFloat(m.columns.0.y), m13: CGFloat(m.columns.0.z), m14: CGFloat(m.columns.0.w),
                m21: CGFloat(m.columns.1.x), m22: CGFloat(m.columns.1.y), m23: CGFloat(m.columns.1.z), m24: CGFloat(m.columns.1.w),
                m31: CGFloat(m.columns.2.x), m32: CGFloat(m.columns.2.y), m33: CGFloat(m.columns.2.z), m34: CGFloat(m.columns.2.w),
                m41: CGFloat(m.columns.3.x), m42: CGFloat(m.columns.3.y), m43: CGFloat(m.columns.3.z), m44: CGFloat(m.columns.3.w))
        }
        // The wallpaper: only the head's turn against the level room moves it (Android 1.6.41).
        wallpaper.render(fovYDeg: fovYDeg, turn: SpaceController.shared.wallpaperHead)
        // The pointer, on the window it is over or at the default distance.
        let dir = pointer.direction * pointerDistance
        let q = pv * SIMD4<Float>(Float(dir.x), Float(dir.y), Float(dir.z), 1)
        let pointerVisible = q.w > 0.05
        frontStereo.disparity = disparity(distance: pointerDistance)
        pointerLayer.isHidden = !pointerVisible
        pointerRing.isHidden = !pointerVisible
        if pointerVisible {
            let pt = CGPoint(x: centre.x + CGFloat(q.x / q.w), y: centre.y + CGFloat(q.y / q.w))
            pointerLayer.position = pt
            pointerRing.position = pt
            pointerRing.opacity = hovering ? 1 : 0.55
        }
        CATransaction.commit()
    }
}

extension SpaceView {
    /// The dock: flat in the view, or, with Desktop mode pinned in the room, a plane the desktop's size straight ahead
    /// (yaw 0) so its bar stays at the desktop's foot in the room. Its tiles keep their places on that plane, which are
    /// the desktop's own degrees, so the pointer finds them as on the flat desktop.
    fileprivate func placeDock(pv: simd_float4x4, forward: SIMD3<Double>) {
        let pinnedDesktop = flat && pinned
        // Turned well away from the desktop: hidden (Core Animation cannot clip a layer crossing the eye).
        let facing = -forward.z > 0.35
        desktopPanel.isHidden = !(pinnedDesktop && facing)
        guard pinnedDesktop, !dock.isHidden else {
            if !CATransform3DIsIdentity(dock.layer.transform) { dock.layer.transform = CATransform3DIdentity }
            snapPreview.isHidden = true
            return
        }
        guard facing else { dock.isHidden = true; snapPreview.isHidden = true; return }
        let b = eyeBounds
        let (hx, _) = halfFovDeg
        let aspect = Double(b.width / max(b.height, 1))
        dock.layer.transform = plane(pv, pitchDeg: dockPitchDeg, widthDeg: 2 * hx, aspect: aspect, distance: SpaceLayout.defaultDistance, size: b.size)
        placePanel(pv: pv, forward: forward)
        placeSnapPreview(pv: pv, forward: forward)
    }

    /// The desktop's screen a little behind the windows and a little larger, curved round the head: an upright strip
    /// every few degrees, each facing the head. Strips turned well away are hidden (Core Animation cannot clip a
    /// layer crossing the eye).
    private func placePanel(pv: simd_float4x4, forward: SIMD3<Double>) {
        let (vx, hy) = halfFovDeg
        let halfX = (desktopHalfXDeg ?? vx) + FlatDesktop.gapDeg * 2
        // 18 Dec 2026, Mike's video (build 21): the screen was as tall as the view, so it read as a dark wall with a bent
        // top, not a screen. It is now the desktop's height plus a margin, with a light rim along its top and bottom.
        let halfY = (desktopHalfYDeg ?? hy) + FlatDesktop.gapDeg * 1.5
        let distance = SpaceLayout.defaultDistance * 1.12
        let count = max(Int((2 * halfX / 6).rounded(.up)), 1)
        let stripDeg = 2 * halfX / Double(count)
        if panelStrips.count != count {
            for v in panelStrips { v.removeFromSuperview() }
            panelStrips = (0..<count).map { i in
                let v = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
                v.backgroundColor = UIColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 0.9)
                v.isUserInteractionEnabled = false
                for y in [0.0, 99.0] {
                    let rim = CALayer()
                    rim.frame = CGRect(x: 0, y: y, width: 100, height: 1)
                    rim.backgroundColor = UIColor(white: 1, alpha: 0.3).cgColor
                    v.layer.addSublayer(rim)
                }
                if i == 0 || i == count - 1 {
                    v.layer.cornerRadius = 6
                    v.layer.maskedCorners = i == 0 ? [.layerMinXMinYCorner, .layerMinXMaxYCorner] : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
                }
                desktopPanel.addSubview(v)
                return v
            }
        }
        let size = CGSize(width: 100, height: 100)
        let hm = 2 * distance * tan(halfY * .pi / 180)
        // A hair wider than its share, so no seam shows between strips.
        let wDeg = stripDeg * 1.02
        let wm = 2 * distance * tan(wDeg * .pi / 360)
        for (i, v) in panelStrips.enumerated() {
            let yaw = halfX - stripDeg * (Double(i) + 0.5)
            let d = SpaceAim(yawDeg: yaw, pitchDeg: 0).direction
            let dot = d.x * forward.x + d.y * forward.y + d.z * forward.z
            v.isHidden = dot < 0.35
            guard !v.isHidden else { continue }
            v.bounds = CGRect(origin: .zero, size: size)
            v.center = CGPoint(x: desktopPanel.bounds.midX, y: desktopPanel.bounds.midY)
            v.layer.transform = plane(pv, yawDeg: yaw, widthDeg: wDeg, aspect: wm / hm, distance: distance, size: size)
        }
    }

    /// Where a dragged window will snap, drawn on the desktop (Desktop mode pinned in the room).
    private func placeSnapPreview(pv: simd_float4x4, forward: SIMD3<Double>) {
        guard let r = snapRect else { snapPreview.isHidden = true; return }
        let d = SpaceAim(yawDeg: -r.midX, pitchDeg: -r.midY).direction
        let dot = d.x * forward.x + d.y * forward.y + d.z * forward.z
        guard dot > 0.35 else { snapPreview.isHidden = true; return }
        let distance = SpaceLayout.defaultDistance * 1.05
        let wm = 2 * distance * tan(r.width * .pi / 360)
        let hm = 2 * distance * tan(r.height * .pi / 360)
        let size = CGSize(width: 600, height: max(600 * hm / max(wm, 1e-6), 1))
        snapPreview.bounds = CGRect(origin: .zero, size: size)
        snapPreview.center = CGPoint(x: eye.bounds.midX, y: eye.bounds.midY)
        snapPreview.layer.transform = plane(pv, yawDeg: -r.midX, pitchDeg: -r.midY, widthDeg: r.width, aspect: wm / max(hm, 1e-6),
                                            distance: distance, size: size)
        snapPreview.isHidden = false
    }

    /// The transform that draws a layer of [size] points as a flat plane facing the head at [yawDeg], [pitchDeg],
    /// [widthDeg] wide.
    fileprivate func plane(_ pv: simd_float4x4, yawDeg: Double = 0, pitchDeg: Double = 0, widthDeg: Double, aspect: Double,
                           distance: Double, size: CGSize) -> CATransform3D {
        let p = PanelPlacement(yawDeg: yawDeg, pitchDeg: pitchDeg, widthDeg: widthDeg, aspect: aspect, distance: distance)
        let local = simd_float4x4(diagonal: SIMD4(Float(1 / max(size.width, 1)), Float(-1 / max(size.height, 1)), 1, 1))
        let m = pv * p.modelMatrix * local
        return CATransform3D(
            m11: CGFloat(m.columns.0.x), m12: CGFloat(m.columns.0.y), m13: CGFloat(m.columns.0.z), m14: CGFloat(m.columns.0.w),
            m21: CGFloat(m.columns.1.x), m22: CGFloat(m.columns.1.y), m23: CGFloat(m.columns.1.z), m24: CGFloat(m.columns.1.w),
            m31: CGFloat(m.columns.2.x), m32: CGFloat(m.columns.2.y), m33: CGFloat(m.columns.2.z), m34: CGFloat(m.columns.2.w),
            m41: CGFloat(m.columns.3.x), m42: CGFloat(m.columns.3.y), m43: CGFloat(m.columns.3.z), m44: CGFloat(m.columns.3.w))
    }

    /// Desktop mode: every window a flat rectangle, scaled and moved, the focused one on top.
    fileprivate func drawFlat(windows: [SpaceWindow], focused: UUID?, pointer: SpaceAim, hovering: Bool) {
        let k = pointsPerDeg
        let b = eyeBounds
        let c = SpaceController.shared
        if !CATransform3DIsIdentity(dock.layer.transform) { dock.layer.transform = CATransform3DIdentity }
        desktopPanel.isHidden = true
        let centre = CGPoint(x: b.midX, y: b.midY)
        if let r = snapRect {
            snapPreview.layer.transform = CATransform3DIdentity
            snapPreview.frame = CGRect(x: centre.x + CGFloat(r.x0 * k), y: centre.y + CGFloat(r.y0 * k),
                                       width: CGFloat(r.width * k), height: CGFloat(r.height * k))
            snapPreview.isHidden = false
        } else {
            snapPreview.isHidden = true
        }
        let ids = FlatDesktop.order(windows, focused: focused)
        reorder(ids)
        let faded = c.space.faded
        let immersive = c.immersive.active
        for w in windows {
            guard let h = host(w.id) else { continue }
            h.isActiveWindow = w.id == focused
            let alpha: Float = faded.contains(w.id) ? 0 : (immersive ? c.immersiveAlpha(w.id) : 1)
            if h.layer.opacity != alpha { h.layer.opacity = alpha }
            let r = FlatDesktop.rect(w)
            let frame = CGRect(x: centre.x + CGFloat(r.x0 * k), y: centre.y + CGFloat(r.y0 * k),
                               width: CGFloat(r.width * k), height: CGFloat(r.height * k))
            let size = h.bounds.size
            let visible = frame.intersects(b) && size.width > 0
            h.isHidden = !visible
            guard visible else { continue }
            h.center = centre
            let scale = frame.width / max(size.width, 1)
            h.layer.transform = CATransform3DScale(CATransform3DMakeTranslation(frame.midX - centre.x, frame.midY - centre.y, 0), scale, scale, 1)
        }
        wallpaperLayer.render(fovYDeg: fovYDeg, turn: .identity)
        let p = FlatDesktop.point(pointer)
        let pt = CGPoint(x: centre.x + CGFloat(p.x * k), y: centre.y + CGFloat(p.y * k))
        setPointer(pt, visible: true, hovering: hovering)
    }
}

/// A label with room round its text, for notices.
final class PaddedLabel: UILabel {
    var inset = UIEdgeInsets(top: 16, left: 26, bottom: 16, right: 26)

    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: inset)) }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let inner = super.sizeThatFits(CGSize(width: size.width - inset.left - inset.right, height: size.height))
        return CGSize(width: inner.width + inset.left + inset.right, height: inner.height + inset.top + inset.bottom)
    }
}

/// One part of the picture shown once, or in side by side twice: [clip] holds one eye's picture of it, and the right
/// eye's copy is moved half the view across plus [disparity] (its depth).
final class StereoView: UIView {
    override class var layerClass: AnyClass { CAReplicatorLayer.self }
    let clip: UIView
    private var eyeWidth: CGFloat = 0
    private var sbs = false

    init(clip: UIView) {
        self.clip = clip
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        addSubview(clip)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var applied: CGFloat = .nan
    var disparity: CGFloat = 0 {
        didSet { if !(abs(disparity - applied) <= 0.25) { apply() } }
    }

    func place(in bounds: CGRect, eye: CGRect, sbs: Bool) {
        frame = bounds
        clip.frame = eye
        eyeWidth = eye.width
        self.sbs = sbs
        apply()
    }

    private func apply() {
        guard let r = layer as? CAReplicatorLayer else { return }
        applied = disparity
        r.instanceCount = sbs ? 2 : 1
        r.instanceTransform = CATransform3DMakeTranslation(eyeWidth + (sbs ? disparity : 0), 0, 0)
    }
}
