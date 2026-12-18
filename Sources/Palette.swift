import CoreGraphics
import Foundation
import simd

/// The two light colours for a cover, as Display P3 values.
struct Palette: Equatable {
    var a: SIMD3<Float>
    var b: SIMD3<Float>
    /// The cover's own hue, however faint (OKLab): its most colourful part by how much of it there is. The lyrics take
    /// their colour from it when the cover has too little for the light's (LyricsColor). nil: not from a cover.
    var cast: SIMD3<Float>?
    /// How light the cover's middle band is, where lyrics go: the 90th percentile of its luminance (0 black, 1 white).
    /// Full Screen darkens what's behind the lyrics by it, so a light cover still lets white words read.
    var centreLight: Float = 0

    /// Before any cover: Afterglow's own (Ember's glow and burnt orange).
    static let resting = Palette(a: Ember.lightA, b: Ember.lightB)

    init(a: SIMD3<Float>, b: SIMD3<Float>) { self.a = a; self.b = b }

    /// Clusters the cover in OKLab (where distance matches what the eye sees), then picks the
    /// most present colourful cluster and the best contrasting second one.
    init(image: CGImage) {
        let n = 56
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        px.withUnsafeMutableBytes { raw in
            let c = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                              space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.interpolationQuality = .medium
            c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        let labs = (0..<n * n).map { i in
            OK.lab(SIMD3(Float(px[i * 4]), Float(px[i * 4 + 1]), Float(px[i * 4 + 2])) / 255)
        }
        func lin(_ v: UInt8) -> Float { let c = Float(v) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let band = (n * 3 / 10..<n * 7 / 10).flatMap { y in (0..<n).map { x in
            let i = (y * n + x) * 4
            return 0.2290 * lin(px[i]) + 0.6917 * lin(px[i + 1]) + 0.0793 * lin(px[i + 2])        // (Display P3's luminance)
        } }.sorted()
        centreLight = band[band.count * 9 / 10]

        // k-means, seeded by always taking the pixel furthest from the seeds so far.
        var centres = [labs.reduce(.zero, +) / Float(labs.count)]
        while centres.count < 8 {
            centres.append(labs.max { p, q in
                centres.map { distance_squared($0, p) }.min()! < centres.map { distance_squared($0, q) }.min()!
            }!)
        }
        var counts = [Float](repeating: 0, count: centres.count)
        for _ in 0..<10 {
            var sums = [SIMD3<Float>](repeating: .zero, count: centres.count)
            counts = [Float](repeating: 0, count: centres.count)
            for p in labs {
                let k = centres.indices.min { distance_squared(centres[$0], p) < distance_squared(centres[$1], p) }!
                sums[k] += p
                counts[k] += 1
            }
            for k in centres.indices where counts[k] > 0 { centres[k] = sums[k] / counts[k] }
        }

        let total = Float(labs.count)
        func chroma(_ c: SIMD3<Float>) -> Float { hypot(c.y, c.z) }
        // (near-black parts are left out: their hue is mostly noise)
        cast = centres.indices.filter { counts[$0] / total > 0.02 && centres[$0].x > 0.12 }
            .max { counts[$0] * chroma(centres[$0]) < counts[$1] * chroma(centres[$1]) }.map { centres[$0] } ?? .zero
        // Presence counts less than linearly, so a small vivid accent can beat a large dull field.
        func score(_ k: Int) -> Float {
            let c = chroma(centres[k]), l = centres[k].x
            guard counts[k] / total > 0.008 else { return 0 }
            return pow(counts[k] / total, 0.45) * pow(max(0, c - 0.02), 1.1) * (l < 0.18 ? 0.3 : 1)
        }
        let order = centres.indices.sorted { score($0) > score($1) }
        let first = order[0]
        guard chroma(centres[first]) > 0.035, score(first) > 0 else {      // black-and-white cover: white light
            a = SIMD3(0.97, 0.97, 1.0)
            b = SIMD3(0.50, 0.53, 0.60)
            return
        }
        let one = centres[first]
        func contrast(_ k: Int) -> Float {
            let c = centres[k]
            guard chroma(c) > 0.03 else { return 0 }
            return score(k) * (0.15 + distance(SIMD2(c.y, c.z), SIMD2(one.y, one.z)) * 6)
        }
        let second = order.dropFirst().max { contrast($0) < contrast($1) }
        a = OK.light(one)
        if let second, contrast(second) > 0, distance(SIMD2(centres[second].y, centres[second].z), SIMD2(one.y, one.z)) > 0.05 {
            b = OK.light(centres[second])
        } else {                                                            // one-colour cover: a deeper neighbour
            let h = atan2(one.z, one.y) + 0.45, c = max(0.14, chroma(one))
            b = OK.light(SIMD3(0.5, c * cos(h), c * sin(h)), lightness: 0.52)
        }
    }

    static func mix(_ p: Palette, _ q: Palette, _ t: Float) -> Palette {
        func m(_ x: SIMD3<Float>, _ y: SIMD3<Float>) -> SIMD3<Float> {
            simd_clamp(OK.rgb(simd_mix(OK.lab(x), OK.lab(y), SIMD3(repeating: t))), .zero, SIMD3(repeating: 1))
        }
        return Palette(a: m(p.a, q.a), b: m(p.b, q.b))
    }
}

/// OKLab on Display P3 primaries.
enum OK {
    static let toLMS = simd_float3x3(rows: [SIMD3(0.4813798, 0.4621184, 0.0565018), SIMD3(0.2288319, 0.6532168, 0.1179513),
                                           SIMD3(0.0839457, 0.2241653, 0.6918890)])
    static let fromLMS = toLMS.inverse
    static let m2 = simd_float3x3(rows: [SIMD3(0.2104542553, 0.7936177850, -0.0040720468),
                                         SIMD3(1.9779984951, -2.4285922050, 0.4505937099),
                                         SIMD3(0.0259040371, 0.7827717662, -0.8086757660)])
    static let m2inv = m2.inverse

    static func lab(_ c: SIMD3<Float>) -> SIMD3<Float> {
        func lin(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let l = toLMS * SIMD3(lin(c.x), lin(c.y), lin(c.z))
        return m2 * SIMD3(cbrt(l.x), cbrt(l.y), cbrt(l.z))
    }

    static func rgb(_ lab: SIMD3<Float>) -> SIMD3<Float> {
        func gam(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        let l = m2inv * lab, c = fromLMS * (l * l * l)
        return SIMD3(gam(c.x), gam(c.y), gam(c.z))
    }

    /// A colour as close to `lab` (or, `polar`, lightness, chroma and hue) as the screen can show: chroma gives way first.
    static func fit(_ lab: SIMD3<Float>, polar: Bool = false) -> SIMD3<Float> {
        let l = lab.x, h = polar ? lab.z : atan2(lab.z, lab.y)
        var c = polar ? lab.y : hypot(lab.y, lab.z)
        while true {
            let v = rgb(SIMD3(l, c * cos(h), c * sin(h)))
            if c <= 0.002 || v.min() >= -0.004 && v.max() <= 1.004 { return simd_clamp(v, .zero, SIMD3(repeating: 1)) }
            c *= 0.95
        }
    }

    /// Keeps the hue, and makes the colour bright and saturated enough to read as light.
    static func light(_ lab: SIMD3<Float>, lightness: Float? = nil) -> SIMD3<Float> {
        let h = atan2(lab.z, lab.y), c0 = hypot(lab.y, lab.z)
        let l = lightness ?? min(0.80, max(0.58, lab.x + 0.04))
        var c = c0 < 0.05 ? c0 * 1.6 : max(c0 * 1.4, 0.20)
        while c > 0.005 {                                                   // back off until the screen can show it
            let v = rgb(SIMD3(l, c * cos(h), c * sin(h)))
            if v.min() >= -0.004, v.max() <= 1.004 { return simd_clamp(v, .zero, SIMD3(repeating: 1)) }
            c *= 0.96
        }
        return simd_clamp(rgb(SIMD3(l, 0, 0)), .zero, SIMD3(repeating: 1))
    }
}
