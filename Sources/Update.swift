import AppKit
import CryptoKit

/// Keeps Afterglow up to date from its GitHub releases (the only thing it asks GitHub, and only with "Check for updates
/// automatically" on, or when you ask). Each release's update.json is signed with Afterglow's own Ed25519 key
/// (tools/update-sign.swift) and nothing in it is used until that checks out. The download is checked again (size,
/// SHA-256, bundle id, version, code signature), unpacked beside the app, and swapped in while you're away (the screen
/// locked or asleep, and nothing playing) by a small helper that puts the old copy back if the new one doesn't come up.
/// The design is Tidewall's (its Sources/Update), without its patches and administrator installs.
///
/// Development builds (anything build.sh makes without RELEASE=1) never update themselves, and only they honour the
/// AFTERGLOW_UPDATE_* test variables: _FEED (another update.json, file: URLs allowed), _TESTKEY (another public key).
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle, checking, downloading(String), ready(String), current, failed(String), off(String)
        /// Out, but this copy can't replace itself (a folder it can't write to, or run from a disk image): download it.
        case blocked(String, String)
    }

    #if AFTERGLOW_DEV
    static let devBuild = true
    #else
    static let devBuild = false
    #endif
    static let env: [String: String] = devBuild ? ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("AFTERGLOW_UPDATE_") } : [:]
    /// The public half of the key the release workflow signs with. **Never change it**: every copy out there trusts
    /// only this one (and Tidewall's catalogue carries it, to check Afterglow before installing it).
    static let publicKey = "g+uEypoLKXNDWPkPU2MCXSPiDhfESRIHzcbn70FzKnQ="
    static var trustedKeys: [String] { [publicKey] + (env["AFTERGLOW_UPDATE_TESTKEY"].map { [$0] } ?? []) }
    static let feed = URL(string: env["AFTERGLOW_UPDATE_FEED"] ?? "https://github.com/Keshav-Madhav/afterglow/releases/latest/download/update.json")!
    static let releasesPage = URL(string: "https://github.com/Keshav-Madhav/afterglow/releases/latest")!
    private static var testFeed: Bool { env["AFTERGLOW_UPDATE_FEED"] != nil }

    /// GitHub only, over https (a test feed may use files).
    static func mayDownload(_ url: URL) -> Bool { (url.scheme == "https" && url.host == "github.com") || testFeed }

    @Published private(set) var state = State.idle
    /// For the panel checks: shows a state without asking GitHub.
    func pretend(_ s: State) { state = s }
    var version: String { Addon.version }
    /// Whether it may install now: the screen is locked or asleep, and nothing plays.
    var isAway: () -> Bool = { false }
    private(set) var justUpdated = CommandLine.arguments.contains("--updated-from")

    private var staged: URL?, stagedHash = "", stagedVersion: String?
    private var looking = false, installing = false
    private var timer: Timer?
    private let fm = FileManager.default
    private let settings = Settings.shared
    private let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("app.afterglow")
    private var alive: URL { caches.appendingPathComponent("update-alive") }
    private var result: URL { caches.appendingPathComponent("update-result") }
    /// Beside the app, so every step of the swap is a rename on one volume.
    private var work: URL { Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(".afterglow-update-\(getuid())") }

    /// Why updates are off altogether (nil: they're on).
    var off: String? {
        if Addon.isTestCopy { return "A test copy doesn’t update itself." }
        return Updater.devBuild && !Updater.testFeed ? "This is a development build; it doesn’t update itself." : nil
    }

    /// Why this copy can't replace itself (nil: it can).
    var cantInstall: String? {
        if Bundle.main.bundleURL.path.contains("/AppTranslocation/") { return "Move Afterglow to your Applications folder to get updates." }
        if !fm.isWritableFile(atPath: Bundle.main.bundleURL.deletingLastPathComponent().path) {
            return "Afterglow can’t replace itself in its folder."
        }
        return nil
    }

    // MARK: lifecycle

    func start() {
        if let why = off, Addon.isTestCopy { return state = .off(why) }      // (a test copy touches nothing of the real one's)
        readLastInstall()
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in self?.clearLeftovers() }
        if let why = off { return state = .off(why) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (Updater.testFeed ? 5 : 45)) { [weak self] in self?.check(manual: false) }
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.check(manual: false) }
        t.tolerance = 60
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let d = DistributedNotificationCenter.default()
        d.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.away() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.away()
        }
    }

    /// It's up and drawing: the helper that installed it may let go of the previous copy.
    func cameUp() {
        guard !Addon.isTestCopy else { return }
        try? fm.createDirectory(at: caches, withIntermediateDirectories: true)
        try? version.write(to: alive, atomically: true, encoding: .utf8)
        if justUpdated { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.readLastInstall() } }
    }

    private func readLastInstall() {
        guard let text = try? String(contentsOf: result, encoding: .utf8) else { return }
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
        if parts.count == 2, parts[0] != "ok" { recordFailure(parts[1]) }
        try? fm.removeItem(at: result)
    }

    /// Leftovers of an earlier update, once its helper is surely done with them.
    private func clearLeftovers() {
        guard staged == nil, (try? String(contentsOf: alive, encoding: .utf8)) == version else { return }
        try? fm.removeItem(at: work)
        try? fm.removeItem(at: alive)
    }

    private func recordFailure(_ v: String) {
        var failed = UserDefaults.standard.dictionary(forKey: "updateFailed") as? [String: Int] ?? [:]
        failed[v, default: 0] += 1
        UserDefaults.standard.set(failed, forKey: "updateFailed")
    }

    /// A version that failed to install twice waits for a newer one (once could be bad luck).
    private func hasFailed(_ v: String) -> Bool { ((UserDefaults.standard.dictionary(forKey: "updateFailed") as? [String: Int])?[v] ?? 0) > 1 }

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    // MARK: checking

    /// manual: asked for (the panel, or Tidewall's "Check for updates"): says what it found, and checks even with
    /// automatic checks off.
    func check(manual: Bool) {
        if let why = off {
            state = .off(why)
            if manual { tell("Updates are off", why) }
            return
        }
        switch state {
        case .checking, .downloading: return
        default: break
        }
        guard !looking, manual || settings.autoUpdate else { return }
        looking = true
        if stagedVersion == nil { state = .checking }
        var request = URLRequest(url: Updater.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Afterglow/\(version)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async { self?.received(data, response, error, manual: manual) }
        }.resume()
    }

    private func received(_ data: Data?, _ response: URLResponse?, _ error: Error?, manual: Bool) {
        looking = false
        let code = (response as? HTTPURLResponse)?.statusCode ?? (Updater.testFeed && error == nil ? 200 : 0)
        guard error == nil, code == 200, let data, let feed = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let release = Release(feed: feed) else {
            let why = error?.localizedDescription ?? (code == 404 ? "no update information was found" : code == 200 ? "the update information couldn’t be read" : "GitHub answered \(code)")
            return fail(why, manual: manual, title: "Couldn’t check for updates")
        }
        // nothing in the feed is trusted until its signature checks out (the zip is checked again once it's here)
        guard release.isSigned(by: Updater.trustedKeys) else {
            return fail("the update information isn’t signed by Afterglow", manual: manual, title: "Couldn’t check for updates")
        }
        let v = release.version, os = ProcessInfo.processInfo.operatingSystemVersion
        if let have = stagedVersion, !Updater.newer(v, than: have), keepStaged(manual: manual) { return }
        guard Updater.newer(v, than: version) else {
            state = .current
            if manual { tell("Afterglow is up to date", "You have version \(version), the newest.") }
            return
        }
        guard !Updater.newer(release.minOS, than: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)") else {
            return fail("Afterglow \(v) needs macOS \(release.minOS)", manual: manual, title: "Afterglow \(v) needs macOS \(release.minOS)")
        }
        guard Updater.mayDownload(release.url) else { return fail("the update isn’t on GitHub", manual: manual, title: "Couldn’t check for updates") }
        if let why = cantInstall {
            state = .blocked(v, why)
            if manual { tell("Afterglow \(v) is available", "\(why) Download it from GitHub.") }
            return
        }
        if !manual && hasFailed(v) {
            if !keepStaged(manual: false) { state = .failed("\(v) didn’t install twice; waiting for a newer one") }
            return
        }
        if manual { tell("Afterglow \(v) is available", "It’s downloading now, and installs itself the next time you’re away (or choose “Restart to Update” in its panel).") }
        download(release)
    }

    private func fail(_ why: String, manual: Bool, title: String) {
        if keepStaged(manual: manual) { return }
        state = .failed(why)
        if manual { tell(title, "\(why.prefix(1).uppercased() + why.dropFirst()). You have version \(version).") }
    }

    /// Nothing newer to fetch, or fetching it failed: an update already waiting stays on offer.
    private func keepStaged(manual: Bool) -> Bool {
        guard let v = stagedVersion, staged != nil else { return false }
        state = .ready(v)
        if manual { tell("Afterglow \(v) is ready", "Choose “Restart to Update” in its panel, or it installs itself the next time you’re away.") }
        return true
    }

    // MARK: downloading

    private func download(_ release: Release) {
        let v = release.version
        state = .downloading(v)
        URLSession.shared.downloadTask(with: release.url) { [weak self] file, response, error in
            guard let self else { return }
            let ok = file != nil && error == nil && ((response as? HTTPURLResponse)?.statusCode == 200 || Updater.testFeed)
            let outcome = ok ? self.stage(file!, release) : .failure(Failure(error?.localizedDescription ?? "download failed"))
            DispatchQueue.main.async {
                switch outcome {
                case .success(let (app, hash)):
                    if let older = self.staged, older != app { try? self.fm.removeItem(at: older.deletingLastPathComponent()) }
                    (self.staged, self.stagedHash, self.stagedVersion) = (app, hash, v)
                    self.state = .ready(v)
                    self.away()
                case .failure(let why):
                    if !self.keepStaged(manual: false) { self.state = .failed("\(why)") }
                }
            }
        }.resume()
    }

    /// Checks the zip and unpacks it beside the app (off the main thread). The app and its code-signature hash.
    private func stage(_ zip: URL, _ release: Release) -> Result<(URL, String), Failure> {
        let v = release.version
        guard (try? fm.attributesOfItem(atPath: zip.path))?[.size] as? Int == release.size else { return .failure(Failure("size mismatch")) }
        guard Updater.sha256(of: zip) == release.sha.lowercased() else { return .failure(Failure("checksum mismatch")) }
        let stage = work.appendingPathComponent(v)
        try? fm.removeItem(at: stage)
        try? fm.createDirectory(at: stage, withIntermediateDirectories: true)
        guard Updater.run("/usr/bin/ditto", ["-x", "-k", zip.path, stage.path]).status == 0 else { return .failure(Failure("couldn’t unpack the update")) }
        let app = stage.appendingPathComponent("Afterglow.app")
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == "app.afterglow", info?["CFBundleShortVersionString"] as? String == v else {
            return .failure(Failure("the update isn’t Afterglow \(v)"))
        }
        Updater.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
        guard let hash = Updater.codeHash(app) else { return .failure(Failure("the update’s code signature is broken")) }
        return .success((app, hash))
    }

    // MARK: installing

    /// Installs a waiting update if updates are automatic and you're away.
    func away() {
        guard case .ready(let v) = state, settings.autoUpdate, cantInstall == nil, !hasFailed(v), isAway() else { return }
        install()
    }

    /// Quits, and a helper swaps the new copy in and opens it. If it doesn't come up within 3 minutes the helper puts
    /// this copy back and opens it again.
    func install() {
        if case .blocked = state {
            NSWorkspace.shared.open(Updater.releasesPage)
            return
        }
        guard case .ready(let v) = state, let new = staged, !installing else { return }
        installing = true
        let expected = stagedHash
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // it may have waited for hours: make sure it's exactly what was checked
            let intact = !expected.isEmpty && Updater.codeHash(new) == expected
            DispatchQueue.main.async { self?.swapIn(new, v, intact: intact) }
        }
    }

    private func swapIn(_ new: URL, _ v: String, intact: Bool) {
        installing = false
        guard intact else {
            (staged, stagedVersion) = (nil, nil)
            try? fm.removeItem(at: work)
            state = .failed("the downloaded update changed; it will be fetched again")
            return
        }
        guard case .ready(v) = state, staged == new else { return }
        try? fm.createDirectory(at: caches, withIntermediateDirectories: true)
        let script = Updater.installScript(app: Bundle.main.bundleURL, new: new, previous: work.appendingPathComponent("previous.app"), alive: alive,
                                           result: result, version: v, hash: stagedHash, from: version)
        guard Updater.spawnDetached(script) else { return state = .failed("couldn’t start the installer") }
        NSApp.terminate(nil)
    }

    /// The helper: waits for this process to end, swaps the copies by renaming, opens the new one, and waits for it to
    /// say it's up (`alive`); if it doesn't, it stops it and puts the previous copy back. The outcome goes in `result`.
    /// (`pid`, `waits` and `opener` are for --check update, which runs it on copies without opening anything.)
    static func installScript(app: URL, new: URL, previous: URL, alive: URL, result: URL, version: String, hash: String, from: String,
                              pid: Int32 = getpid(), waits: Int = 900, opener: String = "/usr/bin/open") -> String {
        let q = shQuote
        return """
        APP=\(q(app.path)); NEW=\(q(new.path)); PREV=\(q(previous.path)); OK=\(q(alive.path)); RES=\(q(result.path))
        V=\(q(version)); HASH=\(q(hash)); MYUID=\(getuid()); EXE="$APP/Contents/MacOS/Afterglow"
        launch() { \(opener) "$APP" --args --updated-from \(q(from)); }
        report() { echo "$1" > "$RES"; }
        stop() { for sig in TERM TERM TERM KILL; do ps=""
            for p in $(pgrep -U "$MYUID" -x Afterglow); do [ "$(ps -o comm= -p "$p" 2>/dev/null)" = "$EXE" ] && ps="$ps $p"; done
            [ -z "$ps" ] && return 0; kill -$sig $ps 2>/dev/null; sleep 1; done; }
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        if [ "$(/usr/bin/codesign -dv --verbose=4 "$NEW" 2>&1 | grep '^CDHash=')" != "$HASH" ]; then report "failed $V"; launch; exit 0; fi
        rm -rf "$PREV"; rm -f "$OK"
        if ! mv "$APP" "$PREV"; then report "failed $V"; launch; exit 0; fi
        if ! mv "$NEW" "$APP"; then mv "$PREV" "$APP"; report "failed $V"; launch; exit 0; fi
        launch
        i=0; while [ $i -lt \(waits) ]; do
          if [ "$(cat "$OK" 2>/dev/null)" = "$V" ]; then rm -rf "$PREV"; report "ok $V"; exit 0; fi
          sleep 0.2; i=$((i+1)); done
        stop
        outcome="rollbackfailed"
        if mv "$APP" "$APP.failed"; then
          if mv "$PREV" "$APP"; then rm -rf "$APP.failed"; outcome="rolledback"; else mv "$APP.failed" "$APP"; fi
        fi
        report "$outcome $V"; launch
        """
    }

    private func tell(_ title: String, _ body: String) {
        if Addon.isTestCopy { return Addon.log("[update] \(title): \(body)") }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.runModal()
    }

    // MARK: tools

    static func sha256(of file: URL) -> String? {
        guard let h = FileHandle(forReadingAtPath: file.path) else { return nil }
        var hasher = SHA256()
        while case let chunk = h.readData(ofLength: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        try? h.close()
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The bundle's code-directory hash if its signature (which seals every file in it) verifies; nil if not.
    static func codeHash(_ app: URL) -> String? {
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]).status == 0 else { return nil }
        return run("/usr/bin/codesign", ["-dv", "--verbose=4", app.path]).output.split(separator: "\n").first { $0.hasPrefix("CDHash=") }.map(String.init)
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.standardOutput = pipe
        p.standardError = pipe
        guard (try? p.run()) != nil else { return (-1, "") }
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: out, as: UTF8.self))
    }

    /// A /bin/sh script that outlives this process: a session of its own and a clean environment.
    static func spawnDetached(_ script: String) -> Bool {
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
        var pid: pid_t = 0
        let argv: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sh"), strdup("-c"), strdup(script), nil]
        let envp: [UnsafeMutablePointer<CChar>?] = ["PATH=/usr/bin:/bin:/usr/sbin:/sbin", "HOME=\(NSHomeDirectory())", "USER=\(NSUserName())",
                                                    "TMPDIR=\(NSTemporaryDirectory())"].map { (e: String) in strdup(e) } + [nil]
        let rc = posix_spawn(&pid, "/bin/sh", nil, &attr, argv, envp)
        posix_spawnattr_destroy(&attr)
        argv.forEach { free($0) }
        envp.forEach { free($0) }
        return rc == 0
    }

    static func shQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

/// A release as update.json describes it. Nothing in it may be acted on until `isSigned`.
struct Release {
    let version, sha, minOS, notes: String
    let url: URL
    let size: Int
    let signature: Data

    init?(feed: [String: Any]) {
        guard let version = feed["version"] as? String, let u = feed["url"] as? String, let url = URL(string: u),
              let sha = feed["sha256"] as? String, let signature = (feed["signature"] as? String).flatMap({ Data(base64Encoded: $0) }),
              let size = (feed["size"] as? NSNumber)?.intValue, let minOS = feed["minimumSystemVersion"] as? String,
              let notes = feed["notes"] as? String else { return nil }
        (self.version, self.url, self.sha, self.signature, self.size, self.minOS, self.notes) = (version, url, sha, signature, size, minOS, notes)
    }

    /// What the signature covers (tools/update-sign.swift makes the same): every field the app acts on, after a line
    /// that says what it is, so nothing signed for another purpose passes.
    static func message(version: String, sha: String, size: Int, minOS: String, notes: String) -> Data {
        let n = SHA256.hash(data: Data(notes.utf8)).map { String(format: "%02x", $0) }.joined()
        return Data("afterglow-update-v1\n\(version)\n\(sha.lowercased())\n\(size)\n\(minOS)\n\(n)".utf8)
    }

    func isSigned(by keys: [String]) -> Bool {
        let m = Release.message(version: version, sha: sha, size: size, minOS: minOS, notes: notes)
        return keys.contains { key in
            (Data(base64Encoded: key).flatMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0) })?.isValidSignature(signature, for: m) ?? false
        }
    }
}
