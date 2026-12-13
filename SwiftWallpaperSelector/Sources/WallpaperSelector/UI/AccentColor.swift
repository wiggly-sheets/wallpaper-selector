import AppKit
import SwiftUI

extension Color {
    /// The color to draw on top of the accent color.
    ///
    /// The system accent changes with the user's choice, so a fixed glyph
    /// color on an accent-filled badge can vanish on a light accent. The
    /// choice follows the accent's luminance: a light accent takes a dark
    /// glyph, a dark accent takes a white one. The 0.5 threshold is on
    /// gamma-encoded components; it puts every system accent choice on the
    /// glyph color the system itself pairs with it.
    static var onAccent: Color {
        onAccent(for: NSColor.controlAccentColor)
    }

    static func onAccent(for accent: NSColor) -> Color {
        guard let accent = accent.usingColorSpace(.sRGB) else {
            return .white
        }
        let luminance = 0.2126 * accent.redComponent
            + 0.7152 * accent.greenComponent
            + 0.0722 * accent.blueComponent
        return luminance > 0.5 ? .black : .white
    }
}
