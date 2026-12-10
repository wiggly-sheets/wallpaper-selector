import AppKit
import Combine
import Foundation

/// A screen of the Mac that can report the wallpaper it shows.
///
/// The protocol is the seam a test uses: the screens of macOS cannot be
/// built in a test.
@MainActor
protocol DesktopScreenProviding: AnyObject {
    /// The wallpaper of the screen.
    var desktopImageURL: URL? { get }
}

extension NSScreen: DesktopScreenProviding {
    var desktopImageURL: URL? {
        NSWorkspace.shared.desktopImageURL(for: self)
    }
}

@MainActor
final class AppCoordinator: ObservableObject {
    let settingsManager: SettingsManager
    let wallpaperProvider: WallpaperSetting
    let themeProvider: ThemeProvider
    let rotationService: RotationService
    let appearanceMonitor: AppearanceMonitor
    let hotKeyManager: HotKeyManager
    let launchAtLoginManager: LaunchAtLoginManager
    let appState: AppState
    let settingsViewModel: SettingsViewModel
    /// The one download service of the app: the settings window, the browser
    /// sheets and the daily download all download through this instance.
    let wallpaperDownloadService: WallpaperDownloadService

    private let allSpacesApplier: AllSpacesApplier
    private let desktopImageURL: @MainActor () -> URL?
    private var cancellables = Set<AnyCancellable>()
    private var previousSettings: WallpaperSettings
    private var menuBarHostingController: MenuBarHostingViewController?
    /// The Spaces that were on the Mac the last time the plan was written.
    private var knownSpaceIDs: Set<String>
    private var spaceCheckTimer: Timer?
    private var dailyDownloadService: DailyDownloadService?

    convenience init() {
        self.init(
            settingsManager: SettingsManager(),
            injectedHotKeyManager: nil,
            injectedWallpaperProvider: nil,
            allSpacesApplier: AllSpacesApplier(
                storeURL: WallpaperStore.defaultStoreURL,
                agent: .live
            ),
            injectedDesktopImageURL: { AppCoordinator.currentDesktopImageURL() },
            startsMenuBar: true
        )
    }

    init(
        settingsManager: SettingsManager,
        injectedHotKeyManager: HotKeyManager?,
        injectedWallpaperProvider: WallpaperSetting? = nil,
        allSpacesApplier: AllSpacesApplier,
        injectedDesktopImageURL: @escaping @MainActor () -> URL? = { AppCoordinator.currentDesktopImageURL() },
        notificationName: Notification.Name = AppearanceMonitor.appearanceNotificationName,
        startsMenuBar: Bool
    ) {
        let applier = allSpacesApplier
        let wallpaperProvider = injectedWallpaperProvider ?? WallpaperProvider(
            applyToAllSpaces: { url in
                // The feature does not exist before macOS 14. A setting that
                // was stored on a newer macOS must never touch the store of
                // an older system.
                guard AllSpacesSupport.isAvailable else { return }
                // The user can turn the setting off at any moment, so it is
                // read when the wallpaper is applied and not when the app
                // starts.
                let settings = settingsManager.settings
                if settings.allSpaces {
                    applier.apply(url)
                    return
                }
                // Without a pin the app leaves the other Spaces alone.
                guard !settings.spacePins.isEmpty else { return }
                applier.apply(
                    url,
                    pins: Self.pinnedWallpapers(settings.spacePins),
                    spaceIDs: SpaceInventory.spaces().map(\.id)
                )
            }
        )
        let themeProvider = ThemeProvider(settingsManager: settingsManager)
        let rotationService = RotationService(
            settingsManager: settingsManager,
            wallpaperProvider: wallpaperProvider,
            themeProvider: themeProvider
        )
        let appearanceMonitor = AppearanceMonitor(
            settingsManager: settingsManager,
            wallpaperProvider: wallpaperProvider,
            themeProvider: themeProvider,
            notificationName: notificationName
        )
        let launchAtLoginManager = LaunchAtLoginManager()
        let appState = AppState(
            settingsManager: settingsManager,
            rotationService: rotationService,
            themeProvider: themeProvider
        )

        self.settingsManager = settingsManager
        self.wallpaperProvider = wallpaperProvider
        self.themeProvider = themeProvider
        self.rotationService = rotationService
        self.appearanceMonitor = appearanceMonitor
        hotKeyManager = injectedHotKeyManager ?? HotKeyManager(settingsManager: settingsManager)
        self.launchAtLoginManager = launchAtLoginManager
        self.appState = appState
        let wallpaperDownloadService = WallpaperDownloadService()
        self.wallpaperDownloadService = wallpaperDownloadService
        settingsViewModel = SettingsViewModel(
            appState: appState,
            launchAtLoginManager: launchAtLoginManager,
            wallpaperDownloadService: wallpaperDownloadService
        )
        self.allSpacesApplier = applier
        self.desktopImageURL = injectedDesktopImageURL
        previousSettings = settingsManager.settings
        knownSpaceIDs = Set(SpaceInventory.spaces().map(\.id))

        appState.settingsPublisher
            .dropFirst()
            .sink { [weak self] settings in self?.handleSettingsChange(settings) }
            .store(in: &cancellables)

        // The system can change the appearance without a settings change: the
        // effective folders and the shown images have to follow it.
        appearanceMonitor.onSystemAppearanceChanged = { [weak self] in
            self?.appState.refreshDerivedState()
        }

        // A wallpaper that could not be applied is reported through the same
        // channel as a failed rotation, so it shows up in the menu bar and in
        // the settings.
        appearanceMonitor.onError = { [weak self] message in
            self?.rotationService.reportWallpaperError(message)
        }

        // A wallpaper that could not be put on every Space is reported
        // through the same channel, so the menu bar and the settings show it
        // too.
        allSpacesApplier.onResult = { [weak self] result in
            guard case .failure(let failure) = result else { return }
            self?.rotationService.reportWallpaperError(failure.errorDescription ?? "")
        }

        if startsMenuBar {
            startMenuBar()
        }
        hotKeyManager.onHotKeyPressed = { [weak self] identifier in
            self?.menuBarHostingController?.handleHotKey(identifier)
        }
        hotKeyManager.onRegistrationError = { [weak self] message in
            self?.settingsViewModel.setHotKeyErrorMessage(message)
        }
        hotKeyManager.register()
        rotationService.updateSettings()
        appearanceMonitor.applyAppearanceWallpaperIfNeeded()
        updateSpaceMonitoring()
        // A Space that macOS created while the app was closed has no record
        // yet. The plan writes one, so the Space does not show the wallpaper
        // of a Space that is gone.
        if !previousSettings.allSpaces && !previousSettings.spacePins.isEmpty {
            Task { @MainActor [weak self] in self?.applySpaceWallpapers() }
        }

        // The automatic download is off by default. The service reads the
        // setting on every tick, so switching it on needs no extra wiring.
        let dailyService = DailyDownloadService(
            settingsManager: settingsManager,
            reportError: { [weak self] message in
                self?.rotationService.reportWallpaperError(message)
            },
            onSaved: { appState.refreshImagesFromDisk() },
            service: wallpaperDownloadService
        )
        dailyDownloadService = dailyService
        dailyService.start()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDidBecomeActive),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWillTerminate),
            name: NSApplication.willTerminateNotification,
            object: nil
        )
    }

    deinit {
        spaceCheckTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    private func handleSettingsChange(_ current: WallpaperSettings) {
        let previous = previousSettings
        previousSettings = current

        rotationService.updateSettings()
        if previous.shortcuts != current.shortcuts {
            hotKeyManager.updateShortcuts(current.shortcuts)
        }

        if previous.allSpaces != current.allSpaces {
            if current.allSpaces {
                applyCurrentWallpaperToAllSpaces()
            } else if !current.spacePins.isEmpty {
                // The pins were dormant while the global wallpaper won. They
                // apply again now.
                applySpaceWallpapers()
            }
            // The app only stops patching when the setting is switched off.
            // Nothing is restored: the next wallpaper change writes a
            // per-Space entry through `setDesktopImageURL`, which ends the
            // global state on its own.
        }

        if previous.spacePins != current.spacePins {
            knownSpaceIDs = Set(SpaceInventory.spaces().map(\.id))
            // An empty plan is written too when the last pin is removed: the
            // global container is idle then, and every Space would keep the
            // wallpaper of the plan that is gone.
            applySpaceWallpapers()
        }
        updateSpaceMonitoring()

        // Only the effective appearance context re-applies the pin: renaming
        // or adding a theme that is not the appearance theme must not
        // overwrite a wallpaper the user picked by hand.
        let appearanceContextChanged = appearanceContext(of: previous)
            != appearanceContext(of: current)

        if current.matchSystemAppearance && appearanceContextChanged {
            // The wallpaper application writes the settings again. Running it
            // inside the publish cascade would nest a second publish.
            Task { @MainActor [weak self] in
                self?.appearanceMonitor.applyAppearanceWallpaperIfNeeded()
            }
        }
    }

    /// The part of the settings that decides which wallpaper applies for the
    /// system appearance.
    ///
    /// Only the effective appearance matters: the monitor applies the pin of
    /// the appearance the system has now, so editing the other appearance's
    /// pin must not re-apply anything. The pin is read the way the monitor
    /// reads it: from the appearance theme, or from the pins of all folders
    /// when no such theme exists. A theme without a pin of its own does not
    /// fall back to the all-folders pin.
    private struct AppearanceContext: Equatable {
        let matchSystemAppearance: Bool
        let themeID: String?
        let pin: String?
        /// The folder scope of the appearance theme. When it has no pin, its
        /// folders choose the fallback wallpaper, so a change re-applies it.
        let folders: [String]
    }

    private func appearanceContext(of settings: WallpaperSettings) -> AppearanceContext {
        let isDark = SystemAppearanceProvider().isDarkAppearance
        let themeID = settings.matchSystemAppearance
            ? (isDark ? settings.appearanceDarkThemeID : settings.appearanceLightThemeID)
            : nil
        let theme = themeID.flatMap { id in settings.themes.first { $0.id == id } }
        let pin = theme.map { isDark ? $0.darkWallpaper : $0.lightWallpaper }
            ?? (isDark ? settings.allFoldersDarkWallpaper : settings.allFoldersLightWallpaper)
        // A theme without folders of its own uses the global list, the same
        // scope the appearance monitor reads the fallback wallpaper from.
        let all = settings.folderPaths
        let scope = theme?.folderPaths.filter { all.contains($0) } ?? []
        return AppearanceContext(
            matchSystemAppearance: settings.matchSystemAppearance,
            themeID: themeID,
            pin: pin,
            folders: scope.isEmpty ? all : scope
        )
    }

    /// Puts the wallpaper that is on the screen on every Space.
    ///
    /// The wallpaper on the screen is the one the user sees, also when it
    /// was changed in the System Settings and not through the app. The
    /// wallpaper of the settings is the fallback, for a screen that reports
    /// no wallpaper at all.
    ///
    /// The wallpaper is put on every Space right away, so the user does not
    /// have to wait for the next rotation. A wallpaper that is gone is left
    /// alone: the next rotation picks a new one.
    private func applyCurrentWallpaperToAllSpaces() {
        guard let url = wallpaperOnScreen() else { return }
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        allSpacesApplier.apply(url)
    }

    /// Writes the wallpaper of every Space: the pins, and the current
    /// wallpaper for a Space without one.
    private func applySpaceWallpapers() {
        guard let url = wallpaperOnScreen() else { return }
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let settings = settingsManager.settings
        guard !settings.allSpaces, !settings.spacePins.isEmpty else {
            // No pin is left: a store in the per-Space mode would keep an
            // idle global container, so it is written back.
            allSpacesApplier.apply(url)
            return
        }
        allSpacesApplier.apply(
            url,
            pins: Self.pinnedWallpapers(settings.spacePins),
            spaceIDs: SpaceInventory.spaces().map(\.id)
        )
    }

    private static func pinnedWallpapers(_ pins: [String: String]) -> [String: URL] {
        Dictionary(uniqueKeysWithValues: pins.map { id, path in
            (id, URL(fileURLWithPath: path))
        })
    }

    /// Watches for a Space that macOS created after the plan was written.
    ///
    /// macOS creates the record of a Space only when its wallpaper is set, so
    /// a Space that appears with `.spacePins` set gets no wallpaper at all.
    /// The list is polled while a pin exists; there is no notification for a
    /// new Space.
    private func updateSpaceMonitoring() {
        let wanted = !settingsManager.settings.allSpaces
            && !settingsManager.settings.spacePins.isEmpty
        if wanted, spaceCheckTimer == nil {
            spaceCheckTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkForNewSpaces() }
            }
        } else if !wanted {
            spaceCheckTimer?.invalidate()
            spaceCheckTimer = nil
        }
    }

    private func checkForNewSpaces() {
        let ids = Set(SpaceInventory.spaces().map(\.id))
        let added = ids.subtracting(knownSpaceIDs)
        knownSpaceIDs = ids
        guard !added.isEmpty else { return }
        applySpaceWallpapers()
    }

    /// The wallpaper that is on the screen.
    private func wallpaperOnScreen() -> URL? {
        if let onScreen = desktopImageURL() { return onScreen }
        guard let path = settingsManager.settings.currentWallpaper else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// The wallpaper of the screen of the Mac.
    ///
    /// The app is an accessory app without a key window, so the screen with
    /// the key can be missing: the user turns All Spaces on from the menu
    /// bar while no window has the key. Every screen is asked in turn, so
    /// the wallpaper of a screen that shows one is found.
    ///
    /// The screens are a parameter, so a test can ask for the wallpaper
    /// without a Mac in front of it.
    @MainActor
    static func currentDesktopImageURL(
        screens: [DesktopScreenProviding] = NSScreen.screens.map { $0 as DesktopScreenProviding }
    ) -> URL? {
        for screen in screens {
            if let url = screen.desktopImageURL { return url }
        }
        return nil
    }

    private func startMenuBar() {
        let controller = MenuBarHostingViewController(
            appState: appState,
            settingsViewModel: settingsViewModel
        )
        menuBarHostingController = controller
        _ = controller.view
    }

    @objc private func handleDidBecomeActive() {
        // The wallpaper of the appearance is not applied here: the pin is
        // enforced when the appearance changes and when the user changes the
        // pin, the theme or the matching. A wallpaper the user picked by hand
        // has to survive the wake-up of the app.
        // The app that owned the shortcut may have quit: registering again
        // takes the shortcut back. A successful registration reports no error,
        // so the error item disappears on its own.
        hotKeyManager.register()
        // A new Space is often created from Mission Control and then entered,
        // so the activation is a good moment to look without waiting for the
        // timer.
        if spaceCheckTimer != nil {
            checkForNewSpaces()
        }
    }

    /// The settings are written on a queue, so a change that was made a
    /// moment before the quit has to be flushed before the app goes away.
    @objc private func handleWillTerminate() {
        settingsManager.flushPendingWrites()
    }
}
