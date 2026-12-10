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
            cacheOrder.removeAll { $0 == fingerprints }
            cacheOrder.append(fingerprints)
            return cachedURLs
        }

        let urls = ImageDiscoveryService.collectImageURLs(from: folders)
        cachedURLsByFingerprints[fingerprints] = urls
        cacheOrder.append(fingerprints)
        if cacheOrder.count > 4 {
            cachedURLsByFingerprints[cacheOrder.removeFirst()] = nil
        }
        return urls
    }

    func invalidate() {
        cacheOrder = []
        cachedURLsByFingerprints = [:]
    }
}
