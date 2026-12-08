import Foundation
import PocketXRCore

/// My files on the device: reads Documents, writes the page to Library/Caches, and copies files in from Photos and Files.
enum MyFilesStore {
    static var home: URL { URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true) }
    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var pageFile: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(MyFiles.pageName)
    }

    /// Every file under Documents, with its size and date.
    static func entries() -> [MyFiles.Entry] {
        let fm = FileManager.default
        let root = documents.standardizedFileURL.path
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let e = fm.enumerator(at: documents, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var out = [MyFiles.Entry]()
        for case let url as URL in e {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            let full = url.standardizedFileURL.path
            guard full.hasPrefix(root + "/") else { continue }
            out.append(MyFiles.Entry(path: String(full.dropFirst(root.count + 1)), bytes: Int64(v.fileSize ?? 0),
                                     modified: v.contentModificationDate ?? .distantPast))
            if out.count > 5000 { break }
        }
        return out
    }

    /// Writes the page afresh and returns it, with [fragment] (a video or photo open) when given.
    static func writePage(fragment: String? = nil) -> URL? {
        var w = MyFiles.Words()
        w.title = L("My files")
        w.empty = L("Nothing here yet. On the phone, open the menu and My files to add videos, photos and PDFs. Or put them in the Files app: On My iPhone, Pocket XR.")
        w.back = L("Back to files")
        w.play = L("Play")
        w.pause = L("Pause")
        w.notShown = L("Pocket XR cannot open this kind of file.")
        let html = MyFiles.page(entries(), words: w)
        do {
            try FileManager.default.createDirectory(at: pageFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try html.write(to: pageFile, atomically: true, encoding: .utf8)
        } catch {
            AppLog.line("my files: page not written: \(error.localizedDescription)")
            return nil
        }
        guard let f = fragment, !f.isEmpty, var c = URLComponents(url: pageFile, resolvingAgainstBaseURL: false) else { return pageFile }
        c.percentEncodedFragment = f
        return c.url ?? pageFile
    }

    /// Copies a file into Documents (into [folder] when given), never over one already there: "name 2.ext" and so on.
    @discardableResult
    static func importCopy(of source: URL, folder: String? = nil, name: String? = nil) throws -> URL {
        let fm = FileManager.default
        var dir = documents
        if let f = folder { dir = dir.appendingPathComponent(f, isDirectory: true) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = name ?? source.lastPathComponent
        let stem = (base as NSString).deletingPathExtension, ext = (base as NSString).pathExtension
        var target = dir.appendingPathComponent(base)
        var n = 2
        while fm.fileExists(atPath: target.path) {
            target = dir.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            n += 1
        }
        try fm.copyItem(at: source, to: target)
        return target
    }
}
