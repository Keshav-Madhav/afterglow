import AppKit
import AudioToolbox
import Collaboration
import Combine
import CoreAudio
import LocalAuthentication
import SwiftUI

/// Back 15 s, previous, play/pause, next, forward 15 s.
struct Transport: View {
    @ObservedObject var scene: Scene
    var size: CGFloat
    var body: some View {
        HStack(spacing: size * 0.3) {
            button("15.arrow.trianglehead.counterclockwise", "Back 15 seconds", .skip(-15), 0.82)
            button("backward.fill", "Previous", .back, 0.9)
            button(scene.track.playing ? "pause.fill" : "play.fill", scene.track.playing ? "Pause" : "Play", .playPause, 1.2)
            button("forward.fill", "Next", .next, 0.9)
            button("15.arrow.trianglehead.clockwise", "Forward 15 seconds", .skip(15), 0.82)
        }
    }
    private func button(_ symbol: String, _ name: String, _ command: NowPlaying.Command, _ k: CGFloat) -> some View {
        Button { scene.control?(command) } label: {
            Image(systemName: symbol).font(.system(size: size * 0.42 * k, weight: .semibold))
                .frame(width: size * k, height: size * k)
        }
        .buttonStyle(Round())
        .accessibilityLabel(name)
        .help(name)
    }
    struct Round: ButtonStyle {
        @State private var over = false
        func makeBody(configuration c: Configuration) -> some View {
            c.label.contentShape(Circle())
                .background(Circle().fill(.primary.opacity(c.isPressed ? 0.30 : over ? 0.20 : 0.12)))
                .scaleEffect(c.isPressed ? 0.93 : 1)
                .animation(.easeOut(duration: 0.12), value: c.isPressed)
                .onHover { over = $0 }
        }
    }
}

struct LockPlayer: View {
    @ObservedObject var scene: Scene
    @ObservedObject var settings = Settings.shared
    @State private var volume = Double(SystemVolume.get() ?? 0.5)
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(scene.track.title).font(.system(size: 21, weight: .semibold))
                Text(scene.track.artist).font(.system(size: 15, weight: .medium)).opacity(0.72)
            }
            .lineLimit(1)
            Transport(scene: scene, size: 42)
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill").opacity(0.7)
                Slider(value: Binding(get: { volume }, set: { volume = $0; SystemVolume.set(Float($0)) })) { Text("Volume") }.labelsHidden()
                Button { settings.keepAwake.toggle() } label: {
                    Image(systemName: settings.keepAwake ? "cup.and.saucer.fill" : "cup.and.saucer").frame(width: 30, height: 30)
                }
                .buttonStyle(Transport.Round())
                .accessibilityLabel("Keep screen awake while playing")
            }
            .font(.system(size: 13))
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .tint(Ember.core)                                   // (its volume slider in Ember, not the system's accent)
        .shadow(color: .black.opacity(0.45), radius: 10, y: 1)
        .padding(24)
        .frame(width: LockScreen.playerSize.width, height: LockScreen.playerSize.height, alignment: .bottomLeading)
        .onReceive(clock) { _ in if let v = SystemVolume.get() { volume = Double(v) } }
    }
}

/// Your picture, name and lock message, where macOS has them, shown when someone touches the Mac.
struct LockIdentity: View {
    @ObservedObject var scene: Scene
    private let picture = CBUserIdentity(posixUID: getuid(), authority: .local())?.image
    private let message = CFPreferencesCopyAppValue("LoginwindowText" as CFString, "/Library/Preferences/com.apple.loginwindow" as CFString) as? String
    private let touch = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)

    var body: some View {
        ZStack(alignment: .bottom) {
            if let message, !message.isEmpty { Text(message).font(.system(size: 13, weight: .medium)).lineLimit(2).frame(maxWidth: 380).offset(y: -193) }
            if let picture { Image(nsImage: picture).resizable().scaledToFill().frame(width: 46, height: 46).clipShape(Circle()).offset(y: -108) }
            Text(NSFullUserName()).font(.system(size: 15, weight: .semibold)).offset(y: -75)
            Text(touch ? "Touch ID or Enter Password" : "Enter Password").font(.system(size: 12, weight: .medium)).offset(y: -47)
                .opacity(scene.lockStage == .typing ? 0 : 1)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 8, y: 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .opacity(scene.lockStage == .touched || scene.lockStage == .typing ? 1 : 0)
        .animation(.easeInOut(duration: 0.3), value: scene.lockStage)
    }
}

/// The date and time, where macOS has them.
struct LockClock: View {
    private static func text(_ d: Date, _ template: String) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: d)
    }
    var body: some View {
        TimelineView(.everyMinute) { t in
            VStack(spacing: -16) {
                Text(LockClock.text(t.date, "EEEdMMM").replacingOccurrences(of: ",", with: "")).font(.system(size: 26, weight: .semibold))
                // "j" follows the 12/24-hour setting; like macOS, no AM/PM.
                Text(LockClock.text(t.date, "jmm").replacingOccurrences(of: "[^0-9:.]", with: "", options: .regularExpression))
                    .font(.system(size: 139, weight: .bold).width(Font.Width(-0.11)))
            }
            .foregroundStyle(.white.opacity(0.88))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 90)
        }
    }
}

/// Shows the cover, the light and a small player while the Mac is locked.
///
/// Normal windows are hidden by the lock screen, so these are put in their own layers with the
/// window server's private space calls. macOS draws its clock, password field and backdrop as one
/// solid window, so nothing fits behind the clock: the cover goes on top, with its own clock, name and
/// picture. When someone types, it opens over the system's password field, and opens wider if that takes
/// long, in case the system has something to say. These windows never take the keyboard, so typing
/// always goes to the password field.
final class LockScreen {
    static let playerSize = CGSize(width: 330, height: 220)
    static let coverLevel = Int32(301), playerLevel = Int32(400)
    static private(set) var screensAsleep = false

    /// Any key, click or movement in the last few seconds. Only the time since the last event is read.
    static var someoneIsHere: Bool { test("lockTouch") || since(nil) < 8 }

    /// Someone is typing, so the password field has to show. Anything that is not clearly the pointer counts:
    /// rather show the field once too often than hide it from someone typing.
    static var someoneTypes: Bool {
        if test("lockType") { return true }
        let any = since(nil), pointer = [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .scrollWheel, .otherMouseDown].map(since).min()!
        if since(.keyDown) < 12 || any < pointer - 0.15 { typedAt = CACurrentMediaTime() - min(any, since(.keyDown)) }
        return CACurrentMediaTime() - typedAt < 12
    }
    private static var typedAt = -1e9
    private static func since(_ t: CGEventType?) -> Double { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: t ?? CGEventType(rawValue: ~0)!) }
    private static func test(_ name: String) -> Bool { UserDefaults.standard.bool(forKey: name) }        // -lockTouch YES, -lockType YES

    private let scene: Scene, renderer: Renderer
    private var locked = false
    private var windows: [NSWindow] = []
    private var views: [SceneView] = []
    private var timer: Timer?

    init(scene: Scene, renderer: Renderer) {
        self.scene = scene
        self.renderer = renderer
        let d = DistributedNotificationCenter.default()
        d.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.didLock() }
        if LockScreen.systemSaysLocked { didLock() }      // started while locked
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                LockScreen.screensAsleep = asleep
                self?.scene.onWake?()
            }
        }
        d.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.didUnlock()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.hide()
            self?.refresh()
        }
    }

    private static let started = Date()
    static var systemSaysLocked: Bool {
        let pretend = UserDefaults.standard.double(forKey: "unlockAfter")          // for testing: -unlockAfter <seconds>
        if pretend > 0, Date().timeIntervalSince(started) > pretend { return false }
        return (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    private func didLock() {
        locked = true
        scene.locked = true
        scene.onWake?()
        refresh()
        timer?.invalidate()
        let lockedAt = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            // The cover must never outlive the lock screen, even if the "unlocked" message gets lost.
            if !LockScreen.systemSaysLocked, Date().timeIntervalSince(lockedAt) > 3 { self?.didUnlock() } else { self?.showOrHide() }
        }
    }

    private func didUnlock() {
        locked = false
        scene.locked = false
        timer?.invalidate()
        refresh()
        scene.onWake?()
    }

    func refresh() {
        showOrHide()
        views.forEach { $0.wake() }
    }

    private func showOrHide() {
        let want = locked && scene.settings.enabled && scene.settings.lockScreen && scene.coverWanted && scene.desktopCover
        if want && windows.isEmpty { show() } else if !want && !windows.isEmpty { hide() }
    }

    private func show() {
        for (i, screen) in NSScreen.screens.enumerated() where !scene.settings.hiddenDisplays.contains(screen.key) {
            let w = make(screen.frame)
            w.ignoresMouseEvents = true
            let (root, v) = LockScreen.content(size: screen.frame.size, scene: scene, renderer: renderer, main: i == 0)
            w.contentView = root
            views.append(v)
            guard PrivateSpace.put(w, at: LockScreen.coverLevel) else { return hide() }
            if i == 0 {
                let p = make(NSRect(origin: NSPoint(x: screen.frame.minX + 28, y: screen.frame.minY + 28), size: LockScreen.playerSize))
                p.contentView = FirstClickView(rootView: LockPlayer(scene: scene))
                _ = PrivateSpace.put(p, at: LockScreen.playerLevel)
            }
        }
        for w in windows {
            w.alphaValue = 0
            NSAnimationContext.runAnimationGroup { $0.duration = 0.6; w.animator().alphaValue = 1 }
        }
    }

    static func content(size: CGSize, scene: Scene, renderer: Renderer, main: Bool, clock showClock: Bool = true) -> (NSView, SceneView) {
        let root = NSView(frame: NSRect(origin: .zero, size: size)), v = SceneView(scene: scene, renderer: renderer, role: .lock)
        v.frame = root.bounds
        root.addSubview(v)
        let lyrics = NSHostingView(rootView: LyricsView(state: scene.words, size: size))
        lyrics.frame = root.bounds.offsetBy(dx: 0, dy: -size.height * 0.03)
        root.addSubview(lyrics)
        let clock = NSHostingView(rootView: LockClock())
        clock.frame = NSRect(x: 0, y: size.height - 260, width: size.width, height: 260)
        if showClock { root.addSubview(clock) }
        if main {
            let who = NSHostingView(rootView: LockIdentity(scene: scene))
            who.frame = NSRect(x: (size.width - 420) / 2, y: 0, width: 420, height: 240)
            root.addSubview(who)
        }
        return (root, v)
    }

    private func make(_ frame: NSRect) -> NSWindow {
        let w = QuietPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        w.canBecomeVisibleWithoutLogin = true
        w.animationBehavior = .none
        w.level = .init(Int(CGShieldingWindowLevel()))
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        w.setFrame(frame, display: true)
        w.orderFrontRegardless()
        windows.append(w)
        return w
    }

    private func hide() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        views = []
    }

    private final class QuietPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
    private final class FirstClickView<V: View>: NSHostingView<V> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

/// The window server's own layers: 0 is the desktop and its apps, 300 is the lock screen.
enum PrivateSpace {
    private static let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static func f<T>(_ name: String, _: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: T.self) } }
    private static var spaces: [Int32: Int32] = [:]

    static func put(_ w: NSWindow, at level: Int32) -> Bool {
        guard let connect = f("SLSMainConnectionID", (@convention(c) () -> Int32).self),
              let create = f("SLSSpaceCreate", (@convention(c) (Int32, Int32, Int32) -> Int32).self),
              let raise = f("SLSSpaceSetAbsoluteLevel", (@convention(c) (Int32, Int32, Int32) -> Int32).self),
              let show = f("SLSShowSpaces", (@convention(c) (Int32, CFArray) -> Int32).self),
              let add = f("SLSSpaceAddWindowsAndRemoveFromSpaces", (@convention(c) (Int32, Int32, CFArray, Int32) -> Void).self)
        else { return false }
        let c = connect()
        let space = spaces[level] ?? create(c, 1, 0)
        guard space != 0 else { return false }
        if spaces[level] == nil {
            _ = raise(c, space, level)
            _ = show(c, [space] as CFArray)
            spaces[level] = space
        }
        add(c, space, [w.windowNumber] as CFArray, 7)
        return true
    }
}

enum SystemVolume {
    private static func device() -> AudioObjectID? {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var d = AudioObjectID(0), n = UInt32(MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &d) == noErr && d != 0 ? d : nil
    }
    private static var address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                            mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    static func get() -> Float? {
        guard let d = device() else { return nil }
        var v = Float32(0), n = UInt32(4)
        return AudioObjectGetPropertyData(d, &address, 0, nil, &n, &v) == noErr ? v : nil
    }
    static var muted: Bool {
        guard let d = device() else { return false }
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var v = UInt32(0), n = UInt32(4)
        return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr && v != 0
    }
    /// Headphones: Bluetooth (earphones mostly), or a wire in the headphone jack.
    static var headphones: Bool {
        guard let d = device() else { return false }
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var t = UInt32(0), n = UInt32(4)
        if AudioObjectGetPropertyData(d, &a, 0, nil, &n, &t) == noErr, t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE { return true }
        a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var source = UInt32(0); n = 4
        return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &source) == noErr && source == 0x6864_706E   // 'hdpn'
    }
    /// How loud the music is for whoever listens, 0 to 1. Headphones count the volume double: half volume in earphones
    /// is as loud as speakers turned all the way up, so at an ordinary earphone volume the light still follows the beat.
    static var loudness: Float {
        if muted { return 0 }
        let v = get() ?? 1
        return sqrt(min(1, headphones ? 2 * v : v))
    }

    static func set(_ v: Float) {
        guard let d = device() else { return }
        var v = Float32(min(1, max(0, v)))
        AudioObjectSetPropertyData(d, &address, 0, nil, 4, &v)
    }

    /// Calls `change` when the volume or mute changes, headphones go in or out, or another output is chosen: a drawing that has stopped (nothing
    /// moving) hears of it, so unmuting brings the light back. (While it draws, the scene reads the volume 4 times a second.)
    static func watch(_ change: @escaping () -> Void) {
        var output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var watched: AudioObjectID?
        let changed: AudioObjectPropertyListenerBlock = { _, _ in change() }
        var keys = [address, AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain),
                    AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)]
        func follow() {
            if let old = watched { for i in keys.indices { AudioObjectRemovePropertyListenerBlock(old, &keys[i], .main, changed) } }
            watched = device()
            if let d = watched { for i in keys.indices { AudioObjectAddPropertyListenerBlock(d, &keys[i], .main, changed) } }
        }
        follow()
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &output, .main) { _, _ in follow(); change() }
    }
}
