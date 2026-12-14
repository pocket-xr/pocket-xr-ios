import Foundation

// A window's floating controls (Sources/PocketXRCore/WindowControls.swift), as Android lays them out.

func windowControlChecks() {
    let web = WindowControls.layout(width: 1280, height: 800, heightDeg: 25, controls: WindowControl.allCases)
    let h = web.height
    check(near(h, 0.07 * 800), "a control is 7 % of the window's height at a usual size")
    check(near(web.gap, 0.45 * h) && near(web.space, 0.4 * h), "gap and space as Android's")
    guard let move = web.box(.move), let back = web.box(.back), let close = web.box(.close), let reload = web.box(.reload),
          let reset = web.box(.reset), let wide = web.box(.wide), let fit = web.box(.fit), let imm = web.box(.immersive) else {
        check(false, "a web window has every control")
        return
    }
    check(near(move.midX, 640) && near(move.width, 0.3 * 1280), "the Move pill is centred, 30 % of the width")
    check(near(move.y1, -web.gap) && near(move.y0, -web.gap - h), "the top row floats a gap above the window")
    check(near(back.x0, 0) && near(close.x1, 1280), "Back at the left end, Close at the right")
    check(reload.x1 < reset.x0 && reset.x1 < close.x0 && move.x1 < reload.x0 && back.x1 < move.x0, "the top row in Android's order")
    check(near(wide.midX, 640) && near(wide.y0, 800 + web.gap), "Wide view centred, a gap under the window")
    check(imm.x1 < wide.x0 && wide.x1 < fit.x0, "Immersive, Wide view, Fit video under it")
    check(web.capsules.count == 3, "three glass capsules: Back, the right-hand three, the three under")
    check(web.capsules.first { $0.controls == [.reload, .reset, .close] } != nil, "Reload, Reset and Close share a capsule")

    // Pocket XR's own panels: no Back or Reload, nothing under them.
    let launcher = WindowControls.layout(width: 960, height: 600, heightDeg: 20, controls: WindowControls.controls(for: .launcher))
    check(launcher.box(.back) == nil && launcher.box(.reload) == nil && launcher.box(.wide) == nil, "the launcher has only Move, Reset, Close")
    check(launcher.box(.move) != nil && launcher.box(.close) != nil, "the launcher has its Move pill and Close")
    check(WindowControls.controls(for: .pcScreen(slot: 0)).contains(.immersive), "a PC screen has Immersive under it")
    check(!WindowControls.controls(for: .pcScreen(slot: 0)).contains(.wide), "a PC screen has no Wide view")

    // Sizes stay aimable: a small, far window's controls grow to 1.3 degrees; a big one's stop at 2.3 degrees.
    let small = WindowControls.layout(width: 1280, height: 800, heightDeg: 8, controls: WindowControl.allCases)
    let perDeg: Double = 800 / (2 * tan(8 * Double.pi / 360) * 180 / Double.pi)
    check(small.height > 0.07 * 800 && small.height / perDeg > 1.2, "a small window's controls kept big enough to aim at")
    let big = WindowControls.layout(width: 1280, height: 800, heightDeg: 70, controls: WindowControl.allCases)
    check(big.height < 0.07 * 800, "a big window's controls do not grow into bars")
    // A narrow window: all scaled down together until they fit.
    let narrow = WindowControls.layout(width: 300, height: 900, heightDeg: 30, controls: WindowControl.allCases)
    check((narrow.box(.close)?.x1 ?? 0) <= 300.001 && (narrow.box(.back)?.x0 ?? -1) >= 0, "a narrow window's controls fit across it")
    check((narrow.box(.move)?.x1 ?? 999) < (narrow.box(.reload)?.x0 ?? 0), "the pill never reaches the buttons")

    // Aiming: on a control, its catch area round it, and nothing in the clear gaps.
    check(WindowControls.at(web, x: move.midX, y: move.midY) == .move, "the pill under the pointer")
    check(WindowControls.at(web, x: move.x0 + 5, y: move.y0 - 0.3 * h) == .move, "just above the pill still catches it")
    check(WindowControls.at(web, x: close.midX, y: close.midY) == .close, "Close under the pointer")
    check(WindowControls.at(web, x: 640, y: 400) == nil, "the window's middle is no control")
    check(WindowControls.at(web, x: (back.x1 + move.x0) / 2, y: move.midY) == nil, "the gap between Back and the pill catches nothing")

    // The Space's hit test finds the pill above a window, and the body as before.
    var s = SpaceWindows()
    let w = s.open(.web(url: "https://example.com"), title: "W", layoutWidth: 1280, layoutHeight: 800, at: SpaceAim(yawDeg: 0, pitchDeg: 0))!
    let l = WindowControls.layout(w)
    let pillMid = l.box(.move)!
    let pillAim = SpaceAim.of(s.point(w.id, u: pillMid.midX / 1280, v: pillMid.midY / 800)!)
    check(s.hit(pillAim) == nil, "the plain hit test sees no window above it")
    let onPill = s.hitWithControls(pillAim)
    check(onPill?.id == w.id && onPill?.control == .move, "hitWithControls finds the Move pill")
    let body = s.hitWithControls(SpaceAim(yawDeg: 0, pitchDeg: 0))
    check(body?.id == w.id && body?.control == nil && near(body?.u ?? 0, 0.5, 1e-9), "the window's body as before")

    // Shown while pointed at and 1.8 s after, then a 0.7 s fade.
    check(WindowControls.alpha(sinceS: nil) == 0 && WindowControls.alpha(sinceS: 1) == 1, "controls hidden until pointed at, then shown")
    check(near(WindowControls.alpha(sinceS: 1.8 + 0.35), 0.5, 1e-9) && WindowControls.alpha(sinceS: 3) == 0, "then fade out")

    // Reset: in front of the head, 0.2 m below the eyes.
    s.move(w.id, dYawDeg: 50, dPitchDeg: 20)
    s.reset(w.id, headYawDeg: -10)
    let r = s.window(w.id)!
    check(near(r.yawDeg, -10) && near(sin(-r.pitchDeg * .pi / 180) * r.distance, 0.2, 1e-9), "Reset puts it in front, a little below")
    s.locked = true
    s.reset(w.id, headYawDeg: 40)
    check(near(s.window(w.id)!.yawDeg, -10), "locked: Reset moves nothing")
}
