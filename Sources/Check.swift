import AVFoundation
import AppKit
import CoreImage
import CryptoKit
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
/// `Afterglow --check manifest` compares Resources/TidewallAddon.json (in the bundle) with Settings: keys, kinds, ranges,
/// defaults, words and what depends on what.
/// `Afterglow --check addon` is a pretend Tidewall: it starts a test copy (`-addonID testglow`, switched off, settings
/// of its own), sends it hello, set and action, and reads its state back. Nothing is drawn; its icon shows for moments.
/// `Afterglow --check shots <folder>` draws the panel off screen in its states (playing or not, with Tidewall or alone,
/// each fold open, light and dark) to PNGs and an index.html beside them.
/// `Afterglow --check update [folder]` checks update signatures; with AFTERGLOW_UPDATE_FEED and _TESTKEY (tools/update-test.sh,
/// a development build) it also fetches, checks and stages a test release, rejects tampered ones, and runs the install
/// helper's swap and roll-back on copies in `folder`. It never installs or opens anything.
/// `Afterglow --check preview <out.jpg> [album]` draws the picture Tidewall's catalogue shows (Resources/Preview.jpg): a made
/// cover (no real artwork), an invented lyric line and the light, on a desktop. `-previewScale 2` writes it at twice the
/// size (the website's picture), `-previewStyle` picks the lyrics' style and `-previewAt` the moment (6.2 s: into the second line).
/// `Afterglow --check move` moves made-up settings between two scratch domains as 1.1 moves them from local.afterglow.
/// `Afterglow --check colours` makes test covers here (grey, washed-out dark, vivid red, deep blue, warm brown, two made
/// ones) and checks the lyrics' colours: a grey cover gets white words and no hue, every other one only hues it has.
/// `Afterglow --check fullscreen` opens Full Screen far outside every display, with an invented song: the window, the
/// desktop under it resting, the controls and pointer going after 2.5 s of stillness and coming back with the mouse, its
/// keys, a seek, and leaving it (the desktop draws again). It never takes the keyboard or hides your pointer.
/// `Afterglow --check light` runs the light on made-up time with a tap that hears, goes deaf while still saying it hears
/// (as after a sleep on 2026-12-20), fails, and hears again: in Beat it never goes out while a song plays, a tap that
/// can't hear is tried again for as long as it plays (2 s, 4 s, 8 s … then every 30 s), and after a wake at once, the
/// light moves between Flow's pace and the music in a crossfade, and nothing lights up with nothing playing.
/// `Afterglow --check earbuds` checks when Bluetooth earbuds that macOS made the input get the Mac's microphone
/// instead (Earbuds.swift), and when the panel says they play in call mode.
/// `Afterglow --check tap` opens this Mac's real audio tap (no sound needed, nothing is kept) and stops, starts and
/// reopens it 200 times at random moments, while sound comes in: its queue must always answer (1.2.1's could hang for good, 2026-12-20).
/// `Afterglow --check fullscreen-shots <folder>` draws Full Screen at 2560×1600 with the real renderer (a made cover, an
/// invented song and lines), controls shown and gone, on a dark and a light cover, and with nothing playing, and the lyric
/// colours' before-and-after strip (`-strip NO`: without): JPEGs and an index.html beside them. `-shotAlbum <name>` makes
/// the dark cover for that (invented) album instead of the darkest of the usual few.
/// The offline checks keep their settings in a scratch domain (`app.afterglow.check`), never in yours.
/// `tools/test.sh` builds a release and a development build and runs every check here that needs nobody on each. A check
/// fails with a FAIL line and a non-zero exit; SKIP says it couldn't run here (no Metal device, no tap) and isn't a failure.
enum Check {
    /// What draws a scene needs a Metal device. Every Apple-silicon Mac has one; a CI runner's virtual machine may not.
    private static let drawing: Set<String> = ["render", "position", "preview", "shots", "fullscreen"]

    static func run(_ args: [String]) -> Int32 {
        if let d = Settings.scratch { UserDefaults.standard.removePersistentDomain(forName: d) }   // each check starts from the defaults
        if let name = args.dropFirst().first, drawing.contains(name), MTLCreateSystemDefaultDevice() == nil {
            print("SKIP  no Metal device: \(name) has nothing to draw with here")
            return 0
        }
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
            case "words": return words()
            case "position": return try position()
            case "songs": return songs()
            case "beats": return beats()
            case "sound": sound(Double(args.last ?? "") ?? 6)
            case "lettering": return lettering(Array(args.dropFirst(2)))
            case "move": return move()
            case "addon": return try addon()
            case "manifest": return try manifest()
            case "preview": try preview(Array(args.dropFirst(2)))
            case "shots": try shots(args.count > 2 ? args[2] : "shots")
            case "update": return try update(args.count > 2 ? args[2] : nil)
            case "fullscreen": return try fullscreen()
            case "colours": return colours()
            case "nowplaying": return nowplaying()
            case "light": return try light()
            case "tap": return tap()
            case "earbuds": return earbuds()
            case "fullscreen-shots": try fullscreenShots(args.count > 2 ? args[2] : "fullscreen")
            default: print("render | film | panel | buttons | settings | beats | song | notch | align | clicks | words | position | songs | lock | cover | sound | lettering | move | addon | shots | update | manifest | preview | fullscreen | fullscreen-shots | colours | nowplaying | light | tap | earbuds"); return 2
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
        let scene = Scene(loader: ArtworkLoader(renderer: r)), watch = AudioWatch(scene.audio), neighbour = Neighbour()
        watch.watch(true)
        neighbour.look()
        let w = NSWindow(contentViewController: NSHostingController(rootView: Panel(scene: scene, audio: watch, neighbour: neighbour, updater: Updater(), addon: Addon())))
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

    /// Kick drum over a bass line, pad and hiss at a known tempo: found beats are compared with the real ones. It fails
    /// below 95% found, above two false beats, or 40 ms late on average (it finds them all, one false at most, 15-19 ms late).
    private static func beats() -> Int32 {
        var fails = 0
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
            let lateBy = late.reduce(0, +) / Double(max(1, late.count))
            let ok = Double(hits.count) >= 0.95 * Double(real.count) && extra.count <= 2 && lateBy < 0.04
            if !ok { fails += 1 }
            print(ok ? "PASS " : "FAIL ", String(format: "%3.0f bpm, volume %.2f: %d of %d beats found, %d false, %.0f ms late on average",
                                                 bpm, volume, hits.count, real.count, extra.count, lateBy * 1000))
        }
        return fails == 0 ? 0 : 1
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

    private static func words() -> Int32 {
        var fails = 0
        func say(_ ok: Bool, _ what: String) { print(ok ? "PASS " : "FAIL ", what); if !ok { fails += 1 } }
        let line = "every colour waits its turn tonight", lrc = (0..<5).map { String(format: "[00:%05.2f] %@", Double($0) * 10, line) }.joined(separator: "\n")
        let mixed = "[00:00.00] <00:00.00>one <00:01.00>two <00:05.00>three\n[00:10.00] four five six seven\n[00:20.00] eight nine\n[00:30.00] ten eleven"
        if let m = Lyrics(lrc: mixed, length: 40) {
            let a = m.lines[0].words.map(\.start), b = m.lines[1].words.map(\.start)
            say(a == [0, 1, 5] && Set(b).count == 4, "a file timed word by word in places keeps those times and spreads the rest: \(a) \(b.map { String(format: "%.1f", $0) })")
        } else { say(false, "a file timed word by word in places is read") }
        var last: [Double] = []
        for (name, speed) in [("slower ", -1.0), ("normal ", 0), ("quicker", 1)] {
            guard var l = Lyrics(lrc: lrc, length: 50) else { say(false, "\(name): read"); continue }
            l.spread(speed: speed)
            let w = l.lines[1].words, starts = w.map { $0.start - 10 }
            last.append(starts.last ?? 0)
            // each word in turn from the line's start, the last held no further than the next line, the cards the same words
            let held = (w.last?.end ?? 10) - 10
            let ok = w.count == 6 && abs(starts[0]) < 0.01 && zip(starts, starts.dropFirst()).allSatisfy { $0 < $1 } && held <= 10.001
                && l.cards.flatMap(\.words) == l.lines.flatMap(\.words)
            say(ok, "\(name) " + w.map { String(format: "%@ %.1f", $0.text, $0.start - 10) }.joined(separator: "  ") + String(format: " (held until %.1f)", held))
        }
        say(last.count == 3 && last[0] > last[1] && last[1] > last[2], "slower spreads the words over more of the line, quicker over less")
        return fails == 0 ? 0 : 1
    }

    private static func position() throws -> Int32 {
        _ = NSApplication.shared
        let scene = Scene(loader: ArtworkLoader(renderer: try Renderer(shaderSource: App.shaderSource())))
        scene.audio.simulated = true
        var fails = 0
        // A pretend clock that moves exactly as far as each wait says: on a busy or slow machine (a CI runner) a real
        // wait overshoots, and the song's position with it (2026-12-28: GitHub's runner missed by more than 0.08 s).
        var clock = Date().timeIntervalSince1970
        Scene.wallClock = { clock }
        defer { Scene.wallClock = { Date().timeIntervalSince1970 } }
        func now() -> Double { clock }
        func wait(_ s: Double) { clock += s; RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        func say(_ what: String, _ want: Double) {
            let p = scene.position, ok = abs(p - want) < 0.08
            print(ok ? "PASS " : "FAIL ", what, String(format: "-> %.2f s, wanted %.2f", p, want))
            if !ok { fails += 1 }
        }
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
        return fails == 0 ? 0 : 1
    }

    private static func songs() -> Int32 {
        var fails = 0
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
            // as Zen reports YouTube (measured 2026-12-22): no album, the channel as the artist, a 336×188 thumbnail
            ("talking video on YouTube", Track(title: "Why Every Phone Looks the Same", artist: "Some Channel", app: zen, length: 435), art(336, 188), false),
            ("music video, a featured artist without the dot", Track(title: "Harbour Lights - Low Sun (ft Someone, Another)", artist: "Harbour Lights", app: zen), art(336, 188), true),
            ("lyrical video from a label", Track(title: "Low Sun - Lyrical Video | Harbour Lights", artist: "Some Label", app: zen), art(336, 188), true),
            ("the artist's own channel: Artist - Song", Track(title: "Harbour Lights - Low Sun", artist: "Harbour Lights", app: zen), art(336, 188), true),
            ("a channel's title that isn't Artist - Song", Track(title: "Studio Tour - Part 2", artist: "Studio", app: zen), art(336, 188), false),
            ("two hours of ambient music: not a song", Track(title: "Deep Focus | 2 hours handpan music", artist: "Calm Channel", app: zen), art(336, 188), false),
        ] as [(String, Track, Data?, Bool)] {
            let got = CoverFinder.isSong(t, cover: cover)
            print(got == want ? "PASS " : "FAIL ", what, "->", got ? "looked up" : "not sent")
            if got != want { fails += 1 }
        }
        return fails == 0 ? 0 : 1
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

    private static func lettering(_ a: [String]) -> Int32 {
        guard a.count >= 2, let t = Double(a[0]) else { print("lettering <seconds> <out.png>"); return 2 }
        _ = NSApplication.shared
        return MainActor.assumeIsolated {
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
            guard let image = r.cgImage, let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, "public.png" as CFString, 1, nil) else { print("FAIL  nothing drawn"); return 1 }
            CGImageDestinationAddImage(d, image, nil)
            let s = Settings.shared, written = CGImageDestinationFinalize(d)
            print(written ? "drew" : "FAIL  not written", s.lyricsStyle.rawValue, String(format: "at %.2f s, size %.0f %%,", t, s.lyricsSize * 100), s.lyricsWeight.rawValue, s.lyricsMotion.rawValue)
            return written ? 0 : 1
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

    /// Listens as Tidewall does, to one add-on's state.
    private final class Ear: NSObject {
        let id: String
        private(set) var states: [[String: Any]] = []
        init(_ id: String, _ name: Notification.Name = Addon.Name.state) {
            self.id = id
            super.init()
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(heard(_:)), name: name, object: nil,
                                                                suspensionBehavior: .deliverImmediately)
        }
        @objc private func heard(_ n: Notification) {
            if let i = n.userInfo as? [String: Any], i["id"] as? String == id { states.append(i) }
        }
        /// The first state after the `since`th that `ok` accepts, waiting up to `seconds` for it.
        func state(since: Int, within seconds: Double, _ ok: ([String: Any]) -> Bool = { _ in true }) -> [String: Any]? {
            let end = Date().addingTimeInterval(seconds)
            repeat {
                if let s = states.dropFirst(since).first(where: ok) { return s }
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            } while Date() < end
            return nil
        }
    }

    private static func addon() throws -> Int32 {
        let id = "testglow", domain = "app.afterglow.test-" + id, center = DistributedNotificationCenter.default()
        precondition(id != "afterglow")
        UserDefaults.standard.removePersistentDomain(forName: domain)
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        // A test copy is app.afterglow too, so macOS keeps its menu-bar icon's state in your domain: it's put back exactly.
        func icon() -> [String: Any] { (UserDefaults.standard.persistentDomain(forName: "app.afterglow") ?? [:]).filter { $0.key.hasPrefix("NSStatusItem") } }
        let iconBefore = icon()
        defer {
            if !NSDictionary(dictionary: icon()).isEqual(to: iconBefore) {
                let rest = (UserDefaults.standard.persistentDomain(forName: "app.afterglow") ?? [:]).filter { !$0.key.hasPrefix("NSStatusItem") }
                UserDefaults.standard.setPersistentDomain(rest.merging(iconBefore) { $1 }, forName: "app.afterglow")
            }
        }
        var fails = 0
        func say(_ ok: Bool, _ what: String) { print(ok ? "PASS " : "FAIL ", what); fflush(stdout); if !ok { fails += 1 } }
        func values(_ s: [String: Any]?) -> [String: Any] { s?["values"] as? [String: Any] ?? [:] }
        func send(_ name: Notification.Name, _ info: [String: Any]) {
            center.postNotificationName(name, object: nil, userInfo: info, deliverImmediately: true)
        }
        func set(_ key: String, _ value: Any, to: String = id) { send(Addon.Name.set, ["id": to, "key": key, "value": value]) }
        let ear = Ear(id), asks = Ear(id, Addon.Name.request)
        var said = ""
        /// The panel a test copy would have shown (it only says where), from its `n`th such line on.
        func drops(after n: Int, within seconds: Double) -> [String] {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            return Array(said.components(separatedBy: "\n").filter { $0.hasPrefix("[panel] opens") }.dropFirst(n))
        }
        func dropped() -> Int { said.components(separatedBy: "\n").filter { $0.hasPrefix("[panel] opens") }.count }
        func number(_ line: String?, _ word: String) -> Int? {
            guard let parts = line?.components(separatedBy: " "), let i = parts.firstIndex(of: word), i + 1 < parts.count else { return nil }
            return Int(parts[i + 1])
        }
        func launch() throws -> Process {
            let p = Process(), out = Pipe()
            p.executableURL = Bundle.main.executableURL
            p.arguments = ["-addonID", id, "-enabled", "NO", "-helloTimeout", "4", "-ApplePersistenceIgnoreState", "YES"]
            p.standardOutput = out
            out.fileHandleForReading.readabilityHandler = { h in
                let text = String(decoding: h.availableData, as: UTF8.self)
                DispatchQueue.main.async { said += text }
            }
            try p.run()
            return p
        }
        func pretendTidewall() throws -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sleep")
            p.arguments = ["120"]
            try p.run()
            return p
        }
        func hello(_ pid: Int32, _ mode: String?) {
            send(Addon.Name.hello, ["pid": Int(pid), "menuBar": mode.map { [id: $0] } ?? [String: String]()])
        }

        // the manifest's keys, to compare the state with
        guard let url = Bundle.main.url(forResource: "TidewallAddon", withExtension: "json"),
              let m = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else { throw Failure("no manifest in the bundle") }
        let items = ((m["sections"] as? [[String: Any]]) ?? []).flatMap { $0["items"] as? [[String: Any]] ?? [] }
        let keys = Set(items.compactMap { $0["key"] as? String } + [(m["power"] as? [String: Any])?["key"] as? String ?? ""])

        let app = try launch()
        defer { if app.isRunning { app.terminate() } }
        let first = ear.state(since: 0, within: 15)
        say(first != nil, "a state at launch")
        guard let first else { return 1 }
        say(Set(first.keys) == ["id", "pid", "version", "values", "menuHidden"], "the state holds id, pid, version, values and menuHidden, nothing else")
        say((first["pid"] as? NSNumber)?.int32Value == app.processIdentifier && first["version"] as? String == Addon.version && first["menuHidden"] as? Bool == false,
            "its pid and version (\(first["version"] ?? "?")), and its icon shows")
        let v = values(first)
        say(Set(v.keys) == keys, "values name exactly the manifest's keys (\(v.count))")
        say(v.values.allSatisfy { PropertyListSerialization.propertyList($0, isValidFor: .binary) }, "every value is a property-list value")
        say([v["colorA"], v["colorB"]].allSatisfy { ($0 as? String)?.range(of: "^#[0-9a-f]{6}$", options: .regularExpression) != nil }, "colours as #rrggbb: \(v["colorA"] ?? "?"), \(v["colorB"] ?? "?")")
        say(v["hiddenDisplays"] is [String] && v["enabled"] as? Bool == false && v["glow"] as? Double == 0.6, "displays as strings; switched off by its launch argument; defaults")

        var tidewall = try pretendTidewall()
        defer { if tidewall.isRunning { tidewall.terminate() } }
        var n = ear.states.count
        hello(tidewall.processIdentifier, "tidewall")
        say(ear.state(since: n, within: 3) { $0["menuHidden"] as? Bool == true } != nil, "hello with \"tidewall\": the icon hides")

        func check(_ what: String, _ key: String, _ value: Any, _ ok: @escaping (Any?) -> Bool) {
            let n = ear.states.count
            set(key, value)
            let s = ear.state(since: n, within: 3)
            let now = values(s)[key].map { ($0 as? [String]).map { "[\($0.joined(separator: ", "))]" } ?? "\($0)" } ?? "missing"
            say(s != nil && ok(values(s)[key]), "\(what): \(key) is \(now)")
        }
        check("set a number", "glow", 0.25) { $0 as? Double == 0.25 }
        check("too big: brought into range", "thickness", 500) { $0 as? Double == 60 }
        check("a switch's value for a number: ignored", "thickness", true) { $0 as? Double == 60 }
        check("a word for a switch: ignored", "showTitle", "yes") { $0 as? Bool == true }
        check("set a switch", "showTitle", false) { $0 as? Bool == false }
        check("set a choice", "lyricsStyle", "Path") { $0 as? String == "Path" }
        check("a choice it doesn't have: ignored", "lyricsStyle", "Disco") { $0 as? String == "Path" }
        check("set a colour", "colorA", "#12AB34") { $0 as? String == "#12ab34" }
        check("not a colour: ignored", "colorA", "red") { $0 as? String == "#12ab34" }
        check("set a choice whose values are true/false", "ownColors", true) { $0 as? Bool == true }
        check("switch the light off", "motion", "Off") { $0 as? String == "Off" }
        check("Beat is stored as Music", "motion", "Music") { $0 as? String == "Music" }
        check("a choice's word instead of its value: ignored", "motion", "Beat") { $0 as? String == "Music" }
        check("set displays", "hiddenDisplays", ["TEST-DISPLAY-1"]) { $0 as? [String] == ["TEST-DISPLAY-1"] }
        check("displays that aren't strings: ignored", "hiddenDisplays", [1, 2]) { $0 as? [String] == ["TEST-DISPLAY-1"] }
        n = ear.states.count
        set("nope", 1)
        say(ear.state(since: n, within: 3).map { values($0)["nope"] == nil && values($0).count == keys.count } ?? false, "an unknown key: ignored")
        n = ear.states.count
        set("glow", 0.9, to: "otherglow")
        say(ear.state(since: n, within: 1) == nil && values(ear.states.last)["glow"] as? Double == 0.25, "a set for another add-on: not taken")

        // opened again from Finder or Spotlight (SIGUSR1 stands in): it asks Tidewall for its anchor, and drops from it
        let main = NSScreen.screens[0], anchor = NSRect(x: main.frame.midX - 15, y: main.frame.maxY - 24, width: 30, height: 24)
        var k = asks.states.count, d = dropped()
        kill(app.processIdentifier, SIGUSR1)
        let asked = asks.state(since: k, within: 1)
        say(asked?["request"] as? String == "openPanel" && Set(asked?.keys.map { $0 } ?? []) == ["id", "request"], "opened again while governed: it asks Tidewall for its anchor")
        send(Addon.Name.action, ["id": id, "action": "open", "anchor": [anchor.minX, anchor.minY, anchor.width, anchor.height]])
        let answered = drops(after: d, within: 1.6)
        say(answered.count == 1 && number(answered.first, "mid") == Int(anchor.midX.rounded()) && number(answered.first, "top") == Int(main.visibleFrame.maxY) - 6,
            "Tidewall answers with open and its anchor: the panel drops centred under it, and nothing else follows (\(answered.first ?? "nothing"))")
        k = asks.states.count
        d = dropped()
        kill(app.processIdentifier, SIGUSR1)
        let alone = drops(after: d, within: 1.8)
        say(asks.state(since: k, within: 0.1) != nil && alone.count == 1 && number(alone.first, "right") == Int(main.visibleFrame.maxX) - 6,
            "no answer within a second: it drops at the top right of the main screen (\(alone.first ?? "nothing"))")

        n = ear.states.count                            // (the steps above outlast the 4 s silence: Tidewall says hello again)
        hello(tidewall.processIdentifier, "tidewall")
        _ = ear.state(since: n, within: 3) { $0["menuHidden"] as? Bool == true }
        n = ear.states.count
        let t0 = Date()
        tidewall.terminate()
        let back = ear.state(since: n, within: 3) { $0["menuHidden"] as? Bool == false }
        say(back != nil, String(format: "Tidewall quits: the icon is back in %.2f s", Date().timeIntervalSince(t0)))
        let d2 = dropped()
        kill(app.processIdentifier, SIGUSR1)
        let own = drops(after: d2, within: 0.8)
        say(own.count == 1 && own[0].contains("from its icon"), "opened again with its own icon: the panel drops from the icon")

        tidewall = try pretendTidewall()
        n = ear.states.count
        hello(tidewall.processIdentifier, "both")
        say(ear.state(since: n, within: 3).map { $0["menuHidden"] as? Bool == false } ?? false, "hello with \"both\": the icon stays")
        n = ear.states.count
        hello(tidewall.processIdentifier, "tidewall")
        say(ear.state(since: n, within: 3).map { $0["menuHidden"] as? Bool == true } ?? false, "hello with \"tidewall\" again: hidden")
        let other = try pretendTidewall()
        defer { if other.isRunning { other.terminate() } }
        n = ear.states.count
        hello(other.processIdentifier, nil)
        say(ear.state(since: n, within: 1) == nil, "a hello from another Tidewall that doesn't name it: not for it, so no answer and still hidden")
        n = ear.states.count
        hello(tidewall.processIdentifier, nil)
        say(ear.state(since: n, within: 3).map { $0["menuHidden"] as? Bool == false } ?? false, "its own Tidewall stops naming it: the icon is back")
        n = ear.states.count
        hello(tidewall.processIdentifier, "tidewall")
        say(ear.state(since: n, within: 3).map { $0["menuHidden"] as? Bool == true } ?? false, "named again: hidden")
        n = ear.states.count
        let t1 = Date()
        let silent = ear.state(since: n, within: 8) { $0["menuHidden"] as? Bool == false }
        say(silent != nil, String(format: "no hello for the timeout (4 s here, 150 s really): the icon is back after %.1f s", Date().timeIntervalSince(t1)))
        tidewall.terminate()
        tidewall.waitUntilExit()
        n = ear.states.count
        hello(tidewall.processIdentifier, "tidewall")
        say(ear.state(since: n, within: 3).map { $0["menuHidden"] as? Bool == false } ?? false, "hello from a Tidewall that's gone: the icon stays")

        send(Addon.Name.action, ["id": id, "action": "checkUpdate"])
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        say(said.contains("[addon] action checkUpdate"), "the checkUpdate action arrives")
        send(Addon.Name.action, ["id": id, "action": "fullscreen"])
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        say(said.contains("[addon] action fullscreen") && said.contains("[fullscreen] opens on the display with the pointer"),
            "the fullscreen action arrives (a test copy only says what it would open)")
        send(Addon.Name.action, ["id": id, "action": "quit"])
        let end = Date().addingTimeInterval(5)
        while app.isRunning && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        say(!app.isRunning, "the quit action quits it")

        let again = try launch()
        defer { if again.isRunning { again.terminate() } }
        n = ear.states.count
        let v2 = values(ear.state(since: n, within: 15))
        say(v2["glow"] as? Double == 0.25 && v2["thickness"] as? Double == 60 && v2["lyricsStyle"] as? String == "Path" && v2["colorA"] as? String == "#12ab34",
            "started again: the settings Tidewall changed were saved")
        send(Addon.Name.action, ["id": id, "action": "quit"])
        let end2 = Date().addingTimeInterval(5)
        while again.isRunning && Date() < end2 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

        // offline: Tidewall's anchor, and where the panel hangs from it
        say(Addon.rect([10, 20, 30, 24] as [NSNumber]) == NSRect(x: 10, y: 20, width: 30, height: 24) && Addon.rect(["a"]) == nil
            && Addon.rect([1, 2, -3, 4] as [NSNumber]) == nil && Addon.rect([1, 2, 3] as [NSNumber]) == nil, "anchors are read, and nonsense is not")
        let area = NSRect(x: 0, y: 0, width: 1512, height: 949), size = CGSize(width: 300, height: 400)
        let under = Dropdown.frame(size: size, under: NSRect(x: 1200, y: 949, width: 30, height: 33), in: area)
        let edge = Dropdown.frame(size: size, under: NSRect(x: 1490, y: 949, width: 22, height: 33), in: area)
        say(under.midX == 1215 && under.maxY == 943 && edge.maxX == 1506, "the panel drops centred under the anchor, and stays on screen")
        return fails == 0 ? 0 : 1
    }

    /// Draws its controls as the panel's own key window does, without taking the keyboard from anyone.
    private final class ShotWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }
    /// The panel's material, as macOS draws it with Reduce Transparency: its window background, solid. (A visual
    /// effect view drawn off screen comes out a flat mid grey, darker than any real one.)
    private final class Backing: NSView {
        override func draw(_ r: NSRect) {
            NSColor.windowBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14).fill()
        }
    }
    /// ...and as if Afterglow were the app in front (it's the panel's look while you use it), still without being it.
    private final class ShotApp: NSApplication {
        override var isActive: Bool { true }
    }

    /// The panel, drawn off screen (a window far outside every display) in each state, for looking at.
    private static func shots(_ dir: String) throws {
        let app = ShotApp.shared
        app.setActivationPolicy(.accessory)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let r = try Renderer(shaderSource: App.shaderSource()), s = Settings.shared
        let idle = Scene(loader: ArtworkLoader(renderer: r)), playing = Scene(loader: ArtworkLoader(renderer: r))
        idle.audio.simulated = true
        playing.audio.simulated = true
        let song = Track(title: "Low Sun", artist: "Harbour Lights", album: "Tides", artKey: "made", playing: true)
        playing.update(song, art: MadeCover.make(for: song, side: 1400))
        let until = Date().addingTimeInterval(8)
        while playing.thumbnail == nil && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let screens = { [(key: "A", name: "Built-in Retina Display"), (key: "B", name: "Studio Display")] }
        struct Shot {
            let name, note: String; let playing: Bool; let tidewall: Neighbour.Presence; let fold: Panel.Fold?
            var silent = false, off = false, update = false, governed = false, noCover = false, call = false
        }
        let shots = [
            Shot(name: "playing", note: "Playing, Afterglow on its own (no Tidewall): the quiet Tidewall line at the foot", playing: true, tidewall: .absent, fold: nil),
            Shot(name: "idle", note: "Nothing playing", playing: false, tidewall: .absent, fold: nil),
            Shot(name: "governed", note: "Opened from Tidewall’s menu the first time (Tidewall carries Afterglow): the one-time note, All Settings in Tidewall", playing: true, tidewall: .running, fold: nil, governed: true),
            Shot(name: "cover", note: "Cover unfolded", playing: true, tidewall: .installed, fold: .cover),
            Shot(name: "lyrics", note: "Lyrics unfolded (Path, 120%, Sync 0.4 s earlier)", playing: true, tidewall: .running, fold: .lyrics),
            Shot(name: "nocover", note: "Cover as wallpaper off: Lyrics says what it needs", playing: true, tidewall: .absent, fold: .lyrics, noCover: true),
            Shot(name: "light", note: "Light unfolded (Beat), own colours", playing: true, tidewall: .absent, fold: .light),
            Shot(name: "more", note: "More unfolded, two displays", playing: false, tidewall: .running, fold: .more),
            Shot(name: "silent", note: "Playing without the sound permission", playing: true, tidewall: .absent, fold: nil, silent: true),
            Shot(name: "earbuds", note: "Bluetooth earbuds in call mode (they’re the input as well): why it sounds like a call, and the button", playing: true, tidewall: .absent, fold: nil, call: true),
            Shot(name: "update", note: "An update downloaded and waiting (it installs itself while you’re away)", playing: true, tidewall: .running, fold: nil, update: true),
            Shot(name: "off", note: "Switched off while a song plays: it can still be paused; Cover, Lyrics and Light grey out, More stays usable", playing: true, tidewall: .absent, fold: .more, off: true),
        ]
        var html = "<!doctype html><meta charset=utf-8><title>Afterglow panel</title><style>body{font:13px -apple-system;margin:24px;background:#d9d6d2}"
            + "h1{font-size:18px}section{display:inline-block;vertical-align:top;margin:0 18px 26px 0}p{max-width:300px;margin:4px 0 8px;color:#333}"
            + ".pair{display:flex;gap:14px}.light{background:linear-gradient(135deg,#9fb6d6,#e7c9b3);padding:14px;border-radius:10px}"
            + ".dark{background:linear-gradient(135deg,#1d2433,#3c2a3a);padding:14px;border-radius:10px}img{width:300px;display:block}</style>"
            + "<h1>Afterglow’s panel, drawn off screen</h1><p style='max-width:760px'>Drawn by <code>Afterglow --check shots</code> in a window outside every display. "
            + "Off screen AppKit draws switches in their inactive look: grey here where the open panel shows them in Ember's red (a switch is "
            + "on when its knob is on the right); sliders show their tint. The panel's material is drawn as macOS draws it with Reduce "
            + "Transparency (its window background), so text colours read as they will. The backdrops stand in for a desktop.</p>"
        for shot in shots {
            s.enabled = !shot.off
            s.ownColors = shot.fold == .light
            s.showCover = !shot.noCover
            s.lyricsStyle = shot.fold == .lyrics ? .path : .words
            s.lyricsSize = shot.fold == .lyrics ? 1.2 : 1
            s.lyricsLead = shot.fold == .lyrics ? 0.4 : 0
            s.governedNoteSeen = false
            html += "<section><b>\(shot.name)</b><p>\(shot.note)</p><div class=pair>"
            for dark in [false, true] {
                let neighbour = Neighbour(), watch = AudioWatch(idle.audio)
                neighbour.pretend = shot.tidewall
                neighbour.look()
                watch.pretend = shot.silent ? .silent : .hearing
                watch.watch(true)
                let updater = Updater(), addon = Addon()
                updater.pretend(shot.update ? .ready("1.2.0") : .current)
                addon.pretend(governed: shot.governed)
                let earbuds = Earbuds()
                earbuds.pretend(callMode: shot.call)
                let panel = Panel(scene: shot.playing ? playing : idle, audio: watch, neighbour: neighbour, updater: updater, addon: addon,
                                  earbuds: earbuds, unfolded: shot.fold, screens: screens)
                let host = NSHostingView(rootView: panel.fixedSize().environment(\.controlActiveState, .key))
                let size = host.fittingSize
                let back = Backing(frame: NSRect(origin: .zero, size: size))
                host.frame = back.bounds
                back.addSubview(host)
                let w = ShotWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height), styleMask: .borderless, backing: .buffered, defer: false)
                w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                w.isOpaque = false
                w.backgroundColor = .clear
                w.contentView = back
                w.orderBack(nil)
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                rep.size = size
                back.cacheDisplay(in: back.bounds, to: rep)
                w.orderOut(nil)
                watch.watch(false)
                let file = "\(shot.name)-\(dark ? "dark" : "light").png"
                try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(file))
                html += "<div class=\(dark ? "dark" : "light")><img src=\"\(file)\" alt=\"\(shot.note), \(dark ? "dark" : "light")\"></div>"
                print("drew", file, "\(Int(size.width))×\(Int(size.height))")
            }
            html += "</div></section>"
        }
        try html.write(toFile: (dir as NSString).appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    }

    private static func update(_ dir: String?) throws -> Int32 {
        var fails = 0
        func say(_ ok: Bool, _ what: String) { print(ok ? "PASS " : "FAIL ", what); fflush(stdout); if !ok { fails += 1 } }
        // signatures, with a key made here
        let key = Curve25519.Signing.PrivateKey(), pub = key.publicKey.rawRepresentation.base64EncodedString()
        func feed(_ m: Data, notes: String = "notes") throws -> [String: Any] {
            ["version": "2.0.0", "url": "https://github.com/x/y.zip", "sha256": String(repeating: "ab", count: 32), "size": 1000,
             "minimumSystemVersion": "15.0", "notes": notes, "signature": try key.signature(for: m).base64EncodedString()]
        }
        let right = Release.message(version: "2.0.0", sha: String(repeating: "ab", count: 32), size: 1000, minOS: "15.0", notes: "notes")
        let theirs = Data(String(decoding: right, as: UTF8.self).replacingOccurrences(of: "afterglow-update-v1", with: "tidewall-update-v1").utf8)
        say(Release(feed: try feed(right))?.isSigned(by: [pub]) == true, "a release signed with the key is taken")
        say(Release(feed: try feed(right))?.isSigned(by: [Updater.publicKey]) == false, "...and not with another key")
        say(Release(feed: try feed(right, notes: "other notes"))?.isSigned(by: [pub]) == false, "changed notes break the signature")
        say(Release(feed: try feed(theirs))?.isSigned(by: [pub]) == false, "a signature made for Tidewall's updates doesn't pass as Afterglow's")
        say(Updater.newer("1.10.0", than: "1.9.2") && !Updater.newer("1.1", than: "1.1.0") && Updater.mayDownload(URL(string: "https://github.com/a")!)
            && (Updater.env["AFTERGLOW_UPDATE_FEED"] != nil || !Updater.mayDownload(URL(string: "https://example.com/a")!)), "versions compare; only GitHub over https")
        if !Updater.devBuild {      // (tools/test.sh sets a test feed for this: what ships must not take it)
            let set = ProcessInfo.processInfo.environment.keys.filter { $0.hasPrefix("AFTERGLOW_UPDATE_") }.sorted()
            say(Updater.env.isEmpty && !Updater.mayDownload(URL(fileURLWithPath: "/tmp/Afterglow-v9.9.9.zip")),
                "a release build ignores the AFTERGLOW_UPDATE_* test variables (set here: \(set.isEmpty ? "none" : set.joined(separator: ", ")))")
        }
        guard let dir, let feedFile = ProcessInfo.processInfo.environment["AFTERGLOW_UPDATE_FEED"].flatMap(URL.init(string:)) else {
            print("(no test feed: tools/update-test.sh runs the rest)")
            return fails == 0 ? 0 : 1
        }
        guard Updater.devBuild else { throw Failure("a release build ignores test feeds") }
        let fm = FileManager.default, stage = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(".afterglow-update-\(getuid())")
        defer { try? fm.removeItem(at: stage) }
        func outcome() -> Updater.State {
            let u = Updater()
            u.check(manual: false)
            let end = Date().addingTimeInterval(60)
            while Date() < end {
                switch u.state {
                case .ready, .failed, .current, .blocked, .off: return u.state
                default: RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                }
            }
            return u.state
        }
        let got = outcome(), staged = stage.appendingPathComponent("9.9.9/Afterglow.app")
        say(got == .ready("9.9.9") && fm.fileExists(atPath: staged.path), "the test release is fetched, checked and waiting (\(got))")
        // tampered: the zip, then the notes
        let zip = URL(fileURLWithPath: dir).appendingPathComponent("Afterglow-v9.9.9.zip"), good = try Data(contentsOf: zip)
        var bad = good
        bad[bad.count / 2] ^= 0xff
        try bad.write(to: zip)
        let tampered = outcome()
        try good.write(to: zip)
        say(tampered == .failed("checksum mismatch"), "a changed zip is refused (\(tampered))")
        let json = try Data(contentsOf: feedFile)
        var j = try JSONSerialization.jsonObject(with: json) as! [String: Any]
        j["notes"] = "something else"
        try JSONSerialization.data(withJSONObject: j).write(to: feedFile)
        let unsigned = outcome()
        try json.write(to: feedFile)
        say(unsigned == .failed("the update information isn’t signed by Afterglow"), "changed update information is refused (\(unsigned))")

        // the install helper, on copies, opening nothing: a new copy that comes up stays; one that doesn't is rolled back
        let hash = Updater.codeHash(staged) ?? ""
        say(!hash.isEmpty, "the staged copy's code signature verifies")
        let ended = Process()
        ended.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try ended.run()
        ended.waitUntilExit()
        func version(_ app: URL) -> String? { NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }
        for comesUp in [true, false] {
            let place = URL(fileURLWithPath: dir).appendingPathComponent(comesUp ? "swap-ok" : "swap-back"), app = place.appendingPathComponent("Afterglow.app")
            try? fm.removeItem(at: place)
            try fm.createDirectory(at: place, withIntermediateDirectories: true)
            Updater.run("/usr/bin/ditto", [Bundle.main.bundleURL.path, app.path])
            let new = place.appendingPathComponent("new/Afterglow.app")
            Updater.run("/usr/bin/ditto", [staged.path, new.path])
            let alive = place.appendingPathComponent("alive"), result = place.appendingPathComponent("result")
            let script = Updater.installScript(app: app, new: new, previous: place.appendingPathComponent("previous.app"), alive: alive, result: result,
                                               version: "9.9.9", hash: hash, from: Addon.version, pid: ended.processIdentifier, waits: 15, opener: "/usr/bin/true")
            let sh = Process()
            sh.executableURL = URL(fileURLWithPath: "/bin/sh")
            sh.arguments = ["-c", script]
            try sh.run()
            let end = Date().addingTimeInterval(10)
            while sh.isRunning && Date() < end {
                if comesUp, version(app) == "9.9.9", !fm.fileExists(atPath: alive.path) { try "9.9.9".write(to: alive, atomically: true, encoding: .utf8) }
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            let said = (try? String(contentsOf: result, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "nothing"
            if comesUp {
                say(said == "ok 9.9.9" && version(app) == "9.9.9" && !fm.fileExists(atPath: place.appendingPathComponent("previous.app").path),
                    "the helper swaps the new copy in and lets the old one go once it's up (\(said))")
            } else {
                say(said == "rolledback 9.9.9" && version(app) == Addon.version, "a new copy that never comes up is replaced by the old one again (\(said))")
            }
            try? fm.removeItem(at: place)
        }
        return fails == 0 ? 0 : 1
    }

    private static func manifest() throws -> Int32 {
        var fails = 0
        func say(_ ok: Bool, _ what: String) { if !ok || CommandLine.arguments.contains("-verbose") { print(ok ? "PASS " : "FAIL ", what) }; if !ok { fails += 1 } }
        guard let url = Bundle.main.url(forResource: "TidewallAddon", withExtension: "json") else { throw Failure("no TidewallAddon.json in the bundle") }
        guard let m = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else { throw Failure("the manifest isn't a JSON object") }
        let info = Bundle.main.infoDictionary ?? [:]
        say(m["id"] as? String == "afterglow" && m["name"] as? String == "Afterglow", "id afterglow, name Afterglow")
        say(m["bundleId"] as? String == Bundle.main.bundleIdentifier, "bundleId is the app's (\(Bundle.main.bundleIdentifier ?? "?"))")
        let req = m["requires"] as? [String: Any]
        say(req?["macOS"] as? String == info["LSMinimumSystemVersion"] as? String && req?["arch"] as? [String] == ["arm64"], "requires macOS \(info["LSMinimumSystemVersion"] ?? "?") on arm64")
        say([m["tagline"], m["homepage"], m["license"]].allSatisfy { !(($0 as? String) ?? "").isEmpty } && (m["size"] as? Int ?? 0) > 0
            && ((m["features"] as? [[String: String]]) ?? []).count == 3 && ((m["tint"] as? [String]) ?? []).count == 2, "tagline, homepage, licence, size, three features, tint")

        if let name = m["preview"] as? String, let pic = Bundle.main.url(forResource: (name as NSString).deletingPathExtension, withExtension: (name as NSString).pathExtension),
           let src = CGImageSourceCreateWithURL(pic as CFURL, nil), let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
            let bytes = (try? FileManager.default.attributesOfItem(atPath: pic.path)[.size] as? Int) ?? 0
            say(w >= 1100 && w <= 1300 && h >= 680 && h <= 820 && bytes < 300_000, "preview \(name): \(w)×\(h), \(bytes / 1000) KB")
        } else { say(false, "the manifest's preview is in the bundle") }
        let power = m["power"] as? [String: Any] ?? [:]
        let sections = m["sections"] as? [[String: Any]] ?? []
        var items: [[String: Any]] = [power.merging(["type": "toggle", "label": m["name"] ?? ""]) { a, _ in a }]
        for sec in sections {
            say(!((sec["title"] as? String) ?? "").isEmpty, "every section has a title")
            items += sec["items"] as? [[String: Any]] ?? []
        }
        let keys = items.compactMap { $0["key"] as? String }
        say(keys.count == items.count && Set(keys).count == keys.count, "every item has a key, and each key once")
        let fields = Set(Settings.fields.map(\.key))
        say(Set(keys) == fields, "the manifest names exactly Settings' fields" + (Set(keys) == fields ? "" : ": missing \(fields.subtracting(keys).sorted()), unknown \(Set(keys).subtracting(fields).sorted())"))
        say(((m["menu"] as? [String]) ?? []).allSatisfy { keys.contains($0) } && (m["menu"] as? [String])?.isEmpty == false, "the menu names settings it has")
        let actions = m["actions"] as? [[String: Any]] ?? []
        say(actions.allSatisfy { a in (a["action"] as? String).map(Addon.actions.contains) == true && !((a["label"] as? String) ?? "").isEmpty }
            && actions.contains { $0["action"] as? String == "fullscreen" },
            "actions name ones it takes, each with a label, Full Screen among them (\(actions.compactMap { $0["action"] as? String }.joined(separator: ", ")))")

        let s = Settings.shared                   // (the checks' own domain: every value is its default)
        func number(_ v: Any?) -> Double? {
            guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            return n.doubleValue
        }
        func isBool(_ v: Any?) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }
        for it in items {
            guard let key = it["key"] as? String, fields.contains(key) else { continue }
            let f = Settings.field(key), type = it["type"] as? String ?? "", d = it["default"]
            say(it["label"] as? String == f.label, "\(key): label \"\(it["label"] ?? "")\" is the panel's \"\(f.label)\"")
            say(it["help"] as? String == f.help, "\(key): help is the panel's")
            switch f.kind {
            case .toggle:
                if type == "choice" {
                    let values = (it["options"] as? [[String: Any]])?.map { $0["value"] }
                    say(values?.count == 2 && values!.allSatisfy(isBool) && (values![0] as? Bool) == false && (values![1] as? Bool) == true, "\(key): a choice of false and true")
                } else { say(type == "toggle", "\(key): a toggle (is \(type))") }
                say(isBool(d) && d as? Bool == Settings.defaults[key] as? Bool, "\(key): default \(d ?? "none") is Settings' \(Settings.defaults[key] ?? "none")")
            case .choice(let options):
                // options are plain words, or {value, label} where the words differ from what's stored
                let raw = it["options"] as? [Any] ?? []
                let values = raw.map { ($0 as? String) ?? (($0 as? [String: Any])?["value"] as? String) ?? "?" }
                let words = raw.map { ($0 as? String) ?? (($0 as? [String: Any])?["label"] as? String) ?? "?" }
                say(type == "choice" && values == options, "\(key): a choice of \(options.joined(separator: ", ")) (is \(values.joined(separator: ", ")))")
                say(words == (f.words ?? options), "\(key): its choices read \((f.words ?? options).joined(separator: ", ")) (is \(words.joined(separator: ", ")))")
                say(d as? String == Settings.defaults[key] as? String, "\(key): default \(d ?? "none") is Settings' \(Settings.defaults[key] ?? "none")")
            case .slider(let r):
                let lo = number(it["min"]), hi = number(it["max"]), step = number(it["step"]) ?? 0
                say(type == "slider" && lo == r.lowerBound && hi == r.upperBound && step > 0, "\(key): a slider from \(r.lowerBound) to \(r.upperBound) (is \(lo ?? .nan) to \(hi ?? .nan), step \(step))")
                say(number(d) == Settings.defaults[key] as? Double, "\(key): default \(d ?? "none") is Settings' \(Settings.defaults[key] ?? "none")")
            case .color:
                say(type == "color" && (d as? String)?.lowercased() == Settings.defaultHex(key), "\(key): a colour, default \(d ?? "none") is Settings' \(Settings.defaultHex(key)) in sRGB")
            case .displays:
                say(type == "displays" && (d as? [Any])?.isEmpty == true, "\(key): displays, default none off")
            }
            // what Tidewall is sent is what it would show
            let wired = s.wire(key)
            let same: Bool
            switch f.kind {
            case .toggle: same = wired as? Bool == d as? Bool
            case .slider: same = wired as? Double == number(d)
            case .choice, .color: same = (wired as? String)?.lowercased() == (d as? String)?.lowercased()
            case .displays: same = (wired as? [String])?.isEmpty == true
            }
            say(same, "\(key): the state sends its default as the manifest says it (\(wired ?? "nothing"))")
            // dependsOn: keys it has, and values those keys can take
            func holds(_ x: Any) -> Bool {
                if let k = x as? String { return keys.contains(k) }
                if let list = x as? [Any] { return list.allSatisfy(holds) }
                guard let o = x as? [String: Any], let k = o["key"] as? String, fields.contains(k) else { return false }
                guard let v = o["is"] ?? o["not"] else { return true }
                if case .choice(let options) = Settings.field(k).kind { return (v as? String).map(options.contains) ?? false }
                return true
            }
            if let dep = it["dependsOn"] { say(holds(dep), "\(key): dependsOn names settings and values it has") }
        }
        print(fails == 0 ? "PASS  the manifest matches Settings: \(keys.count) settings, every key, kind, range, default and word" : "\(fails) problem(s)")
        return fails == 0 ? 0 : 1
    }

    private static func preview(_ a: [String]) throws {
        guard let out = a.first else { throw Failure("preview <out.jpg> [album]") }
        _ = NSApplication.shared
        let r = try Renderer(shaderSource: App.shaderSource()), size = CGSize(width: 1200, height: 750), scale = 2
        // nothing real: a cover made on this Mac for an invented song, and invented lines
        let song = Track(title: "Low Sun", artist: "Harbour Lights", album: a.count > 1 ? a[1] : "Slow Lights")       // (a made cover in Ember's reds)
        guard let data = MadeCover.make(for: song, side: 1400), let made = ArtworkLoader(renderer: r).load(data) else { throw Failure("no cover") }
        if let keep = UserDefaults.standard.string(forKey: "keepCover") { try data.write(to: URL(fileURLWithPath: keep)) }   // (-keepCover <png>)
        var u = Uniforms()
        (u.colorA, u.colorB) = (SIMD4(made.palette.a, 1), SIMD4(made.palette.b, 1))
        u.size = SIMD2(Float(size.width), Float(size.height))
        u.scale = Float(scale)
        (u.time, u.head, u.arc, u.travel, u.volume, u.band, u.bass, u.swell) = (40, 0.86, 0.7, 0.85, 1, 1, 0.5, 0.35)
        (u.coverAlpha, u.coverMix, u.coverBrightness, u.thickness, u.glow, u.lyricShade) = (1, 1, 1, 30, 0.8, 0.5)
        let w = Int(size.width) * scale, h = Int(size.height) * scale
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.format, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        let t = r.device.makeTexture(descriptor: d)!
        for _ in 0..<3 {
            let b = r.queue.makeCommandBuffer()!
            r.encode(u, old: nil, new: made.cover, into: t, buffer: b)
            b.commit(); b.waitUntilCompleted()
        }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        t.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let frame = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: info)!.makeImage()!
        let style = LyricsStyle(rawValue: UserDefaults.standard.string(forKey: "previewStyle") ?? "") ?? .lines
        // the lyrics, a moment into the second line
        let lyrics: CGImage? = MainActor.assumeIsolated {
            let s = Settings.shared
            (s.lyricsStyle, s.lyricsSize, s.lyricsWeight, s.lyricsMotion) = (style, 1, .bold, .lively)
            let lrc = "[00:00.00] every colour waits its turn\n[00:04.00] the light runs round the edge\n[00:09.00] and the cover drifts behind"
            let state = LyricsState()
            state.show(Lyrics(lrc: lrc, length: 14))
            state.song = song.name
            (state.accent, state.second) = LyricsColor.pick(made.palette)
            state.plain = LyricsColor.plain(made.palette)
            let at = UserDefaults.standard.object(forKey: "previewAt") == nil ? 6.2 : UserDefaults.standard.double(forKey: "previewAt")
            state.clock = { at }
            state.update(at: at, active: true)
            let ir = ImageRenderer(content: LyricsView(state: state, size: size).frame(width: size.width, height: size.height))
            ir.scale = CGFloat(scale)
            ir.isOpaque = false
            return ir.cgImage
        }
        // together, under a menu bar, at the catalogue's size (or -previewScale times it)
        let all = CGRect(origin: .zero, size: size), out2 = CGFloat(max(1, min(scale, UserDefaults.standard.integer(forKey: "previewScale"))))
        let c = CGContext(data: nil, width: Int(size.width * out2), height: Int(size.height * out2), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.scaleBy(x: out2, y: out2)
        c.interpolationQuality = .high
        c.draw(frame, in: all)
        if let lyrics { c.draw(lyrics, in: all) }
        let bar = CGRect(x: 0, y: size.height - 24, width: size.width, height: 24)
        c.setFillColor(CGColor(gray: 0, alpha: 0.22))
        c.fill(bar)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        let clock = NSAttributedString(string: "Fri 9:41", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white])
        clock.draw(at: NSPoint(x: size.width - 16 - clock.size().width, y: bar.minY + (24 - clock.size().height) / 2))
        // Afterglow's glyph, white as macOS draws a template on a dark menu bar
        let glyph = Ember.glyph, g = NSRect(x: size.width - 16 - clock.size().width - 14 - 16, y: bar.minY + 4, width: 16, height: 16)
        NSImage(size: g.size, flipped: false) { r in
            glyph.draw(in: r)
            NSColor.white.set()
            r.fill(using: .sourceAtop)
            return true
        }.draw(in: g)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = c.makeImage() else { throw Failure("nothing drawn") }
        var quality = 0.86, bytes = 0
        repeat {
            guard let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.jpeg" as CFString, 1, nil) else { throw Failure("can't write \(out)") }
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw Failure("can't write \(out)") }
            bytes = (try? FileManager.default.attributesOfItem(atPath: out)[.size] as? Int) ?? 0
            quality -= 0.06
        } while bytes >= 290_000 * Int(out2 * out2) && quality > 0.4
        print("drew \(out): \(Int(size.width * out2))×\(Int(size.height * out2)), \(bytes / 1000) KB, \(style.rawValue), album \(song.album)")
    }

    /// Full Screen, far outside every display: see the header.
    private static func fullscreen() throws -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        UserDefaults.standard.register(defaults: ["drawHidden": true])        // (this run only) the pretend desktop counts as seen
        var fails = 0
        func say(_ ok: Bool, _ what: String) { print(ok ? "PASS " : "FAIL ", what); fflush(stdout); if !ok { fails += 1 } }
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func until(_ t: Double) { let left = t - CACurrentMediaTime(); if left > 0 { wait(left) } }
        let r = try Renderer(shaderSource: App.shaderSource()), scene = Scene(loader: ArtworkLoader(renderer: r)), s = Settings.shared
        scene.audio.simulated = true
        var asked: [NowPlaying.Command] = []
        scene.control = { asked.append($0) }
        // nothing real: an invented song, with a cover made on this Mac
        let song = Track(title: "Paper Lanterns", artist: "The Quiet Coast", album: "Night Ferry", artKey: "made", playing: true, length: 228,
                         at: 40, when: Date().timeIntervalSince1970, canSeek: true)
        scene.update(song, art: MadeCover.make(for: song, side: 800))
        let loaded = Date().addingTimeInterval(8)
        while scene.art == nil && Date() < loaded { wait(0.05) }
        say(scene.art != nil, "an invented song with a made cover is playing")

        // a pretend desktop, far outside every display
        let deskFrame = NSRect(x: -30000, y: -30000, width: 1512, height: 982)
        let desk = NSWindow(contentRect: deskFrame, styleMask: .borderless, backing: .buffered, defer: false)
        let wall = SceneView(scene: scene, renderer: r, role: .wallpaper)
        wall.frame = NSRect(origin: .zero, size: deskFrame.size)
        desk.contentView = wall
        desk.orderBack(nil)
        wait(0.3)
        say(wall.drawing, "the desktop draws while the song plays")

        var rests: [String] = [], hides = 0
        let fs = FullScreen(scene: scene, renderer: r)
        fs.activates = false                                    // never takes the keyboard from you
        fs.hidePointer = { hides += 1 }                         // ...nor hides your pointer
        fs.onRest = { key, id, on in
            rests.append("\(key) \(id) \(on ? "rests" : "draws")")
            if key == "DESK" { wall.resting = on }
        }
        let frame = NSRect(x: -20000, y: -20000, width: 1512, height: 982)
        func open() { fs.open(frame: frame, key: "DESK", display: 7) }
        func press(_ w: NSWindow, _ code: UInt16, _ c: String, _ mods: NSEvent.ModifierFlags = []) {
            w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                         context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!)
            wait(0.05)
        }
        let t0 = CACurrentMediaTime()
        open()
        wait(0.4)
        guard let w = fs.window else { say(false, "it opens"); return 1 }
        say(w.frame == frame && w.level == .mainMenu && w.isOpaque && w.styleMask == .borderless,
            "it opens: one opaque borderless window over the whole display, at the menu bar's level")
        say((w.contentView?.subviews.first as? SceneView)?.role == .fullscreen && w.contentView?.subviews.count == 2 && scene.fullscreen,
            "it draws the scene itself, with the lyrics, the song and its controls over it")
        say(rests == ["DESK 7 rests"] && !wall.drawing, "the desktop under it rests (no frames), and Tidewall would be told display 7 is covered")
        say(!NSApp.isActive, "the check took no keyboard")
        say(fs.hintShown && s.fullscreenHintSeen, "the first time, the keys are shown (and that's remembered)")
        if let p = FullScreen.pointerScreen { say(NSMouseInRect(NSEvent.mouseLocation, p.frame, false), "it would open on the display with the pointer (\(p.localizedName))") }

        // the controls and the pointer
        until(t0 + 2.2)
        say(fs.controlsShown && hides == 0, "2.2 s after it opens, the controls are still there")
        until(t0 + 2.8)
        say(!fs.controlsShown, "after 2.5 s of stillness they're gone (the pointer too, when it's over the window)")
        func move() {
            w.contentView?.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: 400, y: 300), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }
        move()
        wait(0.05)
        say(fs.controlsShown, "the mouse moves: they're back at once")
        let t1 = CACurrentMediaTime()
        until(t1 + 1.5)
        move()
        until(t1 + 3.6)
        say(fs.controlsShown, "a move 1.5 s later starts the 2.5 s again (still there at 3.6 s)")
        until(t1 + 4.3)
        say(!fs.controlsShown, "...and they go 2.5 s after that move")
        move()
        fs.overControls = true
        let t2 = CACurrentMediaTime()
        until(t2 + 3.2)
        say(fs.controlsShown, "the pointer resting on the controls keeps them")
        fs.overControls = false
        until(t2 + 3.2 + 2.8)
        say(!fs.controlsShown, "off them, they go 2.5 s later")

        // keys
        press(w, 49, " ")
        say(fs.controlsShown, "a key brings the controls, so you see what it did")
        press(w, 123, "\u{F702}", [.numericPad, .function])
        press(w, 124, "\u{F703}", [.numericPad, .function])
        say(asked == [.playPause, .back, .next], "Space, ← and →: play or pause, previous, next (\(asked.map { "\($0)" }.joined(separator: ", ")))")
        let before = s.lyrics
        press(w, 37, "l")
        say(s.lyrics == !before && fs.toast == (before ? "Lyrics off" : "Lyrics: \(s.lyricsStyle.rawValue)"), "L switches the lyrics \(before ? "off" : "on"), and says so (\(fs.toast ?? "nothing"))")
        press(w, 37, "l")
        say(s.lyrics == before, "L again switches them back")
        asked = []
        fs.control(.seek(100))
        say(asked == [.seek(100)] && abs(fs.shownPosition() - 100) < 0.3, "a seek is passed on, and the line stands there until the player says where it went")

        // accessibility: VoiceOver on, or a control with the keyboard's focus, keeps the controls
        move()
        fs.voiceOver = { true }
        fs.accessibilityChanged()
        let t3 = CACurrentMediaTime()
        until(t3 + 3.2)
        say(fs.controlsShown, "with VoiceOver on, the controls stay (3.2 s still)")
        fs.voiceOver = { false }
        fs.accessibilityChanged()
        until(CACurrentMediaTime() + 2.8)
        say(!fs.controlsShown, "VoiceOver off again: they go 2.5 s later")
        fs.keyboardFocus = true
        let t4 = CACurrentMediaTime()
        until(t4 + 3.2)
        say(fs.controlsShown, "a control with the keyboard's focus keeps them (3.2 s still)")
        asked = []
        press(w, 49, " ")
        say(asked.isEmpty, "...and Space presses that control instead of playing or pausing")
        fs.keyboardFocus = false
        until(CACurrentMediaTime() + 2.8)
        say(!fs.controlsShown, "focus gone: they go 2.5 s later")
        fs.progressFocused = true
        asked = []
        let at = fs.shownPosition()
        press(w, 124, "\u{F703}", [.numericPad, .function])
        if case .seek(let to)? = asked.first { say(abs(to - (at + 10)) < 0.6, String(format: "the progress line focused: → moves 10 s on (%.1f to %.1f)", at, to)) }
        else { say(false, "the progress line focused: → moves 10 s on (asked \(asked))") }
        fs.progressFocused = false

        // layouts with several groups of controls (Glass, Clock): from one to the next is not leaving them
        fs.hover("left", true); fs.hover("middle", true); fs.hover("left", false)
        let stays = fs.overControls
        fs.hover("middle", false)
        say(stays && !fs.overControls, "from one group of controls to the next never counts as leaving them; leaving the last one does")

        // the ways out
        press(w, 3, "f")
        wait(0.5)
        say(!fs.isOpen && !w.isVisible && rests.last == "DESK 7 draws" && wall.drawing && !scene.fullscreen, "F leaves: the window goes, and the desktop under it draws again")
        for (code, c, mods, name) in [(UInt16(53), "\u{1b}", NSEvent.ModifierFlags(), "Esc"), (3, "f", [.control, .command], "⌃⌘F"), (13, "w", .command, "⌘W")] {
            open()
            wait(0.2)
            if let w = fs.window { press(w, code, c, mods) }
            wait(0.4)
            say(!fs.isOpen && wall.drawing && !scene.fullscreen, "\(name) leaves too")
        }

        // asked for again while it's up behind another app: it comes to the front, and stays open
        open()
        wait(0.2)
        say(!fs.hintShown, "the second time, no hint")
        if let w2 = fs.window {
            NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
            wait(0.05)
            let behind = w2.level == .normal
            fs.show()
            wait(0.1)
            say(behind && fs.window === w2 && w2.level == .mainMenu && fs.isOpen, "behind another app, choosing Full Screen brings it to the front; it doesn't close")
        }
        fs.close()
        wait(0.4)

        // switched off: Full Screen is asked for, so it still gets the cover
        s.enabled = false
        let off = Scene(loader: ArtworkLoader(renderer: r))
        off.audio.simulated = true
        off.update(song, art: MadeCover.make(for: song, side: 600))
        wait(1)
        let none = off.art == nil
        let offFS = FullScreen(scene: off, renderer: r)
        offFS.activates = false
        offFS.open(frame: frame, key: "OFF", display: 8)
        let got = Date().addingTimeInterval(5)
        while off.art == nil && Date() < got { wait(0.05) }
        say(none && off.art != nil && off.coverWanted, "switched off, no cover is loaded; opening Full Screen loads it")
        offFS.close()
        wait(0.4)
        s.enabled = true

        // Cover as wallpaper off: Full Screen still shows the cover, the desktop doesn't
        s.showCover = false
        open()
        wait(0.2)
        say(scene.coverWanted && !scene.desktopCover, "with Cover as wallpaper off, Full Screen still shows the cover, and the desktop doesn't")
        fs.close()
        wait(0.4)
        say(!scene.coverWanted && scene.desktopCover, "...and once it's gone, the desktop follows its own setting again")
        s.showCover = true
        say(rests.filter { $0.hasSuffix("rests") }.count == rests.filter { $0.hasSuffix("draws") }.count && hides == 0,
            "every rest it began was ended (\(rests.count / 2) times in and out), and your pointer was never hidden")
        desk.orderOut(nil)
        return fails == 0 ? 0 : 1
    }

    /// Full Screen, drawn off screen: see the header.
    private static func fullscreenShots(_ dir: String) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let r = try Renderer(shaderSource: App.shaderSource()), size = CGSize(width: 1280, height: 800), scale = 2, s = Settings.shared
        let w = Int(size.width) * scale, h = Int(size.height) * scale, all = CGRect(x: 0, y: 0, width: w, height: h)
        func wait(_ t: Double) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
        // nothing real: covers made on this Mac for invented songs, and invented lines
        let lrc = "[00:00.00] we kept the lanterns burning\n[00:04.00] long after the ferry left\n[00:08.50] the harbour hums in amber\n[00:13.00] and the tide forgets our names"
        func luminance(_ d: Data) -> Double {
            guard let img = CoverFinder.small(d, 32), let c = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128,
                                                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 0 }
            c.draw(img, in: CGRect(x: 0, y: 0, width: 32, height: 32))
            let p = c.data!.assumingMemoryBound(to: UInt8.self)
            return (0..<1024).reduce(0.0) { $0 + 0.2126 * Double(p[$1 * 4]) + 0.7152 * Double(p[$1 * 4 + 1]) + 0.0722 * Double(p[$1 * 4 + 2]) } / 1024 / 255
        }
        /// Of a few invented albums, the darkest or the lightest cover MadeCover makes for this artist. (Not a violet or magenta
        /// one: a cover's colours come through in the lyrics and the light, and those would muddle how Ember's own read.)
        func album(_ artist: String, lightest: Bool) -> (name: String, data: Data, light: Double) {
            func violet(_ d: Data) -> Bool {
                guard let i = CGImageSourceCreateWithData(d as CFData, nil).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }) else { return false }
                let a = OK.lab(Palette(image: i).a), h = (atan2(a.z, a.y) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
                return h > 270 && h < 350
            }
            let all = ["Night Ferry", "Amber Hours", "Low Tide", "Glasshouse", "Summer Static", "Coastline", "Westward", "Paper Moon", "Saltwater",
                       "Lantern Season", "Blue Hour", "Orchard"].compactMap { a in MadeCover.make(for: Track(title: "x", artist: artist, album: a)).map { (a, $0, luminance($0)) } }
                .filter { !violet($0.1) }
            return (lightest ? all.max { $0.2 < $1.2 } : all.min { $0.2 < $1.2 })!
        }
        func stage(_ t: Track, _ art: Data?) -> (Scene, FullScreen) {
            let scene = Scene(loader: ArtworkLoader(renderer: r))
            scene.audio.simulated = true
            if let art {
                scene.update(t, art: art)
                let end = Date().addingTimeInterval(8)
                while scene.art == nil && Date() < end { wait(0.05) }
                scene.words.show(Lyrics(lrc: lrc, length: Double(t.length)))
                scene.words.song = t.name
                scene.pretendPosition = 6.2 - Scene.lead         // a moment into the second line
            }
            let base = CACurrentMediaTime()
            for i in 0...240 { scene.advance(to: base + Double(i) / 60) }            // four seconds of its clock: the cover up, the words in
            let fs = FullScreen(scene: scene, renderer: r)
            fs.position = { 72 }
            return (scene, fs)
        }
        func background(_ scene: Scene) -> CGImage {
            var u = scene.uniforms(size: size, scale: CGFloat(scale), coverLayer: true, rimLayer: true, lock: false, notch: .zero)
            u.titleShade = 1                                     // (as Full Screen's own layer draws it)
            if scene.track.playing { (u.light, u.head, u.arc, u.travel, u.volume, u.band, u.bass, u.swell) = (1, 0.86, 0.7, 0.85, 1, 1, 0.5, 0.35) }  // the light mid-beat
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.format, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .shared
            let t = r.device.makeTexture(descriptor: d)!
            let b = r.queue.makeCommandBuffer()!
            r.encode(u, old: scene.oldCover, new: scene.newCover, into: t, buffer: b)
            b.commit(); b.waitUntilCompleted()
            var px = [UInt8](repeating: 0, count: w * h * 4)
            t.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            return CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: info)!.makeImage()!
        }
        @discardableResult func write(_ name: String, _ scene: Scene, _ fs: FullScreen) throws -> (back: CGImage, all: CGImage) {
            let back = background(scene)
            fs.backdrop = (back, CGFloat(scale))                // (glass is drawn from it: macOS draws none off screen)
            let top: CGImage? = MainActor.assumeIsolated {
                let ir = ImageRenderer(content: FullScreenView(fs: fs, scene: scene, size: size))
                ir.scale = CGFloat(scale)
                ir.isOpaque = false
                return ir.cgImage
            }
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.setFillColor(CGColor(gray: 0, alpha: 1))           // the window's own black, under the scene
            c.fill(all)
            c.draw(back, in: all)
            if let top { c.draw(top, in: all) } else { print("FAIL  no controls drawn for \(name)") }
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name + ".jpg")
            guard let image = c.makeImage(), let d = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { throw Failure("can't write \(name)") }
            CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            guard CGImageDestinationFinalize(d) else { throw Failure("can't write \(name)") }
            print("drew \(name).jpg \(w)×\(h)")
            return (back, image)
        }
        /// Relative luminance (Display P3) of every pixel of `image` in `box` (fractions of its width and height, from the top
        /// left), at a quarter of its size.
        func luminances(_ image: CGImage, _ box: CGRect) -> [Double] {
            let qw = w / 4, qh = h / 4
            var px = [UInt8](repeating: 0, count: qw * qh * 4)
            px.withUnsafeMutableBytes { raw in
                let c = CGContext(data: raw.baseAddress, width: qw, height: qh, bitsPerComponent: 8, bytesPerRow: qw * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                c.draw(image, in: CGRect(x: 0, y: 0, width: qw, height: qh))
            }
            func lin(_ v: UInt8) -> Double { let c = Double(v) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return (Int(box.minY * Double(qh))..<Int(box.maxY * Double(qh))).flatMap { y in (Int(box.minX * Double(qw))..<Int(box.maxX * Double(qw))).map { x in
                let i = (y * qw + x) * 4
                return 0.2290 * lin(px[i]) + 0.6917 * lin(px[i + 1]) + 0.0793 * lin(px[i + 2])
            } }
        }
        func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }

        (s.lyricsStyle, s.lyricsSize, s.lyricsWeight, s.lyricsMotion, s.lyrics) = (LyricsStyle(rawValue: UserDefaults.standard.string(forKey: "shotStyle") ?? "") ?? .words, 1, .bold, .lively, true)
        let now = Date().timeIntervalSince1970
        let darkArtist = "The Quiet Coast", lightArtist = "Marigold Avenue"
        let dark = UserDefaults.standard.string(forKey: "shotAlbum").flatMap { a in
            MadeCover.make(for: Track(title: "x", artist: darkArtist, album: a)).map { (name: a, data: $0, light: luminance($0)) }
        } ?? album(darkArtist, lightest: false)
        let light = album(lightArtist, lightest: true)
        // MadeCover only makes dusks, so for a light cover (white is common on real ones, and the hard case for white
        // controls) the lightest one is lightened by 2 EV: still made here, still no real artwork
        guard let raw = CIImage(data: light.data), let pale = CIContext().createCGImage(raw.applyingFilter("CIExposureAdjust", parameters: ["inputEV": 2.0])
                .applyingFilter("CIColorControls", parameters: ["inputSaturation": 0.8, "inputContrast": 0.85]), from: raw.extent),
              let paleData = NSBitmapImageRep(cgImage: pale).representation(using: .jpeg, properties: [.compressionFactor: 0.92]) else { throw Failure("no pale cover") }
        // and a near-white one: paper white, a white sun, a pale ground (painted here)
        let white = paintCover(SIMD3(0.98, 0.97, 0.95), SIMD3(0.88, 0.86, 0.83), SIMD3(1, 1, 1))
        let covers = [
            (name: "dark", track: Track(title: "Paper Lanterns", artist: darkArtist, album: dark.name, artKey: "made-dark", playing: true, length: 228, at: 72, when: now, canSeek: true),
             art: dark.data, brightness: 0.85, note: String(format: "a dark made cover (album “%@”, %.0f%% light), brightness as set (85%%)", dark.name, dark.light * 100)),
            (name: "light", track: Track(title: "Salt and Honey", artist: lightArtist, album: light.name, artKey: "made-light", playing: true, length: 251, at: 72, when: now, canSeek: true),
             art: paleData, brightness: 1.0, note: String(format: "a light cover: the lightest made one (album “%@”) lightened 2 EV, %.0f%% light, at full brightness", light.name, luminance(paleData) * 100)),
            (name: "white", track: Track(title: "White Rooms", artist: "Paper Harbour", album: "Linen", artKey: "made-white", playing: true, length: 205, at: 72, when: now, canSeek: false),
             art: white, brightness: 1.0, note: String(format: "a near-white cover painted here (%.0f%% light), at full brightness; a player that can't be moved through", luminance(white) * 100)),
        ]
        var contrast: [(String, String)] = []
        var drawn: [String: String] = [:]                       // file: what it shows
        for v in covers {
            s.brightness = v.brightness
            let (scene, fs) = stage(v.track, v.art)
            for shown in [true, false] {
                fs.pretend(controls: shown)
                let file = "glass-\(v.name)-\(shown ? "controls" : "still")"
                let made = try write(file, scene, fs)
                drawn[file] = "\(shown ? "Controls shown (the pointer moved)" : "Controls gone (2.5 s still)"), \(v.note)"
                guard shown else { continue }
                // what's behind the lyrics: the frame where words go, darkened by the veil as Full Screen lays it
                let veil = FullScreenView.veil(light: scene.coverLight, brightness: s.brightness)
                let band = luminances(made.back, CGRect(x: 0.1, y: 0.35, width: 0.8, height: 0.3)).map { $0 * pow(1 - veil, 2.2) }.sorted()
                let behind = band[band.count * 9 / 10]
                // the sung word's colour: the cover's accent, as the scene picks it
                let src = CGImageSourceCreateWithData(v.art as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }!
                let pal = Palette(image: src), accent = LyricsColor.values(pal).0, plain = LyricsColor.plain(pal)
                func lin(_ c: Float) -> Double { let c = Double(c); return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
                // (a plain accent: the sung word is white, the others 55% white over what's behind them)
                let ya = plain ? 1 : 0.2290 * lin(accent.x) + 0.6917 * lin(accent.y) + 0.0793 * lin(accent.z)
                let gamma = behind <= 0.0031308 ? behind * 12.92 : 1.055 * pow(behind, 1 / 2.4) - 0.055, dimmed = lin(Float(0.55 + 0.45 * gamma))
                // under the middle glass: its median (the type on it is a small part)
                let k = min(1.45, max(0.85, size.height / 900)), mw = min(520 * k, size.width - 80 * k - 40 * k - 400 * k)
                let glass = luminances(made.all, CGRect(x: (size.width - mw) / 2 / size.width + 0.02, y: (size.height - 104 * k) / size.height + 0.01,
                                                        width: mw / size.width - 0.04, height: 64 * k / size.height - 0.02)).sorted()
                let g = glass[glass.count / 2]
                let line = String(format: "behind the lyrics %.3f (veil %.0f%%): white words %.1f:1, the sung word %.1f:1", behind, veil * 100, ratio(1, behind), ratio(ya, behind))
                    + (plain ? String(format: " (marked by brightness: the other words %.1f:1, and the sung one %.1f:1 brighter than them)", ratio(dimmed, behind), ratio(1, dimmed)) : "")
                    + String(format: "; under the glass %.3f: white type %.1f:1", g, ratio(1, g))
                contrast.append((v.name, line))
                print("contrast, \(v.name) cover: \(line)")
            }
        }
        // the first time: the keys
        s.brightness = 0.85
        let (first, firstFS) = stage(covers[0].track, covers[0].art)
        firstFS.pretend(controls: true, hint: true)
        try write("glass-first-time", first, firstFS)
        drawn["glass-first-time"] = "The first time: the keys, for six seconds (the dark cover)"
        s.brightness = 0.85
        let (idle, idleFS) = stage(Track(), nil)
        idleFS.pretend(controls: true)
        try write("idle", idle, idleFS)
        drawn["idle"] = "Nothing playing, the way out shown"

        // the contact page
        let title = UserDefaults.standard.string(forKey: "title") ?? "Afterglow Full Screen"
        var html = "<!doctype html><meta charset=utf-8><title>\(title)</title><style>"
            + "body{font:14px -apple-system,system-ui;margin:28px;background:#0e0908;color:#f5ebe6}h1{font-size:22px;margin:0 0 6px}"
            + "p{max-width:980px;line-height:1.45;color:#b49d95}h2{font-size:18px;margin:34px 0 4px}"
            + ".row{display:grid;grid-template-columns:repeat(2,1fr);gap:14px;margin-top:10px;max-width:1700px}figure{margin:0}img{width:100%;display:block;border-radius:6px}"
            + "figcaption{font-size:12px;color:#b49d95;margin-top:5px}a{color:inherit}"
            + ".strip{border-collapse:separate;border-spacing:8px;margin-top:6px}.strip th{font-weight:600;color:#b49d95;text-align:left;font-size:12px;white-space:nowrap}"
            + ".strip td{width:22%}.strip img{border-radius:4px}</style>"
            + "<h1>\(title)</h1><p>Drawn by <code>Afterglow --check fullscreen-shots</code> at 2560×1600 (a 1280×800 pt display at 2×): "
            + "the background is the real renderer's frame, exactly as the desktop draws it; the lyrics, the song and the controls are Full Screen's own views. "
            + "Nothing real: covers made on this Mac (MadeCover) for invented songs and artists, and invented lyric lines, in the Words style a moment into the second line. "
            + "The controls are white on the picture (they don't follow light or dark mode), so “light and dark” here means a dark cover and a light one. "
            + "MadeCover only makes dusks, so the light one is a made cover lightened by 2 EV, standing in for the white covers real albums often have. "
            + "Glass: macOS draws no glass or material in a window off screen, so in these pictures it's drawn from the picture behind it (blurred, lifted a "
            + "little, lit at the rim); on screen it's the system's own Liquid Glass (macOS 26 and later) or its frosted material (macOS 15). Click any picture for full size.</p>"
            + "<h2>Contrast</h2><p>" + contrast.map { "<b>\($0.0) cover</b>: \($0.1)" }.joined(separator: "<br>")
            + "<br>(Behind the lyrics: the 90th percentile of the frame's luminance where words go, darkened by the veil Full Screen lays there. "
            + "The sung word: the cover's accent. Under the glass: the median of the middle piece, as drawn here.)</p>"
            + "<h2>Glass</h2><div class=row>"
        for file in ["glass-dark-controls", "glass-dark-still", "glass-light-controls", "glass-white-controls", "glass-white-still", "glass-first-time"] {
            html += "<figure><a href=\"\(file).jpg\"><img src=\"\(file).jpg\" alt=\"\(drawn[file] ?? file)\"></a><figcaption>\(drawn[file] ?? file)</figcaption></figure>"
        }
        html += "</div>"
        html += "<h2>Nothing playing</h2><div class=row><figure><a href=\"idle.jpg\"><img src=\"idle.jpg\" alt=\"Nothing playing\"></a><figcaption>\(drawn["idle"] ?? "")</figcaption></figure></div>"
        if UserDefaults.standard.object(forKey: "strip") == nil || UserDefaults.standard.bool(forKey: "strip") { html += try colourStrip(dir, renderer: r) }
        try html.write(toFile: (dir as NSString).appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        print("wrote index.html")
    }

    // MARK: lyric colours

    /// Covers made here for the colour checks, 600 px: a sky-to-ground gradient, a bright disc and a dark band, in one
    /// family of colours each, and two of MadeCover's. No artwork from anywhere.
    static func testCovers() -> [(name: String, data: Data)] {
        let paint = paintCover
        return [
            ("grey", paint(SIMD3(0.80, 0.80, 0.80), SIMD3(0.10, 0.10, 0.10), SIMD3(1, 1, 1))),
            ("washed-out dark", paint(SIMD3(0.17, 0.20, 0.22), SIMD3(0.05, 0.06, 0.07), SIMD3(0.40, 0.45, 0.47))),
            ("vivid red", paint(SIMD3(0.92, 0.12, 0.14), SIMD3(0.35, 0.02, 0.04), SIMD3(1, 0.55, 0.50))),
            ("deep blue", paint(SIMD3(0.10, 0.18, 0.62), SIMD3(0.02, 0.03, 0.18), SIMD3(0.45, 0.60, 1))),
            ("warm brown", paint(SIMD3(0.55, 0.38, 0.24), SIMD3(0.20, 0.12, 0.07), SIMD3(0.85, 0.65, 0.42))),
            ("made: Night Ferry", MadeCover.make(for: Track(title: "x", artist: "The Quiet Coast", album: "Night Ferry"), side: 600)!),
            ("made: Lantern Season", MadeCover.make(for: Track(title: "x", artist: "Marigold Avenue", album: "Lantern Season"), side: 600)!),
        ]
    }

    /// A test cover, 600 px: a sky-to-ground gradient, a bright disc and a dark band. (Made here: no artwork.)
    static func paintCover(_ top: SIMD3<Double>, _ bottom: SIMD3<Double>, _ spot: SIMD3<Double>) -> Data {
        let n = 600, space = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        func cg(_ v: SIMD3<Double>, _ a: Double = 1) -> CGColor { CGColor(colorSpace: space, components: [v.x, v.y, v.z, a])! }
        c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [cg(top), cg(bottom)] as CFArray, locations: [0, 1])!,
                             start: CGPoint(x: 0, y: n), end: CGPoint(x: 0, y: 0), options: [])
        c.drawRadialGradient(CGGradient(colorsSpace: space, colors: [cg(spot), cg(spot, 0)] as CFArray, locations: [0.35, 1])!,
                             startCenter: CGPoint(x: 380, y: 400), startRadius: 0, endCenter: CGPoint(x: 380, y: 400), endRadius: 170, options: [])
        c.setFillColor(cg(bottom * 0.6))
        c.fill(CGRect(x: 0, y: 70, width: n, height: 60))
        return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    }

    /// 1.1's lyric colours (a fixed warm yellow for any cover with little colour), for the before-and-after strip only.
    static func oldLyricColours(_ p: Palette) -> (SIMD3<Float>, SIMD3<Float>) {
        let labs = [p.a, p.b].map(OK.lab).sorted { $0.x > $1.x }
        func color(_ l: SIMD3<Float>, _ least: Float, _ grey: SIMD3<Float>) -> SIMD3<Float> { hypot(l.y, l.z) < 0.03 ? grey : OK.light(l, lightness: max(least, l.x)) }
        return (color(labs[0], 0.80, SIMD3(1, 0.86, 0.45)), color(labs[1], 0.66, SIMD3(0.66, 0.70, 0.78)))
    }

    /// The real tap, stopped, started and reopened at random moments: see the header.
    /// Earbuds that macOS made the input as they connected get the Mac's microphone instead, and only then (Earbuds.swift).
    private static func earbuds() -> Int32 {
        var fails = 0
        func say(_ ok: Bool, _ what: String) { print(ok ? "PASS " : "FAIL ", what); if !ok { fails += 1 } }
        typealias D = Earbuds.Device
        let buds = D(id: 10, bluetooth: true, inputs: 1, outputs: 0, rate: 16000)
        let mic = D(id: 20, builtIn: true, inputs: 1)
        let pick = { (input: D?, mic: D?, ago: Double?, allowed: Bool) in
            Earbuds.replacement(input: input, mic: mic, connectedAt: ago.map { 100 - $0 }, now: 100, allowed: allowed)
        }
        say(pick(buds, mic, 1, true) == 20, "earbuds made the input as they connect: the Mac's microphone instead")
        say(pick(buds, mic, 7.5, true) == 20, "still within the first seconds of the connect")
        say(pick(buds, mic, 30, true) == nil, "earbuds you choose as the input later stay the input")
        say(pick(buds, mic, nil, true) == nil, "earbuds that were the input before Afterglow started stay the input")
        var call = buds; call.inUse = true
        say(pick(call, mic, 1, true) == nil, "during a call (their microphone in use) nothing changes")
        say(pick(buds, mic, 1, false) == nil, "with the setting off (or Afterglow off) nothing changes")
        say(pick(buds, nil, 1, true) == nil, "a Mac without a microphone of its own: nothing changes")
        let usb = D(id: 30, inputs: 1)
        say(pick(usb, mic, 1, true) == nil, "a new input that isn't Bluetooth (a USB microphone) stays the input")
        say(pick(D(id: 10, bluetooth: true, inputs: 0, outputs: 2, rate: 44100), mic, 1, true) == nil, "earbuds with no microphone: nothing to move")

        let callOut = D(id: 11, bluetooth: true, inputs: 0, outputs: 1, rate: 16000), musicOut = D(id: 11, bluetooth: true, inputs: 0, outputs: 2, rate: 44100)
        let speakers = D(id: 40, builtIn: true, outputs: 2)
        say(Earbuds.inCallMode(input: buds, output: callOut), "earbuds as input and output at 1 channel, 16 kHz: call mode, the note shows")
        say(!Earbuds.inCallMode(input: mic, output: musicOut), "earbuds playing in stereo, the Mac's microphone the input: no note")
        say(!Earbuds.inCallMode(input: buds, output: speakers), "the Mac's speakers playing: no note, whatever the input")
        say(!Earbuds.inCallMode(input: nil, output: callOut), "no input at all: no note")
        say(Settings.defaults["earbudsMusic"] as? Bool == true, "Keep earbuds in music quality is on unless you switch it off")
        print(fails == 0 ? "All earbuds checks passed" : "\(fails) earbuds check(s) failed")
        return fails == 0 ? 0 : 1
    }

    private static func tap() -> Int32 {
        // A hung tap can take the whole process with it (its exit too): this says so and leaves at once instead.
        DispatchQueue.global().asyncAfter(deadline: .now() + 90) {
            print("FAIL  the check hung for 90 s (the tap's queue, most likely: stopping the device waits for sound stuck behind it)")
            fflush(stdout)
            _exit(1)
        }
        var fails = 0
        func say(_ ok: Bool, _ what: String) { print(ok ? "PASS " : "FAIL ", what); fflush(stdout); if !ok { fails += 1 } }
        let tap = AudioTap()
        tap.start()
        let until = Date().addingTimeInterval(10)
        while tap.state == .off, Date() < until { usleep(50_000) }
        if case .failed(let why) = tap.state { print("SKIP  the tap can't open here: \(why)"); tap.stop(); return 0 }
        guard tap.state != .off else { print("SKIP  the tap didn't open in 10 s (a permission question on screen?)"); tap.stop(); return 0 }
        /// Sound (or silence) is coming in from the tap: it's running, so a stop has sound in flight to wait for.
        func flowing(within seconds: Double) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { if tap.frame(at: CACurrentMediaTime()).time > 0 { return true }; usleep(2_000) }
            return false
        }
        guard flowing(within: 5) else {
            // (nothing playing, or a tap that hung as it started: only the second is a failure)
            guard tap.answers(within: 3) else { say(false, "the tap's queue hung as it opened (starting the device waited for sound stuck behind it)"); return 1 }
            print("SKIP  nothing comes in from the tap: play something first"); tap.stop(); return 0
        }
        var hung = 0, ran = 0
        for turn in 1...200 {
            if flowing(within: 1) { ran += 1 }
            usleep(UInt32.random(in: 0...12_000))
            switch turn % 3 {
            case 0: tap.restart()
            case 1: tap.stop(); tap.start()
            default: tap.stop(); usleep(UInt32.random(in: 0...12_000)); tap.start()
            }
            if !tap.answers(within: 3) { hung = turn; break }
        }
        print("      running when stopped: \(ran) of \(hung == 0 ? 200 : hung) turns")
        say(hung == 0, hung == 0 ? "200 stops, starts and reopens of the real tap at random moments: its queue always answered"
                                 : "the tap's queue hung at turn \(hung) (stopping the device waited for sound stuck behind it)")
        if hung == 0 {
            let back = Date().addingTimeInterval(5)
            while tap.state == .off, Date() < back { usleep(50_000) }
            say(tap.state != .off, "...and it's open again afterwards (\(tap.state))")
            tap.stop()
            say(tap.answers(within: 3), "...and closes")
        }
        print(fails == 0 ? "tap: never hangs" : "tap: \(fails) failed")
        return fails == 0 ? 0 : 1
    }

    /// The light in Beat through a tap's ups and downs, on made-up time: see the header.
    private static func light() throws -> Int32 {
        _ = NSApplication.shared
        var fails = 0
        func say(_ ok: Bool, _ what: String) { print(ok ? "PASS " : "FAIL ", what); fflush(stdout); if !ok { fails += 1 } }
        guard let r = try? Renderer(shaderSource: App.shaderSource()) else { print("SKIP  no Metal device: no scene can be made here"); return 0 }

        // the tap on its own: hearing means hearing lately
        let lone = AudioTap()
        lone.simulated = true
        lone.inject([AudioFrame(time: 0)], [])
        say(lone.state == .silent, "a tap that has never heard a thing is silent (and tried again)")
        lone.inject([AudioFrame(time: 0, level: 0.5, volume: 0.5)], [])
        say(lone.state == .hearing && lone.state(at: CACurrentMediaTime() + 4) == .quiet,
            "a tap that heard sound is hearing, and 4 s on with nothing more it's quiet, not hearing (and tried again)")

        Settings.shared.motion = .music
        let scene = Scene(loader: ArtworkLoader(renderer: r)), tap = scene.audio
        tap.simulated = true
        let music = AudioFrame(level: 0.6, bass: 0.5, full: 0.8, volume: 0.9)
        var t = CACurrentMediaTime()
        func uniforms() -> Uniforms { scene.uniforms(size: CGSize(width: 1512, height: 982), scale: 2, coverLayer: false, rimLayer: true, lock: false, notch: .zero) }
        func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.05 }
        /// How strong the light is at its brightest (the shader's `peak`, times how far the light is up).
        func shown(_ u: Uniforms) -> Float { u.light * (0.32 + 0.46 * u.volume + 0.22 * u.swell + (0.38 - 0.16 * u.volume - 0.22 * u.swell) * u.band) }
        /// The springs alone move at most about 0.035 a frame at 60 fps; a pop (something jumping to its goal) is more.
        let smoothly: Float = 0.05
        /// Runs `seconds` of frames; `sound` feeds the tap as it would hear it. Returns the weakest light shown and the
        /// biggest change of anything that shows from one frame to the next.
        @discardableResult func run(_ seconds: Double, every dt: Double = 1.0 / 60, sound: Bool = false) -> (weakest: Float, jump: Float) {
            var weakest: Float = 9, jump: Float = 0, before: Uniforms?
            for _ in 0..<Int((seconds / dt).rounded()) {
                t += dt
                if sound { var f = music; f.time = t; tap.inject([f], []) }
                scene.advance(to: t)
                let u = uniforms()
                weakest = min(weakest, shown(u))
                if let b = before {
                    jump = max(jump, abs(shown(u) - shown(b)), abs(u.light - b.light),
                               u.light * max(abs(u.volume - b.volume), abs(u.band - b.band), abs(u.bass - b.bass), abs(u.arc - b.arc)))
                }
                before = u
            }
            return (weakest, jump)
        }

        // nothing playing: no light, and a failed tap isn't tried
        tap.forced = .failed("macOS refused the audio tap.")
        let idle = run(30, every: 0.1)
        say(idle.weakest == 0 && uniforms().light == 0 && tap.restarts == 0, "nothing playing: no light at all, and no tries")
        tap.forced = nil

        // a song, heard
        let song = Track(title: "Paper Lanterns", artist: "The Quiet Coast", album: "Harbour", playing: true)
        scene.update(song, art: nil)
        run(4, sound: true)
        var u = uniforms()
        say(u.light == 1 && near(u.volume, 0.9) && near(u.band, 0.8), String(format: "a song heard: the light follows it (volume %.2f, band %.2f)", u.volume, u.band))

        // the tap goes deaf but goes on saying it hears (2026-12-20: after a sleep the light went out until relaunch)
        tap.forced = .hearing
        let early = run(2.4)
        u = uniforms()
        say(u.volume < 0.25 * 0.45, String(format: "...2.4 s on, on its way to Flow's pace in a crossfade, not a switch (volume %.2f of 0.45)", u.volume))
        let late = run(7.6), deaf = (weakest: min(early.weakest, late.weakest), jump: max(early.jump, late.jump))
        u = uniforms()
        say(deaf.weakest > 0.2 && u.light == 1, String(format: "the tap goes deaf mid-song: the light stays (never under %.2f)", deaf.weakest))
        say(near(u.volume, 0.45) && near(u.band, 0.3) && u.bass < 0.01, String(format: "...and moves as Flow does (volume %.2f, band %.2f)", u.volume, u.band))
        say(deaf.jump < smoothly, String(format: "...crossfading, never a jump (at most %.3f a frame at 60 fps)", deaf.jump))

        // it fails: tried again and again, less and less often, never giving up
        tap.forced = .failed("macOS refused the audio tap.")
        var tries: [Double] = [], seen = tap.restarts, start = t, weakest: Float = 9
        for _ in 0..<6000 {                                                     // ten minutes
            weakest = min(weakest, run(0.1, every: 0.1).weakest)
            if tap.restarts != seen { seen = tap.restarts; tries.append(t - start) }
        }
        let gaps = zip(tries, [0] + tries).map { $0 - $1 }
        print("      tried after " + gaps.prefix(7).map { String(format: "%.1f", $0) }.joined(separator: ", ") + String(format: " … s, %d times in ten minutes", tries.count))
        say(tries.count > 8, "a failed tap is tried again past 8 times (\(tries.count) in ten minutes)")
        say(gaps.count > 5 && zip(gaps.prefix(5), [2.0, 4, 8, 16, 30]).allSatisfy { abs($0 - $1) < 0.15 } && gaps.dropFirst(4).allSatisfy { abs($0 - 30) < 0.15 },
            "...after 2 s, 4 s, 8 s, 16 s, then every 30 s")
        say(weakest > 0.2, String(format: "...and the light stays meanwhile (never under %.2f)", weakest))
        for state in [AudioTap.State.silent, .quiet] {
            tap.forced = state
            let before = tap.restarts
            run(120, every: 0.1)
            say(tap.restarts - before >= 3, "a \(state) tap is tried again too (\(tap.restarts - before) times in two minutes)")
        }

        // the Mac wakes: the tap opens again at once, and its tries start again from 2 s
        tap.forced = .failed("macOS refused the audio tap.")
        run(40, every: 0.1)
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            var before = tap.restarts
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            let woke = tap.restarts - before
            before = tap.restarts
            start = t
            while tap.restarts == before, t - start < 60 { run(0.1, every: 0.1) }
            say(woke == 1 && abs(t - start - 2) < 0.15, String(format: "%@: opened again at once, and tried again %.1f s later", name.rawValue, t - start))
        }

        var woken = tap.restarts
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        say(tap.restarts - woken == 1, "a wake and a screens-wake together open it again once (\(tap.restarts - woken))")
        run(2, every: 0.1)
        tap.forced = .hearing
        run(2, every: 0.1)
        woken = tap.restarts
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        say(tap.restarts == woken, "a wake while the tap hears leaves it alone")
        tap.forced = .failed("macOS refused the audio tap.")
        run(40, every: 0.1)

        // it hears again: back to the music in a crossfade
        tap.forced = nil
        let flow = uniforms()
        let first = run(0.3, sound: true)
        u = uniforms()
        say(u.volume - flow.volume < 0.25 * (0.9 - flow.volume), String(format: "hearing again: 0.3 s on, crossfading, not switched (volume %.2f of 0.90)", u.volume))
        let back = run(3.7, sound: true)
        u = uniforms()
        say(near(u.volume, 0.9) && near(u.band, 0.8), String(format: "...and with the music again 4 s on (volume %.2f, band %.2f)", u.volume, u.band))
        say(max(first.jump, back.jump) < smoothly, String(format: "...crossfading, never a jump (at most %.3f a frame at 60 fps)", max(first.jump, back.jump)))

        // Flow, then Beat again mid-song: the new tap takes a moment to hear, and meanwhile the light stays Flow's
        Settings.shared.motion = .flow
        run(3, sound: true)
        let flowing = uniforms()
        Settings.shared.motion = .music
        tap.forced = .starting
        let opening = run(0.5)
        tap.forced = nil
        let again = run(0.3, sound: true)
        u = uniforms()
        say(opening.weakest > shown(flowing) - 0.02 && again.weakest > shown(flowing) - 0.02,
            String(format: "Flow, then Beat again: no dimming while the new tap starts (never under %.2f, Flow is %.2f)", min(opening.weakest, again.weakest), shown(flowing)))
        say(u.volume - flowing.volume < 0.25 * (0.9 - flowing.volume), String(format: "...it crossfades into the music (0.3 s on: volume %.2f)", u.volume))
        let settled = run(3.7, sound: true)
        u = uniforms()
        say(near(u.volume, 0.9) && max(opening.jump, again.jump, settled.jump) < smoothly,
            String(format: "...and follows it 4 s on (volume %.2f), never a jump (at most %.3f a frame)", u.volume, max(opening.jump, again.jump, settled.jump)))

        // the song stops: the light goes, and nothing is tried
        tap.forced = .failed("macOS refused the audio tap.")
        scene.update(Track(title: song.title, artist: song.artist, playing: false), art: nil)
        let fading = run(3)
        let before = tap.restarts
        let stopped = run(60, every: 0.1)
        say(uniforms().light == 0 && stopped.weakest == 0 && tap.restarts == before, "paused: the light goes out and stays out, and nothing is tried")
        say(fading.jump < smoothly, String(format: "...fading, never a jump (at most %.3f a frame at 60 fps)", fading.jump))

        // a video (as Zen reports YouTube: no album, a wide 336×188 thumbnail): the light only, never on the desktop
        tap.forced = nil
        let wide: Data = {
            let c = CGContext(data: nil, width: 336, height: 188, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 336, height: 188))
            return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .jpeg, properties: [:])!
        }()
        func video(_ title: String, playing: Bool = true) -> Track { Track(title: title, artist: "Some Channel", app: "app.zen-browser.zen", artKey: "v-" + title, playing: playing) }
        // hovering over a thumbnail: a muted preview, playing for a second
        scene.update(video("A preview"), art: wide)
        let preview = run(1.2)
        say(preview.weakest == 0 && uniforms().light == 0, "a video playing for a second (a hover preview): no light")
        // a muted preview held longer, on Beat: still no light, for nothing is heard
        let muted = run(3)
        say(muted.weakest == 0 && uniforms().light == 0, "...held 4 s, on Beat, with no sound at all (previews are muted): still no light")
        // a video with sound: after 2 s the light, but never the thumbnail on the desktop
        scene.update(video("A talk"), art: wide)
        run(2.5, sound: true)
        for _ in 0..<20 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }     // (its picture loads for the colours)
        run(1.5, sound: true)
        u = uniforms()
        say(u.light > 0.99 && !scene.coverWanted && !scene.isSong, String(format: "a video with sound: the light (%.2f), and no thumbnail on the desktop", u.light))
        scene.update(video("A talk", playing: false), art: nil)
        run(3)

        print(fails == 0 ? "light: never gone while a song plays, never on without one" : "light: \(fails) failed")
        return fails == 0 ? 0 : 1
    }

    /// The helper's lines, decoded as NowPlaying reads them: a flag written as true/false or as a number (1.2.0's helper
    /// boxed canSeek as the number 1 and every line was dropped), a field of the wrong type, and the line as the helper
    /// writes it now, through NSJSONSerialization. None may be lost.
    private static func nowplaying() -> Int32 {
        var fails = 0
        func say(_ ok: Bool, _ what: String) { print(ok ? "PASS " : "FAIL ", what); if !ok { fails += 1 } }
        func line(_ s: String) -> NowPlaying.Line? { NowPlaying.Line.read(Data(s.utf8)) }
        let base = #""title":"Song","artist":"Someone","playing":true,"length":213,"at":12.5,"when":0,"rate":1"#
        let asBool = line("{\(base),\"canSeek\":true}"), asNumber = line("{\(base),\"canSeek\":1}")
        say(asBool?.canSeek == true && asBool?.title == "Song", "canSeek as true: the line is read")
        say(asNumber?.canSeek == true && asNumber?.title == "Song", "canSeek as the number 1: the line is still read")
        say(line("{\(base)}")?.canSeek == nil, "no canSeek: the line is read, the flag unknown")
        let odd = line(#"{"title":42,"artist":"Someone","playing":1,"length":213.0,"at":"soon"}"#)
        say(odd?.artist == "Someone" && odd?.title == nil && odd?.playing == true && odd?.length == 213 && odd?.at == nil,
            "fields of the wrong type are skipped one by one, not the line")
        // as the helper writes it (an Objective-C BOOL boxes as a JSON boolean; a bare comparison as a number)
        for (what, flag) in [("a BOOL", NSNumber(value: true)), ("a number", NSNumber(value: 1))] {
            let data = try? JSONSerialization.data(withJSONObject: ["title": "Song", "playing": NSNumber(value: true), "canSeek": flag],
                                                   options: .sortedKeys)
            say(data.flatMap { NowPlaying.Line.read($0) }?.canSeek == true, "a line serialized with canSeek as \(what) is read")
        }
        print(fails == 0 ? "now playing: every line is read" : "now playing: \(fails) failed")
        return fails == 0 ? 0 : 1
    }

    private static func colours() -> Int32 {
        var fails = 0
        func say(_ ok: Bool, _ what: String) { print(ok ? "PASS " : "FAIL ", what); if !ok { fails += 1 } }
        func deg(_ r: Float) -> Float { (r * 180 / .pi + 360).truncatingRemainder(dividingBy: 360) }
        func describe(_ v: SIMD3<Float>) -> String {
            let l = OK.lab(v), c = hypot(l.y, l.z)
            return String(format: "L %.2f C %.3f", l.x, c) + (c > 0.02 ? String(format: " h %.0f°", deg(atan2(l.z, l.y))) : "")
        }
        for (name, data) in testCovers() {
            guard let src = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { say(false, "\(name): read"); continue }
            let p = Palette(image: image), (a, b) = LyricsColor.values(p), (oa, _) = oldLyricColours(p)
            // the cover's own pixels, in OKLab
            let n = 48
            var px = [UInt8](repeating: 0, count: n * n * 4)
            px.withUnsafeMutableBytes { raw in
                let c = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            }
            let labs = (0..<n * n).map { i in OK.lab(SIMD3(Float(px[i * 4]), Float(px[i * 4 + 1]), Float(px[i * 4 + 2])) / 255) }
            let coloured = labs.filter { hypot($0.y, $0.z) > 0.008 }
            /// How much of the cover's coloured part has this colour's hue (within 30°).
            func share(_ v: SIMD3<Float>) -> Float {
                let l = OK.lab(v), h = atan2(l.z, l.y)
                let near = coloured.filter { abs(remainder(atan2($0.z, $0.y) - h, 2 * .pi)) < .pi / 6 }.count
                return Float(near) / Float(max(1, coloured.count))
            }
            let la = OK.lab(a), lb = OK.lab(b), ca = hypot(la.y, la.z), grey = Float(coloured.count) / Float(labs.count) < 0.05
            let readable = la.x >= 0.78 && lb.x >= 0.62
            print("      \(name): accent \(describe(a)), second \(describe(b)); 1.1's accent \(describe(oa))")
            if grey {
                say(ca < 0.02 && readable, "\(name): white words and a cool grey second, no colour brought in")
            } else {
                say(share(a) >= 0.15 && share(b) >= 0.15 && readable,
                    "\(name): both colours are hues the cover has (\(Int(share(a) * 100))% and \(Int(share(b) * 100))% of its coloured part), light enough to read")
                if p.a == SIMD3(0.97, 0.97, 1.0) {                 // (a cover with little colour: tinted, modestly)
                    say(ca >= 0.04 && ca <= 0.11, "\(name): little colour, so tinted modestly (chroma \(String(format: "%.3f", ca)))")
                }
            }
        }
        // a colourless accent can't mark the sung word: the others are dimmed instead (and nothing else is coloured)
        func palette(_ d: Data) -> Palette { Palette(image: CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }!) }
        let covers = Dictionary(uniqueKeysWithValues: testCovers().map { ($0.name, $0.data) })
        let white = paintCover(SIMD3(0.98, 0.97, 0.95), SIMD3(0.88, 0.86, 0.83), SIMD3(1, 1, 1))
        say(LyricsColor.plain(palette(covers["grey"]!)) && LyricsColor.plain(palette(white)) && !LyricsColor.plain(palette(covers["vivid red"]!))
            && !LyricsColor.plain(palette(covers["deep blue"]!)), "grey and near-white covers mark the sung word by brightness; coloured ones by their accent")
        say(Lettering.rest(0.94, true) == 0.55 && Lettering.rest(0.3, true) == 0.3 && Lettering.rest(0.94, false) == 0.94,
            "marked by brightness, the words that aren't sung are dimmed to 55% (never brightened); otherwise as each style has them")
        if let r = try? Renderer(shaderSource: App.shaderSource()) {
            let scene = Scene(loader: ArtworkLoader(renderer: r))
            scene.audio.simulated = true
            scene.update(Track(title: "White Rooms", artist: "Paper Harbour", artKey: "white", playing: true), art: white)
            let end = Date().addingTimeInterval(8)
            while scene.art == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            say(scene.words.plain, "a near-white cover on screen: its lyrics are marked by brightness (on the desktop, the lock screen and Full Screen alike)")
        } else { print("SKIP  no Metal device: a near-white cover on screen isn't checked") }
        return fails == 0 ? 0 : 1
    }

    /// The lyrics over each test cover, with 1.1's colours and with these, in Words and Path: for the contact page.
    static func colourStrip(_ dir: String, renderer r: Renderer) throws -> String {
        let size = CGSize(width: 800, height: 500), scale = 1, w = Int(size.width), h = Int(size.height), s = Settings.shared
        let lrc = "[00:00.00] we kept the lanterns burning\n[00:04.00] long after the ferry left\n[00:08.50] the harbour hums in amber\n[00:13.00] and the tide forgets our names"
        var html = "<h2>Lyrics colours: 1.1 and now</h2><p>Lyrics over covers made here (no artwork): each cover's lyrics in 1.1's colours "
            + "and in the new ones, in Words (the sung word in the accent) and Path (accent and second colour). 1.1 put a fixed warm yellow on any cover "
            + "with little colour; now the words take the cover's own hue, lifted a little, and a grey cover gets white.</p>"
            + "<table class=strip><tr><th></th><th>Words, 1.1</th><th>Words, now</th><th>Path, 1.1</th><th>Path, now</th></tr>"
        let (keepStyle, keepBright) = (s.lyricsStyle, s.brightness)
        defer { (s.lyricsStyle, s.brightness) = (keepStyle, keepBright) }
        s.brightness = 0.85
        for (index, cover) in testCovers().enumerated() {
            guard let made = ArtworkLoader(renderer: r).load(cover.data) else { continue }
            var u = Uniforms()
            (u.colorA, u.colorB) = (SIMD4(made.palette.a, 1), SIMD4(made.palette.b, 1))
            u.size = SIMD2(Float(size.width), Float(size.height))
            u.scale = Float(scale)
            (u.time, u.head, u.arc, u.travel, u.volume, u.band, u.bass, u.swell) = (40, 0.86, 0.7, 0.85, 1, 1, 0.5, 0.35)
            (u.coverAlpha, u.coverMix, u.coverBrightness, u.thickness, u.glow, u.lyricShade, u.titleShade, u.light) = (1, 1, 0.85, 18, 0.6, 1, 1, 1)
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.format, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .shared
            let t = r.device.makeTexture(descriptor: d)!, b = r.queue.makeCommandBuffer()!
            r.encode(u, old: nil, new: made.cover, into: t, buffer: b)
            b.commit(); b.waitUntilCompleted()
            var px = [UInt8](repeating: 0, count: w * h * 4)
            t.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            let frame = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!.makeImage()!
            html += "<tr><th>\(cover.name)</th>"
            for style in [LyricsStyle.words, .path] {
                for now in [false, true] {
                    let (a, c2) = now ? LyricsColor.values(made.palette) : oldLyricColours(made.palette)
                    let top: CGImage? = MainActor.assumeIsolated {
                        s.lyricsStyle = style
                        let state = LyricsState()
                        state.show(Lyrics(lrc: lrc, length: 20))
                        state.song = "colours \(index)"
                        state.accent = Color(.displayP3, red: Double(a.x), green: Double(a.y), blue: Double(a.z))
                        state.second = Color(.displayP3, red: Double(c2.x), green: Double(c2.y), blue: Double(c2.z))
                        state.plain = now && LyricsColor.plain(made.palette)
                        let at = style == .words ? 6.2 : 7.0
                        state.clock = { at }
                        state.update(at: at, active: true)
                        let ir = ImageRenderer(content: LyricsView(state: state, size: size).frame(width: size.width, height: size.height))
                        ir.scale = CGFloat(scale)
                        ir.isOpaque = false
                        return ir.cgImage
                    }
                    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                    c.draw(frame, in: CGRect(x: 0, y: 0, width: w, height: h))
                    if let top { c.draw(top, in: CGRect(x: 0, y: 0, width: w, height: h)) }
                    let file = "colours-\(index)-\(style.rawValue.lowercased())-\(now ? "now" : "1.1").jpg"
                    guard let image = c.makeImage(), let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: dir).appendingPathComponent(file) as CFURL, "public.jpeg" as CFString, 1, nil) else { continue }
                    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
                    _ = CGImageDestinationFinalize(dest)
                    html += "<td><a href=\"\(file)\"><img src=\"\(file)\" alt=\"\(cover.name), \(style.rawValue), \(now ? "new colours" : "1.1 colours")\"></a></td>"
                }
            }
            html += "</tr>"
            print("drew the colour strip for \(cover.name)")
        }
        return html + "</table>"
    }
}
