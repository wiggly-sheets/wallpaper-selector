import XCTest
@testable import WallpaperSelector

final class WallpaperLibraryTests: XCTestCase {
    private func createTempFolder() throws -> URL {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
        let folder = tempDir.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
        return folder
    }

    private func createFile(at folder: URL, name: String) throws {
        let fileURL = folder.appendingPathComponent(name)
        try "dummy".write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// A scan that could not read a folder must not be cached as empty.
    /// Creating the folder afterwards takes effect on the next call,
    /// without an invalidation.
    func testMissingFolderIsReportedAndNotCached() async throws {
        let library = WallpaperLibrary()
        let parentFolder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: parentFolder) }
        let missingFolder = parentFolder.appendingPathComponent("missing")

        let firstURLs = await library.imageURLs(in: [missingFolder.path])

        XCTAssertTrue(firstURLs.isEmpty)
        let firstUnreadableFolders = await library.lastUnreadableFolders
        XCTAssertEqual(
            firstUnreadableFolders,
            [missingFolder.path],
            "The folder that could not be read must be reported"
        )

        try FileManager.default.createDirectory(at: missingFolder, withIntermediateDirectories: true)
        try createFile(at: missingFolder, name: "a.png")

        let secondURLs = await library.imageURLs(in: [missingFolder.path])

        XCTAssertEqual(
            secondURLs.map { $0.standardizedFileURL },
            [missingFolder.appendingPathComponent("a.png").standardizedFileURL],
            "The second call must rescan instead of serving the cached empty result"
        )
        let secondUnreadableFolders = await library.lastUnreadableFolders
        XCTAssertTrue(
            secondUnreadableFolders.isEmpty,
            "A full success must clear the reported folders"
        )
        let loadCount = await library.loadCount
        XCTAssertEqual(
            loadCount,
            2,
            "loadCount must count every call, cached or not"
        )
    }

    /// A cache hit reads every folder, so it clears the folders reported
    /// by the scan before it.
    func testACacheHitClearsTheReportedUnreadableFolders() async throws {
        let library = WallpaperLibrary()
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try createFile(at: folder, name: "a.png")
        let missingFolder = folder.appendingPathComponent("missing")

        _ = await library.imageURLs(in: [folder.path])
        _ = await library.imageURLs(in: [missingFolder.path])
        let unreadableFolders = await library.lastUnreadableFolders
        XCTAssertEqual(unreadableFolders, [missingFolder.path])

        _ = await library.imageURLs(in: [folder.path])

        let foldersAfterCacheHit = await library.lastUnreadableFolders
        XCTAssertTrue(
            foldersAfterCacheHit.isEmpty,
            "A cache hit must clear the reported folders"
        )
    }
}
