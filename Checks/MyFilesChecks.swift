import Foundation

func myFilesChecks() {
    check(MyFiles.kind(ofExtension: "MOV") == .video && MyFiles.kind(ofExtension: "mp4") == .video, "videos, any case")
    check(MyFiles.kind(ofExtension: "heic") == .image && MyFiles.kind(ofExtension: "m4a") == .audio, "photos and music")
    check(MyFiles.kind(ofExtension: "pdf") == .pdf && MyFiles.kind(ofExtension: "zip") == .other, "PDFs and the rest")

    let t = Date(timeIntervalSince1970: 1_000_000)
    let list = MyFiles.listed([
        MyFiles.Entry(path: "b.mp4", bytes: 1, modified: t),
        MyFiles.Entry(path: "a.mp4", bytes: 1, modified: t),
        MyFiles.Entry(path: "new.pdf", bytes: 1, modified: t.addingTimeInterval(60)),
        MyFiles.Entry(path: ".hidden.mp4", bytes: 1, modified: t),
        MyFiles.Entry(path: ".Trash/x.mp4", bytes: 1, modified: t),
    ]).map(\.path)
    check(list == ["new.pdf", "a.mp4", "b.mp4"], "newest first, then by name, hidden left out: \(list)")
    let many = (0..<600).map { MyFiles.Entry(path: "f\($0).mp4", bytes: 1, modified: t) }
    check(MyFiles.listed(many).count == MyFiles.maxEntries, "at most \(MyFiles.maxEntries)")

    check(MyFiles.size(820) == "820 B" && MyFiles.size(14_200_000) == "14.2 MB" && MyFiles.size(1_300_000_000) == "1.3 GB", "sizes")
    check(MyFiles.href("Photos/My trip #1.mov") == "../../Documents/Photos/My%20trip%20%231.mov", "links: \(MyFiles.href("Photos/My trip #1.mov"))")

    let home = "/var/mobile/Containers/Data/Application/NEW"
    let moved = MyFiles.relinked("file:///var/mobile/Containers/Data/Application/OLD/Documents/a%20b.pdf", home: home)
    check(moved == "file://\(home)/Documents/a%20b.pdf", "a PDF follows the app's folder: \(moved ?? "nil")")
    let page = MyFiles.relinked("file:///x/OLD/Library/Caches/\(MyFiles.pageName)#v=../../Documents/a.mp4", home: home)
    check(page == "file://\(home)/Library/Caches/\(MyFiles.pageName)#v=../../Documents/a.mp4", "the page keeps its open video: \(page ?? "nil")")
    check(MyFiles.relinked("file://\(home)/Documents/a.pdf", home: home) == "file://\(home)/Documents/a.pdf", "already here")
    check(MyFiles.relinked("https://example.com/a.pdf", home: home) == nil, "not a file")
    check(MyFiles.relinked("file:///etc/hosts", home: home) == nil, "not in an app's folder")
    check(MyFiles.isPage("file:///a/Library/Caches/\(MyFiles.pageName)#i=x") && !MyFiles.isPage("file:///a/Documents/b.pdf"), "the page")

    let html = MyFiles.page([MyFiles.Entry(path: "<b>.mp4", bytes: 1, modified: t), MyFiles.Entry(path: "x.zip", bytes: 1, modified: t)])
    check(html.contains("&lt;b&gt;.mp4") && !html.contains("<b>.mp4"), "names are escaped")
    check(html.contains("href=\"#v=../../Documents/%3Cb%3E.mp4\""), "a video opens in the page")
    check(html.contains("row off"), "other files are listed but cannot be opened")
    check(MyFiles.page([]).contains("class=empty"), "an empty folder says how to add files")
}
