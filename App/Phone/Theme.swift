import PocketXRCore
import SwiftUI
import UIKit

// The phone's look, shared by every screen on the phone: Android's menu and trackpad (docs/design/menu-after-session.png
// in the Android repo). A dark navy page, rounded cards with a hairline rim, tiles of icon and label, and one blue for
// "this is on". Colours come from Look (PocketXRCore) where Android has them, so both apps stay one family.

extension Color {
    init(_ c: LookColor) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a) }
}

extension UIColor {
    convenience init(_ c: LookColor) { self.init(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a)) }
}

enum Theme {
    /// Android's menu page, a touch bluer than Look.page so the cards stand off it.
    static let page = Color(LookColor(hex: 0x0B0D12))
    static let card = Color(Look.card)
    static let cardRaised = Color(LookColor(hex: 0x22262F))
    static let rim = Color.white.opacity(0.08)
    static let ink = Color(Look.ink)
    static let ink2 = Color(Look.ink2)
    static let ink3 = Color(Look.ink3)
    static let accent = Color(Look.accent)
    /// Android's chosen card: a navy fill, a blue rim and light blue text.
    static let chosenFill = Color(LookColor(hex: 0x2D3A5A))
    static let chosenRim = Color(LookColor(hex: 0x4A6FD0))
    static let chosenInk = Color(LookColor(hex: 0x8AB4F8))
    static let recording = Color(LookColor(hex: 0xFF5B5B))

    static let cardRadius: CGFloat = 18
    static let tileRadius: CGFloat = 16
    /// Room left clear down the middle of a folding screen when the page splits in two. The iPhone Duo's fold band is
    /// 40 pt; a little more keeps fingers off the crease.
    static let foldGutter: CGFloat = 48
}

// MARK: - Page and cards

extension View {
    /// The dark navy page behind a whole screen.
    func themedPage() -> some View {
        background(Theme.page.ignoresSafeArea()).preferredColorScheme(.dark)
    }

    /// A rounded card with Android's hairline rim.
    func themedCard(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.rim, lineWidth: 1))
    }

    /// Navigation bars on the themed page: the same navy, so a sheet reads as one piece.
    func themedNavigationBar() -> some View {
        toolbarBackground(Theme.page, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

/// A section title above cards, with an optional line under it (Android's "Trackpad and controls" headers).
struct SectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline).foregroundStyle(Theme.ink)
            if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(Theme.ink2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.top, 14)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A small grey caption above a card, like "Arrange 3 windows" on Android.
struct CardCaption: View {
    let text: String
    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Theme.ink2).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
    }
}

/// A hairline between rows inside a card.
struct CardDivider: View {
    var body: some View { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.vertical, 2) }
}

/// Small print under a card.
struct CardFootnote: View {
    let text: String
    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Theme.ink3).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
    }
}

// MARK: - Tiles

/// A quick action: an icon over a label in a rounded tile. When on, it takes Android's chosen look.
struct QuickTile: View {
    let symbol: String
    let title: String
    var on = false
    var tint: Color?
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(tint ?? (on ? Theme.chosenInk : Theme.ink))
                    .frame(height: 26)
                Text(title)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(on ? Theme.chosenInk : Theme.ink2)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 88)
            .background(on ? Theme.chosenFill : Theme.card, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .strokeBorder(on ? Theme.chosenRim : Theme.rim, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
        }
        .buttonStyle(PressScale())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A grid of tiles, four across where there is room (as on Android), fewer on a narrow screen.
struct TileGrid<Content: View>: View {
    var minWidth: CGFloat = 76
    /// A set number of even columns (a wide pane, so a row of tiles fills it); nil fits as many as there is room for.
    var columns: Int?
    @ViewBuilder let content: () -> Content

    var body: some View {
        let items = columns.map { Array(repeating: GridItem(.flexible(), spacing: 10), count: $0) }
            ?? [GridItem(.adaptive(minimum: minWidth, maximum: 200), spacing: 10)]
        LazyVGrid(columns: items, spacing: 10, content: content)
    }
}

/// A key in the phone's key bar: an icon and a short label, quieter than a tile.
struct KeyButton: View {
    let symbol: String
    let title: String
    var on = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                // One height for every icon, so the labels line up (scope is taller than the others).
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).frame(height: 22)
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(on ? Theme.chosenInk : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(on ? Theme.chosenFill : Color.white.opacity(0.0001), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Theme.chosenRim : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A rounded pill, like Android's "Keyboard" at the trackpad's top right.
struct PillButton: View {
    let symbol: String?
    let title: String
    var on = false
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)) }
                Text(title).font(.footnote.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(prominent ? Color.white : (on ? Theme.chosenInk : Theme.ink))
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(prominent ? Theme.accent : (on ? Theme.chosenFill : Theme.card), in: Capsule())
            .overlay(Capsule().strokeBorder(prominent ? .clear : (on ? Theme.chosenRim : Theme.rim), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A light press: the control dips a little, no colour flash.
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: Look.quick), value: configuration.isPressed)
    }
}

// MARK: - Rows inside cards

/// An icon at the start of a row, Android's 24 pt line icons.
private struct RowIcon: View {
    let symbol: String?
    var body: some View {
        if let symbol {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.ink2).frame(width: 28)
        }
    }
}

/// A switch row: icon, title and a line under it, the switch at the end.
struct ToggleRow: View {
    var symbol: String?
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                RowIcon(symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.ink)
                    if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(Theme.ink2) }
                }
            }
        }
        .tint(Theme.accent)
        .padding(.vertical, 4)
    }
}

/// A tappable row: icon, title, an optional value and a chevron.
struct RowLabel: View {
    var symbol: String?
    let title: String
    var value: String?
    var chevron = true

    var body: some View {
        HStack(spacing: 12) {
            RowIcon(symbol: symbol)
            Text(title).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let value { Text(value).font(.subheadline).foregroundStyle(Theme.ink2).lineLimit(1) }
            if chevron { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink3) }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

struct RowButton: View {
    var symbol: String?
    let title: String
    var value: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) { RowLabel(symbol: symbol, title: title, value: value) }.buttonStyle(.plain)
    }
}

/// A slider with its value written above it.
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).foregroundStyle(Theme.ink)
            Slider(value: $value, in: range, step: step).tint(Theme.accent)
        }
        .padding(.vertical, 4)
    }
}

/// Android's segmented choice cards: two or more side by side, the chosen one navy with a blue rim.
struct ChoiceCards<Value: Hashable>: View {
    struct Option {
        let value: Value
        let title: String
        var subtitle: String?
    }

    let options: [Option]
    let selection: Value
    var enabled = true
    let pick: (Value) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(options.indices, id: \.self) { i in
                let o = options[i]
                let chosen = o.value == selection
                Button { pick(o.value) } label: {
                    VStack(spacing: 2) {
                        Text(o.title).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                        if let s = o.subtitle { Text(s).font(.caption).foregroundStyle(chosen ? Theme.chosenInk : Theme.ink3) }
                    }
                    .foregroundStyle(chosen ? Theme.ink : Theme.ink2)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(chosen ? Theme.chosenFill : Theme.cardRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(chosen ? Theme.chosenRim : .clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel(o.title)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

// MARK: - Folding and wide screens

/// The size of the whole window, safe areas included, read once and kept up to date. A folding screen's crease sits at
/// the middle of the window, not of the safe area, so split layouts need it.
struct WindowSizeReader: View {
    @Binding var size: CGSize
    var body: some View {
        GeometryReader { g in
            Color.clear
                .onAppear { size = g.size }
                .onChange(of: g.size) { _, s in size = s }
        }
        .ignoresSafeArea()
    }
}

/// Two panes with a clear gutter centred on the window's middle line, so on a folding screen (the iPhone Duo open) no
/// control sits on the crease. Side by side when `axis` is horizontal, one above the other when vertical. The layout
/// comes from the space it has, never the device's name.
struct FoldSplit<First: View, Second: View>: View {
    let axis: Axis
    let windowSize: CGSize
    var gutter: CGFloat = Theme.foldGutter
    @ViewBuilder let first: () -> First
    @ViewBuilder let second: () -> Second

    var body: some View {
        GeometryReader { g in
            let f = g.frame(in: .global)
            if axis == .horizontal {
                let firstWidth = Self.firstLength(total: f.width, start: f.minX, window: windowSize.width, gutter: gutter)
                HStack(spacing: 0) {
                    first().frame(width: firstWidth)
                    Color.clear.frame(width: gutter).accessibilityHidden(true)
                    second().frame(maxWidth: .infinity)
                }
            } else {
                let firstHeight = Self.firstLength(total: f.height, start: f.minY, window: windowSize.height, gutter: gutter)
                VStack(spacing: 0) {
                    first().frame(height: firstHeight)
                    Color.clear.frame(height: gutter).accessibilityHidden(true)
                    second().frame(maxHeight: .infinity)
                }
            }
        }
    }

    /// The first pane's length so the gutter lands on the window's middle, kept between a third and two thirds of the
    /// space in case the window is not what it seems (Slide Over, Stage Manager).
    static func firstLength(total: CGFloat, start: CGFloat, window: CGFloat, gutter: CGFloat) -> CGFloat {
        let usable = max(total - gutter, 0)
        let middle = window > 0 ? window / 2 - start : total / 2
        return min(max(middle - gutter / 2, usable / 3), usable * 2 / 3)
    }
}
