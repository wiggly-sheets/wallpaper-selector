import Foundation

enum WallpaperDownloadError: LocalizedError {
    case requestFailed(url: String, reason: String)
    case invalidResponse(WallpaperSource)
    case notAnImage(URL)
    case unsupportedImageType(URL)

    var errorDescription: String? {
        switch self {
        case let .requestFailed(url, reason):
            return "Request to \(url) failed: \(reason)"
        case let .invalidResponse(source):
            return "\(source.label) returned a response the app does not understand."
        case let .notAnImage(url):
            return "\(url.absoluteString) did not return an image."
        case let .unsupportedImageType(url):
            return "\(url.absoluteString) is not a supported image type."
        }
    }
}

struct WallpaperDownloadSummary: Equatable, Sendable {
    let saved: Int
    /// One line per source that failed, so a partial success stays visible.
    let failures: [String]
}

/// A request of a source, and the parser for the payload it returns.
struct WallpaperSourceRequest: Sendable {
    let request: URLRequest
    let parse: @Sendable (Data) throws -> [RemoteWallpaper]
}

/// The folder that downloads are written into.
///
/// The folder is not a setting: it belongs to the app, and the app adds it to
/// the folder list so the wallpapers join the rotation.
enum WallpaperDownloadFolder {
    static var url: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? SettingsManager.defaultSettingsDirectory
        return pictures.appendingPathComponent("Wallpaper Selector", isDirectory: true)
    }
}

/// Downloads wallpapers of the configured sources into one folder.
actor WallpaperDownloadService {
    typealias Loader = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let load: Loader

    init(load: Loader? = nil) {
        self.load = load ?? { request in try await URLSession.shared.data(for: request) }
    }

    /// Downloads at most `count` new wallpapers of every source.
    ///
    /// A file that is already in the folder is kept: a second download adds
    /// the new wallpapers and leaves the old ones alone.
    func downloadWallpapers(
        from sources: [WallpaperSource],
        count: Int,
        into directory: URL,
        now: Date = Date()
    ) async -> WallpaperDownloadSummary {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return WallpaperDownloadSummary(
                saved: 0,
                failures: ["Could not create \(directory.path): \(error.localizedDescription)"]
            )
        }

        var saved = 0
        var failures: [String] = []
        for source in sources {
            let wallpapers: [RemoteWallpaper]
            do {
                wallpapers = try await remoteWallpapers(for: source, count: count, now: now)
            } catch {
                failures.append("\(source.label): \(error.localizedDescription)")
                continue
            }
            var sourceSaved = 0
            for wallpaper in wallpapers {
                guard sourceSaved < count else { break }
                let destination = directory.appendingPathComponent(wallpaper.fileName)
                if FileManager.default.fileExists(atPath: destination.path) { continue }
                do {
                    try await downloadImage(wallpaper.imageURL, to: destination)
                    sourceSaved += 1
                    saved += 1
                } catch {
                    failures.append("\(source.label): \(wallpaper.fileName): \(error.localizedDescription)")
                }
            }
        }
        return WallpaperDownloadSummary(saved: saved, failures: failures)
    }

    /// The wallpapers the source offers right now, for the browser.
    func remoteWallpapers(
        for source: WallpaperSource,
        count: Int,
        now: Date = Date()
    ) async throws -> [RemoteWallpaper] {
        var seen = Set<String>()
        var wallpapers: [RemoteWallpaper] = []
        for candidate in WallpaperSourceAPI.requests(for: source, count: count, now: now) {
            guard wallpapers.count < count else { break }
            let (data, response) = try await load(candidate.request)
            try Self.check(response, url: candidate.request.url)
            let parsed = try candidate.parse(data)
            for wallpaper in parsed where wallpapers.count < count {
                guard seen.insert(wallpaper.fileName).inserted else { continue }
                wallpapers.append(wallpaper)
            }
        }
        return wallpapers
    }

    /// Saves one wallpaper into the folder and returns its path.
    ///
    /// A file that is already there is not downloaded again.
    func save(_ wallpaper: RemoteWallpaper, into directory: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(wallpaper.fileName)
        if FileManager.default.fileExists(atPath: destination.path) { return destination }
        try await downloadImage(wallpaper.imageURL, to: destination)
        return destination
    }

    private func downloadImage(_ url: URL, to destination: URL) async throws {
        guard ImageDiscoveryService.imageExtensions.contains(destination.pathExtension.lowercased()) else {
            throw WallpaperDownloadError.unsupportedImageType(url)
        }
        let (data, response) = try await load(WallpaperSourceAPI.request(url: url))
        try Self.check(response, url: url)
        guard let http = response as? HTTPURLResponse,
              let contentType = http.value(forHTTPHeaderField: "Content-Type"),
              !data.isEmpty
        else {
            throw WallpaperDownloadError.notAnImage(url)
        }
        let mimeType = contentType.split(separator: ";").first
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        guard WallpaperSourceAPI.supportedImageContentTypes.contains(mimeType) else {
            throw WallpaperDownloadError.unsupportedImageType(url)
        }
        try data.write(to: destination, options: .atomic)
    }

    private static func check(_ response: URLResponse?, url: URL?) throws {
        guard let http = response as? HTTPURLResponse else {
            throw WallpaperDownloadError.requestFailed(
                url: url?.absoluteString ?? "",
                reason: "no HTTP response"
            )
        }
        guard (200..<300).contains(http.statusCode) else {
            throw WallpaperDownloadError.requestFailed(
                url: url?.absoluteString ?? "",
                reason: "HTTP \(http.statusCode)"
            )
        }
    }
}
