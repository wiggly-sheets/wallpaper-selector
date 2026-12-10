import Combine
import XCTest
@testable import WallpaperSelector

/// Holds the wallhaven answer of the fake loader back until the test
/// releases it, so a load can be overtaken by a newer one.
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<(Data, URLResponse), Error>] = []

    var pendingCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return continuations.count
    }

    func wait() async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            continuations.append(continuation)
            lock.unlock()
        }
    }

    func release(with result: (Data, URLResponse)) {
        lock.lock()
        let pending = continuations
        continuations = []
        lock.unlock()
        pending.forEach { $0.resume(returning: result) }
    }
}

/// Lets a test flip the bing answer from success to failure.
private final class ModeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var failing = false

    var isFailingBing: Bool {
        lock.lock()
        defer { lock.unlock() }
        return failing
    }

    func failBing() {
        lock.lock()
        failing = true
        lock.unlock()
    }
}

private func bingData() -> Data {
    Data("{\"images\":[{\"startdate\":\"20260101\",\"urlbase\":\"/th?id=OHR.Alpha\"}]}".utf8)
}

private func httpResponse(_ url: URL) -> URLResponse {
    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
}

@MainActor
final class RemoteWallpapersViewModelTests: XCTestCase {
    var settingsContext: TestSettingsContext!
    var settingsManager: SettingsManager!
    var appState: AppState!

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
        appState.updateSettings { $0.wallpaperSources = [.wallhaven, .bingDaily] }
    }

    override func tearDownWithError() throws {
        appState = nil
        settingsManager = nil
        settingsContext = nil
        try super.tearDownWithError()
    }

    private func waitForWallpapers(
        _ viewModel: RemoteWallpapersViewModel,
        where matches: @escaping ([RemoteWallpaper]) -> Bool
    ) async -> [RemoteWallpaper]? {
        let loaded = expectation(description: "the wallpapers are loaded")
        var result: [RemoteWallpaper]?
        let subscription = viewModel.$remoteWallpapers.first(where: matches).sink { wallpapers in
            result = wallpapers
            loaded.fulfill()
        }
        defer { subscription.cancel() }
        await fulfillment(of: [loaded], timeout: 10)
        return result
    }

    /// Switching the source starts a new load. The completion of the load
    /// that was overtaken must not replace the list or clear the loading
    /// state of the newer load.
    func testAStaleLoadCompletionIsDroppedAfterASourceChange() async throws {
        let gate = Gate()
        let service = WallpaperDownloadService(load: { request in
            let url = request.url!
            if url.host == "wallhaven.cc" {
                return try await gate.wait()
            }
            return (bingData(), httpResponse(url))
        })
        let viewModel = RemoteWallpapersViewModel(appState: appState, service: service)
        XCTAssertEqual(viewModel.remoteBrowserSource, .wallhaven)

        viewModel.loadRemoteWallpapers()
        XCTAssertTrue(viewModel.isLoadingRemoteWallpapers)
        for _ in 0..<1000 where gate.pendingCount == 0 {
            await Task.yield()
        }
        XCTAssertEqual(gate.pendingCount, 1)

        viewModel.remoteBrowserSource = .bingDaily
        viewModel.loadRemoteWallpapers()

        let loaded = await waitForWallpapers(viewModel) { !$0.isEmpty }
        XCTAssertEqual(loaded?.map(\.fileName), ["bing-20260101.jpg"])
        XCTAssertFalse(viewModel.isLoadingRemoteWallpapers)

        let wallhavenJSON = "{\"data\":[{\"id\":\"abc123\",\"path\":\"https://example.com/abc.jpg\"," 
            + "\"file_type\":\"image/jpeg\",\"thumbs\":{\"large\":\"https://example.com/thumb.jpg\"}}]}"
        let wallhavenData = Data(wallhavenJSON.utf8)
        gate.release(with: (wallhavenData, httpResponse(URL(string: "https://wallhaven.cc/api/v1/search")!)))
        // Let the stale completion run. It must be dropped by the generation.
        for _ in 0..<100 {
            await Task.yield()
        }

        XCTAssertEqual(viewModel.remoteWallpapers.map(\.fileName), ["bing-20260101.jpg"])
        XCTAssertNil(viewModel.remoteWallpaperError)
        XCTAssertFalse(viewModel.isLoadingRemoteWallpapers)
    }

    /// A failed refresh of the shown source keeps its list: only a source
    /// change clears the list.
    func testAFailedRefreshKeepsTheShownList() async throws {
        let mode = ModeBox()
        let service = WallpaperDownloadService(load: { request in
            let url = request.url!
            if mode.isFailingBing {
                throw NSError(
                    domain: "wallpaper-selector-tests",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "bing is down"]
                )
            }
            return (bingData(), httpResponse(url))
        })
        let viewModel = RemoteWallpapersViewModel(appState: appState, service: service)

        viewModel.remoteBrowserSource = .bingDaily
        viewModel.loadRemoteWallpapers()
        let loaded = await waitForWallpapers(viewModel) { !$0.isEmpty }
        XCTAssertEqual(loaded?.map(\.fileName), ["bing-20260101.jpg"])

        mode.failBing()
        viewModel.loadRemoteWallpapers()
        let failed = expectation(description: "the refresh failure is shown")
        let subscription = viewModel.$remoteWallpaperError
            .first(where: { $0 != nil })
            .sink { _ in failed.fulfill() }
        defer { subscription.cancel() }
        await fulfillment(of: [failed], timeout: 10)

        XCTAssertEqual(viewModel.remoteWallpapers.map(\.fileName), ["bing-20260101.jpg"])
        XCTAssertTrue(viewModel.remoteWallpaperError?.contains("Bing Daily") == true)
        XCTAssertFalse(viewModel.isLoadingRemoteWallpapers)
    }
}
