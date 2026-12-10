import XCTest
@testable import WallpaperSelector

final class ImageDiscoveryServiceTests: XCTestCase {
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

    func testCollectImageURLsReturnsOnlyImages() throws {
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try createFile(at: folder, name: "a.png")
        try createFile(at: folder, name: "b.jpg")
        try createFile(at: folder, name: "c.txt")
        try createFile(at: folder, name: "d.JPEG")
        try createFile(at: folder, name: "e.webp")
        try createFile(at: folder, name: "f.gif")

        let result = ImageDiscoveryService.collectImageURLs(from: [folder.path])
        let expected = ["a.png", "b.jpg", "d.JPEG", "e.webp"].map { folder.appendingPathComponent($0) }
        XCTAssertEqual(result.map { $0.standardizedFileURL }, expected.map { $0.standardizedFileURL }, "ImageDiscoveryService should return only supported image files")
    }

    func testCollectImageURLsSkipsDirectoriesNamedLikeImages() throws {
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try createFile(at: folder, name: "real.png")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("looks-like-an-image.png"),
            withIntermediateDirectories: true
        )

        let result = ImageDiscoveryService.collectImageURLs(from: [folder.path])

        XCTAssertEqual(
            result.map { $0.lastPathComponent },
            ["real.png"],
            "A directory that is named like an image is not a wallpaper"
        )
    }

    /// Overlapping folders must not list the same file twice, also when the
    /// second folder reaches the files through a symlink.
    func testCollectImageURLsListsEachFileOnlyOnce() throws {
        let folder = try createTempFolder()
        let linkedFolder = try createTempFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: linkedFolder)
        }

        try createFile(at: folder, name: "a.png")
        try createFile(at: folder, name: "b.png")
        for name in ["a.png", "b.png"] {
            try FileManager.default.createSymbolicLink(
                at: linkedFolder.appendingPathComponent(name),
                withDestinationURL: folder.appendingPathComponent(name)
            )
        }

        let result = ImageDiscoveryService.collectImageURLs(
            from: [folder.path, folder.path + "/", linkedFolder.path]
        )

        XCTAssertEqual(
            result.map { $0.lastPathComponent },
            ["a.png", "b.png"],
            "A file that was already collected must not be listed twice"
        )
    }

    func testCollectImageURLsMergesMultipleFolders() throws {
        let folder1 = try createTempFolder()
        let folder2 = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder1); try? FileManager.default.removeItem(at: folder2) }

        try createFile(at: folder1, name: "img1.png")
        try createFile(at: folder1, name: "doc1.txt")
        try createFile(at: folder2, name: "img2.jpg")
        try createFile(at: folder2, name: "img3.webp")
        try createFile(at: folder2, name: "notes.md")

        let result = ImageDiscoveryService.collectImageURLs(from: [folder1.path, folder2.path])
        let expected = [
            folder1.appendingPathComponent("img1.png"),
            folder2.appendingPathComponent("img2.jpg"),
            folder2.appendingPathComponent("img3.webp")
        ]
        XCTAssertEqual(result.map { $0.standardizedFileURL }, expected.map { $0.standardizedFileURL }, "ImageDiscoveryService should preserve configured folder order")
    }

    /// A folder that cannot be listed is reported, not silently treated as
    /// a folder without images. The images of the readable folder are
    /// still collected.
    func testCollectReportsUnreadableFolders() throws {
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try createFile(at: folder, name: "a.png")
        let missingFolder = folder.appendingPathComponent("missing")

        let result = ImageDiscoveryService.collect(from: [folder.path, missingFolder.path])

        XCTAssertEqual(
            result.urls.map { $0.standardizedFileURL },
            [folder.appendingPathComponent("a.png").standardizedFileURL],
            "The readable folder must still contribute its images"
        )
        XCTAssertEqual(
            result.unreadableFolders,
            [missingFolder.path],
            "The folder that could not be read must be reported"
        )
    }
}
