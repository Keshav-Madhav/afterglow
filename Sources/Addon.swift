import AppKit
import Combine

/// Afterglow as a Tidewall add-on (Tidewall's docs/ADDONS.md). Tidewall draws Afterglow's page from
/// Resources/TidewallAddon.json and changes its settings through these distributed notifications; Afterglow stays the
/// only one that writes them. Without Tidewall none of this does anything.
///
/// - `app.tidewall.addon.hello` {pid, menuBar: {id: "tidewall" or "both"}}: Tidewall runs; answered with the state.
/// - `app.tidewall.addon.set` {id, key, value}: one setting, checked, applied live and saved.
/// - `app.tidewall.addon.action` {id, action, anchor?}: open (the panel, dropped from `anchor`, the screen rect of
///   Tidewall's menu-bar button), fullscreen (Full Screen on the display with the pointer, or closes it; the manifest's
///   `actions` names it for Tidewall's menu), checkUpdate, quit.
/// - `app.tidewall.addon.state` {id, pid, version, values, menuHidden}: at launch, after every change, per hello.
/// - `app.tidewall.addon.request` {id, request: "openPanel"}: opened again (Finder, Spotlight) while its icon is in
///   Tidewall's menu: Tidewall answers with `open` and the anchor of its menu-bar button.
///
/// Any app on this Mac can read these notices, so nothing in them ever says what's playing: only settings.
///
/// While Tidewall's menu carries Afterglow's controls ("tidewall"), Afterglow's own icon hides. It comes back the
/// moment Tidewall ends (a kernel process watch: macOS posts no notice when a menu-bar app quits or crashes), and when
/// no hello has come for 150 s.
final class Addon: NSObject, ObservableObject {
    /// "afterglow". A test copy is started with another (`-addonID testglow`): it answers only to that, keeps its own
    /// settings (Settings.scratch) and tells nothing to the real Tidewall, so a test never reaches the real Afterglow.
    static let id = UserDefaults.standard.string(forKey: "addonID") ?? "afterglow"
    static var isTestCopy: Bool { id != "afterglow" }
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    /// The actions it takes (`app.tidewall.addon.action`). The manifest's `actions` may name only these.
    static let actions = ["open", "fullscreen", "checkUpdate", "quit"]

    enum Name {
        static let hello = Notification.Name("app.tidewall.addon.hello")
        static let set = Notification.Name("app.tidewall.addon.set")
        static let action = Notification.Name("app.tidewall.addon.action")
        static let state = Notification.Name("app.tidewall.addon.state")
        static let request = Notification.Name("app.tidewall.addon.request")
    }

    /// Tidewall's menu carries the controls, so the icon is hidden.
    @Published private(set) var governed = false
    var onGoverned: ((Bool) -> Void)?
    var onOpen: ((NSRect?) -> Void)?
    var onCheckUpdate: (() -> Void)?
    var onFullScreen: (() -> Void)?
    var onQuit: () -> Void = { NSApp.terminate(nil) }

    private let settings: Settings
    private var tidewall: pid_t = 0
    private var exitWatch: DispatchSourceProcess?
    private var silence: Timer?
    private var posting = false
    private var bag = Set<AnyCancellable>()
    /// How long Tidewall may stay silent before the icon comes back (`-helloTimeout <seconds>` for tests).
    private let patience: TimeInterval = {
        let t = UserDefaults.standard.double(forKey: "helloTimeout")
        return t > 0 ? t : 150
    }()

    init(settings: Settings = .shared) {
        self.settings = settings
        super.init()
    }

    func start() {
        let d = DistributedNotificationCenter.default()
        // .deliverImmediately: AppKit holds notices back from an app that isn't active, and both apps almost never are
        d.addObserver(self, selector: #selector(hello(_:)), name: Name.hello, object: nil, suspensionBehavior: .deliverImmediately)
        d.addObserver(self, selector: #selector(set(_:)), name: Name.set, object: nil, suspensionBehavior: .deliverImmediately)
        d.addObserver(self, selector: #selector(action(_:)), name: Name.action, object: nil, suspensionBehavior: .deliverImmediately)
        settings.objectWillChange.sink { [weak self] in self?.changed() }.store(in: &bag)
        post()
    }

    // MARK: from Tidewall

    @objc private func hello(_ n: Notification) {
        guard let info = n.userInfo, let pid = (info["pid"] as? NSNumber)?.int32Value, pid > 0 else { return }
        let mode = (info["menuBar"] as? [String: Any])?[Addon.id] as? String
        // A Tidewall that names no mode for this add-on doesn't know it, and its menu has no controls for it. From the
        // Tidewall it follows, that means the icon is needed again; from another one (an older version, a test copy
        // running beside the real one) it isn't addressed to this add-on at all.
        guard mode != nil || pid == tidewall else { return Addon.log("[addon] hello from \(pid), not for \(Addon.id)") }
        Addon.log("[addon] hello from \(pid): \(mode ?? "no mode")")
        follow(pid)
        silence?.invalidate()
        let t = Timer(timeInterval: patience, repeats: false) { [weak self] _ in
            Addon.log("[addon] no hello for \(Int(self?.patience ?? 0)) s")
            self?.govern(false)
        }
        t.tolerance = min(5, patience / 10)
        RunLoop.main.add(t, forMode: .common)
        silence = t
        govern(mode == "tidewall" && Addon.alive(pid), post: false)
        post()
    }

    @objc private func set(_ n: Notification) {
        guard let info = n.userInfo, info["id"] as? String == Addon.id, let key = info["key"] as? String, let value = info["value"] else { return }
        let ok = settings.apply(key, value)
        Addon.log("[addon] set \(key): \(ok ? "applied" : "ignored")")
        changed()                           // either way the state goes back, so Tidewall shows what was really kept
    }

    @objc private func action(_ n: Notification) {
        guard let info = n.userInfo, info["id"] as? String == Addon.id, let what = info["action"] as? String else { return }
        Addon.log("[addon] action \(what)")
        switch what {
        case "open": onOpen?(Addon.rect(info["anchor"]))
        case "fullscreen": onFullScreen?()
        case "checkUpdate": onCheckUpdate?()
        case "quit": onQuit()
        default: break
        }
    }

    // MARK: Tidewall's process

    /// Watches Tidewall's process, so the icon comes back the moment it ends.
    private func follow(_ pid: pid_t) {
        guard pid != tidewall || exitWatch == nil else { return }
        exitWatch?.cancel()
        tidewall = pid
        let s = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        s.setEventHandler { [weak self] in self?.ended(pid) }
        s.resume()
        exitWatch = s
        if !Addon.alive(pid) { ended(pid) }                 // (it ended before the watch began)
    }

    private func ended(_ pid: pid_t) {
        guard pid == tidewall else { return }
        Addon.log("[addon] Tidewall (\(pid)) ended")
        exitWatch?.cancel()
        exitWatch = nil
        tidewall = 0
        silence?.invalidate()
        govern(false)
    }

    private func govern(_ on: Bool, post again: Bool = true) {
        guard on != governed else { return }
        governed = on
        onGoverned?(on)
        if again { post() }
    }

    /// Asks Tidewall for something only it can give (openPanel: send `open` with your button's anchor).
    func request(_ what: String) {
        Addon.log("[addon] request \(what)")
        DistributedNotificationCenter.default().postNotificationName(Name.request, object: nil, userInfo: ["id": Addon.id, "request": what],
                                                                     deliverImmediately: true)
    }

    /// For the panel checks: governed without a Tidewall.
    func pretend(governed on: Bool) { governed = on }

    static func alive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    // MARK: to Tidewall

    /// A setting changed (from anywhere): the state goes out once the change is made, once for a burst of them (a
    /// slider being dragged).
    private func changed() {
        guard !posting else { return }
        posting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.posting = false
            self?.post()
        }
    }

    func post() {
        let info: [String: Any] = ["id": Addon.id, "pid": Int(getpid()), "version": Addon.version, "values": settings.wireValues, "menuHidden": governed]
        DistributedNotificationCenter.default().postNotificationName(Name.state, object: nil, userInfo: info, deliverImmediately: true)
    }

    /// [x, y, w, h] in AppKit screen coordinates; nil for anything else.
    static func rect(_ v: Any?) -> NSRect? {
        guard let a = v as? [NSNumber], a.count == 4 else { return nil }
        let n = a.map(\.doubleValue)
        guard n.allSatisfy({ $0.isFinite && abs($0) < 100_000 }), n[2] >= 0, n[3] >= 0 else { return nil }
        return NSRect(x: n[0], y: n[1], width: n[2], height: n[3])
    }

    /// What a test copy is doing, for the test that runs it (the real copy says nothing).
    static func log(_ s: String) {
        guard isTestCopy else { return }
        print(s)
        fflush(stdout)
    }
}

/// Tidewall, as the panel needs to know it: not here, installed, or running. Looked at when the panel opens.
final class Neighbour: ObservableObject {
    enum Presence { case absent, installed, running }
    static let tidewallID = "app.tidewall"
    static let site = URL(string: "https://tidewall.keshav-madhav.com")!
    @Published private(set) var tidewall = Presence.absent
    /// Set by the panel checks: no looking at this Mac.
    var pretend: Presence?

    func look() {
        let now: Presence = pretend ?? (!NSRunningApplication.runningApplications(withBundleIdentifier: Neighbour.tidewallID).isEmpty ? .running
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: Neighbour.tidewallID) != nil ? .installed : .absent)
        if now != tidewall { tidewall = now }
    }

    /// Asks Tidewall to show Afterglow's page in its Settings window. A running Tidewall is asked with the notice it
    /// answers when it's opened a second time (it shows its window; the page in userInfo is for a Tidewall that reads
    /// it); one that isn't running is opened (`open -b app.tidewall`), and shows its window by itself.
    func openTidewall() {
        guard !Addon.isTestCopy else { return }
        let page: [String: Any] = ["page": "addons", "id": Addon.id]
        func ask() {
            DistributedNotificationCenter.default().postNotificationName(.init("app.tidewall.show"), object: nil, userInfo: page, deliverImmediately: true)
        }
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: Neighbour.tidewallID).first {
            NSApp.yieldActivation(to: running)
            return ask()
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Neighbour.tidewallID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { app, _ in
            guard app != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { ask() }       // once it listens
        }
    }

    func openSite() { NSWorkspace.shared.open(Neighbour.site) }
}
