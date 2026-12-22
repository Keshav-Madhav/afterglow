import CoreAudio
import QuartzCore
import Foundation

/// Bluetooth earbuds play in one of two modes: music mode (stereo, full quality, no microphone) or call mode (mono,
/// phone quality, with the microphone). macOS makes earbuds the Mac's input every time they connect, and sometimes they
/// come up in call mode and stay there for as long as they are the input, even with nothing using the microphone. Then
/// the music plays at call quality, and Afterglow's tap hears nothing at all.
///
/// Measured on 2026-12-22 with CMF Buds Pro 2. Twice: call mode (1 channel, 16 kHz) while they were the input, once with
/// no app using audio at all, and music mode (2 channels, 44.1 kHz) within 3 to 4 s of the input moving to the Mac's own
/// microphone. Another time, after a connect: the input, in music mode, with Afterglow's tap open and a video playing.
/// So it isn't the tap, and it isn't being the input as such; what flips them is unknown, and the input is what clears it.
///
/// So when earbuds connect and macOS makes them the input, this moves the input to the Mac's own microphone. Not during
/// a call (their microphone in use), and not when you choose them as the input yourself later: only in the first few
/// seconds after they connect, which is when macOS picks them on its own.
final class Earbuds: ObservableObject {
    /// One audio device as this needs it.
    struct Device: Equatable {
        var id: AudioObjectID
        var bluetooth = false, builtIn = false
        var inputs = 0, outputs = 0
        var rate = 48000.0
        var inUse = false           // some app is using it (as an input: its microphone, as in a call)
    }

    /// How long after earbuds connect a new input still counts as macOS's own choice, not yours.
    static let justConnected = 8.0

    /// The input to switch to instead, or nil to leave it as it is.
    static func replacement(input: Device?, mic: Device?, connectedAt: Double?, now: Double, allowed: Bool) -> AudioObjectID? {
        guard allowed, let input, input.bluetooth, input.inputs > 0 else { return nil }
        guard let connectedAt, now - connectedAt >= 0, now - connectedAt < justConnected else { return nil }   // you chose it
        guard !input.inUse else { return nil }                                                            // a call
        guard let mic, mic.builtIn, mic.inputs > 0, mic.id != input.id else { return nil }               // nothing better
        return mic.id
    }

    /// The earbuds play in call mode because they are the input as well: the panel says so, with a button.
    static func inCallMode(input: Device?, output: Device?) -> Bool {
        guard let input, let output, input.bluetooth, output.bluetooth, output.outputs > 0 else { return false }
        return output.outputs < 2 || output.rate < 32000
    }

    @Published private(set) var callMode = false
    /// A built-in microphone to switch to (Macs without one: the panel's note has no button).
    @Published private(set) var hasMic = false
    /// Afterglow is on and "Keep earbuds in music quality" is on.
    var allowed: () -> Bool = { false }
    /// Called a few seconds after the earbuds are back in music mode, for the tap to open again on them.
    var onMusicMode: (() -> Void)?

    private let queue = DispatchQueue(label: "afterglow.earbuds")
    private var known: Set<AudioObjectID> = []
    private var connectedAt: [AudioObjectID: Double] = [:]
    private var started = false

    func start() {
        queue.async { [self] in
            guard !started else { return }
            started = true
            known = Set(Earbuds.devices())
            for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice] {
                var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, queue) { [weak self] _, _ in self?.look() }
            }
            look()
            // A device's mode changes without the default devices changing: look again now and then for the note.
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 5, repeating: 5, leeway: .seconds(1))
            t.setEventHandler { [weak self] in self?.look() }
            t.resume()
            timer = t
        }
    }
    private var timer: DispatchSourceTimer?

    /// The note's button: the Mac's own microphone as the input, now.
    func useMacMicrophone() {
        guard !pretending else { return }
        queue.async { [self] in
            guard let mic = Earbuds.builtInMic() else { return }
            Earbuds.setInput(mic.id)
            later()
        }
    }

    /// For the panel's pictures (--check shots): call mode as if measured, with or without a microphone to switch to.
    func pretend(callMode: Bool, mic: Bool = true) {
        pretending = true
        self.callMode = callMode
        hasMic = mic
    }
    private var pretending = false

    private func look() {
        let now = CACurrentMediaTime(), all = Earbuds.devices()
        for id in Set(all).subtracting(known) where Earbuds.device(id).bluetooth { connectedAt[id] = now }
        known = Set(all)
        connectedAt = connectedAt.filter { all.contains($0.key) && now - $0.value < 60 }

        let input = Earbuds.defaultDevice(kAudioHardwarePropertyDefaultInputDevice).map(Earbuds.device)
        let output = Earbuds.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice).map(Earbuds.device)
        let mic = Earbuds.builtInMic()
        if let to = Earbuds.replacement(input: input, mic: mic, connectedAt: input.flatMap { connectedAt[$0.id] }, now: now, allowed: allowed()) {
            NSLog("Afterglow: earbuds became the input as they connected; using the Mac's microphone so they stay in music mode")
            Earbuds.setInput(to)
            connectedAt = [:]                   // once per connect: if you pick them again, they stay
            later()
        }
        let call = Earbuds.inCallMode(input: input, output: output), mine = mic != nil
        DispatchQueue.main.async { [self] in
            if callMode != call { callMode = call }
            if hasMic != mine { hasMic = mine }
        }
    }

    /// The earbuds take a few seconds to come back in music mode; then the tap opens again on them.
    private func later() {
        queue.asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.look()
            DispatchQueue.main.async { self?.onMusicMode?() }
        }
    }

    // MARK: Core Audio

    private static func read<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ zero: T) -> T? {
        var a = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var v = zero, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func devices() -> [AudioObjectID] {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioObjectID? {
        let id = read(AudioObjectID(kAudioObjectSystemObject), selector, kAudioObjectPropertyScopeGlobal, AudioObjectID(0)) ?? 0
        return id == 0 ? nil : id
    }

    private static func channels(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func device(_ id: AudioObjectID) -> Device {
        let transport = read(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0)) ?? 0
        return Device(id: id,
                      bluetooth: transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
                      builtIn: transport == kAudioDeviceTransportTypeBuiltIn,
                      inputs: channels(id, kAudioObjectPropertyScopeInput), outputs: channels(id, kAudioObjectPropertyScopeOutput),
                      rate: read(id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(48000)) ?? 48000,
                      inUse: (read(id, kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal, UInt32(0)) ?? 0) != 0)
    }

    static func builtInMic() -> Device? {
        devices().map(device).first { $0.builtIn && $0.inputs > 0 }
    }

    private static func setInput(_ id: AudioObjectID) {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var v = id
        let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &v)
        if status != noErr { NSLog("Afterglow: couldn't set the input: \(status)") }
    }
}
