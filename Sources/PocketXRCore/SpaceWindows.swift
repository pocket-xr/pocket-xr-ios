import Foundation

// The iOS Space's windows: each one placed on its own (as on Android, where every window has its own size and
// distance), moved, resized, pushed, pulled, snapped and arranged, and found under the pointer. Pure arithmetic, so
// Checks/WindowChecks.swift covers it without a screen. Written for Pocket XR for iOS; not used by the Mac app.

/// What a window shows.
public enum SpaceWindowKind: Codable, Equatable, Sendable {
    /// A web page.
    case web(url: String)
    /// Pocket XR's app launcher.
    case launcher
    /// Pocket XR's Control Center.
    case controlCenter
    /// Another computer's screen, streamed (PC screen 1, 2 or 3: slot 0, 1, 2).
    case pcScreen(slot: Int)
    /// This iPhone's or iPad's own screen as it is now: a copy, from iOS's screen recording (OwnScreenWindow).
    case phoneScreen
}

public extension SpaceWindowKind {
    /// Kept between runs, in the settings file and in saved layouts. Not the Control Center (made new each time), and
    /// not the phone's own screen: iOS asks before each recording, so that window is opened by hand and never by itself.
    var isKept: Bool {
        switch self {
        case .controlCenter, .phoneScreen: return false
        default: return true
        }
    }

    /// A window of content (a web page, a PC screen, the phone's own screen): it takes part in Arrange and is counted
    /// among the windows. The launcher and the Control Center are Pocket XR's own panels and are not.
    var isContent: Bool {
        switch self {
        case .web, .pcScreen, .phoneScreen: return true
        default: return false
        }
    }
}

/// The phone's own screen as a window: what "This Mac's screen in the glasses" is on the Mac and "This PC's screen in
/// the glasses" on Windows. iOS lets an app record the screen once the user allows it (ReplayKit); the pictures are
/// drawn in a window like any other. Arithmetic only, so Checks/OwnScreenChecks.swift covers it without a phone.
public enum OwnScreenWindow {
    /// The picture's longer side in the window, points.
    public static let longSide = 900.0
    /// The longer side of a new window as seen, degrees: an upright phone is about this tall, an iPad on its side
    /// about this wide.
    public static let longSideDeg = 30.0

    /// How many quarter turns clockwise a picture needs to stand upright, from the orientation iOS gives with it
    /// (EXIF's numbers, as CGImagePropertyOrientation: 1 upright, 3 upside down, 6 a quarter turn clockwise needed,
    /// 8 a quarter turn the other way). Anything else, the mirrored ones too, counts as upright.
    public static func quarterTurns(orientation: Int) -> Int {
        switch orientation {
        case 3: return 2
        case 6: return 1
        case 8: return 3
        default: return 0
        }
    }

    /// The picture's size as it stands: a quarter turn swaps the sides.
    public static func shown(width: Int, height: Int, quarterTurns: Int) -> (width: Int, height: Int) {
        quarterTurns % 2 == 0 ? (width: width, height: height) : (width: height, height: width)
    }

    /// The window's content size in points for a picture of [width] by [height] (pixels or points, only the shape
    /// counts): the longer side [longSide], the shape kept. Nil for a picture of no size.
    public static func content(width: Double, height: Double) -> (width: Double, height: Double)? {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        return width >= height
            ? (width: longSide, height: (longSide * height / width).rounded())
            : (width: (longSide * width / height).rounded(), height: longSide)
    }

    /// A new window's width as seen, degrees, for a window of [aspect] (width / height, its keys included): the
    /// longer side [longSideDeg], within the widths a window may have.
    public static func widthDeg(aspect: Double) -> Double {
        guard aspect.isFinite, aspect > 0 else { return SpaceLayout.minWidthDeg }
        let w = aspect >= 1 ? longSideDeg : 2 * atan(tan(longSideDeg * .pi / 360) * aspect) * 180 / .pi
        return min(max(w, SpaceLayout.minWidthDeg), SpaceLayout.maxWidthDeg)
    }
}

/// One window in the Space.
public struct SpaceWindow: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var kind: SpaceWindowKind
    public var title: String
    /// Where it sits. The aspect always follows [layoutSize].
    public var yawDeg: Double
    public var pitchDeg: Double
    public var widthDeg: Double
    public var distance: Double
    public var curve: Double
    /// The size its content lays out at, in points (CSS pixels for a web page).
    public var layoutWidth: Double
    public var layoutHeight: Double
    /// A web page asked for as a desktop site (Wide view's nearest match on iOS).
    public var desktop: Bool

    public init(id: UUID = UUID(), kind: SpaceWindowKind, title: String, yawDeg: Double = 0, pitchDeg: Double = 0,
                widthDeg: Double = SpaceLayout.defaultWidthDeg, distance: Double = SpaceLayout.defaultDistance,
                curve: Double = 0, layoutWidth: Double, layoutHeight: Double, desktop: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.yawDeg = yawDeg
        self.pitchDeg = pitchDeg
        self.widthDeg = widthDeg
        self.distance = distance
        self.curve = curve
        self.layoutWidth = layoutWidth
        self.layoutHeight = layoutHeight
        self.desktop = desktop
    }

    public var aspect: Double { layoutWidth / max(layoutHeight, 1) }

    public var placement: PanelPlacement {
        PanelPlacement(yawDeg: yawDeg, pitchDeg: pitchDeg, widthDeg: widthDeg, aspect: aspect, distance: distance, curve: curve)
    }

    public var heightDeg: Double { SpaceLayout.heightDeg(widthDeg: widthDeg, aspect: aspect) }
}

/// Common window shapes, one tap each (Android 1.3.3's WindowShape): the window keeps about the same size.
public enum WindowShape: String, CaseIterable, Codable, Sendable {
    case wide = "16:9", laptop = "3:2", tablet = "4:3", square = "1:1", phone = "9:16"

    public var ratio: Double {
        switch self {
        case .wide: return 16.0 / 9
        case .laptop: return 3.0 / 2
        case .tablet: return 4.0 / 3
        case .square: return 1
        case .phone: return 9.0 / 16
        }
    }

    /// How close a shape must be to count as this one.
    public static let match = 0.03

    /// The shape a content area of [width] by [height] already is, or nil.
    public static func current(width: Double, height: Double) -> WindowShape? {
        let a = width / max(height, 1)
        return allCases.first { abs(a / $0.ratio - 1) <= match }
    }
}

/// A point in the Space as seen from the head: yaw (left positive) and pitch (up positive), degrees.
public struct SpaceAim: Codable, Equatable, Sendable {
    public var yawDeg: Double
    public var pitchDeg: Double

    public init(yawDeg: Double, pitchDeg: Double) {
        self.yawDeg = yawDeg
        self.pitchDeg = pitchDeg
    }

    /// The unit direction, in the Space's frame (x right, y up, -z ahead).
    public var direction: SIMD3<Double> {
        let y = yawDeg * .pi / 180, p = pitchDeg * .pi / 180
        return SIMD3(-sin(y) * cos(p), sin(p), -cos(y) * cos(p))
    }

    /// The aim along a direction.
    public static func of(_ d: SIMD3<Double>) -> SpaceAim {
        let len = max((d.x * d.x + d.y * d.y + d.z * d.z).squareRoot(), 1e-12)
        let u = d / len
        return SpaceAim(yawDeg: atan2(-u.x, -u.z) * 180 / .pi, pitchDeg: asin(max(-1, min(1, u.y))) * 180 / .pi)
    }

    /// Angles wrapped into -180...180.
    public static func wrap(_ deg: Double) -> Double {
        var d = deg.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }
}

/// Where the pointer meets a window: the window, and u, v 0...1 from its top left.
public struct SpaceHit: Equatable, Sendable {
    public var id: UUID
    public var u: Double
    public var v: Double
    public var distance: Double
}

public struct SpaceWindows: Codable, Equatable, Sendable {
    /// Windows' web layout sizes, points: a landscape tablet-like page by default.
    public static let webWidth = 1280.0
    public static let webHeight = 800.0
    public static let launcherWidth = 960.0
    public static let launcherHeight = 600.0
    public static let controlWidth = 760.0
    public static let controlHeight = 880.0
    /// A PC screen's picture area, points (16:9 at the usual stream size's shape).
    public static let pcWidth = 1600.0
    public static let pcHeight = 900.0
    /// At most six PC screens, as on Android since 1.6.20: one host instance each.
    public static let pcScreens = 6
    /// Two windows' facing edges closer than this snap together, degrees.
    public static let snapDeg = 3.0
    /// Pushing and pulling change the distance by this factor a step.
    public static let pushStep = 1.15
    /// The most windows open at once (each web window is a whole browser page in memory). Android 1.6.20 made it a
    /// setting, Windows in the Space, 6 to 12; the app sets it from SpaceSettings.windowLimit.
    public static var maxWindows = 8
    public static let windowLimitRange = 6...12

    public var windows: [SpaceWindow] = []
    public var focused: UUID?
    /// Lock screens: nothing moves or resizes; clicks, scrolls and typing still reach the windows.
    public var locked = false
    /// Windows that take no presses for now (Immersive's faded ones); not saved.
    public var hidden: Set<UUID> = []

    enum CodingKeys: String, CodingKey { case windows, focused, locked }

    public init() {}

    public func index(_ id: UUID) -> Int? { windows.firstIndex { $0.id == id } }

    public func window(_ id: UUID) -> SpaceWindow? { index(id).map { windows[$0] } }

    /// A new window, put where it can be seen: at [aim] if nothing is there, else beside the window there, on the
    /// side with more room. Becomes the focused one. Nil when [maxWindows] are open.
    @discardableResult
    public mutating func open(_ kind: SpaceWindowKind, title: String, layoutWidth: Double, layoutHeight: Double,
                              widthDeg: Double = SpaceLayout.defaultWidthDeg, distance: Double = SpaceLayout.defaultDistance,
                              at aim: SpaceAim) -> SpaceWindow? {
        guard windows.count < Self.maxWindows else { return nil }
        var w = SpaceWindow(kind: kind, title: title, yawDeg: aim.yawDeg, pitchDeg: clampPitch(aim.pitchDeg), widthDeg: widthDeg,
                            distance: distance, layoutWidth: layoutWidth, layoutHeight: layoutHeight)
        var tries = 0
        while let other = overlapping(w), tries < Self.maxWindows {
            let right = other.yawDeg - (other.widthDeg + w.widthDeg) / 2 - SpaceLayout.gapDeg
            let left = other.yawDeg + (other.widthDeg + w.widthDeg) / 2 + SpaceLayout.gapDeg
            w.yawDeg = abs(SpaceAim.wrap(right - aim.yawDeg)) <= abs(SpaceAim.wrap(left - aim.yawDeg)) ? right : left
            tries += 1
        }
        windows.append(w)
        focused = w.id
        return w
    }

    /// Moves a window sideways, on the side nearer where it is, until it overlaps no other. Not while locked.
    public mutating func makeRoom(for id: UUID) {
        guard !locked, let i = index(id) else { return }
        var w = windows[i]
        // The side is chosen once, at the first overlap, then kept: going back would land on the window just left.
        var goLeft: Bool?
        var tries = 0
        while let other = overlapping(w), tries < Self.maxWindows {
            let right = other.yawDeg - (other.widthDeg + w.widthDeg) / 2 - SpaceLayout.gapDeg
            let left = other.yawDeg + (other.widthDeg + w.widthDeg) / 2 + SpaceLayout.gapDeg
            if goLeft == nil { goLeft = abs(SpaceAim.wrap(left - w.yawDeg)) < abs(SpaceAim.wrap(right - w.yawDeg)) }
            w.yawDeg = SpaceAim.wrap(goLeft! ? left : right)
            tries += 1
        }
        windows[i] = w
    }

    /// The PC screen slot a new PC screen takes: the lowest one not open, or nil when all three are.
    public func freePcSlot() -> Int? {
        let used = Set(windows.compactMap { w -> Int? in if case .pcScreen(let s) = w.kind { return s } else { return nil } })
        return (0..<Self.pcScreens).first { !used.contains($0) }
    }

    /// The first other window whose angular box overlaps [w]'s.
    public func overlapping(_ w: SpaceWindow) -> SpaceWindow? {
        windows.first { o in
            o.id != w.id
                && abs(SpaceAim.wrap(o.yawDeg - w.yawDeg)) < (o.widthDeg + w.widthDeg) / 2
                && abs(o.pitchDeg - w.pitchDeg) < (o.heightDeg + w.heightDeg) / 2
        }
    }

    public mutating func close(_ id: UUID) {
        windows.removeAll { $0.id == id }
        if focused == id { focused = windows.last?.id }
    }

    public mutating func focus(_ id: UUID?) {
        guard let id = id, index(id) != nil else { return }
        focused = id
    }

    /// The next (or previous) window by position left to right, from the focused one.
    public mutating func focusNext(forward: Bool) {
        guard !windows.isEmpty else { return }
        // Left to right is falling yaw (yaw is left positive).
        let order = windows.sorted { $0.yawDeg > $1.yawDeg }.map { $0.id }
        guard let f = focused, let at = order.firstIndex(of: f) else { focused = order.first; return }
        let next = (at + (forward ? 1 : -1) + order.count) % order.count
        focused = order[next]
    }

    func clampPitch(_ p: Double) -> Double { min(max(p, -SpaceLayout.maxPitchDeg), SpaceLayout.maxPitchDeg) }

    /// Moves a window by [dYaw], [dPitch] degrees. Not while locked.
    public mutating func move(_ id: UUID, dYawDeg: Double, dPitchDeg: Double) {
        guard !locked, let i = index(id) else { return }
        windows[i].yawDeg = SpaceAim.wrap(windows[i].yawDeg + dYawDeg)
        windows[i].pitchDeg = clampPitch(windows[i].pitchDeg + dPitchDeg)
    }

    /// Makes a window [dWidthDeg] wider (narrower when negative), keeping its middle. Not while locked.
    public mutating func resize(_ id: UUID, dWidthDeg: Double) {
        guard !locked, let i = index(id) else { return }
        windows[i].widthDeg = min(max(windows[i].widthDeg + dWidthDeg, SpaceLayout.minWidthDeg), SpaceLayout.maxWidthDeg)
    }

    /// Pushes a window further ([steps] > 0) or pulls it closer, keeping its angular size, so it looks the same
    /// size but sits at another depth. Not while locked.
    public mutating func push(_ id: UUID, steps: Double) {
        guard !locked, let i = index(id) else { return }
        let d = windows[i].distance * pow(Self.pushStep, steps)
        windows[i].distance = min(max(d, SpaceLayout.minDistance), SpaceLayout.maxDistance)
    }

    /// Bends a window by [dCurve] (0 flat up to PanelCurve.maxCurve). Not while locked.
    public mutating func bend(_ id: UUID, dCurve: Double) {
        guard !locked, let i = index(id) else { return }
        windows[i].curve = min(max(windows[i].curve + dCurve, 0), PanelCurve.maxCurve)
    }

    /// Changes a window's layout size (its shape), keeping its width in degrees.
    public mutating func reshape(_ id: UUID, layoutWidth: Double, layoutHeight: Double) {
        guard !locked, let i = index(id) else { return }
        windows[i].layoutWidth = max(layoutWidth, 200)
        windows[i].layoutHeight = max(layoutHeight, 200)
    }

    /// Changes a window's layout size when its picture changes shape by itself (the phone's own screen, turned on its
    /// side): the window keeps about the area it had as seen, its width scaled by the square root of the aspect's
    /// change, as [shape] does. Not while locked.
    public mutating func reshapeKeepingArea(_ id: UUID, layoutWidth: Double, layoutHeight: Double) {
        guard !locked, let i = index(id) else { return }
        let oldAspect = windows[i].aspect
        windows[i].layoutWidth = max(layoutWidth, 200)
        windows[i].layoutHeight = max(layoutHeight, 200)
        let k = (windows[i].aspect / max(oldAspect, 1e-9)).squareRoot()
        windows[i].widthDeg = min(max(windows[i].widthDeg * k, SpaceLayout.minWidthDeg), SpaceLayout.maxWidthDeg)
    }

    /// Gives a window's content (its layout size less [barHeight], the window keys under it) [shape]'s proportions,
    /// keeping the content's area in points and the window's angular size about the same. Not while locked.
    public mutating func shape(_ id: UUID, _ shape: WindowShape, barHeight: Double) {
        guard !locked, let i = index(id) else { return }
        let w = windows[i]
        let contentH = max(w.layoutHeight - barHeight, 1)
        let area = w.layoutWidth * contentH
        let newW = (area * shape.ratio).squareRoot()
        let newH = (area / shape.ratio).squareRoot()
        let oldAspect = w.aspect
        windows[i].layoutWidth = newW.rounded()
        windows[i].layoutHeight = (newH + barHeight).rounded()
        // The window's angular area stays about the same: width scales with the square root of the aspect's change.
        let k = (windows[i].aspect / oldAspect).squareRoot()
        windows[i].widthDeg = min(max(w.widthDeg * k, SpaceLayout.minWidthDeg), SpaceLayout.maxWidthDeg)
    }

    /// Snaps a window next to a neighbour whose facing edge is within [snapDeg], one gap apart and at the same
    /// pitch. Returns whether it moved.
    @discardableResult
    public mutating func snap(_ id: UUID) -> Bool {
        guard !locked, let i = index(id) else { return false }
        let w = windows[i]
        var best: (yaw: Double, pitch: Double, miss: Double)?
        for o in windows where o.id != id {
            guard abs(o.pitchDeg - w.pitchDeg) < (o.heightDeg + w.heightDeg) / 2 else { continue }
            let half = (o.widthDeg + w.widthDeg) / 2 + SpaceLayout.gapDeg
            for target in [o.yawDeg + half, o.yawDeg - half] {
                let miss = abs(SpaceAim.wrap(target - w.yawDeg))
                if miss <= Self.snapDeg + SpaceLayout.gapDeg, miss < (best?.miss ?? .infinity) {
                    best = (yaw: SpaceAim.wrap(target), pitch: o.pitchDeg, miss: miss)
                }
            }
        }
        guard let b = best else { return false }
        windows[i].yawDeg = b.yaw
        windows[i].pitchDeg = b.pitch
        return true
    }

    /// Moves every window together (Adjust all). Not while locked.
    public mutating func moveAll(dYawDeg: Double, dPitchDeg: Double) {
        guard !locked else { return }
        for i in windows.indices {
            windows[i].yawDeg = SpaceAim.wrap(windows[i].yawDeg + dYawDeg)
            windows[i].pitchDeg = clampPitch(windows[i].pitchDeg + dPitchDeg)
        }
    }

    /// Pushes or pulls every window together. Not while locked.
    public mutating func pushAll(steps: Double) {
        for w in windows { push(w.id, steps: steps) }
    }

    /// Resizes every window together. Not while locked.
    public mutating func resizeAll(dWidthDeg: Double) {
        for w in windows { resize(w.id, dWidthDeg: dWidthDeg) }
    }

    /// Lays the windows out with one of the premade arrangements, centred on [centreYawDeg]. The first three
    /// windows (left to right as they are) take the layout's places; any more go in a row below. Not while locked.
    public mutating func arrange(_ layout: ArrangeLayout, centreYawDeg: Double = 0, widthDeg: Double = SpaceLayout.defaultWidthDeg,
                                 distance: Double = SpaceLayout.defaultDistance) {
        guard !locked, !windows.isEmpty else { return }
        let order = windows.sorted { $0.yawDeg > $1.yawDeg }.map { $0.id }
        let main = Array(order.prefix(3))
        let placed = SpaceLayout.arrange(layout: layout, aspects: main.map { window($0)!.aspect }, widthDeg: widthDeg,
                                         distance: distance, curve: 0)
        for (k, id) in main.enumerated() {
            guard let i = index(id), k < placed.count else { continue }
            windows[i].yawDeg = SpaceAim.wrap(placed[k].yawDeg + centreYawDeg)
            windows[i].pitchDeg = placed[k].pitchDeg
            windows[i].widthDeg = placed[k].widthDeg
            windows[i].distance = placed[k].distance
            windows[i].curve = 0
        }
        let rest = Array(order.dropFirst(3))
        if !rest.isEmpty {
            let row = SpaceLayout.row(aspects: rest.map { window($0)!.aspect }, widthDeg: widthDeg * 0.6, distance: distance)
            for (k, id) in rest.enumerated() {
                guard let i = index(id) else { continue }
                windows[i].yawDeg = SpaceAim.wrap(row[k].yawDeg + centreYawDeg)
                windows[i].pitchDeg = -SpaceLayout.maxPitchDeg * 0.8
                windows[i].widthDeg = row[k].widthDeg
                windows[i].distance = distance
                windows[i].curve = 0
            }
        }
    }

    /// Android 1.6.53: with the launcher open, windows nearer than it fade out, so they never cover its apps, and the
    /// pointer goes through them to the launcher.
    public var faded: Set<UUID> {
        guard let l = windows.first(where: { $0.kind == .launcher }) else { return [] }
        return Set(windows.filter { $0.kind != .launcher && $0.distance < l.distance - 0.01 }.map { $0.id })
    }

    /// The window under [aim] and where on it, nearest first where windows overlap.
    public func hit(_ aim: SpaceAim) -> SpaceHit? {
        let d = aim.direction
        var best: SpaceHit?
        let gone = faded.union(hidden)
        for w in windows where !gone.contains(w.id) {
            guard let h = PanelCurve.intersect(w.placement, direction: d), abs(h.x) <= 0.5, abs(h.y) <= 0.5 else { continue }
            if h.t < (best?.distance ?? .infinity) {
                best = SpaceHit(id: w.id, u: h.x + 0.5, v: 0.5 - h.y, distance: h.t)
            }
        }
        return best
    }

    /// The point in the Space's frame at [u], [v] on a window (0...1 from its top left), for drawing the pointer.
    public func point(_ id: UUID, u: Double, v: Double) -> SIMD3<Double>? {
        guard let w = window(id) else { return nil }
        return PanelCurve.point(w.placement, x: u - 0.5, y: 0.5 - v)
    }
}

/// The pointer: an aim in the Space, moved by the trackpad, the Spatial Mouse or a mouse, kept within the view.
public struct SpacePointer: Codable, Equatable, Sendable {
    /// Trackpad points per degree at speed 1.
    public static let pointsPerDeg = 14.0
    /// The pointer stays this far inside the view's edge, degrees.
    public static let edgeDeg = 2.0

    public var aim = SpaceAim(yawDeg: 0, pitchDeg: 0)

    public init() {}

    /// Moves by a trackpad drag of [dx], [dy] points (right and down positive) at [speed].
    public mutating func drag(dx: Double, dy: Double, speed: Double = 1) {
        aim.yawDeg = SpaceAim.wrap(aim.yawDeg - dx * speed / Self.pointsPerDeg)
        aim.pitchDeg = min(max(aim.pitchDeg - dy * speed / Self.pointsPerDeg, -80), 80)
    }

    /// Keeps the pointer within a view centred on [view] that is [halfWidthDeg] by [halfHeightDeg] each way.
    /// Returns how far the pointer was past the edge (yaw, pitch degrees, 0 when inside), which a view with no head
    /// tracking uses to pan.
    @discardableResult
    public mutating func keep(inside view: SpaceAim, halfWidthDeg: Double, halfHeightDeg: Double) -> (yawDeg: Double, pitchDeg: Double) {
        let hw = max(halfWidthDeg - Self.edgeDeg, 1), hh = max(halfHeightDeg - Self.edgeDeg, 1)
        let dy = SpaceAim.wrap(aim.yawDeg - view.yawDeg)
        let dp = aim.pitchDeg - view.pitchDeg
        let cy = min(max(dy, -hw), hw), cp = min(max(dp, -hh), hh)
        aim.yawDeg = SpaceAim.wrap(view.yawDeg + cy)
        aim.pitchDeg = view.pitchDeg + cp
        return (yawDeg: dy - cy, pitchDeg: dp - cp)
    }
}
