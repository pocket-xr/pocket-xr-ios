import Foundation

// This device's own screen as a window (OwnScreenWindow and its kind in Sources/PocketXRCore/SpaceWindows.swift).

func ownScreenChecks() {
    // How a picture is turned, from the orientation iOS gives with it.
    check(OwnScreenWindow.quarterTurns(orientation: 1) == 0, "upright: no turn")
    check(OwnScreenWindow.quarterTurns(orientation: 6) == 1, "6: a quarter turn clockwise stands it up")
    check(OwnScreenWindow.quarterTurns(orientation: 3) == 2, "3: half a turn")
    check(OwnScreenWindow.quarterTurns(orientation: 8) == 3, "8: three quarters")
    check(OwnScreenWindow.quarterTurns(orientation: 0) == 0 && OwnScreenWindow.quarterTurns(orientation: 2) == 0
        && OwnScreenWindow.quarterTurns(orientation: 99) == 0, "anything else counts as upright")
    let across = OwnScreenWindow.shown(width: 2556, height: 1179, quarterTurns: 1)
    check(across.width == 1179 && across.height == 2556, "a quarter turn swaps the sides")
    let same = OwnScreenWindow.shown(width: 1179, height: 2556, quarterTurns: 2)
    check(same.width == 1179 && same.height == 2556, "half a turn keeps them")

    // The window's content: the longer side 900 points, the shape kept.
    if let phone = OwnScreenWindow.content(width: 1179, height: 2556) {
        check(near(phone.height, 900) && near(phone.width, 415), "an upright iPhone: 415 x 900")
    } else {
        check(false, "an upright iPhone has a content size")
    }
    if let pad = OwnScreenWindow.content(width: 1366, height: 1024) {
        check(near(pad.width, 900) && near(pad.height, 675), "an iPad on its side: 900 x 675")
    } else {
        check(false, "an iPad has a content size")
    }
    if let points = OwnScreenWindow.content(width: 393, height: 852), let pixels = OwnScreenWindow.content(width: 1179, height: 2556) {
        check(near(points.width, pixels.width) && near(points.height, pixels.height), "points or pixels: only the shape counts")
    } else {
        check(false, "content sizes")
    }
    check(OwnScreenWindow.content(width: 0, height: 852) == nil && OwnScreenWindow.content(width: 393, height: -1) == nil
        && OwnScreenWindow.content(width: .nan, height: 852) == nil, "no size: no content")

    // A new window's width as seen: the longer side about 30 degrees.
    check(near(OwnScreenWindow.widthDeg(aspect: 4.0 / 3), OwnScreenWindow.longSideDeg), "wider than tall: 30 degrees wide")
    let tallWidth = OwnScreenWindow.widthDeg(aspect: 0.6)
    check(near(SpaceLayout.heightDeg(widthDeg: tallWidth, aspect: 0.6), OwnScreenWindow.longSideDeg, 1e-6), "taller than wide: 30 degrees tall")
    check(near(OwnScreenWindow.widthDeg(aspect: 0.3), SpaceLayout.minWidthDeg), "never narrower than a window may be")
    check(near(OwnScreenWindow.widthDeg(aspect: 0), SpaceLayout.minWidthDeg) && near(OwnScreenWindow.widthDeg(aspect: .nan), SpaceLayout.minWidthDeg),
          "no shape: the narrowest")

    // The kind: content like a web page or a PC screen, and kept nowhere (iOS asks before each recording).
    check(SpaceWindowKind.phoneScreen.isContent && SpaceWindowKind.web(url: "x").isContent && SpaceWindowKind.pcScreen(slot: 0).isContent,
          "web pages, PC screens and the phone's own screen are content")
    check(!SpaceWindowKind.launcher.isContent && !SpaceWindowKind.controlCenter.isContent, "the launcher and the Control Center are not")
    check(!SpaceWindowKind.phoneScreen.isKept && !SpaceWindowKind.controlCenter.isKept, "the phone's own screen and the Control Center are not kept")
    check(SpaceWindowKind.web(url: "x").isKept && SpaceWindowKind.pcScreen(slot: 2).isKept && SpaceWindowKind.launcher.isKept, "the others are")

    // It opens like any window, and a saved Space with one still reads.
    var s = SpaceWindows()
    let web = s.open(.web(url: "https://example.com"), title: "A", layoutWidth: 1280, layoutHeight: 800, at: SpaceAim(yawDeg: 0, pitchDeg: 0))!
    let phone = s.open(.phoneScreen, title: "This iPhone", layoutWidth: 415, layoutHeight: 956, widthDeg: OwnScreenWindow.widthDeg(aspect: 415.0 / 956),
                       at: SpaceAim(yawDeg: 0, pitchDeg: 0))!
    check(s.overlapping(phone) == nil && s.focused == phone.id, "the phone's screen opens beside the page, focused")
    if let data = try? JSONEncoder().encode(s), let back = try? JSONDecoder().decode(SpaceWindows.self, from: data) {
        check(back.windows.count == 2 && back.windows[1].kind == .phoneScreen && back.windows[0].kind == .web(url: "https://example.com"),
              "a Space with the phone's screen in it is written and read back")
    } else {
        check(false, "a Space with the phone's screen in it is written and read back")
    }
    let older = #"{"windows":[{"id":"00000000-0000-0000-0000-000000000001","kind":{"launcher":{}},"title":"Apps","yawDeg":0,"pitchDeg":0,"widthDeg":40,"distance":1.4,"curve":0,"layoutWidth":960,"layoutHeight":656,"desktop":false}],"locked":false}"#
    check((try? JSONDecoder().decode(SpaceWindows.self, from: Data(older.utf8)))?.windows.first?.kind == .launcher, "a Space saved before this kind still reads")
    check(s.windows.filter { $0.kind.isKept }.map { $0.id } == [web.id], "what is kept leaves the phone's screen out")

    // The phone turned on its side: the window takes the new shape and keeps about its area as seen.
    let before = s.window(phone.id)!
    s.reshapeKeepingArea(phone.id, layoutWidth: 900, layoutHeight: 415 + 56)
    let after = s.window(phone.id)!
    check(near(after.layoutWidth, 900) && near(after.layoutHeight, 471), "turned: the new layout size")
    check(near(after.widthDeg, min(max(before.widthDeg * (after.aspect / before.aspect).squareRoot(), SpaceLayout.minWidthDeg), SpaceLayout.maxWidthDeg), 1e-9)
        && after.widthDeg > before.widthDeg, "turned: wider, by the square root of the shape's change")
    check(near(after.yawDeg, before.yawDeg) && near(after.pitchDeg, before.pitchDeg) && near(after.distance, before.distance), "turned: where it was")
    s.locked = true
    let held = s
    s.reshapeKeepingArea(phone.id, layoutWidth: 415, layoutHeight: 956)
    check(s == held, "locked: the window keeps its shape")
    s.locked = false
    s.reshapeKeepingArea(UUID(), layoutWidth: 415, layoutHeight: 956)
    check(s == held.unlocked, "a window that is not there: nothing changes")

    // Arrange takes it with the pages and PC screens (the app arranges the windows that are content).
    var content = s
    content.windows = s.windows.filter { $0.kind.isContent }
    content.arrange(.row)
    check(content.windows.count == 2 && content.overlapping(content.windows[0]) == nil, "arranged in a row with the page, not overlapping")
}

private extension SpaceWindows {
    var unlocked: SpaceWindows {
        var s = self
        s.locked = false
        return s
    }
}
