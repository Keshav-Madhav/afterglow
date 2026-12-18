import SwiftUI

/// The lyric styles that draw a picture as the words are sung. Each frame follows from the song's position
/// alone, so seeking, pausing and the lock screen need nothing special.
struct LyricsScene: View {
    @ObservedObject var state: LyricsState
    let style: LyricsStyle, size: CGSize
    @State private var map = PathMap()

    var body: some View {
        TimelineView(.animation(minimumInterval: Power.onBattery ? 1 / 40 : 1 / 60, paused: !state.showing || !state.seen)) { _ in
            if let l = state.lyrics {
                let t = state.clock(), p = Painter(t: t, size: size, accent: state.accent, second: state.second, plain: state.plain)
                switch style {
                case .wall: Wall(painter: p, card: state.card, lyrics: l)
                default:
                    // Only the band where words can be: redrawing the whole screen costs twice as much.
                    let top = size.height * 0.22, band = size.height * 0.66
                    Canvas(opaque: false, rendersAsynchronously: false) { g, _ in
                        var g = g
                        g.translateBy(x: 0, y: -top)
                        switch style {
                        case .path: p.path(g, map.layout(l, state.song, size), l, map)
                        case .stars: p.stars(g, l)
                        case .web: p.web(g, l)
                        case .stack: p.stack(g, l)
                        case .code: p.code(g, l)
                        case .chat: p.chat(g, l)
                        default: break
                        }
                    }
                    .frame(width: size.width, height: band)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06), .init(color: .black, location: 0.94), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .position(x: size.width / 2, y: top + band / 2)
                }
            }
        }
    }
}

// MARK: - small tools

private func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
private func smooth(_ x: Double) -> Double { let x = clamp(x); return x * x * (3 - 2 * x) }
/// Goes a little past its goal and settles: the landing of a word.
private func land(_ x: Double) -> Double { let x = clamp(x) - 1; return 1 + 2.4 * x * x * x + 1.4 * x * x }
/// The same number for the same place, every time.
private func chance(_ a: Int, _ b: Int = 0) -> Double {
    var h = UInt64(bitPattern: Int64(a)) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(bitPattern: Int64(b)) &* 0xC2B2_AE3D_27D4_EB4F
    h ^= h >> 29; h = h &* 0xBF58_476D_1CE4_E5B9; h ^= h >> 32
    return Double(h & 0xFFFFF) / Double(0xFFFFF)
}
private var widths: [String: CGFloat] = [:]
private func textWidth(_ s: String, _ size: CGFloat, _ designed: NSFont.Weight = .heavy) -> CGFloat {
    let weight = Lettering.weight(designed)
    let key = "\(weight.rawValue) \(s)"                      // measured once, at 100 points
    if let w = widths[key] { return w * size / 100 }
    if widths.count > 4000 { widths = [:] }
    let w = (s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 100, weight: weight), .kern: -2]).width
    widths[key] = w
    return w * size / 100
}

/// Every word is drawn once, with its shadow, and from then on only moved: drawing letters 60 times a second costs ten times more.
private enum WordPictures {
    struct Picture { let image: Image, size: CGSize }              // the picture has room around it for the shadow; `size` is the word alone
    private static var made: [String: Picture] = [:]
    static func get(_ s: String, size f: CGFloat, color: Color, weight: Font.Weight, design: Font.Design, shadow: Bool) -> Picture? {
        let w = Lettering.nsWeight(weight)
        let c = color.resolve(in: EnvironmentValues()), key = "\(s)|\(Int(f * 4))|\(c.description)|\(w.rawValue)|\(design)|\(shadow)"
        if let p = made[key] { return p }
        if made.count > 400 { made = [:] }
        let font = design == .monospaced ? NSFont.monospacedSystemFont(ofSize: f, weight: w) : NSFont.systemFont(ofSize: f, weight: w)
        let text = NSAttributedString(string: s, attributes: [.font: font, .kern: -f * 0.02, .foregroundColor: NSColor(displayP3Red: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: CGFloat(c.opacity))])
        let box = text.size(), room = shadow ? f * 0.30 : 2, scale: CGFloat = 2
        guard box.width > 0, let g = CGContext(data: nil, width: Int((box.width + room * 2) * scale), height: Int((box.height + room * 2) * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                               space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        g.scaleBy(x: scale, y: scale)
        if shadow { g.setShadow(offset: CGSize(width: 0, height: -f * 0.03 * scale), blur: f * 0.22 * scale, color: CGColor(gray: 0, alpha: 0.55)) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
        text.draw(at: CGPoint(x: room, y: room))
        NSGraphicsContext.restoreGraphicsState()
        guard let i = g.makeImage() else { return nil }
        let p = Picture(image: Image(decorative: i, scale: scale), size: box)
        made[key] = p
        return p
    }
}

/// One path through the whole song: a point for every word, and where each label goes.
final class PathMap {
    struct Node { var at: CGPoint, line: Int, word: Int, above: Bool }
    private var nodes: [Node] = [], made: (String, [Int], CGSize, String)?
    var furthest = (t: -1e9, u: -1e9)                       // the tip never runs backwards when a word is later than expected
    func layout(_ l: Lyrics, _ song: String, _ size: CGSize) -> [Node] {
        let counts = l.lines.map(\.words.count)                 // the layout holds word places, so any other version of the words makes a new one
        let lettering = "\(Lettering.size) \(Settings.shared.lyricsWeight.rawValue)"     // word widths change with these
        if let m = made, m.0 == song, m.1 == counts, m.2 == size, m.3 == lettering { return nodes }
        made = (song, counts, size, lettering)
        nodes = []
        let font = size.height * 0.076 * Lettering.size
        var x: CGFloat = 0, right: [CGFloat] = [-1e9, -1e9]            // how far the labels above and below reach
        for (n, line) in l.lines.enumerated() {
            for (i, w) in line.words.enumerated() {
                let k = nodes.count, above = k % 2 == 0, half = textWidth(w.text, font) / 2, side = above ? 0 : 1
                let step = size.width * (0.085 + 0.05 * chance(k, 1)) + (i == 0 && n > 0 ? size.width * 0.10 : 0)
                x = max(x + (k == 0 ? 0 : step), right[side] + half + font * 0.45)
                right[side] = x + half
                let swing = size.height * (0.045 + 0.085 * chance(k, 2)), drift = size.height * 0.07 * sin(Double(k) * 0.37 + Double(n))
                nodes.append(Node(at: CGPoint(x: x, y: (above ? -swing : swing) + drift), line: n, word: i, above: above))
            }
        }
        return nodes
    }
}

private struct Painter {
    let t: Double, size: CGSize, accent: Color, second: Color
    var plain = false                                       // (LyricsState.plain: the sung word is marked by brightness)
    /// The sung word's colour: the accent, or white when it's too close to white to tell.
    var marked: Color { plain ? .white : accent }
    private var ts: CGFloat { Lettering.size }
    private var m: Double { Lettering.motion }
    private func settle(_ k: Double) -> Double { Lettering.settle(k) }
    var middle: CGPoint { CGPoint(x: size.width / 2, y: size.height * 0.53) }

    func label(_ g: GraphicsContext, _ s: String, at p: CGPoint, size f: CGFloat, color: Color = .white, opacity: Double = 1, scale: Double = 1,
               anchor: UnitPoint = .center, weight: Font.Weight = .heavy, blur: Double = 0, design: Font.Design = .default, shadow: Bool = true) {
        guard opacity > 0.01 else { return }
        var g = g
        g.opacity = opacity
        if blur > 0.2 { g.addFilter(.blur(radius: blur)) }
        g.translateBy(x: p.x, y: p.y)
        g.scaleBy(x: scale, y: scale)
        guard let w = WordPictures.get(s, size: f, color: color, weight: weight, design: design, shadow: shadow) else { return }
        g.draw(w.image, at: CGPoint(x: (0.5 - anchor.x) * w.size.width, y: (0.5 - anchor.y) * w.size.height), anchor: .center)
    }

    func glow(_ g: GraphicsContext, _ p: CGPoint, _ r: CGFloat, _ c: Color, _ opacity: Double) {
        guard opacity > 0.01 else { return }
        g.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
               with: .radialGradient(Gradient(colors: [c.opacity(opacity), c.opacity(0)]), center: p, startRadius: 0, endRadius: r))
    }
    func dot(_ g: GraphicsContext, _ p: CGPoint, _ r: CGFloat, _ c: Color) {
        g.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(c))
    }

    // MARK: Path: a line draws itself from word to word, and the view travels along

    /// Which point the tip is at: 3.5 is halfway from the fourth to the fifth.
    private func tip(_ n: [PathMap.Node], _ l: Lyrics, _ t: Double) -> Double {
        func start(_ i: Int) -> Double { l.lines[n[i].line].words[n[i].word].start }
        var lo = 0, hi = n.count - 1
        while lo < hi { let m = (lo + hi + 1) / 2; if start(m) <= t { lo = m } else { hi = m - 1 } }
        guard start(lo) <= t else { return Double(lo) - 1 + smooth((t - start(0) + 1.4) / 1.4) }
        guard lo + 1 < n.count else { return Double(lo) }
        let a = start(lo), b = start(lo + 1)
        let leave = max(a + min(0.12, (b - a) * 0.2), b - 1.5)                       // waits at a word through a break
        return Double(lo) + smooth((t - leave) / max(0.05, b - leave))
    }
    private func point(_ n: [PathMap.Node], _ u: Double) -> CGPoint {
        func at(_ i: Int) -> CGPoint { i < 0 ? CGPoint(x: n[0].at.x + CGFloat(i) * size.width * 0.2, y: n[0].at.y * 0.3) : n[min(i, n.count - 1)].at }
        let i = Int(u.rounded(.down)), f = CGFloat(u - Double(i)), a = at(i), b = at(i + 1)
        // Level at every word, so each one is a crest or a dip.
        let s = f * f * (3 - 2 * f)
        return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * s)
    }

    func path(_ g: GraphicsContext, _ n: [PathMap.Node], _ l: Lyrics, _ map: PathMap) {
        guard !n.isEmpty else { return }
        var u = tip(n, l, t)
        if t >= map.furthest.t, t < map.furthest.t + 1, u < map.furthest.u, u > map.furthest.u - 1.5 { u = map.furthest.u }
        map.furthest = (t, u)
        let head = point(n, u)
        // The view looks where the tip is over a second and a half, so it glides instead of following every move.
        var eye = CGPoint.zero
        for k in -6...6 { let p = point(n, max(k >= 0 ? u : -1e9, tip(n, l, t + Double(k) * 0.12))); eye.x += p.x / 13; eye.y += p.y / 13 }
        var g = g
        g.translateBy(x: middle.x + size.width * 0.06 - eye.x, y: middle.y - eye.y * 0.55)
        let seen = size.width * 0.62, first = max(-1, Int(u) - 9), font = size.height * 0.076 * ts

        for i in first...max(first, Int(u.rounded(.down))) {
            let end = min(Double(i) + 1, u)
            guard end > Double(i) else { continue }
            var line = Path()
            line.move(to: point(n, Double(i)))
            for k in 1...14 { line.addLine(to: point(n, Double(i) + (end - Double(i)) * Double(k) / 14)) }
            let far = Double((head.x - point(n, Double(i)).x) / seen), fade = 1 - smooth((far - 0.25) * 1.35)
            guard fade > 0.02 else { continue }
            let tint = i % 2 == 0 ? accent : second
            g.stroke(line, with: .color(tint.opacity(0.22 * fade)), style: StrokeStyle(lineWidth: 17, lineCap: .round, lineJoin: .round))
            g.stroke(line, with: .color(tint.opacity(0.95 * fade)), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        }
        glow(g, head, 46, accent, 0.55)
        dot(g, head, 5.5, .white)

        let now = Int(u.rounded(.down))
        for i in max(0, first)...max(0, min(n.count - 1, now + 1)) {
            let w = n[i], sung = l.lines[w.line].words[w.word], age = t - sung.start
            guard age > -0.02 else { continue }
            let far = Double((head.x - w.at.x) / seen), fade = 1 - smooth((far - 0.30) * 1.45), here = age < max(0.25, sung.end - sung.start)
            guard fade > 0.02 else { continue }
            let pop = settle(land(age / 0.36)), ring = smooth(age / 0.9)
            if age < 0.9, m > 0 { g.stroke(Path(ellipseIn: CGRect(x: w.at.x, y: w.at.y, width: 0, height: 0).insetBy(dx: -10 - 34 * ring, dy: -10 - 34 * ring)), with: .color(accent.opacity(0.7 * m * (1 - ring))), lineWidth: 2.5 * (1 - ring)) }
            dot(g, w.at, 8 * pop, .white.opacity(fade))
            dot(g, w.at, 4.5 * pop, (here ? accent : second).opacity(fade))
            label(g, sung.text, at: CGPoint(x: w.at.x, y: w.at.y + (w.above ? -1 : 1) * (font * 0.80 + 8) + (1 - pop) * font * 0.3 * (w.above ? 1 : -1)), size: font,
                  color: here ? marked : .white, opacity: fade * smooth(age / 0.14) * (here ? 1 : Lettering.rest(0.88, plain)), scale: (0.72 + 0.28 * pop) * (here ? 1.06 : 1))
        }
    }

    // MARK: Stars: every line is a constellation, traced star by star

    func stars(_ g: GraphicsContext, _ l: Lyrics) {
        for i in 0..<90 {
            let x = chance(i, 11) * size.width, y = chance(i, 12) * size.height * 0.86, r = 0.7 + 1.5 * chance(i, 13)
            dot(g, CGPoint(x: x + sin(t * 0.05 + Double(i)) * 6 * m, y: y), r, .white.opacity(0.10 + 0.30 * pow(0.5 + 0.5 * sin(t * (0.6 + chance(i, 14)) + Double(i)), 2)))
        }
        for c in near(l.cards.map { ($0.start, $0.end) }) {
            let words = l.cards[c].words, n = words.count, life = t - words[0].start, gone = leaving(l.cards.map(\.start), c)
            guard gone < 1 else { continue }
            let kind = Int(chance(c, 3) * 4), flip: Double = chance(c, 4) > 0.5 ? 1 : -1, w = size.width * min(0.70, 0.26 + 0.085 * Double(n)), f = size.height * 0.050 * ts
            func star(_ i: Int) -> CGPoint {
                let k = n == 1 ? 0.5 : Double(i) / Double(n - 1), jitter = (chance(c * 31 + i, 5) - 0.5) * 0.07
                let shape = [0.16 - 0.5 * k * (1 - k) * 2.0, 0.13 * sin(k * 5.6), (i % 2 == 0 ? -0.10 : 0.11), 0.20 * (k - 0.5) - 0.14 * sin(k * .pi)][kind]
                return CGPoint(x: middle.x + (k - 0.5) * w, y: middle.y + (shape * flip + jitter) * size.height)
            }
            var g = g
            g.opacity = 1 - smooth(gone)
            let zoom = 1 + m * (-0.03 + 0.012 * life + 0.16 * smooth(gone))
            g.translateBy(x: middle.x, y: middle.y); g.scaleBy(x: zoom, y: zoom); g.translateBy(x: -middle.x, y: -middle.y)
            for i in 0..<n {
                let age = t - words[i].start, p = star(i)
                if i + 1 < n {
                    let q = star(i + 1), start = max(words[i].start + 0.05, words[i + 1].start - 0.7), k = smooth((t - start) / max(0.05, words[i + 1].start - start))
                    if k > 0 {
                        var link = Path(); link.move(to: p); link.addLine(to: CGPoint(x: p.x + (q.x - p.x) * k, y: p.y + (q.y - p.y) * k))
                        g.stroke(link, with: .color(second.opacity(0.28)), lineWidth: 8)
                        g.stroke(link, with: .color(.white.opacity(0.75)), lineWidth: 1.6)
                    }
                }
                guard age > 0 else { dot(g, p, 2, .white.opacity(0.35)); continue }
                let pop = settle(land(age / 0.4)), here = age < max(0.25, words[i].end - words[i].start), r = (here ? 17 : 11) * pop
                glow(g, p, r * 3.4, accent, here ? 0.75 : 0.35)
                var s = Path()
                for k in 0..<8 { let a = Double(k) * .pi / 4 - .pi / 2, d = k % 2 == 0 ? r : r * 0.20, v = CGPoint(x: p.x + cos(a) * d, y: p.y + sin(a) * d); k == 0 ? s.move(to: v) : s.addLine(to: v) }
                s.closeSubpath()
                g.fill(s, with: .color(.white))
                let up = i > 0 && i + 1 < n ? star(i - 1).y + star(i + 1).y > 2 * p.y : i % 2 == 0
                label(g, words[i].text, at: CGPoint(x: p.x, y: p.y + (up ? -1 : 1) * (f * 0.95 + 8)), size: f, color: here ? marked : .white, opacity: smooth(age / 0.16) * (here ? 1 : Lettering.rest(0.9, plain)), scale: 0.8 + 0.2 * pop, weight: .bold)
            }
        }
    }

    /// The card being sung and the one just leaving.
    private func near(_ spans: [(Double, Double)]) -> [Int] {
        guard let now = spans.lastIndex(where: { $0.0 <= t }) else { return [] }
        return now > 0 ? [now - 1, now] : [now]
    }
    /// 0 while a card is being sung, then 0-1 as the next one takes over.
    private func leaving(_ starts: [Double], _ c: Int) -> Double { c + 1 < starts.count ? clamp((t - starts[c + 1]) / 0.55) : 0 }

    // MARK: Web: a strand for every word, out from the middle

    func web(_ g: GraphicsContext, _ l: Lyrics) {
        let spokes = 12, reach = size.height * 0.40, turn = t * 0.018 * m
        func at(_ spoke: Double, _ r: Double) -> CGPoint { let a = spoke / Double(spokes) * 2 * .pi + turn; return CGPoint(x: middle.x + cos(a) * r * 1.42, y: middle.y + sin(a) * r) }
        for s in 0..<spokes { var p = Path(); p.move(to: middle); p.addLine(to: at(Double(s), reach * 1.25)); g.stroke(p, with: .color(.white.opacity(0.13)), lineWidth: 1) }
        for k in 1...7 {
            var p = Path()
            for s in 0...spokes { let a = at(Double(s), reach * 1.2 * Double(k) / 7); s == 0 ? p.move(to: a) : p.addQuadCurve(to: a, control: at(Double(s) - 0.5, reach * 1.2 * Double(k) / 7 * 0.90)) }
            g.stroke(p, with: .color(.white.opacity(0.10)), lineWidth: 1)
        }
        let f = size.height * 0.052 * ts
        for c in near(l.cards.map { ($0.start, $0.end) }) {
            let words = l.cards[c].words, gone = leaving(l.cards.map(\.start), c), from = Int(chance(c, 7) * Double(spokes))
            guard gone < 1 else { continue }
            for (i, w) in words.enumerated() {
                let age = t - w.start
                guard age > -0.25 else { continue }
                // Words go round in reading order, starting top left, so they are easy to follow.
                let place = Double(from % 2) * 0.5 + 7.4 + Double(i) * 10.5 / Double(max(words.count, 5)) - turn * Double(spokes) / (2 * .pi)
                let r = reach * (0.66 + 0.18 * Double(i % 2)), spin = settle(smooth((age + 0.25) / 0.45)), p = at(place, r * spin), here = age < max(0.25, w.end - w.start)
                var strand = Path(); strand.move(to: middle); strand.addQuadCurve(to: p, control: CGPoint(x: (middle.x + p.x) / 2, y: (middle.y + p.y) / 2 + 16 * (1 - spin) + 5))
                let k = 1 - smooth(gone)
                g.stroke(strand, with: .color(accent.opacity((here ? 0.35 : 0.16) * k)), lineWidth: 9)
                g.stroke(strand, with: .color((here ? accent : .white).opacity((here ? 1 : 0.6) * k)), lineWidth: here ? 2.6 : 1.5)
                guard age > 0 else { continue }
                let pop = settle(land(age / 0.36))
                dot(g, p, 6 * pop, .white.opacity(k))
                label(g, w.text, at: CGPoint(x: p.x, y: p.y + (p.y < middle.y ? -1 : 1) * f * 0.85), size: f, color: here ? marked : .white, opacity: smooth(age / 0.14) * k * (here ? 1 : Lettering.rest(0.9, plain)), scale: 0.76 + 0.24 * pop, weight: .bold)
            }
        }
        glow(g, middle, 40, accent, 0.5); dot(g, middle, 5, .white)
    }

    // MARK: Stack: three words, the one being sung as large as it fits

    func stack(_ g: GraphicsContext, _ l: Lyrics) {
        let words = l.lines.flatMap(\.words)
        guard let now = words.lastIndex(where: { $0.start <= t }) else { return }
        let age = t - words[now].start, k = settle(smooth(age / 0.30)), big = size.height * 0.21 * ts, landed = settle(land(age / 0.34))
        func fit(_ s: String, _ most: CGFloat) -> CGFloat { min(most, size.width * 0.72 / textWidth(s, 100) * 100) }
        for back in (0...3).reversed() where now - back >= 0 {
            let w = words[now - back], place = Double(back) - 1 + k           // 0 = sung now, 1 and 2 above it
            let fresh = back == 0, f = fit(w.text, big)
            let y = middle.y + size.height * 0.10 - place * size.height * 0.175 * ts + (fresh ? (1 - landed) * size.height * 0.10 : 0)
            label(g, w.text, at: CGPoint(x: middle.x, y: y), size: f, color: fresh ? marked : .white, opacity: fresh ? smooth(age / 0.10) : Lettering.rest(max(0, 1 - 0.42 * place), plain),
                  scale: fresh ? 0.86 + 0.14 * landed : max(0.3, 1 - 0.36 * place), blur: fresh ? 0 : max(0, place - 1.2) * 4)
        }
    }

    // MARK: Code: the song typed out as a program

    func code(_ g: GraphicsContext, _ l: Lyrics) {
        guard let now = l.lines.lastIndex(where: { $0.start <= t }) else { return }
        let f = size.height * 0.046 * ts, left = size.width * 0.15, row = f * 1.75
        let slide = settle(smooth((t - l.lines[now].start) / 0.28))
        for n in max(0, now - 4)...now {
            let y = middle.y + size.height * 0.06 + (Double(n - now) + 1 - slide) * row, dim = n == now ? 1 : max(0.12, 0.62 - 0.14 * Double(now - n))
            label(g, "\(n + 1)", at: CGPoint(x: left - f * 0.9, y: y), size: f * 0.62, color: .white, opacity: 0.35 * dim, anchor: .trailing, weight: .medium, design: .monospaced, shadow: false)
            var out = Text(""), cursor = true
            let words = l.lines[n].words.map { w in (w, String(w.text.filter { $0.isLetter || $0.isNumber || $0 == "'" || $0.unicodeScalars.allSatisfy { $0.properties.isGraphemeExtend } }).lowercased()) }.filter { !$0.1.isEmpty }
            for (i, (w, s)) in words.enumerated() {
                let typed = n < now ? s.count : Int((Double(s.count) * clamp((t - w.start) / max(0.08, min(0.28, w.end - w.start)))).rounded(.up))
                guard typed > 0, t >= w.start else { break }
                let last = i == words.count - 1, here = n == now && t < w.end
                if i > 0 { out = out + Text(last && words.count > 2 ? "(" : ".").foregroundColor(.white.opacity(0.5)) }
                out = out + Text(String(s.prefix(typed))).foregroundColor(here ? .white : plain ? .white.opacity(Lettering.rest(0.92, true))
                    : i == 0 ? accent : last && words.count > 2 ? accent.mix(with: .white, by: 0.45) : i % 2 == 0 ? second : .white.opacity(0.92))
                if last, typed == s.count { out = out + Text(words.count > 2 ? ");" : ";").foregroundColor(.white.opacity(0.5)); cursor = t < w.end + 0.6 || n == now }
            }
            if n == now, cursor, Int(t * 2.2) % 2 == 0 || t < (l.lines[n].end) { out = out + Text("▌").foregroundColor(accent) }
            var h = g
            h.opacity = dim
            h.addFilter(.shadow(color: .black.opacity(0.55), radius: 8))
            h.draw(out.font(.system(size: f, weight: Lettering.weight(.bold), design: .monospaced)), at: CGPoint(x: left, y: y), anchor: .leading)
        }
    }

    // MARK: Chat: every line is a message

    func chat(_ g: GraphicsContext, _ l: Lyrics) {
        guard let now = l.lines.lastIndex(where: { $0.start <= t }) else { return }
        let f = size.height * 0.036 * ts, wide = size.width * 0.46, left = middle.x - size.width * 0.27, right = middle.x + size.width * 0.27, pad = f * 0.72
        func mine(_ n: Int) -> Bool { (0...n).reduce(0) { $0 + (chance($1, 21) < 0.42 ? 1 : 0) } % 2 == 1 }
        func rows(_ n: Int) -> [[LyricWord]] {
            var out: [[LyricWord]] = [[]], x: CGFloat = 0
            for w in l.lines[n].words { let d = textWidth(w.text, f, .semibold) + f * 0.30; if x + d > wide - pad * 2, !out[out.count - 1].isEmpty { out.append([]); x = 0 }; out[out.count - 1].append(w); x += d }
            return out
        }
        let enter = settle(land((t - l.lines[now].start) / 0.34))
        var y = middle.y + size.height * 0.20
        for n in (max(0, now - 5)...now).reversed() {
            let r = rows(n), h = CGFloat(r.count) * f * 1.32 + pad * 1.1, w = r.map { $0.map { textWidth($0.text, f, .semibold) + f * 0.30 }.reduce(0, +) }.max()! + pad * 2 - f * 0.30, own = mine(n)
            let k = n == now ? enter : 1
            let box = CGRect(x: own ? right - w : left, y: y - h * k, width: w, height: h), fade = clamp((box.minY - size.height * 0.27) / (size.height * 0.14))
            y -= (h + (n > 0 && mine(n - 1) == own ? f * 0.28 : f * 0.70)) * (n == now ? settle(smooth((t - l.lines[now].start) / 0.26)) : 1)
            guard fade > 0.01 else { break }
            var c = g
            c.opacity = fade * (n == now ? smooth((t - l.lines[now].start) / 0.12) : 1)
            let corner = CGPoint(x: own ? box.maxX : box.minX, y: box.maxY)
            c.translateBy(x: corner.x, y: corner.y); c.scaleBy(x: 0.7 + 0.3 * k, y: 0.7 + 0.3 * k); c.translateBy(x: -corner.x, y: -corner.y)
            let last = n == now || mine(n + 1) != own, b = f * 0.95
            let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: b, bottomLeading: !own && last ? f * 0.22 : b, bottomTrailing: own && last ? f * 0.22 : b, topTrailing: b), style: .continuous)
            var s = c; s.addFilter(.shadow(color: .black.opacity(0.35), radius: 12, y: 4))
            s.fill(shape.path(in: box), with: own ? .linearGradient(Gradient(colors: [second, second.opacity(0.88)]), startPoint: box.origin, endPoint: CGPoint(x: box.minX, y: box.maxY)) : .color(Color(white: 0.17).opacity(0.94)))
            for (ri, words) in r.enumerated() {
                var x = box.minX + pad
                for v in words {
                    let age = t - v.start, p = settle(land(age / 0.26)), here = age >= 0 && t < v.end && n == now
                    label(c, v.text, at: CGPoint(x: x, y: box.minY + pad * 0.55 + (CGFloat(ri) + 0.5) * f * 1.32 - (here ? 2 : 0) + (1 - p) * 6), size: f, opacity: smooth(age / 0.10), anchor: .leading, weight: .semibold, shadow: false)
                    x += textWidth(v.text, f, .semibold) + f * 0.30
                }
            }
        }
    }
}

/// Words slam onto a wall that slowly turns.
private struct Wall: View {
    let painter: Painter, card: Int, lyrics: Lyrics
    var body: some View {
        if lyrics.cards.indices.contains(card) {
            let c = lyrics.cards[card], t = painter.t, size = painter.size
            let longest = c.rows.map { r in textWidth(r.map { c.words[$0].text }.joined(separator: " "), 100, .black) }.max() ?? 100
            let m = Lettering.motion, f = min(size.height * 0.20 * Lettering.size, size.width * min(0.9, 0.66 * Lettering.size) / longest * 100)
            let turn = (sin(t * 0.33) * 17 + (chance(card, 41) - 0.5) * 12) * m
            VStack(alignment: .leading, spacing: -f * 0.16) {
                ForEach(Array(c.rows.enumerated()), id: \.offset) { _, r in
                    HStack(spacing: f * 0.22) {
                        ForEach(Array(r), id: \.self) { i in
                            let age = t - c.words[i].start, k = land(age / 0.30), here = age >= 0 && t < c.words[i].end
                            Text(c.words[i].text.uppercased()).font(.system(size: f, weight: Lettering.weight(.black))).tracking(-f * 0.035)
                                .foregroundStyle(here ? painter.marked : .white)
                                .scaleEffect(age < 0 ? 1 : 1 + 1.1 * (1 - k) * m).opacity(smooth(age / 0.10) * (here ? 1 : Lettering.rest(1, painter.plain)))
                                .blur(radius: max(0, 1 - age / 0.14) * 8 * m)
                        }
                    }
                    .fixedSize()
                }
            }
            .shadow(color: .black.opacity(0.5), radius: 18, x: -turn * 0.5, y: 10)
            .rotation3DEffect(.degrees(turn), axis: (x: 0.18, y: 1, z: 0), perspective: 0.75)
            .rotationEffect(.degrees(sin(t * 0.21 + 1) * 2.2 * m))
            .frame(width: size.width, height: size.height)
            .offset(y: size.height * 0.03)
        }
    }
}
