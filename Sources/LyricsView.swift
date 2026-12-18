import Combine
import SwiftUI

/// Where the song is. Changes only when a word, line or card does, so nothing is redrawn in between.
final class LyricsState: ObservableObject {
    @Published var lyrics: Lyrics?
    private var speed = 0.0
    /// Moves the words of every line closer together or further apart.
    func pace(_ s: Double) {
        guard s != speed else { return }
        speed = s
        lyrics?.spread(speed: s)
    }
    func show(_ l: Lyrics?) { var l = l; l?.spread(speed: speed); lyrics = l }
    @Published private(set) var card = -1
    @Published private(set) var line = -1
    @Published private(set) var word = -1              // in the card
    @Published private(set) var lineWord = -1          // in the line
    @Published private(set) var showing = false
    @Published var accent = Color.white
    @Published var second = Color.white
    /// The accent is colourless or close to white (a grey or white cover), so it can't mark the sung word: that word is
    /// marked by brightness instead, full white with the others dimmed (`Lettering.rest`). No hue is brought in.
    @Published var plain = false
    @Published private(set) var seen = true                 // false while no screen shows them (see `shown(by:_:)`)
    private var seers: [ObjectIdentifier: Bool] = [:]
    /// Each screen's desktop, and the lock screen, says whether it shows the lyrics (nil: it is gone). They move while any
    /// one does: a screen whose desktop is covered must not stop them on the others.
    var seenBy: String { "\(seers.values.filter { $0 }.count)/\(seers.count)" }       // (for the trace)
    func shown(by who: AnyObject, _ on: Bool?) {
        seers[ObjectIdentifier(who)] = on
        let any = seers.isEmpty || seers.values.contains(true)
        if seen != any { seen = any }
    }
    @Published var song = ""
    var clock: () -> Double = { -1 }                        // where the song is, for the styles that draw every frame

    func clear() { if lyrics != nil || showing { lyrics = nil; showing = false; (card, line, word, lineWord) = (-1, -1, -1, -1) } }

    func update(at t: Double, active: Bool) {
        guard let l = lyrics, active else { if showing { showing = false }; return }
        let c = (l.cards.lastIndex { $0.start <= t }) ?? -1, n = (l.lines.lastIndex { $0.start <= t }) ?? -1
        let w = c < 0 ? -1 : (l.cards[c].words.lastIndex { $0.start <= t }) ?? -1
        let lw = n < 0 ? -1 : (l.lines[n].words.lastIndex { $0.start <= t }) ?? -1
        let on = c >= 0 && t < l.cards[c].end + 2.2                          // a long break clears the screen
        if c != card { card = c }
        if n != line { line = n }
        if w != word { word = w }
        if lw != lineWord { lineWord = lw }
        if on != showing { showing = on }
    }
}

struct LyricsView: View {
    @ObservedObject var state: LyricsState
    @ObservedObject var settings = Settings.shared
    var size: CGSize

    var body: some View {
        ZStack {
            if let l = state.lyrics, state.showing {
                let style = settings.lyricsStyle.chosen(for: state.song)
                if style == .words { WordsCard(card: l.cards[safe: state.card], word: state.word, accent: state.accent, plain: state.plain, size: size).id(state.card).transition(.card(Lettering.motion)) }
                else if style != .lines { LyricsScene(state: state, style: style, size: size).transition(.opacity) }
                else { Lines(lines: l.lines, line: state.line, word: state.lineWord, size: size).transition(.opacity) }
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(.spring(response: 0.5, dampingFraction: 0.86), value: state.card)
        .animation(.easeInOut(duration: 0.45), value: state.showing)
    }
}

/// Big words that land one at a time; the one being sung wears the cover's colour.
private struct WordsCard: View {
    let card: Lyrics.Card?, word: Int, accent: Color, plain: Bool, size: CGSize
    var body: some View {
        if let card {
            let longest = card.rows.map { r in r.map { card.words[$0].text.count }.reduce(0, +) + r.count - 1 }.max() ?? 1
            let s = Lettering.size, m = Lettering.motion
            let font = min(size.height * 0.135 * s, size.width * min(0.92, 0.80 * s) / (CGFloat(max(longest, 5)) * 0.56))
            VStack(spacing: font * -0.06) {
                ForEach(Array(card.rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: font * 0.24) {
                        ForEach(Array(row), id: \.self) { i in
                            let here = i == word, sung = i < word
                            Text(card.words[i].text)
                                .font(.system(size: font, weight: Lettering.weight(.heavy)))
                                .tracking(-font * 0.03)
                                .foregroundStyle(here && !plain ? accent : .white)
                                .opacity(here ? 1 : sung ? Lettering.rest(0.94, plain) : 0)
                                .scaleEffect(here || sung ? 1 : 1 - 0.18 * m, anchor: .bottom)
                                .offset(y: here || sung ? 0 : font * 0.34 * m)
                                .blur(radius: here || sung ? 0 : 7 * m)
                                .animation(.spring(response: 0.34, dampingFraction: 0.72), value: word)
                        }
                    }
                    .fixedSize()
                }
            }
            .shadow(color: .black.opacity(0.35), radius: font * 0.14, y: font * 0.03)
        }
    }
}

/// The line being sung, lighting up word by word, with the next one waiting below.
private struct Lines: View {
    let lines: [LyricLine], line: Int, word: Int, size: CGSize
    var body: some View {
        let font = size.height * 0.060 * Lettering.size, m = Lettering.motion
        VStack(spacing: font * 0.55) {
            ForEach(max(0, line - 1)..<min(lines.count, max(0, line) + 3), id: \.self) { i in
                text(i).font(.system(size: font, weight: Lettering.weight(.bold))).tracking(-font * 0.015).multilineTextAlignment(.center)
                    .frame(maxWidth: size.width * 0.68)
                    .opacity(i == line ? 1 : i < line ? 0.22 : i == line + 1 ? 0.42 : 0.2)
                    .blur(radius: (i == line ? 0 : i == line + 1 ? 0.6 : 1.6) * m)
                    .scaleEffect(i == line ? 1 : 1 - 0.14 * m)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: font * m)), removal: .opacity.combined(with: .offset(y: -font * m))))
            }
        }
        .shadow(color: .black.opacity(0.45), radius: 14, y: 2)
        .animation(.spring(response: 0.55, dampingFraction: 0.88), value: line)
        .animation(.easeOut(duration: 0.22), value: word)
    }
    private func text(_ i: Int) -> Text {
        lines[i].words.enumerated().reduce(Text("")) { t, w in
            t + Text((w.offset > 0 ? " " : "") + w.element.text).foregroundColor(.white.opacity(i != line || w.offset <= word ? 1 : 0.34))
        }
    }
}

private struct CardMove: ViewModifier {
    let y: CGFloat, blur: CGFloat, opacity: Double
    func body(content: Content) -> some View { content.offset(y: y).blur(radius: blur).opacity(opacity) }
}
private extension AnyTransition {
    static func card(_ m: Double) -> AnyTransition {
        .asymmetric(insertion: .identity, removal: .modifier(active: CardMove(y: -70 * m, blur: 14 * m, opacity: 0), identity: CardMove(y: 0, blur: 0, opacity: 1)))
    }
}
private extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

/// The reader's own choices for lyrics (size, weight, motion), which every style applies the same way.
enum Lettering {
    static var size: CGFloat { CGFloat(Settings.shared.lyricsSize) }
    /// 1 as designed, 0.4 calm, 0 still: how much of a word's landing, slam or sway is shown.
    static var motion: Double { switch Settings.shared.lyricsMotion { case .lively: 1; case .calm: 0.4; case .still: 0 } }
    /// A value that runs from 0 to 1 as a word arrives (a pop, a slide), with only `motion` of its travel left.
    static func settle(_ k: Double) -> Double { 1 - motion * (1 - k) }
    /// How strong a word that isn't the sung one is drawn: as each style has it, or (`plain`: the accent can't mark the
    /// sung word) at most 55%, so the sung word, full white, stands out by brightness.
    static func rest(_ opacity: Double, _ plain: Bool) -> Double { plain ? min(opacity, 0.55) : opacity }

    private static var steps: Int { switch Settings.shared.lyricsWeight { case .bold: 0; case .regular: 2; case .light: 4 } }
    private static let ladder: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
    private static let nsLadder: [NSFont.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
    static func weight(_ w: Font.Weight) -> Font.Weight { ladder[max(1, (ladder.firstIndex(of: w) ?? 6) - steps)] }
    static func weight(_ w: NSFont.Weight) -> NSFont.Weight { nsLadder[max(1, (nsLadder.firstIndex(of: w) ?? 6) - steps)] }
    static func nsWeight(_ w: Font.Weight) -> NSFont.Weight { nsLadder[max(1, (ladder.firstIndex(of: w) ?? 6) - steps)] }
}
