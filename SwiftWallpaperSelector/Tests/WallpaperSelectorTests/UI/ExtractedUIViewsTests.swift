import XCTest
import SwiftUI
import AppKit
@testable import WallpaperSelector

@MainActor
final class ExtractedUIViewsTests: XCTestCase {
    var settingsContext: TestSettingsContext!
    var settingsManager: SettingsManager!
    var appState: AppState!
    var settingsViewModel: SettingsViewModel!

    override func setUpWithError() throws {
        try super.setUpWithError()
        settingsContext = try TestSettingsContext()
        settingsManager = settingsContext.makeSettingsManager()
        settingsManager.replace(WallpaperSettings())
        let themeProvider = ThemeProvider(settingsManager: settingsManager)
        appState = AppState(
            settingsManager: settingsManager,
            rotationService: RotationService(
                settingsManager: settingsManager,
                wallpaperProvider: MockWallpaperProvider(),
                themeProvider: themeProvider,
                wallpaperLibrary: WallpaperLibrary()
            ),
            themeProvider: themeProvider,
            wallpaperLibrary: WallpaperLibrary()
        )
        settingsViewModel = SettingsViewModel(appState: appState)
    }

    override func tearDownWithError() throws {
        settingsViewModel = nil
        appState = nil
        settingsManager = nil
        settingsContext = nil
        try super.tearDownWithError()
    }

    private func hostedView(_ view: AnyView, width: CGFloat, height: CGFloat) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        host.layoutSubtreeIfNeeded()
        return host
    }

    func testErrorRowHostsItsMessage() {
        let host = hostedView(AnyView(ErrorRow(message: "Something broke")), width: 300, height: 40)
        XCTAssertFalse(host.subviews.isEmpty, "ErrorRow has to render content")
        XCTAssertGreaterThan(host.fittingSize.height, 0, "ErrorRow has to take up height for its message")
    }

    func testSourcesSettingsPaneHostsInsideAForm() {
        let host = hostedView(AnyView(Form {
            SourcesSettingsPane(showingRemoteBrowser: .constant(false))
        }.environmentObject(settingsViewModel)), width: 520, height: 560)
        XCTAssertFalse(host.subviews.isEmpty, "The sources pane has to have content")
    }

    /// Hosting a buffered dialog must not write its defaults back: only
    /// Save applies the buffered values.
    func testRotationDialogDoesNotSaveOnAppear() {
        settingsViewModel.setInterval(.daily)
        settingsViewModel.setRotationAction(.next)
        _ = hostedView(AnyView(RotationDialog()
            .environmentObject(settingsViewModel)
            .environmentObject(appState)), width: 360, height: 300)
        XCTAssertEqual(settingsViewModel.intervalMinutes, .daily)
        XCTAssertEqual(settingsViewModel.rotationAction, .next)
    }

    func testAppearanceDialogDoesNotSaveMatchOnAppear() {
        settingsViewModel.setMatchSystemAppearance(true)
        _ = hostedView(AnyView(AppearanceDialog()
            .environmentObject(settingsViewModel)
            .environmentObject(appState)), width: 420, height: 400)
        XCTAssertTrue(settingsViewModel.matchSystemAppearance)
    }

    /// Exercises the single-folder title branch of the picker header.
    func testPickerWindowHostsWithOneFolder() throws {
        let folder = settingsContext.rootDirectory.appendingPathComponent("OnlyFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        settingsViewModel.addFolder(folder.path)
        let host = hostedView(AnyView(PickerWindow()
            .environmentObject(settingsViewModel)
            .environmentObject(appState)), width: 920, height: 640)
        XCTAssertFalse(host.subviews.isEmpty, "The picker has to render with one folder")
    }
}
