import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A cover for a song that has none anywhere: the player sent no picture (Firefox and Zen never do) and Apple's
/// catalogue doesn't have the song (a release that is only on YouTube, say). It is made on this Mac from the album's
/// name, so every song of one album gets the same picture, and the scene treats it like any other cover: the light
/// takes its colours, and the title and lyrics show over it. A real cover, when one turns up, always comes first.
enum MadeCover {
    static func make(for t: Track, side: Int = 1400) -> Data? {
        let name = t.album.isEmpty ? t.title : t.album
        var h: UInt64 = 0xcbf2_9ce4_8422_2325                      // FNV-1a: one album, one look, on every Mac
        for b in (t.artist.lowercased() + "\n" + name.lowercased()).utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        func unit(_ shift: UInt64) -> CGFloat { CGFloat((h >> shift) & 0xFFFF) / 65535 }
        let hue = unit(0), turn = 0.05 + 0.09 * unit(16), sunX = 0.30 + 0.40 * unit(32)
        func colour(_ dh: CGFloat, _ s: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
            NSColor(hue: (hue + dh).truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: a).cgColor
        }

        let size = CGFloat(side)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

        // Dusk over still water: a deep sky warming towards the horizon, a low sun and its reflection. No words: the
        // title and the lyrics are shown over the cover anyway. (A square cover fills a wide screen by its middle,
        // so the horizon and the sun stay well inside it.)
        let horizon = size * (0.36 + 0.06 * unit(40))
        let sky = CGGradient(colorsSpace: space, colors: [colour(0, 0.72, 0.14), colour(turn, 0.66, 0.36), colour(2 * turn, 0.58, 0.80)] as CFArray,
                             locations: [0, 0.62, 1])!
        c.drawLinearGradient(sky, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: horizon), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        let sun = CGPoint(x: size * sunX, y: horizon + size * (0.02 + 0.07 * unit(24))), r = size * (0.11 + 0.05 * unit(8))
        let glow = CGGradient(colorsSpace: space, colors: [colour(2.6 * turn, 0.40, 1, 0.55), colour(2.2 * turn, 0.50, 1, 0.22), colour(2 * turn, 0.5, 1, 0)] as CFArray,
                              locations: [0, 0.4, 1])!
        c.drawRadialGradient(glow, startCenter: sun, startRadius: r * 0.9, endCenter: sun, endRadius: size * 0.75, options: [])
        c.saveGState()
        c.clip(to: CGRect(x: 0, y: horizon, width: size, height: size - horizon))
        c.addEllipse(in: CGRect(x: sun.x - r, y: sun.y - r, width: 2 * r, height: 2 * r))
        c.clip()
        let disc = CGGradient(colorsSpace: space, colors: [colour(3 * turn, 0.18, 1), colour(2.6 * turn, 0.34, 1)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(disc, start: CGPoint(x: 0, y: sun.y + r), end: CGPoint(x: 0, y: sun.y - r), options: [])
        c.restoreGState()

        // The water: dark, a little lighter at the horizon, with the sun's light lying on it in thinning lines.
        let water = CGGradient(colorsSpace: space, colors: [colour(turn, 0.60, 0.30), colour(0, 0.72, 0.08)] as CFArray, locations: [0, 1])!
        c.saveGState()
        c.clip(to: CGRect(x: 0, y: 0, width: size, height: horizon))
        c.drawLinearGradient(water, start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: 0), options: [])
        var y = horizon - size * 0.012, row = 0
        while y > size * 0.04 {
            let depth = (horizon - y) / horizon                                  // 0 at the horizon, 1 at the bottom
            let wobble = CGFloat((h >> UInt64(row % 60)) & 7) / 7 - 0.5
            let half = r * (1.25 - 0.75 * depth) * (0.8 + 0.4 * wobble)
            c.setFillColor(colour(2.6 * turn, 0.35, 1, 0.55 * (1 - depth) + 0.05))
            c.fill(CGRect(x: sun.x - half, y: y, width: 2 * half, height: max(2, size * 0.006 * (1 - 0.6 * depth))))
            y -= size * (0.016 + 0.012 * depth)
            row += 1
        }
        c.restoreGState()
        grain(c, size)

        guard let image = c.makeImage() else { return nil }
        let out = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }

    /// A faint grain, so the wide soft gradients don't band once the cover is blurred and enlarged across a screen.
    private static func grain(_ c: CGContext, _ size: CGFloat) {
        let n = 256
        var bytes = [UInt8](repeating: 0, count: n * n)
        arc4random_buf(&bytes, bytes.count)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let noise = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        c.saveGState()
        c.setAlpha(0.035)
        c.setBlendMode(.overlay)
        c.draw(noise, in: CGRect(x: 0, y: 0, width: n, height: n), byTiling: true)
        c.restoreGState()
    }
}
