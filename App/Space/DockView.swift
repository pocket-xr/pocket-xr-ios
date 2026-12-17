import PocketXRCore
import UIKit

/// What the dock shows for one item.
struct DockTile: Equatable {
    var item: DockItem
    var symbol: String
    /// Shown beside the symbol for an open window; pins and Apps show the symbol alone.
    var title: String?
    var focused = false
}

/// The dock along the bottom of the desktop (17 Dec 2026): Apps, the pinned sites, a divider, a button for each open
/// window, and the time. Drawn flat over the windows, never turned by the head. The pointer finds an item with
/// `index(at:)`; nothing here takes touches.
final class DockView: UIView {
    private let bar = UIView()
    private let clock = UILabel()
    private var tileViews = [UIView]()
    private var divider = UIView()
    private(set) var tiles = [DockTile]()
    private var hovered: Int?
    private var minuteTimer: Timer?
    /// The scale for this view's height (1 at 1080 points).
    private var unit: CGFloat = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        bar.backgroundColor = UIColor(Look.glass)
        bar.layer.borderColor = UIColor(Look.rim).cgColor
        bar.layer.borderWidth = 2
        bar.layer.cornerCurve = .continuous
        addSubview(bar)
        divider.backgroundColor = UIColor(Look.rim)
        bar.addSubview(divider)
        clock.textColor = UIColor(Look.ink)
        clock.textAlignment = .center
        bar.addSubview(clock)
        tick()
        minuteTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit { minuteTimer?.invalidate() }

    private func tick() {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        clock.text = f.string(from: Date())
    }

    /// The dock's height for a view [height] points tall, with the gap under it.
    static func reserve(viewHeight: CGFloat) -> CGFloat {
        let u = max(viewHeight, 1) / 1080
        return (barHeight + bottomGap + 10) * u
    }

    private static let barHeight: CGFloat = 76
    private static let bottomGap: CGFloat = 22
    private static let tileSize: CGFloat = 58
    private static let windowWidth: CGFloat = 230
    private static let space: CGFloat = 10
    private static let pad: CGFloat = 9
    private static let clockWidth: CGFloat = 120

    /// Brings the dock up to date; rebuilds its tiles only when they changed.
    func show(_ new: [DockTile], hovered h: Int?) {
        if new != tiles {
            tiles = new
            rebuild()
        }
        if h != hovered {
            hovered = h
            light()
        }
    }

    private func rebuild() {
        tileViews.forEach { $0.removeFromSuperview() }
        tileViews = tiles.map { makeTile($0) }
        tileViews.forEach { bar.addSubview($0) }
        light()
        setNeedsLayout()
    }

    private func makeTile(_ t: DockTile) -> UIView {
        let v = UIView()
        v.layer.cornerCurve = .continuous
        let image = UIImageView(image: UIImage(systemName: t.symbol) ?? UIImage(systemName: "globe"))
        image.tintColor = UIColor(Look.ink)
        image.contentMode = .scaleAspectFit
        image.tag = 1
        v.addSubview(image)
        if let title = t.title {
            let l = UILabel()
            l.text = title
            l.textColor = UIColor(Look.ink)
            l.lineBreakMode = .byTruncatingTail
            l.tag = 2
            v.addSubview(l)
        }
        // A dot under an open window's button; the focused one is lit.
        let dot = UIView()
        dot.tag = 3
        dot.backgroundColor = UIColor(t.focused ? Look.accent : Look.ink3)
        dot.isHidden = t.title == nil
        v.addSubview(dot)
        return v
    }

    private func light() {
        for (i, v) in tileViews.enumerated() {
            let t = tiles[i]
            v.backgroundColor = i == hovered ? UIColor(Look.glassHover)
                : (t.focused ? UIColor(Look.control) : (t.title != nil ? UIColor(Look.glassRaised) : .clear))
            v.layer.borderWidth = i == hovered ? 2 : 0
            v.layer.borderColor = UIColor(Look.accent).cgColor
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        unit = max(bounds.height, 1) / 1080
        let u = unit
        let tile = Self.tileSize * u, space = Self.space * u, pad = Self.pad * u
        let barH = Self.barHeight * u
        let pins = tiles.filter { $0.title == nil }.count
        let windows = tiles.count - pins
        let fixed = CGFloat(pins) * tile + CGFloat(max(tiles.count - 1, 0)) * space + 2 * pad + Self.clockWidth * u
            + (windows > 0 ? 2 * space : 0)
        let maxBar = bounds.width * 0.92
        let windowW = windows == 0 ? 0 : max(min(Self.windowWidth * u, (maxBar - fixed) / CGFloat(windows)), tile)
        let barW = min(fixed + CGFloat(windows) * windowW, maxBar)
        bar.frame = CGRect(x: (bounds.width - barW) / 2, y: bounds.height - Self.bottomGap * u - barH, width: barW, height: barH)
        bar.layer.cornerRadius = barH / 2.6
        var x = pad
        let y = (barH - tile) / 2
        divider.isHidden = windows == 0
        for (i, v) in tileViews.enumerated() {
            let t = tiles[i]
            if t.title != nil, i > 0, tiles[i - 1].title == nil {
                divider.frame = CGRect(x: x, y: barH * 0.22, width: max(2 * u, 1), height: barH * 0.56)
                x += 2 * space
            }
            let w = t.title == nil ? tile : windowW
            v.frame = CGRect(x: x, y: y, width: w, height: tile)
            v.layer.cornerRadius = tile * 0.26
            let icon = tile * (t.title == nil ? 0.56 : 0.46)
            if let image = v.viewWithTag(1) {
                image.frame = t.title == nil
                    ? CGRect(x: (w - icon) / 2, y: (tile - icon) / 2, width: icon, height: icon)
                    : CGRect(x: tile * 0.22, y: (tile - icon) / 2, width: icon, height: icon)
            }
            if let l = v.viewWithTag(2) as? UILabel {
                l.font = .systemFont(ofSize: 20 * u, weight: .medium)
                let lx = tile * 0.22 + icon + 10 * u
                l.frame = CGRect(x: lx, y: 0, width: max(w - lx - 12 * u, 0), height: tile)
            }
            if let dot = v.viewWithTag(3) {
                let d = 6 * u
                dot.frame = CGRect(x: (w - d) / 2, y: tile - d - 3 * u, width: d, height: d)
                dot.layer.cornerRadius = d / 2
            }
            x += w + space
        }
        clock.font = .monospacedDigitSystemFont(ofSize: 24 * u, weight: .semibold)
        clock.frame = CGRect(x: barW - pad - Self.clockWidth * u, y: 0, width: Self.clockWidth * u, height: barH)
    }

    /// The item under [p] (this view's points), or nil.
    func index(at p: CGPoint) -> Int? {
        guard !isHidden else { return nil }
        let local = bar.convert(p, from: self)
        guard bar.bounds.contains(local) else { return nil }
        let space = Self.space * unit
        return tileViews.firstIndex { $0.frame.insetBy(dx: -space / 2, dy: -space).contains(local) }
    }

    /// The middle of item [i], in this view's points (the self-test aims there).
    func centre(of i: Int) -> CGPoint? {
        guard tileViews.indices.contains(i) else { return nil }
        let f = tileViews[i].frame
        return convert(CGPoint(x: f.midX, y: f.midY), from: bar)
    }

    /// True when [p] is anywhere on the dock's bar, so the pointer there reaches no window under it.
    func covers(_ p: CGPoint) -> Bool {
        !isHidden && bar.frame.contains(p)
    }
}
