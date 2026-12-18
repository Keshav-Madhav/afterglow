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
/// What's playing and the main switch first, then one row for each of the three things it draws, with its main
/// control: the cover, the lyrics and their style, the light and how it moves. Each row unfolds its fine-tuning
/// (one at a time, so the panel stays short), and More holds the rest. The words are Settings.fields', which Tidewall's
/// Add-ons page shows too.
struct Panel: View {
    enum Fold: Hashable { case cover, lyrics, light, more }

    @ObservedObject var scene: Scene
    @ObservedObject var audio: AudioWatch
    @ObservedObject var neighbour: Neighbour
    @ObservedObject var updater: Updater
    @ObservedObject var settings = Settings.shared
    @State var unfolded: Fold?
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    /// The displays it can be switched off on, by key and name (the panel checks put made-up ones here).
    var screens: () -> [(key: String, name: String)] = { NSScreen.screens.map { ($0.key, $0.localizedName) } }

    static let width: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if settings.enabled, !scene.track.title.isEmpty {
                Transport(scene: scene, size: 26).frame(maxWidth: .infinity).padding(.top, 10)
            }
            if settings.enabled { notice }
            separator
            VStack(spacing: 2) {
                FoldRow(title: Settings.label("showCover"), help: Settings.help("showCover"), open: unfolded == .cover, flip: { flip(.cover) }) {
                    toggle("showCover", $settings.showCover)
                } content: { coverRows }
                FoldRow(title: Settings.label("lyrics"), help: Settings.help("lyrics"), open: unfolded == .lyrics, flip: { flip(.lyrics) }) {
                    if settings.lyrics {
                        Picker(Settings.label("lyricsStyle"), selection: $settings.lyricsStyle) { ForEach(LyricsStyle.allCases) { Text($0.rawValue).tag($0) } }
                            .labelsHidden().fixedSize().help(Settings.help("lyricsStyle"))
                    }
                    toggle("lyrics", $settings.lyrics)
                } content: { lyricsRows }
                .disabled(!settings.showCover)
                FoldRow(title: Settings.label("motion"), help: Settings.help("motion"), open: unfolded == .light, flip: { flip(.light) }) {
                    Picker(Settings.label("motion"), selection: $settings.motion) { ForEach(Motion.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                } content: { lightRows }
                FoldRow(title: "More", help: nil, open: unfolded == .more, flip: { flip(.more) }) {
                    EmptyView()
                } content: { moreRows }
            }
            .padding(.horizontal, 6)
            .disabled(!settings.enabled)                // (off: nothing to tune; the switch at the top brings it back)
            separator
            VStack(spacing: 0) {
                switch updater.state {
                case .ready(let v): MenuItem(title: "Restart to Update to \(v)", badge: true) { updater.install() }
                case .blocked(let v, let why): MenuItem(title: "Download Afterglow \(v)…", help: why, badge: true) { updater.install() }
                default: EmptyView()
                }
                if neighbour.tidewall != .absent {
                    MenuItem(title: "Open in Tidewall", help: "Afterglow’s page in Tidewall’s Settings, with all of these.") { neighbour.openTidewall() }
                }
                MenuItem(title: updateWords, help: updater.off) { updater.check(manual: true) }.disabled(updateWords != "Check for Updates…")
                MenuItem(title: "Quit Afterglow", shortcut: "⌘Q") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .padding(.horizontal, 6)
            if neighbour.tidewall == .absent { advert }
        }
        .padding(.vertical, 8)
        .controlSize(.small)
        .font(.system(size: 13))
        .frame(width: Panel.width)
    }

    private func flip(_ f: Fold) { unfolded = unfolded == f ? nil : f }

    private var updateWords: String {
        switch updater.state {
        case .checking: return "Checking for Updates…"
        case .downloading(let v): return "Downloading Afterglow \(v)…"
        default: return "Check for Updates…"
        }
    }

    private var separator: some View { Divider().padding(.horizontal, 14).padding(.vertical, 6) }

    // MARK: what's playing

    private var header: some View {
        let off = !settings.enabled, idle = scene.track.title.isEmpty
        return HStack(spacing: 10) {
            Group {
                if !off, let t = scene.thumbnail { Image(nsImage: t).resizable().scaledToFill() }
                else {
                    Image(systemName: off ? "inset.filled.rectangle" : "music.note").font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
                }
            }
            .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(off ? "Afterglow is off" : idle ? "Nothing playing" : scene.track.title).font(.system(size: 13, weight: .semibold))
                Text(off ? "Nothing is drawn." : idle ? "Play music in any app." : scene.track.artist)
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 6)
            Toggle(Settings.label("enabled"), isOn: $settings.enabled).toggleStyle(.switch).labelsHidden().controlSize(.regular)
                .help(Settings.help("enabled"))
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    @ViewBuilder private var notice: some View {
        switch audio.state {
        case .silent:
            callout("No sound is reaching Afterglow, so the light can’t follow the beat. Allow it under System Audio Recording Only.") {
                Button("Open System Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }
                .buttonStyle(.link)
            }
        case .failed(let why): callout(why) { EmptyView() }
        default: EmptyView()
        }
    }

    private func callout<B: View>(_ text: String, @ViewBuilder button: () -> B) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "speaker.slash.fill").foregroundStyle(.orange).font(.system(size: 12))
            VStack(alignment: .leading, spacing: 5) {
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                button()
            }
            .font(.system(size: 11.5))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.1)))
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    // MARK: the folds

    @ViewBuilder private var coverRows: some View {
        let cover = settings.showCover
        toggleRow("onlineCovers", $settings.onlineCovers).disabled(!cover)
        sliderRow("brightness", $settings.brightness).disabled(!cover)
        toggleRow("showTitle", $settings.showTitle).disabled(!cover)
        toggleRow("keepCover", $settings.keepCover).disabled(!cover)
        toggleRow("lockScreen", $settings.lockScreen).disabled(!cover)
    }

    @ViewBuilder private var lyricsRows: some View {
        Group {
            sliderRow("lyricsSize", $settings.lyricsSize)
            menuRow("lyricsWeight", $settings.lyricsWeight)
            menuRow("lyricsMotion", $settings.lyricsMotion)
            sliderRow("lyricsSpeed", $settings.lyricsSpeed)
            sliderRow("lyricsLead", $settings.lyricsLead)
        }
        .disabled(!settings.lyrics)
    }

    @ViewBuilder private var lightRows: some View {
        sliderRow("travel", $settings.travel, ends: ("Even glow", "One patch")).disabled(settings.motion == .still)
        sliderRow("thickness", $settings.thickness)
        sliderRow("glow", $settings.glow)
        sliderRow("reactivity", $settings.reactivity).disabled(settings.motion != .music)
        Row(label: Settings.label("ownColors"), help: Settings.help("ownColors")) {
            if settings.ownColors {
                ColorPicker(Settings.label("colorA"), selection: $settings.colorA, supportsOpacity: false).labelsHidden()
                ColorPicker(Settings.label("colorB"), selection: $settings.colorB, supportsOpacity: false).labelsHidden()
            }
            Picker(Settings.label("ownColors"), selection: $settings.ownColors) {
                Text("From cover").tag(false)
                Text("My own").tag(true)
            }
            .labelsHidden().fixedSize()
        }
        toggleRow("aboveWindows", $settings.aboveWindows)
    }

    @ViewBuilder private var moreRows: some View {
        toggleRow("keepAwake", $settings.keepAwake)
        toggleRow("autoUpdate", $settings.autoUpdate)
        Row(label: "Open at login", help: neighbour.tidewall == .absent ? "" : "Not needed with Tidewall: it opens Afterglow when it starts.") {
            Toggle("Open at login", isOn: Binding(get: { atLogin }, set: { on in
                try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                atLogin = SMAppService.mainApp.status == .enabled
            }))
            .toggleStyle(.switch).labelsHidden()
        }
        let shown = screens()
        if shown.count > 1 {
            Text(Settings.label("hiddenDisplays")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6).padding(.bottom, 1)
                .help(Settings.help("hiddenDisplays"))
            ForEach(shown, id: \.key) { s in
                Row(label: s.name, help: Settings.help("hiddenDisplays")) {
                    Toggle(s.name, isOn: Binding(get: { !settings.hiddenDisplays.contains(s.key) },
                                                 set: { if $0 { settings.hiddenDisplays.remove(s.key) } else { settings.hiddenDisplays.insert(s.key) } }))
                    .toggleStyle(.switch).labelsHidden()
                }
            }
        }
    }

    // MARK: rows

    private func toggle(_ key: String, _ on: Binding<Bool>) -> some View {
        Toggle(Settings.label(key), isOn: on).toggleStyle(.switch).labelsHidden().help(Settings.help(key))
    }

    private func toggleRow(_ key: String, _ on: Binding<Bool>) -> some View {
        Row(label: Settings.label(key), help: Settings.help(key)) { Toggle(Settings.label(key), isOn: on).toggleStyle(.switch).labelsHidden() }
    }

    private func menuRow<T: RawRepresentable & CaseIterable & Identifiable & Hashable>(_ key: String, _ value: Binding<T>) -> some View
    where T.RawValue == String, T.AllCases: RandomAccessCollection {
        Row(label: Settings.label(key), help: Settings.help(key)) {
            Picker(Settings.label(key), selection: value) { ForEach(T.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize()
        }
    }

    /// Name, slider, and its value in words; or, for a slider whose ends say more than a number (`ends`), the two ends
    /// named under it.
    private func sliderRow(_ key: String, _ value: Binding<Double>, ends: (String, String)? = nil) -> some View {
        let r = Settings.range(key)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(Settings.label(key)).font(.system(size: 12)).frame(width: 80, alignment: .leading)
                Slider(value: value, in: r) { Text(Settings.label(key)) }.labelsHidden()
                if ends == nil {
                    Text(Panel.caption(key, value.wrappedValue)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .trailing)
                }
            }
            .frame(height: 26)
            if let ends {
                HStack {
                    Text(ends.0)
                    Spacer()
                    Text(ends.1)
                }
                .font(.system(size: 10)).foregroundStyle(.secondary)
                .padding(.leading, 88).padding(.top, -6).padding(.bottom, 2)
            }
        }
        .help(Settings.help(key))
    }

    /// A slider's value in words, as Tidewall's page says it (the manifest's `format`).
    static func caption(_ key: String, _ v: Double) -> String {
        let percent = "\(Int((v * 100).rounded()))%"
        switch key {
        case "lyricsSize": return abs(v - 1) < 0.03 ? "normal" : percent
        case "lyricsSpeed": return abs(v) < 0.06 ? "normal" : v > 0 ? "quicker" : "slower"
        case "lyricsLead": return abs(v) < 0.03 ? "normal" : String(format: "%.1f s %@", abs(v), v > 0 ? "earlier" : "later")
        case "thickness": return "\(Int(v.rounded())) pt"
        case "travel": return ""
        default: return percent
        }
    }

    // MARK: Tidewall

    private var advert: some View {
        Advert { neighbour.openSite() }.padding(.horizontal, 14).padding(.top, 8)
    }
}

/// A row that unfolds what's under it: its title, its main control, and a chevron that turns as it opens.
private struct FoldRow<Trailing: View, Content: View>: View {
    let title: String
    let help: String?
    let open: Bool
    let flip: () -> Void
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    @State private var hover = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: flip) {
                    Text(title).frame(maxWidth: .infinity, alignment: .leading).frame(height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(help ?? "")
                .accessibilityLabel("\(title), \(open ? "fewer" : "more") settings")
                trailing
                Button(action: flip) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).animation(.easeOut(duration: 0.15), value: open)
                        .frame(width: 16, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(open ? "Fewer \(title) settings" : "More \(title) settings")
            }
            .padding(.leading, 8).padding(.trailing, 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hover && !open ? 0.06 : 0)))
            .onHover { hover = $0 }
            if open {
                VStack(spacing: 0) { content }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
                    .padding(.bottom, 4)
            }
        }
    }
}

/// One setting inside a fold: its name, and its control on the right.
private struct Row<Control: View>: View {
    let label: String
    let help: String
    @ViewBuilder var control: Control
    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12)).lineLimit(1)
            Spacer(minLength: 8)
            control
        }
        .frame(height: 26)
        .help(help)
    }
}

/// A line that works like a menu item: highlighted under the pointer.
private struct MenuItem: View {
    let title: String
    var shortcut: String?
    var help: String?
    var badge = false                                   // something waiting: a dot in the accent colour
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if badge { Circle().fill(Color.accentColor).frame(width: 7, height: 7) }
                Text(title).foregroundStyle(enabled ? .primary : .secondary)
                Spacer(minLength: 8)
                if let shortcut { Text(shortcut).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(hover && enabled ? 0.08 : 0)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help ?? "")
    }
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
            .foregroundStyle(hover ? .secondary : .tertiary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("tidewall.keshav-madhav.com")
    }
}
