import AppKit
import ImageIO

/// Finds the original cover of a song in Apple's public music catalogue.
///
/// This is the only part of Afterglow that uses the network. It sends a song's title and artist to
/// itunes.apple.com and downloads the picture from Apple's image servers (mzstatic.com). No account, key,
/// cookie or identifier goes with it, and nothing is kept on disk. "Sharp covers from Apple" turns it off.
final class CoverFinder {
    struct Found { let url: URL, data: Data }
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.httpAdditionalHeaders = ["User-Agent": "Afterglow"]
        c.timeoutIntervalForRequest = 8
        return URLSession(configuration: c)
    }()
    private var known: [String: Found?] = [:], order: [String] = []      // the last few songs, so a repeat asks nothing
    private var task: Task<Void, Never>?
    private(set) var requests = 0                                        // sent so far, for -trace

    /// Calls back on the main thread, with nil when there is no certain match.
    func find(_ t: Track, done: @escaping (Found?) -> Void) {
        task?.cancel()
        if let k = known[t.name] { return done(k) }
        task = Task { @MainActor in
            var answer: Found?, failed = true
            for attempt in 0..<2 where failed && !Task.isCancelled {
                if attempt > 0 { try? await Task.sleep(for: .seconds(3)) }
                do { answer = try await self.look(t); failed = false } catch {}
            }
            guard !Task.isCancelled else { return }
            if !failed { self.remember(t.name, answer) }
            done(answer)
        }
    }

    private func remember(_ name: String, _ f: Found?) {
        known[name] = .some(f)
        order.append(name)
        if order.count > 12 { known[order.removeFirst()] = nil }
    }

    /// Videos, podcasts and the like are nobody's business: only what is clearly music is looked up. A browser
    /// doesn't say which site is playing, so a song without an album needs another sign, a square cover:
    /// videos have wide ones. (Chrome makes every cover square, so there it says nothing.)
    static func isSong(_ t: Track, cover: Data?) -> Bool {
        guard !t.title.isEmpty, !t.artist.isEmpty else { return false }
        if saysSong(t) || UserDefaults.standard.bool(forKey: "allMusic") { return true }          // for testing: -allMusic YES
        guard let cover, t.app != "com.google.Chrome", let s = size(cover), s.height >= 200 else { return false }
        return abs(s.width - s.height) <= s.height * 0.02
    }

    static func saysSong(_ t: Track) -> Bool {
        if !t.album.isEmpty || ["com.apple.Music", "com.spotify.client", "com.github.th-ch.youtube-music"].contains(t.app) { return true }
        let words = ["official video", "official music video", "official audio", "music video", "lyric", "visualizer", "remaster", "(audio)", "feat.", "ft."]
        let title = t.title.lowercased()
        if t.artist.hasSuffix(" - Topic") || t.artist.hasSuffix("VEVO") || words.contains(where: title.contains) { return true }
        // "(ft Someone", "[feat Someone": a featured artist without the dot (measured on YouTube, 2026-12-22)
        if title.range(of: #"[\(\[]\s*(ft|feat)\.?\s"#, options: .regularExpression) != nil { return true }
        // An artist's own channel naming the song "Artist - Song" (the channel is the artist)
        let artist = t.artist.lowercased()
        return artist.count >= 2 && title.hasPrefix(artist + " - ")
    }

    // MARK: matching

    struct Song: Decodable {
        var trackName, artistName, collectionName, collectionArtistName, artworkUrl100: String?
    }
    private struct Reply: Decodable { let results: [Song] }

    @MainActor func look(_ t: Track) async throws -> Found? {
        let here = Locale.current.region?.identifier ?? "US"
        for (title, artist) in CoverFinder.readings(t) {
            for country in here == "US" ? ["US"] : [here, "US"] {
                var u = URLComponents(string: "https://itunes.apple.com/search")!
                u.queryItems = [.init(name: "term", value: "\(artist) \(title)"), .init(name: "entity", value: "song"),
                                .init(name: "limit", value: "15"), .init(name: "country", value: country)]
                requests += 1
                let (data, r) = try await session.data(from: u.url!)
                guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("search refused") }
                let songs = try JSONDecoder().decode(Reply.self, from: data).results
                guard let best = CoverFinder.best(songs, title: title, artist: artist, album: t.album), let small = best.artworkUrl100,
                      let url = URL(string: small.replacingOccurrences(of: "100x100bb", with: "2000x2000bb")),
                      url.scheme == "https", url.host?.hasSuffix(".mzstatic.com") == true else { continue }
                let (image, r2) = try await session.data(from: url)
                guard (r2 as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("cover refused") }
                return Found(url: url, data: image)
            }
        }
        return nil
    }

    /// The song as given, and for videos named "Artist - Song" also that reading.
    static func readings(_ t: Track) -> [(title: String, artist: String)] {
        let artist = t.artist.replacingOccurrences(of: " - Topic", with: "").replacingOccurrences(of: "VEVO", with: "")
        var out = [(clean(t.title), artist)]
        let parts = clean(t.title).components(separatedBy: " - ")
        if parts.count == 2 { out.append((parts[1], parts[0])) }
        return out.filter { !$0.0.isEmpty && !$0.1.isEmpty }
    }

    /// Drops what video sites add: "(Official Video)", "[4K]", "ft. Someone", "(2022 Remaster)".
    static func clean(_ s: String) -> String {
        var s = s.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*(official|video|audio|lyric|visuali|remaster|feat|ft\.|\bhd\b|4k|\bmv\b)[^\)\]]*[\)\]]"#, with: "",
                                       options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\s*[\(\[]from\s[^\)\]]*[\)\]]?"#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\s+(feat\.|ft\.|featuring)\s.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\s+-\s+[^-]*remaster[^-]*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func bare(_ s: String) -> String {
        let b = plain(clean(s).replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression))
        return b.isEmpty ? plain(s) : b
    }

    static func plain(_ s: String) -> String {
        let f = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).replacingOccurrences(of: "&", with: " and ")
        return f.map { $0.isLetter || $0.isNumber ? $0 : " " }.reduce(into: "") { $0.append($1) }.split(separator: " ").joined(separator: " ")
    }

    /// "Mithoon, Arijit Singh" and "Mithoon & Arijit Singh" are the same people.
    static func names(_ s: String) -> Set<String> {
        let split = s.replacingOccurrences(of: #"\s*(,|;|/|&|\+|\s(and|x|feat\.?|ft\.?|with)\s)\s*"#, with: "\u{1}", options: [.regularExpression, .caseInsensitive])
        return Set(split.components(separatedBy: "\u{1}").map(plain).filter { !$0.isEmpty })
    }

    /// "NEIGHBORS - Single", "Aashiqui 2 (Original Motion Picture Soundtrack)" and "Halo (Deluxe)", without the extras.
    static func cleanAlbum(_ s: String) -> String {
        plain(s.replacingOccurrences(of: #"\s+-\s+(single|ep)$|\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: [.regularExpression, .caseInsensitive]))
    }

    private static let versions = ["live", "remix", "karaoke", "instrumental", "cover", "tribute", "acoustic", "sped up", "slowed", "nightcore", "8d", "piano", "lullaby", "workout", "demo", "reverb"]

    static func best(_ songs: [Song], title: String, artist: String, album given: String) -> Song? {
        let wantTitle = plain(title), people = names(artist), wantAlbum = cleanAlbum(given)
        guard !wantTitle.isEmpty, !people.isEmpty else { return nil }
        func score(_ s: Song) -> Int {
            let name = plain(clean(s.trackName ?? "")), by = names(s.artistName ?? ""), on = cleanAlbum(s.collectionName ?? "")
            // The artist has to agree, and then either the title, or the album: that is the same cover.
            guard !by.isDisjoint(with: people) else { return 0 }
            let album = !wantAlbum.isEmpty && on == wantAlbum
            // Whole titles, give or take what is in brackets: "Tum Hi Ho" is not "Tum Hi Ho Bandhu".
            let sameTitle = name == wantTitle || CoverFinder.bare(s.trackName ?? "") == CoverFinder.bare(title)
            guard sameTitle || album else { return 0 }
            var n = 10 + (name == wantTitle ? 6 : 0) + (by == people ? 4 : 0) + (album ? 12 : 0)
            if !album, !wantAlbum.isEmpty, !on.isEmpty, on.hasPrefix(wantAlbum) || wantAlbum.hasPrefix(on) { n += 8 }
            let asked = " " + wantTitle + " " + plain(given) + " "
            let got = " " + plain(s.trackName ?? "") + " " + plain(s.collectionName ?? "") + " "
            for v in versions where got.contains(" \(v) ") != asked.contains(" \(v) ") { n -= 9 }
            if let c = s.collectionArtistName, names(c).isDisjoint(with: by) { n -= 5 }     // a compilation wears someone else's cover
            return n
        }
        guard let top = songs.max(by: { score($0) < score($1) }), score(top) >= 10 else { return nil }
        return top
    }

    // MARK: comparing covers

    static func size(_ d: Data) -> CGSize? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return CGSize(width: w, height: h)
    }

    /// Short side in pixels, read from the file header only.
    static func pixels(_ d: Data) -> Int { size(d).map { Int(min($0.width, $0.height)) } ?? 0 }

    static func small(_ d: Data, _ side: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
                                                          kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
    }

    /// Whether two files show the same picture, at whatever sizes.
    static func alike(_ a: Data, _ b: Data) -> Bool {
        func grid(_ d: Data) -> [Float]? {
            guard let i = small(d, 64), let sq = i.cropping(to: CGRect(x: (i.width - min(i.width, i.height)) / 2, y: (i.height - min(i.width, i.height)) / 2,
                                                                       width: min(i.width, i.height), height: min(i.width, i.height))) else { return nil }
            var px = [UInt8](repeating: 0, count: 12 * 12 * 4)
            guard let c = CGContext(data: &px, width: 12, height: 12, bitsPerComponent: 8, bytesPerRow: 48, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            c.interpolationQuality = .high
            c.draw(sq, in: CGRect(x: 0, y: 0, width: 12, height: 12))
            return px.enumerated().filter { $0.offset % 4 != 3 }.map { Float($0.element) / 255 }
        }
        guard let x = grid(a), let y = grid(b) else { return false }
        return zip(x, y).reduce(Float(0)) { $0 + abs($1.0 - $1.1) } / Float(x.count) < 0.085
    }
}
