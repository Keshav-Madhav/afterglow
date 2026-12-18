import AppKit
import Combine
import SwiftUI

/// How the light moves, calm to lively. Off draws no light at all. (Beat is stored as "Music", its name before 1.1.)
enum Motion: String, CaseIterable, Identifiable {
    case off = "Off", still = "Still", flow = "Flow", music = "Music"
    var id: String { rawValue }
    var label: String { self == .music ? "Beat" : rawValue }
    /// One short line, for the top of the panel's Light fold.
    var about: String {
        switch self {
        case .off: return "No light: only the cover and lyrics."
        case .still: return "A steady glow in the cover’s colours."
        case .flow: return "Moves at its own pace, without listening."
        case .music: return "Follows the music, swelling on the beat."
        }
    }
    /// The rest, for its tooltip.
    var more: String {
        switch self {
        case .off: return about
        case .still: return about + " It never moves, so it costs nothing while it shows."
        case .flow: return about + " It needs no sound permission."
        case .music: return about + " It listens to the sound your Mac plays (System Audio Recording Only)."
        }
    }
}

enum LyricsStyle: String, CaseIterable, Identifiable {
    case words = "Words", lines = "Lines", path = "Path", stars = "Stars", web = "Web", wall = "Wall", stack = "Stack", code = "Code", chat = "Chat"
    case shuffle = "Shuffle"
    var id: String { rawValue }
    var about: String {
        switch self {
        case .words: return "Big words land one at a time."
        case .lines: return "The line lights up word by word."
        case .path: return "A line runs from word to word."
        case .stars: return "Each line is a constellation, star by star."
        case .web: return "A strand for every word, from the middle."
        case .wall: return "Words slam onto a slowly turning wall."
        case .stack: return "Three words, the sung one largest."
        case .code: return "The song typed out as a program."
        case .chat: return "Every line is a message."
        case .shuffle: return "Each song keeps a style of its own."
        }
    }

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

/// How Full Screen lays itself out. All three show the cover and the light exactly as the desktop does.
enum FullScreenLayout: String, CaseIterable, Identifiable {
    case cinematic = "Cinematic", glass = "Glass", clock = "Clock", split = "Split", minimal = "Minimal"
    var id: String { rawValue }
    var about: String {
        switch self {
        case .cinematic: return "Big lyrics in the middle, the song at the bottom left, controls floating below."
        case .glass: return "Big lyrics in the middle; the song, its playback and the lyrics’ style in three glass pieces along the bottom, mirrored."
        case .clock: return "The lock screen’s look, spread out: the time above, the song, playback and volume along the bottom."
        case .split: return "The cover and the song on the left, the lyrics on the right."
        case .minimal: return "Only the lyrics: the song and its controls come with the pointer."
        }
    }
}

/// How much the lyrics move: Lively is each style as designed, Calm softens every landing, slam and sway, Still lets
/// words simply fade in.
enum LyricsMotion: String, CaseIterable, Identifiable {
    case lively = "Lively", calm = "Calm", still = "Still"
    var id: String { rawValue }
    /// Shown as Fade: the light's Still is a steady glow, a different thing. (Stored as "Still", as before.)
    var label: String { self == .still ? "Fade" : rawValue }
}

final class Settings: ObservableObject {
    static let shared = Settings()
    private let store = Settings.scratch.flatMap { UserDefaults(suiteName: $0) } ?? .standard

    /// Where a test keeps its settings instead of yours: a test copy (`-addonID` other than afterglow) and the offline
    /// checks have a domain of their own, so no test can change the real ones. nil: the app's own.
    static let scratch: String? = {
        if Addon.isTestCopy { return "app.afterglow.test-" + Addon.id }
        let a = CommandLine.arguments
        return a.contains("--check") && !a.contains("settings") ? "app.afterglow.check" : nil
    }()

    static let defaults: [String: Any] = [
        "enabled": true, "showCover": true, "onlineCovers": true, "lyrics": true, "lyricsLead": 0.0, "lyricsSpeed": 0.0, "lyricsStyle": LyricsStyle.words.rawValue,
        "lyricsSize": 1.0, "lyricsWeight": LyricsWeight.bold.rawValue, "lyricsMotion": LyricsMotion.lively.rawValue, "showTitle": true, "keepCover": false, "aboveWindows": false, "lockScreen": true, "keepAwake": false,
        "motion": Motion.music.rawValue, "thickness": 26.0, "glow": 0.6, "reactivity": 0.6, "travel": 0.5, "brightness": 0.85,
        "ownColors": false, "colorA": [0.66, 0.27, 1.0], "colorB": [0.16, 0.22, 1.0], "hiddenDisplays": [String](), "autoUpdate": true, "governedNoteSeen": false,
        "fullscreenLayout": FullScreenLayout.cinematic.rawValue,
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
    /// Look for a new version on GitHub at launch and every 6 hours, and install it while you're away (Update.swift).
    @Published var autoUpdate: Bool { didSet { store.set(autoUpdate, forKey: "autoUpdate") } }
    /// How Full Screen is laid out (`-fullscreenLayout Split` for one run).
    @Published var fullscreenLayout: FullScreenLayout { didSet { store.set(fullscreenLayout.rawValue, forKey: "fullscreenLayout") } }
    /// The panel's one-time note that the icon now lives in Tidewall's menu has been seen (not a setting Tidewall sees).
    @Published var governedNoteSeen: Bool { didSet { store.set(governedNoteSeen, forKey: "governedNoteSeen") } }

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
        lyricsSpeed = Settings.clamp("lyricsSpeed", store.double(forKey: "lyricsSpeed"))
        lyricsLead = Settings.clamp("lyricsLead", store.double(forKey: "lyricsLead"))
        lyricsSize = Settings.clamp("lyricsSize", store.double(forKey: "lyricsSize"))
        lyricsWeight = LyricsWeight(rawValue: store.string(forKey: "lyricsWeight") ?? "") ?? .bold
        lyricsMotion = LyricsMotion(rawValue: store.string(forKey: "lyricsMotion") ?? "") ?? .lively
        showTitle = store.bool(forKey: "showTitle")
        keepCover = store.bool(forKey: "keepCover")
        aboveWindows = store.bool(forKey: "aboveWindows")
        lockScreen = store.bool(forKey: "lockScreen")
        keepAwake = store.bool(forKey: "keepAwake")
        motion = Motion(rawValue: store.string(forKey: "motion") ?? "") ?? .music
        thickness = Settings.clamp("thickness", store.double(forKey: "thickness"))
        glow = Settings.clamp("glow", store.double(forKey: "glow"))
        travel = Settings.clamp("travel", store.double(forKey: "travel"))
        reactivity = Settings.clamp("reactivity", store.double(forKey: "reactivity"))
        brightness = Settings.clamp("brightness", store.double(forKey: "brightness"))
        ownColors = store.bool(forKey: "ownColors")
        colorA = Settings.color(store.array(forKey: "colorA"))
        colorB = Settings.color(store.array(forKey: "colorB"))
        hiddenDisplays = Set(store.stringArray(forKey: "hiddenDisplays") ?? [])
        autoUpdate = store.bool(forKey: "autoUpdate")
        governedNoteSeen = store.bool(forKey: "governedNoteSeen")
        fullscreenLayout = FullScreenLayout(rawValue: store.string(forKey: "fullscreenLayout") ?? "") ?? .cinematic
    }

    var ownPalette: Palette { Palette(a: Settings.p3(colorA), b: Settings.p3(colorB)) }

    private func save(_ c: Color, _ key: String) {
        let v = Settings.p3(c)
        store.set([Double(v.x), Double(v.y), Double(v.z)], forKey: key)
    }
    static func p3(_ c: Color) -> SIMD3<Float> {
        guard let n = NSColor(c).usingColorSpace(.displayP3) else { return SIMD3(1, 1, 1) }
        return SIMD3(Float(n.redComponent), Float(n.greenComponent), Float(n.blueComponent))
    }
    private static func color(_ a: [Any]?) -> Color {
        let v = (a as? [Double]) ?? [1, 1, 1]
        return v.count == 3 ? Color(.displayP3, red: v[0], green: v[1], blue: v[2]) : .white
    }
}

/// One setting as the panel shows it and Tidewall names it. Resources/TidewallAddon.json describes the same settings
/// for Tidewall's Add-ons page; `--check manifest` makes sure the two agree (keys, kinds, ranges, defaults, words).
struct Field {
    enum Kind: Equatable { case toggle, choice([String]), slider(ClosedRange<Double>), color, displays }
    let key: String, label: String, kind: Kind
    var help: String? = nil
    /// A choice's words, when they aren't its stored values.
    var words: [String]? = nil
}

extension Settings {
    /// Every setting Tidewall can see and change, in the panel's order. (enabled is the panel's main switch.)
    static let fields: [Field] = [
        Field(key: "enabled", label: "Afterglow", kind: .toggle, help: "The cover, lyrics and light, whenever music plays. Off: nothing is drawn."),
        Field(key: "showCover", label: "Cover as wallpaper", kind: .toggle, help: "The cover of what’s playing fills your desktop."),
        Field(key: "onlineCovers", label: "Sharp covers from Apple", kind: .toggle, help: "Looks up each song’s cover by its title and artist at Apple. Off: nothing leaves this Mac."),
        Field(key: "brightness", label: "Brightness", kind: .slider(0.2...1)),
        Field(key: "showTitle", label: "Song name", kind: .toggle, help: "The title and artist, on the cover."),
        Field(key: "keepCover", label: "Keep cover when music stops", kind: .toggle, help: "Off: your own wallpaper is back a few seconds after the music stops."),
        Field(key: "lockScreen", label: "Player on lock screen", kind: .toggle, help: "While your Mac is locked: the cover, lyrics, a clock and a small player."),
        Field(key: "lyrics", label: "Lyrics", kind: .toggle, help: "Looks up each song’s lyrics at lrclib.net by its title, artist, album and length."),
        Field(key: "lyricsStyle", label: "Style", kind: .choice(LyricsStyle.allCases.map(\.rawValue)), help: "Shuffle gives each song a style of its own, the same every time."),
        Field(key: "lyricsSize", label: "Text size", kind: .slider(0.6...1.5), help: "Makes the lyrics larger or smaller in every style."),
        Field(key: "lyricsWeight", label: "Weight", kind: .choice(LyricsWeight.allCases.map(\.rawValue)), help: "How heavy the letters are. Bold is each style as designed."),
        Field(key: "lyricsMotion", label: "Animation", kind: .choice(LyricsMotion.allCases.map(\.rawValue)), help: "How much each word moves as it lands: Lively as each style is designed, Calm softer, Fade only fades in.",
              words: LyricsMotion.allCases.map(\.label)),
        Field(key: "lyricsSpeed", label: "Pace", kind: .slider(-1...1), help: "How quickly the words of a line follow each other. Each line still starts on time."),
        Field(key: "lyricsLead", label: "Sync", kind: .slider(-1...1), help: "Moves all lyrics earlier or later, for when they run ahead of the singing or behind it."),
        Field(key: "motion", label: "Light", kind: .choice(Motion.allCases.map(\.rawValue)), help: "Off: no light. Still: a steady glow. Flow: moves at its own pace, without listening. Beat: follows the music and swells on the beat.",
              words: Motion.allCases.map(\.label)),
        Field(key: "travel", label: "Travel", kind: .slider(0...1), help: "Left: an even glow all round. Right: one patch of light going round."),
        Field(key: "thickness", label: "Thickness", kind: .slider(4...60)),
        Field(key: "glow", label: "Glow", kind: .slider(0...1)),
        Field(key: "reactivity", label: "Beat strength", kind: .slider(0...1), help: "How much the light swells on the beat."),
        Field(key: "ownColors", label: "Colours", kind: .toggle, help: "The cover’s own colours, or two of yours."),
        Field(key: "colorA", label: "First colour", kind: .color),
        Field(key: "colorB", label: "Second colour", kind: .color),
        Field(key: "aboveWindows", label: "Above windows", kind: .toggle, help: "The light runs round the screen edge over your windows. Off: behind them, on the desktop."),
        Field(key: "keepAwake", label: "Keep screen awake while playing", kind: .toggle, help: "Your display doesn’t dim or sleep while music plays."),
        Field(key: "fullscreenLayout", label: "Full screen layout", kind: .choice(FullScreenLayout.allCases.map(\.rawValue)),
              help: "How Full Screen shows the song: Cinematic (controls floating below), Glass (glass controls along the bottom), Clock (the lock screen’s look), Split (the cover beside the lyrics) or Minimal (only the lyrics)."),
        Field(key: "autoUpdate", label: "Check for updates automatically", kind: .toggle,
              help: "Looks for a new version on GitHub at launch and every 6 hours, and installs it while you’re away. Off: only when you ask."),
        Field(key: "hiddenDisplays", label: "Displays", kind: .displays, help: "Afterglow draws only on the displays switched on here."),
    ]
    static func field(_ key: String) -> Field { fields.first { $0.key == key }! }
    static func label(_ key: String) -> String { field(key).label }
    static func help(_ key: String) -> String { field(key).help ?? "" }
    static func range(_ key: String) -> ClosedRange<Double> {
        if case .slider(let r) = field(key).kind { return r }
        return 0...1
    }
    static func clamp(_ key: String, _ v: Double) -> Double {
        let r = range(key)
        return v.isFinite ? min(r.upperBound, max(r.lowerBound, v)) : (defaults[key] as? Double ?? r.lowerBound)
    }

    private static let bools: [String: ReferenceWritableKeyPath<Settings, Bool>] = [
        "enabled": \.enabled, "showCover": \.showCover, "onlineCovers": \.onlineCovers, "showTitle": \.showTitle, "keepCover": \.keepCover,
        "lockScreen": \.lockScreen, "lyrics": \.lyrics, "ownColors": \.ownColors, "aboveWindows": \.aboveWindows, "keepAwake": \.keepAwake,
        "autoUpdate": \.autoUpdate,
    ]
    private static let numbers: [String: ReferenceWritableKeyPath<Settings, Double>] = [
        "brightness": \.brightness, "lyricsSize": \.lyricsSize, "lyricsSpeed": \.lyricsSpeed, "lyricsLead": \.lyricsLead,
        "travel": \.travel, "thickness": \.thickness, "glow": \.glow, "reactivity": \.reactivity,
    ]

    /// A setting as Tidewall's messages carry it: a Bool, a number, a choice's word, a colour as "#rrggbb" (sRGB), or
    /// the UUIDs of the displays it's switched off on.
    func wire(_ key: String) -> Any? {
        if let p = Settings.bools[key] { return self[keyPath: p] }
        if let p = Settings.numbers[key] { return self[keyPath: p] }
        switch key {
        case "lyricsStyle": return lyricsStyle.rawValue
        case "lyricsWeight": return lyricsWeight.rawValue
        case "lyricsMotion": return lyricsMotion.rawValue
        case "motion": return motion.rawValue
        case "fullscreenLayout": return fullscreenLayout.rawValue
        case "colorA": return Settings.hex(colorA)
        case "colorB": return Settings.hex(colorB)
        case "hiddenDisplays": return hiddenDisplays.sorted()
        default: return nil
        }
    }

    /// All of them, by key.
    var wireValues: [String: Any] {
        Dictionary(uniqueKeysWithValues: Settings.fields.compactMap { f in wire(f.key).map { (f.key, $0) } })
    }

    /// Changes one setting from a message, live (and saved, as every change is). A value of the wrong kind or an
    /// unknown key is ignored (false); a number out of range is brought into it.
    @discardableResult
    func apply(_ key: String, _ value: Any) -> Bool {
        guard let f = Settings.fields.first(where: { $0.key == key }) else { return false }
        let isBool = (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
        switch f.kind {
        case .toggle:
            guard isBool, let b = value as? Bool, let p = Settings.bools[key] else { return false }
            self[keyPath: p] = b
        case .slider:
            guard !isBool, let n = (value as? NSNumber)?.doubleValue, n.isFinite, let p = Settings.numbers[key] else { return false }
            self[keyPath: p] = Settings.clamp(key, n)
        case .choice(let options):
            guard let w = value as? String, options.contains(w) else { return false }
            switch key {
            case "lyricsStyle": lyricsStyle = LyricsStyle(rawValue: w)!
            case "lyricsWeight": lyricsWeight = LyricsWeight(rawValue: w)!
            case "lyricsMotion": lyricsMotion = LyricsMotion(rawValue: w)!
            case "motion": motion = Motion(rawValue: w)!
            case "fullscreenLayout": fullscreenLayout = FullScreenLayout(rawValue: w)!
            default: return false
            }
        case .color:
            guard let w = value as? String, let c = Settings.color(hex: w) else { return false }
            if key == "colorA" { colorA = c } else { colorB = c }
        case .displays:
            guard let ids = value as? [String], ids.count <= 64, ids.allSatisfy({ !$0.isEmpty && $0.count <= 128 }) else { return false }
            hiddenDisplays = Set(ids)
        }
        return true
    }

    /// "#rrggbb" in sRGB (colours outside it are brought to its edge).
    static func hex(_ c: Color) -> String {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return "#ffffff" }
        let v = [n.redComponent, n.greenComponent, n.blueComponent].map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", v[0], v[1], v[2])
    }
    static func color(hex: String) -> Color? {
        let h = hex.lowercased()
        guard h.count == 7, h.hasPrefix("#"), let v = UInt32(h.dropFirst(), radix: 16), h.dropFirst().allSatisfy(\.isHexDigit) else { return nil }
        return Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
    /// A colour default (stored as Display P3) as Tidewall reads it.
    static func defaultHex(_ key: String) -> String {
        let v = defaults[key] as? [Double] ?? [1, 1, 1]
        return hex(Color(.displayP3, red: v[0], green: v[1], blue: v[2]))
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
