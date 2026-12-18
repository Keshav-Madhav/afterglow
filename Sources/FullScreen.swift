import AppKit
import Combine
import SwiftUI

/// Full Screen: the cover, its lyrics, the light and the song's controls on one display, and nothing else. Not the
/// desktop and not the lock screen: a window of its own, in front (the panel's Full Screen, ⌃⌘F while it's open, or
/// Tidewall's `fullscreen` action). It opens on the display with the pointer.
///
/// A borderless window over the whole display, menu bar and notch included, at the menu bar's level, rather than
/// macOS's own full screen (a space of its own):
/// - it is there at once: no slide to a new space, and none back on the way out;
/// - macOS puts a full-screen window under the notch, with a black band beside it; this one covers the band, so the
///   light runs round the notch exactly as it does on the desktop;
/// - an app without a Dock icon (Afterglow) gets an empty menu bar in a full-screen space, and the Dock and menu bar
///   slide over it at the screen's edges. Here they stay under it.
/// While another app is in front it drops to an ordinary window's level, so Command-Tab shows that app (and on a
/// second display it stays up beside your work); clicked again, it covers the menu bar and the Dock again.
///
/// Keys: Space plays or pauses, ← and → previous and next, L lyrics on or off, Esc or F (⌃⌘F, ⌘W) leaves. The controls
/// and the pointer go after 2.5 s of stillness, and come back when the mouse moves. While it's up, the desktop under it
/// rests: its frames are let go, and Tidewall is told that screen is covered.
final class FullScreen: NSObject, ObservableObject {
    static let still = 2.5                                  // seconds without a move before the controls and pointer go

    @Published private(set) var controlsShown = true
    @Published private(set) var toast: String?
    /// The pointer is over the controls (they stay while it is), or one of their menus is open.
    var overControls = false { didSet { if overControls != oldValue { moved() } } }
    private var hovered = Set<String>()
    /// The pointer entered or left one group of controls (layouts with several report each, so going from one to the next
    /// never counts as leaving them).
    func hover(_ part: String, _ on: Bool) {
        if on { hovered.insert(part) } else { hovered.remove(part) }
        overControls = !hovered.isEmpty
    }
    /// For the renders: the picture behind the controls (and its scale), so glass can be drawn from it off screen, where
    /// macOS draws no glass or material of its own; a fixed time for the clock; a fixed volume.
    var backdrop: (image: CGImage, scale: CGFloat)?
    var fixedNow: Date?
    var volume: () -> Float = { SystemVolume.get() ?? 0.5 }
    var setVolume: (Float) -> Void = { SystemVolume.set($0) }
    private var menuOpen = false
    private(set) var window: NSWindow?
    private(set) var screenKey = ""
    private(set) var displayID: UInt32 = 0
    private(set) var restingDesktop = false
    var isOpen: Bool { window != nil }

    /// The desktop of that screen may rest (true) or has to draw again (false): its key (NSScreen.key) and display id.
    var onRest: ((String, UInt32, Bool) -> Void)?
    var hidePointer: () -> Void = { NSCursor.setHiddenUntilMouseMoves(true) }
    /// Takes the keyboard when it opens (Afterglow becomes the app in front). The checks leave it off.
    var activates = true
    /// Where the song is, in seconds (the renders put a fixed moment here).
    lazy var position: () -> Double = { [weak scene] in scene?.position ?? 0 }

    let scene: Scene
    private let renderer: Renderer
    private var view: SceneView?, host: Host?
    private var lastMove = 0.0, check: DispatchWorkItem?, toastEnd: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = [], spaceObserver: NSObjectProtocol?
    private var tile: (key: String, image: NSImage?)?
    private var seeking: (to: Double, at: Double)?

    init(scene: Scene, renderer: Renderer) {
        self.scene = scene
        self.renderer = renderer
        super.init()
    }

    /// The display the pointer is on.
    static var pointerScreen: NSScreen? {
        let m = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) } ?? NSScreen.main
    }

    func toggle() {
        if isOpen { close() } else if let s = FullScreen.pointerScreen { open(on: s) }
    }

    func open(on screen: NSScreen) { open(frame: screen.frame, key: screen.key, display: screen.displayID) }

    /// `frame` in screen coordinates: a display's whole frame (the checks put it far outside every display).
    func open(frame: NSRect, key: String, display: UInt32) {
        guard window == nil else { return }
        (screenKey, displayID) = (key, display)
        let w = Window(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = true
        w.backgroundColor = .black
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.collectionBehavior = [.fullScreenAuxiliary, .fullScreenDisallowsTiling, .ignoresCycle]
        w.title = "Afterglow"
        w.onKey = { [weak self] e in self?.key(e) ?? false }
        let root = Root(frame: NSRect(origin: .zero, size: frame.size))
        root.onMove = { [weak self] in self?.moved() }
        let v = SceneView(scene: scene, renderer: renderer, role: .fullscreen)
        v.frame = root.bounds
        v.autoresizingMask = [.width, .height]
        root.addSubview(v)
        let h = Host(rootView: FullScreenView(fs: self, scene: scene, size: frame.size))
        h.sizingOptions = []
        h.frame = root.bounds
        h.autoresizingMask = [.width, .height]
        root.addSubview(h)
        w.contentView = root
        w.setFrame(frame, display: false)
        (window, view, host) = (w, v, h)
        scene.fullscreen = true
        controlsShown = true
        moved()

        w.alphaValue = 0
        if activates { NSApp.activate() }
        raise(true)
        w.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.3; w.animator().alphaValue = 1 }
        let c = NotificationCenter.default
        observers = [
            c.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.raise(false) },
            c.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.raise(true) },
            c.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in self?.syncRest() },
            c.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.screensChanged() },
        ]
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.syncRest()
        }
        syncRest()
    }

    /// Leaves Full Screen: the desktop under it draws again first, then it fades.
    func close() {
        guard let w = window else { return }
        window = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let s = spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(s) }
        spaceObserver = nil
        check?.cancel()
        check = nil
        toastEnd?.cancel()
        toast = nil
        if restingDesktop {
            restingDesktop = false
            onRest?(screenKey, displayID, false)
        }
        (view, host) = (nil, nil)
        controlsShown = true
        hovered = []
        overControls = false
        let wasFront = activates && NSApp.isActive
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; w.animator().alphaValue = 0 }) { [weak self] in
            w.orderOut(nil)
            w.contentView = nil
            guard let self, self.window == nil else { return }          // (not opened again meanwhile)
            self.scene.fullscreen = false
        }
        if wasFront { NSApp.deactivate() }                              // the app you were in has the keyboard again
    }

    /// Something changed that may need drawing.
    func wake() { view?.wake() }

    /// In front: over the menu bar and the Dock. Another app in front: an ordinary window's level, so it shows.
    private func raise(_ front: Bool) {
        guard let w = window else { return }
        w.level = front ? .mainMenu : .normal
        if front { w.orderFrontRegardless() }
    }

    /// The desktop under it rests while it's on the space in view (another space shows that space's desktop).
    private func syncRest() {
        let rest = window?.isOnActiveSpace ?? false
        guard rest != restingDesktop else { return }
        restingDesktop = rest
        onRest?(screenKey, displayID, rest)
    }

    private func screensChanged() {
        guard let w = window else { return }
        guard let screen = NSScreen.screens.first(where: { $0.key == screenKey }) else { return close() }     // its display is gone
        guard screen.frame != w.frame else { return }
        w.setFrame(screen.frame, display: true)
        host?.rootView = FullScreenView(fs: self, scene: scene, size: screen.frame.size)
    }

    // MARK: keys, the pointer, the controls

    /// A key while it's in front. True: taken.
    func key(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option]), letter = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if letter == "f" && mods == [.command, .control] || letter == "w" && mods == .command { close(); return true }
        guard mods.isEmpty else { return false }
        switch e.keyCode {
        case 53: close()                                    // Esc
        case 49: control(.playPause)                        // Space
        case 123: control(.back)                            // ←
        case 124: control(.next)                            // →
        default:
            switch letter {
            case "f": close()
            case "l": toggleLyrics()
            default: return false
            }
        }
        return true
    }

    /// For the renders: the controls up or gone, as if the pointer had moved or stood still.
    func pretend(controls shown: Bool) { controlsShown = shown }

    /// A playback button or key: the controls show, so you see what it did.
    func control(_ c: NowPlaying.Command) {
        scene.control?(c)
        if case .seek(let s) = c { seeking = (s, CACurrentMediaTime()) }
        moved()
    }

    func toggleLyrics() {
        let s = Settings.shared
        s.lyrics.toggle()
        say(s.lyrics ? "Lyrics: \(s.lyricsStyle.rawValue)" : "Lyrics off")
    }

    /// The mouse moved over it (or a key was pressed): the controls and pointer are back, and go after 2.5 s of stillness.
    func moved() {
        lastMove = CACurrentMediaTime()
        if !controlsShown { controlsShown = true }
        if check == nil, window != nil { look(in: FullScreen.still) }
    }

    private func look(in seconds: Double) {
        let item = DispatchWorkItem { [weak self] in
            self?.check = nil
            self?.lookStill()
        }
        check = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func lookStill() {
        guard let w = window else { return }
        let left = FullScreen.still - (CACurrentMediaTime() - lastMove)
        if left > 0.01 { return look(in: left) }
        guard !overControls, !menuOpen else { return }       // (leaving them, or closing the menu, counts as a move)
        controlsShown = false
        if NSMouseInRect(NSEvent.mouseLocation, w.frame, false) { hidePointer() }
    }

    private func say(_ text: String) {
        toast = text
        toastEnd?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastEnd = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: item)
    }

    /// The lyric styles, and Off, in a menu at the pointer.
    func styleMenu() {
        guard let root = window?.contentView else { return }
        let s = Settings.shared, m = NSMenu()
        func item(_ title: String, _ value: String, _ on: Bool, _ tip: String?) {
            let i = NSMenuItem(title: title, action: #selector(picked(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = value
            i.state = on ? .on : .off
            i.toolTip = tip
            m.addItem(i)
        }
        item("Off", "Off", !s.lyrics, "No lyrics.")
        m.addItem(.separator())
        for style in LyricsStyle.allCases { item(style.rawValue, style.rawValue, s.lyrics && s.lyricsStyle == style, style.about) }
        menuOpen = true
        m.popUp(positioning: nil, at: root.convert(root.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil), in: root)
        menuOpen = false
        moved()
    }

    @objc private func picked(_ i: NSMenuItem) {
        let s = Settings.shared
        if let style = (i.representedObject as? String).flatMap(LyricsStyle.init(rawValue:)) {
            s.lyricsStyle = style
            s.lyrics = true
        } else { s.lyrics = false }
    }

    /// Where the progress line stands: a seek just asked for, until the player says where it went.
    func shownPosition() -> Double {
        let now = CACurrentMediaTime()
        if let s = seeking, now - s.at < 1.5 { return s.to + (scene.track.playing ? now - s.at : 0) }
        seeking = nil
        return position()
    }

    /// The cover as a picture (Split shows it), made once per cover.
    func picture() -> NSImage? {
        guard let art = scene.art, scene.caption.name == scene.track.name else { return nil }
        if let t = tile, t.key == art.key { return t.image }
        let image = CoverFinder.small(art.data, 1200).map { NSImage(cgImage: $0, size: .zero) }
        tile = (art.key, image)
        return image
    }

    // MARK: the window

    private final class Window: NSWindow {
        var onKey: ((NSEvent) -> Bool)?
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
        override func sendEvent(_ e: NSEvent) {
            if e.type == .keyDown, onKey?(e) == true { return }
            super.sendEvent(e)
        }
        override func keyDown(with e: NSEvent) {}             // any other key: nothing, and no beep
    }

    /// Hears the mouse move anywhere over it, also while another app is in front (a second display).
    private final class Root: NSView {
        var onMove: (() -> Void)?
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseMoved(with e: NSEvent) { onMove?() }
        override func mouseEntered(with e: NSEvent) { onMove?() }
    }

    /// The first click works at once, also while another app is in front.
    private final class Host: NSHostingView<FullScreenView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

// MARK: - what it shows

/// The lyrics, the song and its controls, over the scene (drawn under it by a SceneView), in the chosen layout.
struct FullScreenView: View {
    @ObservedObject var fs: FullScreen
    @ObservedObject var scene: Scene
    @ObservedObject var settings = Settings.shared
    let size: CGSize

    /// Sizes follow the display a little: a 900 pt tall screen is 1.
    private var k: CGFloat { min(1.45, max(0.85, size.height / 900)) }
    private var idle: Bool { scene.track.title.isEmpty }

    var body: some View {
        ZStack {
            if idle {
                Idle(k: k, size: size)
                ExitChip(fs: fs, k: k).controls(fs).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 44 * k)
            } else {
                switch settings.fullscreenLayout {
                case .cinematic: cinematic
                case .glass: glass
                case .clock: clock
                case .split: split
                case .minimal: minimal
                }
            }
            if let t = fs.toast {
                Text(t).font(.system(size: 15 * k, weight: .semibold))
                    .padding(.horizontal, 16 * k).padding(.vertical, 9 * k)
                    .background(Capsule().fill(Color.black.opacity(0.5)))
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 64 * k)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(.easeInOut(duration: 0.25), value: fs.toast)
    }

    // MARK: A, cinematic: big lyrics in the middle, the song at the bottom left, a pill of controls below

    private var cinematic: some View {
        ZStack {
            LyricsView(state: scene.words, size: size)
            let pill = Pill(fs: fs, scene: scene, k: k)
            HStack(alignment: .center, spacing: 12 * k) {
                Thumb(fs: fs, side: 46 * k, k: k)
                SongName(track: scene.track, k: k, title: 16, artist: 13.5)
            }
            .frame(maxWidth: max(120, (size.width - Pill.width(k)) / 2 - 64 * k), alignment: .leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.leading, 44 * k).padding(.bottom, 46 * k)
            pill.controls(fs).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 40 * k)
        }
    }

    // MARK: A2, glass: three pieces of glass along the bottom, mirrored about the middle

    /// Where the three pieces go: the song and the way out are the same size, the same distance from their edges, on
    /// one line with the playback between them.
    static func glassFrames(_ size: CGSize, _ k: CGFloat) -> (left: CGRect, middle: CGRect, right: CGRect) {
        let h = 64 * k, edge = 40 * k, gap = 20 * k, y = size.height - 40 * k - h
        let middle = min(540 * k, size.width - 2 * edge - 2 * gap - 2 * 220 * k)
        let side = min(240 * k, (size.width - 2 * edge - 2 * gap - middle) / 2)
        return (CGRect(x: edge, y: y, width: side, height: h), CGRect(x: (size.width - middle) / 2, y: y, width: middle, height: h),
                CGRect(x: size.width - edge - side, y: y, width: side, height: h))
    }

    private var glass: some View {
        let f = FullScreenView.glassFrames(size, k), inset = 10 * k, art = f.left.height - 2 * inset
        return ZStack(alignment: .topLeading) {
            LyricsView(state: scene.words, size: size)
            // the song (the cover's corners follow the glass's curve, an inset in from it)
            HStack(spacing: 12 * k) {
                Thumb(fs: fs, side: art, k: k, round: art / 2 * 0.62)
                SongName(track: scene.track, k: k, title: 15, artist: 12.5, shadow: false)
                Spacer(minLength: 0)
            }
            .padding(.leading, inset).padding(.trailing, 18 * k)
            .glassPiece(fs, f.left, size, "left")
            // playback and where the song is
            HStack(spacing: 14 * k) {
                Playback(fs: fs, scene: scene, k: k)
                ProgressLine(fs: fs, track: scene.track, k: k).frame(maxWidth: .infinity)
            }
            .padding(.leading, 8 * k).padding(.trailing, 22 * k)
            .glassPiece(fs, f.middle, size, "middle")
            // the lyrics' style and the way out: the song's piece, mirrored
            HStack(spacing: 10 * k) {
                Spacer(minLength: 0)
                StyleButton(fs: fs, k: k, plain: true)
                Round(symbol: "arrow.down.right.and.arrow.up.left", name: "Exit Full Screen", size: art, glyph: 16 * k, help: "Exit Full Screen (Esc)", filled: true) { fs.close() }
            }
            .padding(.trailing, inset).padding(.leading, 18 * k)
            .glassPiece(fs, f.right, size, "right")
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    // MARK: A3, clock: the lock screen's player, spread out (its clock above; the song, playback and volume below)

    private var clock: some View {
        let side = min(330 * k, size.width * 0.27)
        return ZStack {
            LyricsView(state: scene.words, size: size).offset(y: size.height * 0.03)        // (as the lock screen lowers them)
            ClockFace(fs: fs, k: k).frame(maxHeight: .infinity, alignment: .top).padding(.top, 50 * k)
            VStack(spacing: 16 * k) {
                HStack(alignment: .center, spacing: 0) {
                    VStack(alignment: .leading, spacing: 3 * k) {
                        Text(scene.track.title).font(.system(size: 21 * k, weight: .semibold))
                        if !scene.track.artist.isEmpty { Text(scene.track.artist).font(.system(size: 15 * k, weight: .medium)).opacity(0.72) }
                    }
                    .lineLimit(1)
                    .frame(width: side, alignment: .leading)
                    .controls(fs, "song")
                    Spacer(minLength: 0)
                    Transport(scene: scene, size: 44 * k).controls(fs, "transport")
                    Spacer(minLength: 0)
                    HStack(spacing: 10 * k) {
                        VolumeLine(fs: fs, k: k).frame(width: 120 * k)
                        StyleButton(fs: fs, k: k, compact: true, filled: true)
                        Round(symbol: "arrow.down.right.and.arrow.up.left", name: "Exit Full Screen", size: 36 * k, glyph: 15 * k, help: "Exit Full Screen (Esc)", filled: true) { fs.close() }
                    }
                    .frame(width: side, alignment: .trailing)
                    .controls(fs, "settings")
                }
                ProgressLine(fs: fs, track: scene.track, k: k).frame(width: min(560 * k, size.width - 2 * side - 96 * k)).controls(fs, "progress")
            }
            .shadow(color: .black.opacity(0.45), radius: 10, y: 1)                              // (the lock screen's player)
            .padding(.horizontal, 48 * k).padding(.bottom, 38 * k)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    // MARK: B, split: the cover and the song on the left, the lyrics on the right (as in Apple Music)

    private var split: some View {
        let side = min(size.width * 0.27, size.height * 0.44), left = size.width * 0.075, column = left + side + size.width * 0.045
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if let p = fs.picture() { Image(nsImage: p).resizable().aspectRatio(contentMode: .fill) }
                    else { Placeholder(k: k) }
                }
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 14 * k, style: .continuous))
                .shadow(color: .black.opacity(0.45), radius: 30 * k, y: 12 * k)
                SongName(track: scene.track, k: k, title: 25, artist: 18, album: true).padding(.top, 24 * k)
            }
            .frame(width: side)
            // (the cover and the song stay centred; the controls hang below them, and come and go)
            .overlay(alignment: .bottom) {
                VStack(spacing: 12 * k) {
                    ProgressLine(fs: fs, track: scene.track, k: k, stacked: true)
                    HStack(spacing: 0) {
                        StyleButton(fs: fs, k: k, compact: true)
                        Spacer(minLength: 8 * k)
                        Playback(fs: fs, scene: scene, k: k)
                        Spacer(minLength: 8 * k)
                        ExitButton(fs: fs, k: k)
                    }
                }
                .frame(width: side)
                .alignmentGuide(.bottom) { $0[.top] - 26 * k }
                .controls(fs)
            }
            .padding(.leading, left)
            .frame(width: column, alignment: .leading)
            LyricsView(state: scene.words, size: CGSize(width: size.width - column, height: size.height))
        }
        .frame(width: size.width, height: size.height, alignment: .leading)
    }

    // MARK: C, minimal: only the lyrics; the song and its controls come with the pointer, as a thin bar

    private var minimal: some View {
        ZStack {
            LyricsView(state: scene.words, size: size)
            VStack(spacing: 10 * k) {
                ProgressLine(fs: fs, track: scene.track, k: k)
                ZStack {
                    HStack(spacing: 12 * k) {
                        Thumb(fs: fs, side: 34 * k, k: k)
                        SongName(track: scene.track, k: k, title: 14, artist: 12.5)
                    }
                    .frame(maxWidth: size.width / 2 - Playback.width(k) / 2 - 64 * k, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Playback(fs: fs, scene: scene, k: k)
                    HStack(spacing: 6 * k) {
                        StyleButton(fs: fs, k: k)
                        ExitButton(fs: fs, k: k)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, 44 * k)
            .padding(.top, 54 * k).padding(.bottom, 34 * k)
            .background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.5)], startPoint: .top, endPoint: .bottom))
            .controls(fs)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

private extension View {
    /// Shown while the controls are, fading; the pointer over them keeps them. (Put it on the controls themselves, before
    /// any frame that stretches them: the pointer anywhere in that frame would count as over them.) `part` names one of
    /// several groups.
    func controls(_ fs: FullScreen, _ part: String = "controls") -> some View {
        opacity(fs.controlsShown ? 1 : 0)
            .allowsHitTesting(fs.controlsShown)
            .animation(.easeInOut(duration: fs.controlsShown ? 0.18 : 0.45), value: fs.controlsShown)
            .onHover { fs.hover(part, $0) }
    }
}

/// Nothing playing: a quiet glow in Afterglow's own colours, and what to do.
private struct Idle: View {
    let k: CGFloat, size: CGSize
    var body: some View {
        let p = Palette.resting
        ZStack {
            Color.black                       // (its own black, so the grain below blends with the glow and not with nothing)
            RadialGradient(colors: [Color(.displayP3, red: Double(p.a.x), green: Double(p.a.y), blue: Double(p.a.z)).opacity(0.30),
                                    Color(.displayP3, red: Double(p.b.x), green: Double(p.b.y), blue: Double(p.b.z)).opacity(0.10), .clear],
                           center: .center, startRadius: 0, endRadius: size.height * 0.62)
            if let g = Grain.image {          // (a dark gradient this wide bands in 8 bits; a faint grain hides the steps)
                Image(decorative: g, scale: 1).resizable(resizingMode: .tile).blendMode(.overlay).opacity(0.05)
            }
            VStack(spacing: 12 * k) {
                Image(systemName: "music.note").font(.system(size: 44 * k, weight: .light)).opacity(0.55)
                Text("Nothing playing").font(.system(size: 30 * k, weight: .semibold)).opacity(0.92)
                Text("Play music in any app, and its cover and lyrics fill this screen.").font(.system(size: 15 * k)).opacity(0.62)
            }
        }
        .compositingGroup()
    }
}

/// The title and artist (and album), one line each.
private struct SongName: View {
    let track: Track, k: CGFloat, title: CGFloat, artist: CGFloat
    var album = false
    var shadow = true
    var body: some View {
        VStack(alignment: .leading, spacing: 3 * k) {
            Text(track.title).font(.system(size: title * k, weight: .semibold))
            if !track.artist.isEmpty { Text(track.artist).font(.system(size: artist * k, weight: .medium)).opacity(0.74) }
            if album, !track.album.isEmpty, track.album != track.title { Text(track.album).font(.system(size: artist * 0.8 * k)).opacity(0.5) }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .shadow(color: .black.opacity(shadow ? 0.5 : 0), radius: 8 * k, y: 1)
        .accessibilityElement(children: .combine)
    }
}

private struct Thumb: View {
    @ObservedObject var fs: FullScreen
    let side: CGFloat, k: CGFloat
    var round: CGFloat?
    var body: some View {
        Group {
            if let p = fs.picture() { Image(nsImage: p).resizable().aspectRatio(contentMode: .fill) } else { Placeholder(k: k * side / 120) }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: round ?? side * 0.16, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 8 * k, y: 2)
        .accessibilityHidden(true)
    }
}

private struct Placeholder: View {
    let k: CGFloat
    var body: some View {
        ZStack {
            Color.white.opacity(0.1)
            Image(systemName: "music.note").font(.system(size: 40 * k, weight: .light)).opacity(0.5)
        }
    }
}

/// Previous, play or pause, next.
private struct Playback: View {
    @ObservedObject var fs: FullScreen
    @ObservedObject var scene: Scene
    let k: CGFloat
    static func width(_ k: CGFloat) -> CGFloat { (38 + 48 + 38 + 2 * 10) * k }
    var body: some View {
        HStack(spacing: 10 * k) {
            Round(symbol: "backward.fill", name: "Previous", size: 38 * k, glyph: 17 * k) { fs.control(.back) }
            Round(symbol: scene.track.playing ? "pause.fill" : "play.fill", name: scene.track.playing ? "Pause" : "Play", size: 48 * k, glyph: 24 * k) {
                fs.control(.playPause)
            }
            Round(symbol: "forward.fill", name: "Next", size: 38 * k, glyph: 17 * k) { fs.control(.next) }
        }
    }
}

/// A round button: its glyph, with a fill under the pointer.
private struct Round: View {
    let symbol: String, name: String, size: CGFloat, glyph: CGFloat
    var help: String?
    var filled = false                                      // a quiet disc behind it always, as the lock screen's buttons
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: glyph, weight: .semibold)).frame(width: size, height: size).contentShape(Circle())
        }
        .buttonStyle(RoundStyle(filled: filled))
        .accessibilityLabel(name)
        .help(help ?? name)
    }
}

private struct RoundStyle: ButtonStyle {
    var filled = false
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .background(Circle().fill(Color.white.opacity(c.isPressed ? 0.28 : over ? (filled ? 0.22 : 0.15) : filled ? 0.12 : 0)))
            .scaleEffect(c.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: c.isPressed)
            .onHover { over = $0 }
    }
}

private extension View {
    /// One piece of glass, at its place on the screen (points from the top left), holding `self`.
    func glassPiece(_ fs: FullScreen, _ rect: CGRect, _ screen: CGSize, _ part: String) -> some View {
        frame(width: rect.width, height: rect.height)
            .background(GlassBack(fs: fs, rect: rect, screen: screen))
            .controls(fs, part)
            .offset(x: rect.minX, y: rect.minY)
    }
}

/// Glass behind a group of controls: the system's own, Liquid Glass from macOS 26 and its frosted material before (white
/// type reads on it: the bottom of the picture is darkened under it, as for the song's name). Off screen macOS draws
/// neither (the renders), so there it is drawn from the picture behind it: blurred, lifted a little, lit at the rim.
private struct GlassBack: View {
    @ObservedObject var fs: FullScreen
    let rect: CGRect, screen: CGSize
    var body: some View {
        let shape = Capsule()
        if let b = fs.backdrop {
            Image(decorative: b.image, scale: b.scale).resizable().frame(width: screen.width, height: screen.height)
                .blur(radius: 20, opaque: true)
                .saturation(1.2)
                .offset(x: -rect.minX, y: -rect.minY)
                .frame(width: rect.width, height: rect.height, alignment: .topLeading)
                .clipShape(shape)
                .overlay(shape.fill(Color.white.opacity(0.08)))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.30), .white.opacity(0), .white.opacity(0.10)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
        } else if #available(macOS 26, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            shape.fill(.ultraThinMaterial)
                .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
        }
    }
}

/// The lock screen's date and time (its type, a little smaller), above everything.
private struct ClockFace: View {
    @ObservedObject var fs: FullScreen
    let k: CGFloat
    private static func text(_ d: Date, _ template: String) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: d)
    }
    var body: some View {
        TimelineView(.everyMinute) { t in
            let d = fs.fixedNow ?? t.date
            VStack(spacing: -12 * k) {
                Text(ClockFace.text(d, "EEEdMMM").replacingOccurrences(of: ",", with: "")).font(.system(size: 22 * k, weight: .semibold))
                // "j" follows the 12/24-hour setting; like macOS, no AM/PM
                Text(ClockFace.text(d, "jmm").replacingOccurrences(of: "[^0-9:.]", with: "", options: .regularExpression))
                    .font(.system(size: 112 * k, weight: .bold).width(Font.Width(-0.11)))
            }
            .foregroundStyle(.white.opacity(0.88))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 2)
            // (a light sky needs a little dark behind the time, as the song's name has at the bottom)
            .background(Ellipse().fill(RadialGradient(colors: [.black.opacity(0.22), .clear], center: .center, startRadius: 0, endRadius: 150 * k))
                .frame(width: 420 * k, height: 260 * k).blur(radius: 20 * k))
            .accessibilityElement(children: .combine)
        }
    }
}

/// The Mac's volume, as the lock screen's player has it: drag to change it.
private struct VolumeLine: View {
    @ObservedObject var fs: FullScreen
    let k: CGFloat
    @State private var drag: Double?
    var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: !fs.controlsShown || drag != nil)) { _ in     // (looks once a second while shown)
            let v = drag ?? Double(fs.volume())
            HStack(spacing: 8 * k) {
                Image(systemName: "speaker.fill").font(.system(size: 12 * k)).opacity(0.75)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.26)).frame(height: 4 * k)
                        Capsule().fill(Color.white.opacity(0.92)).frame(width: max(4 * k, g.size.width * v), height: 4 * k)
                    }
                    .frame(width: g.size.width, height: g.size.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag = min(1, max(0, $0.location.x / max(1, g.size.width))); fs.setVolume(Float(drag ?? 0)) }
                        .onEnded { _ in drag = nil })
                }
                .frame(height: 18 * k)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Volume")
            .accessibilityValue("\(Int(v * 100))%")
        }
    }
}

/// Random grey, once.
private enum Grain {
    static let image: CGImage? = {
        let n = 128
        var bytes = [UInt8](repeating: 0, count: n * n)
        arc4random_buf(&bytes, bytes.count)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()
}

/// The way out, in words, when there's nothing else on screen.
private struct ExitChip: View {
    @ObservedObject var fs: FullScreen
    let k: CGFloat
    @State private var over = false
    var body: some View {
        Button { fs.close() } label: {
            HStack(spacing: 8 * k) {
                Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 12 * k, weight: .semibold))
                Text("Exit Full Screen").font(.system(size: 13 * k, weight: .medium))
                Text("esc").font(.system(size: 11 * k, weight: .medium)).opacity(0.55)
            }
            .padding(.horizontal, 16 * k).frame(height: 36 * k)
            .background(Capsule().fill(Color.white.opacity(over ? 0.18 : 0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
    }
}

private struct ExitButton: View {
    @ObservedObject var fs: FullScreen
    let k: CGFloat
    var body: some View {
        Round(symbol: "arrow.down.right.and.arrow.up.left", name: "Exit Full Screen", size: 36 * k, glyph: 15 * k, help: "Exit Full Screen (Esc)") { fs.close() }
    }
}

/// The lyrics' style, or Off: opens a menu of them. L switches them on and off.
private struct StyleButton: View {
    @ObservedObject var fs: FullScreen
    @ObservedObject var settings = Settings.shared
    let k: CGFloat
    var compact = false
    var plain = false                                       // no chip of its own (it sits on glass)
    var filled = false                                      // compact, on a quiet disc
    @State private var over = false
    var body: some View {
        Button { fs.styleMenu() } label: {
            HStack(spacing: 6 * k) {
                Image(systemName: settings.lyrics ? "quote.bubble.fill" : "quote.bubble").font(.system(size: 14 * k, weight: .semibold))
                if !compact {
                    Text(settings.lyrics ? settings.lyricsStyle.rawValue : "Off").font(.system(size: 13 * k, weight: .medium))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9 * k, weight: .bold)).opacity(0.6)
                }
            }
            .padding(.horizontal, compact ? 0 : 11 * k)
            .frame(minWidth: 36 * k, minHeight: 36 * k)
            .background(Capsule().fill(Color.white.opacity(over ? (filled ? 0.22 : 0.15) : plain || compact && !filled ? 0 : filled ? 0.12 : 0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .accessibilityLabel("Lyrics")
        .accessibilityValue(settings.lyrics ? settings.lyricsStyle.rawValue : "Off")
        .help("Lyrics style (L: on or off)")
    }
}

/// How far into the song, and how long it is: the times beside the line, or under its ends (`stacked`). Dragging it
/// seeks, when the helper can pass a seek on and the song's length is known.
private struct ProgressLine: View {
    @ObservedObject var fs: FullScreen
    let track: Track, k: CGFloat
    var stacked = false
    @State private var drag: Double?                       // 0-1, while it's dragged
    @State private var over = false

    var body: some View {
        let length = Double(track.length), seekable = track.canSeek && length > 1
        TimelineView(.animation(minimumInterval: 0.5, paused: !fs.controlsShown || !track.playing || drag != nil)) { _ in
            let at = drag.map { $0 * length } ?? min(length > 0 ? length : .infinity, max(0, fs.shownPosition()))
            Group {
                if stacked {
                    VStack(spacing: 6 * k) {
                        if length > 0 { line(at, length, seekable) }
                        HStack {
                            Text(ProgressLine.time(at))
                            Spacer(minLength: 8 * k)
                            if length > 0 { Text(ProgressLine.time(length)) }
                        }
                    }
                } else {
                    HStack(spacing: 12 * k) {
                        Text(ProgressLine.time(at)).frame(minWidth: 40 * k, alignment: .trailing)
                        if length > 0 {
                            line(at, length, seekable)
                            Text(ProgressLine.time(length)).frame(minWidth: 40 * k, alignment: .leading)
                        } else { Spacer(minLength: 0) }
                    }
                }
            }
            .font(.system(size: 12 * k, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.78))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Position")
            .accessibilityValue(length > 0 ? "\(ProgressLine.time(at)) of \(ProgressLine.time(length))" : ProgressLine.time(at))
        }
    }

    private func line(_ at: Double, _ length: Double, _ seekable: Bool) -> some View {
        GeometryReader { g in
            let f = min(1, max(0, at / length)), thick = (over || drag != nil) && seekable ? 6 * k : 4 * k
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.26)).frame(height: thick)
                Capsule().fill(Color.white.opacity(0.92)).frame(width: max(thick, g.size.width * f), height: thick)
                if seekable, over || drag != nil {
                    Circle().fill(.white).frame(width: 13 * k, height: 13 * k).shadow(color: .black.opacity(0.3), radius: 3).offset(x: g.size.width * f - 6.5 * k)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag = min(1, max(0, $0.location.x / max(1, g.size.width))) }
                .onEnded { v in
                    fs.control(.seek(min(1, max(0, v.location.x / max(1, g.size.width))) * length))
                    drag = nil
                }, including: seekable ? .all : .none)
            .animation(.easeOut(duration: 0.12), value: thick)
        }
        .frame(height: 18 * k)
        .onHover { over = $0 }
    }

    static func time(_ s: Double) -> String {
        guard s.isFinite else { return "--:--" }
        let t = Int(max(0, s).rounded(.down))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// Cinematic's floating controls: playback, where the song is, the lyrics' style, and the way out.
private struct Pill: View {
    @ObservedObject var fs: FullScreen
    @ObservedObject var scene: Scene
    let k: CGFloat
    static func width(_ k: CGFloat) -> CGFloat { 640 * k }
    var body: some View {
        HStack(spacing: 14 * k) {
            Playback(fs: fs, scene: scene, k: k)
            ProgressLine(fs: fs, track: scene.track, k: k).frame(maxWidth: .infinity)
            StyleButton(fs: fs, k: k)
            ExitButton(fs: fs, k: k)
        }
        .padding(.leading, 12 * k).padding(.trailing, 14 * k)
        .frame(width: Pill.width(k), height: 68 * k)
        .background(Capsule().fill(Color.black.opacity(0.42)).overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1)))
        .shadow(color: .black.opacity(0.3), radius: 24 * k, y: 8 * k)
    }
}
