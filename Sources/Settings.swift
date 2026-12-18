import AppKit
import Combine
import SwiftUI

enum Motion: String, CaseIterable, Identifiable {
    case music = "Music", flow = "Flow", still = "Still"
    var id: String { rawValue }
}

enum LyricsStyle: String, CaseIterable, Identifiable {
    case words = "Words", lines = "Lines", path = "Path", stars = "Stars", web = "Web", wall = "Wall", stack = "Stack", code = "Code", chat = "Chat"
    case shuffle = "Shuffle"
    var id: String { rawValue }

    /// Shuffle gives every song one style, always the same for that song.
    func chosen(for song: String) -> LyricsStyle {
        guard self == .shuffle else { return self }
        let all = LyricsStyle.allCases.filter { $0 != .shuffle }
        return all[Int(song.unicodeScalars.reduce(UInt32(7)) { $0 &* 31 &+ $1.value } % UInt32(all.count))]
    }
}

/// How heavy the lyrics are set: Bold is each style as designed, the others step its weight down.
enum LyricsWeight: String, CaseIterable, Identifiable {
    case bold = "Bold", regular = "Regular", light = "Light"
    var id: String { rawValue }
}

/// How much the lyrics move: Lively is each style as designed, Calm softens every landing, slam and sway, Still lets
/// words simply fade in.
enum LyricsMotion: String, CaseIterable, Identifiable {
    case lively = "Lively", calm = "Calm", still = "Still"
    var id: String { rawValue }
}

final class Settings: ObservableObject {
    static let shared = Settings()
    private let store = Settings.scratch.flatMap { UserDefaults(suiteName: $0) } ?? .standard

    /// Where a test keeps its settings instead of yours: a test copy (`-addonID` other than afterglow) and the offline
    /// checks have a domain of their own, so no test can change the real ones. nil: the app's own.
    static let scratch: String? = {
        let id = UserDefaults.standard.string(forKey: "addonID") ?? "afterglow"
        if id != "afterglow" { return "app.afterglow.test-" + id }
        let a = CommandLine.arguments
        return a.contains("--check") && !a.contains("settings") ? "app.afterglow.check" : nil
    }()

    static let defaults: [String: Any] = [
        "enabled": true, "showCover": true, "onlineCovers": true, "lyrics": true, "lyricsLead": 0.0, "lyricsSpeed": 0.0, "lyricsStyle": LyricsStyle.words.rawValue,
        "lyricsSize": 1.0, "lyricsWeight": LyricsWeight.bold.rawValue, "lyricsMotion": LyricsMotion.lively.rawValue, "showTitle": true, "keepCover": false, "aboveWindows": false, "lockScreen": true, "keepAwake": false,
        "motion": Motion.music.rawValue, "thickness": 26.0, "glow": 0.6, "reactivity": 0.6, "travel": 0.5, "brightness": 0.85,
        "ownColors": false, "colorA": [0.66, 0.27, 1.0], "colorB": [0.16, 0.22, 1.0], "hiddenDisplays": [String](),
    ]

    @Published var enabled: Bool { didSet { store.set(enabled, forKey: "enabled") } }
    @Published var showCover: Bool { didSet { store.set(showCover, forKey: "showCover") } }
    @Published var onlineCovers: Bool { didSet { store.set(onlineCovers, forKey: "onlineCovers") } }
    @Published var lyrics: Bool { didSet { store.set(lyrics, forKey: "lyrics") } }
    @Published var lyricsStyle: LyricsStyle { didSet { store.set(lyricsStyle.rawValue, forKey: "lyricsStyle") } }
    /// How quickly the words of a line follow each other: -1 slower to 1 quicker.
    @Published var lyricsSpeed: Double { didSet { store.set(lyricsSpeed, forKey: "lyricsSpeed") } }
    /// Seconds the words come earlier (+) or later (-) than the database says.
    @Published var lyricsLead: Double { didSet { store.set(lyricsLead, forKey: "lyricsLead") } }
    /// The lyrics' size against each style's own, 0.6 to 1.5.
    @Published var lyricsSize: Double { didSet { store.set(lyricsSize, forKey: "lyricsSize") } }
    @Published var lyricsWeight: LyricsWeight { didSet { store.set(lyricsWeight.rawValue, forKey: "lyricsWeight") } }
    @Published var lyricsMotion: LyricsMotion { didSet { store.set(lyricsMotion.rawValue, forKey: "lyricsMotion") } }
    @Published var showTitle: Bool { didSet { store.set(showTitle, forKey: "showTitle") } }
    @Published var keepCover: Bool { didSet { store.set(keepCover, forKey: "keepCover") } }
    @Published var aboveWindows: Bool { didSet { store.set(aboveWindows, forKey: "aboveWindows") } }
    @Published var lockScreen: Bool { didSet { store.set(lockScreen, forKey: "lockScreen") } }
    @Published var keepAwake: Bool { didSet { store.set(keepAwake, forKey: "keepAwake") } }
    @Published var motion: Motion { didSet { store.set(motion.rawValue, forKey: "motion") } }
    @Published var thickness: Double { didSet { store.set(thickness, forKey: "thickness") } }
    @Published var glow: Double { didSet { store.set(glow, forKey: "glow") } }
    @Published var travel: Double { didSet { store.set(travel, forKey: "travel") } }
    @Published var reactivity: Double { didSet { store.set(reactivity, forKey: "reactivity") } }
    @Published var brightness: Double { didSet { store.set(brightness, forKey: "brightness") } }
    @Published var ownColors: Bool { didSet { store.set(ownColors, forKey: "ownColors") } }
    @Published var colorA: Color { didSet { save(colorA, "colorA") } }
    @Published var colorB: Color { didSet { save(colorB, "colorB") } }
    @Published var hiddenDisplays: Set<String> { didSet { store.set(Array(hiddenDisplays), forKey: "hiddenDisplays") } }

    private init() {
        if Settings.scratch == nil, Bundle.main.bundleIdentifier == "app.afterglow" {
            SettingsMove.run(from: "local.afterglow", to: "app.afterglow", keys: Array(Settings.defaults.keys))
        }
        store.register(defaults: Settings.defaults)
        enabled = store.bool(forKey: "enabled")
        showCover = store.bool(forKey: "showCover")
        onlineCovers = store.bool(forKey: "onlineCovers")
        lyrics = store.bool(forKey: "lyrics")
        lyricsStyle = LyricsStyle(rawValue: store.string(forKey: "lyricsStyle") ?? "") ?? .words
        lyricsSpeed = store.double(forKey: "lyricsSpeed")
        lyricsLead = store.double(forKey: "lyricsLead")
        lyricsSize = min(1.5, max(0.6, store.double(forKey: "lyricsSize")))
        lyricsWeight = LyricsWeight(rawValue: store.string(forKey: "lyricsWeight") ?? "") ?? .bold
        lyricsMotion = LyricsMotion(rawValue: store.string(forKey: "lyricsMotion") ?? "") ?? .lively
        showTitle = store.bool(forKey: "showTitle")
        keepCover = store.bool(forKey: "keepCover")
        aboveWindows = store.bool(forKey: "aboveWindows")
        lockScreen = store.bool(forKey: "lockScreen")
        keepAwake = store.bool(forKey: "keepAwake")
        motion = Motion(rawValue: store.string(forKey: "motion") ?? "") ?? .music
        thickness = store.double(forKey: "thickness")
        glow = store.double(forKey: "glow")
        travel = store.double(forKey: "travel")
        reactivity = store.double(forKey: "reactivity")
        brightness = store.double(forKey: "brightness")
        ownColors = store.bool(forKey: "ownColors")
        colorA = Settings.color(store.array(forKey: "colorA"))
        colorB = Settings.color(store.array(forKey: "colorB"))
        hiddenDisplays = Set(store.stringArray(forKey: "hiddenDisplays") ?? [])
    }

    var ownPalette: Palette { Palette(a: Settings.p3(colorA), b: Settings.p3(colorB)) }

    private func save(_ c: Color, _ key: String) {
        let v = Settings.p3(c)
        store.set([Double(v.x), Double(v.y), Double(v.z)], forKey: key)
    }
    private static func p3(_ c: Color) -> SIMD3<Float> {
        guard let n = NSColor(c).usingColorSpace(.displayP3) else { return SIMD3(1, 1, 1) }
        return SIMD3(Float(n.redComponent), Float(n.greenComponent), Float(n.blueComponent))
    }
    private static func color(_ a: [Any]?) -> Color {
        let v = (a as? [Double]) ?? [1, 1, 1]
        return v.count == 3 ? Color(.displayP3, red: v[0], green: v[1], blue: v[2]) : .white
    }
}

/// Afterglow was `local.afterglow` before 1.1. The first time it runs as `app.afterglow` its settings move over, once:
/// only while the new domain holds none of Afterglow's own keys (keys macOS writes itself, like a status item's place,
/// don't count), and the old domain is left as it was. Returns how many values moved.
enum SettingsMove {
    static let marker = "movedFrom"

    @discardableResult
    static func run(from old: String, to new: String, keys: [String]) -> Int {
        let user = kCFPreferencesCurrentUser, host = kCFPreferencesAnyHost
        let there = (CFPreferencesCopyKeyList(new as CFString, user, host) as? [String]) ?? []
        guard !there.contains(where: { $0 == marker || keys.contains($0) }) else { return 0 }
        let names = (CFPreferencesCopyKeyList(old as CFString, user, host) as? [String] ?? []).filter { !$0.hasPrefix("NS") }
        guard !names.isEmpty, let values = CFPreferencesCopyMultiple(names as CFArray, old as CFString, user, host) as? [String: Any],
              !values.isEmpty else { return 0 }
        var moving = values
        moving[marker] = old
        CFPreferencesSetMultiple(moving as CFDictionary, nil, new as CFString, user, host)
        CFPreferencesSynchronize(new as CFString, user, host)
        return values.count
    }
}
