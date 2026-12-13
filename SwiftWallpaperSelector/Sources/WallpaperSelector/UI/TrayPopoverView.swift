import SwiftUI
import AppKit

// shortcut: the enabled state lives in the view model and is tested there, but no test can see whether this binding is negated, upgrade when a UI test harness exists
struct TrayPopoverView: View {
    @EnvironmentObject var viewModel: TrayPopoverViewModel

    var body: some View {
        // The body scrolls, so a popover that is clamped to a short
        // display can still reach every control. The height of the popover
        // is the height of the content. The scroll view root also lets the
        // window clamp below the content's ideal height on a short
        // display; a plain stack would force the window back up to it.
        ScrollView {
            VStack(spacing: 10) {
                headerView
                themeRow
                shuffleControls
                gridView
                Divider()
                footerControls
                errorCaption
            }
            .padding(12)
        }
        .frame(width: 360)
        .onAppear {
            // Files can be added or removed while the popover is closed.
            viewModel.refreshImagesFromDisk()
        }
    }


    private var errorCaption: some View {
        Group {
            if let errorMessage = viewModel.lastError {
                ErrorRow(message: errorMessage)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }


    private var headerView: some View {
        HStack(spacing: 8) {
            Text(viewModel.foldersTitle)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)

            Picker("Wallpaper list", selection: $viewModel.showsRecentOnly) {
                Text("All").tag(false)
                Text("Recent").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 108)
            .help("Show all or recent wallpapers")
            .accessibilityLabel("Show all or recent wallpapers")

            Button(action: viewModel.openSettings) {
                Image(systemName: "gearshape")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .help("Settings")
            .accessibilityLabel("Settings")

            Button(action: viewModel.showMainWindow) {
                Image(systemName: "macwindow")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .help("Open main window")
            .accessibilityLabel("Open main window")
        }
    }


    private var themeSelector: some View {
        Menu {
            Button(action: { viewModel.selectTheme(nil) }) {
                Label("All Folders", systemImage: "folder")
            }
            Divider()
            ForEach(viewModel.themes) { theme in
                Button(action: { viewModel.selectTheme(theme.id) }) {
                    HStack {
                        Text(theme.displayName)
                        Spacer()
                        if theme.id == viewModel.activeThemeID {
                            Image(systemName: "checkmark")
                        }
                    }
                    .contentShape(Rectangle())
                }
            }
        } label: {
            Label(
                viewModel.activeThemeID == nil
                    ? "All Folders"
                    : (viewModel.themes.first { $0.id == viewModel.activeThemeID }?.displayName ?? "Theme"),
                systemImage: "paintpalette"
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: true, vertical: false)
    }


    /// The active theme and its actions, on one line to keep the popover
    /// short.
    private var themeRow: some View {
        HStack(spacing: 4) {
            themeSelector
            Spacer(minLength: 4)
            iconButton("chevron.left", label: "Previous theme", enabled: viewModel.isThemeActionEnabled, action: viewModel.themePrevious)
            iconButton("shuffle", label: "Shuffle theme", enabled: viewModel.isThemeActionEnabled, action: viewModel.themeShuffle)
            iconButton("chevron.right", label: "Next theme", enabled: viewModel.isThemeActionEnabled, action: viewModel.themeNext)
        }
    }


    private var shuffleControls: some View {
        HStack(spacing: 12) {
            iconButton("backward.fill", label: "Previous wallpaper", enabled: shuffleEnabled, action: viewModel.previous)
            iconButton("shuffle", label: "Shuffle wallpaper", enabled: shuffleEnabled, action: viewModel.shuffle)
            iconButton("forward.fill", label: "Next wallpaper", enabled: shuffleEnabled, action: viewModel.next)
        }
        .frame(maxWidth: .infinity)
    }

    private var shuffleEnabled: Bool {
        !viewModel.displayedImages.isEmpty && !viewModel.isBusy
    }


    private var gridView: some View {
        let images = viewModel.displayedImages
        // The grid is part of the one scrolling body, so the popover has a
        // single scroll area; the window height is capped instead (see
        // TrayPopoverWindowController.preferredMaximumHeight).
        return Group {
            if images.isEmpty {
                Text(viewModel.showsRecentOnly
                     ? "No recent wallpapers yet."
                     : "No wallpapers in this folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 100, maximum: 100), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(images, id: \.self) { url in
                        TrayWallpaperTile(
                            url: url,
                            isCurrent: url.path == viewModel.currentWallpaperPath,
                            select: { viewModel.selectWallpaper(url) }
                        )
                    }
                }
                .padding(4)
            }
        }
    }


    /// The rotation and All Spaces controls, on one line.
    private var footerControls: some View {
        HStack(spacing: 8) {
            Picker("Rotate", selection: intervalBinding) {
                ForEach(RotationInterval.allCases, id: \.self) { interval in
                    Text(interval.label).tag(interval)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.small)
            // The rotation cannot run while the appearance is matched.
            .disabled(viewModel.isRotationControlDisabled)
            .frame(width: 150)
            .help("Rotate wallpapers")

            Spacer(minLength: 4)

            Toggle("All Spaces", isOn: allSpacesBinding)
                .toggleStyle(.switch)
                .controlSize(.mini)
                // The toggle can always be turned off: a setting that was
                // stored on a newer macOS must be clearable here.
                .disabled(!AllSpacesSupport.isAvailable && !viewModel.allSpaces)
                .help(AllSpacesSupport.isAvailable
                      ? "Puts the wallpaper on every Space"
                      : "Needs macOS 14 or newer.")
        }
    }

    private var intervalBinding: Binding<RotationInterval> {
        Binding(
            get: { viewModel.intervalMinutes },
            set: { viewModel.setInterval($0) }
        )
    }


    private var allSpacesBinding: Binding<Bool> {
        Binding(
            get: { viewModel.allSpaces },
            set: { viewModel.setAllSpaces($0) }
        )
    }


    private func iconButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
    }
}


/// A preview tile with the name of the wallpaper under it.
private struct TrayWallpaperTile: View {
    let url: URL
    let isCurrent: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 3) {
                RepositoryThumbnail(imageURL: url)
                    .frame(width: 100, height: 100)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(alignment: .bottomTrailing) {
                        if isCurrent {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(Color.onAccent, Color.accentColor)
                                .padding(4)
                        }
                    }
                Text(url.deletingPathExtension().lastPathComponent)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: 100, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !isCurrent {
                // No busy disabling here: a tap while a rotation is busy
                // queues the pick instead, so the menu item stays available
                // exactly like the tile itself.
                Button("Set as Wallpaper", action: select)
            }
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            ShareLink(item: url) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
        }
        .draggable(url)
        .help(url.lastPathComponent)
        .accessibilityLabel(url.lastPathComponent)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isCurrent ? .isSelected : AccessibilityTraits())
    }
}


struct TrayPopoverView_Previews: PreviewProvider {
    static var previews: some View {
        // The preview must not touch the settings of the user: the manager
        // writes a settings file and can import the legacy file of the
        // Electron version. The preview uses a folder of its own.
        let previewDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WallpaperSelectorPreview", isDirectory: true)
        let settingsManager = SettingsManager(
            settingsDirectory: previewDirectory,
            migrateLegacySettings: false
        )
        let wallpaperProvider = WallpaperProvider()
        let themeProvider = ThemeProvider(settingsManager: settingsManager)

        let rotationService = RotationService(
            settingsManager: settingsManager,
            wallpaperProvider: wallpaperProvider,
            themeProvider: themeProvider
        )
        let appState = AppState(
            settingsManager: settingsManager,
            rotationService: rotationService,
            themeProvider: themeProvider
        )

        return TrayPopoverView()
            .environmentObject(TrayPopoverViewModel(appState: appState))
            .frame(width: 360)
    }
}
