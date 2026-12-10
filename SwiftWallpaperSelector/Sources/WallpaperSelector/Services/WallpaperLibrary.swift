import Foundation

actor WallpaperLibrary {
    static let shared = WallpaperLibrary()

    private struct FolderFingerprint: Hashable {
        let path: String
        let modificationDate: Date?
    }

    private var cacheOrder: [[FolderFingerprint]] = []
    private var cachedURLsByFingerprints: [[FolderFingerprint]: [URL]] = [:]

    /// Counts how often the image list was loaded. A test uses it to prove
    /// that the app does not ask for the same list twice.
    private(set) var loadCount = 0

    /// The folders of the last scan that could not be read. Empty after a
    /// full success, a cache hit included. A scan that reports folders here
    /// is not cached, so fixing the folder takes effect on the next call.
    private(set) var lastUnreadableFolders: [String] = []

    func imageURLs(in folders: [String]) -> [URL] {
        loadCount += 1
        let fingerprints = folders.map { path in
            let attributes = try? FileManager.default.attributesOfItem(atPath: path)
            return FolderFingerprint(
                path: path,
                modificationDate: attributes?[.modificationDate] as? Date
            )
        }

        if let cachedURLs = cachedURLsByFingerprints[fingerprints] {
            // Only a scan without unreadable folders is cached, so a cache
            // hit means the last scan read every folder.
            lastUnreadableFolders = []
            cacheOrder.removeAll { $0 == fingerprints }
            cacheOrder.append(fingerprints)
            return cachedURLs
        }

        let result = ImageDiscoveryService.collect(from: folders)
        lastUnreadableFolders = result.unreadableFolders
        // An unreadable folder must not be cached as empty: the next call
        // rescans, so a permission fix or a created folder takes effect
        // without an invalidation.
        guard result.unreadableFolders.isEmpty else {
            return result.urls
        }
        cachedURLsByFingerprints[fingerprints] = result.urls
        cacheOrder.append(fingerprints)
        if cacheOrder.count > 4 {
            cachedURLsByFingerprints[cacheOrder.removeFirst()] = nil
        }
        return result.urls
    }

    func invalidate() {
        cacheOrder = []
        cachedURLsByFingerprints = [:]
    }
}
