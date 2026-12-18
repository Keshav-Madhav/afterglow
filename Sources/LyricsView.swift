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
    @Published var seen = true                              // false while nobody can see it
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
                if style == .words { WordsCard(card: l.cards[safe: state.card], word: state.word, accent: state.accent, size: size).id(state.card).transition(.card) }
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
    let card: Lyrics.Card?, word: Int, accent: Color, size: CGSize
    var body: some View {
        if let card {
            let longest = card.rows.map { r in r.map { card.words[$0].text.count }.reduce(0, +) + r.count - 1 }.max() ?? 1
            let font = min(size.height * 0.135, size.width * 0.80 / (CGFloat(max(longest, 5)) * 0.56))
            VStack(spacing: font * -0.06) {
                ForEach(Array(card.rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: font * 0.24) {
                        ForEach(Array(row), id: \.self) { i in
                            let here = i == word, sung = i < word
                            Text(card.words[i].text)
                                .font(.system(size: font, weight: .heavy))
                                .tracking(-font * 0.03)
                                .foregroundStyle(here ? accent : .white)
                                .opacity(here ? 1 : sung ? 0.94 : 0)
                                .scaleEffect(here || sung ? 1 : 0.82, anchor: .bottom)
                                .offset(y: here || sung ? 0 : font * 0.34)
                                .blur(radius: here || sung ? 0 : 7)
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
        let font = size.height * 0.060
        VStack(spacing: font * 0.55) {
            ForEach(max(0, line - 1)..<min(lines.count, max(0, line) + 3), id: \.self) { i in
                text(i).font(.system(size: font, weight: .bold)).tracking(-font * 0.015).multilineTextAlignment(.center)
                    .frame(maxWidth: size.width * 0.68)
                    .opacity(i == line ? 1 : i < line ? 0.22 : i == line + 1 ? 0.42 : 0.2)
                    .blur(radius: i == line ? 0 : i == line + 1 ? 0.6 : 1.6)
                    .scaleEffect(i == line ? 1 : 0.86)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: font)), removal: .opacity.combined(with: .offset(y: -font))))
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
    static var card: AnyTransition {
        .asymmetric(insertion: .identity, removal: .modifier(active: CardMove(y: -70, blur: 14, opacity: 0), identity: CardMove(y: 0, blur: 0, opacity: 1)))
    }
}
private extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
