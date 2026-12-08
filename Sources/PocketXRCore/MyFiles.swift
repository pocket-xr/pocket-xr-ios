import Foundation

// My files: the videos, photos, music and PDFs in Pocket XR's own Documents folder, shown in a window on the glasses.
// iOS lets no app show another app's windows, so this is how the phone's own things reach the Space. The folder is
// "On My iPhone, Pocket XR" in the Files app; the phone's My files sheet copies things in from Photos and Files.
//
// The page is written to Library/Caches and opened with read access to the app's whole container, so its links to
// Documents are relative ("../../Documents/...") and survive the container moving when the app is updated.

public enum MyFiles {
    /// What a file is, from its extension.
    public enum Kind: String, Equatable {
        case video, audio, image, pdf, other
    }

    /// The launcher's address for the window.
    public static let url = "pocketxr:files"
    /// The page's file name, in Library/Caches.
    public static let pageName = "pocketxr-files.html"
    /// At most this many files are listed, newest first.
    public static let maxEntries = 500

    public static func kind(ofExtension ext: String) -> Kind {
        switch ext.lowercased() {
        case "mp4", "m4v", "mov", "3gp", "3g2": return .video
        case "mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac": return .audio
        case "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp": return .image
        case "pdf": return .pdf
        default: return .other
        }
    }

    /// One file in Documents.
    public struct Entry: Equatable {
        /// Its path under Documents, with "/" between folders.
        public var path: String
        public var bytes: Int64
        public var modified: Date
        public var kind: Kind { MyFiles.kind(ofExtension: (path as NSString).pathExtension) }
        public var name: String { (path as NSString).lastPathComponent }

        public init(path: String, bytes: Int64, modified: Date) {
            self.path = path
            self.bytes = bytes
            self.modified = modified
        }
    }

    /// The files to list: hidden files and folders left out, newest first, then by name; at most [maxEntries].
    public static func listed(_ entries: [Entry]) -> [Entry] {
        let shown = entries.filter { e in !e.path.split(separator: "/").contains { $0.hasPrefix(".") } && !e.path.isEmpty }
        let sorted = shown.sorted {
            $0.modified != $1.modified ? $0.modified > $1.modified
                : $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        return Array(sorted.prefix(maxEntries))
    }

    /// A size as people read it: "820 KB", "14.2 MB", "1.3 GB".
    public static func size(_ bytes: Int64) -> String {
        let b = Double(bytes)
        if b < 1000 { return "\(bytes) B" }
        if b < 1_000_000 { return String(format: "%.0f KB", b / 1000) }
        if b < 1_000_000_000 { return String(format: "%.1f MB", b / 1_000_000) }
        return String(format: "%.1f GB", b / 1_000_000_000)
    }

    /// A Documents path as a link from the page in Library/Caches, each part percent-encoded.
    public static func href(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#&=+;")
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map {
            String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0)
        }
        return "../../Documents/" + parts.joined(separator: "/")
    }

    /// A file address saved with the Space, moved into this container: the part from "/Documents/" or "/Library/" on
    /// is kept and put after [home]. Nil when it is not a file inside an app container.
    public static func relinked(_ saved: String, home: String) -> String? {
        guard let u = URL(string: saved), u.isFileURL else { return nil }
        let path = u.path
        let base = home.hasSuffix("/") ? String(home.dropLast()) : home
        if path.hasPrefix(base + "/") { return u.absoluteString }
        for marker in ["/Documents/", "/Library/"] {
            if let r = path.range(of: marker) {
                var out = URL(fileURLWithPath: base + String(marker.dropLast()) + "/" + String(path[r.upperBound...]))
                if let f = URLComponents(string: saved)?.percentEncodedFragment,
                   var c = URLComponents(url: out, resolvingAgainstBaseURL: false) {
                    c.percentEncodedFragment = f
                    out = c.url ?? out
                }
                return out.absoluteString
            }
        }
        return nil
    }

    /// Whether a saved address is the My files page (with or without a video or photo open in it).
    public static func isPage(_ saved: String) -> Bool {
        guard let u = URL(string: saved), u.isFileURL else { return false }
        return u.lastPathComponent == pageName
    }

    /// The words on the page, in the phone's language.
    public struct Words {
        public var title = "My files"
        public var empty = "Nothing here yet. On the phone, open the menu and My files to add videos, photos and PDFs. "
            + "Or put them in the Files app: On My iPhone, Pocket XR."
        public var back = "Back to files"
        public var play = "Play"
        public var pause = "Pause"
        public var notShown = "Pocket XR cannot open this kind of file."
        public init() {}
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    /// A string as a JavaScript literal, quotes included (a translation may hold ' or \).
    private static func js(_ s: String) -> String {
        let d = (try? JSONEncoder().encode(s)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        return d.replacingOccurrences(of: "</", with: "<\\/")
    }

    private static func symbol(_ k: Kind) -> String {
        switch k {
        case .video: return "&#9654;"   // ▶
        case .audio: return "&#9835;"   // ♫
        case .image: return "&#9635;"   // ▣
        case .pdf: return "&#9636;"     // ▤
        case .other: return "&#183;"    // ·
        }
    }

    /// The page. Videos, music and photos open inside it (the address's #v= or #i= part, so the window's Back button
    /// returns to the list); a PDF opens as itself. Its own play, pause and seek controls, since the pointer's clicks
    /// are page events that the built-in video controls ignore.
    public static func page(_ entries: [Entry], words: Words = Words()) -> String {
        var rows = ""
        for e in listed(entries) {
            let k = e.kind
            let link: String
            switch k {
            case .video, .audio: link = "#v=" + href(e.path)
            case .image: link = "#i=" + href(e.path)
            case .pdf: link = href(e.path)
            case .other: link = ""
            }
            let folder = (e.path as NSString).deletingLastPathComponent
            let sub = folder.isEmpty ? size(e.bytes) : esc(folder) + " &middot; " + size(e.bytes)
            let inner = "<span class=k>\(symbol(k))</span><span class=n>\(esc(e.name))<small>\(sub)</small></span>"
            rows += link.isEmpty
                ? "<div class='row off' title='\(esc(words.notShown))'>\(inner)</div>"
                : "<a class=row href=\"\(esc(link))\">\(inner)</a>"
        }
        if rows.isEmpty { rows = "<p class=empty>\(esc(words.empty))</p>" }
        return """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <title>\(esc(words.title))</title>
        <style>
          html, body { margin:0; height:100%; background:#0B0D12; color:rgba(255,255,255,0.92); font:28px -apple-system, sans-serif; }
          #list { padding:40px 48px; }
          h1 { font-size:42px; margin:0 0 24px; }
          .row { display:flex; align-items:center; gap:24px; background:#1A1D24; border:1px solid rgba(255,255,255,0.08);
                 border-radius:18px; padding:18px 24px; margin:0 0 12px; color:inherit; text-decoration:none; }
          .row.off { opacity:0.45; }
          .k { font-size:34px; width:44px; text-align:center; color:#5A93FF; }
          .n { display:flex; flex-direction:column; min-width:0; }
          .n small { font-size:20px; color:rgba(255,255,255,0.6); margin-top:4px; }
          .empty { background:#1A1D24; border-radius:18px; padding:24px 28px; line-height:1.4; }
          #view { display:none; position:fixed; inset:0; background:#000; }
          #view video, #view img { position:absolute; inset:0 0 96px 0; width:100%; height:calc(100% - 96px); object-fit:contain; }
          #bar { position:absolute; left:0; right:0; bottom:0; height:96px; display:flex; align-items:center; gap:16px; padding:0 20px;
                 background:#11141B; box-sizing:border-box; }
          #bar button { font:600 24px -apple-system, sans-serif; color:#fff; background:#29303F; border:0; border-radius:14px;
                        padding:14px 20px; }
          #seek { flex:1; height:16px; background:#29303F; border-radius:8px; position:relative; }
          #fill { position:absolute; left:0; top:0; bottom:0; width:0; background:#5A93FF; border-radius:8px; }
          #time { font:500 22px ui-monospace, monospace; color:rgba(255,255,255,0.7); min-width:170px; text-align:right; }
        </style></head><body>
        <div id="list"><h1>\(esc(words.title))</h1>\(rows)</div>
        <div id="view"><video id="v" playsinline></video><img id="i" alt="">
          <div id="bar"><button id="back">\(esc(words.back))</button><button id="pp">\(esc(words.pause))</button>
            <button id="rw">-10</button><button id="ff">+10</button><div id="seek"><div id="fill"></div></div><span id="time"></span></div>
        </div>
        <script>
          var v = document.getElementById('v'), im = document.getElementById('i'), view = document.getElementById('view');
          var list = document.getElementById('list'), pp = document.getElementById('pp'), fill = document.getElementById('fill');
          var playing = ['rw', 'ff', 'pp', 'seek', 'time'];
          function t(s) { if (!isFinite(s)) return '0:00'; s = Math.floor(s); var m = Math.floor(s / 60), h = Math.floor(m / 60);
            var ss = ('0' + s % 60).slice(-2); return h ? h + ':' + ('0' + m % 60).slice(-2) + ':' + ss : m + ':' + ss; }
          function show() {
            var h = location.hash, src = null, kind = null;
            if (h.indexOf('#v=') === 0) { kind = 'v'; src = h.slice(3); }
            else if (h.indexOf('#i=') === 0) { kind = 'i'; src = h.slice(3); }
            if (!kind) { v.pause(); v.removeAttribute('src'); v.load(); view.style.display = 'none'; list.style.display = 'block'; return; }
            list.style.display = 'none'; view.style.display = 'block';
            v.style.display = kind === 'v' ? 'block' : 'none'; im.style.display = kind === 'i' ? 'block' : 'none';
            playing.forEach(function (id) { document.getElementById(id).style.display = kind === 'v' ? '' : 'none'; });
            if (kind === 'v') { if (v.getAttribute('src') !== src) { v.src = src; } v.play(); }
            else { v.pause(); im.src = src; }
          }
          window.addEventListener('hashchange', show);
          document.getElementById('back').onclick = function () { if (history.length > 1) history.back(); else location.hash = ''; };
          pp.onclick = function () { if (v.paused) v.play(); else v.pause(); };
          document.getElementById('rw').onclick = function () { v.currentTime = Math.max(0, v.currentTime - 10); };
          document.getElementById('ff').onclick = function () { v.currentTime = Math.min(v.duration || 0, v.currentTime + 10); };
          var seek = document.getElementById('seek');
          seek.addEventListener('pointerdown', function (e) {
            var r = seek.getBoundingClientRect(); if (!v.duration) return;
            v.currentTime = Math.max(0, Math.min(1, (e.clientX - r.left) / r.width)) * v.duration;
          });
          v.onclick = pp.onclick;
          function tick() { pp.textContent = v.paused ? \(js(words.play)) : \(js(words.pause));
            fill.style.width = (v.duration ? 100 * v.currentTime / v.duration : 0) + '%';
            document.getElementById('time').textContent = t(v.currentTime) + ' / ' + t(v.duration); }
          ['timeupdate', 'play', 'pause', 'loadedmetadata'].forEach(function (n) { v.addEventListener(n, tick); });
          document.addEventListener('keydown', function (e) {
            if (view.style.display !== 'block' || v.style.display === 'none') return;
            if (e.key === ' ') { pp.onclick(); e.preventDefault(); }
            else if (e.key === 'ArrowLeft') { v.currentTime = Math.max(0, v.currentTime - 10); e.preventDefault(); }
            else if (e.key === 'ArrowRight') { v.currentTime = Math.min(v.duration || 0, v.currentTime + 10); e.preventDefault(); }
          });
          show();
        </script></body></html>
        """
    }
}
