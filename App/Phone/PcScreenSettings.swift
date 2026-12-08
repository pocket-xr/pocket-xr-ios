import PocketXRCore
import SwiftUI

/// Settings: each PC screen's Screen size (Android 1.6.14) and Screen, a new one or its own (Android 1.6.51). Saved
/// with that PC screen; a change applies when it next connects, as on Android.
struct PcScreensSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L("PC screens"))
            VStack(spacing: 0) {
                ForEach(0..<SpaceWindows.pcScreens, id: \.self) { slot in
                    if slot > 0 { CardDivider() }
                    NavigationLink {
                        PcScreenOptions(slot: slot)
                    } label: {
                        let s = PcScreenStore.load(slot)
                        RowLabel(symbol: "desktopcomputer", title: String(format: L("PC screen %@"), "\(slot + 1)"),
                                 value: s.pcName ?? (s.address.isEmpty ? L("Not set up") : s.address))
                    }
                    .buttonStyle(.plain)
                }
            }
            .themedCard(padding: 14)
            CardFootnote(text: L("Up to six PC screens at once, each from its own computer or its own screen there."))
        }
    }
}

private struct PcScreenOptions: View {
    let slot: Int
    @State private var store: PcScreenStore

    init(slot: Int) {
        self.slot = slot
        _store = State(initialValue: PcScreenStore.load(slot))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: L("Screen size"))
                ChoiceCards(options: PcScreenShape.sizes.map { k in
                    ChoiceCards<String>.Option(value: k, title: k == "window" ? L("Window") : k.replacingOccurrences(of: "x", with: "×"))
                }, selection: store.screenSize, enabled: !store.ownScreen) { v in
                    store.screenSize = v
                    save("size \(v)")
                }
                .themedCard(padding: 12)
                CardFootnote(text: L("The size your computer makes this screen at. Window follows the window's shape. Needs Pocket XR on the computer, or Apollo; changes apply when the screen next connects."))
                SectionHeader(title: L("Screen"))
                ChoiceCards(options: [ChoiceCards<Bool>.Option(value: false, title: L("A new one")),
                                      ChoiceCards<Bool>.Option(value: true, title: L("Its own"))],
                            selection: store.ownScreen) { v in
                    store.ownScreen = v
                    save(v ? "screen its own" : "screen a new one")
                }
                .themedCard(padding: 12)
                CardFootnote(text: L("A new one adds a screen to your computer, beside its own. Its own shows the computer's main screen, as it is (Windows, Mac and Linux). Changes apply when the screen next connects."))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .themedPage()
        .navigationTitle(String(format: L("PC screen %@"), "\(slot + 1)"))
        .themedNavigationBar()
    }

    private func save(_ what: String) {
        // Read again first: the PC screen may have paired since this page opened.
        var s = PcScreenStore.load(slot)
        s.screenSize = store.screenSize
        s.ownScreen = store.ownScreen
        s.save(slot)
        AppLog.line("pc screen \(slot + 1): \(what) (applies at the next connect)")
    }
}
