import SwiftUI
import AppKit


// shortcut: the enabled state lives in the view model and is tested there, but no test can see whether this binding is negated, upgrade when a UI test harness exists
struct PickerWindow: View {
    @EnvironmentObject var settingsViewModel: SettingsViewModel
    @EnvironmentObject var appState: AppState

    @State private var showingRotationDialog = false
    @State private var showingAppearanceDialog = false
    @State private var showingFoldersDialog = false
    @State private var showingThemesDialog = false
    @State private var showingBrowseDialog = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(folderTitle)
                        .font(.title3)
                        .fontWeight(.medium)
                    if !settingsViewModel.folderPaths.isEmpty {
                        Text("\(imageCount) images")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                ThemeSelectorPopup()

                Toggle(isOn: $settingsViewModel.allSpaces) {
                    Label("All Spaces", systemImage: "rectangle.stack")
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                // The toggle can always be turned off: a setting that was
                // stored on a newer macOS must be clearable here.
                .disabled(!AllSpacesSupport.isAvailable && !settingsViewModel.allSpaces)
                .help(AllSpacesSupport.isAvailable
                      ? "Puts the wallpaper on every Space"
                      : "Needs macOS 14 or newer.")
                .onChange(of: settingsViewModel.allSpaces) { newValue in
                    settingsViewModel.setAllSpaces(newValue)
                }

                HStack(spacing: 4) {
                    Button(action: { appState.applyPreviousWallpaper() }) {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!settingsViewModel.hasFolders || appState.isRotationBusy)
                    .help("Previous wallpaper")
                    .accessibilityLabel("Previous wallpaper")

                    Button(action: { appState.shuffleWallpaper() }) {
                        Image(systemName: "shuffle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!settingsViewModel.hasFolders || appState.isRotationBusy)
                    .help("Shuffle wallpaper")
                    .accessibilityLabel("Shuffle wallpaper")

                    Button(action: { appState.applyNextWallpaper() }) {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!settingsViewModel.hasFolders || appState.isRotationBusy)
                    .help("Next wallpaper")
                    .accessibilityLabel("Next wallpaper")
                }

                Button(action: { showingRotationDialog = true }) {
                    Label("Rotation…", systemImage: "arrow.triangle.2.circlepath")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Rotation settings")
                .disabled(settingsViewModel.isRotationControlDisabled)

                Button(action: { showingAppearanceDialog = true }) {
                    Label("Appearance…", systemImage: "circle.lefthalf.filled")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Appearance settings")

                Button(action: { showingFoldersDialog = true }) {
                    Label("Folders…", systemImage: "folder")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Manage folders")

                Button(action: { showingThemesDialog = true }) {
                    Label("Themes…", systemImage: "paintpalette")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Manage themes")

                Button(action: { showingBrowseDialog = true }) {
                    Label("Browse online wallpapers", systemImage: "globe")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Browse online wallpapers")

                Button(action: {
                    NotificationCenter.default.post(name: .openSettingsWindow, object: nil)
                }) {
                    Label("Settings", systemImage: "gearshape")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Settings")
                .keyboardShortcut(",", modifiers: [.command])
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassBarBackground()
            .divider()

            if settingsViewModel.folderPaths.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "folder")
                        .font(.system(size: 40))
                        .foregroundColor(.secondary)
                    Text("Choose wallpaper folders")
                        .font(.title2)
                    Text("Add folders containing images to set as your wallpaper.")
                        .multilineTextAlignment(.center)
                        .foregroundColor(.secondary)
                    Button(action: { showingFoldersDialog = true }) {
                        Label("Choose Folders", systemImage: "plus.folder")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        if appState.currentThemeImages.isEmpty {
                            VStack(spacing: 16) {
                                Image(systemName: "photo")
                                    .font(.system(size: 40))
                                    .foregroundColor(.secondary)
                                Text("This theme has no images")
                                    .font(.title2)
                                Text("Add folders with supported image formats (.png, .jpg, .jpeg, .webp) to this theme.")
                                    .multilineTextAlignment(.center)
                                    .foregroundColor(.secondary)
                                Button(action: { showingThemesDialog = true }) {
                                    Label("Edit Theme", systemImage: "paintpalette")
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding()
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 16)], spacing: 16) {
                                ForEach(appState.currentThemeImages, id: \.self) { url in
                                    Button { appState.setWallpaper(url) } label: {
                                        RepositoryThumbnail(imageURL: url)
                                        .frame(width: 100, height: 100)
                                        .overlay(
                                            ZStack {
                                                if appState.isCurrentWallpaper(url.path) {
                                                    RoundedRectangle(cornerRadius: 4)
                                                        .stroke(Color.accentColor, lineWidth: 2)
                                                    VStack {
                                                        HStack {
                                                            Spacer()
                                                            Image(systemName: "checkmark.circle.fill")
                                                                .font(.title3)
                                                                .foregroundColor(Color.accentColor)
                                                                .glassBadgeBackground()
                                                                .padding(4)
                                                        }
                                                        Spacer()
                                                    }
                                                }
                                            }
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(appState.isRotationBusy)
                                        .accessibilityElement(children: .ignore)
                                        .accessibilityLabel(url.lastPathComponent)
                                        .accessibilityAddTraits(.isButton)
                                        .accessibilityAddTraits(
                                            appState.isCurrentWallpaper(url.path)
                                                ? .isSelected
                                                : AccessibilityTraits()
                                        )
                                        .accessibilityAction {
                                            appState.setWallpaper(url)
                                        }
                                }
                            }
                            .padding()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 920, minHeight: 640)
        .sheet(isPresented: $showingRotationDialog) {
            RotationDialog()
                .environmentObject(settingsViewModel)
                .environmentObject(appState)
                .frame(width: 360, height: 300)
        }
        .sheet(isPresented: $showingAppearanceDialog) {
            AppearanceSheet()
                .environmentObject(settingsViewModel)
                .environmentObject(appState)
        }
        .sheet(isPresented: $showingFoldersDialog) {
            FoldersDialog()
                .environmentObject(settingsViewModel)
                .frame(width: 400, height: 300)
        }
        .sheet(isPresented: $showingThemesDialog) {
            ThemesDialog()
                .environmentObject(settingsViewModel)
                .environmentObject(appState)
                .frame(width: 440, height: 400)
        }
        .sheet(isPresented: $showingBrowseDialog) {
            RemoteWallpaperBrowserSheet(
                appState: appState,
                service: settingsViewModel.wallpaperDownloadService
            )
        }
        .onAppear {
            // Files can be added or removed while the window is closed.
            appState.refreshImagesFromDisk()
        }
    }


    private var folderTitle: String {
        let folders = appState.effectiveFolders
        if folders.isEmpty {
            return "Wallpaper Selector"
        } else if folders.count == 1, let folder = folders.first {
            return (folder as NSString).lastPathComponent
        } else {
            return "\(folders.count) folders"
        }
    }

    private var imageCount: Int {
        appState.currentThemeImages.count
    }
}


struct ThemeSelectorPopup: View {
    @EnvironmentObject var settingsViewModel: SettingsViewModel
    @EnvironmentObject var appState: AppState

    var body: some View {
        Menu {
            Button(action: {
                appState.setActiveTheme(nil)
            }) {
                Label("All Folders", systemImage: "folder")
                    .foregroundColor(.primary)
            }
            .keyboardShortcut("0", modifiers: [.command])

            Divider()

            ForEach(settingsViewModel.themes) { theme in
                Button(action: {
                    appState.setActiveTheme(theme.id)
                }) {
                    HStack {
                        Text(theme.displayName)
                        Spacer()
                        if theme.id == settingsViewModel.activeThemeID {
                            Image(systemName: "checkmark")
                        }
                    }
                    .contentShape(Rectangle())
                }
            }
        } label: {
            Label(settingsViewModel.activeThemeID == nil ? "All Folders" : (settingsViewModel.themes.first { $0.id == settingsViewModel.activeThemeID }?.displayName ?? "Theme"), systemImage: "paintpalette")
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct RotationDialog: View {
    @EnvironmentObject var settingsViewModel: SettingsViewModel
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var intervalMinutes: RotationInterval = .off
    @State private var rotationAction: RotationAction = .shuffle

    var body: some View {
        VStack(spacing: 20) {
            Text("Automatic Rotation")
                .font(.headline)

            Text(settingsViewModel.matchSystemAppearance ?
                 "Paused while Match System Appearance is on (see Appearance…)." :
                 "Change the wallpaper on its own, on a schedule you choose.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                Text("Interval")
                    .font(.subheadline)
                    .foregroundColor(.secondary)

                Picker("Interval", selection: $intervalMinutes) {
                    ForEach(RotationInterval.allCases, id: \.self) { interval in
                        Text(interval.label).tag(interval)
                    }
                }
                .pickerStyle(.menu)
                .disabled(settingsViewModel.isRotationControlDisabled)

                Text("On Interval:")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .padding(.top, 4)

                Picker("Action", selection: $rotationAction) {
                    Group {
                        Text("Shuffle Wallpaper").tag(RotationAction.shuffle)
                        Text("Next Wallpaper").tag(RotationAction.next)
                        Text("Previous Wallpaper").tag(RotationAction.previous)
                    }
                    .divider()
                    Group {
                        Text("Shuffle Theme").tag(RotationAction.themeShuffle)
                        Text("Next Theme").tag(RotationAction.themeNext)
                        Text("Previous Theme").tag(RotationAction.themePrevious)
                    }
                    .disabled(settingsViewModel.themes.isEmpty)
                }
                .pickerStyle(.menu)
                .disabled(intervalMinutes == .off || settingsViewModel.isRotationControlDisabled)
            }
            .padding(.horizontal)

            HStack(spacing: 8) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.escape)

                Button(action: save) {
                    Text("OK")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .onAppear {
            intervalMinutes = settingsViewModel.intervalMinutes
            rotationAction = settingsViewModel.rotationAction
        }
    }

    private func save() {
        settingsViewModel.setInterval(intervalMinutes)
        settingsViewModel.setRotationAction(rotationAction)
        appState.updateRotationSettings()
        dismiss()
    }
}


extension Notification.Name {
    static let openSettingsWindow = Notification.Name("openSettingsWindow")
}

extension View {
    func divider() -> some View {
        self.background(
            Rectangle()
                .frame(height: 1)
                .foregroundColor(.secondary.opacity(0.2)),
            alignment: .bottom
        )
    }
}
