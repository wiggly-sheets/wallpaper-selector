import XCTest
@testable import WallpaperSelector

final class PickerWindowFilterTests: XCTestCase {

    private let urls = [
        URL(fileURLWithPath: "/wallpapers/café au lait.jpg"),
        URL(fileURLWithPath: "/wallpapers/Mountain.PNG"),
        URL(fileURLWithPath: "/wallpapers/beach-day.webp"),
    ]

    func testBlankAndWhitespaceQueriesShowEverything() {
        XCTAssertEqual(PickerWindow.filterImages(urls, query: ""), urls)
        XCTAssertEqual(PickerWindow.filterImages(urls, query: "   "), urls)
    }

    func testSearchIsCaseAndDiacriticInsensitive() {
        XCTAssertEqual(
            PickerWindow.filterImages(urls, query: "cafe"),
            [urls[0]]
        )
        XCTAssertEqual(
            PickerWindow.filterImages(urls, query: "MOUNTAIN"),
            [urls[1]]
        )
    }

    func testSearchTrimsSurroundingWhitespace() {
        XCTAssertEqual(
            PickerWindow.filterImages(urls, query: "  beach  "),
            [urls[2]]
        )
    }

    func testSearchWithNoMatchFiltersEverythingOut() {
        XCTAssertEqual(PickerWindow.filterImages(urls, query: "zzz"), [])
    }
}
