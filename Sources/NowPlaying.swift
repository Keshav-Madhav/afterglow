import Foundation

struct Track: Equatable {
    var title = "", artist = "", album = "", app = "", artKey = ""
    var playing = false
    var length = 0                                  // seconds, 0 when unknown
    var at = 0.0, when = 0.0, rate = 1.0             // it was at `at` seconds at the unix time `when`
    var canSeek = false                             // the helper can pass on a seek (Full Screen's progress line scrubs)
    /// Browsers say where they are a little late, always by the same amount. Measured with clicks (`--check clicks`):
    /// Zen 0.525 s, Chrome 0.307 s, a native player 0.006 s. Others of the same family are taken to be alike.
    var reportsLate: Double {
        let a = app.lowercased()
        if ["zen-browser", "mozilla", "waterfox", "librewolf", "floorp"].contains(where: a.contains) { return 0.525 }
        if ["google.chrome", "chromium", "brave", "edgemac", "thebrowser", "vivaldi", "operasoftware", "youtube-music"].contains(where: a.contains) { return 0.307 }
        return 0
    }
    var name: String { title + "\n" + artist }
}

/// Runs the small helper in Helper/nowplaying.m and reads its lines.
final class NowPlaying {
    var onChange: ((Track, Data?) -> Void)?        // artwork is passed only when it is new
    private let library: String
    private var process: Process?
    private var leash: Pipe?                        // closing this ends the helper
    private var pending = Data()
    private var stopped = false
    private var failures = 0

    private static let script = """
    require DynaLoader; my $h = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error(); \
    my $s = DynaLoader::dl_find_symbol($h, 'nowplaying_run') or die; \
    DynaLoader::dl_install_xsub('main::run', $s); run();
    """

    init(library: String) { self.library = library }

    func start() {
        stopped = false
        if let t = NowPlaying.testTrack { return pretend(t) }
        guard process == nil else { return }
        let p = Process(), out = Pipe(), hold = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", NowPlaying.script, library]
        p.environment = [:]
        p.standardInput = hold
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        pending = Data()
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.take(d) }
        }
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.ended() } }
        do { try p.run() } catch { ended(); return }
        process = p
        leash = hold
    }

    /// For testing without playing anything: `-testTrack "<title>|<artist>"` stands in for what's playing (the helper isn't
    /// started; with no album nothing is looked up), and SIGUSR2 pauses or resumes it. Unset, nothing changes.
    private static let testTrack = UserDefaults.standard.string(forKey: "testTrack")
    private var toggle: DispatchSourceSignal?
    private func pretend(_ spec: String) {
        guard toggle == nil else { return }
        let parts = spec.components(separatedBy: "|")
        var t = Track(title: parts[0], artist: parts.count > 1 ? parts[1] : "", playing: true, at: 0, when: Date().timeIntervalSince1970)
        signal(SIGUSR2, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
        s.setEventHandler { [weak self] in
            t.at += t.playing ? Date().timeIntervalSince1970 - t.when : 0
            (t.playing, t.when) = (!t.playing, Date().timeIntervalSince1970)
            self?.onChange?(t, nil)
        }
        s.resume()
        toggle = s
        DispatchQueue.main.async { [weak self] in self?.onChange?(t, nil) }
    }

    func stop() {
        stopped = true
        try? leash?.fileHandleForWriting.close()
        process?.terminate()
        process = nil
    }

    enum Command: Equatable { case playPause, next, back, skip(Int), seek(Double) }
    func send(_ c: Command) {
        let line: String
        switch c {
        case .playPause: line = "play"
        case .next: line = "next"
        case .back: line = "back"
        case .skip(let s): line = "skip \(s)"
        case .seek(let s): guard s.isFinite else { return }; line = String(format: "seek %.2f", max(0, s))
        }
        guard process?.isRunning == true else { return }
        try? leash?.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    private func ended() {
        process = nil
        guard !stopped else { return }
        failures += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + min(60, pow(2, Double(failures)))) { [weak self] in
            guard let self, !self.stopped, self.process == nil else { return }
            self.start()
        }
    }

    /// One line from the helper. Each field is read on its own, and a flag may come as true/false or as a number: one odd
    /// field must never cost the whole line (1.2.0's helper wrote canSeek as 1, the strict decoder threw, and every line
    /// was dropped: nothing ever played).
    struct Line: Decodable {
        var title, artist, album, app, artKey: String?
        var playing, canSeek: Bool?
        var length: Int?
        var at, when, rate: Double?
        var art: Data?
        private enum K: String, CodingKey { case title, artist, album, app, artKey, playing, canSeek, length, at, when, rate, art }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            func text(_ k: K) -> String? { try? c.decodeIfPresent(String.self, forKey: k) }
            func number(_ k: K) -> Double? { try? c.decodeIfPresent(Double.self, forKey: k) }
            func flag(_ k: K) -> Bool? { (try? c.decodeIfPresent(Bool.self, forKey: k)) ?? number(k).map { $0 != 0 } }
            title = text(.title); artist = text(.artist); album = text(.album); app = text(.app); artKey = text(.artKey)
            playing = flag(.playing); canSeek = flag(.canSeek)
            length = number(.length).map { Int($0) }
            at = number(.at); when = number(.when); rate = number(.rate)
            art = try? c.decodeIfPresent(Data.self, forKey: .art)
        }
        static func read(_ data: Data) -> Line? { try? JSONDecoder().decode(Line.self, from: data) }
    }

    private func take(_ data: Data) {
        pending.append(data)
        while let end = pending.firstIndex(of: 10) {
            let line = pending[pending.startIndex..<end]
            pending = Data(pending[pending.index(after: end)...])
            guard let l = Line.read(Data(line)) else { continue }
            failures = 0
            onChange?(Track(title: l.title ?? "", artist: l.artist ?? "", album: l.album ?? "", app: l.app ?? "",
                            artKey: l.artKey ?? "", playing: l.playing ?? false, length: l.length ?? 0,
                            at: l.at ?? 0, when: l.when ?? 0, rate: l.rate ?? 1, canSeek: l.canSeek ?? false), l.art)
        }
    }
}
