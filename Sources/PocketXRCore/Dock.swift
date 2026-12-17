import Foundation

/// A site or page kept on the dock (17 Dec 2026).
public struct DockPin: Codable, Equatable, Sendable {
    public var name: String
    public var url: String
    /// An SF Symbol name.
    public var symbol: String

    public init(name: String, url: String, symbol: String) {
        self.name = name
        self.url = url
        self.symbol = symbol
    }
}

/// One place on the dock, left to right: the Apps button, the pins, then every open web window and PC screen.
public enum DockItem: Equatable, Sendable {
    case apps
    case pin(Int)
    case window(UUID)
}

/// The dock along the bottom of the desktop (17 Dec 2026), as on a computer: Apps, the pinned sites, and a button for
/// each open window, which brings it to the front.
public enum Dock {
    /// At most this many pins.
    public static let maxPins = 10

    public enum Added: Equatable, Sendable {
        case added, already, full
    }

    /// The items, left to right.
    public static func items(pins: [DockPin], windows: [SpaceWindow]) -> [DockItem] {
        var out: [DockItem] = [.apps]
        out += pins.indices.map { DockItem.pin($0) }
        for w in windows {
            switch w.kind {
            case .web, .pcScreen: out.append(.window(w.id))
            default: break
            }
        }
        return out
    }

    /// The site an address is on, to tell pins apart: the host without "www." and in lower case, or the address as
    /// it is when it has no host (Pocket XR's own pages).
    public static func site(_ url: String) -> String {
        guard let host = URL(string: url)?.host?.lowercased(), !host.isEmpty else { return url }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    public static func isPinned(_ url: String, in pins: [DockPin]) -> Bool {
        let s = site(url)
        return pins.contains { site($0.url) == s }
    }

    /// [pin] added at the end, unless its site is pinned already or the dock is full.
    public static func adding(_ pin: DockPin, to pins: [DockPin]) -> (pins: [DockPin], result: Added) {
        if isPinned(pin.url, in: pins) { return (pins, .already) }
        if pins.count >= maxPins { return (pins, .full) }
        return (pins + [pin], .added)
    }

    /// Every pin on [url]'s site taken off.
    public static func removing(_ url: String, from pins: [DockPin]) -> [DockPin] {
        let s = site(url)
        return pins.filter { site($0.url) != s }
    }

    /// The open web window on a pin's site, which a press on the pin brings forward instead of opening another.
    /// Only for web addresses: Pocket XR's own pages (no host) always open.
    public static func openWindow(for pin: DockPin, in windows: [SpaceWindow]) -> UUID? {
        guard URL(string: pin.url)?.host != nil else { return nil }
        let s = site(pin.url)
        for w in windows {
            if case .web(let url) = w.kind, site(url) == s { return w.id }
        }
        return nil
    }

    /// A short name for a pin made from a page: its title, or the site when the title is empty, at most 24
    /// characters.
    public static func pinName(title: String, url: String) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = t.isEmpty ? site(url) : t
        return name.count > 24 ? String(name.prefix(23)) + "…" : name
    }
}
