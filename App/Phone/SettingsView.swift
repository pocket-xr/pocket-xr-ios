import PocketXRCore
import SwiftUI
import UniformTypeIdentifiers

/// A JSON file for the share sheet and Files: settings or layouts.
struct JSONFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// Pocket XR's settings on the phone: Steady mode and Record, the glasses and tracking, the setup check and tour, and
/// settings and layouts to and from files.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var space = SpaceController.shared
    @Environment(\.dismiss) private var dismiss
    @State private var exporting: JSONFile?
    @State private var exportName = ""
    @State private var showExport = false
    @State private var importing: ImportKind?
    @State private var message = ""
    @State private var showTour = false
    @State private var showCheck = false
    @State private var showGuide = false
    @State private var logStatus = ""

    enum ImportKind { case settings, layouts }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    // Wallpaper first: it is what people look for most, and was hardest to find at the bottom.
                    WallpaperSection()
                    spaceSection
                    desktopSection
                    PcScreensSection()
                    controlsSection
                    glassesSection
                    helpSection
                    Text("Pocket XR \(AppInfo.version) (\(AppInfo.build))")
                        .font(.footnote).foregroundStyle(Theme.ink3)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
                // A readable column on a wide screen (an iPad, the iPhone Duo open), not rows stretched edge to edge.
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .themedPage()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .themedNavigationBar()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .fileExporter(isPresented: $showExport, document: exporting, contentType: .json, defaultFilename: exportName) { result in
            if case .failure(let e) = result { message = e.localizedDescription } else { message = L("Saved.") }
        }
        .fileImporter(isPresented: Binding(get: { importing != nil }, set: { if !$0 { importing = nil } }),
                      allowedContentTypes: [.json]) { result in
            let kind = importing
            importing = nil
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { message = L("That file could not be read."); return }
            switch kind {
            case .settings:
                message = L(space.restoreSettings(data) ? "Settings restored." : "That is not a Pocket XR settings file.")
            case .layouts:
                message = space.importLayouts(data).map { String(format: L("Layouts imported: %@"), "\($0)") } ?? L("That is not a Pocket XR layouts file.")
            case nil:
                break
            }
        }
        .sheet(isPresented: $showTour) { TourView() }
        .sheet(isPresented: $showGuide) { ButtonsGuideView() }
        .sheet(isPresented: $showCheck) { SetupCheckView().environmentObject(model) }
    }

    // MARK: Sections, as on Android: the Space, trackpad and controls, windows and glasses, help and more.

    private var spaceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L("The Space"))
            VStack(spacing: 0) {
                ToggleRow(symbol: "rectangle.split.3x1", title: L("Steady mode"),
                          isOn: Binding(get: { space.steady }, set: { space.setSteady($0) }))
                CardDivider()
                ToggleRow(symbol: "record.circle", title: L("Record the glasses"),
                          isOn: Binding(get: { space.recording }, set: { space.setRecording($0) }))
                CardDivider()
                ToggleRow(symbol: "textformat.size", title: L("Readability: larger text"),
                          isOn: Binding(get: { space.readability }, set: { space.setReadability($0) }))
                CardDivider()
                ToggleRow(symbol: "scope", title: L("Head tracking"),
                          isOn: Binding(get: { space.tracking.headTracking }, set: { space.setHeadTracking($0) }))
            }
            .themedCard(padding: 14)
            VStack(spacing: 6) {
                Stepper(value: Binding(get: { space.tracking.windowLimit }, set: { space.setWindowLimit($0) }),
                        in: SpaceWindows.windowLimitRange) {
                    Text(String(format: L("Windows in the Space: %d"), space.tracking.windowLimit)).foregroundStyle(Theme.ink)
                }
                .padding(.vertical, 4)
                CardDivider()
                SliderRow(title: String(format: L("New windows size: %d %%"), Int(space.tracking.newWindowScale.rounded())),
                          value: Binding(get: { space.tracking.newWindowScale }, set: { space.setNewWindow(scale: $0) }),
                          range: SpaceSettings.newWindowScaleRange, step: 5)
                SliderRow(title: String(format: L("New windows distance: %@ m"), String(format: "%.1f", space.tracking.newWindowDistance)),
                          value: Binding(get: { space.tracking.newWindowDistance }, set: { space.setNewWindow(distance: $0) }),
                          range: SpaceSettings.newWindowDistanceRange, step: 0.1)
                HStack {
                    Spacer()
                    PillButton(symbol: "arrow.counterclockwise", title: L("Reset")) { space.resetNewWindow() }
                }
            }
            .themedCard(padding: 14)
        }
    }

    /// Desktop mode, the dock and the screen's size (17 Dec 2026).
    private var desktopSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L("Desktop"))
            VStack(spacing: 0) {
                ToggleRow(symbol: "menubar.dock.rectangle", title: L("Desktop mode"),
                          subtitle: L("A flat desktop with a dock, for a monitor, TV or AirPlay"),
                          isOn: Binding(get: { space.desktop }, set: { space.setDesktop($0) }))
                CardDivider()
                ToggleRow(symbol: "dock.rectangle", title: L("Dock in the Space"),
                          subtitle: L("The dock at the bottom of the view in the Space too"),
                          isOn: Binding(get: { space.dockInSpace }, set: { space.dockInSpace = $0 }))
                CardDivider()
                ToggleRow(symbol: "rectangle.split.2x1", title: L("Snap windows in the Space"),
                          subtitle: L("A dropped window lines up beside the one next to it"),
                          isOn: Binding(get: { space.snapInSpace }, set: { space.snapInSpace = $0 }))
                CardDivider()
                HStack(spacing: 12) {
                    RowIcon(symbol: "rectangle.on.rectangle")
                    Text(L("Screen size")).foregroundStyle(Theme.ink)
                    Spacer()
                    if model.display.connected, !model.display.modes.isEmpty {
                        Picker(L("Screen size"), selection: Binding(get: { model.screenMode ?? "" },
                                                                    set: { model.setScreenMode($0.isEmpty ? nil : $0) })) {
                            Text(L("Automatic")).tag("")
                            ForEach(model.display.modes, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.menu)
                    } else {
                        Text(L("Connect a screen first")).font(.footnote).foregroundStyle(Theme.ink3)
                    }
                }
                .padding(.vertical, 10)
            }
            .themedCard(padding: 14)
            CardFootnote(text: L("Desktop mode keeps the view still and puts every window on one flat screen, like a computer. Your phone stays the trackpad. iPhone apps still cannot open as windows. Not yet tried on a real screen."))
        }
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L("Trackpad and controls"))
            VStack(spacing: 0) {
                ToggleRow(symbol: "dot.radiowaves.up.forward", title: L("Pointer"), subtitle: L("Aim the phone to move the dot"),
                          isOn: Binding(get: { space.spatialMouse }, set: { on in
                              space.spatialMouse = on
                              SpatialMouse.shared.set(on)
                          }))
                CardDivider()
                ToggleRow(symbol: "hand.tap", title: L("Taps on the glasses"),
                          isOn: Binding(get: { space.tracking.glassesTaps }, set: { space.setGlassesTaps($0) }))
                if space.tracking.glassesTaps {
                    SliderRow(title: String(format: L("Tap sensitivity %d %%"), Int(space.tracking.tapSensitivity.rounded())),
                              value: Binding(get: { space.tracking.tapSensitivity }, set: { space.setTapSensitivity($0) }),
                              range: GlassesTaps.sensitivityRange, step: 5)
                }
                CardDivider()
                RowButton(symbol: "questionmark.circle", title: L("What the buttons do")) { showGuide = true }
            }
            .themedCard(padding: 14)
            CardFootnote(text: L("Tap the glasses' frame twice to recentre, three times to open or close the launcher. Not yet tried with glasses."))
        }
    }

    private var glassesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L("Windows and glasses"))
            VStack(spacing: 0) {
                RowButton(symbol: "checklist", title: L("Glasses setup check")) { showCheck = true }
                CardDivider()
                NavigationLink {
                    ProbeView().environmentObject(model)
                } label: {
                    RowLabel(symbol: "waveform.path.ecg", title: L("Glasses and head tracking details"))
                }
                .buttonStyle(.plain)
            }
            .themedCard(padding: 14)
        }
    }

    private var helpSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L("Help and more"))
            VStack(spacing: 0) {
                RowButton(symbol: "sparkles", title: L("Tour of Pocket XR")) { showTour = true }
                CardDivider()
                RowButton(symbol: "square.and.arrow.down", title: L("Save settings to a file")) {
                    export(space.settingsFile(), name: "Pocket XR settings")
                }
                CardDivider()
                RowButton(symbol: "square.and.arrow.up.on.square", title: L("Restore settings from a file")) { importing = .settings }
                CardDivider()
                RowButton(symbol: "square.and.arrow.up", title: L("Share layouts")) {
                    export(space.layoutsFile(), name: "Pocket XR layouts")
                }
                CardDivider()
                RowButton(symbol: "tray.and.arrow.down", title: L("Import layouts")) { importing = .layouts }
                if !message.isEmpty {
                    Text(message).font(.footnote).foregroundStyle(Theme.ink2).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                }
            }
            .themedCard(padding: 14)
            VStack(alignment: .leading, spacing: 0) {
                RowButton(symbol: "paperplane", title: L("Send logs to Mike")) {
                    SendLogs.shared.send(display: model.display, probe: model.probe) { logStatus = $0 }
                }
                if !logStatus.isEmpty {
                    Text(logStatus).font(.footnote).foregroundStyle(Theme.ink2).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                }
            }
            .themedCard(padding: 14)
            CardFootnote(text: SendLogs.whatIsSent)
        }
    }

    private func export(_ data: Data?, name: String) {
        guard let data else { message = L("Nothing to save."); return }
        exporting = JSONFile(data: data)
        exportName = name
        showExport = true
    }
}

/// The glasses setup check: only the steps the user's glasses need, and what iOS lets Pocket XR do with them. iOS
/// cannot tell which glasses are plugged in, so the user picks them.
struct SetupCheckView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("setup.glasses") private var glasses = "aura"

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Your glasses", selection: Binding(get: { glasses }, set: { pick($0) })) {
                        Text("XREAL Aura").tag("aura")
                        Text("XREAL One or 1S").tag("one")
                        Text("XREAL One Pro").tag("onepro")
                        Text("XREAL One Pro+").tag("oneproplus")
                        Text("XREAL Air family").tag("air")
                        Text("VITURE Beast").tag("beast")
                        Text("Other VITURE glasses").tag("viture")
                        Text("Other glasses").tag("other")
                    }
                    .listRowBackground(Theme.card)
                }
                Section("Right now") {
                    Label(model.display.connected ? "Glasses connected as a screen" : "No glasses connected as a screen",
                          systemImage: model.display.connected ? "checkmark.circle.fill" : "xmark.circle")
                        .listRowBackground(Theme.card)
                    Label(model.probe.link == .streaming ? "Head tracking from the glasses" : "No head tracking from the glasses",
                          systemImage: model.probe.link == .streaming ? "checkmark.circle.fill" : "xmark.circle")
                        .listRowBackground(Theme.card)
                }
                if model.probe.localNetworkBlocked {
                    Section { LocalNetworkHelp().listRowBackground(Theme.card) }
                }
                Section("Steps") {
                    ForEach(steps, id: \.self) { Text(L($0)).listRowBackground(Theme.card) }
                }
            }
            .scrollContentBackground(.hidden)
            .themedPage()
            .navigationTitle("Glasses setup check")
            .themedNavigationBar()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    /// 0.1.1: picking the Aura or the One sets the sensor axes too, and is kept.
    private func pick(_ g: String) {
        glasses = g
        if GlassesChoice.oneFamily.contains(g) { Probe.shared.setAxes(.one, picked: true, model: g) }
        if g == "aura" { Probe.shared.setAxes(.aura, picked: true, model: g) }
    }

    private var steps: [String] {
        switch glasses {
        case "aura":
            return ["Nothing to set on the glasses: Pocket XR sets the Aura's display itself, when iOS lets it reach the glasses' USB link.",
                    "Head tracking needs that link. If the line above says no head tracking, use Steady mode: the glasses hold the picture."]
        case "one", "onepro", "oneproplus":
            // 0.2.1: the same steps as the card the phone shows the first time a One is found, with Android's check.
            return GlassesSetup.oneSteps + [GlassesSetup.oneCheck]
        case "air":
            return ["iOS does not let apps read the Air family's motion sensor, so there is no head tracking on iPhone.",
                    "The windows stay in front of you; drag the pointer to the edge of the view to look around."]
        case "beast":
            // 26 Dec 2026: the buttons as VITURE's own Beast page gives them. 28 Dec 2026: Anchor, Steady
            // and UltraWide work for a tester with a Phantom Beast (iPhone 15 Pro, docs/STATUS.md).
            return ["iOS does not let apps read the Beast's motion sensor, so the glasses hold the picture still instead of Pocket XR.",
                    "Press R1 on the glasses until they are in Anchor mode. Hold R1 to recenter.",
                    "Turn on Steady mode in Pocket XR. Your windows line up on the one screen the glasses hold.",
                    "For a wider screen, hold L+ on the glasses, pick UltraWide and press L1. Stay in Steady or Desktop mode, as Space mode draws a screen that wide as two pictures for 3D."]
        case "viture":
            // VITURE confirmed on 14 Dec 2026 that it has no iOS SDK and no way for apps to read head tracking on iOS.
            return ["VITURE glasses show the Space as a fixed screen on iPhone and iPad, with no head tracking. iOS does not let apps read their motion sensor, and VITURE has no iOS kit for it.",
                    "Drag the pointer to the edge of the view to look around. Head tracking for VITURE glasses works in Pocket XR on Android."]
        default:
            // 0.2.1: plainly, for a VITURE Pro on an iPad (7 Dec 2026).
            return ["Pocket XR shows the Space on any glasses that act as a screen.",
                    "On iPhone and iPad, head tracking works with the XREAL One family only. iOS does not let apps read other glasses' motion sensor, so the Space stays still; drag the pointer to the edge of the view to look around."]
        }
    }
}

/// The tour: what Pocket XR is and how to use it, shown once on first start and any time from Settings.
struct TourView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    static let pages: [(symbol: String, title: String, text: String)] = [
        ("eyeglasses", "Welcome to Pocket XR", "A spatial workspace for your XR glasses, run from this iPhone or iPad. Plug the glasses into the USB-C port and the Space opens on them."),
        ("rectangle.3.group", "Windows around you", "Web pages and your computer's screens float around you as windows. Move them, resize them, push them back or pull them closer."),
        ("hand.point.up.left", "The phone is your trackpad", "Move one finger to move the pointer, tap to click, two fingers to scroll, pinch to resize. Three-finger swipes go between windows."),
        ("dot.radiowaves.up.forward", "Point the phone", "Turn on Pointer and aim the phone like a laser. A Bluetooth mouse and keyboard work too."),
        ("square.grid.2x2", "Apps and the Control Center", "Apps opens the launcher: sites, a search, and PC screen. Control opens the Control Center: arrange, Lock screens, Steady mode, Record."),
        ("desktopcomputer", "Your computer's screens", "With Pocket XR on your Windows PC, Mac or Steam Deck, or with Apollo or Sunshine, open PC screen to see its desktop in the glasses. Up to three at once."),
        ("textformat.size", "Readability", "Larger text on 1080p glasses: web pages and PC screens get a third bigger. In the Control Center."),
        ("rectangle.split.3x1", "Steady mode", "For reading and working: the windows line up in front of you and the glasses hold the picture still."),
        ("checkmark.circle", "Ready", "Plug in your glasses. If something is not right, the Glasses setup check in Settings shows what to set."),
    ]

    var body: some View {
        VStack(spacing: 20) {
            TabView(selection: $page) {
                ForEach(Self.pages.indices, id: \.self) { i in
                    let p = Self.pages[i]
                    VStack(spacing: 18) {
                        Image(systemName: p.symbol)
                            .font(.system(size: 54, weight: .medium))
                            .foregroundStyle(Theme.chosenInk)
                            .frame(width: 120, height: 120)
                            .background(Theme.chosenFill, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(Theme.chosenRim.opacity(0.6), lineWidth: 1))
                            .shadow(color: Theme.accent.opacity(0.35), radius: 30)
                        Text(L(p.title)).font(.title2.bold()).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                        Text(L(p.text)).font(.body).multilineTextAlignment(.center).foregroundStyle(Theme.ink2).padding(.horizontal, 24)
                    }
                    .frame(maxWidth: 560)
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            Button {
                if page == Self.pages.count - 1 { finish() } else { withAnimation { page += 1 } }
            } label: {
                Text(L(page == Self.pages.count - 1 ? "Start" : "Next")).font(.headline).frame(maxWidth: 320).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(Theme.accent)
            .padding(.horizontal, 24)
            Button("Skip the tour") { finish() }.font(.footnote).foregroundStyle(Theme.ink2)
        }
        .padding(.bottom, 24)
        .themedPage()
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: "tour.seen")
        dismiss()
    }
}
