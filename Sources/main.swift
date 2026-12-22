import AppKit
import Combine
import SwiftUI

final class App: NSObject, NSApplicationDelegate {
    private(set) var scene: Scene!
    private var renderer: Renderer!
    private var nowPlaying: NowPlaying!
    private(set) var displays: [DisplayWindows] = []
    private let notice = CoverNotice()
    private var shownOn: [UInt32] = []                  // the screens with a wallpaper window
    private var lock: LockScreen!
    private var full: FullScreen!
    private var fullOn: UInt32?                         // the display Full Screen covers (its desktop rests)
    private var item: NSStatusItem!
    private var dropdown: Dropdown!
    private let addon = Addon()
    private let updater = Updater()
    private let earbuds = Earbuds()
    private var askedTidewall = false                   // opened again while governed: Tidewall was asked for its anchor
    private var poke: DispatchSourceSignal?
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ n: Notification) {
        do { renderer = try Renderer(shaderSource: App.shaderSource()) } catch {
            let a = NSAlert()
            a.messageText = "Afterglow can't start"
            a.informativeText = "\(error)"
            a.runModal()
            return NSApp.terminate(nil)
        }
        scene = Scene(loader: ArtworkLoader(renderer: renderer))
        lock = LockScreen(scene: scene, renderer: renderer)
        full = FullScreen(scene: scene, renderer: renderer)
        full.onRest = { [weak self] key, id, rest in
            guard let self else { return }
            fullOn = rest ? id : nil
            displays.first { $0.key == key }?.rest(rest)
            tellNeighbours()
        }
        scene.onHide = { [weak self] _ in self?.tellNeighbours() }
        scene.onWake = { [weak self] in
            self?.displays.forEach { $0.views.forEach { $0.wake() } }
            self?.lock.refresh()
            self?.full.wake()
        }
        scene.control = { [weak self] in self?.nowPlaying.send($0) }

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Ember.glyph                // (a template: macOS colours it, and dims it while appearsDisabled)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.isVisible = true                           // (macOS remembers it hidden, from a run that Tidewall governed)
        let watch = AudioWatch(scene.audio), neighbour = Neighbour()
        // earbuds that macOS made the input as they connected: the Mac's microphone instead, and the tap opens again
        earbuds.allowed = { Settings.shared.enabled && Settings.shared.earbudsMusic }
        earbuds.onMusicMode = { [weak self] in self?.scene.audio.restart() }
        earbuds.start()
        dropdown = Dropdown(Panel(scene: scene, audio: watch, neighbour: neighbour, updater: updater, addon: addon, earbuds: earbuds,
                                  onFullScreen: { [weak self] in self?.toggleFullScreen() }))
        dropdown.onShow = { [weak self] open in
            watch.watch(open)
            if open { neighbour.look() }
            // the note that the icon lives in Tidewall's menu now is shown once: closing the panel puts it away too
            if !open, self?.addon.governed == true, !Settings.shared.governedNoteSeen { Settings.shared.governedNoteSeen = true }
        }

        nowPlaying = NowPlaying(library: Bundle.main.privateFrameworksPath! + "/libnowplaying.dylib")
        nowPlaying.onChange = { [weak self] track, art in self?.scene.update(track, art: art) }

        if let path = UserDefaults.standard.string(forKey: "trace") {      // for testing: -trace <file>
            FileManager.default.createFile(atPath: path, contents: nil)
            let file = FileHandle(forWritingAtPath: path)
            Timer.scheduledTimer(withTimeInterval: max(0.05, UserDefaults.standard.double(forKey: "traceEvery")), repeats: true) { [weak self] _ in
                if let self { try? file?.write(contentsOf: Data((self.scene.snapshot + "\n").utf8)) }
            }
        }

        addon.onGoverned = { [weak self] hidden in self?.item.isVisible = !hidden }
        addon.onOpen = { [weak self] anchor in
            self?.askedTidewall = false
            self?.openPanel(from: anchor)
        }
        addon.onCheckUpdate = { [weak self] in self?.updater.check(manual: true) }
        addon.onFullScreen = { [weak self] in self?.toggleFullScreen() }
        addon.start()
        if Addon.isTestCopy {                           // (--check addon: SIGUSR1 stands in for opening it again)
            signal(SIGUSR1, SIG_IGN)
            let p = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
            p.setEventHandler { [weak self] in self?.reopen() }
            p.resume()
            poke = p
        }

        // updates install while you're away: the screen locked or asleep, and nothing playing
        updater.isAway = { [weak self] in (LockScreen.systemSaysLocked || LockScreen.screensAsleep) && !(self?.scene.track.playing ?? true) }
        updater.start()
        scene.$track.map(\.playing).removeDuplicates().filter { !$0 }.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updater.away() }.store(in: &bag)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.updater.cameUp() }

        let s = Settings.shared
        s.$enabled.combineLatest(s.$aboveWindows, s.$hiddenDisplays).removeDuplicates { $0 == $1 }
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.rebuild() }.store(in: &bag)
        s.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in
            self?.scene.syncAudio()
            self?.scene.syncAwake()
            self?.scene.lookUp()
            self?.scene.words.pace(s.lyricsSpeed)
            self?.scene.changed()
        }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main).sink { [weak self] _ in self?.rebuild() }.store(in: &bag)
    }

    private func rebuild() {
        let s = Settings.shared
        displays.forEach { $0.close() }
        displays = []
        // switched off it still follows what's playing, so its panel can pause it (the scene looks nothing up then)
        nowPlaying.start()
        if s.enabled { scene.resume() }
        item.button?.appearsDisabled = !s.enabled
        scene.syncAudio()
        scene.syncAwake()
        guard s.enabled else {                          // (switched off: nothing is drawn but Full Screen, if it's asked for)
            shownOn = []
            return tellNeighbours()
        }
        let screens = NSScreen.screens.filter { !s.hiddenDisplays.contains($0.key) }
        displays = screens.map { DisplayWindows(screen: $0, scene: scene, renderer: renderer, overlay: s.aboveWindows) }
        shownOn = screens.map(\.displayID)
        if fullOn != nil { displays.first { $0.key == full.screenKey }?.rest(true) }     // (still under Full Screen)
        tellNeighbours()
    }

    /// Tidewall rests the screens Afterglow hides completely: under a cover that's fully up, and under Full Screen.
    private func tellNeighbours() {
        let covered = Settings.shared.enabled && scene.hidesDesktop ? shownOn : []
        notice.set(Array(Set(covered + (fullOn.map { [$0] } ?? []))))
    }

    /// The panel's Full Screen, or Tidewall's `fullscreen`: opens it on the display with the pointer, or (already up,
    /// behind another app, say) brings it to the front. Switched off too: it's asked for.
    private func toggleFullScreen() {
        if Addon.isTestCopy { return Addon.log("[fullscreen] \(full.isOpen ? "comes to the front" : "opens on the display with the pointer")") }   // (shows nothing)
        dropdown.close()
        full.show()
    }

    @objc private func togglePanel() {
        if let b = item.button { dropdown.toggle(from: b) }
    }

    /// Opened again (from Finder or Spotlight) while it runs: the panel, from the icon; while Tidewall's menu carries it,
    /// from Tidewall's button (asked for with a request, answered with `open`), or after 1 s without an answer, at the top
    /// right of the main screen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        reopen()
        return false
    }

    private func reopen() {
        if item.isVisible, let b = item.button {
            if !dropdown.isOpen { dropdown.toggle(from: b) }
            return
        }
        guard addon.governed else { return openPanel(from: Self.topRight) }
        askedTidewall = true
        addon.request("openPanel")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.askedTidewall else { return }
            self.askedTidewall = false
            self.dropdown.open(from: Self.topRight)
        }
    }

    /// The top right of the main screen, under the menu bar.
    private static var topRight: NSRect {
        let f = (NSScreen.screens.first ?? NSScreen.main)?.frame ?? .zero
        return NSRect(x: f.maxX - 2, y: f.maxY - 2, width: 1, height: 1)
    }

    /// Tidewall's "open": from its menu-bar button; without one, from the icon, or else under the pointer's screen top.
    private func openPanel(from anchor: NSRect?) {
        if let anchor { return dropdown.open(from: anchor) }
        if item.isVisible, let b = item.button {
            if !dropdown.isOpen { dropdown.toggle(from: b) }
            return
        }
        let m = NSEvent.mouseLocation
        dropdown.open(from: NSRect(x: m.x, y: m.y, width: 0, height: 0))
    }

    func applicationWillTerminate(_ n: Notification) {
        notice.set([])
        nowPlaying?.stop()
        scene?.audio.stop()
    }

    static func shaderSource() throws -> String {
        guard let url = Bundle.main.url(forResource: "Shaders", withExtension: "metal") else { throw Failure("Shaders.metal is missing.") }
        return try String(contentsOf: url, encoding: .utf8)
    }
}

if CommandLine.arguments.contains("--check"), !CommandLine.arguments.contains("settings") {
    exit(Check.run(Array(CommandLine.arguments.dropFirst())))
}
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
if CommandLine.arguments.contains("--check") { Check.settings(delegate) }
app.run()
