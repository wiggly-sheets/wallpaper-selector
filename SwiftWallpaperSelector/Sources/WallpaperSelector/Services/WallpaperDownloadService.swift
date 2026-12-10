import Foundation

enum WallpaperDownloadError: LocalizedError {
    case requestFailed(url: String, reason: String)
    case invalidResponse(WallpaperSource)
    case notAnImage(URL)
    case unsupportedImageType(URL)
    case imageTooLarge(URL)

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
        case let .imageTooLarge(url):
            return "\(url.absoluteString) is larger than the maximum image size."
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
    /// A streamed image body, chunk by chunk, with the response that came
    /// with it. The response is known before the first chunk, so status and
    /// content type can be checked before anything is written to disk.
    typealias ByteStreamLoader = @Sendable (URLRequest) async throws -> (AsyncThrowingStream<Data, Error>, URLResponse)

    private let load: Loader
    /// Nil only when a fake `load` was injected and no byte stream was:
    /// image downloads then fall back to the whole-body `load` path
    /// (still capped). With neither injected, the production stream runs.
    private let byteStream: ByteStreamLoader?
    private let maxImageBytes: Int

    init(
        byteStream: ByteStreamLoader? = nil,
        maxImageBytes: Int = 64 * 1024 * 1024,
        load: Loader? = nil
    ) {
        self.maxImageBytes = maxImageBytes
        self.load = load ?? { request in try await URLSession.shared.data(for: request) }
        if let byteStream {
            self.byteStream = byteStream
        } else if load == nil {
            self.byteStream = { request in
                try await Self.productionByteStream(request)
            }
        } else {
            self.byteStream = nil
        }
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
        if let byteStream {
            try await downloadImageStreaming(url, to: destination, byteStream: byteStream)
            return
        }
        // Fallback for an injected fake `load`: the body is already in
        // memory, so the cap is enforced on its size before writing.
        let (data, response) = try await load(WallpaperSourceAPI.request(url: url))
        try Self.check(response, url: url)
        let mimeType = try Self.contentMimeType(of: response, url: url)
        guard !data.isEmpty else {
            throw WallpaperDownloadError.notAnImage(url)
        }
        guard WallpaperSourceAPI.supportedImageContentTypes.contains(mimeType) else {
            throw WallpaperDownloadError.unsupportedImageType(url)
        }
        guard data.count <= maxImageBytes else {
            throw WallpaperDownloadError.imageTooLarge(url)
        }
        try data.write(to: destination, options: .atomic)
    }

    /// Streams the image to a temporary file next to the destination and
    /// moves it into place only when it is complete and within the size
    /// cap, so a failed or oversized download never leaves a partial file
    /// at the destination. If a file is already at the destination, the
    /// callers normally guarantee it is not, it is replaced.
    private func downloadImageStreaming(
        _ url: URL,
        to destination: URL,
        byteStream: ByteStreamLoader
    ) async throws {
        let (stream, response) = try await byteStream(WallpaperSourceAPI.request(url: url))
        try Self.check(response, url: url)
        let mimeType = try Self.contentMimeType(of: response, url: url)
        guard WallpaperSourceAPI.supportedImageContentTypes.contains(mimeType) else {
            throw WallpaperDownloadError.unsupportedImageType(url)
        }

        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp-download")
        var handle: FileHandle?
        do {
            guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
                throw WallpaperDownloadError.requestFailed(
                    url: url.absoluteString,
                    reason: "could not create a temporary file"
                )
            }
            let fileHandle = try FileHandle(forWritingTo: temporary)
            handle = fileHandle
            var totalBytes = 0
            for try await chunk in stream {
                totalBytes += chunk.count
                guard totalBytes <= maxImageBytes else {
                    throw WallpaperDownloadError.imageTooLarge(url)
                }
                try fileHandle.write(contentsOf: chunk)
            }
            guard totalBytes > 0 else {
                throw WallpaperDownloadError.notAnImage(url)
            }
            try fileHandle.close()
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            try? handle?.close()
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// The production byte stream: URLSession bytes buffered into chunks,
    /// so consumers get Data chunks instead of one byte at a time. The
    /// response is returned up front, before the body streams.
    private static func productionByteStream(
        _ request: URLRequest
    ) async throws -> (AsyncThrowingStream<Data, Error>, URLResponse) {
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        let task = Task {
            do {
                var buffer = Data()
                buffer.reserveCapacity(64 * 1024)
                for try await byte in bytes {
                    if Task.isCancelled {
                        continuation.finish()
                        return
                    }
                    buffer.append(byte)
                    if buffer.count >= 64 * 1024 {
                        continuation.yield(buffer)
                        buffer.removeAll(keepingCapacity: true)
                    }
                }
                if !buffer.isEmpty {
                    continuation.yield(buffer)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return (stream, response)
    }

    private static func contentMimeType(of response: URLResponse, url: URL) throws -> String {
        guard let http = response as? HTTPURLResponse,
              let contentType = http.value(forHTTPHeaderField: "Content-Type")
        else {
            throw WallpaperDownloadError.notAnImage(url)
        }
        return contentType.split(separator: ";").first
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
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
