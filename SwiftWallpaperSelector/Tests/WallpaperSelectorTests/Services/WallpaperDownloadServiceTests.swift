import XCTest
@testable import WallpaperSelector

final class WallpaperDownloadServiceTests: XCTestCase {
    private func createTempFolder() throws -> URL {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func response(url: URL, contentType: String) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": contentType]
        )!
    }

    /// The field of the response is not the field the file has: an item
    /// without a path is not a wallpaper, and the extension has to follow the
    /// reported type so the app can discover the file.
    func testWallhavenPayloadBecomesFilesWithTheReportedExtension() throws {
        let data = Data(#"""
        {"data":[
        {"id":"abc123","path":"https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg","file_type":"image/jpeg","thumbs":{"large":"https://th.wallhaven.cc/lg/ab/abc123.jpg"}},
        {"id":"def456","path":"https://w.wallhaven.cc/full/de/wallhaven-def456.png","file_type":"image/png"},
        {"id":"nopath","file_type":"image/jpeg"}
        ]}
        """#.utf8)

        let request = try XCTUnwrap(
            WallpaperSourceAPI.requests(for: .wallhaven, count: 3).first
        )
        let wallpapers = try request.parse(data)

        XCTAssertEqual(wallpapers.map { $0.fileName }, ["wallhaven-abc123.jpg", "wallhaven-def456.png"])
        XCTAssertEqual(wallpapers.first?.imageURL.absoluteString, "https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg")
        XCTAssertEqual(wallpapers.first?.source, .wallhaven)
        // The browser grid shows the thumbnail: a full-size image would take
        // too long to load for a grid.
        XCTAssertEqual(wallpapers.first?.thumbnailURL?.absoluteString, "https://th.wallhaven.cc/lg/ab/abc123.jpg")
    }

    /// The archive returns a path without a host and a 1920x1080 image, so
    /// the app has to ask for the UHD variant and name the file by the day.
    func testBingPayloadAsksForTheUhdImageAndNamesTheFileByTheDay() throws {
        let data = Data(#"""
        {"images":[{"startdate":"20261123","urlbase":"/th?id=OHR.FallSweden"}]}
        """#.utf8)

        let request = try XCTUnwrap(
            WallpaperSourceAPI.requests(for: .bingDaily, count: 1).first
        )
        let wallpapers = try request.parse(data)

        XCTAssertEqual(wallpapers.count, 1)
        XCTAssertEqual(wallpapers[0].fileName, "bing-20261123.jpg")
        XCTAssertEqual(wallpapers[0].imageURL.absoluteString, "https://www.bing.com/th?id=OHR.FallSweden_UHD.jpg")
    }

    /// The feed has one image per day, and the file name carries the day the
    /// feed was asked for so a second download of the same day finds the file.
    /// A portrait image is not a desktop wallpaper.
    func testWikimediaPayloadUsesTheDayAndSkipsAPortraitImage() throws {
        let landscape = Data(#"""
        {"image":{"image":{"source":"https://upload.wikimedia.org/wikipedia/commons/a/b/Landscape.jpg","width":3840,"height":2160},"thumbnail":{"source":"https://upload.wikimedia.org/wikipedia/commons/thumb/a/b/Landscape.jpg/640px-Landscape.jpg"}}}
        """#.utf8)
        let portrait = Data(#"""
        {"image":{"image":{"source":"https://upload.wikimedia.org/wikipedia/commons/c/d/Portrait.jpg","width":2160,"height":3840}}}
        """#.utf8)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 22)))
        let request = try XCTUnwrap(
            WallpaperSourceAPI.requests(for: .wikimedia, count: 1, now: now).first
        )
        let wallpapers = try request.parse(landscape)

        XCTAssertEqual(wallpapers.map { $0.fileName }, ["wikimedia-2026-11-22.jpg"])
        XCTAssertEqual(wallpapers.first?.imageURL.path, "/wikipedia/commons/a/b/Landscape.jpg")
        XCTAssertEqual(wallpapers.first?.source, .wikimedia)
        XCTAssertEqual(
            wallpapers.first?.thumbnailURL?.absoluteString,
            "https://upload.wikimedia.org/wikipedia/commons/thumb/a/b/Landscape.jpg/640px-Landscape.jpg"
        )
        XCTAssertTrue(try request.parse(portrait).isEmpty)
    }

    /// Only portable image types join the rotation: a gif, svg or tiff the
    /// source reports must never become a saved file.
    func testWallhavenPayloadSkipsUnsupportedFileTypes() throws {
        let data = Data(#"""
        {"data":[
        {"id":"gif001","path":"https://w.wallhaven.cc/full/gi/wallhaven-gif001.gif","file_type":"image/gif"},
        {"id":"svg001","path":"https://w.wallhaven.cc/full/sv/wallhaven-svg001.svg"},
        {"id":"tif001","path":"https://w.wallhaven.cc/full/ti/wallhaven-tif001.tiff","file_type":"image/tiff"},
        {"id":"ok1000","path":"https://w.wallhaven.cc/full/ok/wallhaven-ok1000.jpg","file_type":"image/jpeg"}
        ]}
        """#.utf8)

        let request = try XCTUnwrap(
            WallpaperSourceAPI.requests(for: .wallhaven, count: 4).first
        )
        let wallpapers = try request.parse(data)

        XCTAssertEqual(wallpapers.map { $0.fileName }, ["wallhaven-ok1000.jpg"])
    }

    /// The download is incremental: the second one must not fetch or
    /// overwrite a file that is already in the folder.
    func testDownloadWritesTheWallpapersAndKeepsTheExistingFiles() async throws {
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let imageData = Data("image".utf8)
        let service = WallpaperDownloadService { request in
            guard let url = request.url else { throw URLError(.badURL) }
            if url.host == "wallhaven.cc" {
                let payload = #"""
                {"data":[{"id":"abc123","path":"https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg","file_type":"image/jpeg"}]}
                """#
                return (Data(payload.utf8), Self.response(url: url, contentType: "application/json"))
            }
            return (imageData, Self.response(url: url, contentType: "image/jpeg"))
        }

        let first = await service.downloadWallpapers(from: [.wallhaven], count: 1, into: folder)

        XCTAssertEqual(first, WallpaperDownloadSummary(saved: 1, failures: []))
        let file = folder.appendingPathComponent("wallhaven-abc123.jpg")
        XCTAssertEqual(try Data(contentsOf: file), imageData)

        let second = await service.downloadWallpapers(from: [.wallhaven], count: 1, into: folder)

        XCTAssertEqual(second.saved, 0)
        XCTAssertEqual(second.failures, [])
        XCTAssertEqual(try Data(contentsOf: file), imageData)
    }

    /// One source must not stop the other ones, and the failure has to name
    /// the source so the message means something to the user.
    func testAFailedSourceIsReportedAndTheOtherSourceIsStillDownloaded() async throws {
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let imageData = Data("image".utf8)
        let service = WallpaperDownloadService { request in
            guard let url = request.url else { throw URLError(.badURL) }
            if url.host == "wallhaven.cc" {
                throw URLError(.cannotConnectToHost)
            }
            let payload = #"""
            {"images":[{"startdate":"20261123","urlbase":"/th?id=OHR.FallSweden"}]}
            """#
            if url.query?.contains("format=js") == true {
                return (Data(payload.utf8), Self.response(url: url, contentType: "application/json"))
            }
            return (imageData, Self.response(url: url, contentType: "image/jpeg"))
        }

        let summary = await service.downloadWallpapers(from: [.wallhaven, .bingDaily], count: 1, into: folder)

        XCTAssertEqual(summary.saved, 1)
        XCTAssertEqual(summary.failures.count, 1)
        XCTAssertTrue(summary.failures[0].hasPrefix("Wallhaven: "))
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: folder.appendingPathComponent("bing-20261123.jpg").path)
        )
    }

    /// One bad image must not hide the good one next to it in the same
    /// source: the good file is saved and counted, the bad one is reported.
    func testAFailingImageStillSavesTheGoodImageOfTheSameSource() async throws {
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let imageData = Data("image".utf8)
        let service = WallpaperDownloadService { request in
            guard let url = request.url else { throw URLError(.badURL) }
            if url.host == "wallhaven.cc" {
                let payload = #"""
                {"data":[{"id":"bad123","path":"https://w.wallhaven.cc/full/ba/wallhaven-bad123.jpg","file_type":"image/jpeg"},{"id":"good456","path":"https://w.wallhaven.cc/full/go/wallhaven-good456.jpg","file_type":"image/jpeg"}]}
                """#
                return (Data(payload.utf8), Self.response(url: url, contentType: "application/json"))
            }
            if url.path.contains("bad123") {
                throw URLError(.cannotConnectToHost)
            }
            return (imageData, Self.response(url: url, contentType: "image/jpeg"))
        }

        let summary = await service.downloadWallpapers(from: [.wallhaven], count: 2, into: folder)

        XCTAssertEqual(summary.saved, 1)
        XCTAssertEqual(summary.failures.count, 1)
        XCTAssertTrue(summary.failures[0].hasPrefix("Wallhaven: "))
        let goodFile = folder.appendingPathComponent("wallhaven-good456.jpg")
        XCTAssertEqual(try Data(contentsOf: goodFile), imageData)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: folder.appendingPathComponent("wallhaven-bad123.jpg").path
            )
        )
    }

    /// An image type the app cannot discover must not be saved: neither a
    /// gif content type from the server nor a gif file name from the browser.
    func testUnsupportedImageTypesAreNotSavedAndAreReported() async throws {
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let imageData = Data("image".utf8)
        let service = WallpaperDownloadService { request in
            guard let url = request.url else { throw URLError(.badURL) }
            let payload = #"""
            {"images":[{"startdate":"20261123","urlbase":"/th?id=OHR.FallSweden"}]}
            """#
            if url.query?.contains("format=js") == true {
                return (Data(payload.utf8), Self.response(url: url, contentType: "application/json"))
            }
            return (imageData, Self.response(url: url, contentType: "image/gif"))
        }

        let summary = await service.downloadWallpapers(from: [.bingDaily], count: 1, into: folder)

        XCTAssertEqual(summary.saved, 0)
        XCTAssertEqual(summary.failures.count, 1)
        XCTAssertTrue(summary.failures[0].hasPrefix("Bing Daily: "))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: folder.appendingPathComponent("bing-20261123.jpg").path
            )
        )

        let gifURL = try XCTUnwrap(URL(string: "https://w.wallhaven.cc/full/gi/wallhaven-gif001.gif"))
        let gif = RemoteWallpaper(
            source: .wallhaven,
            fileName: "wallhaven-gif001.gif",
            imageURL: gifURL
        )
        do {
            _ = try await service.save(gif, into: folder)
            XCTFail("A gif wallpaper must not be saved.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("not a supported image type"))
        }
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: folder.appendingPathComponent("wallhaven-gif001.gif").path
            )
        )
    }

    /// A streamed image lands as one file holding every chunk, in order,
    /// and no temporary file is left behind.
    func testStreamingDownloadWritesTheChunksToOneFile() async throws {
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let chunks = [Data("abc".utf8), Data("defg".utf8), Data("hi".utf8)]
        let service = WallpaperDownloadService(
            byteStream: { request in
                guard let url = request.url else { throw URLError(.badURL) }
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for chunk in chunks {
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                }
                return (stream, Self.response(url: url, contentType: "image/jpeg"))
            },
            maxImageBytes: 64
        )
        let wallpaper = RemoteWallpaper(
            source: .wallhaven,
            fileName: "wallhaven-stream.jpg",
            imageURL: try XCTUnwrap(URL(string: "https://w.wallhaven.cc/full/st/wallhaven-stream.jpg"))
        )

        let saved = try await service.save(wallpaper, into: folder)

        XCTAssertEqual(saved.lastPathComponent, "wallhaven-stream.jpg")
        XCTAssertEqual(try Data(contentsOf: saved), Data("abcdefghi".utf8))
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: folder.path),
            ["wallhaven-stream.jpg"]
        )
    }

    /// An image over the cap must abort the download: no file at the
    /// destination and no temporary file left in the folder.
    func testStreamingDownloadOverTheCapIsAbortedAndLeavesNoFile() async throws {
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let chunks = [Data(repeating: 0x61, count: 10), Data(repeating: 0x62, count: 10)]
        let service = WallpaperDownloadService(
            byteStream: { request in
                guard let url = request.url else { throw URLError(.badURL) }
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for chunk in chunks {
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                }
                return (stream, Self.response(url: url, contentType: "image/jpeg"))
            },
            maxImageBytes: 16
        )
        let wallpaper = RemoteWallpaper(
            source: .wallhaven,
            fileName: "wallhaven-toobig.jpg",
            imageURL: try XCTUnwrap(URL(string: "https://w.wallhaven.cc/full/to/wallhaven-toobig.jpg"))
        )

        do {
            _ = try await service.save(wallpaper, into: folder)
            XCTFail("An image over the size cap must not be saved.")
        } catch let error as WallpaperDownloadError {
            guard case let .imageTooLarge(url) = error else {
                XCTFail("Expected imageTooLarge, got \(error).")
                return
            }
            XCTAssertEqual(url, wallpaper.imageURL)
        } catch {
            XCTFail("Expected imageTooLarge, got \(error).")
        }

        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: folder.appendingPathComponent("wallhaven-toobig.jpg").path
            )
        )
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// The whole-body fallback path enforces the same cap before writing.
    func testWholeBodyDownloadOverTheCapIsNotSaved() async throws {
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let service = WallpaperDownloadService(
            maxImageBytes: 16,
            load: { request in
                guard let url = request.url else { throw URLError(.badURL) }
                return (
                    Data(repeating: 0x61, count: 20),
                    Self.response(url: url, contentType: "image/jpeg")
                )
            }
        )
        let wallpaper = RemoteWallpaper(
            source: .wallhaven,
            fileName: "wallhaven-whole.jpg",
            imageURL: try XCTUnwrap(URL(string: "https://w.wallhaven.cc/full/wh/wallhaven-whole.jpg"))
        )

        do {
            _ = try await service.save(wallpaper, into: folder)
            XCTFail("An image over the size cap must not be saved.")
        } catch let error as WallpaperDownloadError {
            guard case let .imageTooLarge(url) = error else {
                XCTFail("Expected imageTooLarge, got \(error).")
                return
            }
            XCTAssertEqual(url, wallpaper.imageURL)
        } catch {
            XCTFail("Expected imageTooLarge, got \(error).")
        }

        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: folder.appendingPathComponent("wallhaven-whole.jpg").path
            )
        )
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// An empty stream is not an image, and leaves no file behind.
    func testEmptyStreamIsNotAnImageAndLeavesNoFile() async throws {
        let folder = try createTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let service = WallpaperDownloadService(
            byteStream: { request in
                guard let url = request.url else { throw URLError(.badURL) }
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    continuation.finish()
                }
                return (stream, Self.response(url: url, contentType: "image/jpeg"))
            },
            maxImageBytes: 16
        )
        let wallpaper = RemoteWallpaper(
            source: .wallhaven,
            fileName: "wallhaven-empty.jpg",
            imageURL: try XCTUnwrap(URL(string: "https://w.wallhaven.cc/full/em/wallhaven-empty.jpg"))
        )

        do {
            _ = try await service.save(wallpaper, into: folder)
            XCTFail("An empty stream must not be saved.")
        } catch let error as WallpaperDownloadError {
            guard case let .notAnImage(url) = error else {
                XCTFail("Expected notAnImage, got \(error).")
                return
            }
            XCTAssertEqual(url, wallpaper.imageURL)
        } catch {
            XCTFail("Expected notAnImage, got \(error).")
        }

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }
}
