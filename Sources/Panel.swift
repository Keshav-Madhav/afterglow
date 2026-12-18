import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// The sound permission's state, for the panel: looked at once a second while it is open, and not at all otherwise.
final class AudioWatch: ObservableObject {
    @Published private(set) var state = AudioTap.State.off
    private let tap: AudioTap
    private var timer: Timer?
    init(_ tap: AudioTap) { self.tap = tap }

    func watch(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on else { return }
        look()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.look() }
    }
    private func look() { if state != tap.state { state = tap.state } }
}

struct Panel: View {
    @ObservedObject var scene: Scene
    @ObservedObject var settings = Settings.shared
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @ObservedObject var audio: AudioWatch

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if settings.enabled, !scene.track.title.isEmpty { Transport(scene: scene, size: 30).frame(maxWidth: .infinity) }
            if settings.enabled { notice }
            Divider()
            Group {
                Picker("Motion", selection: $settings.motion) { ForEach(Motion.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                slider("Travel", $settings.travel, 0...1).disabled(settings.motion == .still)
                    .help("Left: an even glow all round. Right: one patch of light going round.")
                slider("Thickness", $settings.thickness, 4...60)
                slider("Glow", $settings.glow, 0...1)
                slider("Beat strength", $settings.reactivity, 0...1).disabled(settings.motion != .music)
                slider("Cover brightness", $settings.brightness, 0.2...1).disabled(!settings.showCover)
                HStack {
                    Text("Colours")
                    Spacer()
                    if settings.ownColors {
                        ColorPicker("First colour", selection: $settings.colorA, supportsOpacity: false).labelsHidden()
                        ColorPicker("Second colour", selection: $settings.colorB, supportsOpacity: false).labelsHidden()
                    }
                    Picker("Colours", selection: $settings.ownColors) {
                        Text("From cover").tag(false)
                        Text("My own").tag(true)
                    }
                    .labelsHidden().fixedSize()
                }
            }
            Divider()
            VStack(spacing: 9) {
                toggle("Cover as wallpaper", $settings.showCover)
                toggle("Sharp covers from Apple", $settings.onlineCovers).disabled(!settings.showCover)
                    .help("Looks up each song's cover by its title and artist at Apple. Off: nothing leaves this Mac.")
                HStack {
                    Text("Lyrics")
                    Spacer()
                    if settings.lyrics {
                        Picker("Lyrics style", selection: $settings.lyricsStyle) { ForEach(LyricsStyle.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize()
                    }
                    Toggle("Lyrics", isOn: $settings.lyrics).toggleStyle(.switch).labelsHidden().controlSize(.mini)
                }
                .disabled(!settings.showCover)
                .help("Looks up each song's lyrics at lrclib.net by its title, artist, album and length.")
                if settings.lyrics, settings.showCover {
                    tune("Word speed", $settings.lyricsSpeed, abs(settings.lyricsSpeed) < 0.06 ? "normal" : settings.lyricsSpeed > 0 ? "quicker" : "slower")
                        .help("How quickly the words of a line follow each other. The start of each line stays where it is.")
                    tune("Lyrics timing", $settings.lyricsLead, abs(settings.lyricsLead) < 0.03 ? "normal" : String(format: "%.1f s %@", abs(settings.lyricsLead), settings.lyricsLead > 0 ? "earlier" : "later"))
                        .help("Moves all lyrics earlier or later.")
                    HStack {
                        Text("Text size").frame(width: 104, alignment: .leading)
                        Slider(value: $settings.lyricsSize, in: 0.6...1.5) { Text("Text size") }.labelsHidden()
                        Text(abs(settings.lyricsSize - 1) < 0.03 ? "normal" : "\(Int((settings.lyricsSize * 100).rounded())) %")
                            .font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 58, alignment: .trailing)
                    }
                    .help("Makes the lyrics larger or smaller in every style.")
                    HStack {
                        Text("Lettering").frame(width: 104, alignment: .leading)
                        Picker("Lettering", selection: $settings.lyricsWeight) { ForEach(LyricsWeight.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented).labelsHidden()
                    }
                    .help("How heavy the words are. Bold is each style as designed.")
                    HStack {
                        Text("Word motion").frame(width: 104, alignment: .leading)
                        Picker("Word motion", selection: $settings.lyricsMotion) { ForEach(LyricsMotion.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented).labelsHidden()
                    }
                    .help("How much the words move as they arrive. Lively is each style as designed; Still lets them simply fade in.")
                }
                toggle("Song name", $settings.showTitle).disabled(!settings.showCover)
                toggle("Keep cover when music stops", $settings.keepCover).disabled(!settings.showCover)
                toggle("Light above windows", $settings.aboveWindows)
                toggle("Player on lock screen", $settings.lockScreen)
                toggle("Keep screen awake while playing", $settings.keepAwake)
                ForEach(NSScreen.screens.count > 1 ? NSScreen.screens : [], id: \.key) { s in
                    toggle(s.localizedName, Binding(get: { !settings.hiddenDisplays.contains(s.key) },
                                                    set: { if $0 { settings.hiddenDisplays.remove(s.key) } else { settings.hiddenDisplays.insert(s.key) } }))
                }
                toggle("Open at login", Binding(get: { atLogin }, set: { on in
                    try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    atLogin = SMAppService.mainApp.status == .enabled
                }))
            }
            Divider()
            Button("Quit Afterglow") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        .controlSize(.small)
        .font(.system(size: 12))
        .padding(16)
        .frame(width: 290)
    }

    private var header: some View {
        HStack(spacing: 11) {
            Group {
                if let t = scene.thumbnail { Image(nsImage: t).resizable().scaledToFill() }
                else { Image(systemName: "music.note").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary) }
            }
            .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(scene.track.title.isEmpty ? "Nothing playing" : scene.track.title).font(.system(size: 13, weight: .semibold))
                Text(scene.track.artist.isEmpty ? "Play some music" : scene.track.artist).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 6)
            Toggle("Afterglow", isOn: $settings.enabled).toggleStyle(.switch).labelsHidden().controlSize(.regular)
        }
    }

    @ViewBuilder private var notice: some View {
        switch audio.state {
        case .silent:
            VStack(alignment: .leading, spacing: 6) {
                Text("No sound is reaching Afterglow, so the light can't follow the beat. Allow it under System Audio Recording Only.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Open System Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }
            }
        case .failed(let why): Text(why).foregroundStyle(.secondary)
        default: EmptyView()
        }
    }

    private func slider(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(name).frame(width: 104, alignment: .leading)
            Slider(value: value, in: range) { Text(name) }.labelsHidden()
        }
    }

    private func tune(_ name: String, _ value: Binding<Double>, _ now: String) -> some View {
        HStack {
            Text(name).frame(width: 104, alignment: .leading)
            Slider(value: value, in: -1...1) { Text(name) }.labelsHidden()
            Text(now).font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 58, alignment: .trailing)
        }
    }

    private func toggle(_ name: String, _ on: Binding<Bool>) -> some View {
        HStack { Text(name); Spacer(); Toggle(name, isOn: on).toggleStyle(.switch).labelsHidden().controlSize(.mini) }
    }
}
