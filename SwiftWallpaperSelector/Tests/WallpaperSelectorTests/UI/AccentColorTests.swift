import XCTest
import AppKit
import SwiftUI
@testable import WallpaperSelector

/// The glyph on an accent-filled badge must stay readable for every system
/// accent choice. Most controlAccent values are appearance-independent;
/// red and graphite differ between Light and Dark, so both values are
/// listed. Values verified against the system colors.
final class AccentColorTests: XCTestCase {

    private func accent(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    func testLightAccentsTakeADarkGlyph() {
        // Yellow, orange, green and graphite (both appearances) are the
        // mid-tone accents a fixed white glyph fails on; black keeps
        // them readable.
        for hex: UInt32 in [0xFCB827, 0xF7821B, 0x62BA46, 0x989898, 0x8C8C8C] {
            XCTAssertEqual(
                Color.onAccent(for: accent(hex)), .black,
                "Accent \(String(hex, radix: 16)) must take a dark glyph"
            )
        }
    }

    func testDarkAccentsTakeAWhiteGlyph() {
        // Red differs per appearance (Light #E0383E, Dark #F23D43); pink is
        // #F74F9E, the closest call of the white-glyph accents.
        for hex: UInt32 in [0x007AFF, 0xE0383E, 0xF23D43, 0xF74F9E, 0x953D96] {
            XCTAssertEqual(
                Color.onAccent(for: accent(hex)), .white,
                "Accent \(String(hex, radix: 16)) must take a white glyph"
            )
        }
    }
}
