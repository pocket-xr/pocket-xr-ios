import PhotosUI
import PocketXRCore
import SwiftUI

/// Android 1.6.37's Wallpaper card: the scenes as large pictures to choose from, the brightness, and your own picture
/// (a 360 panorama all around, any other picture a big screen ahead as wide as you set). Near the top of Settings, and
/// in its own sheet one tap from the phone's screen (owner: wallpapers were too hard to find).
struct WallpaperSection: View {
    @ObservedObject var space = SpaceController.shared
    @ObservedObject private var store = WallpaperStore.shared
    @State private var photo: PhotosPickerItem?
    @State private var saved: String?
    @State private var havePicture = FileManager.default.fileExists(atPath: WallpaperStore.pictureURL.path)
    /// Off in the Wallpaper sheet, whose title already says it.
    var showsHeader = true

    private var w: Wallpaper.Settings { space.tracking.wallpaper }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsHeader { SectionHeader(title: L("Wallpaper")) }
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 260), spacing: 12)], spacing: 12) {
                    ForEach(Wallpaper.Scene.shown, id: \.self) { scene in
                        tile(scene)
                    }
                }
                if w.on {
                    CardDivider()
                    SliderRow(title: String(format: L("Brightness: %d %%"), w.brightness),
                              value: Binding(get: { Double(w.brightness) }, set: { v in
                                  var n = w
                                  n.brightness = Int(v.rounded())
                                  space.setWallpaper(n)
                              }),
                              range: Double(Wallpaper.minBrightness)...Double(Wallpaper.maxBrightness), step: 5)
                }
                if w.scene == .picture {
                    if !panorama {
                        SliderRow(title: String(format: L("Picture width: %d°"), w.pictureDeg),
                                  value: Binding(get: { Double(w.pictureDeg) }, set: { v in
                                      var n = w
                                      n.pictureDeg = Int(v.rounded())
                                      space.setWallpaper(n)
                                  }),
                                  range: Double(Wallpaper.minPictureDeg)...Double(Wallpaper.maxPictureDeg), step: 5)
                    }
                    Text("A 360° panorama (twice as wide as it is tall) goes all around you. Any other picture is a big screen ahead, lit by its own colours.")
                        .font(.footnote).foregroundStyle(Theme.ink2)
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label(havePicture ? "Choose another picture" : "Choose a picture", systemImage: "photo.badge.plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                            .background(Theme.accent, in: Capsule())
                    }
                    if let saved { Text(saved).font(.footnote).foregroundStyle(Theme.ink2) }
                }
            }
            .themedCard(padding: 14)
            CardFootnote(text: L("A place behind your windows, far away, that hides the room you see through the glasses. Off until you choose one."))
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                let size = await Task.detached { data.flatMap { WallpaperStore.savePicture($0) } }.value
                photo = nil
                if let size {
                    let (pw, ph) = size
                    havePicture = true
                    saved = Wallpaper.isPanorama(width: pw, height: ph)
                        ? String(format: L("Panorama ready: %d × %d, all around you"), pw, ph)
                        : String(format: L("Picture ready: %d × %d"), pw, ph)
                    AppLog.line("wallpaper: picture saved, \(pw)x\(ph)")
                    store.forgetPictureThumbnail()
                    var n = w
                    n.scene = .picture
                    space.setWallpaper(n, force: true)
                } else {
                    saved = L("That picture could not be opened")
                    AppLog.line("wallpaper: the picture chosen could not be opened")
                }
            }
        }
    }

    private var panorama: Bool {
        if case .picture(_, let p, _, _, _) = store.loaded { return p }
        return false
    }

    private func tile(_ scene: Wallpaper.Scene) -> some View {
        let chosen = w.scene == scene
        return Button {
            var n = w
            n.scene = scene
            space.setWallpaper(n)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                // The picture is laid over a fixed 16:9 frame, so a filled thumbnail can never stretch the tile.
                Color.black
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .overlay {
                        if let img = store.thumbnail(scene) {
                            Image(uiImage: img).resizable().aspectRatio(contentMode: .fill)
                        } else if scene == .picture {
                            Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(Color.white.opacity(0.8))
                        } else {
                            Image(systemName: "circle.slash").font(.title3).foregroundStyle(Theme.ink3)
                        }
                    }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(chosen ? Theme.chosenRim : Theme.rim, lineWidth: chosen ? 3 : 1))
                .overlay(alignment: .topTrailing) {
                    if chosen {
                        Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Color.white, Theme.chosenRim).padding(6)
                    }
                }
                Text(L(scene.title)).font(.footnote.weight(chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? Theme.chosenInk : Theme.ink2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(chosen ? String(format: L("%@, chosen"), L(scene.title)) : L(scene.title))
    }
}

/// The wallpaper picker on its own, opened from the phone's screen and the menu.
struct WallpaperSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                WallpaperSection(showsHeader: false).padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
                    .frame(maxWidth: 720).frame(maxWidth: .infinity)
            }
            .themedPage()
            .navigationTitle(L("Wallpaper"))
            .navigationBarTitleDisplayMode(.inline)
            .themedNavigationBar()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } } }
        }
        .presentationDetents([.large])
        .presentationBackground(Theme.page)
    }
}
