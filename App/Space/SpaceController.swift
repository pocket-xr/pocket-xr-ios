import Combine
import PocketXRCore
import UIKit
import WebKit

/// A saved layout: the windows as they were, reopened exactly (Android's window presets).
struct SavedLayout: Codable, Equatable {
    var name: String
    var space: SpaceWindows
}

/// The Space: its windows, the pointer, the head's pose, and every input from the phone, a mouse or a keyboard.
@MainActor
final class SpaceController: ObservableObject {
    static let shared = SpaceController()

    enum Mode: String {
        case none, move, resize, depth, moveAll
        /// A window picked up by its Move pill (Android's held window): a finger carries it, two fingers up or down
        /// push it away or pull it closer, a pinch resizes it, a tap drops it.
        case hold
    }

    @Published private(set) var space = SpaceWindows()
    @Published private(set) var presets = [SavedLayout]()
    @Published private(set) var mode = Mode.none
    @Published var spatialMouse = false
    /// The phone's keyboard is up (the Keyboard button). Clicking into a web field never raises it by itself.
    @Published var keyboardOn = false
    /// Readability: larger text on 1080p glasses. Web pages are zoomed by 4/3 and PC screens stream at 3/4 of the
    /// pixels each way, so text is a third bigger (Android 1.6.4's 4/3 density, the Mac's 1440 x 810 screen).
    @Published private(set) var readability = false
    /// Steady mode: the windows in a row on one wide canvas that the glasses hold still themselves (the Aura's and
    /// One's Spatial Anchor with Ultrawide, or the glasses' own anchor). The app then draws head locked, one picture.
    @Published private(set) var steady = false
    @Published private(set) var recording = false
    /// Desktop mode (17 Dec 2026): the Space drawn flat as a computer's desktop, with the dock, for a monitor, a TV,
    /// AirPlay or glasses that hold the picture still. The head is held still and nothing turns the view.
    @Published private(set) var desktop = false
    /// The sites kept on the dock.
    @Published private(set) var dockPins = SpaceController.loadDockPins()
    /// The dock in the Space too, not only in Desktop mode (off unless chosen: on glasses it stays at the bottom of
    /// the view, wherever you look).
    @Published var dockInSpace = UserDefaults.standard.bool(forKey: SpaceController.dockInSpaceKey) {
        didSet { UserDefaults.standard.set(dockInSpace, forKey: Self.dockInSpaceKey) }
    }
    /// The dock item under the pointer.
    private(set) var dockHover: Int?
    /// The dock is drawn: always in Desktop mode, in the Space when chosen.
    var dockShown: Bool { desktop || dockInSpace }
    /// 18 Dec 2026, Mike: a window dropped in the Space snapped beside its neighbour, which felt like it would not move.
    /// Off by default; Settings turns it on. (Desktop mode's snap places are separate.)
    @Published var snapInSpace = UserDefaults.standard.bool(forKey: "space.snapWindows") {
        didSet { UserDefaults.standard.set(snapInSpace, forKey: "space.snapWindows") }
    }
    /// Where the Space is drawn: the glasses, or the phone's preview when no glasses are connected.
    @Published private(set) var onGlasses = false
    /// The phone explains iPhone apps (the launcher's iPhone apps tile): iOS shows no other app inside Pocket XR.
    @Published var iphoneAppsShown = false

    private(set) var pointer = SpacePointer()
    private(set) var pointerDistance = SpaceLayout.defaultDistance
    private(set) var hover: SpaceHit?
    private(set) var head = Quat.identity
    /// Head tracking choices (Control Center): tracking on or off, stay in place or Smooth Follow; drawing smoothing
    /// and the Still lock on, as on the other platforms.
    @Published private(set) var tracking = SpaceSettings()
    private var lookYawDeg = 0.0
    private var lookPitchDeg = 0.0
    private var hosts = [UUID: WindowHost]()
    private var dragging: UUID?
    /// The window picked up by its Move pill (mode .hold).
    private(set) var heldId: UUID?
    /// A pinch is under way on the trackpad: a held window then only resizes, its two-finger drift does not push it.
    var pinching = false
    private var lastHoverSent = 0.0
    private var pointerMoved = false
    private var saveTimer: Timer?
    private var controlPanel: ControlCenterPanel?
    let view = SpaceView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
    private var glassesContainer: UIView?
    private var previewContainer: UIView?

    private init() {
        load()
        for w in space.windows { makeHost(w) }
        view.sync(hosts: hosts)
        if space.windows.isEmpty { openLauncher() }
        TapReader.shared.onTaps = { [weak self] n in self?.glassesTapped(n) }
        applyTracking()
    }

    /// Settings that live outside the controller: taps, the window limit and the wallpaper.
    private func applyTracking() {
        tracking = tracking.clamped
        TapReader.shared.setSensitivity(tracking.tapSensitivity)
        TapReader.shared.enabled = tracking.glassesTaps
        SpaceWindows.maxWindows = tracking.windowLimit
        WallpaperStore.shared.request(tracking.wallpaper)
    }

    /// The wallpaper (Android 1.6.37): `force` reads your picture again after a new one is chosen.
    func setWallpaper(_ w: Wallpaper.Settings, force: Bool = false) {
        tracking.wallpaper = Wallpaper.Settings(scene: w.scene, brightness: Wallpaper.brightness(w.brightness),
                                                pictureDeg: Wallpaper.pictureDeg(w.pictureDeg))
        WallpaperStore.shared.request(tracking.wallpaper, force: force)
        changed()
    }

    // MARK: Taps on the glasses (Android 1.6.12, 1.6.17)

    /// Two taps recentre, three open or close the launcher.
    private func glassesTapped(_ n: Int) {
        guard tracking.glassesTaps else { return }
        AppLog.line("space: taps on the glasses: \(n), \(GlassesTaps.jobName(n))")
        switch n {
        case 2: recentre()
        case 3:
            if let w = space.windows.first(where: { $0.kind == .launcher }) { close(w.id) } else { openLauncher() }
        default: break
        }
    }

    func setGlassesTaps(_ on: Bool) {
        tracking.glassesTaps = on
        TapReader.shared.enabled = on
        AppLog.line("space: taps on the glasses \(on ? "on" : "off")")
        changed()
    }

    func setTapSensitivity(_ percent: Double) {
        tracking.tapSensitivity = min(max(percent, GlassesTaps.sensitivityRange.lowerBound), GlassesTaps.sensitivityRange.upperBound)
        TapReader.shared.setSensitivity(tracking.tapSensitivity)
        changed()
    }

    // MARK: Where it is drawn

    /// PC VR's picture, over the Space while PC VR runs.
    private let pcVrView = LayerFillView()

    /// PC VR started or ended: its picture covers the Space, or goes.
    func pcVrChanged() {
        let on = PcVrSession.shared.active
        if on {
            if pcVrView.layer.sublayers?.isEmpty ?? true { pcVrView.layer.addSublayer(PcVrSession.shared.videoLayer) }
            pcVrView.backgroundColor = .black
            guard let target = glassesContainer ?? previewContainer else { return }
            pcVrView.frame = target.bounds
            pcVrView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            target.addSubview(pcVrView)
        } else {
            pcVrView.removeFromSuperview()
        }
    }

    func attachGlasses(_ container: UIView?) {
        glassesContainer = container
        placeView()
    }

    func attachPreview(_ container: UIView?) {
        previewContainer = container
        placeView()
    }

    private func placeView() {
        let target = glassesContainer ?? previewContainer
        onGlasses = glassesContainer != nil
        guard let t = target else { view.removeFromSuperview(); return }
        if view.superview !== t {
            view.removeFromSuperview()
            view.frame = t.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            t.addSubview(view)
        }
    }

    // MARK: Each frame

    /// Head tracking is drawing the Space: the glasses' sensor stream is up and tracking is switched on.
    /// The Space drawn flat: Desktop mode, and Steady mode's canvas (Mike, 18 Dec 2026: drawn in 3D across the
    /// 3840 wide Ultrawide canvas, the row's outer windows came out bent and bigger towards the edges, as a wide angle
    /// lens does; the glasses hold that canvas as one flat screen, so the windows are laid flat on it).
    /// Desktop mode pinned in the room is drawn in 3D like the Space (Mike, 18 Dec 2026, build 17: the flat desktop
    /// only slid with the head, so it tilted with it, and he wants it curved round him).
    var flatDrawn: Bool { steady || (desktop && !desktopPinned) }

    /// 18 Dec 2026, Mike saw the Space jitter with head tracking on an iPhone + Aura: every 10 s of head-tracked
    /// drawing logs its frames, late frames and how far the head turned between frames, to tell a drawing stall from
    /// a shaky pose.
    private var frameStats = FrameStats()

    /// The head's pose turns the view: the Space with head tracking, or Desktop mode pinned in the room.
    var headTracked: Bool { tracked || desktopPinned }

    var tracked: Bool { !steady && !desktop && tracking.headTracking && Probe.shared.snapshot.link == .streaming }

    /// Desktop mode on glasses with head tracking: the flat desktop stays put in the room and the head looks round it
    /// (Mike, 18 Dec 2026: held to the head, Desktop mode felt stuck to it). On a monitor, a TV or glasses with no
    /// head tracking it is held still in the view as before.
    var desktopPinned: Bool { desktop && tracking.headTracking && Probe.shared.snapshot.link == .streaming }


    /// The head for the wallpaper (Android 1.6.41): the recentre's tilt taken back off, so its horizon stays level with
    /// the room's however straight ahead was set.
    var wallpaperHead: Quat { headTracked ? (Probe.shared.recentreTilt() * head).normalized : head }

    /// The view's direction (yaw, pitch).
    var viewAim: SpaceAim { SpaceAim.of(head.rotate(SIMD3(0, 0, -1))) }

    func tick(now: Double, period: Double, view: SpaceView) {
        view.pinned = desktopPinned
        // Full SBS (per-window depth) in the Space; Desktop and Steady are one flat picture in 2D.
        let stereo = !desktop && !steady
        if stereo != SpaceStereo.wanted {
            SpaceStereo.wanted = stereo
            AppLog.line("space: asking the glasses for \(stereo ? "3D side by side (per-window depth)" : "2D")")
            GlassesControl.shared.apply()
        }
        if flatDrawn {
            // The glasses hold the canvas, or Desktop mode draws a flat desktop: the app draws head locked.
            head = .identity
        } else if headTracked {
            let before = head
            head = Probe.shared.drawPose(now: now, framePeriod: period, options: TrackingOptions(tracking))
            frameStats.add(now: now, period: period, stepDeg: FrameStats.angleDeg(before, head))
        } else {
            head = Quat.aboutY(lookYawDeg * .pi / 180) * Quat.aboutX(lookPitchDeg * .pi / 180)
        }
        followDesktopSize()
        view.desktopHalfXDeg = desktop ? desktopHalfDeg.0 : nil
        view.desktopHalfYDeg = desktopPinned ? desktopHalfDeg.1 : nil
        updateSnapTarget()
        let (hx, hy) = view.halfFovDeg
        // Desktop mode: the pointer reaches the screen's edge (and the dock), and pushing past it turns nothing.
        let edge = flatDrawn ? SpacePointer.edgeDeg - 0.3 : 0
        let over = pointer.keep(inside: viewAim, halfWidthDeg: hx + edge, halfHeightDeg: hy + edge)
        if !headTracked, !flatDrawn, over.yawDeg != 0 || over.pitchDeg != 0 {
            // No head tracking: pushing the pointer past the edge looks that way.
            lookYawDeg = SpaceAim.wrap(lookYawDeg + over.yawDeg)
            lookPitchDeg = min(max(lookPitchDeg + over.pitchDeg, -60), 60)
        }
        stepImmersive(now: now)
        dockHover = dockShown ? view.dockIndex(pointer.aim, head: head) : nil
        if dockShown, view.onDock(pointer.aim, head: head) {
            hover = nil
        } else {
            hover = flatDrawn ? FlatDesktop.hit(space, pointer.aim) : space.hitWithControls(pointer.aim)
        }
        pointerDistance = hover?.distance ?? SpaceLayout.defaultDistance
        if pointerMoved, let h = hover, h.control == nil, now - lastHoverSent > 0.05, let host = hosts[h.id] {
            host.content.hover(at: point(on: host, h))
            lastHoverSent = now
            pointerMoved = false
        }
        stepControls(now: now)
    }

    /// The windows' floating controls: shown while the pointer is on a window, the one pointed at lit.
    private func stepControls(now: Double) {
        let hero = immersive.active ? immersive.heroId : nil
        for w in space.windows {
            guard let host = hosts[w.id] else { continue }
            host.held = heldId == w.id
            host.wideOn = w.desktop
            host.fitOn = fitBefore[w.id] != nil
            host.immersiveOn = hero == w.id
            let pointed = hover?.id == w.id
            host.step(now: now, pointed: pointed, hovered: pointed ? hover?.control : nil, heightDeg: w.heightDeg)
        }
    }

    private func point(on host: WindowHost, _ h: SpaceHit) -> CGPoint {
        CGPoint(x: h.u * host.bounds.width, y: h.v * host.bounds.height)
    }

    /// Where on the content the pointer is, for web input (nil when it is on a window's controls).
    private func contentPoint() -> (WindowHost, CGPoint)? {
        guard let h = hover, h.control == nil, let host = hosts[h.id] else { return nil }
        return (host, point(on: host, h))
    }

    // MARK: Pointer and keys

    /// A pointer move from the trackpad, the Spatial Mouse or a mouse, in trackpad points (right, down positive).
    func pointerMove(dx: Double, dy: Double, speed: Double = 1) {
        switch mode {
        case .none:
            let before = pointer.aim
            pointer.drag(dx: dx, dy: dy, speed: speed)
            if let id = dragging {
                space.move(id, dYawDeg: SpaceAim.wrap(pointer.aim.yawDeg - before.yawDeg), dPitchDeg: pointer.aim.pitchDeg - before.pitchDeg)
            }
            pointerMoved = true
        case .move:
            guard let id = space.focused else { return }
            space.move(id, dYawDeg: -dx / SpacePointer.pointsPerDeg * speed, dPitchDeg: -dy / SpacePointer.pointsPerDeg * speed)
        case .resize:
            guard let id = space.focused else { return }
            space.resize(id, dWidthDeg: (dx - dy) / SpacePointer.pointsPerDeg * speed * 0.6)
        case .depth:
            guard let id = space.focused else { return }
            space.push(id, steps: -dy / 60 * speed)
        case .moveAll:
            space.moveAll(dYawDeg: -dx / SpacePointer.pointsPerDeg * speed, dPitchDeg: -dy / SpacePointer.pointsPerDeg * speed)
        case .hold:
            // The held window goes with the pointer, which stays on its Move pill.
            let before = pointer.aim
            pointer.drag(dx: dx, dy: dy, speed: speed)
            if let id = heldId {
                space.move(id, dYawDeg: SpaceAim.wrap(pointer.aim.yawDeg - before.yawDeg), dPitchDeg: pointer.aim.pitchDeg - before.pitchDeg)
            }
        }
        changed()
    }

    /// A one-finger press starts: on a window's Move pill it picks the window up to drag until the finger lifts
    /// (unless locked). True when it did.
    @discardableResult
    func pressBegan() -> Bool {
        guard mode == .none, !space.locked, let h = hover, h.control == .move, hosts[h.id] != nil else { return false }
        dragging = h.id
        space.focus(h.id)
        return true
    }

    func pressEnded() {
        if let id = dragging {
            if !dropIntoSnap(id), snapInSpace { space.snap(id) }
            changed()
        }
        dragging = nil
    }

    /// A tap: focuses the window under the pointer and clicks there, or presses the window control it is on.
    func click() {
        if mode != .none { setMode(.none); return }
        if let i = dockHover {
            dockPress(i)
            return
        }
        if let h = hover, let c = h.control {
            hosts[h.id]?.press(c)
            return
        }
        guard let (host, p) = contentPoint() else { return }
        space.focus(host.id)
        host.click(at: p)
        changed(save: false)
        // A click into a web page's text field makes WebKit take the keyboard focus and raise iOS's keyboard; the
        // key catcher takes it back (the field stays focused in the page, so typing still lands there).
        for delay in [0.0, 0.15, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { KeyCatcher.current?.takeFocus() }
        }
    }

    func scroll(dx: Double, dy: Double) {
        if mode == .depth || mode == .resize {
            pointerMove(dx: dx, dy: dy)
            return
        }
        if mode == .hold {
            // Two fingers up push the held window away, down pull it closer (Android's held window).
            guard !pinching, let id = heldId, abs(dy) > abs(dx), let before = space.window(id)?.distance else { return }
            // 18 Dec 2026, Mike (Full SBS): a two-finger swipe moved the window only a little; four times as far now
            // (a swipe of about 200 points takes it about 2.5 times farther or nearer).
            space.push(id, steps: dy / 30)
            if let after = space.window(id)?.distance, after != before {
                hosts[id]?.showGuide(L(after > before ? "FARTHER" : "CLOSER"), now: CACurrentMediaTime())
            }
            changed()
            return
        }
        guard let (host, p) = contentPoint() else { return }
        host.content.scroll(at: p, dx: dx, dy: dy)
    }

    /// Two-finger pinch: resizes the held or focused window (or every window in Adjust all).
    func pinch(scaleChange: Double) {
        let d = (scaleChange - 1) * 40
        if mode == .moveAll {
            space.resizeAll(dWidthDeg: d)
        } else if let id = heldId ?? space.focused, let before = space.window(id)?.widthDeg {
            space.resize(id, dWidthDeg: d)
            if mode == .hold, let after = space.window(id)?.widthDeg, after != before {
                hosts[id]?.showGuide(L(after > before ? "LARGER" : "SMALLER"), now: CACurrentMediaTime())
            }
        }
        changed()
    }

    /// Three-finger swipes: left and right go between windows, up opens the launcher, down the Control Center.
    func swipe(_ direction: UISwipeGestureRecognizer.Direction) {
        switch direction {
        case .left: space.focusNext(forward: true); bringFocusedIntoView()
        case .right: space.focusNext(forward: false); bringFocusedIntoView()
        case .up: openLauncher()
        case .down: openControlCenter()
        default: break
        }
        changed(save: false)
    }

    func type(_ text: String) {
        guard let id = space.focused, let host = hosts[id] else { return }
        host.content.type(text)
    }

    /// Text from the iPhone's clipboard into the focused window (the Paste button, or Command V on a keyboard).
    func paste(_ text: String) {
        guard !text.isEmpty, let id = space.focused, let host = hosts[id] else { return }
        AppLog.line("space: pasted \(text.count) characters into the focused window")
        host.content.paste(text)
    }

    func key(_ name: String) {
        guard let id = space.focused, let host = hosts[id] else { return }
        host.content.key(name)
    }

    func back() {
        guard let id = space.focused, let host = hosts[id] else { return }
        host.content.goBack()
    }

    func setMode(_ m: Mode) {
        let wasHolding = mode == .hold
        mode = mode == m ? .none : m
        if mode != .none && space.locked && mode != .moveAll { mode = .none }
        if wasHolding && mode != .hold { drop() }
    }

    /// Picks a window up by its Move pill (Android 0.5.17's held window), unless the screens are locked.
    func pickUp(_ id: UUID) {
        guard space.window(id) != nil else { return }
        if space.locked {
            notice(L("Screens locked in place"))
            return
        }
        if mode == .hold { drop() }
        space.focus(id)
        heldId = id
        mode = .hold
        AppLog.line("space: window \(space.window(id)?.title ?? "") picked up by its Move pill")
        changed(save: false)
    }

    /// Lets the held window go, snapped beside a neighbour when it is close to one.
    private func drop() {
        guard let id = heldId else { return }
        heldId = nil
        if mode == .hold { mode = .none }
        if space.window(id) != nil {
            if !dropIntoSnap(id), snapInSpace { space.snap(id) }
            AppLog.line("space: window \(space.window(id)?.title ?? "") dropped")
        }
        changed()
    }

    /// The web window last focused, which the Control Center's This window row acts on.
    private(set) var lastWeb: UUID?

    /// Gives the last focused web window one of the common shapes.
    func shapeFocused(_ shape: WindowShape) {
        guard let id = lastWeb, let w = space.window(id), case .web = w.kind else { return }
        space.shape(id, shape, barHeight: 0)
        if let n = space.window(id), let host = hosts[id] {
            host.bounds = CGRect(x: 0, y: 0, width: n.layoutWidth, height: n.layoutHeight)
        }
        changed()
    }

    // MARK: Fit video and Immersive

    /// Fit video's windows, and the shape each had before (Android 0.5.24).
    private var fitBefore = [UUID: (widthDeg: Double, layoutWidth: Double, layoutHeight: Double)]()
    private static let fitSitesKey = "fitVideo.sites"

    /// Fit video on or off for a web window: 16:9 at its height with a phone's width of page, remembered for the site.
    func fitVideo(_ id: UUID, on wanted: Bool? = nil, remember: Bool = true) {
        guard !space.locked, let w = space.window(id), case .web(let url) = w.kind, let i = space.index(id) else { return }
        let site = URL(string: url)?.host ?? url
        let on = wanted ?? (fitBefore[id] == nil)
        if on {
            if fitBefore[id] == nil { fitBefore[id] = (w.widthDeg, w.layoutWidth, w.layoutHeight) }
            let l = VideoFit.layout(barHeight: 0)
            space.windows[i].widthDeg = VideoFit.widthKeepingHeight(w, aspect: l.width / l.height)
            space.windows[i].layoutWidth = l.width
            space.windows[i].layoutHeight = l.height
        } else {
            let b = fitBefore[id] ?? (w.widthDeg, SpaceWindows.webWidth, SpaceWindows.webHeight)
            fitBefore[id] = nil
            space.windows[i].widthDeg = b.widthDeg
            space.windows[i].layoutWidth = b.layoutWidth
            space.windows[i].layoutHeight = b.layoutHeight
        }
        if let n = space.window(id), let host = hosts[id] {
            host.bounds = CGRect(x: 0, y: 0, width: n.layoutWidth, height: n.layoutHeight)
        }
        if remember {
            var sites = Set(UserDefaults.standard.stringArray(forKey: Self.fitSitesKey) ?? [])
            if on { sites.insert(site) } else { sites.remove(site) }
            UserDefaults.standard.set(Array(sites).sorted(), forKey: Self.fitSitesKey)
            notice(L(on ? "Fit video: 16:9, phone layout" : "Fit video off"))
        }
        AppLog.line(String(format: "space: Fit video %@ for %@, the window %.1f degrees wide at %.0fx%.0f", on ? "on" : "off", site,
                           space.windows[i].widthDeg, space.windows[i].layoutWidth, space.windows[i].layoutHeight))
        changed()
    }

    /// A site Fit video was left on for opens fitted again.
    private func fitIfRemembered(_ id: UUID) {
        guard let w = space.window(id), case .web(let url) = w.kind, let site = URL(string: url)?.host,
              (UserDefaults.standard.stringArray(forKey: Self.fitSitesKey) ?? []).contains(site) else { return }
        fitVideo(id, on: true, remember: false)
    }

    /// Immersive (Android 0.5.37 to 1.6.63): the window a movie screen ahead, the others gone until pressed again.
    private(set) var immersive = ImmersiveMode()

    func toggleImmersive(_ id: UUID) {
        let now = CACurrentMediaTime()
        if immersive.active {
            immersive.exit(now: now)
            AppLog.line("space: Immersive off")
            return
        }
        let (hx, hy) = view.halfFovDeg
        guard immersive.enter(space.windows, heroId: id, gazeYawDeg: viewAim.yawDeg, viewWDeg: 2 * hx, viewHDeg: 2 * hy, now: now) else { return }
        space.focus(id)
        if let c = immersive.step(space.windows, now: now)?.windows.first(where: { $0.id == id }) {
            AppLog.line(String(format: "space: Immersive on, the window %.1f degrees wide at %.1f m, %.0fx%.0f, in a %.1f by %.1f degree view",
                               c.widthDeg, ImmersiveMode.cinemaDistance, c.layoutWidth, c.layoutHeight, 2 * hx, 2 * hy))
        }
    }

    private func stepImmersive(now: Double) {
        guard immersive.active else {
            if !space.hidden.isEmpty { space.hidden = [] }
            return
        }
        if let s = immersive.step(space.windows, now: now) {
            for w in s.windows {
                if let old = space.window(w.id), old.layoutWidth != w.layoutWidth || old.layoutHeight != w.layoutHeight, let host = hosts[w.id] {
                    host.bounds = CGRect(x: 0, y: 0, width: w.layoutWidth, height: w.layoutHeight)
                }
            }
            space.windows = s.windows
            if s.done { changed() }
        }
        space.hidden = immersive.hidden(now: now)
    }

    /// How visible a window is under Immersive, 0 to 1.
    func immersiveAlpha(_ id: UUID) -> Float { Float(immersive.alpha(id, now: CACurrentMediaTime())) }

    /// The focused web window, for the Control Center's This window row.
    var focusedWeb: SpaceWindow? {
        guard let id = lastWeb, let w = space.window(id), case .web = w.kind else { return nil }
        return w
    }

    func setHeadTracking(_ on: Bool) {
        tracking.headTracking = on
        recentre()
        changed()
    }

    func setFollow(_ on: Bool) {
        tracking.trackingMode = on ? .smoothFollow : .bodyAnchor
        changed()
    }

    /// Steady mode on or off. With the glasses' control link (the Aura, the One family) the glasses are asked for
    /// Ultrawide and their Spatial Anchor; without it only the drawing changes.
    /// A one line notice on the glasses.
    func notice(_ text: String, seconds: Double = 4) { view.notice(text, seconds: seconds) }

    /// Android 1.6.29: the glasses restart when Ultrawide is turned on, so Steady mode ended; it is forgotten too.
    func steadyNotKept() {
        guard steady else { return }
        steady = false
        view.steady = false
        AppLog.line("space: Steady mode off and forgotten (the glasses restart in Ultrawide)")
        notice(L(SteadyPlan.notKept), seconds: 12)
        changed()
        saveNow()
    }

    func setSteady(_ on: Bool) {
        guard on != steady else { return }
        if on, desktop { setDesktop(false) }
        rememberLayout(layoutMode)
        steady = on
        view.steady = on
        GlassesControl.shared.setSteady(on)
        if on {
            lookYawDeg = 0
            lookPitchDeg = 0
            pointer = SpacePointer()
            // Steady's own layout from last time, or the windows in a row in front, as Android's Steady mode lines them up.
            if !restoreLayout("steady") { arrange(.row) }
        } else {
            restoreLayout("space")
        }
        AppLog.line("space: Steady mode \(on ? "on" : "off")\(GlassesControl.shared.linked ? "" : " (no control link: drawing only)")")
        changed()
    }

    /// Record: a video of what the glasses show, saved to Photos.
    func setRecording(_ on: Bool, toPhotos: Bool = true, done: ((URL?) -> Void)? = nil) {
        if on {
            recording = Recorder.shared.begin(view)
            done?(nil)
        } else {
            Recorder.shared.end(toPhotos: toPhotos) { url in done?(url) }
            recording = false
        }
        changed(save: false)
    }

    // MARK: Desktop mode and the dock (17 Dec 2026)

    /// Desktop mode on or off. On, the web windows and PC screens are tiled to fill the screen above the dock
    /// ([tile] false when it comes back on at start, so the windows stay where they were left).
    func setDesktop(_ on: Bool, tile: Bool = true) {
        guard on != desktop else { return }
        if on, steady { setSteady(false) }
        rememberLayout(layoutMode)
        desktop = on
        view.flat = on
        view.layoutIfNeeded()
        lookYawDeg = 0
        lookPitchDeg = 0
        pointer = SpacePointer()
        if on {
            if !tile {
                keepAllOnDesktop()
            } else if !restoreDesktopLayout() {
                tileDesktop()
            }
        } else {
            restoreLayout("space")
        }
        let (hx, hy) = view.halfFovDeg
        if on { recentre() }
        AppLog.line(String(format: "space: Desktop mode %@, %.1f by %.1f degrees on the screen%@", on ? "on" : "off", 2 * hx, 2 * hy,
                           on ? (desktopPinned ? ", pinned in the room by head tracking" : ", held in the view (no head tracking)") : ""))
        changed()
    }

    // MARK: Each mode's own layout (18 Dec 2026)

    /// Mike (build 23): going back to Desktop mode should put the windows back in the grid they had there, and going
    /// back to the Space (or Steady) should put them back where they floated. Each mode keeps its own places for the
    /// web windows and PC screens, kept between launches.
    struct ModePlacement: Codable {
        var yawDeg: Double
        var pitchDeg: Double
        var widthDeg: Double
        var distance: Double
        var curve: Double
        var layoutWidth: Double
        var layoutHeight: Double
    }

    private static let modeLayoutsKey = "space.modeLayouts.v1"
    private static let desktopLayoutFovKey = "space.desktopLayoutFov.v1"
    private var modeLayouts: [String: [String: ModePlacement]] = {
        guard let d = UserDefaults.standard.data(forKey: SpaceController.modeLayoutsKey),
              let m = try? JSONDecoder().decode([String: [String: ModePlacement]].self, from: d) else { return [:] }
        return m
    }()

    /// The mode whose layout the windows show now.
    private var layoutMode: String { desktop ? "desktop" : steady ? "steady" : "space" }

    private static func laidOut(_ w: SpaceWindow) -> Bool {
        switch w.kind {
        case .web, .pcScreen: return true
        default: return false
        }
    }

    /// Keeps where the web windows and PC screens are now as [mode]'s layout.
    private func rememberLayout(_ mode: String) {
        var d = [String: ModePlacement]()
        for w in space.windows where Self.laidOut(w) {
            d[w.id.uuidString] = ModePlacement(yawDeg: w.yawDeg, pitchDeg: w.pitchDeg, widthDeg: w.widthDeg, distance: w.distance,
                                               curve: w.curve, layoutWidth: w.layoutWidth, layoutHeight: w.layoutHeight)
        }
        modeLayouts[mode] = d
        if mode == "desktop", let f = desktopFov {
            UserDefaults.standard.set([f.0, f.1], forKey: Self.desktopLayoutFovKey)
        }
        if let data = try? JSONEncoder().encode(modeLayouts) { UserDefaults.standard.set(data, forKey: Self.modeLayoutsKey) }
        AppLog.line("space: \(mode) layout kept, \(d.count) windows")
    }

    /// Puts the web windows and PC screens back where [mode] last had them. True when every one had a place there.
    @discardableResult
    private func restoreLayout(_ mode: String) -> Bool {
        guard !space.locked, let d = modeLayouts[mode], !d.isEmpty else { return false }
        var all = true, moved = 0
        for i in space.windows.indices where Self.laidOut(space.windows[i]) {
            let id = space.windows[i].id
            guard let p = d[id.uuidString] else { all = false; continue }
            let reshaped = p.layoutWidth != space.windows[i].layoutWidth || p.layoutHeight != space.windows[i].layoutHeight
            space.windows[i].yawDeg = p.yawDeg
            space.windows[i].pitchDeg = p.pitchDeg
            space.windows[i].widthDeg = p.widthDeg
            space.windows[i].distance = p.distance
            space.windows[i].curve = p.curve
            space.windows[i].layoutWidth = p.layoutWidth
            space.windows[i].layoutHeight = p.layoutHeight
            if reshaped, let host = hosts[id] {
                fitBefore[id] = nil
                host.bounds = CGRect(x: 0, y: 0, width: p.layoutWidth, height: p.layoutHeight)
            }
            moved += 1
        }
        AppLog.line("space: \(mode) layout put back, \(moved) windows\(all ? "" : ", some had no place there")")
        changed()
        return all && moved > 0
    }

    /// Desktop mode's own grid, when it was laid out for a desktop this size and every window has a place in it.
    private func restoreDesktopLayout() -> Bool {
        let (hx, hy) = desktopHalfDeg
        guard let f = UserDefaults.standard.array(forKey: Self.desktopLayoutFovKey) as? [Double], f.count == 2,
              abs(f[0] - hx) < 0.5, abs(f[1] - hy) < 0.5 else { return false }
        guard restoreLayout("desktop") else { return false }
        keepAllOnDesktop()
        return true
    }

    /// The web windows and PC screens tiled over the desktop above the dock; the launcher and Control Center kept
    /// on the screen.
    private func tileDesktop() {
        guard !space.locked else { keepAllOnDesktop(); return }
        let (hx, hy) = desktopHalfDeg
        desktopFov = (hx, hy)
        let ids = space.windows.filter { w in
            switch w.kind {
            case .web, .pcScreen: return true
            default: return false
            }
        }.map { $0.id }
        let aspects = ids.compactMap { space.window($0)?.aspect }
        let places = FlatDesktop.tile(aspects: aspects, viewWidthDeg: 2 * hx, viewHeightDeg: 2 * hy, bottomDeg: view.dockReserveDeg)
        for (id, p) in zip(ids, places) {
            guard let i = space.index(id) else { continue }
            space.windows[i].yawDeg = p.yawDeg
            space.windows[i].pitchDeg = p.pitchDeg
            space.windows[i].widthDeg = p.widthDeg
            space.windows[i].distance = SpaceLayout.defaultDistance
        }
        for w in space.windows where w.kind == .launcher || w.kind == .controlCenter { keepOnDesktop(w.id) }
        AppLog.line("space: Desktop mode tiled \(ids.count) windows")
        changed()
    }

    private func keepAllOnDesktop() {
        desktopFov = desktopHalfDeg
        for w in space.windows { keepOnDesktop(w.id) }
    }

    /// The desktop's half size (degrees) its windows were last laid out for.
    private var desktopFov: (Double, Double)?

    /// 18 Dec 2026, Mike's build 19 log: Steady to Desktop tiled for the 3840 wide Ultrawide screen (135 degrees), and
    /// 4 s later the glasses went back to 1920 (67.6 degrees), so the windows spilled out of the desktop's screen until
    /// Desktop was turned off and on. A desktop that changes size is laid out again.
    private func followDesktopSize() {
        guard desktop else { desktopFov = nil; return }
        let (hx, hy) = desktopHalfDeg
        guard let f = desktopFov else { desktopFov = (hx, hy); return }
        guard abs(f.0 - hx) > 0.5 || abs(f.1 - hy) > 0.5 else { return }
        if restoreDesktopLayout() {
            AppLog.line(String(format: "space: Desktop screen now %.1f by %.1f degrees, its own layout for that size put back", 2 * hx, 2 * hy))
            return
        }
        AppLog.line(String(format: "space: Desktop screen now %.1f by %.1f degrees (was %.1f by %.1f), laying it out again", 2 * hx, 2 * hy, 2 * f.0, 2 * f.1))
        tileDesktop()
    }

    /// 18 Dec 2026, Mike: pinned in the room, the desktop is ultrawide, wider than the view (the head looks along it),
    /// so windows can sit side by side. Held in the view (a monitor, no head tracking) it is the view's size.
    static let ultrawideScale = 1.6
    static let pinnedHeightScale = 0.86
    var desktopHalfDeg: (Double, Double) {
        let (hx, hy) = view.halfFovDeg
        guard desktopPinned else { return (hx, hy) }
        // A little shorter than the view, so the desktop's screen shows its top and bottom (Mike's video, build 21).
        return (min(hx * Self.ultrawideScale, 75), hy * Self.pinnedHeightScale)
    }

    /// The snap place under the pointer while a window is dragged in Desktop mode (Windows 11's snap layouts).
    private(set) var snapTarget: DesktopSnap?

    private func updateSnapTarget() {
        let id = heldId ?? dragging
        guard desktop, !space.locked, id != nil else {
            snapTarget = nil
            view.snapRect = nil
            return
        }
        let (hx, hy) = desktopHalfDeg
        let p = FlatDesktop.point(pointer.aim)
        let z = DesktopSnap.zone(x: p.x, y: p.y, widthDeg: 2 * hx, heightDeg: 2 * hy, bottomDeg: view.dockReserveDeg)
        if z != snapTarget, let z {
            AppLog.line(String(format: "space: snap shows the %@ (pointer at %.1f, %.1f on a %.1f by %.1f desktop)", z.name, p.x, p.y, 2 * hx, 2 * hy))
        }
        snapTarget = z
        view.snapRect = z?.rect(widthDeg: 2 * hx, heightDeg: 2 * hy, bottomDeg: view.dockReserveDeg)
    }

    /// Drops [id] into the snap place under the pointer. A web window takes the place's shape and fills it; a PC
    /// screen keeps its shape and is centred in it. True when it snapped.
    private func dropIntoSnap(_ id: UUID) -> Bool {
        defer { snapTarget = nil; view.snapRect = nil }
        guard desktop, !space.locked, let z = snapTarget, let i = space.index(id) else { return false }
        let (hx, hy) = desktopHalfDeg
        let r = z.rect(widthDeg: 2 * hx, heightDeg: 2 * hy, bottomDeg: view.dockReserveDeg)
        var aspect = space.windows[i].aspect
        if case .web = space.windows[i].kind {
            // The page's area in points stays about the same; its shape becomes the place's.
            let w = space.windows[i]
            let area = w.layoutWidth * w.layoutHeight
            aspect = DesktopSnap.fillAspect(r)
            space.windows[i].layoutWidth = max((area * aspect).squareRoot().rounded(), 200)
            space.windows[i].layoutHeight = max((area / aspect).squareRoot().rounded(), 200)
            aspect = space.windows[i].aspect
            fitBefore[id] = nil
            if let host = hosts[id] {
                host.bounds = CGRect(x: 0, y: 0, width: space.windows[i].layoutWidth, height: space.windows[i].layoutHeight)
            }
        }
        let p = DesktopSnap.place(aspect: aspect, in: r)
        space.windows[i].yawDeg = p.yawDeg
        space.windows[i].pitchDeg = p.pitchDeg
        space.windows[i].widthDeg = p.widthDeg
        space.windows[i].distance = SpaceLayout.defaultDistance
        AppLog.line("space: window \(space.windows[i].title) snapped to the \(z.name) of the desktop")
        return true
    }

    /// A window just opened or closed in Desktop mode: the web windows and PC screens are tiled again so none overlaps
    /// (Mike, build 19: a new window landed on top of another). With the Space locked, a new one is only kept on the screen.
    private func desktopWindowsChanged(_ id: UUID?) {
        guard desktop else { return }
        if !space.locked { tileDesktop() } else if let id { keepOnDesktop(id) }
    }

    /// Moves a window (and shrinks it if need be) so it is wholly on the screen above the dock (Desktop mode).
    private func keepOnDesktop(_ id: UUID) {
        guard desktop, let i = space.index(id) else { return }
        let (hx, hy) = desktopHalfDeg
        FlatDesktop.keepInside(&space.windows[i], viewWidthDeg: 2 * hx, viewHeightDeg: 2 * hy, bottomDeg: view.dockReserveDeg)
    }

    /// What the dock shows, left to right.
    func dockTiles() -> [DockTile] {
        let launcherOpen = space.windows.contains { $0.kind == .launcher }
        return Dock.items(pins: dockPins, windows: space.windows).map { item -> DockTile in
            switch item {
            case .apps:
                return DockTile(item: item, symbol: "square.grid.2x2.fill", title: nil, focused: launcherOpen)
            case .pin(let i):
                return DockTile(item: item, symbol: dockPins[i].symbol, title: nil)
            case .window(let id):
                let w = space.window(id)
                var symbol = "globe"
                if case .pcScreen = w?.kind { symbol = "desktopcomputer" }
                return DockTile(item: item, symbol: symbol, title: w?.title ?? "", focused: id == space.focused)
            }
        }
    }

    /// A press on dock item [i]: Apps opens the launcher, a pin opens its site (or brings forward a window on it),
    /// an open window's button brings it to the front.
    func dockPress(_ i: Int) {
        let items = Dock.items(pins: dockPins, windows: space.windows)
        guard items.indices.contains(i) else { return }
        switch items[i] {
        case .apps:
            AppLog.line("space: dock: Apps")
            openLauncher()
        case .pin(let p):
            let pin = dockPins[p]
            AppLog.line("space: dock: \(pin.name)")
            if let id = Dock.openWindow(for: pin, in: space.windows) { bringForward(id) } else { openSite(pin.url) }
        case .window(let id):
            AppLog.line("space: dock: window \(space.window(id)?.title ?? "")")
            bringForward(id)
        }
    }

    private func bringForward(_ id: UUID) {
        space.focus(id)
        bringFocusedIntoView()
        changed(save: false)
    }

    /// The last focused web window's site is on the dock.
    var focusedWebPinned: Bool {
        guard let w = focusedWeb, case .web(let url) = w.kind else { return false }
        return Dock.isPinned(url, in: dockPins)
    }

    /// Puts the last focused web window's site on the dock, or takes it off.
    func togglePinFocused() {
        guard let w = focusedWeb, case .web(let url) = w.kind else { return }
        if Dock.isPinned(url, in: dockPins) {
            dockPins = Dock.removing(url, from: dockPins)
            notice(L("Taken off the dock"))
        } else {
            let r = Dock.adding(DockPin(name: Dock.pinName(title: w.title, url: url), url: url, symbol: "globe"), to: dockPins)
            dockPins = r.pins
            notice(L(r.result == .full ? "The dock is full. Take a site off first." : "Pinned to the dock"))
        }
        saveDockPins()
        changed(save: false)
    }

    private static let dockPinsKey = "dock.pins"
    private static let dockInSpaceKey = "dock.inSpace"

    private static func loadDockPins() -> [DockPin] {
        if let data = UserDefaults.standard.data(forKey: dockPinsKey), let pins = try? JSONDecoder().decode([DockPin].self, from: data) {
            return pins
        }
        // At first: a PC screen, My files and the usual sites, as the launcher has them.
        let names = ["PC screen", "My files", "Google", "YouTube", "Gmail"]
        return LauncherSite.defaults.filter { names.contains($0.name) }.map { DockPin(name: $0.name, url: $0.url, symbol: $0.symbol) }
    }

    private func saveDockPins() {
        if let data = try? JSONEncoder().encode(dockPins) { UserDefaults.standard.set(data, forKey: Self.dockPinsKey) }
    }

    /// Points the pointer at dock item [i] (Desktop mode; the self-test). True when the dock finds it there.
    func aimAtDockForTest(_ i: Int) -> Bool {
        view.dock.layoutIfNeeded()
        guard let a = view.aimAtDock(i) else { return false }
        pointer.aim = a
        dockHover = view.dockIndex(a, head: head)
        hover = nil
        return dockHover == i
    }

    // MARK: Settings and layouts as files

    /// Everything Pocket XR keeps (windows, layouts, tracking, Readability) as a file, for Save settings to a file.
    func settingsFile() -> Data? {
        saveNow()
        return UserDefaults.standard.data(forKey: Self.key)
    }

    /// Restores a settings file: the windows, layouts and settings it holds replace the ones here. False if it is
    /// not a Pocket XR settings file.
    @discardableResult
    func restoreSettings(_ data: Data) -> Bool {
        guard let s = try? JSONDecoder().decode(Saved.self, from: data) else { return false }
        for w in space.windows { close(w.id) }
        space = SpaceWindows()
        presets = s.presets
        if let t = s.tracking { tracking = t }
        applyTracking()
        setReadability(s.readability ?? false)
        for w in s.space.windows where w.kind != .controlCenter {
            space.windows.append(w)
            makeHost(w)
        }
        space.locked = s.space.locked
        space.focused = space.windows.last?.id
        changed()
        AppLog.line("space: settings restored, \(space.windows.count) windows, \(presets.count) layouts")
        return true
    }

    /// The saved layouts alone, for Share layouts.
    func layoutsFile() -> Data? {
        try? JSONEncoder().encode(presets)
    }

    /// Adds the layouts in a shared file to the ones here. The number added, or nil if it is not a layouts file.
    func importLayouts(_ data: Data) -> Int? {
        guard let list = try? JSONDecoder().decode([SavedLayout].self, from: data) else { return nil }
        for p in list where !presets.contains(p) { presets.append(p) }
        changed()
        return list.count
    }

    func setLocked(_ on: Bool) {
        space.locked = on
        if on { setMode(.none) }
        for (_, h) in hosts { h.locked = on }
        changed()
    }

    func recentre() {
        if headTracked {
            // 18 Dec 2026, Mike (build 19): the Space's windows looked crooked even after a recenter. A recenter keeps
            // the room's level (gravity), never the head's roll, so this logs the tilt the sensor reads at that moment:
            // with the head held level it should read near 0.
            let r = head.rotate(SIMD3(1, 0, 0))
            let f = head.rotate(SIMD3(0, 0, -1))
            AppLog.line(String(format: "space: recenter, the sensor reads the head %.1f deg up, %.1f deg rolled", asin(max(-1, min(1, f.y))) * 180 / .pi, asin(max(-1, min(1, r.y))) * 180 / .pi))
            Probe.shared.recentre(followTilt: tracking.recentreFollowsTilt)
        }
        lookYawDeg = 0
        lookPitchDeg = 0
        pointer = SpacePointer()
        // Android 1.6.29 and 1.6.33: an open launcher comes fully in front, where the recentre puts the view.
        if let i = space.windows.firstIndex(where: { $0.kind == .launcher }) {
            let w = space.windows[i]
            space.move(w.id, dYawDeg: -w.yawDeg, dPitchDeg: -w.pitchDeg)
            changed(save: false)
        }
    }

    /// Turns the view so the focused window is in front when there is no head tracking.
    private func bringFocusedIntoView() {
        guard let id = space.focused, let w = space.window(id) else { return }
        if !tracked {
            lookYawDeg = w.yawDeg
            lookPitchDeg = w.pitchDeg
        }
        pointer.aim = SpaceAim(yawDeg: w.yawDeg, pitchDeg: w.pitchDeg)
    }

    // MARK: Windows

    @discardableResult
    func openWeb(_ url: String) -> UUID? {
        let host = URL(string: url)?.host ?? "Web"
        guard let w = space.open(.web(url: url), title: host, layoutWidth: SpaceWindows.webWidth, layoutHeight: SpaceWindows.webHeight,
                                 widthDeg: newWidthDeg(SpaceLayout.defaultWidthDeg), distance: tracking.newWindowDistance, at: viewAim) else {
            notice(String(format: L("The Space holds %d windows. Close one, or allow more in Settings."), SpaceWindows.maxWindows))
            return nil
        }
        makeHost(w)
        fitIfRemembered(w.id)
        if desktop { desktopWindowsChanged(w.id) }
        // 0.1.2: without head tracking the view turns to it (a new window can land beside the others, out of sight).
        bringFocusedIntoView()
        changed()
        return w.id
    }

    /// Opens the next PC screen (up to six), in front.
    @discardableResult
    func openPcScreen() -> UUID? {
        guard let slot = space.freePcSlot() else { return nil }
        guard let w = space.open(.pcScreen(slot: slot), title: "PC screen \(slot + 1)", layoutWidth: SpaceWindows.pcWidth,
                                 layoutHeight: SpaceWindows.pcHeight, widthDeg: newWidthDeg(44),
                                 distance: tracking.newWindowDistance, at: viewAim) else {
            notice(String(format: L("The Space holds %d windows. Close one, or allow more in Settings."), SpaceWindows.maxWindows))
            return nil
        }
        makeHost(w)
        if desktop { desktopWindowsChanged(w.id) }
        // 0.1.2: without head tracking the view turns to it (a new window can land beside the others, out of sight).
        bringFocusedIntoView()
        changed()
        return w.id
    }

    /// A new window's width: the usual one at the New window size setting (Android 1.6.61), kept inside the view.
    private func newWidthDeg(_ usual: Double) -> Double {
        min(max(usual * tracking.newWindowScale / 100, 8), 150)
    }

    /// Windows in the Space, 6 to 12 (Android 1.6.20).
    func setWindowLimit(_ n: Int) {
        tracking.windowLimit = n
        tracking = tracking.clamped
        SpaceWindows.maxWindows = tracking.windowLimit
        AppLog.line("space: up to \(tracking.windowLimit) windows")
        changed()
    }

    /// New windows' size (percent) and distance (metres), Android 1.6.61; nil leaves one as it is.
    func setNewWindow(scale: Double? = nil, distance: Double? = nil) {
        if let scale { tracking.newWindowScale = scale }
        if let distance { tracking.newWindowDistance = distance }
        tracking = tracking.clamped
        changed()
    }

    /// Puts the new window size and distance back (the Menu's Reset on Android).
    func resetNewWindow() {
        let d = SpaceSettings()
        setNewWindow(scale: d.newWindowScale, distance: d.newWindowDistance)
    }

    func setReadability(_ on: Bool) {
        guard on != readability else { return }
        readability = on
        for (_, h) in hosts {
            if let web = h.content as? WebContent { web.web.pageZoom = on ? 4.0 / 3.0 : 1 }
            if let pc = h.content as? PcScreenContent { pc.setReadability(on) }
        }
        AppLog.line("space: Readability \(on ? "on" : "off")")
        changed()
    }

    @discardableResult
    func openLauncher() -> UUID? {
        if let w = space.windows.first(where: { $0.kind == .launcher }) {
            if space.focused == w.id { close(w.id); return nil }
            space.focus(w.id)
            bringFocusedIntoView()
            changed(save: false)
            return w.id
        }
        let layoutHeight = SpaceWindows.launcherHeight
        let (halfX, halfY) = view.halfFovDeg
        let widthDeg = SpaceLayout.launcherWidthDeg(viewWidthDeg: 2 * halfX, viewHeightDeg: 2 * halfY,
                                                    aspect: SpaceWindows.launcherWidth / layoutHeight)
        guard let w = space.open(.launcher, title: "Apps", layoutWidth: SpaceWindows.launcherWidth, layoutHeight: layoutHeight,
                                 widthDeg: widthDeg, at: viewAim) else { return nil }
        AppLog.line(String(format: "space: launcher %.1f deg wide, to fit a %.1f x %.1f deg view", widthDeg, 2 * halfX, 2 * halfY))
        makeHost(w)
        keepOnDesktop(w.id)
        // 0.1.2: without head tracking the view turns to it (a new window can land beside the others, out of sight).
        bringFocusedIntoView()
        changed()
        return w.id
    }

    @discardableResult
    func openControlCenter() -> UUID? {
        if let w = space.windows.first(where: { $0.kind == .controlCenter }) {
            if space.focused == w.id { close(w.id); return nil }
            space.focus(w.id)
            bringFocusedIntoView()
            changed(save: false)
            return w.id
        }
        let below = SpaceAim(yawDeg: viewAim.yawDeg, pitchDeg: viewAim.pitchDeg - 8)
        guard let w = space.open(.controlCenter, title: "Control Center", layoutWidth: SpaceWindows.controlWidth,
                                 layoutHeight: SpaceWindows.controlHeight, widthDeg: 28, at: below) else { return nil }
        makeHost(w)
        keepOnDesktop(w.id)
        // 0.1.2: without head tracking the view turns to it (a new window can land beside the others, out of sight).
        bringFocusedIntoView()
        changed()
        return w.id
    }

    func close(_ id: UUID) {
        let tiled: Bool
        switch space.window(id)?.kind {
        case .web?, .pcScreen?: tiled = true
        default: tiled = false
        }
        defer { if tiled { desktopWindowsChanged(nil) } }
        if heldId == id { heldId = nil; mode = .none }
        if immersive.heroId == id { immersive.exit(now: CACurrentMediaTime()) }
        fitBefore[id] = nil
        (hosts[id]?.content as? PcScreenContent)?.close()
        space.close(id)
        hosts[id]?.removeFromSuperview()
        hosts[id] = nil
        if controlPanel != nil, !space.windows.contains(where: { $0.kind == .controlCenter }) { controlPanel = nil }
        view.sync(hosts: hosts)
        changed()
    }

    func closeAll() {
        for w in space.windows where w.kind != .controlCenter { close(w.id) }
    }

    func arrange(_ layout: ArrangeLayout) {
        // Desktop mode: any arrangement tiles the screen.
        if desktop { tileDesktop(); return }
        // Only web windows and PC screens take part; the launcher and Control Center stay where they are.
        var webOnly = space
        webOnly.windows = space.windows.filter { w in
            switch w.kind {
            case .web, .pcScreen: return true
            default: return false
            }
        }
        webOnly.arrange(layout, centreYawDeg: viewAim.yawDeg)
        for w in webOnly.windows {
            if let i = space.index(w.id) { space.windows[i] = w }
        }
        // The launcher and Control Center move aside if the arrangement landed on them.
        for w in space.windows where w.kind == .launcher || w.kind == .controlCenter { space.makeRoom(for: w.id) }
        changed()
    }

    func savePreset() {
        var s = space
        // Immersive's windows are saved where they were before it (Android 1.6.63).
        s.windows = immersive.home(s.windows).filter { $0.kind != .controlCenter }
        let name = "Layout \(presets.count + 1)"
        presets.insert(SavedLayout(name: name, space: s), at: 0)
        if presets.count > 6 { presets.removeLast() }
        changed()
    }

    func applyPreset(_ index: Int) {
        guard presets.indices.contains(index) else { return }
        let p = presets[index]
        for w in space.windows where w.kind != .controlCenter { close(w.id) }
        for var w in p.space.windows {
            w.id = UUID()
            space.windows.append(w)
            makeHost(w)
        }
        space.focused = space.windows.last?.id
        changed()
    }

    private func makeHost(_ w: SpaceWindow) {
        let size = CGSize(width: w.layoutWidth, height: w.layoutHeight)
        let content: SpaceContent
        switch w.kind {
        case .web(let url):
            let web = WebContent(url: url, desktop: w.desktop)
            if readability { web.web.pageZoom = 4.0 / 3.0 }
            web.onChange = { [weak self, weak web] in
                guard let self = self, let web = web else { return }
                self.webChanged(w.id, web)
            }
            content = web
        case .launcher:
            content = LauncherPanel(sites: LauncherSite.defaults) { [weak self] url in self?.openSite(url) }
        case .pcScreen(let slot):
            let pc = PcScreenContent(slot: slot)
            pc.setReadability(readability)
            pc.onTitle = { [weak self, weak pc] in
                guard let self = self, let pc = pc, let i = self.space.index(w.id) else { return }
                self.space.windows[i].title = pc.title
                self.hosts[w.id]?.setTitle(pc.title)
            }
            content = pc
        case .controlCenter:
            let panel = ControlCenterPanel(controller: self)
            controlPanel = panel
            content = panel
        }
        let host = WindowHost(id: w.id, size: size, content: content, controls: WindowControls.controls(for: w.kind))
        host.setTitle(w.title)
        host.locked = space.locked
        host.onAction = { [weak self] action in self?.windowKey(w.id, action) }
        hosts[w.id] = host
        view.sync(hosts: hosts)
    }

    /// Opens what a launcher tile or a dock pin stands for: a PC screen, PC VR, the iPhone apps page, or a site.
    func openSite(_ url: String) {
        if url == LauncherSite.pcScreen { _ = openPcScreen() }
        else if url == LauncherSite.pcVr { PcVrSession.shared.open() }
        else if url == LauncherSite.iphoneApps {
            // A short page on the glasses and the same words on the phone, where the user reaches for apps.
            _ = openWeb(IPhoneAppsPage.url)
            iphoneAppsShown = true
            AppLog.line("launcher: iPhone apps explained")
        }
        else { _ = openWeb(url) }
    }

    private func webChanged(_ id: UUID, _ web: WebContent) {
        guard let i = space.index(id) else { return }
        hosts[id]?.setTitle(web.title)
        space.windows[i].title = web.title
        if let u = web.currentURL { space.windows[i].kind = .web(url: u) }
        changed()
    }

    /// A window's floating control pressed (Android's WindowControls).
    private func windowKey(_ id: UUID, _ action: WindowControl) {
        guard let host = hosts[id] else { return }
        if action != .move { space.focus(id) }
        AppLog.line("space: window \(space.window(id)?.title ?? ""): \(action.rawValue)")
        switch action {
        case .move: pickUp(id); return
        case .back: host.content.goBack()
        case .reload: host.content.reload()
        case .reset:
            if space.locked { notice(L("Screens locked in place")); return }
            space.reset(id, headYawDeg: viewAim.yawDeg)
            if !tracked { bringFocusedIntoView() }
        case .wide:
            if let web = host.content as? WebContent, let i = space.index(id) {
                space.windows[i].desktop.toggle()
                web.setDesktop(space.windows[i].desktop)
            }
        case .fit: fitVideo(id)
        case .immersive: toggleImmersive(id); return
        case .close: close(id); return
        }
        changed()
    }

    /// Focuses a window without a click (the self-test).
    func focusForTest(_ id: UUID) {
        space.focus(id)
        changed(save: false)
    }

    /// Turns the view to a window and stops head tracking from turning it away (the self-test's screenshot).
    func lookForTest(_ id: UUID) {
        tracking.headTracking = false
        space.focus(id)
        bringFocusedIntoView()
        changed(save: false)
    }

    /// Moves a window clear of the others (the self-test).
    func makeRoomForTest(_ id: UUID) {
        space.makeRoom(for: id)
        changed(save: false)
    }

    /// The host of a window, for the self-test.
    func host(_ id: UUID) -> WindowHost? { hosts[id] }

    /// Points the pointer at [u], [v] on a window (the self-test).
    func aim(at id: UUID, u: Double, v: Double) {
        dockHover = nil
        if flatDrawn, let w = space.window(id) {
            pointer.aim = FlatDesktop.aim(on: w, u: u, v: v)
            hover = FlatDesktop.hit(space, pointer.aim)
            return
        }
        guard let p = space.point(id, u: u, v: v) else { return }
        pointer.aim = SpaceAim.of(p)
        hover = space.hitWithControls(pointer.aim)
    }

    // MARK: Saving

    private struct Saved: Codable {
        var space: SpaceWindows
        var presets: [SavedLayout]
        var tracking: SpaceSettings?
        var readability: Bool?
        var steady: Bool?
        var desktop: Bool?
    }

    private static let key = "space.v1"

    private func changed(save: Bool = true) {
        if let f = space.focused, let w = space.window(f), case .web = w.kind { lastWeb = f }
        controlPanel?.refresh()
        guard save else { return }
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        }
    }

    func saveNow() {
        var s = space
        s.windows = s.windows.filter { $0.kind != .controlCenter }
        if let data = try? JSONEncoder().encode(Saved(space: s, presets: presets, tracking: tracking, readability: readability, steady: steady, desktop: desktop)) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    private func load() {
        if UserDefaults.standard.bool(forKey: "PXRFreshSpace") { return }
        guard let data = UserDefaults.standard.data(forKey: Self.key), let s = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        space = s.space
        presets = s.presets
        if let t = s.tracking { tracking = t }
        readability = s.readability ?? false
        // Steady mode is remembered and comes back on (Android 1.5.2).
        if s.steady == true { DispatchQueue.main.async { self.setSteady(true) } }
        // Desktop mode too, with the windows where they were left.
        if s.desktop == true { DispatchQueue.main.async { self.setDesktop(true, tile: false) } }
    }
}

/// Ten seconds of head-tracked frames, for the log.
struct FrameStats {
    /// The turn between two poses, degrees.
    static func angleDeg(_ a: Quat, _ b: Quat) -> Double {
        let d = min(1, abs(a.w * b.w + a.x * b.x + a.y * b.y + a.z * b.z))
        return 2 * acos(d) * 180 / .pi
    }

    private var start = 0.0
    private var last = 0.0
    private var frames = 0
    private var late = 0
    private var maxGapMs = 0.0
    private var steps = [Double]()

    mutating func add(now: Double, period: Double, stepDeg: Double) {
        if start == 0 || now - last > 1 { self = FrameStats(); start = now; last = now; return }
        let gap = now - last
        last = now
        frames += 1
        if gap > period * 1.5 { late += 1 }
        maxGapMs = max(maxGapMs, gap * 1000)
        steps.append(stepDeg)
        guard now - start >= 10 else { return }
        let sorted = steps.sorted()
        let median = sorted[sorted.count / 2]
        let p99 = sorted[min(sorted.count - 1, sorted.count * 99 / 100)]
        AppLog.line(String(format: "space: frames %.0f s: %d (%.0f/s, period %.1f ms), late %d, longest gap %.0f ms; head step median %.3f, 99%% %.3f, max %.3f deg",
                           now - start, frames, Double(frames) / (now - start), period * 1000, late, maxGapMs, median, p99, sorted.last ?? 0))
        self = FrameStats()
        start = now
        self.last = now
    }
}
