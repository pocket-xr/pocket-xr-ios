import PhotosUI
import PocketXRCore
import SwiftUI
import UniformTypeIdentifiers

/// A video or photo from Photos, copied into My files as it arrives (PhotosPicker needs no Photos permission).
struct PickedMedia: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            PickedMedia(url: try MyFilesStore.importCopy(of: received.file, folder: "Photos"))
        }
        FileRepresentation(importedContentType: .image) { received in
            PickedMedia(url: try MyFilesStore.importCopy(of: received.file, folder: "Photos"))
        }
    }
}

/// The phone's half of My files: add videos and photos from Photos, files from the Files app, and open the window.
struct MyFilesView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var space = SpaceController.shared
    @State private var picked = [PhotosPickerItem]()
    @State private var importing = false
    @State private var status = ""
    @State private var count = MyFiles.listed(MyFilesStore.entries()).count

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(Theme.chosenInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .accessibilityHidden(true)
                    Text(L("Videos, photos, music and PDFs you add here open in a window on the glasses, with their own play controls."))
                        .foregroundStyle(Theme.ink).themedCard(padding: 16)
                    VStack(spacing: 0) {
                        PhotosPicker(selection: $picked, matching: .any(of: [.videos, .images]), preferredItemEncoding: .current) {
                            RowLabel(symbol: "photo.on.rectangle", title: L("Add from Photos"), value: nil)
                        }
                        .buttonStyle(.plain)
                        CardDivider()
                        RowButton(symbol: "folder.badge.plus", title: L("Add from Files")) { importing = true }
                        CardDivider()
                        RowButton(symbol: "eyeglasses", title: L("Open My files on the glasses"), value: "\(count)") {
                            _ = space.openWeb(MyFiles.url)
                            dismiss()
                        }
                    }
                    .themedCard(padding: 14)
                    if !status.isEmpty {
                        Text(status).font(.footnote).foregroundStyle(Theme.ink2).padding(.horizontal, 4)
                    }
                    Text(L("They are kept in the Files app, On My iPhone, Pocket XR. Delete them there."))
                        .font(.footnote).foregroundStyle(Theme.ink2).padding(.horizontal, 4)
                }
                .padding(16)
            }
            .themedPage()
            .navigationTitle(L("My files"))
            .navigationBarTitleDisplayMode(.inline)
            .themedNavigationBar()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Theme.page)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            Task { await addFromPhotos(items) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .audio, .image, .pdf], allowsMultipleSelection: true) { result in
            addFromFiles(result)
        }
    }

    private func addFromPhotos(_ items: [PhotosPickerItem]) async {
        status = L("Copying…")
        var added = 0
        for item in items {
            if (try? await item.loadTransferable(type: PickedMedia.self)) != nil { added += 1 }
        }
        picked = []
        finish(added: added, of: items.count)
    }

    private func addFromFiles(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        var added = 0
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            if (try? MyFilesStore.importCopy(of: u)) != nil { added += 1 }
        }
        finish(added: added, of: urls.count)
    }

    private func finish(added: Int, of total: Int) {
        count = MyFiles.listed(MyFilesStore.entries()).count
        status = added == total ? String(format: L("Added %d."), added) : String(format: L("Added %d of %d."), added, total)
        AppLog.line("my files: added \(added) of \(total)")
    }
}
