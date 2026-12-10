import SwiftUI
import AppKit


/// A wallpaper preview decoded by the shared thumbnail repository.
///
/// Callers frame the view: the picker and the tray use a fixed square,
/// a Space tile fills its own rectangle. Loading and failure placeholders
/// keep the defaults of the picker grid unless a tile passes its own.
struct RepositoryThumbnail: View {
    let imageURL: URL
    var maximumPixelSize: Int = 240
    var contentMode: ContentMode = .fit
    var loadingView: AnyView = AnyView(ProgressView())
    var failureView: AnyView = AnyView(Color.secondary.opacity(0.1))

    @State private var nsImage: NSImage?
    @State private var isLoading = true

    var body: some View {
        Group {
            if isLoading {
                loadingView
            } else if let image = nsImage {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                failureView
            }
        }
        .task(id: imageURL) {
            isLoading = true
            let thumbnail = await WallpaperThumbnailRepository.shared.thumbnail(
                for: imageURL,
                maximumPixelSize: maximumPixelSize
            )
            guard !Task.isCancelled else { return }
            nsImage = thumbnail.map { NSImage(cgImage: $0.image, size: .zero) }
            isLoading = false
        }
    }
}
