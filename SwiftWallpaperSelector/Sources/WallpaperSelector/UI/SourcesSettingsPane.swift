import SwiftUI
import AppKit


struct SourcesSettingsPane: View {
    @EnvironmentObject var viewModel: SettingsViewModel
    @Binding var showingRemoteBrowser: Bool

    var body: some View {
        Section {
            ForEach(WallpaperSource.allCases) { source in
                Toggle(isOn: sourceBinding(source)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.label)
                        Text(source.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("\(source.label) source toggle")
            }
        } header: {
            Text("Sources")
        } footer: {
            Text("Every checked source is downloaded together, into the same folder.")
        }

        Section {
            Text(viewModel.wallpapersDownloadFolder.path)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)

            HStack(spacing: 8) {
                Button {
                    viewModel.downloadWallpapers()
                } label: {
                    Label("Download Now", systemImage: "arrow.down.circle")
                }
                .disabled(viewModel.wallpaperSources.isEmpty || viewModel.isDownloadingWallpapers)

                if viewModel.isDownloadingWallpapers {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let message = viewModel.wallpaperDownloadMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if let errorMessage = viewModel.wallpaperDownloadError {
                ErrorRow(message: errorMessage)
            }

            Button {
                showingRemoteBrowser = true
            } label: {
                Label("Browse Online Wallpapers\u{2026}", systemImage: "globe")
                    .foregroundStyle(.tint)
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.wallpaperSources.isEmpty)
        } header: {
            Text("Download")
        } footer: {
            Text("Browse shows the wallpapers the checked sources offer right now. One tap downloads a wallpaper and sets it. Everything lands in the folder above, which joins the rotation like any folder you add.")
        }

        Section {
            Toggle(isOn: dailyDownloadBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Download Daily")
                    Text("Adds three wallpapers per source every day.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel("Download daily toggle")
        } header: {
            Text("Automatic")
        } footer: {
            Text("Runs once a day while Wallpaper Selector is running. Off by default.")
        }
    }

    private var dailyDownloadBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dailyDownloadEnabled },
            set: { viewModel.setDailyDownloadEnabled($0) }
        )
    }

    private func sourceBinding(_ source: WallpaperSource) -> Binding<Bool> {
        Binding(
            get: { viewModel.wallpaperSources.contains(source) },
            set: { viewModel.setWallpaperSource(source, enabled: $0) }
        )
    }

}
