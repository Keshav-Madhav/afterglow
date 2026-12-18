import AppKit
import Combine
import SwiftUI

/// Full Screen: the cover, its lyrics, the light and the song's controls on one display, and nothing else. Not the
/// desktop and not the lock screen: a window of its own, in front (the panel's Full Screen, or Tidewall's `fullscreen`
/// action; while Afterglow is switched off too, as it's asked for). It opens on the display with the pointer; asked for
/// while it's up (behind another app, say), it comes to the front.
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
/// Keys: Space plays or pauses, ← and → previous and next, L lyrics on or off, Esc or F (⌃⌘F, ⌘W) leaves; the first
/// time, a hint says so. The controls and the pointer go after 2.5 s of stillness and come back when the mouse moves,
/// but never while VoiceOver is on or a control has the keyboard's focus. While it's up, the desktop under it rests:
/// its frames are let go, and Tidewall is told that screen is covered.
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
    /// macOS draws no glass or material of its own.
    var backdrop: (image: CGImage, scale: CGFloat)?
    /// A control has the keyboard's focus (Tab, with keyboard navigation on): the controls stay, and Space presses it.
    var keyboardFocus = false { didSet { if keyboardFocus != oldValue { moved() } } }
    /// The progress line has the keyboard's focus: ← and → move through the song by 10 s instead of changing songs.
    var progressFocused = false
    /// VoiceOver is on: the controls never go (they're how it's used). Its focus moving counts as a move.
    var voiceOver: () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled }
    private var voiceOverWatch: NSKeyValueObservation?
    /// The keys, said once, the first time it opens.
    @Published private(set) var hintShown = false
    private var hintEnd: DispatchWorkItem?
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

    /// The panel's Full Screen, or Tidewall's: opens it on the display with the pointer; already up (behind another app,
    /// say), brings it to the front instead.
    func show() {
        guard let w = window else {
            if let s = FullScreen.pointerScreen { open(on: s) }
            return
        }
        if activates { NSApp.activate() }
        raise(true)
        w.makeKeyAndOrderFront(nil)
        moved()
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
        voiceOverWatch = NSWorkspace.shared.observe(\.isVoiceOverEnabled) { [weak self] _, _ in DispatchQueue.main.async { self?.accessibilityChanged() } }
        let s = Settings.shared
        if !s.fullscreenHintSeen {
            s.fullscreenHintSeen = true
            hintShown = true
            let item = DispatchWorkItem { [weak self] in self?.hintShown = false }
            hintEnd = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: item)
        }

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
        hintEnd?.cancel()
        hintShown = false
        voiceOverWatch = nil
        (keyboardFocus, progressFocused) = (false, false)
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
        if keyboardFocus, e.keyCode == 49 || e.keyCode == 36 { return false }     // Space or Return: the focused control's
        if progressFocused, e.keyCode == 123 || e.keyCode == 124 { nudge(e.keyCode == 124 ? 10 : -10); return true }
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

    /// For the renders: the controls up or gone, as if the pointer had moved or stood still; the first time's hint.
    func pretend(controls shown: Bool, hint: Bool = false) { (controlsShown, hintShown) = (shown, hint) }

    /// VoiceOver came or went: the controls show, and (without it) go again after the usual stillness.
    func accessibilityChanged() { moved() }

    /// 10 s on or back (the progress line's ← and →, and VoiceOver's adjust), where the player can be asked to seek.
    func nudge(_ by: Double) {
        let t = scene.track, length = Double(t.length)
        guard t.canSeek, length > 1 else { return }
        control(.seek(min(length - 1, max(0, shownPosition() + by))))
    }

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
        // (leaving them, closing the menu, VoiceOver going and focus leaving all count as a move, and start the count again)
        guard !overControls, !menuOpen, !keyboardFocus, !voiceOver() else { return }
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

/// The lyrics, big and in the middle, over the scene (drawn under it by a SceneView), and three pieces of glass along the
/// bottom, mirrored: the song, its playback with where it is, and the lyrics' style with the way out. Each is as wide as
/// what it holds; they're the same height, the same distance from their edges. They come and go with the pointer. The
/// glass is neutral; Ember marks what the pointer is on, and the progress while it's being moved.
struct FullScreenView: View {
    @ObservedObject var fs: FullScreen
    @ObservedObject var scene: Scene
    @ObservedObject var settings = Settings.shared
    let size: CGSize
    /// Which control has the keyboard's focus, and which VoiceOver's.
    enum Part: Hashable { case back, play, next, progress, style, exit, out }
    @FocusState private var focus: Part?
    @AccessibilityFocusState private var spoken: Part?

    /// Sizes follow the display a little: a 900 pt tall screen is 1.
    private var k: CGFloat { min(1.45, max(0.85, size.height / 900)) }

    /// How dark the veil behind the lyrics is: enough that what's behind them is at most 13% luminance, where white
    /// words read 5.8:1 and a sung word in the cover's accent (lightness 0.8 or more) 3:1; nothing on a dark cover.
    /// `light` is how light the cover's middle band is (its 90th percentile luminance), and the shader already darkens the
    /// middle by about a third where words reach.
    static func veil(light: Float, brightness: Double) -> Double {
        let behind = Double(light) * pow(brightness * 0.66, 2.2)
        return behind > 0.13 ? min(0.8, 1 - pow(0.13 / behind, 1 / 2.2)) : 0
    }
    /// The same for the glass at the bottom, where the picture is darkened for the song's name.
    static func glassDim(light: Float, brightness: Double) -> Double {
        let behind = Double(light) * pow(brightness * 0.55, 2.2)
        return behind > 0.10 ? min(0.6, 1 - pow(0.10 / behind, 1 / 2.2)) : 0
    }

    var body: some View {
        ZStack {
            if scene.track.title.isEmpty {
                Idle(k: k, size: size)
                ExitChip(fs: fs, k: k).focused($focus, equals: .out).accessibilityFocused($spoken, equals: .out)
                    .controls(fs).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 44 * k)
            } else {
                Veil(words: scene.words, darkness: FullScreenView.veil(light: scene.coverLight, brightness: settings.brightness), size: size)
                LyricsView(state: scene.words, size: size)
                glass
            }
            if fs.hintShown { hint.transition(.opacity) }
            if let t = fs.toast {
                Text(t).font(.system(size: 15 * k, weight: .semibold))
                    .padding(.horizontal, 16 * k).padding(.vertical, 9 * k)
                    .background(Capsule().fill(Color.black.opacity(0.5)))
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 64 * k)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(.named(GlassBack.space))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .tint(Ember.core)                                  // (keyboard focus, and anything else that takes the accent)
        .animation(.easeInOut(duration: 0.25), value: fs.toast)
        .animation(.easeInOut(duration: 0.9), value: fs.hintShown)
        .onChange(of: focus) { _, f in
            fs.keyboardFocus = f != nil
            fs.progressFocused = f == .progress
        }
        .onChange(of: spoken) { _, _ in fs.moved() }
    }

    private var glass: some View {
        let h = 64 * k, edge = 40 * k, gap = 20 * k, inset = 10 * k, art = h - 2 * inset
        let middle = min(520 * k, size.width - 2 * edge - 2 * gap - 2 * 200 * k), side = (size.width - middle) / 2 - edge - gap
        let dim = FullScreenView.glassDim(light: scene.coverLight, brightness: settings.brightness)
        return ZStack(alignment: .bottom) {
            // the song: 10 pt round the cover (its corners follow the glass's curve), 16 pt after the words
            HStack(spacing: 12 * k) {
                Thumb(fs: fs, side: art, round: art / 2 * 0.62, k: k)
                VStack(alignment: .leading, spacing: 3 * k) {
                    Text(scene.track.title).font(.system(size: 15 * k, weight: .semibold))
                    if !scene.track.artist.isEmpty { Text(scene.track.artist).font(.system(size: 12.5 * k, weight: .medium)).opacity(0.74) }
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityElement(children: .combine)
            }
            .padding(.leading, inset).padding(.trailing, 16 * k)
            .frame(height: h)
            .background(GlassBack(fs: fs, screen: size, dim: dim))
            .controls(fs, "left")
            .frame(maxWidth: side, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            // playback and where the song is
            HStack(spacing: 14 * k) {
                HStack(spacing: 10 * k) {
                    Round(symbol: "backward.fill", name: "Previous", size: 38 * k, glyph: 17 * k) { fs.control(.back) }
                        .focused($focus, equals: .back).accessibilityFocused($spoken, equals: .back)
                    Round(symbol: scene.track.playing ? "pause.fill" : "play.fill", name: scene.track.playing ? "Pause" : "Play", size: 48 * k, glyph: 24 * k) {
                        fs.control(.playPause)
                    }
                    .focused($focus, equals: .play).accessibilityFocused($spoken, equals: .play)
                    Round(symbol: "forward.fill", name: "Next", size: 38 * k, glyph: 17 * k) { fs.control(.next) }
                        .focused($focus, equals: .next).accessibilityFocused($spoken, equals: .next)
                }
                ProgressLine(fs: fs, track: scene.track, k: k, focused: focus == .progress)
                    .focused($focus, equals: .progress).accessibilityFocused($spoken, equals: .progress)
                    .frame(maxWidth: .infinity)
            }
            .padding(.leading, 8 * k).padding(.trailing, 16 * k)
            .frame(width: middle, height: h)
            .background(GlassBack(fs: fs, screen: size, dim: dim))
            .controls(fs, "middle")
            // the lyrics' style and the way out: the song's piece, mirrored
            HStack(spacing: 10 * k) {
                StyleButton(fs: fs, k: k).focused($focus, equals: .style).accessibilityFocused($spoken, equals: .style)
                Round(symbol: "arrow.down.right.and.arrow.up.left", name: "Exit Full Screen", size: art, glyph: 16 * k, help: "Exit Full Screen (Esc)", filled: true) { fs.close() }
                    .focused($focus, equals: .exit).accessibilityFocused($spoken, equals: .exit)
            }
            .padding(.leading, 16 * k).padding(.trailing, inset)
            .frame(height: h)
            .background(GlassBack(fs: fs, screen: size, dim: dim))
            .controls(fs, "right")
            .frame(maxWidth: side, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, edge).padding(.bottom, edge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    /// The first time: what the keys do, for a few seconds.
    private var hint: some View {
        HStack(spacing: 18 * k) {
            ForEach([("Space", "Play or pause"), ("←  →", "Previous, next"), ("L", "Lyrics"), ("esc", "Exit")], id: \.0) { key, what in
                HStack(spacing: 8 * k) {
                    Text(key).font(.system(size: 12 * k, weight: .semibold).monospaced())
                        .padding(.horizontal, 7 * k).frame(minWidth: 26 * k, minHeight: 24 * k)
                        .background(RoundedRectangle(cornerRadius: 6 * k, style: .continuous).fill(Color.white.opacity(0.16)))
                    Text(what).font(.system(size: 13 * k, weight: .medium)).opacity(0.85)
                }
            }
        }
        .padding(.horizontal, 20 * k).frame(height: 48 * k)
        .background(GlassBack(fs: fs, screen: size, dim: FullScreenView.glassDim(light: scene.coverLight, brightness: settings.brightness) + 0.1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Keys: Space plays or pauses, left and right arrows go to the previous or next song, L shows or hides the lyrics, Escape leaves Full Screen.")
        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 56 * k)
    }
}

private extension View {
    /// Shown while the controls are, fading; the pointer over them keeps them. (Put it on the controls themselves, before
    /// any frame that stretches them: the pointer anywhere in that frame would count as over them.) `part` names one of
    /// several groups.
    func controls(_ fs: FullScreen, _ part: String = "controls") -> some View {
        opacity(fs.controlsShown ? 1 : 0)
            .allowsHitTesting(fs.controlsShown)
            .accessibilityHidden(!fs.controlsShown)
            .animation(.easeInOut(duration: fs.controlsShown ? 0.18 : 0.45), value: fs.controlsShown)
            .onHover { fs.hover(part, $0) }
    }
}

/// A soft darkening behind the lyrics while they show, as much as a light cover needs (none on a dark one).
private struct Veil: View {
    @ObservedObject var words: LyricsState
    let darkness: Double, size: CGSize
    var body: some View {
        EllipticalGradient(stops: [.init(color: .black.opacity(darkness), location: 0), .init(color: .black.opacity(darkness), location: 0.62),
                                   .init(color: .black.opacity(0), location: 1)], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: size.width * 1.15, height: size.height * 0.95)
            .frame(width: size.width, height: size.height)         // (laid out as the screen: wider only where it draws)
            .opacity(words.showing && darkness > 0 ? 1 : 0)
            .animation(.easeInOut(duration: 0.6), value: words.showing)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Glass behind a group of controls: the system's own, Liquid Glass from macOS 26 and its frosted material before,
/// darkened by `dim` over a light cover so white type reads on it. Off screen macOS draws neither (the renders), so
/// there it is drawn from the picture behind it (its place found in the view's coordinate space): blurred, lifted a
/// little, lit at the rim.
private struct GlassBack: View {
    static let space = "fullscreen"
    @ObservedObject var fs: FullScreen
    let screen: CGSize
    var dim: Double = 0
    var body: some View {
        let shape = Capsule()
        if let b = fs.backdrop {
            GeometryReader { g in
                let rect = g.frame(in: .named(GlassBack.space))
                Image(decorative: b.image, scale: b.scale).resizable().frame(width: screen.width, height: screen.height)
                    .blur(radius: 20, opaque: true)
                    .saturation(1.2)
                    .offset(x: -rect.minX, y: -rect.minY)
                    .frame(width: rect.width, height: rect.height, alignment: .topLeading)
                    .clipShape(shape)
                    .overlay(shape.fill(Color.white.opacity(0.08)))
                    .overlay(shape.fill(Color.black.opacity(dim)))
                    .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.30), .white.opacity(0), .white.opacity(0.10)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
            }
        } else if #available(macOS 26, *) {
            Color.clear.glassEffect(dim > 0 ? .regular.tint(.black.opacity(dim)) : .regular, in: shape)
        } else {
            shape.fill(.ultraThinMaterial)
                .overlay(shape.fill(Color.black.opacity(dim)))
                .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
        }
    }
}

/// Nothing playing: a quiet ember in the dark (Afterglow's own colours), and what to do.
private struct Idle: View {
    let k: CGFloat, size: CGSize
    var body: some View {
        ZStack {
            Color.black                       // (its own black, so the grain below blends with the glow and not with nothing)
            RadialGradient(colors: [Color(nsColor: Ember.srgb(0x5C120C)).opacity(0.75), Color(nsColor: Ember.srgb(0x5C120C)).opacity(0.25), .clear],
                           center: UnitPoint(x: 0.5, y: 0.56), startRadius: 0, endRadius: size.height * 0.62)
            RadialGradient(colors: [Color(nsColor: Ember.srgb(0xFF5B2E)).opacity(0.10), .clear], center: UnitPoint(x: 0.5, y: 0.62), startRadius: 0, endRadius: size.height * 0.3)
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

private struct Thumb: View {
    @ObservedObject var fs: FullScreen
    let side: CGFloat, round: CGFloat, k: CGFloat
    var body: some View {
        Group {
            if let p = fs.picture() { Image(nsImage: p).resizable().aspectRatio(contentMode: .fill) }
            else { ZStack { Color.white.opacity(0.1); Image(systemName: "music.note").font(.system(size: side * 0.4, weight: .light)).opacity(0.5) } }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: round, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 8 * k, y: 2)
        .accessibilityHidden(true)
    }
}

/// A round button: its glyph, with an ember glow under the pointer.
private struct Round: View {
    let symbol: String, name: String, size: CGFloat, glyph: CGFloat
    var help: String?
    var filled = false                                      // a quiet disc behind it always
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
            .background(Circle().fill(Color.white.opacity(filled ? 0.12 : 0)))
            .background(Circle().fill(Ember.glow.opacity(c.isPressed ? 0.42 : over ? 0.26 : 0)))
            .scaleEffect(c.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.24), value: over)
            .animation(.easeOut(duration: 0.12), value: c.isPressed)
            .onHover { over = $0 }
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
            .background(Capsule().fill(Color.white.opacity(0.1)))
            .background(Capsule().fill(Ember.glow.opacity(over ? 0.26 : 0)))
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.24), value: over)
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
    }
}

/// The lyrics' style, or Off: opens a menu of them. L switches them on and off.
private struct StyleButton: View {
    @ObservedObject var fs: FullScreen
    @ObservedObject var settings = Settings.shared
    let k: CGFloat
    @State private var over = false
    var body: some View {
        Button { fs.styleMenu() } label: {
            HStack(spacing: 6 * k) {
                Image(systemName: settings.lyrics ? "quote.bubble.fill" : "quote.bubble").font(.system(size: 14 * k, weight: .semibold))
                Text(settings.lyrics ? settings.lyricsStyle.rawValue : "Off").font(.system(size: 13 * k, weight: .medium))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9 * k, weight: .bold)).opacity(0.6)
            }
            .padding(.horizontal, 11 * k)
            .frame(minHeight: 36 * k)
            .background(Capsule().fill(Ember.glow.opacity(over ? 0.26 : 0)))
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.24), value: over)
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .accessibilityLabel("Lyrics")
        .accessibilityValue(settings.lyrics ? settings.lyricsStyle.rawValue : "Off")
        .help("Lyrics style (L: on or off)")
    }
}

/// How far into the song, and how long it is. White at rest; dragged or under the pointer it turns Ember and shows its
/// knob, and it seeks, where the helper can pass a seek on and the song's length is known. A player that can't be moved
/// through gets a quieter line, with no knob and nothing under the pointer. ← and → (when it has the keyboard's focus)
/// and VoiceOver's adjust move 10 s.
private struct ProgressLine: View {
    @ObservedObject var fs: FullScreen
    let track: Track, k: CGFloat
    var focused = false
    @State private var drag: Double?                       // 0-1, while it's dragged
    @State private var over = false

    var body: some View {
        let length = Double(track.length), seekable = track.canSeek && length > 1
        TimelineView(.animation(minimumInterval: 0.5, paused: !fs.controlsShown || !track.playing || drag != nil)) { _ in
            let at = drag.map { $0 * length } ?? min(length > 0 ? length : .infinity, max(0, fs.shownPosition()))
            HStack(spacing: 12 * k) {
                Text(ProgressLine.time(at)).frame(minWidth: 40 * k, alignment: .trailing)
                if length > 0 {
                    line(at, length, seekable)
                    Text(ProgressLine.time(length)).frame(minWidth: 40 * k, alignment: .leading)
                } else { Spacer(minLength: 0) }
            }
            .font(.system(size: 12 * k, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.78))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Position")
            .accessibilityValue(length > 0 ? "\(ProgressLine.time(at)) of \(ProgressLine.time(length))" : ProgressLine.time(at))
            .accessibilityHint(seekable ? "Adjust to move 10 seconds." : "This player can't be moved through from here.")
            .accessibilityAdjustableAction { d in
                switch d {
                case .increment: fs.nudge(10)
                case .decrement: fs.nudge(-10)
                @unknown default: break
                }
            }
        }
        .focusable(interactions: .activate)               // (keyboard navigation only: a click doesn't take the focus)
    }

    private func line(_ at: Double, _ length: Double, _ seekable: Bool) -> some View {
        GeometryReader { g in
            let f = min(1, max(0, at / length)), live = seekable && (over || drag != nil || focused), thick = seekable ? (live ? 6 * k : 4 * k) : 3 * k
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(seekable ? 0.24 : 0.16)).frame(height: thick)
                Capsule().fill(live ? AnyShapeStyle(LinearGradient(colors: [Color(nsColor: Ember.srgb(0xC8321A)), Color(nsColor: Ember.srgb(0xFF5B2E))],
                                                                    startPoint: .leading, endPoint: .trailing))
                                    : AnyShapeStyle(Color.white.opacity(seekable ? 0.92 : 0.55)))
                    .frame(width: max(thick, g.size.width * f), height: thick)
                if live {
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
            .animation(.easeOut(duration: 0.24), value: thick)
        }
        .frame(height: 18 * k)
        .onHover { over = seekable && $0 }
        .help(seekable ? "" : "This player can't be moved through from here.")
    }

    static func time(_ s: Double) -> String {
        guard s.isFinite else { return "--:--" }
        let t = Int(max(0, s).rounded(.down))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}
