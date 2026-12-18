import PocketXRCore
import SwiftUI

/// The three ways to use the glasses, side by side on the phone's main screen: the Space (windows around you, head
/// tracked), Steady (the windows in a row the glasses hold still) and Desktop (one flat desktop with the dock).
/// Mike, 18 Dec 2026, first try on an iPhone: Steady and Desktop were too hard to find in Settings and the Control
/// Center, and they are main modes, so they belong in plain sight.
struct ModePicker: View {
    @ObservedObject var space = SpaceController.shared

    enum Choice: String { case space, steady, desktop }

    private var chosen: Choice { space.desktop ? .desktop : (space.steady ? .steady : .space) }

    var body: some View {
        HStack(spacing: 8) {
            tile(.space, symbol: "cube.transparent", title: L("Space"), line: L("Windows around you"))
            tile(.steady, symbol: "rectangle.split.3x1", title: L("Steady"), line: L("Held still to read"))
            tile(.desktop, symbol: "menubar.dock.rectangle", title: L("Desktop"), line: L("Flat, with a dock"))
        }
    }

    private func tile(_ c: Choice, symbol: String, title: String, line: String) -> some View {
        let on = chosen == c
        return Button { pick(c) } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(line).font(.caption2).foregroundStyle(on ? Theme.chosenInk : Theme.ink2)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? Theme.chosenInk : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 74)
            .padding(.horizontal, 4)
            .background(on ? Theme.chosenFill : Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(on ? Theme.chosenRim : Theme.rim, lineWidth: on ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("\(title), \(line)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func pick(_ c: Choice) {
        guard c != chosen else { return }
        AppLog.line("phone: mode picked: \(c.rawValue) (was \(chosen.rawValue))")
        switch c {
        case .space:
            space.setSteady(false)
            space.setDesktop(false)
        case .steady:
            space.setSteady(true)
        case .desktop:
            space.setDesktop(true)
        }
    }
}
