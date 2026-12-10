import CoreGraphics
import Foundation
import ImageIO

struct DecodedWallpaperThumbnail: @unchecked Sendable {
    let image: CGImage
}

actor WallpaperThumbnailRepository {
    static let shared = WallpaperThumbnailRepository()

    private struct CacheKey: Hashable {
        let path: String
        let modificationDate: Date?
        let maximumPixelSize: Int
    }

    /// A decoded image or the knowledge that the file cannot be decoded.
    ///
    /// The failure is cached too, so a corrupt or unsupported image is not
    /// decoded again on every scroll. A failure expires after
    /// `failureLifetime`, because a file that is being written can look
    /// corrupt for a moment and must be decoded again later. The file is
    /// decoded again when its modification date changes or the cache is
    /// purged too.
    private enum CacheEntry {
        case image(DecodedWallpaperThumbnail)
        case failure(Date)
    }

    private let cacheLimit: Int
    private let failureLifetime: TimeInterval
    private var cache: [CacheKey: CacheEntry] = [:]
    private var cacheOrder: [CacheKey] = []
    /// The decodes that are running, per cache key. A second request for a
    /// key that is already being decoded waits for that decode instead of
    /// starting another one. The id says whether the entry is still the
    /// flight the waiter joined: a purge drops the entry, and a decode that
    /// finishes after the purge must not put its thumbnail back into the
    /// cache.
    private var inFlight: [CacheKey: (id: UUID, task: Task<DecodedWallpaperThumbnail?, Never>)] = [:]

    /// Counts how often a file was decoded. A test uses it to prove that
    /// concurrent requests for one file decode it once.
    private(set) var decodeCount = 0

    init(cacheLimit: Int = 64, failureLifetime: TimeInterval = 60) {
        self.cacheLimit = max(1, cacheLimit)
        self.failureLifetime = failureLifetime
    }

    func thumbnail(for url: URL, maximumPixelSize: Int) async -> DecodedWallpaperThumbnail? {
        guard !Task.isCancelled else { return nil }

        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let key = CacheKey(
            path: url.standardizedFileURL.path,
            modificationDate: attributes?[.modificationDate] as? Date,
            maximumPixelSize: maximumPixelSize
        )
        if let cached = cache[key] {
            switch cached {
            case .image(let thumbnail):
                touch(key)
                return thumbnail
            case .failure(let date):
                if Date().timeIntervalSince(date) < failureLifetime {
                    touch(key)
                    return nil
                }
                // The failure expired: drop it and decode the file again.
                cache.removeValue(forKey: key)
                cacheOrder.removeAll { $0 == key }
            }
        }

        let flight: (id: UUID, task: Task<DecodedWallpaperThumbnail?, Never>)
        if let running = inFlight[key] {
            // A decode for this file is already running: this request waits
            // for it instead of decoding the file again.
            flight = running
        } else {
            decodeCount += 1
            let task = Task.detached(priority: .userInitiated) {
                Self.decode(url, maximumPixelSize: maximumPixelSize)
            }
            flight = (id: UUID(), task: task)
            inFlight[key] = flight
        }
        let thumbnail = await flight.task.value
        // The task may have been cancelled while the image was decoded. The
        // result is not needed then, so it is not cached either. The flight
        // stays registered, so a later request for the key can still store
        // the decoded thumbnail.
        guard !Task.isCancelled else { return nil }
        if inFlight[key]?.id == flight.id {
            inFlight.removeValue(forKey: key)
            store(thumbnail.map(CacheEntry.image) ?? .failure(Date()), for: key)
        }
        return thumbnail
    }

    /// Decodes the thumbnail of the file. The decode runs off the actor, so
    /// one decode does not block the requests for other files.
    private nonisolated static func decode(
        _ url: URL,
        maximumPixelSize: Int
    ) -> DecodedWallpaperThumbnail? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return DecodedWallpaperThumbnail(image: image)
    }

    private func store(_ entry: CacheEntry, for key: CacheKey) {
        cache[key] = entry
        touch(key)
        evictIfNeeded()
    }

    private func touch(_ key: CacheKey) {
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
    }

    /// Drops the decoded thumbnails. Used when a window that shows them closes.
    func purge() {
        cache.removeAll()
        cacheOrder.removeAll()
        inFlight.removeAll()
    }

    private func evictIfNeeded() {
        while cacheOrder.count > cacheLimit {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
    }
}
