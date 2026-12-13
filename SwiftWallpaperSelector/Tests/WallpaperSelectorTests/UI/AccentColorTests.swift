import XCTest
import AppKit
import SwiftUI
@testable import WallpaperSelector

/// The glyph on an accent-filled badge must stay readable for every system
/// accent choice, in both appearances (the accent itself does not change
/// with appearance, so one table covers both).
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
        // Yellow, orange, green and light graphite are the mid-tone accents
        // a fixed white glyph fails on; black keeps them readable.
        for hex: UInt32 in [0xFCB827, 0xF7821B, 0x62BA46, 0x989898] {
            XCTAssertEqual(
                Color.onAccent(for: accent(hex)), .black,
                "Accent \(String(hex, radix: 16)) must take a dark glyph"
            )
        }
    }

    func testDarkAccentsTakeAWhiteGlyph() {
        for hex: UInt32 in [0x007AFF, 0xFF3B30, 0xFF2D55, 0xAF52DE] {
            XCTAssertEqual(
                Color.onAccent(for: accent(hex)), .white,
                "Accent \(String(hex, radix: 16)) must take a white glyph"
            )
        }
    }
}
