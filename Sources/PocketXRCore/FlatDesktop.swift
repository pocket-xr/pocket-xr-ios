import Foundation

/// Desktop mode (17 Dec 2026): the Space drawn flat, as a computer's desktop, for a monitor, a TV, AirPlay or glasses
/// that hold the picture still. The head is held still and nothing turns the view. A window's yaw, pitch and width,
/// all in degrees, become a place and a size on the screen by one scale, so moving, snapping and the window controls
/// keep working in the same units as in the Space.
///
/// Screen units here are degrees from the view's middle, x right and y down (yaw is left positive, pitch up
/// positive, so x = -yaw and y = -pitch). The app multiplies them by its points per degree.
public enum FlatDesktop {
    /// The gap between tiled windows and round the edge, degrees.
    public static let gapDeg = 1.2
    /// Room kept above and under each window for its floating controls (WindowControls), degrees.
    public static let controlsDeg = 3.0

    /// A rectangle in screen degrees from the view's middle, x right and y down.
    public struct Rect: Equatable, Sendable {
        public var x0: Double
        public var y0: Double
        public var x1: Double
        public var y1: Double

        public init(x0: Double, y0: Double, x1: Double, y1: Double) {
            self.x0 = x0
            self.y0 = y0
            self.x1 = x1
            self.y1 = y1
        }

        public var width: Double { x1 - x0 }
        public var height: Double { y1 - y0 }
        public var midX: Double { (x0 + x1) / 2 }
        public var midY: Double { (y0 + y1) / 2 }
    }

    /// A window's height on the desktop, degrees: its width over its shape, so its content is never stretched.
    public static func heightDeg(_ w: SpaceWindow) -> Double {
        w.widthDeg / max(w.aspect, 0.01)
    }

    /// Where a window is on the desktop.
    public static func rect(_ w: SpaceWindow) -> Rect {
        let h = heightDeg(w)
        let x = -w.yawDeg, y = -w.pitchDeg
        return Rect(x0: x - w.widthDeg / 2, y0: y - h / 2, x1: x + w.widthDeg / 2, y1: y + h / 2)
    }

    /// The pointer's place on the desktop.
    public static func point(_ aim: SpaceAim) -> (x: Double, y: Double) {
        (-aim.yawDeg, -aim.pitchDeg)
    }

    /// The aim at a place on the desktop.
    public static func aim(x: Double, y: Double) -> SpaceAim {
        SpaceAim(yawDeg: -x, pitchDeg: -y)
    }

    /// The aim at [u], [v] on a window (0...1 from its top left).
    public static func aim(on w: SpaceWindow, u: Double, v: Double) -> SpaceAim {
        let r = rect(w)
        return aim(x: r.x0 + u * r.width, y: r.y0 + v * r.height)
    }

    /// The windows back to front: farthest first as in the Space, then by the order they were opened, and the
    /// focused window on top of the ones as near as it. Drawing and the pointer both use this order.
    public static func order(_ windows: [SpaceWindow], focused: UUID?) -> [UUID] {
        let indexed = windows.enumerated().map { (i: $0.offset, w: $0.element) }
        return indexed.sorted { a, b in
            if abs(a.w.distance - b.w.distance) > 1e-6 { return a.w.distance > b.w.distance }
            let af = a.w.id == focused, bf = b.w.id == focused
            if af != bf { return bf }
            return a.i < b.i
        }.map { $0.w.id }
    }

    /// The window or window control under the pointer, the front one where they overlap (as
    /// SpaceWindows.hitWithControls, on the flat desktop).
    public static func hit(_ s: SpaceWindows, _ aim: SpaceAim) -> SpaceHit? {
        let p = point(aim)
        let gone = s.faded.union(s.hidden)
        for id in order(s.windows, focused: s.focused).reversed() where !gone.contains(id) {
            guard let w = s.window(id) else { continue }
            let r = rect(w)
            guard r.width > 0, r.height > 0 else { continue }
            let u = (p.x - r.x0) / r.width, v = (p.y - r.y0) / r.height
            if u >= 0, u <= 1, v >= 0, v <= 1 {
                return SpaceHit(id: id, u: u, v: v, distance: w.distance)
            }
            if let c = WindowControls.at(WindowControls.layout(w), x: u * w.layoutWidth, y: v * w.layoutHeight) {
                return SpaceHit(id: id, u: u, v: v, distance: w.distance, control: c)
            }
        }
        return nil
    }

    /// Places for [aspects.count] windows (each width / height) tiled in a grid that fills a view [viewWidthDeg] by
    /// [viewHeightDeg], less [bottomDeg] kept free at the bottom for the dock. The column count that leaves the
    /// windows largest is taken. Places are yaw, pitch and width, in the order given.
    public static func tile(aspects: [Double], viewWidthDeg: Double, viewHeightDeg: Double, bottomDeg: Double = 0)
        -> [(yawDeg: Double, pitchDeg: Double, widthDeg: Double)] {
        let n = aspects.count
        guard n > 0 else { return [] }
        let top = -viewHeightDeg / 2 + gapDeg
        let bottom = viewHeightDeg / 2 - max(bottomDeg, 0) - gapDeg
        let left = -viewWidthDeg / 2 + gapDeg
        let areaW = max(viewWidthDeg - 2 * gapDeg, 1)
        let areaH = max(bottom - top, 1)
        var best: (cols: Int, score: Double) = (1, -1)
        for cols in 1...n {
            let rows = (n + cols - 1) / cols
            let cellW = (areaW - Double(cols - 1) * gapDeg) / Double(cols)
            let cellH = (areaH - Double(rows - 1) * gapDeg) / Double(rows)
            guard cellW > 0, cellH > 0 else { continue }
            // The smallest window's area: the grid that keeps every window large wins.
            let smallest = aspects.map { a -> Double in
                let w = min(cellW, max(cellH - 2 * controlsDeg, 1) * max(a, 0.01))
                return w * w / max(a, 0.01)
            }.min() ?? 0
            if smallest > best.score + 1e-9 { best = (cols, smallest) }
        }
        let cols = best.cols
        let rows = (n + cols - 1) / cols
        let cellW = (areaW - Double(cols - 1) * gapDeg) / Double(cols)
        let cellH = (areaH - Double(rows - 1) * gapDeg) / Double(rows)
        var out = [(yawDeg: Double, pitchDeg: Double, widthDeg: Double)]()
        for (i, a) in aspects.enumerated() {
            let row = i / cols, col = i % cols
            // A last row with fewer windows is centred.
            let inRow = row == rows - 1 ? n - row * cols : cols
            let rowW = Double(inRow) * cellW + Double(inRow - 1) * gapDeg
            let rowLeft = left + (areaW - rowW) / 2
            let x = rowLeft + Double(col) * (cellW + gapDeg) + cellW / 2
            let y = top + Double(row) * (cellH + gapDeg) + cellH / 2
            let w = min(cellW, max(cellH - 2 * controlsDeg, 1) * max(a, 0.01))
            out.append((yawDeg: -x, pitchDeg: -y, widthDeg: w))
        }
        return out
    }

    /// Moves a window (and shrinks it if it is larger than the view) so it is wholly on a view [viewWidthDeg] by
    /// [viewHeightDeg], above [bottomDeg] kept for the dock.
    public static func keepInside(_ w: inout SpaceWindow, viewWidthDeg: Double, viewHeightDeg: Double, bottomDeg: Double = 0) {
        let areaW = max(viewWidthDeg - 2 * gapDeg, 1)
        let areaH = max(viewHeightDeg - max(bottomDeg, 0) - 2 * gapDeg - 2 * controlsDeg, 1)
        if w.widthDeg > areaW { w.widthDeg = areaW }
        if heightDeg(w) > areaH { w.widthDeg = areaH * max(w.aspect, 0.01) }
        let r = rect(w)
        let minX = -viewWidthDeg / 2 + gapDeg, maxX = viewWidthDeg / 2 - gapDeg
        let minY = -viewHeightDeg / 2 + gapDeg + controlsDeg
        let maxY = viewHeightDeg / 2 - max(bottomDeg, 0) - gapDeg - controlsDeg
        var dx = 0.0, dy = 0.0
        if r.x0 < minX { dx = minX - r.x0 } else if r.x1 > maxX { dx = maxX - r.x1 }
        if r.y0 < minY { dy = minY - r.y0 } else if r.y1 > maxY { dy = maxY - r.y1 }
        w.yawDeg -= dx
        w.pitchDeg -= dy
    }
}

/// Snap layouts in Desktop mode (18 Dec 2026, Mike: "just like Windows 11"). Dragging a window over the desktop
/// shows the column it will fill; letting go fills it. Columns about a view's width, not halves and quarters: build 21
/// on the 108 degree ultrawide desktop made a top half 9.5 times wider than tall, drawn as one flat panel stretched
/// towards its ends, and the left and right edges were out of the pointer's reach (Mike's log and video, 18 Dec).
public struct DesktopSnap: Equatable, Sendable {
    public var column: Int
    public var columns: Int

    /// A column's rough width, degrees: two on a view-sized desktop (67.6), three on the ultrawide (108).
    public static let columnDeg = 36.0

    /// How many columns a desktop this wide has.
    public static func columns(widthDeg: Double) -> Int {
        let a = max(widthDeg - 2 * FlatDesktop.gapDeg, 1)
        return max(1, Int((a / columnDeg).rounded()))
    }

    /// The column under the pointer at [x], [y] (desktop degrees) on a desktop [widthDeg] by [heightDeg] with
    /// [bottomDeg] kept for the dock; nil over the dock or off the desktop's top.
    public static func zone(x: Double, y: Double, widthDeg: Double, heightDeg: Double, bottomDeg: Double = 0) -> DesktopSnap? {
        let a = area(widthDeg: widthDeg, heightDeg: heightDeg, bottomDeg: bottomDeg)
        guard y >= a.y0 - FlatDesktop.gapDeg, y <= a.y1 + FlatDesktop.gapDeg else { return nil }
        let n = columns(widthDeg: widthDeg)
        let c = Int(((x - a.x0) / (a.width / Double(n))).rounded(.down))
        return DesktopSnap(column: min(max(c, 0), n - 1), columns: n)
    }

    /// The desktop less its edge gap and the dock.
    public static func area(widthDeg: Double, heightDeg: Double, bottomDeg: Double = 0) -> FlatDesktop.Rect {
        let g = FlatDesktop.gapDeg
        return FlatDesktop.Rect(x0: -widthDeg / 2 + g, y0: -heightDeg / 2 + g,
                                x1: widthDeg / 2 - g, y1: heightDeg / 2 - max(bottomDeg, 0) - g)
    }

    /// The part of the desktop this column fills, degrees.
    public func rect(widthDeg: Double, heightDeg: Double, bottomDeg: Double = 0) -> FlatDesktop.Rect {
        let a = Self.area(widthDeg: widthDeg, heightDeg: heightDeg, bottomDeg: bottomDeg)
        let g = FlatDesktop.gapDeg
        let n = Double(columns)
        let w = (a.width - (n - 1) * g) / n
        let x0 = a.x0 + Double(column) * (w + g)
        return FlatDesktop.Rect(x0: x0, y0: a.y0, x1: x0 + w, y1: a.y1)
    }

    /// For the log: "left half", "middle third", "column 2 of 4".
    public var name: String {
        switch (columns, column) {
        case (1, _): return "whole desktop"
        case (2, 0): return "left half"
        case (2, _): return "right half"
        case (3, 0): return "left third"
        case (3, 1): return "middle third"
        case (3, _): return "right third"
        default: return "column \(column + 1) of \(columns)"
        }
    }

    /// A window's content shape that fills [r], room kept above and under it for its controls (width / height).
    public static func fillAspect(_ r: FlatDesktop.Rect) -> Double {
        r.width / max(r.height - 2 * FlatDesktop.controlsDeg, 1)
    }

    /// The largest window of [aspect] centred in [r], room kept for its controls: yaw, pitch and width.
    public static func place(aspect: Double, in r: FlatDesktop.Rect) -> (yawDeg: Double, pitchDeg: Double, widthDeg: Double) {
        let w = min(r.width, max(r.height - 2 * FlatDesktop.controlsDeg, 1) * max(aspect, 0.01))
        return (yawDeg: -r.midX, pitchDeg: -r.midY, widthDeg: w)
    }
}
