import Combine
import Foundation

/// The session state of one remote-wallpaper browser sheet.
///
/// The sheet owns an instance of this view model, so the list, the loading
/// state and the source the user picked there never leak into the app-wide
/// settings view model. The download service is shared with the settings
/// window and the daily download; only this session is sheet-scoped.
@MainActor
final class RemoteWallpapersViewModel: ObservableObject {
    /// The wallpapers the selected source offers right now.
    @Published private(set) var remoteWallpapers: [RemoteWallpaper] = []
    /// The source the picker shows. The browser loads it on change.
    @Published var remoteBrowserSource: WallpaperSource = .wallhaven
    @Published private(set) var isLoadingRemoteWallpapers = false
    /// The file name whose download is running, so its tile can spin.
    @Published private(set) var applyingRemoteWallpaper: String? = nil
    @Published private(set) var remoteWallpaperError: String? = nil
    /// The sources the user checked in the settings.
    @Published private(set) var wallpaperSources: [WallpaperSource] = []

    private let appState: AppState
    private let service: WallpaperDownloadService
    private var loadTask: Task<Void, Never>?
    /// Counts the loads. A completion whose count is no longer current
    /// belongs to a source the user has already left behind.
    private var loadGeneration: UInt = 0
    /// The source the shown list belongs to. A load for another source
    /// clears the list first, so tiles of the old source never pose as
    /// wallpapers of the new one.
    private var loadedSource: WallpaperSource?
    private var cancellables = Set<AnyCancellable>()

    private static let wallpapersPerSource = 8

    init(
        appState: AppState,
        service: WallpaperDownloadService = WallpaperDownloadService()
    ) {
        self.appState = appState
        self.service = service
        wallpaperSources = appState.settings.wallpaperSources
        if !wallpaperSources.contains(remoteBrowserSource) {
            remoteBrowserSource = wallpaperSources.first ?? remoteBrowserSource
        }

        appState.settingsPublisher
            .sink { [weak self] settings in self?.syncSources(settings.wallpaperSources) }
            .store(in: &cancellables)
    }

    deinit {
        loadTask?.cancel()
    }

    /// The folder a download writes into. It joins the rotation through
    /// `AppState.adoptDownloadFolder(_:)` like any folder the user adds.
    var wallpapersDownloadFolder: URL {
        WallpaperDownloadFolder.url
    }

    /// Loads the wallpapers the selected source offers right now.
    ///
    /// A load for a new source replaces a running one: the stale completion
    /// is dropped by the generation check and must not clear the loading
    /// state of the newer load. A failed load keeps the shown list; only a
    /// source change clears it.
    func loadRemoteWallpapers() {
        guard wallpaperSources.contains(remoteBrowserSource) else {
            loadTask?.cancel()
            loadTask = nil
            loadGeneration &+= 1
            isLoadingRemoteWallpapers = false
            remoteWallpapers = []
            loadedSource = nil
            remoteWallpaperError = "Check at least one source first."
            return
        }

        loadGeneration &+= 1
        let generation = loadGeneration
        loadTask?.cancel()
        if loadedSource != remoteBrowserSource {
            remoteWallpapers = []
        }
        isLoadingRemoteWallpapers = true
        remoteWallpaperError = nil
        let source = remoteBrowserSource
        loadTask = Task { [weak self, service] in
            let result: Result<[RemoteWallpaper], Error>
            do {
                result = .success(try await service.remoteWallpapers(
                    for: source,
                    count: Self.wallpapersPerSource
                ))
            } catch {
                result = .failure(error)
            }
            guard let self, generation == self.loadGeneration else { return }
            self.isLoadingRemoteWallpapers = false
            switch result {
            case .success(let wallpapers):
                self.remoteWallpapers = wallpapers
                self.loadedSource = source
            case .failure(let error):
                self.remoteWallpaperError = "\(source.label): \(error.localizedDescription)"
            }
        }
    }

    /// Saves a browsed wallpaper and puts it on the screen.
    func useRemoteWallpaper(_ wallpaper: RemoteWallpaper) {
        guard applyingRemoteWallpaper == nil else { return }
        applyingRemoteWallpaper = wallpaper.fileName
        remoteWallpaperError = nil
        let folder = wallpapersDownloadFolder
        // Strong: closing the sheet must not orphan a save the user asked for.
        let appState = self.appState
        Task { [weak self, service, appState] in
            do {
                let url = try await service.save(wallpaper, into: folder)
                appState.adoptDownloadFolder(folder)
                appState.setWallpaper(url)
            } catch {
                self?.remoteWallpaperError = error.localizedDescription
            }
            self?.applyingRemoteWallpaper = nil
        }
    }

    /// Keeps the shown source inside the checked sources.
    ///
    /// Unchecking the shown source cancels its load and clears its list:
    /// the tiles would offer a source the user turned off.
    private func syncSources(_ sources: [WallpaperSource]) {
        wallpaperSources = sources
        guard !sources.contains(remoteBrowserSource) else { return }
        remoteBrowserSource = sources.first ?? remoteBrowserSource
        guard loadedSource != nil || isLoadingRemoteWallpapers else { return }
        loadTask?.cancel()
        loadTask = nil
        loadGeneration &+= 1
        isLoadingRemoteWallpapers = false
        remoteWallpapers = []
        loadedSource = nil
    }
}
