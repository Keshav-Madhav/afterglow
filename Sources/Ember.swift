import AppKit
import SwiftUI

/// Afterglow's own colours, "Ember": smoke lit from below, warm blacks and a low red sun. Its own UI (the panel, Full
/// Screen's controls, the lock screen's player, the light before any cover) takes its accents from here; the light and the
/// lyrics over a cover take theirs from the cover. sRGB, in a light and a dark variant where they differ.
enum Ember {
    /// The core red: switches, sliders and the panel's accents. White on it reads 5.1:1 or better.
    static let core = pair(0xB8291A, 0xC8321A)
    /// Red as a glyph or text on the panel (4.5:1 or better on its material).
    static let coreText = pair(0xB8291A, 0xFF6A45)
    /// The glow: the live part of a line, the haze.
    static let glow = pair(0xE8452A, 0xFF5B2E)
    /// Burnt orange: warnings.
    static let amber = pair(0xA8501A, 0xF2944A)
    /// The deep red: the depth of the haze, and the fill of a note that informs.
    static let deep = pair(0x7C1A10, 0x5C120C)

    /// The menu bar's glyph: a screen with a low sun in it (a template image, coloured by macOS; assets/icon has its source).
    static let glyph: NSImage = {
        let image = Bundle.main.image(forResource: "MenuBarTemplate") ?? NSImage(systemSymbolName: "inset.filled.rectangle", accessibilityDescription: nil) ?? NSImage()
        image.isTemplate = true
        image.size = NSSize(width: 18, height: 18)
        image.accessibilityDescription = "Afterglow"
        return image
    }()

    /// The light's colours before any cover, and the first two of your own: the glow and the burnt orange, in Display P3.
    static let lightA = p3(0xFF5B2E), lightB = p3(0xF2944A)

    static func srgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    /// One colour for light appearances and one for dark (each with its own opacity, for fills).
    static func pair(_ light: UInt32, _ dark: UInt32, _ lightAlpha: CGFloat = 1, _ darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? srgb(dark, darkAlpha) : srgb(light, lightAlpha) })
    }
    static func list(_ v: SIMD3<Float>) -> [Double] { [Double(v.x), Double(v.y), Double(v.z)] }
    static func p3(_ hex: UInt32) -> SIMD3<Float> {
        let c = srgb(hex).usingColorSpace(.displayP3) ?? srgb(hex)
        return SIMD3(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent))
    }
}
