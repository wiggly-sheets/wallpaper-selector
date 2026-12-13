import SwiftUI

/// The browser for the wallpapers a source offers right now.
///
/// One gesture downloads a wallpaper and puts it on the screen, so browsing
/// and picking stay together. A downloaded wallpaper lands in the download
/// folder, which joins the rotation like any folder the user adds.
struct RemoteWallpaperBrowser: View {
    @EnvironmentObject var remoteViewModel: RemoteWallpapersViewModel
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Browse Online Wallpapers")
                    .font(.headline)

                Spacer()

                if !remoteViewModel.wallpaperSources.isEmpty {
                    Picker("Source", selection: $remoteViewModel.remoteBrowserSource) {
                        ForEach(remoteViewModel.wallpaperSources) { source in
                            Text(source.label).tag(source)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 360)
                    .onChange(of: remoteViewModel.remoteBrowserSource) { _ in
                        remoteViewModel.loadRemoteWallpapers()
                    }
                }

                Button {
                    remoteViewModel.loadRemoteWallpapers()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(remoteViewModel.wallpaperSources.isEmpty
                          || remoteViewModel.isLoadingRemoteWallpapers)

                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(remoteViewModel.applyingRemoteWallpaper != nil)
            }
            .padding()
            .divider()

            content
                .frame(minHeight: 240, maxHeight: 560)

            // Outside the capped frame: a long grid must not squeeze the
            // error row out of the sheet.
            if let errorMessage = remoteViewModel.remoteWallpaperError {
                ErrorRow(message: errorMessage)
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .bottom])
            }
        }
        .frame(width: 760)
        .onAppear {
            // The list is loaded again when the sheet opens: the source may
            // offer other wallpapers by then.
            remoteViewModel.loadRemoteWallpapers()
        }
    }

    @ViewBuilder
    private var content: some View {
        if remoteViewModel.wallpaperSources.isEmpty {
            message("Check a source in Settings \u{203A} Sources to browse it here.")
        } else if remoteViewModel.isLoadingRemoteWallpapers && remoteViewModel.remoteWallpapers.isEmpty {
            ProgressView("Loading wallpapers\u{2026}")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if remoteViewModel.remoteWallpapers.isEmpty {
            message("No wallpapers found. Try Refresh.")
        } else {
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 160), spacing: 16)],
                    spacing: 16
                ) {
                    ForEach(remoteViewModel.remoteWallpapers) { wallpaper in
                        tile(wallpaper)
                    }
                }
                .padding()
            }
        }
    }

    private func tile(_ wallpaper: RemoteWallpaper) -> some View {
        // The badge follows the wallpaper on the screen: a rotation moves
        // on, and the badge must too.
        let fileURL = WallpaperDownloadFolder.url
            .appendingPathComponent(wallpaper.fileName)
        let isApplied = appState.isCurrentWallpaper(fileURL)
        let isApplying = remoteViewModel.applyingRemoteWallpaper == wallpaper.fileName

        return Button { remoteViewModel.useRemoteWallpaper(wallpaper) } label: {
            VStack(spacing: 4) {
            Group {
                if let thumbnailURL = wallpaper.thumbnailURL {
                    AsyncImage(url: thumbnailURL) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().aspectRatio(contentMode: .fill)
                        case .failure:
                            Image(systemName: "photo")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        default:
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                } else {
                    // No thumbnail offered: show a placeholder, never the
                    // full-size image inside the grid.
                    Image(systemName: "photo")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 160, height: 90)
            .clipped()
            .overlay {
                if isApplied {
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.accentColor, lineWidth: 2)
                }
                if isApplying {
                    ProgressView()
                        .controlSize(.small)
                        .padding(4)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))

            Text(wallpaper.fileName)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
        }
        .buttonStyle(.plain)
        .disabled(remoteViewModel.applyingRemoteWallpaper != nil)
        .help("Download and set \(wallpaper.fileName)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(wallpaper.fileName)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isApplied ? .isSelected : AccessibilityTraits())
        .accessibilityAction {
            remoteViewModel.useRemoteWallpaper(wallpaper)
        }
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "globe")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(text)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

/// One browser sheet with its own view model.
///
/// The `@StateObject` lives in the sheet, so every presentation starts with
/// an empty list and the picked source of the settings. The download service
/// stays the shared instance of the app.
struct RemoteWallpaperBrowserSheet: View {
    @StateObject private var remoteViewModel: RemoteWallpapersViewModel
    private let appState: AppState

    init(appState: AppState, service: WallpaperDownloadService) {
        self.appState = appState
        _remoteViewModel = StateObject(wrappedValue: RemoteWallpapersViewModel(
            appState: appState,
            service: service
        ))
    }

    var body: some View {
        RemoteWallpaperBrowser()
            .environmentObject(remoteViewModel)
            .environmentObject(appState)
    }
}
