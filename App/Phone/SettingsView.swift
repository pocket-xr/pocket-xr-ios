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
            List {
                Section("The Space") {
                    Toggle("Steady mode", isOn: Binding(get: { space.steady }, set: { space.setSteady($0) }))
                    Toggle("Record the glasses", isOn: Binding(get: { space.recording }, set: { space.setRecording($0) }))
                    Toggle("Readability: larger text", isOn: Binding(get: { space.readability }, set: { space.setReadability($0) }))
                    Toggle("Head tracking", isOn: Binding(get: { space.tracking.headTracking }, set: { space.setHeadTracking($0) }))
                    Stepper(String(format: L("Windows in the Space: %d"), space.tracking.windowLimit),
                            value: Binding(get: { space.tracking.windowLimit }, set: { space.setWindowLimit($0) }),
                            in: SpaceWindows.windowLimitRange)
                }
                Section {
                    VStack(alignment: .leading) {
                        Text(String(format: L("New windows size: %d %%"), Int(space.tracking.newWindowScale.rounded())))
                        Slider(value: Binding(get: { space.tracking.newWindowScale }, set: { space.setNewWindow(scale: $0) }),
                               in: SpaceSettings.newWindowScaleRange, step: 5)
                    }
                    VStack(alignment: .leading) {
                        Text(String(format: L("New windows distance: %@ m"), String(format: "%.1f", space.tracking.newWindowDistance)))
                        Slider(value: Binding(get: { space.tracking.newWindowDistance }, set: { space.setNewWindow(distance: $0) }),
                               in: SpaceSettings.newWindowDistanceRange, step: 0.1)
                    }
                    Button("Reset") { space.resetNewWindow() }
                }
                WallpaperSection()
                PcScreensSection()
                Section {
                    Toggle("Taps on the glasses", isOn: Binding(get: { space.tracking.glassesTaps }, set: { space.setGlassesTaps($0) }))
                    if space.tracking.glassesTaps {
                        VStack(alignment: .leading) {
                            Text(String(format: L("Tap sensitivity %d %%"), Int(space.tracking.tapSensitivity.rounded())))
                            Slider(value: Binding(get: { space.tracking.tapSensitivity }, set: { space.setTapSensitivity($0) }),
                                   in: GlassesTaps.sensitivityRange, step: 5)
                        }
                    }
                } footer: {
                    Text("Tap the glasses' frame twice to recentre, three times to open or close the launcher. Not yet tried with glasses.")
                }
                Section("Glasses") {
                    Button("Glasses setup check") { showCheck = true }
                    NavigationLink("Glasses and head tracking details") { ProbeView().environmentObject(model) }
                }
                Section("Help and more") {
                    Button("Tour of Pocket XR") { showTour = true }
                    Button("What the buttons do") { showGuide = true }
                    Button("Save settings to a file") { export(space.settingsFile(), name: "Pocket XR settings") }
                    Button("Restore settings from a file") { importing = .settings }
                    Button("Share layouts") { export(space.layoutsFile(), name: "Pocket XR layouts") }
                    Button("Import layouts") { importing = .layouts }
                    if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
                }
                Section {
                    Button {
                        SendLogs.shared.send(display: model.display, probe: model.probe) { logStatus = $0 }
                    } label: {
                        Label("Send logs to Mike", systemImage: "paperplane")
                    }
                    if !logStatus.isEmpty { Text(logStatus).font(.footnote).foregroundStyle(.secondary) }
                } footer: {
                    Text(SendLogs.whatIsSent)
                }
                Section {
                    Text("Pocket XR \(AppInfo.version) (\(AppInfo.build))").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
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
                        Text("Other glasses").tag("other")
                    }
                }
                Section("Right now") {
                    Label(model.display.connected ? "Glasses connected as a screen" : "No glasses connected as a screen",
                          systemImage: model.display.connected ? "checkmark.circle.fill" : "xmark.circle")
                    Label(model.probe.link == .streaming ? "Head tracking from the glasses" : "No head tracking from the glasses",
                          systemImage: model.probe.link == .streaming ? "checkmark.circle.fill" : "xmark.circle")
                }
                Section("Steps") {
                    ForEach(steps, id: \.self) { Text(L($0)) }
                }
            }
            .navigationTitle("Glasses setup check")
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
            return ["iOS does not let apps read the Beast's motion sensor. Use the Beast's own 3DoF hold and turn on Steady mode in Pocket XR."]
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
                        Image(systemName: p.symbol).font(.system(size: 64)).foregroundStyle(Color.accentColor)
                        Text(L(p.title)).font(.title2.bold())
                        Text(L(p.text)).font(.body).multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.horizontal, 24)
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            Button(L(page == Self.pages.count - 1 ? "Start" : "Next")) {
                if page == Self.pages.count - 1 { finish() } else { withAnimation { page += 1 } }
            }
            .buttonStyle(.borderedProminent)
            Button("Skip the tour") { finish() }.font(.footnote)
        }
        .padding(.bottom, 24)
        .preferredColorScheme(.dark)
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: "tour.seen")
        dismiss()
    }
}
