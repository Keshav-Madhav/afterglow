import Foundation

struct LyricWord: Equatable { var text: String, start: Double, end: Double }
struct LyricLine: Equatable { var words: [LyricWord], start: Double; var end: Double { words.last?.end ?? start } }

struct Lyrics: Equatable {
    /// What the Words style shows at once: a few short rows of big words.
    struct Card: Equatable { var words: [LyricWord], rows: [Range<Int>]; var start: Double { words[0].start }; var end: Double { words[words.count - 1].end } }
    var lines: [LyricLine] = [], cards: [Card] = []
    /// How long this singer usually takes per unit of `weight`, judged by the gaps between lines.
    private(set) var pace = 0.3
    private var length = 0.0, timed: [Bool] = []                // lines whose file gives every word its own time

    /// Shares the time of every line out over its words, by how long each takes to say. The last word of a line is
    /// the one singers hold, so the others are done a little before the line is, and it keeps the rest.
    /// `speed`: -1 slower to 1 quicker, 0 as singers usually are.
    mutating func spread(speed: Double = 0) {
        let fill = 0.87 - 0.12 * min(1, max(-1, speed))
        for n in lines.indices where !(n < timed.count && timed[n]) {
            let start = lines[n].start, next = n + 1 < lines.count ? lines[n + 1].start : (length > start ? length : start + 8)
            let weights = lines[n].words.map { Lyrics.weight($0.text) }, all = weights.reduce(0, +)
            let most = all * pace * 1.7, sung = min((next - start) * fill, most * fill / 0.95)           // only a long break stays empty
            var at = start
            for w in lines[n].words.indices { lines[n].words[w].start = at; at += sung * weights[w] / all; lines[n].words[w].end = at }
            lines[n].words[weights.count - 1].end = max(at, start + min((next - start) * 0.95, most))
        }
        makeCards()
    }

    private mutating func makeCards() { cards = lines.flatMap(Lyrics.cards) }

    /// Reads the LRC format: "[01:23.45] words", and "<01:23.45>" before single words where a file has them.
    init?(lrc: String, length: Double) {
        func seconds(_ s: Substring) -> Double? {
            let p = s.split(separator: ":")
            guard p.count == 2, let m = Double(p[0]), let x = Double(p[1]) else { return nil }
            return m * 60 + x
        }
        var raw: [(at: Double, text: String)] = []
        for line in lrc.split(whereSeparator: \.isNewline) {
            var rest = line[...], times: [Double] = []
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                if let t = seconds(rest[rest.index(after: rest.startIndex)..<close]) { times.append(t) }
                rest = rest[rest.index(after: close)...]
            }
            for t in times { raw.append((t, rest.trimmingCharacters(in: .whitespaces))) }
        }
        raw.sort { $0.at < $1.at }
        for (i, r) in raw.enumerated() where !r.text.isEmpty && r.text != "♪" {
            let next = i + 1 < raw.count ? raw[i + 1].at : (length > r.at ? length : r.at + 6)
            let words = Lyrics.words(r.text, from: r.at, to: max(next, r.at + 0.3), seconds: seconds)
            if !words.isEmpty { lines.append(LyricLine(words: words, start: words[0].start)); timed.append(words.count > 1 && words.last!.start > words[0].start) }
        }
        guard lines.count > 2 else { return nil }
        // The usual pace: lines that run straight into the next one show how fast the singer goes.
        let each = zip(lines, lines.dropFirst()).map { ($1.start - $0.start) / $0.words.reduce(0) { $0 + Lyrics.weight($1.text) } }.sorted()
        pace = min(max(each[Int(Double(each.count) * 0.4)], 0.10), 1.2)
        self.length = length
        spread()
    }

    /// The same words with every line moved by its own amount.
    func shifted(by d: [Double]) -> Lyrics {
        var l = self
        for i in l.lines.indices where i < d.count {
            l.lines[i].start += d[i]
            for w in l.lines[i].words.indices { l.lines[i].words[w].start += d[i]; l.lines[i].words[w].end += d[i] }
        }
        l.makeCards()
        return l
    }

    private static func words(_ text: String, from: Double, to: Double, seconds: (Substring) -> Double?) -> [LyricWord] {
        if text.contains("<"), text.contains(">") {                       // timed word by word
            var out: [LyricWord] = [], at = from
            for part in text.split(separator: "<", omittingEmptySubsequences: true) {
                guard let close = part.firstIndex(of: ">"), let t = seconds(part[..<close]) else { continue }
                at = t
                let w = part[part.index(after: close)...].trimmingCharacters(in: .whitespaces)
                if !out.isEmpty, out[out.count - 1].end > at { out[out.count - 1].end = at }
                if !w.isEmpty { out.append(LyricWord(text: w, start: at, end: to)) }
            }
            if !out.isEmpty { return out }
        }
        return text.split(separator: " ").map { LyricWord(text: String($0), start: from, end: to) }             // timed later, once the pace is known
    }

    static func syllables(_ w: String) -> Int {
        var n = 0, inVowel = false
        let s = w.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        for c in s { let v = "aeiouy".contains(c); if v, !inVowel { n += 1 }; inVowel = v }
        let bare = s.filter { $0.isLetter }
        if n > 1, bare.hasSuffix("e"), !bare.hasSuffix("le") { n -= 1 }
        return n > 0 ? n : max(1, w.filter(\.isLetter).count * 2 / 3)        // scripts without Latin vowels
    }
    /// How long a word takes to sing, in syllables, plus a little for the step to the next word.
    static func weight(_ w: String) -> Double { Double(syllables(w)) + 0.35 }

    private static func cards(_ line: LyricLine) -> [Card] {
        var out: [Card] = [], words: [LyricWord] = [], rows: [Range<Int>] = [], from = 0, letters = 0
        func closeRow() { if words.count > from { rows.append(from..<words.count); from = words.count; letters = 0 } }
        func closeCard() { closeRow(); if !words.isEmpty { out.append(Card(words: words, rows: rows)) }; (words, rows, from, letters) = ([], [], 0, 0) }
        for w in line.words {
            if letters > 0, letters + w.text.count > 15 { closeRow() }
            if rows.count == 3 { closeCard() }
            words.append(w)
            letters += w.text.count + 1
        }
        closeCard()
        // A card with one lonely word reads badly: give it one from the card before.
        if out.count > 1, out[out.count - 1].words.count == 1, out[out.count - 2].words.count > 3 {
            let moved = out[out.count - 2].words.removeLast()
            out[out.count - 2].rows = out[out.count - 2].rows.compactMap { let r = $0.clamped(to: 0..<out[out.count - 2].words.count); return r.isEmpty ? nil : r }
            out[out.count - 1].words.insert(moved, at: 0)
            out[out.count - 1].rows = [0..<1, 1..<2]
        }
        return out
    }
}

/// Finds timed lyrics at LRCLIB, a free community database. Sends the title, artist, album and length of the
/// song, nothing else, and keeps nothing on disk. "Lyrics" in the panel turns it off.
final class LyricsFinder {
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.httpAdditionalHeaders = ["User-Agent": "Afterglow"]
        c.timeoutIntervalForRequest = 12
        return URLSession(configuration: c)
    }()
    private var known: [String: Lyrics?] = [:], order: [String] = [], task: Task<Void, Never>?

    private struct Entry: Decodable { var id: Int?; var trackName, artistName, syncedLyrics: String?; var duration: Double? }

    func find(_ t: Track, done: @escaping (Lyrics?) -> Void) {
        task?.cancel()
        if let k = known[t.name] { return done(k) }
        task = Task { @MainActor in
            var answer: Lyrics?, failed = true
            for attempt in 0..<2 where failed && !Task.isCancelled {
                if attempt > 0 { try? await Task.sleep(for: .seconds(4)) }
                do { answer = try await self.look(t); failed = false } catch {}
            }
            guard !Task.isCancelled else { return }
            if !failed {
                self.known[t.name] = .some(answer)
                self.order.append(t.name)
                if self.order.count > 12 { self.known[self.order.removeFirst()] = nil }
            }
            done(answer)
        }
    }

    /// The database often has a song a dozen times, and some of those are timed to another recording, such as
    /// the music video. So no single entry is trusted: the timing most of them agree on wins.
    private static func agreed(_ all: [Entry], title: String, artist: String, length: Double) -> Lyrics? {
        let people = CoverFinder.names(artist)
        var seen = Set<String>()
        let found: [Lyrics] = all.compactMap { e in
            guard let s = e.syncedLyrics, !s.isEmpty, CoverFinder.bare(e.trackName ?? "") == CoverFinder.bare(title),
                  !CoverFinder.names(e.artistName ?? "").isDisjoint(with: people), length == 0 || abs((e.duration ?? 0) - length) <= 3,
                  seen.insert("\(e.id ?? 0)").inserted, let l = Lyrics(lrc: s, length: length) else { return nil }
            return length > 0 && l.lines[l.lines.count - 1].start > length + 0.5 ? nil : l               // sung after the end: another recording
        }
        func agree(_ a: Lyrics, _ b: Lyrics) -> Bool {
            let (x, y) = (a.lines, b.lines)
            return abs(x[0].start - y[0].start) < 0.8 && abs(x[x.count - 1].start - y[y.count - 1].start) < 1.6
        }
        let camps = found.map { a in found.filter { agree(a, $0) } }
        guard let camp = camps.max(by: { $0.count < $1.count }), let first = camp.first else { return nil }
        // Within the camp, take the middle of everyone's time for each line: that evens out sloppy tapping.
        let same = camp.filter { $0.lines.count == first.lines.count }
        guard same.count > 2 else { return first }
        let shift = first.lines.indices.map { i -> Double in
            let times = same.map { $0.lines[i].start }.sorted()
            return times[times.count / 2] - first.lines[i].start
        }
        return first.shifted(by: shift.map { abs($0) < 1 ? $0 : 0 })
    }

    func look(_ t: Track) async throws -> Lyrics? {
        func ask(_ path: String, _ q: [(String, String)]) async throws -> Data? {
            var u = URLComponents(string: "https://lrclib.net/api/" + path)!
            u.queryItems = q.filter { !$0.1.isEmpty }.map { .init(name: $0.0, value: $0.1) }
            let (data, r) = try await session.data(from: u.url!)
            let code = (r as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 { return nil }
            guard code == 200 else { throw Failure("lyrics: \(code)") }
            return data
        }
        for (title, artist) in CoverFinder.readings(t) {
            let first = artist.components(separatedBy: CharacterSet(charactersIn: ",&")).first?.trimmingCharacters(in: .whitespaces) ?? artist
            var all: [Entry] = []
            if let d = try await ask("search", [("track_name", title), ("artist_name", first)]) { all = (try? JSONDecoder().decode([Entry].self, from: d)) ?? [] }
            if t.length > 0, !t.album.isEmpty,
               let d = try await ask("get", [("track_name", title), ("artist_name", artist), ("album_name", t.album), ("duration", "\(t.length)")]),
               let e = try? JSONDecoder().decode(Entry.self, from: d) { all.append(e) }
            if let l = LyricsFinder.agreed(all, title: title, artist: artist, length: Double(t.length)) { return l }
        }
        return nil
    }
}
