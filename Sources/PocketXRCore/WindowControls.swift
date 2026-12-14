import Foundation

// A window's own controls, as on Android (core/spatial/WindowControls.kt, 0.5.20 to 1.6.90): the window is only its
// picture, edge to edge with rounded corners, and its controls float apart from it. Above it, in one row a gap over
// its top edge: Back at the left, the Move pill in the middle, Reload, Reset and Close at the right. Under it, the
// same gap below its bottom edge and centred: Immersive, Wide view and Fit video. Pure arithmetic in the window's own
// points (x right, y down, 0 at its top left; the rows above have negative y), so Checks/WindowControlChecks.swift
// covers it without a screen.

/// One of a window's controls.
public enum WindowControl: String, CaseIterable, Codable, Sendable {
    case back, move, reload, reset, close, immersive, wide, fit

    /// In the row under the window (the others are in the row above it).
    public var isBelow: Bool { self == .immersive || self == .wide || self == .fit }
}

public enum WindowControls {
    /// A control's height: this share of the window's height, kept between [minHeightPerM] and [maxHeightPerM] of
    /// the window's distance (1.3 to 2.3 degrees), so a small window's controls stay big enough to aim at and a big
    /// one's do not grow into bars.
    public static let heightFraction = 0.07
    public static let minHeightPerM = 0.022
    public static let maxHeightPerM = 0.04
    /// The gap to the window and the space between controls, as shares of a control's height.
    public static let gapShare = 0.45
    public static let spaceShare = 0.4
    /// The Move pill: this share of the window's width, at least three controls wide.
    public static let moveShare = 0.3
    /// The glass capsule round each group of round buttons, as a share of a control's height.
    public static let capsulePadShare = 0.16
    /// How much of a control's own height round it still catches the pointer (Android 0.5.45).
    public static let catchShare = 0.5
    /// Android's BarFade: shown while the pointer is on the window and 1.8 s after, then a 0.7 s fade.
    public static let stayS = 1.8
    public static let fadeS = 0.7

    /// A rectangle in the window's points.
    public struct Box: Equatable, Sendable {
        public var x0: Double, y0: Double, x1: Double, y1: Double
        public init(x0: Double, y0: Double, x1: Double, y1: Double) {
            self.x0 = x0; self.y0 = y0; self.x1 = x1; self.y1 = y1
        }
        public var width: Double { x1 - x0 }
        public var height: Double { y1 - y0 }
        public var midX: Double { (x0 + x1) / 2 }
        public var midY: Double { (y0 + y1) / 2 }
    }

    public struct Place: Equatable, Sendable {
        public var control: WindowControl
        public var box: Box
    }

    /// The glass capsule behind a group of round buttons: Back alone, Reload, Reset and Close together, and the
    /// three under the window together.
    public struct Capsule: Equatable, Sendable {
        public var box: Box
        public var radius: Double
        public var controls: [WindowControl]
    }

    public struct Layout: Equatable, Sendable {
        /// A control's height, the gap to the window and the space between controls, points.
        public var height: Double
        public var gap: Double
        public var space: Double
        public var places: [Place]
        public var capsules: [Capsule]

        public func box(_ c: WindowControl) -> Box? { places.first { $0.control == c }?.box }
    }

    /// The controls a window has. Pocket XR's own panels (the launcher, the Control Center) have no Back or Reload
    /// and nothing under them; a PC screen has Immersive under it; a web page all three.
    public static func controls(for kind: SpaceWindowKind) -> [WindowControl] {
        switch kind {
        case .web: return WindowControl.allCases
        case .pcScreen: return [.back, .move, .reload, .reset, .close, .immersive]
        case .launcher, .controlCenter: return [.move, .reset, .close]
        }
    }

    /// The layout of [controls] round a window [width] by [height] points that is [heightDeg] tall.
    public static func layout(width: Double, height: Double, heightDeg: Double, controls: [WindowControl]) -> Layout {
        let w = max(width, 1), bodyH = max(height, 1)
        // The window's height over its distance; Android's limits are metres per metre of distance.
        let perDistance = max(2 * tan(max(heightDeg, 0.1) * .pi / 360), 1e-4)
        var h = min(max(heightFraction * bodyH, minHeightPerM * bodyH / perDistance), maxHeightPerM * bodyH / perDistance)
        var space = spaceShare * h
        // A centred pill of at least one control, with three buttons and three spaces on each side of it, must fit.
        let right = 3.0
        let needs = h + 2 * (right * h + right * space)
        if needs > w {
            let k = w / needs
            h *= k
            space *= k
        }
        let gap = gapShare * h
        let move = min(max(moveShare * w, 3 * h), w - 2 * (right * h + right * space))
        let y0 = -gap - h
        var places = [Place]()
        func add(_ c: WindowControl, _ x0: Double, _ x1: Double, _ top: Double) {
            if controls.contains(c) { places.append(Place(control: c, box: Box(x0: x0, y0: top, x1: x1, y1: top + h))) }
        }
        add(.back, 0, h, y0)
        add(.move, w / 2 - move / 2, w / 2 + move / 2, y0)
        add(.reload, w - (3 * h + 2 * space), w - (2 * h + 2 * space), y0)
        add(.reset, w - (2 * h + space), w - (h + space), y0)
        add(.close, w - h, w, y0)
        // Under the window: the ones it has, side by side and centred (Wide view in the middle when all three are there).
        let below = [WindowControl.immersive, .wide, .fit].filter { controls.contains($0) }
        if !below.isEmpty {
            let n = Double(below.count)
            var x = w / 2 - (n * h + (n - 1) * space) / 2
            for c in below {
                add(c, x, x + h, bodyH + gap)
                x += h + space
            }
        }
        let pad = capsulePadShare * h
        var capsules = [Capsule]()
        for group in [[WindowControl.back], [.reload, .reset, .close], [.immersive, .wide, .fit]] {
            let ps = places.filter { group.contains($0.control) }
            guard !ps.isEmpty else { continue }
            capsules.append(Capsule(
                box: Box(x0: ps.map { $0.box.x0 }.min()! - pad, y0: ps.map { $0.box.y0 }.min()! - pad,
                         x1: ps.map { $0.box.x1 }.max()! + pad, y1: ps.map { $0.box.y1 }.max()! + pad),
                radius: h / 2 + pad, controls: ps.sorted { $0.box.x0 < $1.box.x0 }.map { $0.control }))
        }
        return Layout(height: h, gap: gap, space: space, places: places, capsules: capsules)
    }

    /// The layout for a window as it is now.
    public static func layout(_ w: SpaceWindow) -> Layout {
        layout(width: w.layoutWidth, height: w.layoutHeight, heightDeg: w.heightDeg, controls: controls(for: w.kind))
    }

    /// The control at [x], [y] (the window's points), or nil. Each control catches [catchShare] of its height round
    /// it; where two catch areas meet the nearer control wins, and a long Move pill wins along its length.
    public static func at(_ l: Layout, x: Double, y: Double) -> WindowControl? {
        let reach = catchShare * l.height
        var best: WindowControl?
        var bestD = Double.infinity
        for p in l.places {
            let b = p.box
            guard x >= b.x0 - reach, x <= b.x1 + reach, y >= b.y0 - reach, y <= b.y1 + reach else { continue }
            let dx = max(b.x0 - x, 0, x - b.x1), dy = max(b.y0 - y, 0, y - b.y1)
            let d = dx * dx + dy * dy
            if d < bestD {
                bestD = d
                best = p.control
            }
        }
        return best
    }

    /// How visible the controls are [sinceS] seconds after the pointer was last on the window (nil: never).
    public static func alpha(sinceS: Double?) -> Double {
        guard let s = sinceS else { return 0 }
        if s <= stayS { return 1 }
        return min(max(1 - (s - stayS) / fadeS, 0), 1)
    }

    /// Android's Reset: the window in front of the head, 0.2 m below the eyes, at its own distance.
    public static let resetBelowM = 0.2

    public static func resetPitchDeg(distance: Double) -> Double {
        let d = max(distance, resetBelowM * 1.01)
        return -asin(resetBelowM / d) * 180 / .pi
    }
}
