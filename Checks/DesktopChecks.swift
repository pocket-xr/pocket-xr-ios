import Foundation

// Desktop mode and the dock (Sources/PocketXRCore/FlatDesktop.swift, Dock.swift), 17 Dec 2026.

func desktopChecks() {
    snapChecks()
    // A window's place on the flat desktop: yaw left positive is x left, pitch up positive is y up (screen y down).
    let w = SpaceWindow(kind: .web(url: "https://example.com"), title: "A", yawDeg: 10, pitchDeg: 5, widthDeg: 32,
                        layoutWidth: 1280, layoutHeight: 800)
    let r = FlatDesktop.rect(w)
    check(near(r.midX, -10) && near(r.midY, -5), "a window's middle is at x = -yaw, y = -pitch")
    check(near(r.width, 32) && near(r.height, 20), "its height follows its shape (1280 x 800 at 32 degrees is 20 tall)")

    // The aim on a window and the hit agree, corners included.
    var s = SpaceWindows()
    s.windows = [w]
    s.focused = w.id
    for (u, v) in [(0.5, 0.5), (0.1, 0.9), (0.9, 0.1), (0.0, 0.0)] {
        let h = FlatDesktop.hit(s, FlatDesktop.aim(on: w, u: u, v: v))
        check(h?.id == w.id && h?.control == nil && near(h?.u ?? -1, u, 1e-9) && near(h?.v ?? -1, v, 1e-9),
              "aim at \(u), \(v) hits the window there")
    }
    check(FlatDesktop.hit(s, SpaceAim(yawDeg: 60, pitchDeg: 0)) == nil, "nothing far beside the window")
    // Its Close button floats above its top right corner.
    if let close = WindowControls.layout(w).box(.close) {
        let aim = FlatDesktop.aim(on: w, u: (close.x0 + close.x1) / 2 / w.layoutWidth, v: (close.y0 + close.y1) / 2 / w.layoutHeight)
        check(FlatDesktop.hit(s, aim)?.control == .close, "the Close button above the window is found")
    } else {
        check(false, "a web window has a Close button")
    }

    // Overlapping windows: the focused one is on top, for drawing and for the pointer alike.
    let b = SpaceWindow(kind: .web(url: "https://b.example"), title: "B", yawDeg: 12, pitchDeg: 5, widthDeg: 32,
                        layoutWidth: 1280, layoutHeight: 800)
    s.windows = [w, b]
    s.focused = w.id
    check(FlatDesktop.order(s.windows, focused: s.focused).last == w.id, "the focused window is drawn last")
    check(FlatDesktop.hit(s, FlatDesktop.aim(on: w, u: 0.5, v: 0.5))?.id == w.id, "the focused window takes the pointer")
    s.focused = b.id
    check(FlatDesktop.hit(s, FlatDesktop.aim(on: w, u: 0.5, v: 0.5))?.id == b.id, "then the other one, once it is focused")
    var far = b
    far.distance = 3
    s.windows = [w, far]
    check(FlatDesktop.order(s.windows, focused: far.id).first == far.id, "a pushed back window stays behind")

    // Tiling: every window inside the view above the dock, none overlapping, controls' room kept.
    for n in 1...8 {
        let aspects = (0..<n).map { i in i % 3 == 2 ? 16.0 / 9 : 1.6 }
        let viewW = 38.0 * 16 / 9, viewH = 38.0, dock = 4.0
        let places = FlatDesktop.tile(aspects: aspects, viewWidthDeg: viewW, viewHeightDeg: viewH, bottomDeg: dock)
        check(places.count == n, "\(n) places for \(n) windows")
        let rects = zip(places, aspects).map { p, a in
            FlatDesktop.rect(SpaceWindow(kind: .web(url: "x"), title: "", yawDeg: p.yawDeg, pitchDeg: p.pitchDeg,
                                         widthDeg: p.widthDeg, layoutWidth: 1000 * a, layoutHeight: 1000))
        }
        let inside = rects.allSatisfy { r in
            r.x0 >= -viewW / 2 - 1e-9 && r.x1 <= viewW / 2 + 1e-9
                && r.y0 >= -viewH / 2 + FlatDesktop.controlsDeg - 1e-9 && r.y1 <= viewH / 2 - dock - FlatDesktop.controlsDeg + 1e-9
        }
        check(inside, "\(n) tiled windows are all on the screen, above the dock, with room for their controls")
        var apart = true
        for i in rects.indices { for j in rects.indices where j > i {
            let a = rects[i], c = rects[j]
            if a.x0 < c.x1 - 1e-9 && c.x0 < a.x1 - 1e-9 && a.y0 < c.y1 - 1e-9 && c.y0 < a.y1 - 1e-9 { apart = false }
        } }
        check(apart, "\(n) tiled windows do not overlap")
        check(rects.allSatisfy { $0.width > 8 }, "\(n) tiled windows stay a usable size")
    }
    let one = FlatDesktop.tile(aspects: [1.6], viewWidthDeg: 67.5, viewHeightDeg: 38, bottomDeg: 4)
    check(one.count == 1 && one[0].widthDeg > 40, "one window fills most of the desktop")

    // Keeping a window on the screen.
    var off = SpaceWindow(kind: .web(url: "x"), title: "", yawDeg: 50, pitchDeg: -30, widthDeg: 30, layoutWidth: 1280, layoutHeight: 800)
    FlatDesktop.keepInside(&off, viewWidthDeg: 67.5, viewHeightDeg: 38, bottomDeg: 4)
    let o = FlatDesktop.rect(off)
    check(o.x0 >= -33.75 && o.x1 <= 33.75 && o.y1 <= 19 - 4 - FlatDesktop.controlsDeg + 1e-9, "a window off the screen is brought back on")
    var huge = SpaceWindow(kind: .web(url: "x"), title: "", widthDeg: 120, layoutWidth: 1280, layoutHeight: 800)
    FlatDesktop.keepInside(&huge, viewWidthDeg: 67.5, viewHeightDeg: 38, bottomDeg: 4)
    check(huge.widthDeg < 67.5 && FlatDesktop.heightDeg(huge) <= 38 - 4, "a window larger than the screen is made to fit")

    // The dock.
    check(Dock.site("https://www.YouTube.com/watch?v=1") == "youtube.com", "a site is its host, no www., lower case")
    check(Dock.site("pocketxr:files") == "pocketxr:files", "Pocket XR's own pages are their address")
    let yt = DockPin(name: "YouTube", url: "https://m.youtube.com", symbol: "play.rectangle.fill")
    var pins = [DockPin]()
    var add = Dock.adding(yt, to: pins)
    check(add.result == .added && add.pins.count == 1, "a pin is added")
    pins = add.pins
    add = Dock.adding(DockPin(name: "YT", url: "https://m.youtube.com/feed", symbol: "globe"), to: pins)
    check(add.result == .already && add.pins.count == 1, "the same site is not pinned twice")
    let ten = (0..<Dock.maxPins).map { DockPin(name: "\($0)", url: "https://s\($0).example", symbol: "globe") }
    check(Dock.adding(yt, to: ten).result == .full, "at most \(Dock.maxPins) pins")
    check(Dock.removing("https://m.youtube.com/x", from: pins).isEmpty, "a pin is taken off by its site")
    check(Dock.isPinned("https://m.youtube.com/watch", in: pins), "a page on a pinned site counts as pinned")

    let web = SpaceWindow(kind: .web(url: "https://m.youtube.com/watch?v=2"), title: "Video", layoutWidth: 1280, layoutHeight: 800)
    let launcher = SpaceWindow(kind: .launcher, title: "Apps", layoutWidth: 960, layoutHeight: 600)
    let pc = SpaceWindow(kind: .pcScreen(slot: 0), title: "PC", layoutWidth: 1600, layoutHeight: 900)
    let items = Dock.items(pins: pins, windows: [launcher, web, pc])
    check(items == [.apps, .pin(0), .window(web.id), .window(pc.id)], "Apps, the pins, then open web windows and PC screens")
    check(Dock.openWindow(for: yt, in: [launcher, web]) == web.id, "a pin brings forward a window on its site")
    check(Dock.openWindow(for: DockPin(name: "Files", url: MyFiles.url, symbol: "folder"), in: [web]) == nil,
          "Pocket XR's own pages always open")
    check(Dock.pinName(title: "", url: "https://www.bbc.co.uk/news") == "bbc.co.uk", "a page with no title is pinned by its site")
    check(Dock.pinName(title: String(repeating: "x", count: 40), url: "https://a.example").count == 24, "long names are cut")
}

// Snap layouts (Windows 11 style), 18 Dec 2026.
func snapChecks() {
    let W = 108.0, H = 38.0, dock = 6.0
    let a = DesktopSnap.area(widthDeg: W, heightDeg: H, bottomDeg: dock)
    check(DesktopSnap.zone(x: 0, y: 0, widthDeg: W, heightDeg: H, bottomDeg: dock) == nil, "no snap in the middle")
    check(DesktopSnap.zone(x: a.x0 + 1, y: 0, widthDeg: W, heightDeg: H, bottomDeg: dock) == .left, "left edge: left half")
    check(DesktopSnap.zone(x: a.x1 - 1, y: 0, widthDeg: W, heightDeg: H, bottomDeg: dock) == .right, "right edge: right half")
    check(DesktopSnap.zone(x: 0, y: a.y0 + 1, widthDeg: W, heightDeg: H, bottomDeg: dock) == .top, "top edge: top half")
    check(DesktopSnap.zone(x: 0, y: a.y1 - 1, widthDeg: W, heightDeg: H, bottomDeg: dock) == .bottom, "bottom edge: bottom half")
    check(DesktopSnap.zone(x: a.x1 - 1, y: a.y0 + 1, widthDeg: W, heightDeg: H, bottomDeg: dock) == .topRight, "top right corner")
    check(DesktopSnap.zone(x: a.x0 + 1, y: a.y1 - 1, widthDeg: W, heightDeg: H, bottomDeg: dock) == .bottomLeft, "bottom left corner")
    let l = DesktopSnap.left.rect(widthDeg: W, heightDeg: H, bottomDeg: dock)
    let r = DesktopSnap.right.rect(widthDeg: W, heightDeg: H, bottomDeg: dock)
    check(near(l.x0, a.x0) && near(r.x1, a.x1) && near(r.x0 - l.x1, FlatDesktop.gapDeg) && near(l.width, r.width), "halves split the desktop with one gap")
    let q = DesktopSnap.bottomRight.rect(widthDeg: W, heightDeg: H, bottomDeg: dock)
    check(near(q.y1, a.y1) && near(q.x1, a.x1) && q.width < W / 2 && q.height < H / 2, "a quarter sits in its corner above the dock")
    // A window shaped to fill its place fits it wholly.
    let p = DesktopSnap.place(aspect: DesktopSnap.fillAspect(l), in: l)
    var w = SpaceWindow(kind: .web(url: "https://example.com"), title: "A", yawDeg: p.yawDeg, pitchDeg: p.pitchDeg, widthDeg: p.widthDeg,
                        layoutWidth: 1000, layoutHeight: 1000 / DesktopSnap.fillAspect(l))
    let wr = FlatDesktop.rect(w)
    check(near(wr.width, l.width, 1e-6) && wr.y0 >= l.y0 - 1e-6 && wr.y1 <= l.y1 + 1e-6, "a filled window takes the whole width of its half")
    w.layoutHeight = 1000 // a square PC screen keeps its shape and fits inside
    let sp = DesktopSnap.place(aspect: w.aspect, in: q)
    check(sp.widthDeg <= q.width + 1e-9 && sp.widthDeg <= q.height - 2 * FlatDesktop.controlsDeg + 1e-9, "a fixed shape fits inside its quarter")
}
