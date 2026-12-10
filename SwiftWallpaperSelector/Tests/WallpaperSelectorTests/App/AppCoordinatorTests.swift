import AppKit
import XCTest
@testable import WallpaperSelector

@MainActor
final class AppCoordinatorTests: XCTestCase {
    /// A newly recorded shortcut has to be registered right away. Reading the
    /// settings again while the change is being published would hand the
    /// manager the previous shortcuts.
    func testShortcutChangeReRegistersTheHotKeysWithTheNewShortcuts() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let hotKeyManager = RecordingHotKeyManager(settingsManager: settingsManager)
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: RecordingAllSpacesApplier(),
            hotKeyManager: hotKeyManager
        )
        defer { _ = coordinator }

        coordinator.appState.updateSettings { $0.shortcuts = Shortcuts(showMain: "cmd+1") }

        XCTAssertEqual(hotKeyManager.requestedShortcuts, [Shortcuts(showMain: "cmd+1")])
    }

    /// The app that owned the shortcut may have quit: the shortcut is taken
    /// back when the app becomes active, so the error disappears on its own.
    func testBecomingActiveReRegistersTheHotKeys() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let hotKeyManager = RecordingHotKeyManager(settingsManager: settingsManager)
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: RecordingAllSpacesApplier(),
            hotKeyManager: hotKeyManager
        )
        defer { _ = coordinator }
        let registrationsBefore = hotKeyManager.registrationCount

        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)

        XCTAssertEqual(hotKeyManager.registrationCount, registrationsBefore + 1)
    }

    /// A wallpaper that could not be applied while the appearance was
    /// matched has to reach the app state, so the menu bar shows it.
    func testAnAppearanceErrorReachesTheAppState() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: RecordingAllSpacesApplier()
        )
        defer { _ = coordinator }

        coordinator.appearanceMonitor.onError?("The wallpaper could not be applied.")

        XCTAssertEqual(
            coordinator.appState.lastWallpaperError,
            "The wallpaper could not be applied."
        )
    }

    /// A settings write that fails has to reach the menu bar, so the user
    /// sees it without opening the settings window.
    func testAFailedSettingsWriteReachesTheMenuBar() async throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: RecordingAllSpacesApplier()
        )
        defer { _ = coordinator }

        // The settings folder cannot be written to, so the next save fails.
        let directory = settingsManager.settingsDirectory
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o500],
            ofItemAtPath: directory.path
        )
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: directory.path
            )
        }

        coordinator.appState.updateSettings { $0.folderPaths = ["/never-written"] }
        await settingsManager.waitForPendingWrites()

        XCTAssertTrue(
            coordinator.rotationService.lastError?.contains("Could not save settings") == true,
            "The failed write has to be reported where the wallpaper errors are"
        )
    }

    /// A settings change that was made a moment before the quit has to reach
    /// the disk: the write runs on a queue, so it has to be flushed.
    func testTheQuitFlushesThePendingSettingsWrite() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: RecordingAllSpacesApplier()
        )
        defer { _ = coordinator }

        coordinator.appState.updateSettings { $0.folderPaths = ["/before-quit"] }

        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)

        let stored = try JSONDecoder().decode(
            WallpaperSettings.self,
            from: Data(contentsOf: settingsManager.settingsURL)
        )
        XCTAssertEqual(stored.folderPaths, ["/before-quit"])
    }

    /// A wallpaper the user picked by hand has to survive the wake-up of the
    /// app: the pin is enforced when the appearance changes, not every time
    /// the app becomes active.
    func testAManualPickSurvivesTheActivation() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let wallpaperProvider = MockWallpaperProvider()
        let directory = try makeWallpaperDirectory(in: context)
        let pin = try makeImage(named: "pin.jpg", in: directory)
        let pick = try makeImage(named: "pick.jpg", in: directory)
        // The pin of both appearances is the same, so the test does not
        // depend on the appearance of the machine that runs it.
        settingsManager.replace(WallpaperSettings(
            folderPaths: [directory.path],
            matchSystemAppearance: true,
            allFoldersLightWallpaper: pin.path,
            allFoldersDarkWallpaper: pin.path
        ))
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: RecordingAllSpacesApplier(),
            wallpaperProvider: wallpaperProvider
        )
        defer { _ = coordinator }

        // The pin is applied at startup.
        wallpaperProvider.reset()

        coordinator.appState.setWallpaper(pick)

        XCTAssertEqual(wallpaperProvider.appliedURLs, [pick])

        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)

        XCTAssertEqual(
            wallpaperProvider.appliedURLs,
            [pick],
            "The pin must not replace the wallpaper the user picked by hand"
        )
        XCTAssertEqual(settingsManager.settings.currentWallpaper, pick.path)
    }

    /// The pin is a standing instruction of the user: it is applied when the
    /// user changes it.
    func testChangingThePinAppliesTheNewPin() async throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let wallpaperProvider = MockWallpaperProvider()
        let directory = try makeWallpaperDirectory(in: context)
        let pin = try makeImage(named: "pin.jpg", in: directory)
        let newPin = try makeImage(named: "new-pin.jpg", in: directory)
        settingsManager.replace(WallpaperSettings(
            folderPaths: [directory.path],
            matchSystemAppearance: true,
            allFoldersLightWallpaper: pin.path,
            allFoldersDarkWallpaper: pin.path
        ))
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: RecordingAllSpacesApplier(),
            wallpaperProvider: wallpaperProvider
        )
        defer { _ = coordinator }
        wallpaperProvider.reset()
        let applied = expectation(description: "the new pin is applied")
        coordinator.appearanceMonitor.onAppearanceChanged = { path in
            if path == newPin.standardizedFileURL.path { applied.fulfill() }
        }

        coordinator.appState.updateSettings {
            $0.allFoldersLightWallpaper = newPin.path
            $0.allFoldersDarkWallpaper = newPin.path
        }
        await fulfillment(of: [applied], timeout: 2)

        XCTAssertEqual(wallpaperProvider.appliedURLs, [newPin.standardizedFileURL])
    }

    /// A theme that has nothing to do with the appearance pin must not
    /// re-apply the pin: that would overwrite a wallpaper the user picked by
    /// hand.
    func testAddingAnUnrelatedThemeDoesNotReapplyTheAppearancePin() async throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let wallpaperProvider = MockWallpaperProvider()
        let directory = try makeWallpaperDirectory(in: context)
        let pin = try makeImage(named: "pin.jpg", in: directory)
        let pick = try makeImage(named: "pick.jpg", in: directory)
        let appearanceTheme = Theme(
            id: "appearance",
            name: "Appearance",
            folderPaths: [directory.path],
            lightWallpaper: pin.path,
            darkWallpaper: pin.path
        )
        settingsManager.replace(WallpaperSettings(
            folderPaths: [directory.path],
            themes: [appearanceTheme],
            matchSystemAppearance: true,
            appearanceLightThemeID: appearanceTheme.id,
            appearanceDarkThemeID: appearanceTheme.id
        ))
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: RecordingAllSpacesApplier(),
            wallpaperProvider: wallpaperProvider
        )
        defer { _ = coordinator }

        // The pin is applied at startup; the user then picks another
        // wallpaper.
        coordinator.appState.setWallpaper(pick)
        XCTAssertEqual(wallpaperProvider.appliedURLs.last, pick)
        wallpaperProvider.reset()

        // The added theme is not the appearance theme, so the appearance
        // context did not change.
        coordinator.appState.updateSettings {
            $0.themes.append(Theme(id: "other", name: "Other", folderPaths: [directory.path]))
        }
        // A re-application is enqueued on the main actor right away; let the
        // queued work run instead of guessing a time.
        for _ in 0..<10 {
            await Task.yield()
        }

        XCTAssertTrue(
            wallpaperProvider.appliedURLs.isEmpty,
            "Adding an unrelated theme must not re-apply the pin"
        )
        XCTAssertEqual(settingsManager.settings.currentWallpaper, pick.path)
    }

    /// The wallpaper that is on the screen has to reach every Space as soon
    /// as the user turns the setting on. The user does not wait for the next
    /// rotation. The wallpaper on the screen wins over a stale setting.
    func testSwitchingAllSpacesOnUsesTheWallpaperOnTheScreen() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let applier = RecordingAllSpacesApplier()
        let directory = try makeWallpaperDirectory(in: context)
        let onScreen = try makeImage(named: "on-screen.jpg", in: directory)
        let stale = try makeImage(named: "stale.jpg", in: directory)
        settingsManager.replace(WallpaperSettings(
            folderPaths: [directory.path],
            currentWallpaper: stale.path
        ))
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: applier,
            desktopImageURL: { onScreen }
        )
        defer { _ = coordinator }

        coordinator.appState.updateSettings { $0.allSpaces = true }

        XCTAssertEqual(
            applier.appliedURLs,
            [onScreen],
            "The wallpaper on the screen is the one the user sees"
        )
    }

    /// A screen that reports no wallpaper falls back to the wallpaper of the
    /// settings.
    func testSwitchingAllSpacesOnFallsBackToTheWallpaperOfTheSettings() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let applier = RecordingAllSpacesApplier()
        let directory = try makeWallpaperDirectory(in: context)
        let wallpaper = try makeImage(named: "current.jpg", in: directory)
        settingsManager.replace(WallpaperSettings(
            folderPaths: [directory.path],
            currentWallpaper: wallpaper.path
        ))
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: applier,
            desktopImageURL: { nil }
        )
        defer { _ = coordinator }

        coordinator.appState.updateSettings { $0.allSpaces = true }

        XCTAssertEqual(applier.appliedURLs, [wallpaper])
    }

    /// The app stops patching when the user turns the setting off. Nothing is
    /// restored: the next wallpaper change ends the global state on its own.
    func testSwitchingAllSpacesOffPutsNoWallpaperOnEverySpace() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let applier = RecordingAllSpacesApplier()
        let directory = try makeWallpaperDirectory(in: context)
        let wallpaper = try makeImage(named: "current.jpg", in: directory)
        settingsManager.replace(WallpaperSettings(
            folderPaths: [directory.path],
            currentWallpaper: wallpaper.path,
            allSpaces: true
        ))
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: applier,
            desktopImageURL: { wallpaper }
        )
        defer { _ = coordinator }

        coordinator.appState.updateSettings { $0.allSpaces = false }

        XCTAssertTrue(applier.appliedURLs.isEmpty)
    }

    /// A wallpaper that could not be put on every Space has to reach the
    /// channel of the wallpaper errors, so the menu bar and the settings show
    /// it.
    func testAFailureOfTheAllSpacesApplyReachesTheWallpaperError() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let applier = RecordingAllSpacesApplier()
        applier.failureMessage = "The store is missing."
        let directory = try makeWallpaperDirectory(in: context)
        let wallpaper = try makeImage(named: "current.jpg", in: directory)
        settingsManager.replace(WallpaperSettings(
            folderPaths: [directory.path],
            currentWallpaper: wallpaper.path
        ))
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: applier,
            desktopImageURL: { wallpaper }
        )
        defer { _ = coordinator }

        coordinator.appState.updateSettings { $0.allSpaces = true }

        XCTAssertEqual(
            coordinator.appState.lastWallpaperError,
            "The wallpaper current.jpg could not be put on every Space. The store is missing."
        )
    }

    /// A pin writes the wallpaper of every Space at once, so the user does
    /// not have to wait for the next rotation.
    func testPinningASpaceWritesThePinsAndEverySpace() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let applier = RecordingAllSpacesApplier()
        let directory = try makeWallpaperDirectory(in: context)
        let wallpaper = try makeImage(named: "current.jpg", in: directory)
        let pin = try makeImage(named: "pin.jpg", in: directory)
        let space = "AAAAAAAA-0000-0000-0000-000000000001"
        settingsManager.replace(WallpaperSettings(
            folderPaths: [directory.path],
            currentWallpaper: wallpaper.path
        ))
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: applier,
            desktopImageURL: { wallpaper }
        )
        defer { _ = coordinator }

        coordinator.appState.updateSettings { $0.spacePins[space] = pin.path }

        XCTAssertEqual(applier.appliedURLs, [wallpaper])
        XCTAssertEqual(applier.appliedPins.last?[space]?.standardizedFileURL, pin.standardizedFileURL)
    }

    /// The last pin is removed: the global container is empty in the
    /// per-Space mode, so the app writes the old mode back before it stops.
    func testRemovingTheLastPinRestoresTheGlobalWallpaper() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let applier = RecordingAllSpacesApplier()
        let directory = try makeWallpaperDirectory(in: context)
        let wallpaper = try makeImage(named: "current.jpg", in: directory)
        let space = "AAAAAAAA-0000-0000-0000-000000000001"
        settingsManager.replace(WallpaperSettings(
            folderPaths: [directory.path],
            currentWallpaper: wallpaper.path,
            spacePins: [space: wallpaper.path]
        ))
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: applier,
            desktopImageURL: { wallpaper }
        )
        defer { _ = coordinator }

        coordinator.appState.updateSettings { $0.spacePins = [:] }

        XCTAssertEqual(applier.appliedURLs.last, wallpaper)
        XCTAssertEqual(applier.appliedPins.last, [:])
    }

    /// The wallpaper only reaches every Space while the setting is on. The
    /// setting is read when the wallpaper is applied, because the user can
    /// turn it off at any moment.
    func testTheWallpaperReachesEverySpaceOnlyWhileTheSettingIsOn() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let applier = RecordingAllSpacesApplier()
        let directory = try makeWallpaperDirectory(in: context)
        let wallpaper = try makeImage(named: "current.jpg", in: directory)
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: applier
        )
        defer { _ = coordinator }
        let provider = try XCTUnwrap(coordinator.wallpaperProvider as? WallpaperProvider)

        provider.applyToAllSpaces?(wallpaper)

        XCTAssertTrue(
            applier.appliedURLs.isEmpty,
            "The wallpaper must stay on the current Space while the setting is off"
        )

        coordinator.appState.updateSettings { $0.allSpaces = true }
        provider.applyToAllSpaces?(wallpaper)

        XCTAssertEqual(applier.appliedURLs, [wallpaper])
    }

    /// A test must never write the store of macOS and never kill the
    /// wallpaper agent of the user.
    func testTheCoordinatorNeverUsesTheStoreOfMacOS() throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let applier = RecordingAllSpacesApplier()
        let directory = try makeWallpaperDirectory(in: context)
        let wallpaper = try makeImage(named: "current.jpg", in: directory)
        settingsManager.replace(WallpaperSettings(
            folderPaths: [directory.path],
            currentWallpaper: wallpaper.path
        ))
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: applier
        )
        defer { _ = coordinator }

        XCTAssertNotEqual(
            applier.storeURL,
            WallpaperStore.defaultStoreURL,
            "The store of macOS must never be written by a test"
        )

        coordinator.appState.updateSettings { $0.allSpaces = true }

        XCTAssertEqual(
            applier.appliedURLs,
            [wallpaper],
            "The double of the test must do the work"
        )
    }

    /// The app is an accessory app without a key window, so the screen with
    /// the key can be missing. The other screens still report their
    /// wallpaper, so the wallpaper on the screen is found anyway. No screen
    /// reports one: there is no wallpaper.
    func testTheWallpaperOfAnyScreenIsFound() throws {
        let wallpaper = URL(fileURLWithPath: "/Users/Zeb/Pictures/Wallpapers/on-screen.jpg")

        let url = AppCoordinator.currentDesktopImageURL(screens: [
            FakeDesktopScreen(wallpaper: nil),
            FakeDesktopScreen(wallpaper: wallpaper),
        ])
        XCTAssertEqual(url, wallpaper, "The wallpaper of a screen has to be found")

        XCTAssertNil(
            AppCoordinator.currentDesktopImageURL(screens: [FakeDesktopScreen(wallpaper: nil)]),
            "No screen reports a wallpaper"
        )
    }

    /// The coordinator only reacts to the appearance through its monitor: the
    /// monitor of the test listens to a name that nothing posts, so the real
    /// notification of macOS must not reach the coordinator.
    func testTheRealAppearanceNotificationDoesNotReachTheCoordinator() async throws {
        let context = try TestSettingsContext()
        let settingsManager = context.makeSettingsManager()
        let coordinator = makeCoordinator(
            settingsManager: settingsManager,
            applier: RecordingAllSpacesApplier()
        )
        defer { _ = coordinator }
        let reported = expectation(description: "the test-scoped notification was delivered")
        var reportCount = 0
        coordinator.appearanceMonitor.onSystemAppearanceChanged = {
            reportCount += 1
            reported.fulfill()
        }

        // The test-scoped notification is the control: it is posted after the
        // real one, so its arrival proves that the real one was delivered
        // first and did not reach the coordinator.
        let center = DistributedNotificationCenter.default()
        center.post(name: AppearanceMonitor.appearanceNotificationName, object: nil)
        NotificationCenter.default.post(name: TestNotifications.appearanceChanged, object: nil)
        await fulfillment(of: [reported], timeout: 10)

        XCTAssertEqual(reportCount, 1, "Only the test-scoped notification may reach the coordinator")
    }

    /// The coordinator of a test.
    ///
    /// The applier is always the double: the real one writes the store of
    /// macOS and restarts the wallpaper agent. The wallpaper on the screen
    /// is the one the test says, so the test does not depend on the
    /// wallpaper of the Mac that runs it.
    private func makeCoordinator(
        settingsManager: SettingsManager,
        applier: RecordingAllSpacesApplier,
        hotKeyManager: HotKeyManager? = nil,
        wallpaperProvider: WallpaperSetting? = nil,
        desktopImageURL: @escaping @MainActor () -> URL? = { nil }
    ) -> AppCoordinator {
        AppCoordinator(
            settingsManager: settingsManager,
            injectedHotKeyManager: hotKeyManager ?? RecordingHotKeyManager(settingsManager: settingsManager),
            injectedWallpaperProvider: wallpaperProvider,
            allSpacesApplier: applier,
            injectedDesktopImageURL: desktopImageURL,
            notificationName: TestNotifications.appearanceChanged,
            startsMenuBar: false
        )
    }

    private func makeWallpaperDirectory(in context: TestSettingsContext) throws -> URL {
        let directory = context.directory(named: "wallpapers")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeImage(named name: String, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data("image".utf8).write(to: url)
        return url
    }
}

/// Records the wallpapers the coordinator wants on every Space.
///
/// The real applier writes the store of macOS and restarts the wallpaper
/// agent, so a test uses this double instead of it.
@MainActor
final class RecordingAllSpacesApplier: AllSpacesApplier {
    private(set) var appliedURLs: [URL] = []
    private(set) var appliedPins: [[String: URL]] = []
    private(set) var appliedSpaceIDs: [[String]] = []
    /// The reason the applier reports instead of a success.
    var failureMessage: String?

    init() {
        // The store and the backup point at a folder that does not exist, so
        // the store of macOS is never touched and no agent is ever killed.
        let unused = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("RecordingAllSpacesApplier-\(UUID().uuidString)", isDirectory: true)
        super.init(
            storeURL: unused,
            backupURL: unused,
            agent: WallpaperAgent(
                restart: {},
                identifiers: { [] },
                restartTimeout: 1,
                settleTime: 0.01
            )
        )
    }

    override func apply(_ imageURL: URL, pins: [String: URL], spaceIDs: [String]) {
        appliedURLs.append(imageURL)
        appliedPins.append(pins)
        appliedSpaceIDs.append(spaceIDs)
        if let failureMessage {
            onResult?(.failure(AllSpacesApplyFailure(imagePath: imageURL.path, reason: failureMessage)))
        } else {
            onResult?(.success(()))
        }
    }
}

/// A screen of a Mac that reports a wallpaper.
///
/// The screens of macOS cannot be built in a test.
@MainActor
final class FakeDesktopScreen: DesktopScreenProviding {
    var desktopImageURL: URL?

    init(wallpaper: URL?) {
        self.desktopImageURL = wallpaper
    }
}

/// Records the shortcuts the coordinator asks for without registering a real
/// global hot key.
@MainActor
final class RecordingHotKeyManager: HotKeyManager {
    private(set) var requestedShortcuts: [Shortcuts] = []
    private(set) var registrationCount = 0

    override func register() {
        registrationCount += 1
    }

    override func updateShortcuts(_ shortcuts: Shortcuts) {
        requestedShortcuts.append(shortcuts)
    }
}
