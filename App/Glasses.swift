import Combine
import SwiftUI
import UIKit
import PocketXRCore

/// What iOS says about the external display (the glasses), for the phone screen and the report.
struct DisplayInfo: Codable, Equatable {
    var connected = false
    var widthPt = 0.0
    var heightPt = 0.0
    var scale = 0.0
    var nativeWidth = 0.0
    var nativeHeight = 0.0
    var maxFps = 0
    var modes = [String]()
    var currentMode = ""

    static func of(_ screen: UIScreen) -> DisplayInfo {
        var d = DisplayInfo()
        d.connected = true
        d.widthPt = screen.bounds.width
        d.heightPt = screen.bounds.height
        d.scale = screen.scale
        d.nativeWidth = screen.nativeBounds.width
        d.nativeHeight = screen.nativeBounds.height
        d.maxFps = screen.maximumFramesPerSecond
        d.modes = ScreenModes.names(screen.availableModes.map { $0.size })
        if let m = screen.currentMode { d.currentMode = ScreenModes.name(m.size) }
        return d
    }
}

/// Shared between the two scenes.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var display = DisplayInfo()
    @Published var probe = ProbeState()
    @Published var sideBySide = false
    /// The glasses show the probe's test picture instead of the Space.
    @Published var testPicture = UserDefaults.standard.bool(forKey: "PXRTestPicture")
    /// 0.2.1: the phone shows the One family's setup card (Follow mode, not Anchor; Stabilizer off) until it is closed.
    @Published var glassesSetupCard = false

    private init() {
        Probe.shared.onChange = { [weak self] s in self?.probe = s }
    }

    // MARK: The glasses' screen resolution (17 Dec 2026)

    static let screenModeKey = "glasses.screenMode"

    /// The screen size picked in Settings ("1920x1080"), or nil for iOS's own choice.
    @Published var screenMode = UserDefaults.standard.string(forKey: AppModel.screenModeKey)

    /// Picks the glasses' (or monitor's) screen size, kept for next time; nil goes back to iOS's choice.
    func setScreenMode(_ name: String?) {
        screenMode = name
        UserDefaults.standard.set(name, forKey: Self.screenModeKey)
        guard let screen = GlassesSceneDelegate.screen else { return }
        GlassesSceneDelegate.applyMode(screen)
        // The scene takes the new size a moment later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, let s = GlassesSceneDelegate.screen else { return }
            self.display = DisplayInfo.of(s)
            AppLog.line("glasses: screen now \(self.display.currentMode), \(Int(self.display.widthPt))x\(Int(self.display.heightPt)) pt")
        }
    }
}

/// The glasses' scene: iOS gives it the external display while Pocket XR is in front on the phone.
final class GlassesSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    /// The external screen while it is connected, for the resolution picker.
    static weak var screen: UIScreen?

    /// Sets the screen to the size picked in Settings when it offers it, or back to its preferred mode.
    static func applyMode(_ screen: UIScreen) {
        let want = UserDefaults.standard.string(forKey: AppModel.screenModeKey)
        let mode = want.flatMap { w in screen.availableModes.first { ScreenModes.name($0.size) == w } } ?? screen.preferredMode
        guard let mode, screen.currentMode != mode else { return }
        AppLog.line("glasses: screen mode \(ScreenModes.name(mode.size))\(want == nil ? " (iOS's choice)" : "")")
        screen.currentMode = mode
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let screen = windowScene.screen
        Self.screen = screen
        Self.applyMode(screen)
        let info = DisplayInfo.of(screen)
        AppLog.line("glasses: external display connected, \(Int(info.widthPt))x\(Int(info.heightPt)) pt at \(info.scale)x, native \(Int(info.nativeWidth))x\(Int(info.nativeHeight)), \(info.maxFps) fps, modes \(info.modes.joined(separator: " ")), current \(info.currentMode)")
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = GlassesRootController()
        window.isHidden = false
        self.window = window
        AppModel.shared.display = info
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        AppLog.line("glasses: external display gone")
        AppModel.shared.display = DisplayInfo()
        Self.screen = nil
        UIApplication.shared.isIdleTimerDisabled = false
        SpaceController.shared.attachGlasses(nil)
        window = nil
    }
}

/// What the glasses show: the Space, or the probe's test picture when asked for.
final class GlassesRootController: UIViewController {
    private let spaceContainer = UIView()
    private var picture: UIHostingController<AnyView>?
    private var watch: AnyCancellable?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        spaceContainer.frame = view.bounds
        spaceContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(spaceContainer)
        SpaceController.shared.view.fovYDeg = GlassesOptics.auraFovYDeg
        SpaceController.shared.attachGlasses(spaceContainer)
        watch = AppModel.shared.$testPicture.sink { [weak self] on in self?.showPicture(on) }
    }

    private func showPicture(_ on: Bool) {
        if on, picture == nil {
            let h = UIHostingController(rootView: AnyView(GlassesView().environmentObject(AppModel.shared)))
            addChild(h)
            h.view.frame = view.bounds
            h.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(h.view)
            h.didMove(toParent: self)
            picture = h
        } else if !on, let h = picture {
            h.willMove(toParent: nil)
            h.view.removeFromSuperview()
            h.removeFromParent()
            picture = nil
        }
    }
}

/// The test picture on the glasses: a grid to the edges, the size iOS reports, and a panel that the head's turn moves
/// the other way, as a held-still window would. Drawn twice, once per eye, when the display is side by side (wider
/// than 3:1) or side by side is switched on.
struct GlassesView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        GeometryReader { geo in
            let sbs = model.sideBySide || geo.size.width / max(geo.size.height, 1) > 3
            TimelineView(.animation) { _ in
                let q = Probe.shared.view()
                HStack(spacing: 0) {
                    if sbs {
                        GlassesPicture(size: CGSize(width: geo.size.width / 2, height: geo.size.height), head: q, probe: model.probe, eye: "left")
                        GlassesPicture(size: CGSize(width: geo.size.width / 2, height: geo.size.height), head: q, probe: model.probe, eye: "right")
                    } else {
                        GlassesPicture(size: geo.size, head: q, probe: model.probe, eye: nil)
                    }
                }
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
    }
}

struct GlassesPicture: View {
    let size: CGSize
    let head: Quat
    let probe: ProbeState
    let eye: String?

    /// The Aura's horizontal field of view is about 70 degrees in its widest mode; near enough for a test picture.
    static let fovDeg = 46.0

    var body: some View {
        let pxPerDeg = size.width / Self.fovDeg
        let forward = head.rotate(SIMD3(0, 0, -1))
        let yaw = head.yaw * 180 / .pi
        let pitch = asin(max(-1, min(1, forward.y))) * 180 / .pi
        ZStack {
            Canvas { ctx, sz in
                let grid = Path { p in
                    for i in 0...10 {
                        let x = sz.width * CGFloat(i) / 10
                        p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: sz.height))
                        let y = sz.height * CGFloat(i) / 10
                        p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: sz.width, y: y))
                    }
                }
                ctx.stroke(grid, with: .color(.white.opacity(0.18)), lineWidth: 1)
                ctx.stroke(Path(CGRect(origin: .zero, size: sz).insetBy(dx: 1, dy: 1)), with: .color(.white.opacity(0.7)), lineWidth: 2)
            }
            VStack(spacing: 6) {
                Text("Pocket XR").font(.system(size: size.height * 0.05, weight: .semibold))
                Text("Glasses test picture\(eye.map { ", \($0) eye" } ?? "")").font(.system(size: size.height * 0.03))
                Text("\(Int(size.width))x\(Int(size.height)) pt drawn").font(.system(size: size.height * 0.025)).opacity(0.7)
                Text(probe.link == .streaming ? String(format: "Head tracking: %.0f Hz, yaw %.1f°, pitch %.1f°", probe.imuRateHz, yaw, pitch)
                     : probe.noLink ? "Head tracking: none (XREAL One family only)" : "Head tracking: no sensor stream (\(probe.link.rawValue))")
                    .font(.system(size: size.height * 0.025)).opacity(0.7)
            }
            .foregroundStyle(.white)
            .offset(y: -size.height * 0.3)
            RoundedRectangle(cornerRadius: size.height * 0.03)
                .fill(Color(red: 0.08, green: 0.1, blue: 0.16).opacity(0.9))
                .overlay(RoundedRectangle(cornerRadius: size.height * 0.03).stroke(Color(red: 0.35, green: 0.58, blue: 1), lineWidth: 3))
                .overlay(Text("A window held in place").font(.system(size: size.height * 0.035)).foregroundStyle(.white))
                .frame(width: size.width * 0.36, height: size.height * 0.32)
                .offset(x: CGFloat(yaw) * pxPerDeg, y: CGFloat(pitch) * pxPerDeg + size.height * 0.08)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

/// Screen sizes as names ("1920x1080"), each once, largest first.
enum ScreenModes {
    static func name(_ size: CGSize) -> String { "\(Int(size.width))x\(Int(size.height))" }

    static func names(_ sizes: [CGSize]) -> [String] {
        var seen = Set<String>()
        return sizes.sorted { $0.width * $0.height > $1.width * $1.height }.map { Self.name($0) }.filter { seen.insert($0).inserted }
    }
}
