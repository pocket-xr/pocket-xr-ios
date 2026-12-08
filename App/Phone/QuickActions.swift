import PocketXRCore
import SwiftUI

/// Android's menu on the phone: a grid of quick actions, the window tools, then cards. In a sheet from the header's
/// menu button or More; laid out in full beside the trackpad on a wide screen.
struct QuickActionsSheet: View {
    @EnvironmentObject var model: AppModel
    let openSheet: (PhoneSheet) -> Void
    let close: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                QuickActions(openSheet: openSheet, close: close).padding(.horizontal, 16).padding(.bottom, 24)
            }
            .themedPage()
            .navigationTitle("Pocket XR")
            .navigationBarTitleDisplayMode(.inline)
            .themedNavigationBar()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { close() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.page)
    }
}

/// The quick actions themselves, shared by the sheet and the wide layout. `openSheet` asks the phone's screen for another
/// sheet; `close` shuts the menu when an action needs the trackpad next (a window mode).
struct QuickActions: View {
    @ObservedObject var space = SpaceController.shared
    let openSheet: (PhoneSheet) -> Void
    let close: () -> Void
    /// Even columns on a wide pane; nil in the sheet.
    var columns: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TileGrid(columns: columns) {
                QuickTile(symbol: "rectangle.split.3x1", title: L("Steady mode"), on: space.steady) { space.setSteady(!space.steady) }
                // Pocket mode blacks the phone while the glasses keep running, so only with the Space on the glasses.
                QuickTile(symbol: "iphone.slash", title: L("Pocket mode"), enabled: space.onGlasses) { openSheet(.pocket) }
                QuickTile(symbol: space.recording ? "record.circle.fill" : "record.circle", title: L("Record"), on: space.recording,
                          tint: space.recording ? Theme.recording : nil) { space.setRecording(!space.recording) }
                QuickTile(symbol: "photo.on.rectangle", title: L("Wallpaper")) { openSheet(.wallpaper) }
                QuickTile(symbol: "switch.2", title: L("Control Center")) {
                    _ = space.openControlCenter()
                    close()
                }
                QuickTile(symbol: "folder.fill", title: L("My files")) { openSheet(.myFiles) }
                QuickTile(symbol: "apps.iphone", title: L("iPhone apps")) { openSheet(.iphoneApps) }
                QuickTile(symbol: "eyeglasses", title: L("Glasses setup check")) { openSheet(.check) }
                QuickTile(symbol: "slider.horizontal.3", title: L("Settings")) { openSheet(.settings) }
            }

            SectionHeader(title: L("This window"))
            TileGrid(columns: columns) {
                QuickTile(symbol: "arrow.up.and.down.and.arrow.left.and.right", title: L("Move"), on: space.mode == .move) { mode(.move) }
                QuickTile(symbol: "arrow.up.left.and.arrow.down.right", title: L("Resize"), on: space.mode == .resize) { mode(.resize) }
                QuickTile(symbol: "square.3.layers.3d", title: L("Depth"), on: space.mode == .depth) { mode(.depth) }
                QuickTile(symbol: space.space.locked ? "lock.fill" : "lock.open", title: L("Lock"), on: space.space.locked) {
                    space.setLocked(!space.space.locked)
                }
                QuickTile(symbol: "dot.radiowaves.up.forward", title: L("Pointer"), on: space.spatialMouse) {
                    space.spatialMouse.toggle()
                    SpatialMouse.shared.set(space.spatialMouse)
                }
            }

            SectionHeader(title: L("The Space"))
            VStack(spacing: 0) {
                ToggleRow(symbol: "scope", title: L("Head tracking"),
                          isOn: Binding(get: { space.tracking.headTracking }, set: { space.setHeadTracking($0) }))
                CardDivider()
                ToggleRow(symbol: "textformat.size", title: L("Readability: larger text"),
                          isOn: Binding(get: { space.readability }, set: { space.setReadability($0) }))
                CardDivider()
                ToggleRow(symbol: "lock", title: L("Lock screens"),
                          isOn: Binding(get: { space.space.locked }, set: { space.setLocked($0) }))
            }
            .themedCard(padding: 14)

            SectionHeader(title: L("Help and more"))
            VStack(spacing: 0) {
                RowButton(symbol: "questionmark.circle", title: L("What the buttons do")) { openSheet(.guide) }
            }
            .themedCard(padding: 14)
        }
    }

    /// A window mode works on the trackpad, so the menu gets out of the way.
    private func mode(_ m: SpaceController.Mode) {
        space.setMode(m)
        if space.mode != .none { close() }
    }
}

/// The phone's half of the iPhone apps tile: why iPhone apps are not windows, and what to do instead.
struct IPhoneAppsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "apps.iphone")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(Theme.chosenInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .accessibilityHidden(true)
                    ForEach(IPhoneAppsPage.lines, id: \.self) { line in
                        Text(L(line)).foregroundStyle(Theme.ink).themedCard(padding: 16)
                    }
                }
                .padding(16)
            }
            .themedPage()
            .navigationTitle(L("iPhone apps"))
            .navigationBarTitleDisplayMode(.inline)
            .themedNavigationBar()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Theme.page)
    }
}
