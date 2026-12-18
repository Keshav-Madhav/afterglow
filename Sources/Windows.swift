import AppKit
import Combine
import IOKit.ps
import MetalKit
import SwiftUI

/// A Metal-backed view that draws the scene in step with its display.
final class SceneView: NSView {
    enum Role { case wallpaper, overlay, lock, fullscreen }
    private let scene: Scene, renderer: Renderer
    let role: Role
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?
    private var settled = 0
    private var shrunk = false                         // nothing to show: the full-size frames were let go
    private(set) var aside = false                     // the light's window, out of the way while it shows nothing
    private var slow = false                           // nothing to draw: looking in only now and then
    private var shown: (u: Uniforms, old: Cover?, new: Cover?, size: CGSize)?   // what the frame on show was drawn from
    private var notch: NotchWatcher?, lastTick = 0.0
    private static let drawHidden = UserDefaults.standard.bool(forKey: "drawHidden")   // for testing: -drawHidden YES
    /// Full Screen covers this display: nothing here can be seen, so it draws nothing and lets its frames go.
    var resting = false { didSet { if resting != oldValue { wake() } } }
    /// Frames are coming (for the checks).
    var drawing: Bool { link?.isPaused == false }

    init(scene: Scene, renderer: Renderer, role: Role) {
        self.scene = scene; self.renderer = renderer; self.role = role
        super.init(frame: .zero)
        metal.device = renderer.device
        metal.pixelFormat = Renderer.format
        metal.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        metal.isOpaque = false
        metal.framebufferOnly = true
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func makeBackingLayer() -> CALayer { metal }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { if role != .overlay { scene.words.shown(by: self, nil) }; return }
        let l = displayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
        notch = (window?.screen ?? NSScreen.main).map(NotchWatcher.init)
        resize()
        wake()
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resize() }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); resize() }

    private func resize() {
        metal.contentsScale = window?.backingScaleFactor ?? 2
        metal.drawableSize = fullSize
        shrunk = false
        wake()
    }

    /// Called when anything changes. Drawing stops by itself when nothing moves or nobody can see it.
    func wake() {
        settled = 0
        if aside, !resting, scene.isBusy || !empty { stepBack() }
        if slow { slow = false; pace(fullRate) }           // whatever woke it may be about to show: full pace at once
        let seen = window?.occlusionState.contains(.visible) ?? false || role != .wallpaper || SceneView.drawHidden
        // The light above windows is in a layer of its own, where macOS can't say whether it is seen.
        let dark = LockScreen.screensAsleep || (role == .overlay || role == .fullscreen) && scene.locked
        link?.isPaused = !seen || resting || role != .wallpaper && dark
        if resting {
            if !shrunk { letGo() }
            stepAside()
        }
        // Hidden with nothing to show: the frames go now, not only once it is seen again.
        if link?.isPaused == true, empty, !scene.isBusy {
            if !shrunk { letGo() }
            stepAside()
        }
        // Full-frame lyric styles stop too when neither the desktop nor the lock screen shows them.
        if role != .overlay { scene.words.shown(by: self, role == .lock || role == .fullscreen ? !dark : !resting && (seen || scene.locked)) }
    }

    static let tracing = UserDefaults.standard.string(forKey: "trace") != nil
    @objc private func tick(_ l: CADisplayLink) {
        // A layer with nothing to draw looks in only now and then, and at the frame just shown: the time it would draw
        // for runs ahead of the others' (by up to its own slow frame), and the scene would hitch on their screens. Judged
        // by the frame itself, as the first one after waking still comes at the slow pace, aimed a tenth of a second on.
        let looking = slow || l.targetTimestamp - l.timestamp > 0.08
        scene.advance(to: looking ? l.timestamp : l.targetTimestamp, looking: looking)
        let now = l.targetTimestamp
        if scene.isStill { settled += 1 } else { settled = 0 }
        let none = empty
        if none, !shrunk { letGo() }                        // the last frame shown is a clear one
        // The light's layer with no light while nothing plays rests too, even with a cover moving under it ("keep
        // cover"): only a song brings light, and a song wakes it.
        if settled > 5 || none && role == .overlay && scene.waiting {
            l.isPaused = true
            if none { stepAside() }
            return
        }
        // Nothing here while the rest moves (music on a muted Mac, the cover turned off): no frames, and ten looks a
        // second, unless lyrics are being sung: their words change on the scene's clock, which must keep its pace.
        slow = none && !scene.lyricsLive
        pace(slow ? 10 : fullRate)
        if none { return }
        if metal.drawableSize != fullSize { metal.drawableSize = fullSize }   // something to show again: full size first
        shrunk = false

        let above = scene.settings.aboveWindows, rimHere = role != .wallpaper || !above
        // Only the light goes round the notch: a wallpaper without it need not look for islands.
        let cut = rimHere ? notch?.update(now: now, dt: Float(min(0.1, max(0, now - lastTick))), locked: role == .lock) ?? .zero : .zero
        lastTick = now
        var u = scene.uniforms(size: bounds.size, scale: metal.contentsScale,
                               coverLayer: role != .overlay && (role != .wallpaper || scene.desktopCover), rimLayer: rimHere, lock: role == .lock, notch: cut)
        u.notchOpen = rimHere ? notch?.openness ?? 0 : 0
        if role == .fullscreen { u.titleShade = 1 }              // (its controls and the song sit at the bottom)
        // The very same picture as the frame on show (a still one while lyrics are sung over it): it stays up as it is.
        if let s = shown, s.size == metal.drawableSize, s.old === scene.oldCover, s.new === scene.newCover, SceneView.same(s.u, u) {
            return
        }
        guard let drawable = metal.nextDrawable(), let buffer = renderer.queue.makeCommandBuffer() else { return }
        renderer.encode(u, old: scene.oldCover, new: scene.newCover, into: drawable.texture, buffer: buffer)
        if SceneView.tracing { let g = scene.gpu; buffer.addCompletedHandler { b in g.change { $0 += b.gpuEndTime - b.gpuStartTime } } }
        buffer.present(drawable)
        buffer.commit()
        shown = (u, scene.oldCover, scene.newCover, metal.drawableSize)
        scene.frames += 1
    }
    private static func same(_ a: Uniforms, _ b: Uniforms) -> Bool {
        var a = a, b = b
        return memcmp(&a, &b, MemoryLayout<Uniforms>.size) == 0    // (bytes, so a difference can only mean drawing anyway)
    }
    /// Nothing to draw here, so the frames that held the picture (24 MB each on a Retina screen, three of them) are
    /// given back. The layer shows one transparent pixel instead, which looks the same as an empty frame.
    private func letGo() {
        metal.drawableSize = CGSize(width: 1, height: 1)
        guard let d = metal.nextDrawable(), let b = renderer.queue.makeCommandBuffer() else { return }   // (tried again)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = d.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        b.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        b.present(d)
        b.commit()
        shrunk = true
        shown = nil
    }

    /// This layer has nothing to draw: the light's layer without light; the wallpaper without its cover (and without
    /// light, when the light is not in a layer of its own). A cover or light on its way up counts as shown.
    private var empty: Bool {
        let noLight = scene.lightGone && !scene.lightWanted
        switch role {
        case .overlay: return noLight
        case .wallpaper: return (!scene.desktopCover || scene.coverGone && !scene.coverWanted) && (scene.settings.aboveWindows || noLight)
        case .lock, .fullscreen: return false
        }
    }

    private var fullSize: CGSize { CGSize(width: max(1, bounds.width * metal.contentsScale), height: max(1, bounds.height * metal.contentsScale)) }
    private var fullRate: Float {
        !scene.isBusy || Power.saving ? 30 : Power.onBattery ? 60 : Float(window?.screen?.maximumFramesPerSecond ?? 60)
    }
    private func pace(_ rate: Float) {
        guard let l = link, l.preferredFrameRateRange.preferred != rate else { return }
        l.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate)
    }

    /// A window above everything is told of every move of the pointer, even one that lets clicks through and even when
    /// fully transparent: 50 and more wake-ups a second while the pointer moves, for a window showing nothing. So while
    /// there is no light it leaves the screen, and comes back (to its space above full-screen apps) before light shows.
    private func stepAside() {
        guard role == .overlay, let w = window, !aside else { return }
        aside = true
        w.orderOut(nil)
    }
    private func stepBack() {
        guard let w = window, aside else { return }
        aside = false
        w.orderFrontRegardless()
        _ = PrivateSpace.put(w, at: 1)
    }
    deinit { link?.invalidate() }
}

enum Power {
    private static var checked = -100.0, battery = false
    static var saving: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    static var onBattery: Bool {
        let now = CACurrentMediaTime()
        if now - checked > 5 {
            checked = now
            let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
            battery = UserDefaults.standard.bool(forKey: "pretendBattery") || (IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?) == kIOPSBatteryPowerValue
        }
        return battery
    }
}

/// Song name above the Dock.
struct TitleView: View {
    @ObservedObject var scene: Scene
    var body: some View {
        VStack(spacing: 3) {
            Text(scene.caption.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
            if !scene.caption.artist.isEmpty {
                Text(scene.caption.artist).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.72))
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .shadow(color: .black.opacity(0.55), radius: 8, y: 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .id(scene.caption.title + scene.caption.artist)
        .transition(.opacity)
        .opacity(scene.titleVisible ? 1 : 0)
        .animation(.easeInOut(duration: 0.7), value: scene.titleVisible)
        .animation(.easeInOut(duration: 0.7), value: scene.caption.title)
    }
}

final class DisplayWindows {
    private let windows: [NSWindow]
    let views: [SceneView]
    let key: String                                     // the screen's (NSScreen.key)
    private var observers: [NSObjectProtocol] = []

    /// Full Screen covers this display (true), or has gone or moved to another space (false).
    func rest(_ on: Bool) { views.forEach { $0.resting = on } }

    init(screen: NSScreen, scene: Scene, renderer: Renderer, overlay: Bool) {
        key = screen.key
        func make(_ role: SceneView.Role) -> (NSWindow, SceneView) {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            w.animationBehavior = .none
            w.isExcludedFromWindowsMenu = true
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, role == .overlay ? .fullScreenAuxiliary : .fullScreenNone]
            // The wallpaper sits just under the desktop icons, above the normal wallpaper.
            let icons = Int(CGWindowLevelForKey(.desktopIconWindow))
            // The light above windows covers the menu bar but stays below Vorssaint's island (25 and up).
            w.level = role == .wallpaper ? NSWindow.Level(icons - 1) : .mainMenu
            let root = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            let v = SceneView(scene: scene, renderer: renderer, role: role)
            v.frame = root.bounds
            v.autoresizingMask = [.width, .height]
            root.addSubview(v)
            if role == .wallpaper {
                let lyrics = NSHostingView(rootView: LyricsView(state: scene.words, size: screen.frame.size))
                lyrics.frame = root.bounds
                lyrics.autoresizingMask = [.width, .height]
                root.addSubview(lyrics)
                let dock = screen.visibleFrame.minY - screen.frame.minY
                let title = NSHostingView(rootView: TitleView(scene: scene))
                let width = min(screen.frame.width * 0.5, 720)
                title.frame = NSRect(x: (screen.frame.width - width) / 2, y: max(dock, 20) + 34, width: width, height: 60)
                title.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
                root.addSubview(title)
            }
            w.contentView = root
            w.setFrame(screen.frame, display: true)
            return (w, v)
        }
        let made = overlay ? [make(.wallpaper), make(.overlay)] : [make(.wallpaper)]
        windows = made.map(\.0)
        views = made.map(\.1)
        for (w, v) in made {
            // (a light's window built while the screens are dark with nothing playing has stepped aside already: it comes
            // in, as always, when it has something to show)
            if !v.aside {
                w.orderFrontRegardless()
                // Above every space: in a normal one it would slide away and drop out when switching full-screen apps.
                if v.role == .overlay { _ = PrivateSpace.put(w, at: 1) }
            }
            observers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak v] _ in v?.wake() })
        }
    }

    func close() {
        observers.forEach(NotificationCenter.default.removeObserver)
        windows.forEach { $0.contentView = nil; $0.close() }
    }
}

extension NSScreen {
    var displayID: UInt32 { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
    var key: String {
        let id = (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) ?? 0
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return localizedName }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
