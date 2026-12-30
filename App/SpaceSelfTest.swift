import AVFoundation
import PocketXRCore
import UIKit
import WebKit

/// For CI in the Simulator: `-PXRDemo YES` (with `-PXRFreshSpace YES`) opens two test pages beside the launcher,
/// then drives the Space the way the trackpad does: aims the pointer at the page's button and clicks, clicks into a
/// text field and types, scrolls a list, opens a site from the launcher, and checks that Lock screens stops a move.
/// Each result is read back from the page itself, and everything goes to Documents/space.json.
@MainActor
enum SpaceSelfTest {
    struct Results: Codable {
        var windowsAtStart = 0
        var buttonText = ""
        var fieldValue = ""
        var listScrollTop = 0.0
        /// A frame of another origin inside the page (28 Dec 2026): its button clicked, its field typed into, and the
        /// script's tickets kept from the frame's own scripts.
        var frameClicks = 0
        var frameText = ""
        var frameTicketsHidden = false
        /// Typing goes back to the page once its own field is clicked again.
        var fieldAfterFrame = ""
        var fieldAfterPaste = ""
        var pasteHeard = ""
        var windowsAfterLauncherClick = 0
        var lockedMoveBlocked = false
        /// After clicking into the web field, the key catcher holds the focus and no keyboard is up.
        var keyboardStayedDown = false
        var shapedToPhone = false
        var controlCenterLocked = false
        var closedByWindowKey = false
        /// The Move pill: a click picks the window up; carried, pushed, resized, then dropped by a tap.
        var pickedUpByPill = false
        var heldMoved = false
        var heldPushed = false
        var heldResized = false
        var droppedByTap = false
        var sideBySideOn = false
        /// A PC screen against the stand-in computer CI runs (-PXRPcAddress), when there is one.
        var pc: PcScreenReport?
        /// PC screen 2 at the same time, from the stand-in computer's second instance.
        var pc2: PcScreenReport?
        /// Readability: a web window's zoom, and PC screen 1's stream size after it starts again.
        var readabilityZoom = 0.0
        var readabilityPcWidth = 0
        /// Steady mode: one picture (not side by side) and the head held still.
        var steadyOnePicture = false
        var steadyHeadLocked = false
        /// Desktop mode (17 Dec 2026): one flat picture, the head still, the test page on the screen and clicked
        /// there, and the dock's Apps button opening the launcher.
        var desktopOnePicture = false
        var desktopHeadLocked = false
        var desktopWindowOnScreen = false
        var desktopClicked = false
        var dockFound = false
        var dockOpenedLauncher = false
        /// Save settings to a file, then restore it: the same windows come back.
        var settingsWindowsBefore = 0
        var settingsWindowsAfter = 0
        var layoutsImported = 0
        /// Record: a few seconds of the glasses' view as a video.
        var recordFrames = 0
        var recordSeconds = 0.0
        /// PC VR: ALVR's client core linked into the app, started and stopped: this phone's ALVR name and service.
        var alvrAvailable = false
        var alvrHostname = ""
        var alvrService = ""
        var arrangedWithoutOverlap = false
        var errors = [String]()
        var done = false
    }

    static func runIfAsked() {
        if UserDefaults.standard.bool(forKey: "PXRShowcase") {
            Task { @MainActor in await showcase() }
            return
        }
        guard UserDefaults.standard.bool(forKey: "PXRDemo") else { return }
        Task { @MainActor in await run() }
    }

    private static func wait(_ s: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(s * 1e9))
    }

    private static func js(_ web: WKWebView, _ script: String) async -> Any? {
        await withCheckedContinuation { (c: CheckedContinuation<Any?, Never>) in
            web.evaluateJavaScript(script) { value, _ in c.resume(returning: value) }
        }
    }

    /// Aims at an element's middle on a web window and clicks, as a trackpad tap would.
    private static func clickElement(_ c: SpaceController, _ id: UUID, _ web: WKWebView, _ element: String, _ r: inout Results) async {
        guard await aimElement(c, id, web, element, &r) else { return }
        c.click()
        await wait(0.6)
    }

    /// Aims the pointer at an element's middle. The head keeps turning (the fake glasses swing it), and each frame
    /// keeps the pointer inside the view, so whatever uses the aim must follow straight after, with no wait between.
    private static func aimElement(_ c: SpaceController, _ id: UUID, _ web: WKWebView, _ element: String, _ r: inout Results) async -> Bool {
        guard let host = c.host(id) else { r.errors.append("no host"); return false }
        var xy: [Double]?
        // Up to 9 s: on a busy CI runner the first page has taken longer than 3 s to run its script (18 Dec 2026).
        for _ in 0..<30 {
            let raw = await js(web, "typeof __pxrRect === 'function' ? __pxrRect('\(element)') : 'not ready'")
            if let a = raw as? [NSNumber], a.count == 2 { xy = a.map { $0.doubleValue }; break }
            AppLog.line("demo: rect for \(element): \(String(describing: raw))")
            await wait(0.3)
        }
        guard let xy = xy else { r.errors.append("no rect for \(element)"); return false }
        c.aim(at: id, u: xy[0] / Double(host.bounds.width), v: xy[1] / Double(host.bounds.height))
        if c.hover?.id != id { r.errors.append("pointer on another window for \(element)"); return false }
        return true
    }

    static func run() async {
        let c = SpaceController.shared
        var r = Results()
        AppLog.line("demo: starting")
        await wait(1.5)
        guard let a = c.openWeb(TestPage.url), let b = c.openWeb(TestPage.url) else {
            r.errors.append("could not open windows")
            write(r)
            return
        }
        c.arrange(.row)
        r.windowsAtStart = c.space.windows.count
        let webOnly = c.space.windows.filter { $0.id == a || $0.id == b }
        r.arrangedWithoutOverlap = !webOnly.isEmpty && webOnly.allSatisfy { w in !webOnly.contains { o in
            o.id != w.id && abs(SpaceAim.wrap(o.yawDeg - w.yawDeg)) < (o.widthDeg + w.widthDeg) / 2 } }
        await wait(3)
        guard let web = (c.host(a)?.content as? WebContent)?.web else {
            r.errors.append("no web view")
            write(r)
            return
        }

        // Click the button.
        await clickElement(c, a, web, "btn", &r)
        r.buttonText = await js(web, "document.getElementById('out').textContent") as? String ?? ""

        // Click into the field and type.
        await clickElement(c, a, web, "field", &r)
        await wait(0.5)
        if let k = KeyCatcher.current {
            r.keyboardStayedDown = k.isFirstResponder && !k.showsKeyboard
        }
        c.type("hellp")
        await wait(0.3)
        c.key("Backspace")
        c.type("o")
        await wait(0.5)
        r.fieldValue = await js(web, "document.getElementById('field').value") as? String ?? ""

        // The same in a frame of another origin, as Google's account panel is.
        await clickElement(c, a, web, "frame button", &r)
        await clickElement(c, a, web, "frame field", &r)
        c.type("framf")
        await wait(0.3)
        c.key("Backspace")
        c.type("e")
        await wait(0.5)
        r.frameClicks = (await js(web, "frameState.frameClicks") as? NSNumber)?.intValue ?? 0
        r.frameText = await js(web, "frameState.frameText") as? String ?? ""
        r.frameTicketsHidden = (await js(web, "frameState.ticketSeen") as? NSNumber)?.intValue == 0
        await clickElement(c, a, web, "field", &r)
        c.type("!")
        await wait(0.5)
        r.fieldAfterFrame = await js(web, "document.getElementById('field').value") as? String ?? ""

        // Paste: the page hears it, and the text lands in the field.
        _ = await js(web, "document.addEventListener('paste', function (e) { window.pasteHeard = e.clipboardData ? e.clipboardData.getData('text/plain') : 'no data'; }); 0")
        c.paste("a \"pasted\" line")
        await wait(0.5)
        r.fieldAfterPaste = await js(web, "document.getElementById('field').value") as? String ?? ""
        r.pasteHeard = await js(web, "window.pasteHeard || ''") as? String ?? ""

        // Scroll the list with two fingers' worth of movement.
        if await aimElement(c, a, web, "list", &r) { c.scroll(dx: 0, dy: 400) }
        await wait(0.5)
        r.listScrollTop = (await js(web, "document.getElementById('list').scrollTop") as? NSNumber)?.doubleValue ?? 0

        // Open a site from the launcher: aim at the Test page tile and click.
        if let lid = c.space.windows.first(where: { $0.kind == .launcher })?.id, let host = c.host(lid),
           let panel = host.content as? LauncherPanel, let tile = panel.tiles.last {
            let before = c.space.windows.count
            let mid = tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: host)
            c.aim(at: lid, u: Double(mid.x / host.bounds.width), v: Double(mid.y / host.bounds.height))
            if c.hover?.id != lid { r.errors.append("pointer not on the launcher") }
            AppLog.line("demo: launcher tile at \(mid) of \(host.bounds.size)")
            c.click()
            await wait(0.5)
            r.windowsAfterLauncherClick = c.space.windows.count
            if r.windowsAfterLauncherClick != before + 1 { r.errors.append("launcher click opened \(r.windowsAfterLauncherClick - before)") }
        } else {
            r.errors.append("no launcher")
        }

        // Lock screens: a move does nothing.
        c.setLocked(true)
        let yaw = c.space.window(a)?.yawDeg
        c.setMode(.move)
        c.pointerMove(dx: 200, dy: 0)
        r.lockedMoveBlocked = c.space.window(a)?.yawDeg == yaw
        c.setLocked(false)
        c.recentre()

        // Control Center: open it, click "Lock screens" and a shape, read the results back.
        if let cid = c.openControlCenter(), let host = c.host(cid), let panel = host.content as? ControlCenterPanel {
            c.makeRoomForTest(cid)
            c.focusForTest(a)
            panel.refresh()
            host.layoutIfNeeded()
            let lock = panel.lockSwitchForTest
            let lockMid = lock.convert(CGPoint(x: lock.bounds.midX, y: lock.bounds.midY), to: host)
            c.aim(at: cid, u: Double(lockMid.x / host.bounds.width), v: Double(lockMid.y / host.bounds.height))
            if c.hover?.id != cid {
                r.errors.append("pointer not on the Control Center's lock switch but on \(c.hover.flatMap { c.space.window($0.id)?.title } ?? "nothing")")
            }
            c.click()
            r.controlCenterLocked = c.space.locked
            c.setLocked(false)
            c.focusForTest(a)
            panel.refresh()
            host.layoutIfNeeded()
            if let phone = panel.shapeButtonForTest(.phone) {
                let mid = phone.convert(CGPoint(x: phone.bounds.midX, y: phone.bounds.midY), to: host)
                c.aim(at: cid, u: Double(mid.x / host.bounds.width), v: Double(mid.y / host.bounds.height))
                c.focusForTest(a)
                // A click focuses the window it lands on; the shape keys act on the web window focused before, so
                // the Control Center keeps the last web window as "This window".
                c.click()
                if let w = c.space.window(a) {
                    r.shapedToPhone = WindowShape.current(width: w.layoutWidth, height: w.layoutHeight) == .phone
                        && c.host(a)?.bounds.width == CGFloat(w.layoutWidth)
                }
                if !r.shapedToPhone { r.errors.append("shape did not reach the window") }
            } else {
                r.errors.append("no shape button")
            }
        } else {
            r.errors.append("no Control Center")
        }

        // The window controls floating round the second test page (Android's WindowControls): a click on the Move
        // pill picks it up; a finger carries it, two fingers up push it away, a pinch resizes it, a tap drops it.
        // Then Close above it.
        if c.host(b) != nil {
            c.makeRoomForTest(b)
            func aimAt(_ control: WindowControl) -> Bool {
                guard let w = c.space.window(b), let box = WindowControls.layout(w).box(control) else { return false }
                c.aim(at: b, u: box.midX / w.layoutWidth, v: box.midY / w.layoutHeight)
                return c.hover?.id == b && c.hover?.control == control
            }
            if aimAt(.move) {
                c.click()
                r.pickedUpByPill = c.mode == .hold && c.heldId == b
                if let w0 = c.space.window(b) {
                    c.pointerMove(dx: 140, dy: 0)
                    let w1 = c.space.window(b)!
                    r.heldMoved = abs(SpaceAim.wrap(w1.yawDeg - w0.yawDeg)) > 3
                    c.scroll(dx: 0, dy: 240)
                    r.heldPushed = (c.space.window(b)?.distance ?? 0) > w1.distance
                    c.pinch(scaleChange: 1.25)
                    r.heldResized = (c.space.window(b)?.widthDeg ?? 0) > w1.widthDeg
                }
                c.click()
                r.droppedByTap = c.mode == .none && c.heldId == nil
            } else {
                r.errors.append("pointer not on the second page's Move pill but on \(String(describing: c.hover?.control))")
            }
            c.makeRoomForTest(b)
            if aimAt(.close) {
                c.click()
                r.closedByWindowKey = c.space.window(b) == nil
            } else {
                r.errors.append("pointer not on the second page's Close but on \(String(describing: c.hover?.control))")
            }
        }

        // PC VR: ALVR's client core starts and stops inside the app (no PC here: SteamVR is not on the runner).
        r.alvrAvailable = PcVrSession.available
        if r.alvrAvailable {
            let (h, sv) = PcVrSession.selfTest()
            r.alvrHostname = h
            r.alvrService = sv
            AppLog.line("demo: ALVR started and stopped, hostname \(h), service \(sv)")
        }

        // Steady mode: one wide picture even where side by side would be drawn, and the head held still.
        c.view.forceSideBySide = true
        c.setSteady(true)
        c.view.layoutIfNeeded()
        await wait(0.3)
        r.steadyOnePicture = !c.view.sideBySide
        r.steadyHeadLocked = c.head == Quat.identity
        c.setSteady(false)
        c.view.forceSideBySide = false
        c.view.layoutIfNeeded()

        // Desktop mode: one flat picture even where side by side would be drawn, the head still, the test page tiled
        // on the screen and its button clicked there; then the dock's Apps button, pressed with the pointer.
        for w in c.space.windows where w.kind == .launcher || w.kind == .controlCenter { c.close(w.id) }
        c.view.forceSideBySide = true
        c.setDesktop(true)
        c.view.layoutIfNeeded()
        await wait(0.5)
        r.desktopOnePicture = c.view.flat && !c.view.sideBySide
        // Head held still in the view, or (18 Dec 2026) with the test host's sensor stream up, Desktop mode pinned in
        // the room and drawn from the head as the Space is.
        r.desktopHeadLocked = c.desktopPinned ? c.view.pinned && !c.flatDrawn : c.head == Quat.identity
        AppLog.line("demo: Desktop mode \(c.desktopPinned ? "pinned in the room" : "held in the view")")
        if let w = c.space.window(a) {
            let rect = FlatDesktop.rect(w)
            let (hx, hy) = c.desktopHalfDeg
            r.desktopWindowOnScreen = rect.x0 >= -hx - 0.01 && rect.x1 <= hx + 0.01 && rect.y0 >= -hy - 0.01 && rect.y1 <= hy + 0.01
            AppLog.line(String(format: "demo: Desktop mode, the test page at %.1f to %.1f by %.1f to %.1f degrees on a %.1f by %.1f screen",
                               rect.x0, rect.x1, rect.y0, rect.y1, 2 * hx, 2 * hy))
        }
        c.focusForTest(a)
        let clickedBefore = await js(web, "document.getElementById('out').textContent") as? String ?? ""
        await clickElement(c, a, web, "btn", &r)
        let clickedAfter = await js(web, "document.getElementById('out').textContent") as? String ?? ""
        r.desktopClicked = !clickedAfter.isEmpty && clickedAfter != clickedBefore
        AppLog.line("demo: Desktop mode click: \(clickedBefore) then \(clickedAfter)")
        await wait(0.3)
        r.dockFound = c.aimAtDockForTest(0)
        c.click()
        await wait(0.5)
        r.dockOpenedLauncher = c.space.windows.contains { $0.kind == .launcher }
        AppLog.line("demo: dock: Apps found \(r.dockFound), launcher open \(r.dockOpenedLauncher)")
        for w in c.space.windows where w.kind == .launcher { c.close(w.id) }
        c.setDesktop(false)
        c.view.forceSideBySide = false
        c.view.layoutIfNeeded()

        // Settings to a file and back; layouts shared and imported.
        c.savePreset()
        if let file = c.settingsFile() {
            r.settingsWindowsBefore = c.space.windows.filter { $0.kind != .controlCenter }.count
            c.restoreSettings(file)
            r.settingsWindowsAfter = c.space.windows.count
        } else {
            r.errors.append("no settings file")
        }
        if let layouts = c.layoutsFile() { r.layoutsImported = c.importLayouts(layouts) ?? 0 }
        await wait(1)

        // A PC screen: CI runs Pocket XR for Mac's computer side (its test picture) and gives the PIN.
        if UserDefaults.standard.string(forKey: "PXRPcAddress") != nil {
            if let pid = c.openPcScreen(), let host = c.host(pid), let pc = host.content as? PcScreenContent {
                // PC screen 2 at the same time, when CI gives a second address.
                let second = UserDefaults.standard.string(forKey: "PXRPcAddress2") != nil ? c.openPcScreen() : nil
                let pc2 = second.flatMap { c.host($0)?.content as? PcScreenContent }
                // Up to 2 minutes: on a busy CI runner the stand-in computer can send no video for its first 10 s, and the
                // phone then connects again (4 Dec 2026, 23 frames in the first minute).
                for _ in 0..<240 {
                    if pc.report().framesShown > 90 && (pc2 == nil || pc2!.report().framesShown > 90) { break }
                    await wait(0.5)
                }
                r.pc2 = pc2?.report()
                // A click in the picture's middle goes to the computer as a mouse move and click.
                pc.click(at: CGPoint(x: host.bounds.midX, y: host.bounds.midY))
                await wait(1)
                r.pc = pc.report()
                AppLog.line("demo: PC screen \(r.pc!.state), \(r.pc!.framesShown) frames shown of \(r.pc!.framesIn), sound \(r.pc!.audioDecoded)/\(r.pc!.audioPackets)")
                if let r2 = r.pc2 { AppLog.line("demo: PC screen 2 \(r2.state), \(r2.framesShown) frames shown of \(r2.framesIn)") }

                // Readability: web windows zoom by 4/3; PC screen 1 starts again at 3/4 of the pixels.
                c.setReadability(true)
                if let web = c.space.windows.compactMap({ c.host($0.id)?.content as? WebContent }).first {
                    r.readabilityZoom = Double(web.web.pageZoom)
                }
                for _ in 0..<120 {
                    let now = pc.report()
                    if now.width < 1920 && now.framesShown > 10 { break }
                    await wait(0.5)
                }
                r.readabilityPcWidth = pc.report().width
                AppLog.line("demo: Readability: web zoom \(r.readabilityZoom), PC screen 1 at \(pc.report().width)x\(pc.report().height), \(pc.report().framesShown) frames")
                c.lookForTest(pid)
                await wait(0.5)
                // Record three seconds of the view with the PC screen in it, and keep one picture from the video.
                c.setRecording(true)
                await wait(3)
                let url: URL? = await withCheckedContinuation { cont in
                    c.setRecording(false, toPhotos: false) { cont.resume(returning: $0) }
                }
                r.recordFrames = Recorder.shared.frames
                if let url {
                    let asset = AVURLAsset(url: url)
                    r.recordSeconds = (try? await asset.load(.duration).seconds) ?? 0
                    let gen = AVAssetImageGenerator(asset: asset)
                    if let image = try? await gen.image(at: CMTime(seconds: 2, preferredTimescale: 600)).image,
                       let png = UIImage(cgImage: image).pngData() {
                        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                        try? png.write(to: docs.appendingPathComponent("record-frame.png"))
                    }
                } else {
                    r.errors.append("recording made no file")
                }
            } else {
                r.errors.append("no PC screen")
            }
        }

        // Side by side, as for glasses in 3D: left on for the screenshot CI takes afterwards.
        c.view.forceSideBySide = !UserDefaults.standard.bool(forKey: "PXRNoSideBySide")
        c.view.layoutIfNeeded()
        r.sideBySideOn = c.view.sideBySide
        // The pointer left on a web window, so the screenshot shows its floating controls.
        if let web = c.space.windows.first(where: { if case .web = $0.kind { return true } else { return false } }) {
            c.focusForTest(web.id)
            c.aim(at: web.id, u: 0.5, v: 0.12)
        }

        r.done = true
        AppLog.line("demo: done, \(r.errors.isEmpty ? "no errors" : r.errors.joined(separator: "; "))")
        write(r)
    }

    /// For the App Store screenshots (-PXRShowcase YES): two real sites and the launcher, arranged in front.
    static func showcase() async {
        let c = SpaceController.shared
        await wait(1)
        _ = c.openWeb("https://en.m.wikipedia.org/wiki/Smartglasses")
        _ = c.openWeb("https://news.ycombinator.com")
        c.arrange(.row)
        await wait(8)
        c.recentre()
        AppLog.line("showcase: ready")
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? Data("ready".utf8).write(to: docs.appendingPathComponent("showcase.txt"))
    }

    private static func write(_ r: Results) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(r).write(to: docs.appendingPathComponent("space.json"))
    }
}
