import PocketXRCore
import UIKit
import WebKit

/// What a window's content must do for the pointer and keyboard. iOS lets no app send real touches to a view, so a
/// web page gets them as DOM events through JavaScript, and Pocket XR's own panels find the control under the point.
@MainActor
protocol SpaceContent: AnyObject {
    var view: UIView { get }
    var title: String { get }
    func click(at p: CGPoint)
    func hover(at p: CGPoint)
    func scroll(at p: CGPoint, dx: CGFloat, dy: CGFloat)
    func type(_ text: String)
    /// Text from the iPhone's clipboard, all at once.
    func paste(_ text: String)
    func key(_ name: String)
    func goBack()
    func reload()
}

extension SpaceContent {
    func paste(_ text: String) { type(text) }
}

/// One window, as on Android since 0.5.20: its content edge to edge with rounded corners and no bar, and its controls
/// floating apart from it ([WindowControls]). Above it: Back, the Move pill, Reload, Reset and Close. Under it:
/// Immersive, Wide view and Fit video. They show while the pointer is on the window and fade 1.8 s after it leaves;
/// a button lights while pointed at. The controls are views outside the window's bounds, so the window's 3D
/// transform carries them with it.
final class WindowHost: UIView {
    let id: UUID
    let content: SpaceContent
    /// The controls this window has (its kind's, [WindowControls.controls]).
    let controls: [WindowControl]
    var onAction: ((WindowControl) -> Void)?

    private let body = UIView()
    private let chrome = UIView()
    private var capsuleViews = [UIView]()
    private var lights = [WindowControl: UIView]()
    private var glyphs = [WindowControl: UIImageView]()
    private var hot = [WindowControl: CGFloat]()
    private let pill = UIView()
    private let grip = UIView()
    private let pillLock = UIImageView(image: UIImage(systemName: "lock.fill"))
    private let guide = PaddedLabel()
    private var laidOut: WindowControls.Layout?
    private var heightDeg = 0.0
    private var laidSize = CGSize.zero
    private var lastPointed: Double?
    private var lastStep: Double?
    private var guideUntil = 0.0
    private var pillHot: CGFloat = 0
    private var gripBright = false

    var isActiveWindow = false {
        didSet {
            guard isActiveWindow != oldValue else { return }
            updateRim()
        }
    }

    /// Picked up by its Move pill and carried with the trackpad.
    var held = false {
        didSet {
            guard held != oldValue else { return }
            updateRim()
        }
    }

    var locked = false {
        didSet {
            pillLock.isHidden = !locked
            grip.isHidden = locked
        }
    }

    /// Wide view, Fit video and Immersive shown filled while on.
    var wideOn = false { didSet { if wideOn != oldValue { setGlyph(.wide) } } }
    var fitOn = false { didSet { if fitOn != oldValue { setGlyph(.fit) } } }
    var immersiveOn = false { didSet { if immersiveOn != oldValue { setGlyph(.immersive) } } }

    init(id: UUID, size: CGSize, content: SpaceContent, controls: [WindowControl]) {
        self.id = id
        self.content = content
        self.controls = controls
        super.init(frame: CGRect(origin: .zero, size: size))
        backgroundColor = .clear
        layer.allowsEdgeAntialiasing = true
        body.frame = bounds
        body.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        body.backgroundColor = UIColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1)
        body.layer.cornerRadius = 22
        body.layer.cornerCurve = .continuous
        body.layer.masksToBounds = true
        body.layer.borderWidth = 3
        body.layer.allowsEdgeAntialiasing = true
        addSubview(body)
        let cv = content.view
        cv.frame = body.bounds
        cv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        body.addSubview(cv)

        chrome.isUserInteractionEnabled = false
        chrome.alpha = 0
        chrome.isHidden = true
        addSubview(chrome)
        for c in controls where c != .move {
            let light = UIView()
            light.backgroundColor = UIColor(c == .close ? Look.danger : Look.accent)
            light.alpha = 0
            lights[c] = light
            let g = UIImageView()
            g.contentMode = .scaleAspectFit
            g.tintColor = UIColor(Look.ink)
            glyphs[c] = g
            setGlyph(c)
        }
        if controls.contains(.move) {
            pill.layer.borderWidth = 2
            pill.layer.borderColor = UIColor(Look.rim).cgColor
            pill.backgroundColor = UIColor(Look.glass)
            grip.backgroundColor = UIColor(Look.ink2)
            pill.addSubview(grip)
            pillLock.contentMode = .scaleAspectFit
            pillLock.tintColor = UIColor(Look.ink2)
            pillLock.isHidden = true
            pill.addSubview(pillLock)
        }
        guide.textAlignment = .center
        guide.textColor = UIColor(Look.ink)
        guide.backgroundColor = UIColor(Look.glass)
        guide.layer.masksToBounds = true
        guide.isHidden = true
        updateRim()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Kept for the title the window had on its old bar; the floating controls show none, as on Android.
    func setTitle(_ t: String) { accessibilityLabel = t }

    private func setGlyph(_ c: WindowControl) {
        let name: String
        switch c {
        case .back: name = "chevron.backward"
        case .reload: name = "arrow.clockwise"
        case .reset: name = "scope"
        case .close: name = "xmark"
        case .immersive: name = immersiveOn ? "film.fill" : "film"
        case .wide: name = wideOn ? "rectangle.inset.filled" : "rectangle"
        case .fit: name = fitOn ? "play.rectangle.fill" : "play.rectangle"
        case .move: return
        }
        glyphs[c]?.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 64, weight: .semibold))
    }

    private func updateRim() {
        body.layer.borderColor = held ? UIColor(Look.held).cgColor
            : isActiveWindow ? UIColor(red: 0.35, green: 0.58, blue: 1, alpha: 0.95).cgColor
            : UIColor.white.withAlphaComponent(0.14).cgColor
    }

    /// The controls' places for the window's size now ([heightDeg]: how tall it looks, which sets their size).
    func controlLayout(heightDeg: Double) -> WindowControls.Layout {
        WindowControls.layout(width: Double(bounds.width), height: Double(bounds.height), heightDeg: heightDeg, controls: controls)
    }

    private func rect(_ b: WindowControls.Box) -> CGRect { CGRect(x: b.x0, y: b.y0, width: b.width, height: b.height) }

    private func apply(_ l: WindowControls.Layout) {
        laidOut = l
        for v in capsuleViews { v.removeFromSuperview() }
        capsuleViews = l.capsules.map { cap in
            let v = UIView(frame: rect(cap.box))
            v.backgroundColor = UIColor(Look.glass)
            v.layer.cornerRadius = cap.radius
            v.layer.borderWidth = 2
            v.layer.borderColor = UIColor(Look.rim).cgColor
            chrome.insertSubview(v, at: 0)
            return v
        }
        let h = CGFloat(l.height)
        for p in l.places {
            let r = rect(p.box)
            if p.control == .move {
                pill.frame = r
                pill.layer.cornerRadius = h / 2
                if pill.superview == nil { chrome.addSubview(pill) }
                grip.frame = CGRect(x: r.width * 0.3, y: r.height * 0.41, width: r.width * 0.4, height: r.height * 0.18)
                grip.layer.cornerRadius = grip.bounds.height / 2
                pillLock.frame = CGRect(x: r.width / 2 - h * 0.25, y: h * 0.25, width: h * 0.5, height: h * 0.5)
                continue
            }
            if let light = lights[p.control] {
                light.frame = r
                light.layer.cornerRadius = h / 2
                if light.superview == nil { chrome.addSubview(light) }
            }
            if let g = glyphs[p.control] {
                g.frame = r.insetBy(dx: h * 0.25, dy: h * 0.25)
                if g.superview == nil { chrome.addSubview(g) }
            }
        }
        guide.font = .systemFont(ofSize: h * 0.55, weight: .bold)
        guide.inset = UIEdgeInsets(top: h * 0.15, left: h * 0.5, bottom: h * 0.15, right: h * 0.5)
        guide.layer.cornerRadius = h * 0.4
        if guide.superview == nil { addSubview(guide) }
    }

    /// Once a frame: where the pointer is ([pointed]: on this window or its controls; [hovered]: which control), and
    /// how tall the window looks. Fades the controls (Android's BarFade) and eases each button's light.
    func step(now: Double, pointed: Bool, hovered: WindowControl?, heightDeg: Double) {
        if laidOut == nil || abs(heightDeg - self.heightDeg) > 0.05 || bounds.size != laidSize {
            self.heightDeg = heightDeg
            laidSize = bounds.size
            let l = controlLayout(heightDeg: heightDeg)
            if l != laidOut { apply(l) }
        }
        if pointed || held { lastPointed = now }
        let a = held ? 1 : WindowControls.alpha(sinceS: lastPointed.map { now - $0 })
        if abs(CGFloat(a) - chrome.alpha) > 0.001 { chrome.alpha = CGFloat(a) }
        chrome.isHidden = a < 0.01
        let dt = min(max(now - (lastStep ?? now), 0), 0.1)
        lastStep = now
        // Lights ease in and out over about Look.quick (0.12 s).
        let k = CGFloat(1 - exp(-dt / 0.05))
        for c in controls {
            let target: CGFloat = (c == hovered || (c == .move && held)) ? 1 : 0
            let v = (hot[c] ?? 0) + (target - (hot[c] ?? 0)) * k
            hot[c] = abs(v - target) < 0.01 ? target : v
        }
        for (c, light) in lights {
            let v = (hot[c] ?? 0) * 0.85
            if light.alpha != v { light.alpha = v }
        }
        // The Move pill: glass turning the accent while pointed at or held; its grip brighter on the focused window.
        let m = hot[.move] ?? 0
        if m != pillHot {
            pillHot = m
            let glass = Look.glass, accent = Look.accent, t = Double(m)
            pill.backgroundColor = UIColor(red: CGFloat(glass.r + (accent.r - glass.r) * t), green: CGFloat(glass.g + (accent.g - glass.g) * t),
                                           blue: CGFloat(glass.b + (accent.b - glass.b) * t), alpha: CGFloat(glass.a + (1 - glass.a) * t))
            pill.layer.borderColor = UIColor(Look.rim.alpha(Look.rim.a * (1 - t))).cgColor
        }
        let bright = isActiveWindow || m > 0.5
        if bright != gripBright {
            gripBright = bright
            grip.backgroundColor = UIColor(bright ? Look.ink : Look.ink2)
        }
        if !guide.isHidden, now > guideUntil { guide.isHidden = true }
    }

    /// A short word under the held window (Android's hold guide): LARGER, SMALLER, FARTHER, CLOSER.
    func showGuide(_ text: String, now: Double) {
        guard let l = laidOut else { return }
        guide.text = text
        let fit = guide.sizeThatFits(CGSize(width: bounds.width, height: CGFloat(l.height) * 2))
        let below = bounds.height + CGFloat(l.gap) * 2 + CGFloat(l.height) * (controls.contains(where: { $0.isBelow }) ? 1 : 0)
        guide.frame = CGRect(x: bounds.midX - fit.width / 2, y: below, width: fit.width, height: fit.height)
        guide.isHidden = false
        guideUntil = now + 0.5
    }

    /// A click on one of the controls.
    func press(_ c: WindowControl) {
        guard controls.contains(c) else { return }
        onAction?(c)
    }

    /// A click at [p] in the window's points: the content (the controls come as their own hits).
    func click(at p: CGPoint) {
        content.click(at: p)
    }
}

extension UIView {
    /// The nearest UIControl this view sits in, for clicks that land on a button's label or image.
    var superviewControl: UIControl? {
        var v: UIView? = superview
        while let x = v {
            if let c = x as? UIControl { return c }
            v = x.superview
        }
        return nil
    }
}

// MARK: - Web windows

/// A web page in a window. Pointer clicks, scrolls and typing arrive as DOM events from a small script (pxrScript).
@MainActor
final class WebContent: NSObject, SpaceContent, WKNavigationDelegate, WKUIDelegate {
    let web: WKWebView
    var view: UIView { web }
    var title: String {
        if web.title?.isEmpty == false { return web.title! }
        // A video, photo or PDF from My files: its file name.
        if let u = web.url, u.isFileURL { return u.lastPathComponent }
        return web.url?.host ?? "Web"
    }
    var onChange: (() -> Void)?
    /// My files opens a video or photo by changing the address's # part, which calls no navigation delegate method.
    private var urlWatch: NSKeyValueObservation?

    init(url: String, desktop: Bool) {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        // Clicks arrive from a script, which a page does not count as a tap, so media may start without one.
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.preferredContentMode = desktop ? .desktop : .recommended
        // In every frame, and in a world of its own, so no page can see or call it.
        config.userContentController.addUserScript(WKUserScript(source: Self.pxrScript, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
        let frames = FrameMessages()
        config.userContentController.add(frames, contentWorld: Self.world, name: "pxrFrame")
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 744), configuration: config)
        super.init()
        self.desktop = desktop
        frames.content = self
        web.navigationDelegate = self
        web.uiDelegate = self
        urlWatch = web.observe(\.url, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.onChange?() }
        }
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.contentInsetAdjustmentBehavior = .never
        #if DEBUG
        if #available(iOS 16.4, *) { web.isInspectable = true }
        #endif
        load(url)
    }

    func load(_ url: String) {
        if url == TestPage.url {
            web.loadHTMLString(TestPage.html, baseURL: nil)
        } else if url == IPhoneAppsPage.url {
            web.loadHTMLString(IPhoneAppsPage.html(), baseURL: nil)
        } else if url == MyFiles.url || MyFiles.isPage(url) {
            // Written afresh each time, so it lists what is there now; a video or photo that was open stays open.
            if let page = MyFilesStore.writePage(fragment: URLComponents(string: url)?.percentEncodedFragment) {
                web.loadFileURL(page, allowingReadAccessTo: MyFilesStore.home)
            }
        } else if url.hasPrefix("file:") {
            // A PDF from My files, saved with the Space; the app's folder moves when it is updated.
            if let moved = MyFiles.relinked(url, home: MyFilesStore.home.path), let u = URL(string: moved) {
                web.loadFileURL(u, allowingReadAccessTo: MyFilesStore.home)
            }
        } else if let u = URL(string: url) {
            web.load(URLRequest(url: u))
        }
    }

    var currentURL: String? {
        guard let u = web.url?.absoluteString, !u.isEmpty, u != "about:blank" else { return nil }
        return u
    }

    private(set) var desktop = false

    func setDesktop(_ on: Bool) {
        desktop = on
        web.reload()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        preferences.preferredContentMode = desktop ? .desktop : .recommended
        decisionHandler(Self.allowInWindow, preferences)
    }

    /// Allow, without iOS handing the page to its own app. A tester with a VITURE Beast (iPhone 15 Pro, 0.2.5, 26 Dec
    /// 2026) pressed Accept all on Google's cookie page and left the Space for the Google app: the pointer's clicks run
    /// as the user's own taps (evaluateJavaScript), and after a plain .allow WebKit tries the address as an app link
    /// first. A window should stay a window. The value is WebKit's _WKNavigationActionPolicyAllowWithoutTryingAppLink
    /// (WKNavigationDelegatePrivate.h: allow + 2, since iOS 9), which has no public name.
    private static let allowInWindow = WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow

    // MARK: Frames

    /// The script's own world: the page's scripts share its document but can't reach it.
    private static let world = WKContentWorld.world(name: "PocketXR")

    /// What the pointer does, for the frame it turns out to be over.
    private enum Act { case click, hover, scroll(dx: Double, dy: Double) }

    /// A frame inside the page (Google's account panel, a sign-in box, a video) is a page of its own, and an event
    /// sent to its <iframe> element never gets in: a tester's taps in Google's account panel did nothing (28 Dec 2026).
    /// So the script passes the point down with a one-time ticket, the frame hands the ticket back with its
    /// WKFrameInfo, and the act is run in that frame. Only a ticket given out here counts, so a page can't make clicks
    /// in a frame. One ticket per kind: a newer hover replaces an older one.
    private var tickets = [String: (ticket: String, act: Act)]()
    /// The frame clicked last, which typing goes to; nil is the page itself.
    private var typingFrame: WKFrameInfo?

    private func run(_ act: Act, _ x: Double, _ y: Double, in frame: WKFrameInfo?) {
        let ticket = UUID().uuidString
        let call: String
        switch act {
        case .click:
            tickets["click"] = (ticket, act)
            typingFrame = frame
            call = "click(\(x), \(y), '\(ticket)')"
        case .hover:
            tickets["hover"] = (ticket, act)
            call = "hover(\(x), \(y), '\(ticket)')"
        case let .scroll(dx, dy):
            tickets["scroll"] = (ticket, act)
            call = "scroll(\(x), \(y), \(dx), \(dy), '\(ticket)')"
        }
        js(call, in: frame) { [weak self] moved in
            // A frame with nothing left to scroll lets the page scroll, as a browser does.
            if case let .scroll(dx, dy) = act, frame != nil, moved == false { self?.js("scrollPage(\(dx), \(dy))", in: nil) }
        }
    }

    /// Runs one of the script's functions in [frame] (nil: the page). Gives its answer, or nil if the frame has gone.
    private func js(_ call: String, in frame: WKFrameInfo?, then: ((Bool?) -> Void)? = nil) {
        web.evaluateJavaScript("window.__pxr ? !!__pxr.\(call) : false", in: frame, in: Self.world) { result in
            then?((try? result.get()) as? Bool)
        }
    }

    /// A frame hands a ticket back, with the point in its own terms.
    fileprivate func frameAnswered(_ message: WKScriptMessage) {
        guard message.webView === web, let m = message.body as? [String: Any], let ticket = m["ticket"] as? String,
              let x = (m["x"] as? NSNumber)?.doubleValue, let y = (m["y"] as? NSNumber)?.doubleValue, x.isFinite, y.isFinite,
              let kind = tickets.first(where: { $0.value.ticket == ticket })?.key, let act = tickets.removeValue(forKey: kind)?.act else { return }
        if kind == "click" { AppLog.line("space: click passed to a frame of \(message.frameInfo.securityOrigin.host)") }
        run(act, x, y, in: message.frameInfo)
    }

    /// Typing goes to the frame clicked last, or to the page if that frame has gone.
    private func keys(_ call: String) {
        guard let frame = typingFrame else { js(call, in: nil); return }
        js(call, in: frame) { [weak self] answer in
            guard answer == nil, let self else { return }
            self.typingFrame = nil
            self.js(call, in: nil)
        }
    }

    func click(at p: CGPoint) { run(.click, Double(p.x), Double(p.y), in: nil) }
    func hover(at p: CGPoint) { run(.hover, Double(p.x), Double(p.y), in: nil) }
    func scroll(at p: CGPoint, dx: CGFloat, dy: CGFloat) {
        // A PDF is drawn by WebKit itself, with no page to run the script in: scroll the view.
        if web.url?.pathExtension.lowercased() == "pdf" {
            let sv = web.scrollView
            let maxX = max(0, sv.contentSize.width - sv.bounds.width), maxY = max(0, sv.contentSize.height - sv.bounds.height)
            sv.contentOffset = CGPoint(x: min(maxX, max(0, sv.contentOffset.x + dx)), y: min(maxY, max(0, sv.contentOffset.y + dy)))
            return
        }
        run(.scroll(dx: Double(dx), dy: Double(dy)), Double(p.x), Double(p.y), in: nil)
    }
    func type(_ text: String) {
        guard let data = try? JSONEncoder().encode(text), let s = String(data: data, encoding: .utf8) else { return }
        keys("type(\(s))")
    }
    func paste(_ text: String) {
        guard let data = try? JSONEncoder().encode(text), let s = String(data: data, encoding: .utf8) else { return }
        keys("paste(\(s))")
    }
    func key(_ name: String) { keys("key('\(name)')") }
    func goBack() { if web.canGoBack { web.goBack() } }
    func reload() {
        if let u = web.url?.absoluteString, MyFiles.isPage(u) { load(u) } else { web.reload() }
    }

    // A link that opens a new window opens in this one.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onChange?() }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        typingFrame = nil
        tickets.removeAll()
        onChange?()
    }

    /// Pointer and keyboard as DOM events. Clicks: pointer and mouse down and up, focus, then click(). Scrolls: the
    /// nearest scrollable box under the point, else the page. Typing: insertText into the focused field. Over a frame
    /// inside the page, the point goes down to it with its ticket (WebContent.tickets).
    static let pxrScript = """
    window.__pxr = (function () {
      function at(x, y) { return document.elementFromPoint(x, y); }
      function ev(t, type, x, y, P) {
        try {
          var o = { bubbles: true, cancelable: true, composed: true, clientX: x, clientY: y, view: window,
                    button: 0, buttons: /down$/.test(type) ? 1 : 0, pointerType: 'mouse', isPrimary: true, pointerId: 1 };
          t.dispatchEvent(new P(type, o));
        } catch (e) {}
      }
      function scroller(el) {
        while (el && el !== document.body && el !== document.documentElement) {
          var s = getComputedStyle(el);
          if ((/(auto|scroll)/.test(s.overflowY) && el.scrollHeight > el.clientHeight) ||
              (/(auto|scroll)/.test(s.overflowX) && el.scrollWidth > el.clientWidth)) return el;
          el = el.parentElement;
        }
        return null;
      }
      var lastHover = null;
      var lastField = null;
      function editable(e) { return !!e && (e.isContentEditable || /^(INPUT|TEXTAREA)$/.test(e.tagName)); }
      // The field to type into: the focused one, else the last one clicked (the phone keeps the keyboard focus,
      // which can blur the page's field).
      function field() {
        var a = document.activeElement;
        if (editable(a)) return a;
        if (lastField && lastField.isConnected) {
          try { lastField.focus({ preventScroll: true }); } catch (e) {}
          return lastField;
        }
        return null;
      }
      function insert(f, text) {
        if (document.activeElement === f && document.execCommand('insertText', false, text)) return;
        if (f.isContentEditable) { f.textContent += text; }
        else {
          var v = f.value || '', a = f.selectionStart == null ? v.length : f.selectionStart, b = f.selectionEnd == null ? v.length : f.selectionEnd;
          f.value = v.slice(0, a) + text + v.slice(b);
          try { f.setSelectionRange(a + text.length, a + text.length); } catch (e) {}
        }
        f.dispatchEvent(new InputEvent('input', { bubbles: true, data: text, inputType: 'insertText' }));
      }
      // Over a frame: pass the point down, in the frame's own terms. True if it was one.
      function pass(t, x, y, ticket) {
        if (!t || !/^I?FRAME$/.test(t.tagName) || !t.contentWindow) return false;
        var r = t.getBoundingClientRect(), s = getComputedStyle(t);
        var kx = r.width / t.offsetWidth || 1, ky = r.height / t.offsetHeight || 1;
        t.contentWindow.postMessage({ pxrTicket: ticket,
          x: (x - r.left) / kx - t.clientLeft - (parseFloat(s.paddingLeft) || 0),
          y: (y - r.top) / ky - t.clientTop - (parseFloat(s.paddingTop) || 0) }, '*');
        return true;
      }
      // First in line at document start, so the page's own listeners never see a ticket.
      window.addEventListener('message', function (e) {
        var d = e.data;
        if (!d || typeof d !== 'object' || typeof d.pxrTicket !== 'string') return;
        e.stopImmediatePropagation();
        window.webkit.messageHandlers.pxrFrame.postMessage({ ticket: d.pxrTicket, x: Number(d.x), y: Number(d.y) });
      }, true);
      // Whether the page itself can still go that way.
      function pageMoves(dx, dy) {
        var p = document.scrollingElement; if (!p) return false;
        var b = document.body && getComputedStyle(document.body), h = getComputedStyle(document.documentElement);
        if (h.overflowY === 'hidden' || (b && b.overflowY === 'hidden')) return false;
        return (dy > 0 && p.scrollTop + innerHeight < p.scrollHeight - 1) || (dy < 0 && p.scrollTop > 0) ||
               (dx > 0 && p.scrollLeft + innerWidth < p.scrollWidth - 1) || (dx < 0 && p.scrollLeft > 0);
      }
      return {
        click: function (x, y, ticket) {
          var t = at(x, y); if (!t) return 'none';
          if (pass(t, x, y, ticket)) { lastField = null; return 'frame'; }
          ev(t, 'pointerdown', x, y, PointerEvent); ev(t, 'mousedown', x, y, MouseEvent);
          var f = t.closest('input,textarea,select,[contenteditable=""],[contenteditable="true"],button,a') || t;
          try { if (f.focus) f.focus({ preventScroll: true }); } catch (e) {}
          lastField = editable(f) ? f : null;
          ev(t, 'pointerup', x, y, PointerEvent); ev(t, 'mouseup', x, y, MouseEvent);
          if (t.click) t.click(); else ev(t, 'click', x, y, MouseEvent);
          return t.tagName;
        },
        hover: function (x, y, ticket) {
          var t = at(x, y); if (!t) return;
          pass(t, x, y, ticket);
          if (t !== lastHover) {
            if (lastHover) { ev(lastHover, 'pointerout', x, y, PointerEvent); ev(lastHover, 'mouseout', x, y, MouseEvent); }
            ev(t, 'pointerover', x, y, PointerEvent); ev(t, 'mouseover', x, y, MouseEvent);
            lastHover = t;
          }
          ev(t, 'pointermove', x, y, PointerEvent); ev(t, 'mousemove', x, y, MouseEvent);
        },
        // False if there was nothing here to scroll.
        scroll: function (x, y, dx, dy, ticket) {
          var t = at(x, y);
          if (pass(t, x, y, ticket)) return true;
          var s = scroller(t);
          if (s) { s.scrollBy(dx, dy); return true; }
          var moves = pageMoves(dx, dy);
          window.scrollBy(dx, dy);
          return moves;
        },
        scrollPage: function (dx, dy) { window.scrollBy(dx, dy); },
        type: function (text) {
          var f = field();
          var t = f || document.activeElement || document.body;
          for (var i = 0; i < text.length; i++) t.dispatchEvent(new KeyboardEvent('keydown', { key: text[i], bubbles: true }));
          if (f) insert(f, text);
          for (var j = 0; j < text.length; j++) t.dispatchEvent(new KeyboardEvent('keyup', { key: text[j], bubbles: true }));
        },
        // As a browser pastes: the page hears of it first and may take the text itself, else it goes into the field.
        paste: function (text) {
          var f = field(), t = f || document.activeElement || document.body, go = true;
          try {
            var d = new DataTransfer();
            d.setData('text/plain', text);
            go = t.dispatchEvent(new ClipboardEvent('paste', { clipboardData: d, bubbles: true, cancelable: true, composed: true }));
          } catch (e) {}
          if (go && f) insert(f, text);
        },
        key: function (name) {
          var a = field() || document.activeElement || document.body;
          var o = { key: name, code: name, bubbles: true, cancelable: true };
          var go = a.dispatchEvent(new KeyboardEvent('keydown', o));
          if (go) {
            if (name === 'Backspace') {
              if (document.activeElement === a && document.execCommand('delete')) {}
              else if (editable(a) && !a.isContentEditable) {
                var v = a.value || '', x = a.selectionStart == null ? v.length : a.selectionStart, y = a.selectionEnd == null ? v.length : a.selectionEnd;
                if (x === y && x > 0) x -= 1;
                a.value = v.slice(0, x) + v.slice(y);
                try { a.setSelectionRange(x, x); } catch (e) {}
                a.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'deleteContentBackward' }));
              }
            }
            else if (name === 'Enter') {
              if (a.tagName === 'TEXTAREA' || a.isContentEditable) document.execCommand('insertLineBreak');
              else if (a.form) { if (a.form.requestSubmit) a.form.requestSubmit(); else a.form.submit(); }
            }
            else if (name === 'Tab') {
              var f = Array.prototype.filter.call(document.querySelectorAll('a,button,input,textarea,select,[tabindex]'), function (e) { return e.tabIndex >= 0; });
              var i = f.indexOf(a); if (f.length) f[(i + 1) % f.length].focus();
            }
            else if (name === 'ArrowDown') window.scrollBy(0, 60);
            else if (name === 'ArrowUp') window.scrollBy(0, -60);
            else if (name === 'PageDown' || name === ' ') window.scrollBy(0, innerHeight * 0.85);
            else if (name === 'PageUp') window.scrollBy(0, -innerHeight * 0.85);
            else if (name === 'Escape' && a.blur) a.blur();
          }
          a.dispatchEvent(new KeyboardEvent('keyup', o));
        }
      };
    })();
    """
}

/// Hands the frames' messages on without holding the window, which WebKit would otherwise keep alive.
private final class FrameMessages: NSObject, WKScriptMessageHandler {
    weak var content: WebContent?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        content?.frameAnswered(message)
    }
}

// MARK: - Pocket XR's own panels

/// A panel of Pocket XR's own UIKit controls (the launcher, the Control Center). A click finds the control under
/// the point and sends it its action, as a tap would.
@MainActor
class PanelContent: NSObject, SpaceContent {
    let root = UIView()
    var view: UIView { root }
    var title: String { "" }
    /// The field that typing goes to, if the panel has one.
    var typingTarget: UITextField?

    func click(at p: CGPoint) {
        guard let hit = root.hitTest(p, with: nil) else { return }
        if let field = hit as? UITextField ?? hit.superview as? UITextField {
            typingTarget = field
            return
        }
        guard let c = hit as? UIControl ?? hit.superviewControl, c.isEnabled else { return }
        if let s = c as? UISwitch {
            s.setOn(!s.isOn, animated: true)
            s.sendActions(for: .valueChanged)
        } else if let seg = c as? UISegmentedControl {
            let local = seg.convert(p, from: root)
            let n = seg.numberOfSegments
            if n > 0 {
                seg.selectedSegmentIndex = min(n - 1, max(0, Int(local.x / max(seg.bounds.width, 1) * CGFloat(n))))
                seg.sendActions(for: .valueChanged)
            }
        } else if let b = c as? UIButton {
            b.sendActions(for: .primaryActionTriggered)
        } else {
            c.sendActions(for: .touchUpInside)
        }
    }

    func hover(at p: CGPoint) {}
    func scroll(at p: CGPoint, dx: CGFloat, dy: CGFloat) {
        if let s = root.hitTest(p, with: nil)?.enclosingScrollView {
            var o = s.contentOffset
            o.y = min(max(o.y + dy, -s.adjustedContentInset.top), max(s.contentSize.height - s.bounds.height, 0))
            s.setContentOffset(o, animated: false)
        }
    }

    func type(_ text: String) {
        guard let f = typingTarget else { return }
        f.text = (f.text ?? "") + text
        f.sendActions(for: .editingChanged)
    }

    func key(_ name: String) {
        guard let f = typingTarget else { return }
        switch name {
        case "Backspace":
            if var t = f.text, !t.isEmpty { t.removeLast(); f.text = t; f.sendActions(for: .editingChanged) }
        case "Enter":
            f.sendActions(for: .editingDidEndOnExit)
        case "Escape":
            f.text = ""
            f.sendActions(for: .editingChanged)
        default:
            break
        }
    }

    func goBack() {}
    func reload() {}
}

extension UIView {
    var enclosingScrollView: UIScrollView? {
        var v: UIView? = self
        while let x = v {
            if let s = x as? UIScrollView { return s }
            v = x.superview
        }
        return nil
    }
}

/// A page for testing pointer input without the network (the self-test, and "Test page" in the launcher).
enum TestPage {
    // Plain strings, usable anywhere.
    static let url = "pocketxr:test"
    static let html = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width">
    <style>
      body { background:#0C0D10; color:#fff; font:28px -apple-system, sans-serif; margin:40px; }
      button { font-size:32px; padding:18px 36px; border-radius:16px; border:0; background:#5A93FF; color:#fff; }
      input { font-size:30px; padding:14px; width:520px; border-radius:12px; border:2px solid #444; background:#15171C; color:#fff; }
      #list { height:260px; overflow-y:auto; border:2px solid #333; border-radius:12px; margin-top:24px; }
      #list div { padding:14px 20px; border-bottom:1px solid #222; }
    </style></head><body>
    <h2>Pocket XR test page</h2>
    <button id="btn" onclick="document.getElementById('out').textContent='clicked ' + (++window.clicks)">Click me</button>
    <span id="out" style="margin-left:24px">not clicked</span>
    <p><input id="field" placeholder="Type here">
    <iframe id="frame" sandbox="allow-scripts" style="width:360px;height:120px;border:3px solid #444;padding:5px;vertical-align:middle"
      srcdoc="<body style='margin:0;background:#15171C'><button id=b style='position:absolute;left:0;top:0;width:180px;height:60px'
      onclick='parent.postMessage({frameClicks:++n},&quot;*&quot;)'>In a frame</button><input id=i style='position:absolute;left:0;top:60px;width:180px;height:60px;box-sizing:border-box'
      oninput='parent.postMessage({frameText:value},&quot;*&quot;)'><script>var n=0;onmessage=function(e){if(e.data.pxrTicket)parent.postMessage({ticketSeen:1},'*')}</script></body>"></iframe></p>
    <div id="list"></div>
    <script>
      window.clicks = 0;
      window.frameState = { frameClicks: 0, frameText: '', ticketSeen: 0 };
      addEventListener('message', function (e) { if (e.data && typeof e.data === 'object') Object.assign(frameState, e.data); });
      var l = document.getElementById('list');
      for (var i = 1; i <= 60; i++) { var d = document.createElement('div'); d.textContent = 'Row ' + i; l.appendChild(d); }
      // "frame button" and "frame field": in the frame, past its border and padding.
      window.__pxrRect = function (id) { var r = document.getElementById(id.split(' ')[0]).getBoundingClientRect();
        if (/^frame /.test(id)) return [r.left + 98, r.top + (id === 'frame field' ? 98 : 38)];
        return [r.left + r.width / 2, r.top + r.height / 2]; };
    </script></body></html>
    """
}
