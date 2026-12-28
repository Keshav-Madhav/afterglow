import AppKit
import Combine
import IOKit.pwr_mgt
import ImageIO
import QuartzCore

/// Everything that moves. One scene is shared by all displays.
final class Scene: ObservableObject {
    @Published private(set) var track = Track()
    @Published private(set) var thumbnail: NSImage?
    @Published private(set) var coverLight: Float = 0     // how light the cover's middle is (Palette.centreLight)
    private(set) var art: (key: String, data: Data)?        // the picture the cover on screen was made from (Full Screen shows it)
    @Published private(set) var titleVisible = false
    enum LockStage { case alone, touched, typing, typingLong }
    @Published private(set) var lockStage = LockStage.alone
    @Published private(set) var caption = Track()  // the song the cover on screen belongs to

    let settings = Settings.shared
    let audio = AudioTap()
    let words = LyricsState()
    private let lyricsFinder = LyricsFinder()
    private var lyricsAsked = false, shade: Float = 0             // how far the middle of the cover is darkened for lyrics
    var onWake: (() -> Void)?                      // something changed: drawing is needed again
    var onHide: ((Bool) -> Void)?                  // the cover now hides the desktop completely, or no longer does
    private(set) var hidesDesktop = false
    var control: ((NowPlaying.Command) -> Void)?   // the playback buttons

    private(set) var oldCover: Cover?, newCover: Cover?
    private var mix: Float = 1
    private var palette = Palette.resting, fromPalette = Palette.resting, toPalette = Palette.resting
    private var paletteMix: Float = 1
    private var coverAlpha: Float = 0, rimAlpha: Float = 0
    private var time: Float = 40, head: Float = 0
    private var light = Spring(5), arc = Spring(2.2), volume = Spring(6), band = Spring(3)
    private var bass = Spring(11), swell = Spring(14), pace = Spring(2.2)
    private var lastSound = -1e9
    var pretendPosition: Double?                              // film mode
    private var speaker: Float = 1, speakerRead = 0.0         // how loud the Mac plays (SystemVolume.loudness); 0 when muted
    private var beatsHeard = 0                                // (for the trace)
    private var lightGoal: Float = 0                          // where the light is going: 1 while it should show
    private var steadyAt = -1e9, restarting = false            // when a drawing last moved the clock at its own pace
    private var last = 0.0
    private var lastPlayed = -1e9
    private var opening: Float = 0, openingWide: Float = 0      // lock screen: how far the password field is uncovered
    private var typingSince: Double?
    private var retries = 0, lastRetry = 0.0                  // the tap, tried again while it can't hear
    private var listening: Float = 0                          // Beat: the light follows what it hears (1), or its own pace as Flow (0)
    private let loader: ArtworkLoader
    var frames = 0                                 // drawn so far, for --trace
    var gpu = Atomic(0.0)                          // seconds the GPU spent drawing, for --trace
    private let work = DispatchQueue(label: "afterglow.artwork", qos: .userInitiated)
    var locked = false
    /// Full Screen is up: the cover stays while it is (paused too, and with Cover as wallpaper off), and its lyrics are
    /// looked up. The desktop still follows its own settings (`desktopCover`).
    var fullscreen = false {
        didSet {
            guard fullscreen != oldValue else { return }
            if !fullscreen, !settings.showCover { coverAlpha = 0 }     // (Full Screen's own cover: it never reaches the desktop)
            lookUp()
            choose()
            if !searching { makeCover() }
            syncAwake()
            syncAudio()
            changed()
        }
    }
    /// The desktop draws the cover: not while it's up only for Full Screen.
    var desktopCover: Bool { settings.showCover || !fullscreen }
    /// Long enough to bridge the gap between two songs. On the lock screen the player stays longer, so play can be pressed again.
    var holdAfterPause: Double { locked ? 120 : 6 }

    init(loader: ArtworkLoader) {
        self.loader = loader
        words.clock = { [weak self] in self?.songPosition ?? -1 }
        // A drawing that has settled still hears about the volume: unmuting brings the light back. With nothing playing
        // no light can come, so a volume key wakes nothing.
        SystemVolume.watch { [weak self] in
            guard let self else { return }
            speakerRead = 0
            if track.playing { changed() }
        }
        // A sleep or a lock can leave the tap deaf (a change of speakers reopens it by itself: AudioTap.watchOutput).
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.listenAgain() }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.listenAgain()
        }
    }

    /// Back from a sleep or a lock: a tap that isn't hearing opens again now (if it's listening at all), and tries again
    /// from the start. One that hears is left alone (a new one would learn the music's loudness again: a pulse too many),
    /// and so is a second call within a second (a wake comes with a screens-wake and maybe an unlock). A tap that went deaf
    /// can't go on hearing for over 3 s, and is tried again 2 s later.
    private func listenAgain() {
        let now = max(last, CACurrentMediaTime())                       // (the scene's clock rests while nothing draws)
        guard audio.state != .hearing, now - listenedAgain > 1 else { return }
        listenedAgain = now
        (retries, lastRetry) = (0, now)
        audio.restart()
    }
    private var listenedAgain = -1e9
    /// How long a tap that can't hear waits before it's tried again, after `tried` tries: 2 s, 4 s, 8 s, 16 s, then 30 s.
    private static func retryWait(_ tried: Int) -> Double { min(30, 2 * pow(2, Double(min(tried, 4)))) }

    // MARK: input

    func update(_ t: Track, art: Data?) {
        if let art { received = (t.artKey, art) }
        let before = track
        defer { followPosition(from: before) }
        defer { syncAudio(); syncAwake(); changed() }
        if track.playing && !t.playing { lastPlayed = CACurrentMediaTime() }

        // When a player stops, the system often falls back to some other paused app (an old browser
        // tab, say). That is not what was playing, so it must not rename the song on screen.
        guard t.playing || track.title.isEmpty || t.name == track.name else { track.playing = false; return }
        let newSong = t.name != track.name
        if newSong { titleVisible = false }                            // until its own cover is up
        if t.playing && (newSong || !before.playing) { playingSince = max(last, CACurrentMediaTime()) }   // (the scene's clock)
        track = t

        if newSong {
            (fromPlayer, fromApple, made, searching, searched, since) = (nil, nil, nil, false, false, CACurrentMediaTime())
            words.clear()
            lyricsAsked = false
            // Artwork usually follows within a second. If none comes from anywhere, the old cover has to go,
            // and a song gets one made for it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [self] in
                guard track.name == t.name, fromPlayer == nil, fromApple == nil, made == nil else { return }
                hasArt = false
                thumbnail = nil
                self.art = nil
                self.changed()
                if !searching { makeCover() }
            }
        }
        // Browsers may drop a cover again a moment after showing it. Once seen, it stays for that song.
        if !t.artKey.isEmpty, received.key == t.artKey, fromPlayer?.key != t.artKey {
            fromPlayer = Picture(key: t.artKey, data: received.data, pixels: CoverFinder.pixels(received.data))
        }
        isSong = CoverFinder.isSong(track, cover: fromPlayer?.data)
        lookUp()
        choose()
    }

    /// What's playing is clearly music (CoverFinder.isSong). Anything else, a YouTube video, a podcast, a film, gets the
    /// light only: no thumbnail on the desktop and no lyrics (the owner's choice, 2026-12-22).
    private(set) var isSong = true
    private var playingSince = 0.0                  // when what's playing last started playing
    private var tintKey = ""

    private struct Picture { let key: String, data: Data, pixels: Int }
    private let finder = CoverFinder()
    private var job: DispatchWorkItem?
    private var fromPlayer: Picture?, fromApple: Picture?, made: Picture?, searching = false, searched = false, since = 0.0
    private var received: (key: String, data: Data) = ("", Data())
    private var coverKey = "", coverName = "", loading = ""
    private var hasArt = false

    /// It was at `at` seconds at the unix time `when`.
    private var anchor = (at: 0.0, when: 0.0), reported = (at: -1.0, when: -1.0)
    /// The unix time players' reports are measured against. `--check position` runs it on a pretend clock, so a slow
    /// machine (a CI runner) can't make it miss.
    static var wallClock: () -> Double = { Date().timeIntervalSince1970 }
    var position: Double { anchor.at + (track.playing ? max(0, Scene.wallClock() - anchor.when) * (track.rate > 0 ? track.rate : 1) : 0) }

    /// Players report where they are only now and then, and not always at the right moment: after a change of song the
    /// old song's position can linger, and a pause or a resume may come with no report at all.
    private func followPosition(from before: Track) {
        let now = Scene.wallClock(), fresh = track.at != reported.at || track.when != reported.when
        if track.name != before.name {
            let started = before.title.isEmpty || track.when > now - 2             // at launch, an old report is all there is
            anchor = started && track.when > 0 ? (track.at, track.when) : (0, now)
        } else if fresh, track.when > 0 {
            anchor = (track.at, track.when)
        } else if track.playing != before.playing {
            let at = before.playing ? anchor.at + max(0, now - anchor.when) * (track.rate > 0 ? track.rate : 1) : anchor.at
            anchor = (at, now)
        }
        reported = (track.at, track.when)
    }

    /// Where the song is for the lyrics. They start a little early: a word needs a moment to appear, and to be read.
    private var songPosition: Double { (pretendPosition ?? position + track.reportsLate) + Scene.lead + settings.lyricsLead }
    static let lead = 0.13

    private func lookUpLyrics() {
        guard settings.lyrics, settings.showCover || fullscreen, track.playing, !audio.simulated, !lyricsAsked, CoverFinder.isSong(track, cover: fromPlayer?.data) else { return }
        lyricsAsked = true
        let name = track.name
        lyricsFinder.find(track) { [self] found in
            if track.name == name { words.song = name; words.pace(settings.lyricsSpeed); words.show(found); self.changed() }
        }
    }

    /// Switched on again: what was put off while it was off (the song may have changed meanwhile).
    func resume() {
        lookUp()
        choose()
        if !searching { makeCover() }
    }

    /// Asks Apple for the original cover of the current song, when that is allowed.
    func lookUp() {
        guard settings.enabled || fullscreen else { return }     // (switched off: nothing leaves the Mac, unless Full Screen is asked for)
        lookUpLyrics()
        guard settings.onlineCovers, track.playing, !audio.simulated, !searched, CoverFinder.isSong(track, cover: fromPlayer?.data) else { return }
        let name = track.name
        (searching, searched) = (true, true)
        finder.find(track) { [self] found in
            guard track.name == name else { return }
            searching = false
            if let found { fromApple = Picture(key: found.url.absoluteString, data: found.data, pixels: CoverFinder.pixels(found.data)) }
            else { makeCover() }
            choose()
        }
    }

    /// A song with no picture from its player and none from Apple gets one made on this Mac (MadeCover), so it still
    /// shows a cover, its title and its lyrics.
    private func makeCover() {
        guard settings.enabled || fullscreen, made == nil, fromPlayer == nil, fromApple == nil, settings.showCover || fullscreen, track.playing, !audio.simulated,
              CoverFinder.isSong(track, cover: nil) else { return }
        let t = track
        work.async { [self] in
            guard let data = MadeCover.make(for: t) else { return }
            DispatchQueue.main.async { [self] in
                guard track.name == t.name, made == nil else { return }
                made = Picture(key: "made:" + t.name, data: data, pixels: CoverFinder.pixels(data))
                choose()
            }
        }
    }

    /// The player's own cover decides which picture it is; Apple's is used when it is the same one but
    /// sharper, when the player sent nothing, or when what it sent is too small to judge by.
    private func choose() {
        guard settings.enabled || fullscreen else { return }     // (switched off: no artwork is loaded, unless for Full Screen)
        var pick = fromPlayer
        if let a = fromApple {
            if let p = fromPlayer {
                let same = p.pixels >= 100 && CoverFinder.alike(p.data, a.data)
                if a.pixels > p.pixels, same || p.pixels < 250 { pick = a }
            } else { pick = a }
        }
        guard let pick = pick ?? made, pick.pixels > 8 else { return }
        if !isSong, !fullscreen {
            // a video: your own wallpaper stays (a cover already up fades out), and its picture only colours the light
            if hasArt { hasArt = false; changed() }
            if pick.key != tintKey { tint(pick) }
            return
        }
        if pick.key == coverKey { (coverName, caption, hasArt) = (track.name, track, true); return }
        // Give the sharp one a moment to arrive, so a song change is one change and not two.
        if searching, pick.key == fromPlayer?.key {
            let wait = 2.0 - (CACurrentMediaTime() - since)
            if wait > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + wait + 0.02) { [self] in choose() }; return }
        }
        load(pick)
    }

    /// A video's picture: only its colours, for the light (and the panel's small picture), never the desktop.
    private func tint(_ p: Picture) {
        tintKey = p.key
        let name = track.name
        work.async { [self] in
            guard let result = loader.load(p.data) else { return }
            let icon = CoverFinder.small(p.data, 160).map { NSImage(cgImage: $0, size: .zero) }
            DispatchQueue.main.async { [self] in
                guard track.name == name, tintKey == p.key, !isSong else { return }
                thumbnail = icon
                fromPalette = palette
                toPalette = result.palette
                coverLight = result.palette.centreLight
                paletteMix = 0
                changed()
            }
        }
    }

    private func load(_ p: Picture) {
        guard p.key != loading else { return }
        loading = p.key
        let name = track.name
        job?.cancel()                                  // songs skipped past are not worth the work
        let item = DispatchWorkItem { [self] in
            let result = loader.load(p.data)
            let icon = CoverFinder.small(p.data, 160).map { NSImage(cgImage: $0, size: .zero) }
            DispatchQueue.main.async { [self] in
                guard loading == p.key else { return }
                loading = ""
                guard track.name == name else { return choose() }
                guard let result else {                    // unreadable: never try that file again
                    if made?.key == p.key { made = nil } else if fromApple?.key == p.key { fromApple = nil } else { fromPlayer = nil }
                    return choose()
                }
                coverKey = p.key
                coverName = name
                caption = track
                art = (p.key, p.data)
                thumbnail = icon
                show(result.cover, result.palette)
                if p.pixels < 1100 { sharpen(p, result.palette) }
            }
        }
        job = item
        work.async(execute: item)
    }

    /// No large original: let this Mac's super-resolution redraw it, then swap it in.
    private func sharpen(_ p: Picture, _ colours: Palette) {
        refine.async { [self] in
            guard DispatchQueue.main.sync(execute: { coverKey == p.key && !searching }), let small = CGImageSourceCreateWithData(p.data as CFData, nil).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }),
                  let big = Upscaler.enlarge(small), let result = loader.load(big) else { return }
            DispatchQueue.main.async { [self] in if coverKey == p.key, loading.isEmpty { show(result.cover, colours); sharpened = p.key } }
        }
    }
    private let refine = DispatchQueue(label: "afterglow.refine", qos: .utility)
    private(set) var sharpened = ""

    private func show(_ cover: Cover, _ p: Palette) {
        oldCover = newCover
        newCover = cover
        mix = (oldCover == nil || coverAlpha < 0.02) ? 1 : 0
        fromPalette = palette
        toPalette = p
        (words.accent, words.second) = LyricsColor.pick(p)
        words.plain = LyricsColor.plain(p)
        coverLight = p.centreLight
        paletteMix = 0
        hasArt = true
        changed()
    }

    /// Something changed that may start a fade or the light. After a rest (nothing drawing, or only looking in now and
    /// then) the scene's clock is up to 0.1 s behind, and the first step would take all of it at once: a cover or light
    /// would show its first frame already part-way up. So what starts now starts from its beginning.
    func changed() {
        if CACurrentMediaTime() - steadyAt > 0.1 { restarting = true }
        onWake?()
    }

    func syncAudio() {
        if (settings.enabled || fullscreen) && settings.motion == .music && track.playing { audio.start() } else { audio.stop(); retries = 0 }
    }

    private var awake = IOPMAssertionID(0)
    func syncAwake() {
        // (Full Screen keeps the display awake while it plays, as a video player does; a test's made-up song never does)
        let want = (settings.enabled && settings.keepAwake || fullscreen) && track.playing && !audio.simulated
        if want, awake == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "Afterglow: music is playing" as CFString, &awake)
        } else if !want, awake != 0 {
            IOPMAssertionRelease(awake)
            awake = 0
        }
    }

    // MARK: time

    var coverWanted: Bool {
        guard settings.showCover || fullscreen, hasArt, newCover != nil else { return false }
        return track.playing || settings.keepCover || fullscreen || CACurrentMediaTime() - lastPlayed < holdAfterPause
    }

    /// True when the picture is not changing at all and drawing can stop.
    var isStill: Bool {
        let settled = mix >= 1 && paletteMix >= 1 && coverAlpha == (coverWanted ? 1 : 0)
        let empty = coverAlpha == 0 && light.value == 0 && !track.playing
        // (lyrics move on the scene's clock: while they're sung it keeps going, even when the picture is still)
        return settled && (empty || [.still, .off].contains(settings.motion) && light.value == lightGoal && !lyricsLive)
    }
    var coverGone: Bool { coverAlpha == 0 }
    var lyricsLive: Bool { settings.lyrics && track.playing && words.lyrics != nil }
    var lightGone: Bool { light.value == 0 }
    var lightWanted: Bool { lightGoal > 0 }                    // on its way up, even before it shows
    /// Nothing will change until something says so (a song, a setting, the volume): no light can come without a song,
    /// and the cover is not on its way out after a pause.
    var waiting: Bool { !isBusy && (settings.keepCover || fullscreen || !coverWanted) }
    var isBusy: Bool { track.playing || light.value > 0 || mix < 1 || paletteMix < 1 || coverAlpha > 0 && coverAlpha < 1 }

    private static let testSpeaker = UserDefaults.standard.object(forKey: "testSpeaker") == nil ? nil : Float(UserDefaults.standard.double(forKey: "testSpeaker"))
    /// `looking`: a layer with nothing to draw, looking in only now and then.
    func advance(to now: Double, looking: Bool = false) {
        if !looking { steadyAt = now }
        if restarting { restarting = false; last = max(last, now - 1.0 / 120) }
        let dt = Float(min(0.1, max(0, now - last)))
        guard dt > 0 else { return }
        last = now
        func ease(_ v: inout Float, _ goal: Float, _ seconds: Float) {
            let step = dt / seconds
            v = v < goal ? min(goal, v + step) : max(goal, v - step)
        }
        ease(&mix, 1, 1.6)
        if mix >= 1, oldCover != nil { oldCover = nil }
        ease(&paletteMix, 1, 1.6)
        ease(&coverAlpha, coverWanted ? 1 : 0, 1.2)
        // Fully up and staying up: nothing of the desktop shows. Cleared as soon as it is going to fade (when paused, at
        // the start of the 6 s hold), so a wallpaper under it (Tidewall) has its page drawn again before any of it shows.
        let hides = coverWanted && coverAlpha >= 1 && (track.playing || settings.keepCover)
        if hides != hidesDesktop { hidesDesktop = hides; onHide?(hides) }
        ease(&rimAlpha, 1, 1.0)
        var stage = LockStage.alone
        if locked {
            if LockScreen.someoneTypes {
                typingSince = typingSince ?? now
                stage = now - typingSince! > 15 ? .typingLong : .typing
            } else {
                typingSince = nil
                if LockScreen.someoneIsHere { stage = .touched }
            }
        }
        if stage != lockStage { lockStage = stage }
        ease(&opening, stage == .typing || stage == .typingLong ? 1 : 0, 0.15)
        ease(&openingWide, stage == .typingLong ? 1 : 0, 0.5)
        palette = Palette.mix(fromPalette, toPalette, smooth(paletteMix))
        let visible = settings.showTitle && coverWanted && coverAlpha > 0.4 && coverName == track.name
        if visible != titleVisible { titleVisible = visible }

        let singing = settings.lyrics && coverWanted && coverName == track.name && track.playing
        words.update(at: songPosition, active: singing)
        ease(&shade, words.showing ? 1 : 0, 0.6)

        // No music, no light. With music, everything below follows how loud and how full it is.
        if now - speakerRead > 0.25, !audio.simulated {
            speakerRead = now
            // (for testing: -testSpeaker 1 stands in for the Mac's volume, so a muted Mac can be measured with its light)
            speaker = Scene.testSpeaker ?? SystemVolume.loudness
        }
        // A video lights only once it has played for 2 s, and on Beat only once it has made a sound: hovering over
        // YouTube's thumbnails plays muted previews, each reported as playing (measured 2026-12-22).
        let videoReady = isSong || fullscreen || (now - playingSince >= 2 && (settings.motion != .music || lastSound > playingSince))
        let on = settings.motion != .off && track.playing && speaker > 0.02 && videoReady
        var v: Float = 0.45, b: Float = 0, full: Float = 0.3                // what it looks like when it can't hear (Flow)
        let react = Float(settings.reactivity)
        if settings.motion == .music, track.playing {
            let state = audio.state, f = state == .hearing ? audio.frame(at: now) : AudioFrame()
            if f.volume > 0.004 { lastSound = now }
            // Nothing heard for a moment (a deaf tap, or a silent stretch): the light doesn't go out, it goes on at its own
            // pace as Flow's does, and takes the music up again as soon as it's heard. Either way in a crossfade.
            ease(&listening, now - lastSound < 2 ? 1 : 0, 0.8)
            let k = smooth(listening)
            (v, b, full) = (v + (f.volume - v) * k, f.bass * (0.3 + 1.1 * react) * k, full + (f.full - full) * k)
            switch state {
            case .hearing:
                (retries, lastRetry) = (0, now)
                for beat in audio.takeBeats(at: now) { beatsHeard += 1; swell.push(beat.strength * (0.25 + 1.1 * react) * (0.2 + 0.8 * band.value) * speaker * k) }
            case .off: lastRetry = now                                      // (being opened)
            case .starting: break
            case .quiet, .silent, .failed:
                // A tap can go deaf, and permission given while running only counts for a new one: for as long as the
                // song plays it's tried again, less and less often.
                if now - lastRetry > Scene.retryWait(retries) { retries += 1; lastRetry = now; audio.restart() }
            }
        } else {
            ease(&listening, 0, 0.8)                                    // (so Beat always starts as Flow, and crossfades in)
            if settings.motion == .still { (v, full) = (0.5, 0.5) }
        }
        v *= 0.5 + 0.5 * speaker

        let still = settings.motion == .still || settings.motion == .off
        if on, light.value < 0.01 {                        // starts at the notch, small, and grows from there
            head = 0
            arc.jump(0.06)
            (volume, band) = (Spring(6), Spring(3))
        }
        // The light starts from nothing at the moment it's called for (sound back after a silence, maybe noticed by a
        // layer looking in only ten times a second), and every layer that will show it is told at once.
        let rising = on && lightGoal == 0
        lightGoal = on ? 1 : 0
        light.step(lightGoal, rising ? 0 : dt)
        if rising { changed() }
        if !on, light.value < 0.004 { light.jump(0) }
        if still, abs(light.value - (on ? 1 : 0)) < 0.004 { light.jump(on ? 1 : 0) }
        volume.step(v, dt)
        band.step(full, dt)
        bass.step(b, dt)
        swell.step(0, dt)
        if swell.value > 1.6 { swell.jump(1.6) }
        if still {
            volume.jump(v); band.jump(full); arc.jump(1)
            return
        }
        arc.step(on ? 0.24 + 0.42 * volume.value * (0.40 + 0.60 * band.value) : 0.06, dt)
        time += dt * (track.playing ? 1 : 0.5)
        // Anticlockwise: a lap takes about 9 seconds when it is quiet and under 4 when it is loud.
        head -= dt * pace.step(0.09 + 0.10 * volume.value + 0.08 * band.value, dt) * (1 + 0.5 * swell.value)
        head -= head.rounded(.down)
    }

    func uniforms(size: CGSize, scale: CGFloat, coverLayer: Bool, rimLayer: Bool, lock: Bool, notch: SIMD4<Float>) -> Uniforms {
        var u = Uniforms()
        let p = settings.ownColors ? settings.ownPalette : palette
        u.colorA = SIMD4(p.a, 1)
        u.colorB = SIMD4(p.b, 1)
        u.notch = notch
        u.size = SIMD2(Float(size.width), Float(size.height))
        u.scale = Float(scale)
        u.time = time
        u.head = head
        u.arc = min(1, max(0, arc.value))
        u.light = min(1, max(0, light.value))
        u.volume = max(0, volume.value)
        u.travel = settings.motion == .still ? 0 : Float(settings.travel)
        u.band = max(0, band.value)
        u.bass = max(0, bass.value)
        u.swell = max(0, swell.value)
        u.coverAlpha = coverLayer ? smooth(coverAlpha) : 0
        u.coverMix = mix
        u.coverBrightness = Float(settings.brightness)
        u.rimAlpha = rimLayer ? smooth(rimAlpha) : 0
        u.thickness = Float(settings.thickness)
        u.glow = Float(settings.glow)
        u.titleShade = settings.showTitle || lock ? 1 : 0
        u.lyricShade = coverLayer ? smooth(shade) : 0
        u.opening = lock ? smooth(opening) : 0
        u.openingWide = lock ? smooth(openingWide) : 0
        return u
    }

    /// One line of internal state, for `-trace <file>`.
    var snapshot: String {
        String(format: "%.3f\t%@\t%@\t%d\t%d\t%.2f\t%.2f\t%.3f\t%.3f\t%.3f\t%d\t%@\t%d\t%d\t%@\t%@\t%.2f\t%.4f\t%.2f\t%.3f\t%.3f\t%d\t%.3f\t%@\t%d", CACurrentMediaTime(), track.title, String(coverName.prefix { $0 != "\n" }),
               track.playing ? 1 : 0, titleVisible ? 1 : 0, coverAlpha, mix, band.value, volume.value, light.value, Int(head * 1000), "\(audio.state)", frames,
               finder.requests, coverKey.hasPrefix("https") ? "apple \(fromApple?.pixels ?? 0)" : coverKey.hasPrefix("made:") ? "made" : "player \(fromPlayer?.pixels ?? 0)\(sharpened == coverKey && !sharpened.isEmpty ? " sharpened" : "")",
               words.lyrics == nil ? (lyricsAsked ? "lyrics none" : "lyrics not asked") : "lyrics \(words.showing ? "showing" : "waiting") card \(words.card) word \(words.word)", position, gpu.value,
               speaker, bass.value, swell.value, beatsHeard, audio.delay, words.seenBy, audio.restarts)
    }

    private func smooth(_ x: Float) -> Float { x * x * (3 - 2 * x) }
}

/// A number several threads add to.
final class Atomic<T>: @unchecked Sendable {
    private var v: T, lock = NSLock()
    init(_ v: T) { self.v = v }
    var value: T { lock.lock(); defer { lock.unlock() }; return v }
    func change(_ f: (inout T) -> Void) { lock.lock(); f(&v); lock.unlock() }
}

import SwiftUI
/// The lyrics' two colours, from the cover and never from anywhere else: a hue the cover doesn't have is never brought in.
enum LyricsColor {
    static func pick(_ p: Palette) -> (Color, Color) {
        let (a, b) = values(p)
        return (Color(.displayP3, red: Double(a.x), green: Double(a.y), blue: Double(a.z)), Color(.displayP3, red: Double(b.x), green: Double(b.y), blue: Double(b.z)))
    }

    /// The accent and the second colour, Display P3. Both read on the cover (which is darkened behind the lyrics):
    /// - a colourful cover: its two colours, brightest first, made light enough;
    /// - a cover with little colour (dark, washed out, nearly black and white): its own faint hue, lifted a little, so
    ///   the words read as tinted by it;
    /// - a grey one: near-white, and a cool grey.
    static func values(_ p: Palette) -> (SIMD3<Float>, SIMD3<Float>) {
        let labs = [p.a, p.b].map(OK.lab).sorted { $0.x > $1.x }
        if labs.allSatisfy({ hypot($0.y, $0.z) >= 0.03 }) {
            return (OK.light(labs[0], lightness: max(0.80, labs[0].x)), OK.light(labs[1], lightness: max(0.66, labs[1].x)))
        }
        let cast = p.cast ?? .zero, c = hypot(cast.y, cast.z), h = atan2(cast.z, cast.y)
        guard c >= greyBelow else { return (OK.fit(SIMD3(0.95, 0, 0)), SIMD3(0.66, 0.70, 0.78)) }
        return (OK.fit(SIMD3(0.87, min(0.10, max(0.055, c * 2.5)), h), polar: true),
                OK.fit(SIMD3(0.71, min(0.08, max(0.045, c * 2)), h), polar: true))
    }
    /// Below this much colour (OKLab chroma) a cover is grey, and its lyrics white.
    static let greyBelow: Float = 0.012

    /// The accent can't mark the sung word against white ones: it's colourless, or within 0.15 of white (OKLab).
    static func plain(_ p: Palette) -> Bool {
        let a = OK.lab(values(p).0), c = hypot(a.y, a.z)
        return c < 0.04 || (1 - a.x) * (1 - a.x) + c * c < 0.15 * 0.15
    }
}
