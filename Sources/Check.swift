import AVFoundation
import AppKit
import Metal
import SwiftUI

/// `Afterglow --check render <cover> <out.png> [key=value ...]` draws one frame to a file.
/// `Afterglow --check film <cover or none> <sound> <seconds> [key=value ...]` runs the whole scene over a song, off screen,
/// and writes raw BGRA frames to stdout, for ffmpeg.
/// `Afterglow --check panel` shows the settings panel in a plain window for five seconds.
/// `Afterglow --check buttons` clicks every playback button in the player and prints what it asked for.
/// `Afterglow --check settings` runs the app and switches every setting live (play something first).
/// `Afterglow --check beats` runs the beat finder on made-up music.
/// `Afterglow --check lock <cover>` shows the lock screen's contents in a plain window for six seconds (-lockTouch YES, -lockType YES).
/// `Afterglow --check notch` prints, for nine seconds, where it sees the notch or Vorssaint's island.
/// `Afterglow --check align <seconds>` listens to the song that is playing and measures how early or late its lyrics are.
/// `Afterglow --check clicks <seconds>` measures how late a player's reported position is, while it plays a click every three seconds.
/// `Afterglow --check words` shows where in a ten-second line each word lands, at three speeds.
/// `Afterglow --check position` checks that it knows where a song is through changes, pauses and late reports.
/// `Afterglow --check songs` checks what counts as a song and may be looked up.
/// `Afterglow --check lyrics <artist> <title> <album> <seconds>` says whether timed lyrics are found (not the words).
/// `Afterglow --check cover <artist> <title> [album]` looks a cover up and says what it found.
/// `Afterglow --check song <file>...` prints the beats it finds in sound files, played four times over.
/// `Afterglow --check sound <seconds>` listens to this Mac's sound and prints what it hears.
/// `Afterglow --check lettering <seconds> <out.png>` draws a made-up song's lyrics at that moment to a file, in the style
/// and lettering of `-lyricsStyle`, `-lyricsSize`, `-lyricsWeight` and `-lyricsMotion` (nothing is saved).
/// `Afterglow --check move` moves made-up settings between two scratch domains as 1.1 moves them from local.afterglow.
/// The offline checks keep their settings in a scratch domain (`app.afterglow.check`), never in yours.
enum Check {
    static func run(_ args: [String]) -> Int32 {
        if let d = Settings.scratch { UserDefaults.standard.removePersistentDomain(forName: d) }   // each check starts from the defaults
        do {
            switch args.dropFirst().first {
            case "render": try render(Array(args.dropFirst(2)))
            case "film": try film(Array(args.dropFirst(2)))
            case "panel": try panel()
            case "buttons": buttons()
            case "song": for f in args.dropFirst(2) { try song(f) }
            case "lyrics": lyrics(Array(args.dropFirst(2)))
            case "cover": cover(Array(args.dropFirst(2)))
            case "lock": try lock(args[2])
            case "notch": notch()
            case "align": align(Double(args.last ?? "") ?? 70)
            case "clicks": clicks(Double(args.last ?? "") ?? 15)
            case "words": words()
            case "position": position()
            case "songs": songs()
            case "beats": beats()
            case "sound": sound(Double(args.last ?? "") ?? 6)
            case "lettering": lettering(Array(args.dropFirst(2)))
            case "move": return move()
            default: print("render | film | panel | buttons | settings | beats | song | notch | align | clicks | words | position | songs | lock | cover | sound | lettering | move"); return 2
            }
            return 0
        } catch { print("failed: \(error)"); return 1 }
    }

    private static func render(_ a: [String]) throws {
        let r = try Renderer(shaderSource: App.shaderSource())
        var opt: [String: Float] = [:]
        for x in a.dropFirst(2) { let p = x.split(separator: "="); opt[String(p[0])] = Float(p[1]) }
        let w = Int(opt["w"] ?? 3024), h = Int(opt["h"] ?? 1964), scale = opt["scale"] ?? 2
        var u = Uniforms()
        var cover: Cover?
        if a[0] != "none" {
            let t0 = CACurrentMediaTime()
            guard let data = FileManager.default.contents(atPath: a[0]),
                  let made = ArtworkLoader(renderer: r).load(data) else { throw Failure("cannot read \(a[0])") }
            cover = made.cover
            u.colorA = SIMD4(made.palette.a, 1)
            u.colorB = SIMD4(made.palette.b, 1)
            print(String(format: "cover ready in %.0f ms  a=%@  b=%@", (CACurrentMediaTime() - t0) * 1000, hex(made.palette.a), hex(made.palette.b)))
        } else {
            u.colorA = SIMD4(Palette.resting.a, 1); u.colorB = SIMD4(Palette.resting.b, 1)
        }
        u.size = SIMD2(Float(w) / scale, Float(h) / scale)
        u.scale = scale
        u.time = opt["t"] ?? 40; u.head = opt["head"] ?? 0.2
        u.arc = opt["arc"] ?? 0.5; u.travel = opt["travel"] ?? 0.5; u.volume = opt["volume"] ?? 0.8; u.band = opt["band"] ?? 1; u.bass = opt["bass"] ?? 0.4; u.swell = opt["swell"] ?? 0
        if let n = opt["notch"] { u.notch = SIMD4(Float(w) / scale / 2, opt["notchh"] ?? 32, n / 2, opt["notchr"] ?? 9) }
        for (i, k) in ["r", "g", "b"].enumerated() { if let v = opt["a" + k] { u.colorA[i] = v }; if let v = opt["b" + k] { u.colorB[i] = v } }
        u.coverAlpha = cover == nil ? 0 : (opt["cover"] ?? 1); u.coverMix = opt["mix"] ?? 1
        u.coverBrightness = opt["bright"] ?? 0.85
        u.thickness = opt["thick"] ?? 20; u.glow = opt["glow"] ?? 0.6
        u.parallax = opt["parallax"] ?? u.parallax
        u.titleShade = 1
        u.opening = opt["opening"] ?? 0

        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.format, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        let t = r.device.makeTexture(descriptor: d)!
        var gpu = 0.0
        for _ in 0..<5 {
            let b = r.queue.makeCommandBuffer()!
            r.encode(u, old: nil, new: cover, into: t, buffer: b)
            b.commit(); b.waitUntilCompleted()
            gpu = (b.gpuEndTime - b.gpuStartTime) * 1000
        }
        print(String(format: "gpu %.2f ms per frame", gpu))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        t.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let image = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: info)!.makeImage()!
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[1]))
    }

    private static func film(_ a: [String]) throws {
        var opt: [String: Double] = [:]
        for x in a.dropFirst(3) where x.contains("=") { let p = x.split(separator: "="); opt[String(p[0])] = Double(p[1]) }
        let w = Int(opt["w"] ?? 1512), h = Int(opt["h"] ?? 982), fps = opt["fps"] ?? 60, scale = opt["scale"] ?? 1
        let r = try Renderer(shaderSource: App.shaderSource()), loader = ArtworkLoader(renderer: r), scene = Scene(loader: loader)
        scene.audio.simulated = true
        let art = FileManager.default.contents(atPath: a[0])
        scene.update(Track(title: "Film", artist: "", artKey: art == nil ? "" : "film", playing: true), art: art)
        RunLoop.main.run(until: Date().addingTimeInterval(art == nil ? 0.05 : 1.5))
        let (sound, rate) = try samples(a[1]), an = Analyser(rate: rate)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.format, width: w, height: h, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        let t = r.device.makeTexture(descriptor: d)!
        var px = [UInt8](repeating: 0, count: w * h * 4), fed = 0
        let began = CACurrentMediaTime()
        var half = Spring(13), low = Spring(13), corner = Spring(13), gate = Spring(16)
        for i in 0..<Int((Double(a[2]) ?? 10) * fps) {
            let at = Double(i) / fps, due = min(sound.count, Int(at * rate))
            if due > fed {
                let got = sound[fed..<due].withUnsafeBufferPointer { an.feed($0, time: began + at) }
                scene.audio.inject(got.frames, got.beats)
                fed = due
            }
            if let stop = opt["stop"], at >= stop, scene.track.playing {
                scene.update(Track(title: "Film", artist: "", artKey: art == nil ? "" : "film", playing: false), art: nil)
            }
            scene.advance(to: began + at)
            var notch = SIMD4<Float>.zero
            if let n = opt["notch"] { notch = SIMD4(Float(w) / Float(scale) / 2, 32, Float(n) / 2, 11) }
            var openness: Float = 0
            if let from = opt["open"], let to = opt["close"], let n = opt["notch"] {        // an island opening and closing
                let big = at >= from && at < to, dt = Float(1 / fps)
                if i == 0 { half.jump(Float(n) / 2); low.jump(32); corner.jump(11) }
                notch = SIMD4(Float(w) / Float(scale) / 2, low.step(big ? 185 : 32, dt), half.step(big ? 286 : Float(n) / 2, dt), corner.step(big ? 28 : 11, dt))
                openness = min(1, max(0, gate.step(big ? 1 : 0, dt)))
            }
            var u = scene.uniforms(size: CGSize(width: Double(w) / scale, height: Double(h) / scale), scale: scale, coverLayer: art != nil, rimLayer: true, lock: false, notch: notch)
            u.notchOpen = openness
            let b = r.queue.makeCommandBuffer()!
            r.encode(u, old: scene.oldCover, new: scene.newCover, into: t, buffer: b)
            b.commit(); b.waitUntilCompleted()
            t.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            FileHandle.standardOutput.write(Data(px))
            if i % Int(fps) == 0 { FileHandle.standardError.write(Data((String(format: "%4.0f s  ", at) + scene.snapshot.components(separatedBy: "\t")[7...9].joined(separator: " ") + "\n").utf8)) }
        }
    }

    private static func panel() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let r = try Renderer(shaderSource: App.shaderSource())
        let scene = Scene(loader: ArtworkLoader(renderer: r)), watch = AudioWatch(scene.audio)
        watch.watch(true)
        let w = NSWindow(contentViewController: NSHostingController(rootView: Panel(scene: scene, audio: watch)))
        w.setFrameOrigin(NSPoint(x: 200, y: 100))
        w.orderBack(nil)
        print("window \(w.windowNumber)")
        fflush(stdout)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { exit(0) }
        app.run()
    }

    private static func buttons() {
        _ = NSApplication.shared
        let scene = Scene(loader: ArtworkLoader(renderer: try! Renderer(shaderSource: App.shaderSource())))
        var got: [String] = []
        scene.control = { got.append("\($0)") }
        let size = LockScreen.playerSize
        let w = NSPanel(contentRect: NSRect(origin: NSPoint(x: 50, y: 50), size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.contentView = NSHostingView(rootView: LockPlayer(scene: scene))
        w.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        var last = -1, x = 26.0
        let before = Settings.shared.keepAwake
        while x < size.width {                       // sweep the row of buttons, then the keep-awake one
            for y in [85.0, 39.0] where y > 50 || x > 270 {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    w.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                }
            }
            if got.count != last { last = got.count }
            x += 12
        }
        var order: [String] = []
        for g in got where order.last != g { order.append(g) }
        print("buttons, left to right:", order.joined(separator: ", "))
        print("keep-awake button:", Settings.shared.keepAwake != before ? "works" : "toggled an even number of times or not at all")
        Settings.shared.keepAwake = before
    }

    static func settings(_ app: App) {
        let s = Settings.shared
        func report(_ name: String, _ ok: Bool) { print(ok ? "PASS " : "FAIL ", name); fflush(stdout) }
        func pmset() -> Bool {
            let p = Process(), o = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["-g", "assertions"]; p.standardOutput = o
            try? p.run()
            return String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).contains("Afterglow: music is playing")
        }
        func field(_ i: Int) -> String { app.scene.snapshot.components(separatedBy: "\t")[i] }
        var frames = 0
        let saved = (s.motion, s.keepAwake, s.showCover, s.showTitle, s.aboveWindows, s.enabled)
        var steps: [(Double, () -> Void)] = [
            (4, { report("music is seen and the cover is up (needs something playing)", field(3) == "1" && field(5) == "1.00") }),
            (0, { s.showTitle = false }), (0.6, { report("song name off", field(4) == "0"); s.showTitle = true }),
            (0.6, { report("song name on", field(4) == "1"); s.showCover = false }),
            (2, { report("cover off", field(5) == "0.00"); s.showCover = true }),
            (2, { report("cover on", field(5) == "1.00"); s.aboveWindows = true }),
            (0.6, { report("light above windows: second window", app.displays.allSatisfy { $0.views.count == 2 }); s.aboveWindows = false }),
            (0.6, { report("light back on the desktop", app.displays.allSatisfy { $0.views.count == 1 }); s.motion = .flow }),
            (0.6, { report("Flow stops listening", field(11) == "off"); s.motion = .still }),
            (2.5, { frames = app.scene.frames }), (1.5, { report("Still stops drawing (\(app.scene.frames - frames) frames in 1.5 s)", app.scene.frames - frames == 0); s.glow += 0.01 }),
            (0.4, { report("Still redraws after a change", app.scene.frames - frames > 0); s.glow -= 0.01; s.motion = .music }),
            (0.8, { report("Music listens again (\(field(11)))", field(11) != "off"); s.keepAwake = true }),
            (0.6, { report("keep awake on", pmset()); s.keepAwake = false }),
            (0.6, { report("keep awake off", !pmset()); s.enabled = false }),
            (0.8, { report("switched off: no windows, not listening", app.displays.isEmpty && field(11) == "off"); s.enabled = true }),
            (2.5, { report("switched on again", !app.displays.isEmpty && field(3) == "1" && field(5) == "1.00") }),
        ]
        func next() {
            guard !steps.isEmpty else {
                (s.motion, s.keepAwake, s.showCover, s.showTitle, s.aboveWindows, s.enabled) = saved
                return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
            }
            let (wait, run) = steps.removeFirst()
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { run(); next() }
        }
        next()
    }

    private static func hex(_ c: SIMD3<Float>) -> String {
        String(format: "#%02X%02X%02X", Int(c.x * 255), Int(c.y * 255), Int(c.z * 255))
    }

    /// Kick drum over a bass line, pad and hiss at a known tempo: found beats are compared with the real ones.
    private static func beats() {
        for (bpm, volume) in [(92.0, 0.5), (124.0, 0.5), (124.0, 0.02), (150.0, 0.8)] {
            let rate = 48000.0, seconds = 20.0, gap = 60 / bpm
            var x = [Float](repeating: 0, count: Int(rate * seconds))
            for i in x.indices {
                let t = Double(i) / rate, k = t.truncatingRemainder(dividingBy: gap)
                let kick = sin(2 * .pi * (50 * k + 4 * (1 - exp(-k * 30)))) * exp(-k * 14)
                let bassline = 0.25 * sin(2 * .pi * 65 * t) * (sin(2 * .pi * t / gap) > 0 ? 1 : 0.4)
                let pad = 0.2 * sin(2 * .pi * 330 * t) + 0.15 * sin(2 * .pi * 494 * t)
                x[i] = Float(volume * (kick * 0.8 + bassline + pad + Double.random(in: -0.03...0.03)))
            }
            let an = Analyser(rate: rate)
            var found: [Double] = []
            var top: Float = 0
            x.withUnsafeBufferPointer { p in
                for s in stride(from: 0, to: p.count - 470, by: 470) {
                    let r = an.feed(UnsafeBufferPointer(rebasing: p[s..<s + 470]), time: Double(s + 470) / rate)
                    found += r.beats.map(\.time)
                    top = max(top, r.frames.map(\.level).max() ?? 0)
                }
            }
            let real = stride(from: 0, to: seconds, by: gap).filter { $0 > 1 && $0 < seconds - 0.2 }
            let hits = real.filter { r in found.contains { $0 - r > -0.03 && $0 - r < 0.09 } }
            let late = hits.compactMap { r in found.first { $0 - r > -0.03 && $0 - r < 0.09 }.map { $0 - r } }
            let extra = found.filter { f in f > 1 && !real.contains { f - $0 > -0.03 && f - $0 < 0.09 } }
            print(String(format: "%3.0f bpm, volume %.2f: %d of %d beats found, %d false, %.0f ms late on average",
                         bpm, volume, hits.count, real.count, extra.count, late.reduce(0, +) / Double(max(1, late.count)) * 1000))
        }
    }

    static func samples(_ path: String) throws -> (mono: [Float], rate: Double) {
        let f = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { throw Failure("cannot read \(path)") }
        try f.read(into: b)
        let n = Int(b.frameLength), c = Int(b.format.channelCount)
        return ((0..<n).map { i in (0..<c).reduce(Float(0)) { $0 + b.floatChannelData![$1][i] } / Float(c) }, f.processingFormat.sampleRate)
    }

    private static func song(_ path: String) throws {
        let (once, rate) = try samples(path)
        let x = once + once + once + once, an = Analyser(rate: rate)
        var found: [Beat] = []
        x.withUnsafeBufferPointer { p in
            for s in stride(from: 0, to: p.count - 512, by: 512) {
                found += an.feed(UnsafeBufferPointer(rebasing: p[s..<s + 512]), time: Double(s + 512) / rate).beats
            }
        }
        print(path, String(format: "%.4f", Double(once.count) / rate), found.map { String(format: "%.3f", $0.time) }.joined(separator: " "), separator: "\t")
    }

    private static func lock(_ path: String) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let r = try Renderer(shaderSource: App.shaderSource()), scene = Scene(loader: ArtworkLoader(renderer: r))
        scene.audio.simulated = true
        scene.locked = true
        scene.update(Track(title: "Low Sun", artist: "Test Player", artKey: "x", playing: true), art: FileManager.default.contents(atPath: path))
        let size = NSScreen.main!.frame.size
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.backgroundColor = NSColor(calibratedRed: 0.75, green: 0.62, blue: 0.5, alpha: 1)      // stands in for the system's own wallpaper
        w.contentView = LockScreen.content(size: size, scene: scene, renderer: r, main: UserDefaults.standard.string(forKey: "stage") != "desk", clock: UserDefaults.standard.string(forKey: "stage") != "desk").0
        if let file = UserDefaults.standard.string(forKey: "testLyrics"), let text = try? String(contentsOfFile: file, encoding: .utf8) {       // -testLyrics <lrc file>
            scene.words.lyrics = Lyrics(lrc: text, length: 60)
            let t0 = CACurrentMediaTime()
            Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in scene.pretendPosition = CACurrentMediaTime() - t0 - 2 }
        }
        w.orderBack(nil)
        print("window \(w.windowNumber)")
        fflush(stdout)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(6, UserDefaults.standard.double(forKey: "seconds"))) { exit(0) }
        app.run()
    }

    private static func notch() {
        _ = NSApplication.shared
        let n = NotchWatcher(screen: NSScreen.main!), t0 = CACurrentMediaTime()
        var last = "", at = t0
        while at - t0 < 9 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.016))
            let now = CACurrentMediaTime(), v = n.update(now: now, dt: Float(now - at), locked: false)
            at = now
            let s = String(format: "%.0f wide, %.0f tall, %@", v.z * 2, v.y, n.openness > 0.5 ? "open: light steps aside" : "closed: light around it")
            if s != last, abs(v.y.rounded() - v.y) < 0.02 { print(String(format: "%.1f s  ", now - t0) + s); last = s }
        }
    }

    private static func align(_ seconds: Double) {
        var track = Track(), lyrics: Lyrics?, heard: [(at: Double, rise: Float)] = []
        let feed = NowPlaying(library: Bundle.main.privateFrameworksPath! + "/libnowplaying.dylib"), tap = AudioTap(), finder = LyricsFinder()
        feed.onChange = { t, _ in
            if t.name != track.name { heard = []; lyrics = nil; finder.find(t) { lyrics = $0 } }
            track = t
        }
        feed.start()
        tap.start()
        let t0 = CACurrentMediaTime()
        var last = 0.0
        while CACurrentMediaTime() - t0 < seconds {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            let now = CACurrentMediaTime(), f = tap.frame(at: now)
            let p = track.at + max(0, Date().timeIntervalSince1970 - track.when)
            if track.playing, f.time != last, f.time > 0 { last = f.time; heard.append((p - (now - f.time), f.voice)) }
        }
        feed.stop(); tap.stop()
        guard let lyrics, heard.count > 500 else { return print("not enough: lyrics \(lyrics != nil), \(heard.count) frames, sound \(tap.state)") }
        let from = heard.first!.at, to = heard.last!.at, lines = lyrics.lines.filter { $0.start > from + 1.6 && $0.start < to - 1.6 }
        let mean = heard.map(\.rise).reduce(0, +) / Float(heard.count)
        print(track.title, "-", lines.count, "lines heard,", String(format: "%.0f to %.0f s", from, to))
        var best = (lag: 0.0, score: -Float.infinity)
        for i in -30...30 {
            let lag = Double(i) * 0.05
            var sum: Float = 0
            for l in lines { for h in heard where abs(h.at - l.start - lag) < 0.06 { sum += h.rise - mean } }
            let score = sum / Float(max(1, lines.count)) / mean
            if score > best.score { best = (lag, score) }
            print(String(format: "%+.2f s  %6.2f  ", lag, score) + String(repeating: "#", count: max(0, Int(score * 3))))
        }
        print(String(format: "voices start %+.2f s from the lyrics' own times", best.lag))
    }

    private static func clicks(_ seconds: Double) {
        var track = Track(), off: [Double] = []
        let feed = NowPlaying(library: Bundle.main.privateFrameworksPath! + "/libnowplaying.dylib"), tap = AudioTap()
        feed.onChange = { t, _ in track = t }
        feed.start(); tap.start()
        let t0 = CACurrentMediaTime()
        while CACurrentMediaTime() - t0 < seconds {
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
            let now = CACurrentMediaTime()
            for b in tap.takeBeats(at: now) where track.playing && track.when > 0 {
                let heard = b.time - 0.018                                       // the beat finder is that late itself
                let p = track.at + Date().timeIntervalSince1970 - (now - heard) - track.when + track.reportsLate
                off.append(p - (p / 3).rounded() * 3)
            }
        }
        feed.stop(); tap.stop()
        off.sort()
        guard off.count > 4 else { return print("only \(off.count) clicks heard, sound \(tap.state), playing \(track.title)") }
        print(track.title, "-", off.count, "clicks:", String(format: "the reported position is %+.0f ms off (middle half %+.0f to %+.0f); minus means lyrics come late by that much", off[off.count / 2] * 1000, off[off.count / 4] * 1000, off[off.count * 3 / 4] * 1000))
    }

    private static func words() {
        let line = "every colour waits its turn tonight", lrc = (0..<5).map { String(format: "[00:%05.2f] %@", Double($0) * 10, line) }.joined(separator: "\n")
        let mixed = "[00:00.00] <00:00.00>one <00:01.00>two <00:05.00>three\n[00:10.00] four five six seven\n[00:20.00] eight nine\n[00:30.00] ten eleven"
        if let m = Lyrics(lrc: mixed, length: 40) {
            let a = m.lines[0].words.map(\.start), b = m.lines[1].words.map(\.start)
            print(a == [0, 1, 5] && Set(b).count == 4 ? "PASS " : "FAIL ", "a file timed word by word in places keeps those times and spreads the rest:", a, b.map { String(format: "%.1f", $0) })
        }
        for (name, speed) in [("slower ", -1.0), ("normal ", 0), ("quicker", 1)] {
            guard var l = Lyrics(lrc: lrc, length: 50) else { return print("FAIL  not read") }
            l.spread(speed: speed)
            let w = l.lines[1].words
            print(name, w.map { String(format: "%@ %.1f", $0.text, $0.start - 10) }.joined(separator: "  "), String(format: "(held until %.1f)", w.last!.end - 10), l.cards.flatMap(\.words) == l.lines.flatMap(\.words) ? "" : "FAIL: cards differ")
        }
    }

    private static func position() {
        _ = NSApplication.shared
        let scene = Scene(loader: ArtworkLoader(renderer: try! Renderer(shaderSource: App.shaderSource())))
        scene.audio.simulated = true
        func now() -> Double { Date().timeIntervalSince1970 }
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func say(_ what: String, _ want: Double) { let p = scene.position; print(abs(p - want) < 0.08 ? "PASS " : "FAIL ", what, String(format: "-> %.2f s, wanted %.2f", p, want)) }
        func send(_ name: String, _ playing: Bool, at: Double, when: Double) { scene.update(Track(title: name, artist: "x", playing: playing, at: at, when: when), art: nil) }
        let t0 = now() - 57
        send("A", true, at: 8, when: t0); say("started in the middle of a song, old report", 65)
        wait(0.5); say("keeps running", 65.5)
        send("A", false, at: 8, when: t0); wait(1); say("paused without a report: stands still", 65.5)
        send("A", true, at: 8, when: t0); wait(0.5); say("resumed without a report: the pause does not count", 66)
        send("A", true, at: 120, when: now()); wait(0.3); say("jumped to 2:00", 120.3)
        let stale = now() - 30
        send("B", true, at: 200, when: stale); wait(0.4); say("next song, but the report is still the old song's", 0.4)
        send("B", true, at: 0.9, when: now()); wait(0.3); say("the real report arrives", 1.2)
        send("C", true, at: 0, when: now()); wait(0.2); say("next song with a fresh report", 0.2)
    }

    private static func songs() {
        func art(_ w: Int, _ h: Int) -> Data {
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
        }
        let zen = "app.zen-browser.zen", chrome = "com.google.Chrome"
        for (what, t, cover, want) in [
            ("song with an album", Track(title: "Reminder", artist: "A", album: "B", app: zen), nil, true),
            ("song, no album, square cover", Track(title: "Reminder", artist: "A", app: zen), art(544, 544), true),
            ("official video", Track(title: "Reminder (Official Video)", artist: "A", app: zen), nil, true),
            ("song, no album, no cover", Track(title: "Reminder", artist: "A", app: zen), nil, false),
            ("video, no cover", Track(title: "What's ACTUALLY Illegal in GTA 6?", artist: "Any Austin", app: zen), nil, false),
            ("short video, wide cover", Track(title: "My trip", artist: "Someone", app: zen, length: 240), art(1280, 720), false),
            ("video in Chrome, square thumbnail", Track(title: "My trip", artist: "Someone", app: chrome, length: 240), art(544, 544), false),
        ] as [(String, Track, Data?, Bool)] {
            let got = CoverFinder.isSong(t, cover: cover)
            print(got == want ? "PASS " : "FAIL ", what, "->", got ? "looked up" : "not sent")
        }
    }

    private static func lyrics(_ a: [String]) {
        guard a.count >= 4 else { return print("lyrics <artist> <title> <album> <seconds>") }
        let t = Track(title: a[1], artist: a[0], album: a[2], length: Int(a[3]) ?? 0)
        var finished = false
        Task { @MainActor in
            do {
                let l = try await LyricsFinder().look(t)
                print(a[0], "|", a[1], "->", l.map { "\($0.lines.count) lines, \($0.cards.count) cards, first line at \(String(format: "%.1f", $0.lines[0].start)) s, last at \(String(format: "%.1f", $0.lines.last!.start)) s" } ?? "none")
            } catch { print(a[0], "|", a[1], "-> error", error) }
            finished = true
        }
        while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    private static func cover(_ a: [String]) {
        guard a.count >= 2 else { return print("cover <artist> <title> [album]") }
        let t = Track(title: a[1], artist: a[0], album: a.count > 2 ? a[2] : ""), start = CACurrentMediaTime()
        var finished = false
        Task { @MainActor in
            let f = try? await CoverFinder().look(t)
            print(a[0], "|", a[1], "->", f.map { "\(CoverFinder.pixels($0.data)) px, \($0.data.count / 1024) KB" } ?? "nothing certain",
                  String(format: "in %.1f s", CACurrentMediaTime() - start), CoverFinder.saysSong(t) ? "" : "(not looked up without another sign of music)")
            finished = true
        }
        while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    private static func lettering(_ a: [String]) {
        guard a.count >= 2, let t = Double(a[0]) else { return print("lettering <seconds> <out.png>") }
        _ = NSApplication.shared
        MainActor.assumeIsolated {
            let lrc = "[00:00.00] every colour waits its turn tonight\n[00:04.00] the light runs round the edges of the screen\n[00:08.00] and the cover drifts behind it all\n[00:12.00] somewhere the song goes on"
            let state = LyricsState(), size = CGSize(width: 1512, height: 982)
            state.show(Lyrics(lrc: lrc, length: 16))
            state.song = "Lettering"
            state.accent = Color(.displayP3, red: 1, green: 0.62, blue: 0.30)
            state.second = Color(.displayP3, red: 0.55, green: 0.45, blue: 1)
            state.clock = { t }
            state.update(at: t, active: true)
            let r = ImageRenderer(content: ZStack { Color(white: 0.13); LyricsView(state: state, size: size) }.frame(width: size.width, height: size.height))
            r.scale = 1
            guard let image = r.cgImage, let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, "public.png" as CFString, 1, nil) else { return print("FAIL  nothing drawn") }
            CGImageDestinationAddImage(d, image, nil)
            let s = Settings.shared
            print(CGImageDestinationFinalize(d) ? "drew" : "FAIL  not written", s.lyricsStyle.rawValue, String(format: "at %.2f s, size %.0f %%,", t, s.lyricsSize * 100), s.lyricsWeight.rawValue, s.lyricsMotion.rawValue)
        }
    }

    private static func sound(_ seconds: Double) {
        let a = AudioTap()
        a.start()
        let end = CACurrentMediaTime() + seconds
        var beats = 0, peak: Float = 0
        while CACurrentMediaTime() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.016))
            beats += a.takeBeats(at: CACurrentMediaTime()).count
            peak = max(peak, a.frame(at: CACurrentMediaTime()).level)
        }
        print("state \(a.state), peak level \(peak), beats \(beats)")
        a.stop()
        Thread.sleep(forTimeInterval: 0.3)
    }

    /// 1.1's move from local.afterglow, between two scratch domains that are deleted again.
    private static func move() -> Int32 {
        let old = "app.afterglow.check-old", new = "app.afterglow.check-new", d = UserDefaults.standard, keys = Array(Settings.defaults.keys)
        func clear() { d.removePersistentDomain(forName: old); d.removePersistentDomain(forName: new) }
        clear()
        defer { clear() }
        var fails = 0
        func say(_ ok: Bool, _ what: String) { print(ok ? "PASS " : "FAIL ", what); if !ok { fails += 1 } }
        d.setPersistentDomain(["glow": 0.3, "lyricsStyle": "Path", "hiddenDisplays": ["X"], "NSStatusItem Preferred Position Item-0": 900.0], forName: old)
        d.setPersistentDomain(["NSStatusItem Visible Item-0": false], forName: new)       // only a key macOS writes itself
        let n = SettingsMove.run(from: old, to: new, keys: keys)
        let got = UserDefaults(suiteName: new)!
        say(n == 3 && got.double(forKey: "glow") == 0.3 && got.string(forKey: "lyricsStyle") == "Path" && got.stringArray(forKey: "hiddenDisplays") == ["X"],
            "the old settings move over (\(n) values)")
        say(got.object(forKey: "NSStatusItem Preferred Position Item-0") == nil && got.object(forKey: "NSStatusItem Visible Item-0") as? Bool == false,
            "macOS's own keys neither move nor block the move")
        say(UserDefaults(suiteName: old)!.double(forKey: "glow") == 0.3, "the old domain is left as it was")
        d.setPersistentDomain(["glow": 0.9], forName: old)
        say(SettingsMove.run(from: old, to: new, keys: keys) == 0 && got.double(forKey: "glow") == 0.3, "only once")
        clear()
        d.setPersistentDomain(["glow": 0.3], forName: old)
        d.setPersistentDomain(["glow": 0.7], forName: new)
        say(SettingsMove.run(from: old, to: new, keys: keys) == 0 && UserDefaults(suiteName: new)!.double(forKey: "glow") == 0.7, "never over settings already there")
        clear()
        say(SettingsMove.run(from: old, to: new, keys: keys) == 0 && (UserDefaults.standard.persistentDomain(forName: new) ?? [:]).isEmpty, "nothing to move: nothing written")
        return fails == 0 ? 0 : 1
    }
}
