import CoreMotion
import GameController
import PocketXRCore
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The phone as a trackpad: one finger moves the pointer, a tap clicks, two fingers scroll, a pinch resizes the
/// focused window, three-finger swipes go between windows (left, right), open the launcher (up) and the Control
/// Center (down). A press that starts on a window's Move pill drags the window; a click on the pill picks it up.
final class TrackpadView: UIView, UIGestureRecognizerDelegate {
    private var lastOne = CGPoint.zero
    private var lastTwo = CGPoint.zero
    private var lastScale: CGFloat = 1
    /// 0.2.1: the press now held past the long-press time (TrackpadPress): when it began, whether the pointer moved,
    /// whether it picked a window up.
    private var pressBeganAt = 0.0
    private var pressMoved = false
    private var pressPicked = false
    private let hint = UILabel()
    /// The pad's art (Android's TrackpadViews): a navy panel with a fine dot grid, and a soft blue light under each
    /// finger. Drawing only: the gesture recognisers below are what the trackpad does.
    private let glowLayer = CALayer()
    private var glows = [ObjectIdentifier: CAGradientLayer]()
    private static let glowRadius: CGFloat = 52

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        layer.cornerRadius = 28
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.08).cgColor
        glowLayer.masksToBounds = true
        glowLayer.cornerRadius = 28
        glowLayer.cornerCurve = .continuous
        layer.addSublayer(glowLayer)
        isMultipleTouchEnabled = true
        // The pad as one element for VoiceOver, named as before; the small word at its foot is for the eye.
        isAccessibilityElement = true
        accessibilityLabel = L("Trackpad")
        accessibilityHint = L("Slide to move the dot, tap to click")
        accessibilityTraits = .allowsDirectInteraction
        hint.text = L("Trackpad")
        hint.textColor = UIColor.white.withAlphaComponent(0.18)
        hint.font = .systemFont(ofSize: 12, weight: .semibold)
        hint.isAccessibilityElement = false
        hint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hint)
        NSLayoutConstraint.activate([hint.centerXAnchor.constraint(equalTo: centerXAnchor),
                                     hint.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)])

        // Watches fingers for the light only; it never recognises, never blocks the others and never delays touches.
        let watcher = TouchWatcher { [weak self] touches, phase in self?.light(touches, phase) }
        addGestureRecognizer(watcher)

        let one = UIPanGestureRecognizer(target: self, action: #selector(onePan(_:)))
        one.minimumNumberOfTouches = 1
        one.maximumNumberOfTouches = 1
        let two = UIPanGestureRecognizer(target: self, action: #selector(twoPan(_:)))
        two.minimumNumberOfTouches = 2
        two.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
        let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
        let press = UILongPressGestureRecognizer(target: self, action: #selector(press(_:)))
        press.minimumPressDuration = TrackpadPress.pickUpS
        press.allowableMovement = 8
        for r in [one, two, pinch, tap, press] as [UIGestureRecognizer] {
            r.delegate = self
            addGestureRecognizer(r)
        }
        for d in [UISwipeGestureRecognizer.Direction.left, .right, .up, .down] {
            let s = UISwipeGestureRecognizer(target: self, action: #selector(swipe(_:)))
            s.numberOfTouchesRequired = 3
            s.direction = d
            s.delegate = self
            addGestureRecognizer(s)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glowLayer.frame = bounds
        CATransaction.commit()
    }

    /// The panel: navy, a little lighter at the top, a dot every 22 pt and a brighter dot in the middle.
    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let shape = UIBezierPath(roundedRect: bounds, cornerRadius: 28)
        ctx.saveGState()
        shape.addClip()
        let colours = [UIColor(red: 0.105, green: 0.122, blue: 0.161, alpha: 1).cgColor,
                       UIColor(red: 0.071, green: 0.082, blue: 0.110, alpha: 1).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: bounds.height), options: [])
        }
        let step: CGFloat = 22
        let r: CGFloat = 1.1
        let cols = Int((bounds.width - 2 * step) / step)
        let rows = Int((bounds.height - 2 * step) / step)
        if cols > 0, rows > 0 {
            let x0 = (bounds.width - CGFloat(cols) * step) / 2
            let y0 = (bounds.height - CGFloat(rows) * step) / 2
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.13).cgColor)
            for i in 0...cols {
                for j in 0...rows {
                    ctx.fillEllipse(in: CGRect(x: x0 + CGFloat(i) * step - r, y: y0 + CGFloat(j) * step - r, width: 2 * r, height: 2 * r))
                }
            }
        }
        ctx.setFillColor(UIColor.white.withAlphaComponent(0.35).cgColor)
        ctx.fillEllipse(in: CGRect(x: bounds.midX - 2, y: bounds.midY - 2, width: 4, height: 4))
        ctx.restoreGState()
    }

    /// The soft blue light under each finger: on at once, following the finger, fading out when it lifts.
    private func light(_ touches: Set<UITouch>, _ phase: UITouch.Phase) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for t in touches {
            let key = ObjectIdentifier(t)
            let p = t.location(in: self)
            let d = Self.glowRadius * 2
            switch phase {
            case .began:
                let g = CAGradientLayer()
                g.type = .radial
                g.startPoint = CGPoint(x: 0.5, y: 0.5)
                g.endPoint = CGPoint(x: 1, y: 1)
                let blue = UIColor(Look.accent)
                g.colors = [blue.withAlphaComponent(0.42).cgColor, blue.withAlphaComponent(0.12).cgColor, blue.withAlphaComponent(0).cgColor]
                g.locations = [0, 0.45, 1]
                g.frame = CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)
                glowLayer.addSublayer(g)
                glows[key]?.removeFromSuperlayer()
                glows[key] = g
            case .moved:
                glows[key]?.frame = CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)
            default:
                guard let g = glows.removeValue(forKey: key) else { continue }
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1
                fade.toValue = 0
                fade.duration = 0.35
                g.opacity = 0
                g.add(fade, forKey: "fade")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { g.removeFromSuperlayer() }
            }
        }
        CATransaction.commit()
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // Two-finger scroll and pinch together; a press and the one-finger pan together (press then drag a window).
        let pair: Set<ObjectIdentifier> = [ObjectIdentifier(type(of: g)), ObjectIdentifier(type(of: other))]
        return pair == [ObjectIdentifier(UIPanGestureRecognizer.self), ObjectIdentifier(UIPinchGestureRecognizer.self)]
            || pair == [ObjectIdentifier(UIPanGestureRecognizer.self), ObjectIdentifier(UILongPressGestureRecognizer.self)]
    }

    @objc private func onePan(_ g: UIPanGestureRecognizer) {
        let p = g.translation(in: self)
        switch g.state {
        case .began:
            lastOne = p
            // The pan begins only once the finger has moved, so a press that sees this was a drag, not a tap.
            pressMoved = true
        case .changed:
            SpaceController.shared.pointerMove(dx: Double(p.x - lastOne.x), dy: Double(p.y - lastOne.y), speed: 1.2)
            lastOne = p
        case .ended, .cancelled, .failed:
            SpaceController.shared.pressEnded()
        default: break
        }
    }

    @objc private func twoPan(_ g: UIPanGestureRecognizer) {
        let p = g.translation(in: self)
        switch g.state {
        case .began:
            lastTwo = p
        case .changed:
            // Natural scrolling: fingers up move the page up, so it scrolls down.
            SpaceController.shared.scroll(dx: Double(lastTwo.x - p.x) * 2.5, dy: Double(lastTwo.y - p.y) * 2.5)
            lastTwo = p
        default: break
        }
    }

    @objc private func pinch(_ g: UIPinchGestureRecognizer) {
        switch g.state {
        case .began:
            lastScale = g.scale
            SpaceController.shared.pinching = true
        case .changed:
            SpaceController.shared.pinch(scaleChange: Double(g.scale / max(lastScale, 0.01)))
            lastScale = g.scale
        case .ended, .cancelled, .failed:
            SpaceController.shared.pinching = false
        default: break
        }
    }

    @objc private func tap(_ g: UITapGestureRecognizer) {
        if g.state == .ended { SpaceController.shared.click() }
    }

    @objc private func press(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            pressBeganAt = CACurrentMediaTime() - g.minimumPressDuration
            pressMoved = false
            pressPicked = SpaceController.shared.pressBegan()
            // 0.2.1: the tick only when a window is picked up, so it no longer suggests a click that never came.
            if pressPicked { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        case .ended:
            SpaceController.shared.pressEnded()
            // 0.2.1: a slow tap is the long press's, not the tap recogniser's; click for it (TrackpadPress).
            let held = CACurrentMediaTime() - pressBeganAt
            if TrackpadPress.clicks(heldS: held, moved: pressMoved, pickedWindow: pressPicked) {
                AppLog.line(String(format: "trackpad: a %.2f s press clicked", held))
                SpaceController.shared.click()
            }
        case .cancelled:
            SpaceController.shared.pressEnded()
        default: break
        }
    }

    @objc private func swipe(_ g: UISwipeGestureRecognizer) {
        SpaceController.shared.swipe(g.direction)
    }
}

/// Sees every finger on the trackpad, for its light, and nothing more: it stays possible until the fingers lift, and
/// can neither stop nor be stopped by the trackpad's own recognisers, so what the trackpad does is unchanged.
final class TouchWatcher: UIGestureRecognizer {
    private let report: (Set<UITouch>, UITouch.Phase) -> Void
    private var down = 0

    init(report: @escaping (Set<UITouch>, UITouch.Phase) -> Void) {
        self.report = report
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        down += touches.count
        report(touches, .began)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { report(touches, .moved) }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lifted(touches, .ended) }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lifted(touches, .cancelled) }

    private func lifted(_ touches: Set<UITouch>, _ phase: UITouch.Phase) {
        report(touches, phase)
        down = max(0, down - touches.count)
        // All fingers up: finish, so the next touch starts afresh.
        if down == 0 { state = .failed }
    }

    override func reset() {
        super.reset()
        down = 0
    }
}

/// Catches typing for the focused window. It takes the phone's keyboard focus after every click, so a web page's
/// text field never brings up iOS's keyboard by itself; the keyboard shows only while the Keyboard button is on
/// (Mike, 22 Nov 2026). A hardware keyboard types through it too.
final class KeyCatcher: UIView, UIKeyInput {
    static weak var current: KeyCatcher?

    var hasText: Bool { true }
    override var canBecomeFirstResponder: Bool { true }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no

    /// The phone's keyboard is shown (the Keyboard button), else focus is held with no keyboard on screen.
    var showsKeyboard = false {
        didSet {
            guard showsKeyboard != oldValue else { return }
            if isFirstResponder { reloadInputViews() } else { takeFocus() }
        }
    }

    private let noKeyboard = UIView(frame: .zero)

    override var inputView: UIView? { showsKeyboard ? nil : noKeyboard }

    /// Takes the keyboard focus back, from a web page that took it on a click.
    func takeFocus() {
        if !isFirstResponder { becomeFirstResponder() }
    }

    func insertText(_ text: String) {
        switch text {
        case "\n": SpaceController.shared.key("Enter")
        case "\t": SpaceController.shared.key("Tab")
        default: SpaceController.shared.type(text)
        }
    }

    /// Command V on a hardware keyboard.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(paste(_:)) ? UIPasteboard.general.hasStrings : super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        if let text = UIPasteboard.general.string { SpaceController.shared.paste(text) }
    }

    func deleteBackward() { SpaceController.shared.key("Backspace") }

    /// The keyboard's shortcut row: Esc, Tab and the arrows, and Done.
    private lazy var shortcuts: UIView = {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        func item(_ title: String, _ key: String) -> UIBarButtonItem {
            UIBarButtonItem(title: title, primaryAction: UIAction { _ in SpaceController.shared.key(key) })
        }
        bar.items = [item("Esc", "Escape"), item("Tab", "Tab"), .flexibleSpace(), item("←", "ArrowLeft"), item("↑", "ArrowUp"),
                     item("↓", "ArrowDown"), item("→", "ArrowRight"), .flexibleSpace(),
                     UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in SpaceController.shared.keyboardOn = false })]
        return bar
    }()

    override var inputAccessoryView: UIView? { showsKeyboard ? shortcuts : nil }
}

/// The Spatial Mouse: point the phone like a laser; its turn moves the pointer.
@MainActor
final class SpatialMouse {
    static let shared = SpatialMouse()
    private let motion = CMMotionManager()
    private(set) var running = false

    func set(_ on: Bool) {
        guard on != running, motion.isDeviceMotionAvailable else { return }
        running = on
        if on {
            motion.deviceMotionUpdateInterval = 1.0 / 120
            motion.startDeviceMotionUpdates(to: .main) { m, _ in
                guard let r = m?.rotationRate else { return }
                // Held like a remote, top forward: turning left is +z, tilting the top up is +x. Degrees to
                // trackpad points so the pointer follows the phone's aim one to one.
                let dt = 1.0 / 120
                let k = SpacePointer.pointsPerDeg * 180 / .pi * dt
                MainActor.assumeIsolated {
                    SpaceController.shared.pointerMove(dx: -r.z * k, dy: -r.x * k)
                }
            }
        } else {
            motion.stopDeviceMotionUpdates()
        }
    }
}

/// A Bluetooth or USB mouse moves the same pointer: left click clicks, the wheel scrolls.
@MainActor
final class MouseInput {
    static let shared = MouseInput()

    func start() {
        NotificationCenter.default.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { n in
            guard let mouse = n.object as? GCMouse else { return }
            MainActor.assumeIsolated { MouseInput.shared.attach(mouse) }
        }
        for m in GCMouse.mice() { attach(m) }
    }

    private func attach(_ mouse: GCMouse) {
        AppLog.line("input: mouse connected")
        guard let input = mouse.mouseInput else { return }
        input.mouseMovedHandler = { _, dx, dy in
            DispatchQueue.main.async { MainActor.assumeIsolated { SpaceController.shared.pointerMove(dx: Double(dx), dy: Double(-dy)) } }
        }
        input.leftButton.pressedChangedHandler = { _, _, pressed in
            if pressed { DispatchQueue.main.async { MainActor.assumeIsolated { SpaceController.shared.click() } } }
        }
        input.scroll.valueChangedHandler = { _, x, y in
            DispatchQueue.main.async { MainActor.assumeIsolated { SpaceController.shared.scroll(dx: Double(-x) * 20, dy: Double(-y) * 20) } }
        }
    }
}

// MARK: - SwiftUI wrappers

struct TrackpadRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> TrackpadView { TrackpadView() }
    func updateUIView(_ uiView: TrackpadView, context: Context) {}
}

/// Hosts the Space's view on the phone when no glasses are connected.
struct SpacePreview: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .black
        v.clipsToBounds = true
        DispatchQueue.main.async { SpaceController.shared.attachPreview(v) }
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    static func dismantleUIView(_ uiView: UIView, coordinator: ()) {
        SpaceController.shared.attachPreview(nil)
    }
}

struct KeyCatcherRepresentable: UIViewRepresentable {
    var keyboard: Bool

    func makeUIView(context: Context) -> KeyCatcher {
        let v = KeyCatcher()
        KeyCatcher.current = v
        DispatchQueue.main.async { v.takeFocus() }
        return v
    }

    func updateUIView(_ v: KeyCatcher, context: Context) {
        let on = keyboard
        DispatchQueue.main.async { v.showsKeyboard = on }
    }
}
