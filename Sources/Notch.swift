import AppKit
import simd

/// Where the light has to go around something at the top of a screen: the camera notch, or
/// Vorssaint's island while it is open over it. Follows the island as it grows and shrinks.
final class NotchWatcher {
    private static let island = UserDefaults.standard.string(forKey: "islandApp") ?? "com.vorssaint.utils"     // another app only for testing
    private let screen: NSScreen
    private let camera: CGRect?                     // in points from the top left of the screen
    private var target: CGRect?, lastLook = 0.0
    private var x = Spring(13), bottom = Spring(13), half = Spring(13), radius = Spring(13)
    private var open = Spring(16)
    private(set) var openness: Float = 0            // 1 = an island is open, not just resting over the camera
    private var placed = false

    init(screen: NSScreen) {
        self.screen = screen
        if screen.safeAreaInsets.top > 0, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            camera = CGRect(x: l.maxX - screen.frame.minX, y: 0, width: r.minX - l.maxX, height: screen.safeAreaInsets.top)
        } else { camera = nil }
        target = camera
    }

    /// Centre x, bottom edge, half width, corner radius. Half width 0 means nothing is there.
    func update(now: Double, dt: Float, locked: Bool) -> SIMD4<Float> {
        if now - lastLook > 1.0 / 20 {
            lastLook = now
            target = (locked ? nil : islandRect()) ?? camera
        }
        openness = min(1, max(0, open.step((target?.height ?? 0) > 90 ? 1 : 0, dt)))
        guard let t = target else {
            placed = false
            return .zero
        }
        let goal = SIMD4(Float(t.midX), Float(t.maxY), Float(t.width / 2), Float(min(28, t.height * 0.34)))
        if !placed {
            placed = true
            x.jump(goal.x); bottom.jump(goal.y); half.jump(goal.z); radius.jump(goal.w)
        }
        return SIMD4(x.step(goal.x, dt), bottom.step(goal.y, dt), half.step(goal.z, dt), radius.step(goal.w, dt))
    }

    private static var ids: [CGWindowID] = [], idsAt = 0.0, pid: pid_t?
    private static var described: (at: Double, windows: [[String: Any]]) = (-1, [])

    /// Where Vorssaint's round buttons are, from its settings.
    private static var buttons: (sides: Bool, bottom: Bool) = (false, false)
    private static func readButtons() {
        struct Layout: Decodable { struct Button: Decodable { let side: String? }; let buttons: [Button]? }
        guard let d = UserDefaults(suiteName: island)?.data(forKey: "notchQuickAccessLayout"), let l = try? JSONDecoder().decode(Layout.self, from: d) else { return buttons = (false, false) }
        let sides = Set((l.buttons ?? []).compactMap(\.side))
        buttons = (sides.contains("left") || sides.contains("right"), sides.contains("bottom"))
    }

    /// Window positions need no permission; nothing inside the windows is read.
    private func islandRect() -> CGRect? {
        let now = CACurrentMediaTime()
        if now - NotchWatcher.idsAt > 1 {                  // looking for its windows is slow, re-reading known ones is not
            NotchWatcher.idsAt = now
            NotchWatcher.pid = NSRunningApplication.runningApplications(withBundleIdentifier: NotchWatcher.island).first?.processIdentifier
            NotchWatcher.ids = []
            NotchWatcher.readButtons()
            if let pid = NotchWatcher.pid, let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] {
                NotchWatcher.ids = all.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid && ($0[kCGWindowLayer as String] as? Int ?? 0) >= 3 }
                    .compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
            }
        }
        guard !NotchWatcher.ids.isEmpty else { return nil }
        // Every screen asks 20 times a second; one answer serves them all.
        if now - NotchWatcher.described.at > 0.04 {
            var pointers = NotchWatcher.ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
            let list = CFArrayCreate(nil, &pointers, pointers.count, nil)
            NotchWatcher.described = (now, list.flatMap { CGWindowListCreateDescriptionFromArray($0) as? [[String: Any]] } ?? [])
        }
        let windows = NotchWatcher.described.windows
        let top = (NSScreen.screens.first?.frame.maxY ?? 0) - screen.frame.maxY      // this screen's top in window coordinates
        var best: CGRect?
        for w in windows {
            guard w[kCGWindowIsOnscreen as String] as? Bool == true, (w[kCGWindowAlpha as String] as? Double ?? 0) > 0.05,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { continue }
            let local = r.offsetBy(dx: -screen.frame.minX, dy: -top)
            let middle = camera?.midX ?? screen.frame.width / 2
            guard abs(local.minY) < 12, local.height >= 16, local.width >= 60, local.minX < middle, local.maxX > middle,
                  local.maxX <= screen.frame.width + 1, local.minX >= -1 else { continue }
            if local.width * local.height > (best?.width ?? 0) * (best?.height ?? 0) { best = local }
        }
        guard var r = best else { return nil }
        // Open, the window also has room for round buttons beside and below the island.
        if r.height > 90, NotchWatcher.buttons.sides || NotchWatcher.buttons.bottom {
            r = CGRect(x: r.minX + 72, y: r.minY, width: r.width - 144, height: r.height - (NotchWatcher.buttons.bottom ? 72 : 0))
        }
        // Vorssaint flares its top corners outward by this much; the body is narrower than the window.
        let body = r.insetBy(dx: min(14, r.height * 0.19), dy: 0)
        guard let c = camera else { return body }
        return body.union(c)                                // never less than the camera itself
    }
}

/// Moves toward its goal without ever jerking: both the value and its speed stay continuous.
struct Spring {
    private(set) var value: Float = 0
    private var speed: Float = 0
    private let w: Float                                    // how quick it is; about 2.5/w seconds to arrive
    init(_ w: Float) { self.w = w }

    mutating func jump(_ v: Float) { value = v; speed = 0 }
    mutating func push(_ v: Float) { speed += v * w * 2.718 }   // a push of 1 peaks at 1, 1/w seconds later
    @discardableResult mutating func step(_ goal: Float, _ dt: Float) -> Float {
        // Exact solution of a critically damped spring, so it is the same at 30, 60 or 120 fps.
        let e = exp(-w * dt), off = value - goal, k = speed + w * off
        value = goal + (off + k * dt) * e
        speed = (speed - w * k * dt) * e
        // It only comes closer and closer: once the rest can't be seen (a 40th of one step of 8-bit colour), it arrives,
        // so the picture is exactly still and drawing can stop.
        if abs(value - goal) < 1e-4, abs(speed) < 1e-3 { value = goal; speed = 0 }
        return value
    }
}
