import PocketXRCore
import SwiftUI
import UIKit

/// What the phone's screen can open over itself. The quick-action sheet asks for these; one sheet at a time, so the
/// sheet closes first and the next opens when it has gone.
enum PhoneSheet {
    case settings, wallpaper, pocket, guide, check, iphoneApps, myFiles
}

/// The phone's screen: a header (menu, status, Keyboard), the Space's preview when no glasses are connected (else a
/// card saying it is on the glasses), the trackpad and the key bar. On a wide screen (an iPad, a phone on its side, the
/// iPhone Duo open) it splits in two either side of the middle: controls on one side, the trackpad on the other.
struct PhoneHome: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var space = SpaceController.shared
    @ObservedObject var pcVr = PcVrSession.shared
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var showSettings = UserDefaults.standard.bool(forKey: "PXRShowSettings")
    @State private var showTour = !UserDefaults.standard.bool(forKey: "tour.seen") && !UserDefaults.standard.bool(forKey: "PXRDemo")
    @State private var showGuide = false
    @State private var pocket = false
    // The screenshots workflow opens these with launch arguments, as it does Settings.
    @State private var showQuick = UserDefaults.standard.bool(forKey: "PXRShowQuickActions")
    @State private var showWallpaper = UserDefaults.standard.bool(forKey: "PXRShowWallpaper")
    @State private var showCheck = false
    @State private var showMyFiles = false
    @State private var pending: PhoneSheet?
    @State private var windowSize = CGSize.zero
    @State private var localNetworkHelpHidden = false

    private enum PageLayout { case column, sideBySide, stacked }

    var body: some View {
        GeometryReader { g in
            let layout = layoutShape(g.size)
            Group {
                switch layout {
                case .sideBySide:
                    FoldSplit(axis: .horizontal, windowSize: windowSize) { controlsPane(width: g.size.width / 2) } second: { trackpadPane }
                case .stacked:
                    FoldSplit(axis: .vertical, windowSize: windowSize) { controlsPane(width: g.size.width) } second: { trackpadPane }
                case .column:
                    column(previewHeight: min(g.size.width * 9 / 16, g.size.height * 0.28))
                }
            }
        }
        .padding(12)
        .background(WindowSizeReader(size: $windowSize))
        .themedPage()
        .sheet(isPresented: $showQuick, onDismiss: runPending) {
            QuickActionsSheet(openSheet: openSheet) { showQuick = false }.environmentObject(model)
        }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(model) }
        .sheet(isPresented: $showWallpaper) { WallpaperSheet() }
        .sheet(isPresented: $showCheck) { SetupCheckView().environmentObject(model) }
        .sheet(isPresented: $showTour) { TourView() }
        .sheet(isPresented: $showGuide) { ButtonsGuideView() }
        .sheet(isPresented: $space.iphoneAppsShown) { IPhoneAppsView() }
        .sheet(isPresented: $showMyFiles) { MyFilesView() }
        .fullScreenCover(isPresented: $pocket) { PocketModeView() }
        .onChange(of: space.onGlasses) { _, on in
            // Android 1.6.38: the first time the trackpad is used with the Space up, it shows what each button does.
            if on, !showTour, !UserDefaults.standard.bool(forKey: ButtonsGuideView.seenKey), !UserDefaults.standard.bool(forKey: "PXRDemo") {
                showGuide = true
            }
        }
    }

    /// From the space the page has, never the device's name: wider than tall and roomy splits side by side (a phone on
    /// its side, an iPad, the iPhone Duo open); regular width but taller than wide splits top and bottom (an iPad or
    /// the Duo open, upright); anything narrower (a phone, the Duo closed) is one column.
    private func layoutShape(_ size: CGSize) -> PageLayout {
        if size.width > size.height, size.width >= 600 { return .sideBySide }
        if hSize == .regular, size.width >= 600 { return .stacked }
        return .column
    }

    // MARK: Layouts

    private func column(previewHeight: CGFloat) -> some View {
        VStack(spacing: 10) {
            header
            if model.glassesSetupCard { setupCard }
            if showLocalNetworkHelp { localNetworkCard }
            stage(previewHeight: previewHeight)
            trackpad
            keyBar
        }
    }

    /// The controls' half of a split screen: everything but the trackpad, the quick actions laid out in full.
    private func controlsPane(width: CGFloat) -> some View {
        VStack(spacing: 10) {
            header
            ScrollView {
                VStack(spacing: 10) {
                    if model.glassesSetupCard { setupCard }
                    if showLocalNetworkHelp { localNetworkCard }
                    stage(previewHeight: 220)
                    keyBar
                    // A full row of tiles across a wide pane (an iPad), four across a narrower one (the Duo's half).
                    QuickActions(openSheet: openSheet, close: {}, columns: width >= 900 ? 8 : 4)
                }
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            // Fades out at the pane's edge, so what is below reads as more to scroll to, not cut off.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
                }
            }
        }
    }

    private var trackpadPane: some View { trackpad }

    // MARK: Parts

    /// Android's trackpad header: the menu at the start, the status in the middle (a tap opens the glasses check), the
    /// Keyboard pill at the end.
    private var header: some View {
        HStack(spacing: 10) {
            Button { showQuick = true } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 40, height: 40)
                    .background(Theme.card, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.rim, lineWidth: 1))
            }
            .buttonStyle(PressScale())
            .accessibilityLabel(L("Menu"))
            Spacer(minLength: 4)
            Button { showCheck = true } label: {
                VStack(spacing: 1) {
                    HStack(spacing: 6) {
                        Text("Pocket XR").font(.headline).foregroundStyle(Theme.ink)
                        if space.recording {
                            Image(systemName: "record.circle.fill").foregroundStyle(Theme.recording).accessibilityLabel(L("Recording"))
                        }
                        if space.steady {
                            Text(L("Steady")).font(.caption.bold()).foregroundStyle(Theme.chosenInk)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Theme.chosenFill, in: Capsule())
                        }
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Theme.ink3)
                    }
                    Text(statusLine).font(.caption).foregroundStyle(Theme.ink2).lineLimit(1).minimumScaleFactor(0.8).truncationMode(.tail)
                }
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(L("Glasses setup check"))
            Spacer(minLength: 4)
            // iOS's own Paste button (a tester, 30 Dec 2026): it hands the text over without asking each time.
            if space.keyboardOn {
                PasteButton(payloadType: String.self) { strings in
                    let text = strings.joined(separator: "\n")
                    DispatchQueue.main.async { SpaceController.shared.paste(text) }
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.capsule)
                .tint(Theme.accent)
            }
            PillButton(symbol: "keyboard", title: L("Keyboard"), on: space.keyboardOn) { space.keyboardOn.toggle() }
        }
    }

    /// Above the trackpad: PC VR while it runs, else the mode picker (Space, Steady, Desktop) over a card while the
    /// Space is on the glasses, or over the Space's preview.
    /// Wallpaper is one tap from here either way (owner: wallpapers were too hard to find).
    @ViewBuilder
    private func stage(previewHeight: CGFloat) -> some View {
        if pcVr.active {
            VStack(spacing: 10) {
                Label("PC VR", systemImage: "gamecontroller.fill").font(.headline).foregroundStyle(Theme.ink)
                Text(pcVr.state).font(.subheadline).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
                PillButton(symbol: "arrow.uturn.backward", title: L("Back to your Space"), prominent: true) { pcVr.close() }
            }
            .frame(maxWidth: .infinity, minHeight: 120)
            .themedCard()
        } else if space.onGlasses {
            ModePicker()
            HStack(spacing: 12) {
                Image(systemName: "eyeglasses")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.chosenInk)
                    .frame(width: 40, height: 40)
                    .background(Theme.chosenFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(L("The Space is on your glasses")).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PillButton(symbol: "photo", title: L("Wallpaper")) { openSheet(.wallpaper) }
            }
            .themedCard(padding: 12)
        } else {
            ModePicker()
            SpacePreview()
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxHeight: previewHeight)
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.rim, lineWidth: 1))
                .overlay(alignment: .bottomLeading) {
                    Text(L("Preview: no glasses connected")).font(.caption2).padding(8).foregroundStyle(.white.opacity(0.6))
                }
                .overlay(alignment: .topTrailing) {
                    PillButton(symbol: "photo", title: L("Wallpaper")) { openSheet(.wallpaper) }.padding(8)
                }
                .frame(maxWidth: .infinity)
        }
    }

    /// The trackpad, and under it what a window mode does while one is on, with Done to end it. The line sits outside
    /// the pad so it never takes the pad's touches.
    private var trackpad: some View {
        VStack(spacing: 8) {
            ZStack {
                TrackpadRepresentable()
                KeyCatcherRepresentable(keyboard: space.keyboardOn).frame(width: 1, height: 1).opacity(0.01)
            }
            .frame(maxHeight: .infinity)
            if space.mode != .none {
                HStack(spacing: 10) {
                    Text(modeHint).font(.footnote).foregroundStyle(Theme.chosenInk).frame(maxWidth: .infinity, alignment: .leading)
                    PillButton(symbol: nil, title: L("Done"), on: true) { space.setMode(space.mode) }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Theme.chosenFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    /// The keys used all the time, in one calm bar. Move, Resize, Depth, Lock and Pointer are in the menu (and laid out
    /// beside the bar on a wide screen); More opens the menu.
    private var keyBar: some View {
        HStack(spacing: 4) {
            KeyButton(symbol: "square.grid.2x2", title: L("Apps")) { _ = space.openLauncher() }
            KeyButton(symbol: "switch.2", title: L("Control")) { _ = space.openControlCenter() }
            KeyButton(symbol: "chevron.backward", title: L("Back")) { space.back() }
            KeyButton(symbol: "scope", title: L("Recentre")) { space.recentre() }
            KeyButton(symbol: "ellipsis.circle", title: L("More")) { showQuick = true }
        }
        .padding(4)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.rim, lineWidth: 1))
    }

    private var statusLine: String {
        let p = model.probe
        if p.link == .streaming { return String(format: L("Head tracking %@ Hz"), "\(Int(p.imuRateHz))") }
        if p.localNetworkBlocked { return L(LocalNetworkHelp.title) }
        // 0.2.1: say so once the probe has stopped finding a link, rather than looking as if it were still connecting.
        // Only with no glasses link at all: a link that is up means these glasses do have head tracking.
        if model.display.connected && p.noLink && p.routes.isEmpty {
            return L("Glasses connected. Head tracking on iPhone and iPad needs XREAL One glasses; the Space stays still.")
        }
        return L(model.display.connected ? "Glasses connected, no head tracking" : "No glasses")
    }

    /// 0.2.1 (Android 1.1.9's glasses setup page): the One family's steps, on the phone the first time a One is found.
    /// A card in the page, not a sheet, so it never fights the tour or the buttons guide for the screen.
    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L(GlassesSetup.cardTitle), systemImage: "eyeglasses").font(.subheadline.bold()).foregroundStyle(Theme.ink)
            ForEach(GlassesSetup.oneSteps.prefix(2), id: \.self) { Text(L($0)).font(.footnote).foregroundStyle(Theme.ink) }
            Text(L(GlassesSetup.oneCheck)).font(.footnote).foregroundStyle(Theme.ink2)
            PillButton(symbol: nil, title: L("Got it"), prominent: true) {
                UserDefaults.standard.set(true, forKey: GlassesSetup.seenKey)
                model.glassesSetupCard = false
                AppLog.line("glasses: setup card closed")
            }
        }
        .themedCard(padding: 14)
    }

    private var showLocalNetworkHelp: Bool {
        (model.probe.localNetworkBlocked || LocalNetworkHelp.demo) && !localNetworkHelpHidden
    }

    private var localNetworkCard: some View {
        LocalNetworkHelp { localNetworkHelpHidden = true }.themedCard(padding: 14)
    }

    private var modeHint: String {
        switch space.mode {
        case .move: return L("Drag to move the window. Tap to finish.")
        case .resize: return L("Drag to resize the window. Tap to finish.")
        case .depth: return L("Drag up to push the window back, down to pull it closer. Tap to finish.")
        case .moveAll: return L("Drag to move every window, pinch to resize them all. Tap to finish.")
        case .hold: return L("Window held: move a finger to carry it, two fingers up or down to push or pull, spread or pinch to resize. Tap to drop it.")
        case .none: return ""
        }
    }

    // MARK: Sheets

    private func openSheet(_ s: PhoneSheet) {
        if showQuick {
            pending = s
            showQuick = false
        } else {
            present(s)
        }
    }

    private func runPending() {
        guard let p = pending else { return }
        pending = nil
        present(p)
    }

    private func present(_ s: PhoneSheet) {
        switch s {
        case .settings: showSettings = true
        case .wallpaper: showWallpaper = true
        case .pocket: pocket = true
        case .guide: showGuide = true
        case .check: showCheck = true
        case .iphoneApps: space.iphoneAppsShown = true
        case .myFiles: showMyFiles = true
        }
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
                        Image(systemName: r.symbol).font(.title3).frame(width: 30).foregroundStyle(Theme.chosenInk)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L(r.title)).font(.headline).foregroundStyle(Theme.ink)
                            Text(L(r.text)).font(.subheadline).foregroundStyle(Theme.ink2)
                        }
                    }
                    .padding(.vertical, 2)
                    .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .themedPage()
            .themedNavigationBar()
            .navigationTitle("What the buttons do")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onDisappear { UserDefaults.standard.set(true, forKey: Self.seenKey) }
    }
}
