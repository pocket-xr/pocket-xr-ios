import PocketXRCore
import SwiftUI
import UIKit

/// The phone's screen: the Space's preview when no glasses are connected (else a line saying it is on the glasses),
/// the trackpad, and the window and Space keys.
struct PhoneHome: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var space = SpaceController.shared
    @ObservedObject var pcVr = PcVrSession.shared
    @State private var showSettings = UserDefaults.standard.bool(forKey: "PXRShowSettings")
    @State private var showTour = !UserDefaults.standard.bool(forKey: "tour.seen") && !UserDefaults.standard.bool(forKey: "PXRDemo")
    @State private var showGuide = false
    @State private var pocket = false

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Pocket XR").font(.headline)
                Spacer()
                Text(statusLine).font(.caption).foregroundStyle(.secondary)
                if space.recording { Image(systemName: "record.circle.fill").foregroundStyle(.red).accessibilityLabel("Recording") }
                if space.steady { Text("Steady").font(.caption.bold()).foregroundStyle(Color.accentColor) }
                if space.onGlasses {
                    Button { pocket = true } label: { Image(systemName: "iphone.slash") }
                        .accessibilityLabel("Pocket mode")
                }
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
            }
            .padding(.horizontal, 4)
            if model.glassesSetupCard {
                setupCard
            }
            if pcVr.active {
                VStack(spacing: 10) {
                    Label("PC VR", systemImage: "gamecontroller.fill").font(.headline)
                    Text(pcVr.state).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button { pcVr.close() } label: { Label("Back to your Space", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else if space.onGlasses {
                Label("The Space is on your glasses", systemImage: "eyeglasses")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 36)
            } else {
                SpacePreview()
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(alignment: .bottomLeading) {
                        Text("Preview: no glasses connected").font(.caption2).padding(6).foregroundStyle(.white.opacity(0.6))
                    }
            }
            ZStack {
                TrackpadRepresentable()
                KeyCatcherRepresentable(keyboard: space.keyboardOn).frame(width: 1, height: 1).opacity(0.01)
            }
            .frame(maxHeight: .infinity)
            if space.mode != .none {
                Text(modeHint).font(.footnote).foregroundStyle(Color.accentColor)
            }
            keys
        }
        .padding(12)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(model) }
        .sheet(isPresented: $showTour) { TourView() }
        .sheet(isPresented: $showGuide) { ButtonsGuideView() }
        .fullScreenCover(isPresented: $pocket) { PocketModeView() }
        .onChange(of: space.onGlasses) { _, on in
            // Android 1.6.38: the first time the trackpad is used with the Space up, it shows what each button does.
            if on, !showTour, !UserDefaults.standard.bool(forKey: ButtonsGuideView.seenKey), !UserDefaults.standard.bool(forKey: "PXRDemo") {
                showGuide = true
            }
        }
    }

    private var statusLine: String {
        let p = model.probe
        if p.link == .streaming { return String(format: L("Head tracking %@ Hz"), "\(Int(p.imuRateHz))") }
        // 0.2.1: say so once the probe has stopped finding a link, rather than looking as if it were still connecting.
        if model.display.connected && p.noLink {
            return L("Glasses connected. Head tracking on iPhone and iPad needs XREAL One glasses; the Space stays still.")
        }
        return L(model.display.connected ? "Glasses connected, no head tracking" : "No glasses")
    }

    /// 0.2.1 (Android 1.1.9's glasses setup page): the One family's steps, on the phone the first time a One is found.
    /// A card in the page, not a sheet, so it never fights the tour or the buttons guide for the screen.
    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L(GlassesSetup.cardTitle), systemImage: "eyeglasses").font(.subheadline.bold())
            ForEach(GlassesSetup.oneSteps.prefix(2), id: \.self) { Text(L($0)).font(.footnote) }
            Text(L(GlassesSetup.oneCheck)).font(.footnote).foregroundStyle(.secondary)
            Button(L("Got it")) {
                UserDefaults.standard.set(true, forKey: GlassesSetup.seenKey)
                model.glassesSetupCard = false
                AppLog.line("glasses: setup card closed")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }

    private var modeHint: String {
        switch space.mode {
        case .move: return L("Drag to move the window. Tap to finish.")
        case .resize: return L("Drag to resize the window. Tap to finish.")
        case .depth: return L("Drag up to push the window back, down to pull it closer. Tap to finish.")
        case .moveAll: return L("Drag to move every window, pinch to resize them all. Tap to finish.")
        case .none: return ""
        }
    }

    private var keys: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                key("square.grid.2x2", "Apps") { _ = space.openLauncher() }
                key("switch.2", "Control") { _ = space.openControlCenter() }
                key("keyboard", "Keyboard", on: space.keyboardOn) { space.keyboardOn.toggle() }
                key("chevron.backward", "Back") { space.back() }
                key("scope", "Recentre") { space.recentre() }
            }
            HStack(spacing: 8) {
                key("arrow.up.and.down.and.arrow.left.and.right", "Move", on: space.mode == .move) { space.setMode(.move) }
                key("arrow.up.left.and.arrow.down.right", "Resize", on: space.mode == .resize) { space.setMode(.resize) }
                key("square.3.layers.3d", "Depth", on: space.mode == .depth) { space.setMode(.depth) }
                key(space.space.locked ? "lock.fill" : "lock.open", "Lock", on: space.space.locked) { space.setLocked(!space.space.locked) }
                key("dot.radiowaves.up.forward", "Pointer", on: space.spatialMouse) {
                    space.spatialMouse.toggle()
                    SpatialMouse.shared.set(space.spatialMouse)
                }
            }
        }
    }

    private func key(_ symbol: String, _ title: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                Text(L(title)).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(on ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// The phone's root: forwards a hardware keyboard's keys to the Space when nothing else takes them.
final class PhoneHostingController: UIHostingController<AnyView> {
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        // While the key catcher has the focus, iOS gives it the typed text, Return, Tab and Backspace itself; only
        // the keys that type nothing are taken here.
        let catcherTypes = KeyCatcher.current?.isFirstResponder == true
        for press in presses {
            guard let k = press.key else { continue }
            if catcherTypes {
                if let name = Self.names[k.keyCode], !Self.typed.contains(k.keyCode) {
                    SpaceController.shared.key(name)
                    handled = true
                }
                continue
            }
            if let name = Self.names[k.keyCode] {
                SpaceController.shared.key(name)
                handled = true
            } else if !k.characters.isEmpty, k.modifierFlags.intersection([.command, .control]).isEmpty {
                SpaceController.shared.type(k.characters)
                handled = true
            }
        }
        if !handled { super.pressesBegan(presses, with: event) }
    }

    /// Keys that reach the key catcher as text (insertText or deleteBackward).
    static let typed: Set<UIKeyboardHIDUsage> = [.keyboardReturnOrEnter, .keyboardDeleteOrBackspace, .keyboardTab]

    static let names: [UIKeyboardHIDUsage: String] = [
        .keyboardReturnOrEnter: "Enter", .keyboardDeleteOrBackspace: "Backspace", .keyboardTab: "Tab",
        .keyboardEscape: "Escape", .keyboardUpArrow: "ArrowUp", .keyboardDownArrow: "ArrowDown",
        .keyboardLeftArrow: "ArrowLeft", .keyboardRightArrow: "ArrowRight", .keyboardPageUp: "PageUp",
        .keyboardPageDown: "PageDown",
    ]
}

/// What the trackpad and its buttons do (Android 1.6.38's trackpad guide): once, the first time the Space is on the
/// glasses, and from Settings any time.
struct ButtonsGuideView: View {
    static let seenKey = "guide.buttons.seen"
    @Environment(\.dismiss) private var dismiss

    static let rows: [(symbol: String, title: String, text: String)] = [
        ("hand.point.up.left", "Trackpad", "Slide to move the dot, tap to click"),
        ("square.grid.2x2", "Apps", "Open or close the launcher: sites, search and PC screens"),
        ("switch.2", "Control", "Open the Control Center: arrange, Steady mode, Record and layouts"),
        ("keyboard", "Keyboard", "Type into the window"),
        ("chevron.backward", "Back", "Back in the window you point at"),
        ("scope", "Recentre", "Bring everything in front of you"),
        ("arrow.up.and.down.and.arrow.left.and.right", "Move", "Drag to move the window. Tap to finish."),
        ("arrow.up.left.and.arrow.down.right", "Resize", "Drag to resize the window. Tap to finish."),
        ("square.3.layers.3d", "Depth", "Drag up to push the window back, down to pull it closer. Tap to finish."),
        ("lock.open", "Lock", "Lock the windows in place"),
        ("dot.radiowaves.up.forward", "Pointer", "Aim the phone to move the dot"),
    ]

    var body: some View {
        NavigationStack {
            List {
                ForEach(Self.rows.indices, id: \.self) { i in
                    let r = Self.rows[i]
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: r.symbol).font(.title3).frame(width: 30).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L(r.title)).font(.headline)
                            Text(L(r.text)).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .navigationTitle("What the buttons do")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .onDisappear { UserDefaults.standard.set(true, forKey: Self.seenKey) }
    }
}
