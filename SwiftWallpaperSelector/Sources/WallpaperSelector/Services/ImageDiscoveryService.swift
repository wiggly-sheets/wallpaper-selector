import Foundation

enum ImageDiscoveryService {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]

    struct CollectResult {
        let urls: [URL]
        /// Folders whose contents could not be listed, in request order.
        /// A missing folder and a folder without read permission both land
        /// here: the caller must not treat them as folders without images.
        let unreadableFolders: [String]
    }

    static func collectImageURLs(from folders: [String]) -> [URL] {
        collect(from: folders).urls
    }

    static func collect(from folders: [String]) -> CollectResult {
        var urls: [URL] = []
        var unreadableFolders: [String] = []
        var collectedPaths = Set<String>()
        let fm = FileManager.default

        for folderPath in folders {
            let folderURL = URL(fileURLWithPath: folderPath)
            guard let contents = try? fm.contentsOfDirectory(
                at: folderURL,
                includingPropertiesForKeys: nil
            ) else {
                unreadableFolders.append(folderPath)
                continue
            }

            let images = contents.filter { url in
                guard imageExtensions.contains(url.pathExtension.lowercased()) else {
                    return false
                }
                // A directory that is named like an image is not a wallpaper.
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                    return false
                }
                return !isDirectory.boolValue
            }
            for url in images.sorted(by: { first, second in
                first.lastPathComponent.localizedStandardCompare(second.lastPathComponent) == .orderedAscending
            }) {
                // Overlapping folders can list the same file twice. The
                // resolved path is the key, so a folder that is reached
                // through a symlink does not list its files twice.
                guard collectedPaths.insert(url.resolvingSymlinksInPath().path).inserted else { continue }
                urls.append(url)
            }
        }

        return CollectResult(urls: urls, unreadableFolders: unreadableFolders)
    }
}
