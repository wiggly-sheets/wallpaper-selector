import AppKit
import SwiftUI

// Liquid Glass is the system design of macOS 26 and newer. The app builds
// against the newest SDK, so the standard windows, menus and controls adopt
// it on their own. The popover window uses NSGlassEffectView (see
// TrayPopoverWindowController) for the glass surfaces it draws itself.

extension Color {
    /// The color to draw on top of the accent color.
    ///
    /// The system accent changes with the user's choice, so a fixed glyph
    /// color on an accent-filled badge can vanish on a light accent. The
    /// choice follows the accent's luminance: a light accent takes a dark
    /// glyph, a dark accent takes a white one.
    static var onAccent: Color {
        guard let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) else {
            return .white
        }
        let luminance = 0.2126 * accent.redComponent
            + 0.7152 * accent.greenComponent
            + 0.0722 * accent.blueComponent
        return luminance > 0.6 ? .black : .white
    }
}