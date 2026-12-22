import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// The sound permission's state, for the panel: looked at once a second while it is open, and not at all otherwise.
final class AudioWatch: ObservableObject {
    @Published private(set) var state = AudioTap.State.off
    private let tap: AudioTap
    private var timer: Timer?
    /// Set by the panel checks: no looking at the real permission.
    var pretend: AudioTap.State?
    init(_ tap: AudioTap) { self.tap = tap }

    func watch(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on else { return }
        look()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.look() }
    }
    private func look() {
        let now = pretend ?? tap.state
        if state != now { state = now }
    }
}

/// The panel under the menu-bar icon (or under Tidewall's, when Tidewall's menu carries Afterglow).
///
/// At the top, Afterglow's own switch, then what's playing with its playback buttons. Then a row for each of the three
/// things it draws, each with one control (the cover on or off, the lyrics' style or Off, how the light moves or Off)
/// and a chevron that unfolds its fine-tuning, one at a time; More holds the rest. Everyday changes stay one click.
///
/// One grid: containers (wells, notes, dividers) sit 6 pt in from the edges, text starts 14 pt in, and every control
/// ends at the same line, 24 pt short of the containers' right edge, where the rows' chevrons are. The words are
/// Settings.fields', which Tidewall's Add-ons page shows too.
struct Panel: View {
    enum Fold: Hashable { case cover, lyrics, light, more }

    @ObservedObject var scene: Scene
    @ObservedObject var audio: AudioWatch
    @ObservedObject var neighbour: Neighbour
    @ObservedObject var updater: Updater
    @ObservedObject var addon: Addon
    @ObservedObject var settings = Settings.shared
    /// Bluetooth earbuds stuck in call mode (the panel checks leave it unstarted: never in call mode).
    @ObservedObject var earbuds = Earbuds()
    @State var unfolded: Fold?
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    /// The displays it can be switched off on, by key and name (the panel checks put made-up ones here).
    var screens: () -> [(key: String, name: String)] = { NSScreen.screens.map { ($0.key, $0.localizedName) } }
    /// Full Screen on the display with the pointer, or out of it again.
    var onFullScreen: (() -> Void)?

    static let width: CGFloat = 300
    static let inset: CGFloat = 6                   // containers: wells, notes, dividers, highlights
    static let margin: CGFloat = 14                 // text
    static let chevron: CGFloat = 24                // the chevron column, kept empty in wells so controls line up
    static let popup: CGFloat = 104                 // every pop-up menu
    /// A name that can't be changed now: still legible (about 3:1), only quieter.
    static let dimmed = Color.primary.opacity(0.55)
    /// Secondary text: visibly quieter than a name (black or white at 85%) and still 4.5:1 or better on the panel and its
    /// wells, light and dark. (The system's secondary is about 3.9:1 on the light panel.) Measured on --check shots.
    static let quiet = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.62) : NSColor(white: 0, alpha: 0.6)
    })
    /// A well's fill (an open fold, a note that only informs): visible in light and dark alike.
    static let well = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.09) : NSColor(white: 0, alpha: 0.055)
    })
    /// Secondary text in a row that can't be changed now: dimmed with its name.
    static let quieter = Color.primary.opacity(0.38)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            notes
            divider
            VStack(spacing: 2) {
                Group {
                    FoldRow(title: Settings.label("showCover"), help: Settings.help("showCover"), open: unfolded == .cover, flip: { flip(.cover) }) {
                        Toggle(Settings.label("showCover"), isOn: $settings.showCover).toggleStyle(EmberSwitch()).labelsHidden()
                    } content: { coverRows }
                    FoldRow(title: Settings.label("lyrics"), help: Settings.help("lyrics"), open: unfolded == .lyrics, flip: { flip(.lyrics) }) {
                        if settings.showCover {
                            PopUp(label: Settings.label("lyrics"), items: [("Off", "Off", "No lyrics."), ("-", "", nil)]
                                  + LyricsStyle.allCases.map { ($0.rawValue, $0.rawValue, $0.about) }, selection: lyricsChoice)
                        } else {
                            Text("Needs \(Settings.label("showCover"))").font(.system(size: 11.5)).foregroundStyle(Panel.quiet).lineLimit(1).fixedSize()
                        }
                    } content: { lyricsRows }
                    FoldRow(title: Settings.label("motion"), help: Settings.help("motion"), open: unfolded == .light, flip: { flip(.light) }) {
                        PopUp(label: Settings.label("motion"), items: Motion.allCases.map { ($0.label, $0.rawValue, $0.more) },
                              selection: Binding(get: { settings.motion.rawValue }, set: { settings.motion = Motion(rawValue: $0) ?? settings.motion }))
                    } content: { lightRows }
                }
                .disabled(!settings.enabled)            // (off: nothing to tune. More, below, stays usable)
                FoldRow(title: "More", help: nil, open: unfolded == .more, flip: { flip(.more) }) {
                    EmptyView()
                } content: { moreRows }
            }
            .padding(.horizontal, Panel.inset)
            divider
            footer
            if neighbour.tidewall == .absent {
                Advert { neighbour.openSite() }.padding(.leading, Panel.margin).padding(.top, 8)
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 12)
        .controlSize(.small)
        .font(.system(size: 13))
        .frame(width: Panel.width)
        .tint(Ember.core)                               // (Ember: sliders and accents; switches are EmberSwitch, see Ember.swift)
    }

    private func flip(_ f: Fold) { unfolded = unfolded == f ? nil : f }

    private var divider: some View { Divider().padding(.horizontal, Panel.inset).padding(.bottom, 6) }

    /// Off, or the style (choosing one switches the lyrics on).
    private var lyricsChoice: Binding<String> {
        Binding(get: { settings.lyrics ? settings.lyricsStyle.rawValue : "Off" }, set: { v in
            if let style = LyricsStyle(rawValue: v) {
                settings.lyricsStyle = style
                settings.lyrics = true
            } else { settings.lyrics = false }
        })
    }

    // MARK: Afterglow, and what's playing

    private var header: some View {
        let off = !settings.enabled, idle = scene.track.title.isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Afterglow").font(.system(size: 13, weight: .semibold))
                Spacer()
                Toggle(Settings.label("enabled"), isOn: $settings.enabled).toggleStyle(EmberSwitch()).labelsHidden().help(Settings.help("enabled"))
            }
            HStack(spacing: 10) {
                // (switched off, no artwork is loaded: a picture is shown only if it's this song's)
                let art = idle ? nil : scene.caption.name == scene.track.name ? scene.thumbnail : nil
                Group {
                    if let art { Image(nsImage: art).resizable().scaledToFill().saturation(off ? 0 : 1).opacity(off ? 0.55 : 1) }
                    else {
                        Group {
                            if off && idle { Image(nsImage: Ember.glyph).renderingMode(.template) }
                            else { Image(systemName: "music.note").font(.system(size: 15, weight: .medium)) }
                        }
                        .foregroundStyle(Panel.quiet).frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
                    }
                }
                .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(!idle ? scene.track.title : off ? "Afterglow is off" : "Nothing playing").font(.system(size: 13, weight: .medium))
                    Text(!idle ? scene.track.artist : off ? "Nothing is drawn." : "Play music in any app.").font(.system(size: 11.5)).foregroundStyle(Panel.quiet)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 4)
                // (switched off for a meeting, you can still pause; the glyph, not its hit area, lines up)
                if !idle { PlayerButtons(scene: scene).padding(.trailing, -7) }
            }
            // Ember's one haze: a warm glow behind the cover and the song's name while it plays, inside the row (and the
            // panel's 6 pt inset), fading to nothing before any edge, so it reads as light and not a selection (barely
            // there on the light material)
            .background(alignment: .leading) {
                if !idle, !off {
                    let haze = Ember.pair(0xFF8A4C, 0xFF5B2E, 0.08, 0.22)
                    EllipticalGradient(stops: [.init(color: haze, location: 0), .init(color: haze.opacity(0.6), location: 0.45), .init(color: haze.opacity(0), location: 1)],
                                       center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                        .frame(width: 250, height: 54).offset(x: -(Panel.margin - Panel.inset))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
        .padding(.leading, Panel.margin)
        .padding(.trailing, Panel.inset + Panel.chevron)
        .padding(.bottom, 12)
    }

    // MARK: notes

    @ViewBuilder private var notes: some View {
        let silent: String? = {
            guard settings.enabled, settings.motion == .music else { return nil }
            switch audio.state {
            case .silent: return "Open Privacy & Security → Screen & System Audio Recording → “System Audio Recording Only”, and turn on Afterglow."
            case .failed(let why): return why
            default: return nil
            }
        }()
        let moved = addon.governed && !settings.governedNoteSeen
        let call = settings.enabled && earbuds.callMode
        if silent != nil || moved || call {
            VStack(spacing: 8) {
                if let silent {
                    Note(icon: "speaker.slash.fill", tint: Ember.amber, fill: Ember.pair(0xE8742A, 0xE8742A, 0.12, 0.16)) {     // (a warning: Ember's burnt orange)
                        Text("The light can’t hear your music").font(.system(size: 12, weight: .semibold))
                        Text("Turn on Afterglow in Privacy & Security → System Audio Recording Only.").font(.system(size: 11.5))
                            .foregroundStyle(Panel.quiet).fixedSize(horizontal: false, vertical: true)
                    } buttons: {
                        Button("Open Privacy Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                        }
                        .help(silent)
                        Button("Use Flow Instead") { settings.motion = .flow }.help(Motion.flow.more)
                    }
                }
                if call {
                    Note(icon: "earbuds", tint: Ember.amber, fill: Ember.pair(0xE8742A, 0xE8742A, 0.12, 0.16)) {
                        Text("Your earbuds sound like a call").font(.system(size: 12, weight: .semibold))
                        Text("They’re the Mac’s microphone too, so macOS plays music in mono, and the light can’t hear it.").font(.system(size: 11.5))
                            .foregroundStyle(Panel.quiet).fixedSize(horizontal: false, vertical: true)
                    } buttons: {
                        if earbuds.hasMic {
                            Button("Use the Mac’s Microphone") { earbuds.useMacMicrophone() }
                                .help("Sets the Mac’s own microphone as the input. The earbuds go back to music quality in a few seconds.")
                        }
                    }
                }
                if moved {
                    // (news, not a warning: the neutral well, with Ember only in its glyph)
                    Note(icon: "menubar.rectangle", tint: Ember.coreText, fill: Panel.well, close: { settings.governedNoteSeen = true }) {
                        Text("Now in Tidewall’s menu").font(.system(size: 12, weight: .semibold))
                        Text("Afterglow’s own icon hides\nwhile Tidewall runs.").font(.system(size: 11.5)).foregroundStyle(Panel.quiet)
                            .fixedSize(horizontal: false, vertical: true)
                    } buttons: {
                        Button("Keep Both Icons…") {
                            settings.governedNoteSeen = true
                            neighbour.openTidewall()
                        }
                        .help("Opens Afterglow’s page in Tidewall’s Settings, where Menu bar can be set to Both icons.")
                    }
                }
            }
            .padding(.horizontal, Panel.inset)
            .padding(.bottom, 12)
        }
    }

    // MARK: the folds

    @ViewBuilder private var coverRows: some View {
        Group {
            toggleRow("onlineCovers", $settings.onlineCovers)
            Caption("Sends each song’s title and artist to Apple.").padding(.top, -6).help(Settings.help("onlineCovers"))
            sliderRow("brightness", $settings.brightness)
            toggleRow("showTitle", $settings.showTitle)
            toggleRow("keepCover", $settings.keepCover)
            toggleRow("lockScreen", $settings.lockScreen)
        }
        .disabled(!settings.showCover)
    }

    @ViewBuilder private var lyricsRows: some View {
        Caption(!settings.showCover ? "Needs \(Settings.label("showCover")): switch it on above." : settings.lyrics ? settings.lyricsStyle.about : "Lyrics are off.")
            .help(Settings.help("lyrics"))
        Group {
            sliderRow("lyricsSize", $settings.lyricsSize)
            popupRow("lyricsWeight", LyricsWeight.allCases.map { ($0.rawValue, $0.rawValue) },
                     Binding(get: { settings.lyricsWeight.rawValue }, set: { settings.lyricsWeight = LyricsWeight(rawValue: $0) ?? .bold }))
            popupRow("lyricsMotion", LyricsMotion.allCases.map { ($0.label, $0.rawValue) },
                     Binding(get: { settings.lyricsMotion.rawValue }, set: { settings.lyricsMotion = LyricsMotion(rawValue: $0) ?? .lively }))
            sliderRow("lyricsSpeed", $settings.lyricsSpeed)
            sliderRow("lyricsLead", $settings.lyricsLead)
        }
        .disabled(!settings.showCover || !settings.lyrics)
        Caption("Sends each song’s title, artist, album and length to lrclib.net.", lines: 2).help(Settings.help("lyrics"))
    }

    @ViewBuilder private var lightRows: some View {
        let off = settings.motion == .off
        Caption(settings.motion.about).help(settings.motion.more)
        sliderRow("travel", $settings.travel, ends: ("Even glow", "One patch")).disabled(off || settings.motion == .still)
        Group {
            sliderRow("thickness", $settings.thickness)
            sliderRow("glow", $settings.glow)
        }
        .disabled(off)
        sliderRow("reactivity", $settings.reactivity).disabled(settings.motion != .music)
        Group {
            Row(label: Settings.label("ownColors"), help: Settings.help("ownColors")) {
                if settings.ownColors {
                    HStack(spacing: 4) {                    // (24 pt targets: the 20 pt swatches stand 8 pt apart)
                        Swatch(label: Settings.label("colorA"), color: $settings.colorA)
                        Swatch(label: Settings.label("colorB"), color: $settings.colorB)
                    }
                    .padding(.trailing, 4)
                }
                PopUp(label: Settings.label("ownColors"), items: [("From cover", "cover", nil), ("My own", "own", nil)],
                      selection: Binding(get: { settings.ownColors ? "own" : "cover" }, set: { settings.ownColors = $0 == "own" }))
            }
            toggleRow("aboveWindows", $settings.aboveWindows)
        }
        .disabled(off)
    }

    @ViewBuilder private var moreRows: some View {
        toggleRow("keepAwake", $settings.keepAwake)
        toggleRow("earbudsMusic", $settings.earbudsMusic)
        toggleRow("autoUpdate", $settings.autoUpdate)
        Row(label: "Open at login", help: neighbour.tidewall == .absent ? "" : "Not needed with Tidewall: it opens Afterglow when it starts.") {
            Toggle("Open at login", isOn: Binding(get: { atLogin }, set: { on in
                try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                atLogin = SMAppService.mainApp.status == .enabled
            }))
            .toggleStyle(EmberSwitch()).labelsHidden()
        }
        let shown = screens()
        if shown.count > 1 {
            Text(Settings.label("hiddenDisplays")).font(.system(size: 11, weight: .semibold)).foregroundStyle(Panel.quiet)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6).padding(.bottom, 1)
                .help(Settings.help("hiddenDisplays"))
                .accessibilityAddTraits(.isHeader)
            ForEach(shown, id: \.key) { s in
                Row(label: s.name, help: Settings.help("hiddenDisplays")) {
                    Toggle(s.name, isOn: Binding(get: { !settings.hiddenDisplays.contains(s.key) },
                                                 set: { if $0 { settings.hiddenDisplays.remove(s.key) } else { settings.hiddenDisplays.insert(s.key) } }))
                    .toggleStyle(EmberSwitch()).labelsHidden()
                }
            }
        }
    }

    // MARK: footer

    @ViewBuilder private var footer: some View {
        VStack(spacing: 0) {
            // (no shortcut: ⌃⌘F is macOS's own Enter Full Screen in every app; and it works switched off, being asked for)
            MenuItem(title: "Full Screen", help: "The cover, lyrics and light on this display, with the song’s controls and nothing else. Esc leaves.") {
                onFullScreen?()
            }
            switch updater.state {
            case .ready(let v): MenuItem(title: "Restart to Install \(v)", dot: true) { updater.install() }
            case .blocked(let v, let why): MenuItem(title: "Download Afterglow \(v)…", help: why, dot: true) { updater.install() }
            default: EmptyView()
            }
            if neighbour.tidewall != .absent {
                MenuItem(title: "All Settings in Tidewall…", help: "Afterglow’s page in Tidewall’s Settings.") { neighbour.openTidewall() }
            }
            if !waiting {
                MenuItem(title: updateWords, help: updater.off) { updater.check(manual: true) }.disabled(updateWords != "Check for Updates…")
            }
            MenuItem(title: "Quit Afterglow", shortcut: "⌘Q") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        .padding(.horizontal, Panel.inset)
    }

    private var waiting: Bool {
        switch updater.state {
        case .ready, .blocked: return true
        default: return false
        }
    }

    private var updateWords: String {
        switch updater.state {
        case .checking: return "Checking for Updates…"
        case .downloading(let v): return "Downloading Afterglow \(v)…"
        default: return "Check for Updates…"
        }
    }

    // MARK: rows

    private func toggleRow(_ key: String, _ on: Binding<Bool>) -> some View {
        Row(label: Settings.label(key), help: Settings.help(key)) { Toggle(Settings.label(key), isOn: on).toggleStyle(EmberSwitch()).labelsHidden() }
    }

    /// options: (what it says, what's stored).
    private func popupRow(_ key: String, _ options: [(String, String)], _ value: Binding<String>) -> some View {
        Row(label: Settings.label(key), help: Settings.help(key)) {
            PopUp(label: Settings.label(key), items: options.map { ($0.0, $0.1, nil) }, selection: value)
        }
    }

    /// Name, slider, and its value in words; a slider whose ends say more than a number names them under it instead.
    private func sliderRow(_ key: String, _ value: Binding<Double>, ends: (String, String)? = nil) -> some View {
        SliderRow(key: key, value: value, ends: ends)
    }

    /// A slider's value in words, as Tidewall's page says it (the manifest's `format`).
    static func caption(_ key: String, _ v: Double) -> String {
        let percent = "\(Int((v * 100).rounded()))%"
        switch key {
        case "lyricsSize": return abs(v - 1) < 0.03 ? "Normal" : percent
        case "lyricsSpeed": return abs(v) < 0.06 ? "Normal" : v > 0 ? "Quicker" : "Slower"
        case "lyricsLead": return abs(v) < 0.03 ? "Normal" : String(format: "%.1f s %@", abs(v), v > 0 ? "early" : "late")
        case "thickness": return "\(Int(v.rounded())) pt"
        case "travel": return ""
        default: return percent
        }
    }

    /// What VoiceOver says for a slider: its words, or for one named by its ends, where it is between them.
    static func spoken(_ key: String, _ v: Double) -> String {
        guard key == "travel" else { return caption(key, v) }
        return v < 0.15 ? "Even glow" : v > 0.85 ? "One patch" : "\(Int((v * 100).rounded()))% of the way to one patch"
    }
}

// MARK: - parts

/// A row that unfolds what's under it: its title (one control for assistive apps, saying whether it's open), its own
/// control, and a chevron that turns as it opens.
private struct FoldRow<Trailing: View, Content: View>: View {
    let title: String
    let help: String?
    let open: Bool
    let flip: () -> Void
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: flip) {
                    Name(text: title, size: 13).frame(maxWidth: .infinity, alignment: .leading).frame(height: 30).contentShape(Rectangle())
                }
                .buttonStyle(Bare())
                .help(help ?? "")
                .accessibilityLabel(title)
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                .accessibilityHint(open ? "Hides its settings." : "Shows its settings.")
                trailing.padding(.leading, 8)
                Button(action: flip) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(enabled ? AnyShapeStyle(Panel.quiet) : AnyShapeStyle(Panel.dimmed))
                        .rotationEffect(.degrees(open ? 90 : 0)).animation(.easeOut(duration: 0.15), value: open)
                        .frame(width: Panel.chevron, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(Bare())
                .accessibilityHidden(true)                  // (the title is the one control that opens it)
            }
            .padding(.leading, Panel.margin - Panel.inset)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hover && enabled && !open ? 0.06 : 0)))
            .onHover { hover = $0 }
            if open {
                VStack(spacing: 0) { content }
                    .padding(.leading, Panel.margin - Panel.inset).padding(.trailing, Panel.chevron).padding(.vertical, 5)
                    .background(Well())
                    .padding(.bottom, 4)
            }
        }
    }
}

/// A button that is only its label (a plain button fades its label again when disabled; the labels here dim themselves).
private struct Bare: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.opacity(c.isPressed ? 0.7 : 1) }
}

/// The fill behind an open fold: visible in light and dark alike.
private struct Well: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(scheme == .dark ? 0.09 : 0.055)) }
}

/// A setting's name, dimmed with its control when it can't be changed.
private struct Name: View {
    let text: String
    var size: CGFloat = 12
    @Environment(\.isEnabled) private var enabled
    var body: some View { Text(text).font(.system(size: size)).foregroundStyle(enabled ? Color.primary : Panel.dimmed).lineLimit(1) }
}

/// A line of explanation inside a fold.
private struct Caption: View {
    let text: String
    var lines = 1
    init(_ text: String, lines: Int = 1) { (self.text, self.lines) = (text, lines) }
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Panel.quiet).lineLimit(lines).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
    }
}

/// One setting inside a fold: its name, and its control on the right.
private struct Row<Control: View>: View {
    let label: String
    let help: String
    @ViewBuilder var control: Control
    var body: some View {
        HStack(spacing: 6) {
            Name(text: label).fixedSize()
            Spacer(minLength: 8)
            control
        }
        .frame(height: 26)
        .help(help)
    }
}

/// A slider with its name and its value in words.
private struct SliderRow: View {
    let key: String
    @Binding var value: Double
    let ends: (String, String)?
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Name(text: Settings.label(key)).frame(width: 80, alignment: .leading)
                Slider(value: $value, in: Settings.range(key)) { Text(Settings.label(key)) }.labelsHidden()
                    .accessibilityValue(Text(Panel.spoken(key, value)))
                Text(Panel.caption(key, value)).font(.system(size: 11)).monospacedDigit().foregroundStyle(enabled ? Panel.quiet : Panel.quieter)
                    .lineLimit(1).frame(width: 60, alignment: .trailing).accessibilityHidden(true)
            }
            .frame(height: 26)
            if let ends {
                HStack(spacing: 0) {
                    Text(ends.0).fixedSize()
                    Spacer(minLength: 4)
                    Text(ends.1).fixedSize()
                }
                .font(.system(size: 10)).foregroundStyle(enabled ? Panel.quiet : Panel.quieter)
                .padding(.leading, 88).padding(.top, -6).padding(.bottom, 2)   // (from the slider's start to the line every control ends on)
                .accessibilityHidden(true)
            }
        }
        .help(Settings.help(key))
    }
}

/// A note above the rows: an icon, a heading and a line, then its buttons across the note's width; with `close`, a
/// button that puts it away.
private struct Note<Content: View, Buttons: View>: View {
    let icon: String
    let tint: Color
    let fill: Color                                     // tinted, so a note never reads as an open fold
    var close: (() -> Void)?
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon).foregroundStyle(tint).font(.system(size: 12)).frame(width: 16).padding(.top, 1).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) { content }
                Spacer(minLength: 0)
                if let close {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Panel.quiet).frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.top, -5).padding(.trailing, -6)
                    .accessibilityLabel("Dismiss").help("Dismiss")
                }
            }
            // (in the label colour, as a system button's: the note's fill already says what kind it is)
            HStack(spacing: 8) { buttons }.buttonStyle(.bordered).fixedSize().tint(nil)
        }
        .padding(.leading, Panel.margin - Panel.inset).padding(.trailing, 10).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill))
        .accessibilityElement(children: .contain)
    }
}

/// The playback buttons: plain glyphs, with a fill only under the pointer. (No 15-second skips: what Afterglow reads of
/// a player doesn't say whether it has them.)
private struct PlayerButtons: View {
    @ObservedObject var scene: Scene
    var body: some View {
        HStack(spacing: 0) {
            Glyph(symbol: "backward.fill", size: 13, name: "Previous") { scene.control?(.back) }
            Glyph(symbol: scene.track.playing ? "pause.fill" : "play.fill", size: 17, name: scene.track.playing ? "Pause" : "Play") { scene.control?(.playPause) }
            Glyph(symbol: "forward.fill", size: 13, name: "Next") { scene.control?(.next) }
        }
    }
}

private struct Glyph: View {
    let symbol: String
    let size: CGFloat
    let name: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.primary.opacity(hover ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(name)
        .help(name)
    }
}

/// A pop-up menu of one width for every menu in the panel (SwiftUI's own keeps the width of its longest item).
/// An item titled "-" is a separator; each item may carry a line of help.
private struct PopUp: NSViewRepresentable {
    let label: String
    let items: [(title: String, value: String, help: String?)]
    @Binding var selection: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let b = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: Panel.popup, height: 22), pullsDown: false)
        b.controlSize = .small
        b.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        b.target = context.coordinator
        b.action = #selector(Coordinator.picked(_:))
        return b
    }

    func updateNSView(_ b: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        let titles = items.map(\.title)
        if context.coordinator.built != titles, let menu = b.menu {
            menu.removeAllItems()
            for it in items {
                if it.title == "-" { menu.addItem(.separator()); continue }
                let m = NSMenuItem(title: it.title, action: nil, keyEquivalent: "")
                m.representedObject = it.value
                m.toolTip = it.help
                menu.addItem(m)
            }
            context.coordinator.built = titles
        }
        if let i = b.itemArray.firstIndex(where: { $0.representedObject as? String == selection }), b.indexOfSelectedItem != i { b.selectItem(at: i) }
        b.isEnabled = context.environment.isEnabled
        b.setAccessibilityLabel(label)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: Panel.popup, height: nsView.intrinsicContentSize.height)
    }

    final class Coordinator: NSObject {
        var parent: PopUp
        var built: [String] = []
        init(_ parent: PopUp) { self.parent = parent }
        @objc func picked(_ b: NSPopUpButton) {
            if let v = b.selectedItem?.representedObject as? String { parent.selection = v }
        }
    }
}

/// A line that works like a menu item: highlighted under the pointer. `dot`: something waiting, a dot in the accent
/// colour hanging in the margin, so the words still line up.
private struct MenuItem: View {
    let title: String
    var shortcut: String?
    var help: String?
    var dot = false
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).foregroundStyle(enabled ? Color.primary : Panel.dimmed)
                Spacer(minLength: 8)
                if let shortcut { Text(shortcut).foregroundStyle(Panel.quiet) }
            }
            .padding(.horizontal, Panel.margin - Panel.inset)
            .frame(height: 24)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(hover && enabled ? 0.08 : 0)))
            .overlay(alignment: .leading) {
                if dot { Circle().fill(Ember.core).frame(width: 5, height: 5).padding(.leading, -1).accessibilityHidden(true) }
            }
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help ?? "")
    }
}

/// A colour of your own: a 20 pt swatch that opens the system's colour panel.
private struct Swatch: View {
    let label: String
    @Binding var color: Color
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button { ColourPanel.shared.open(color, label) { color = $0 } } label: {
            Circle().fill(color).frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
                .opacity(enabled ? 1 : 0.5)
                .frame(width: 24, height: 24).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// The system's colour panel, for one swatch at a time.
private final class ColourPanel: NSObject {
    static let shared = ColourPanel()
    private var apply: ((Color) -> Void)?
    func open(_ color: Color, _ title: String, apply: @escaping (Color) -> Void) {
        let p = NSColorPanel.shared
        self.apply = nil                                // (setting its colour below must not reach the last swatch)
        p.showsAlpha = false
        p.color = NSColor(color)
        p.setTarget(self)
        p.setAction(#selector(changed(_:)))
        p.level = .popUpMenu                            // (beside the panel, which floats as high)
        self.apply = apply
        p.orderFrontRegardless()
    }
    @objc private func changed(_ p: NSColorPanel) { apply?(Color(nsColor: p.color)) }
}

/// The quiet line for people who don't have Tidewall yet.
private struct Advert: View {
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text("Works with Tidewall, live wallpapers for your Mac")
                Image(systemName: "arrow.up.right").font(.system(size: 8.5, weight: .semibold))
            }
            .font(.system(size: 11))
            .foregroundStyle(hover ? AnyShapeStyle(.primary) : AnyShapeStyle(Panel.quiet))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("tidewall.keshav-madhav.com")
    }
}
