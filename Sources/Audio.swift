import Accelerate
import CoreAudio
import Foundation
import QuartzCore
import os

struct AudioFrame { var time = 0.0; var level: Float = 0, bass: Float = 0, full: Float = 0, volume: Float = 0, voice: Float = 0 }
struct Beat { var time: Double; var strength: Float }

/// Turns sound into two levels and a list of beats. No Core Audio here, so it can be tested.
final class Analyser {
    private let n = 2048, hop = 512
    private let rate: Double
    private let setup: FFTSetup
    private var window: [Float], ring: [Float], previous: [Float]
    private var filled = 0
    private var fluxes: [Float] = []
    private var peakRMS: Float = 1e-3, peakBass: Float = 1e-3
    private var lastBeat = -1.0
    private var voiceBefore = [Float](repeating: 0, count: 24)
    private(set) var heardAt: Double?           // when it last heard any sound at all

    // How full the music is right now, against the fullest it has been in the last minute or so.
    // Kept between songs and taps, so a quiet opening is recognised as quiet.
    struct Reference { var sound: Float = 0.13, bass: Float = 0.06 }
    static var reference = Reference()
    private var slowSound: Float = 0, slowBass: Float = 0, quickSound: Float = 0, age = 0.0

    init(rate: Double) {
        self.rate = rate
        setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        ring = [Float](repeating: 0, count: n)
        previous = [Float](repeating: 0, count: n / 2)
    }
    deinit { vDSP_destroy_fftsetup(setup) }

    /// `time` is when the last sample in `mono` was captured.
    func feed(_ mono: UnsafeBufferPointer<Float>, time: Double) -> (frames: [AudioFrame], beats: [Beat]) {
        var frames: [AudioFrame] = [], beats: [Beat] = []
        var i = 0
        while i < mono.count {
            let take = min(hop - filled, mono.count - i)
            ring.replaceSubrange(0..<(n - take), with: Array(ring[take..<n]))
            for k in 0..<take { ring[n - take + k] = mono[i + k] }
            filled += take
            i += take
            if filled == hop {
                filled = 0
                let at = time - Double(mono.count - i) / rate
                let (f, b) = analyse(at)
                frames.append(f)
                if let b { beats.append(b) }
            }
        }
        return (frames, beats)
    }

    private func analyse(_ time: Double) -> (AudioFrame, Beat?) {
        var rms: Float = 0
        ring.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + n - hop * 2, 1, &rms, vDSP_Length(hop * 2)) }
        if rms > 1e-6 { heardAt = time }

        var x = [Float](repeating: 0, count: n)
        vDSP_vmul(ring, 1, window, 1, &x, 1, vDSP_Length(n))
        var re = [Float](repeating: 0, count: n / 2), im = re, mag = re
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { m in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
                x.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(n / 2)) }
                vDSP_fft_zrip(setup, &split, 1, 11, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &mag, 1, vDSP_Length(n / 2))
            }
        }
        let bin = Float(rate) / Float(n)
        let lo = max(1, Int((30 / bin).rounded())), hi = max(lo + 1, Int((150 / bin).rounded()))
        var bass: Float = 0, flux: Float = 0
        for k in lo...hi {
            let v = mag[k] / Float(n)
            bass += v * v
            flux += max(0, v - previous[k])
            previous[k] = v
        }
        bass = sqrt(bass)

        // How much the range of voices (250-4000 Hz) just rose, in 24 bands: syllables show up as jumps.
        var rise: Float = 0
        for b in 0..<24 {
            let from = 250 * pow(16, Float(b) / 24), to = 250 * pow(16, Float(b + 1) / 24)
            var e: Float = 0
            let i0 = max(1, Int(from / bin)), i1 = max(i0 + 1, Int(to / bin))
            for k in i0..<min(i1, n / 2) { e += mag[k] * mag[k] }
            let v = log10(1e-7 + e / Float(n * n) / Float(i1 - i0)) / 2
            rise += max(0, v - voiceBefore[b])
            voiceBefore[b] += (v - voiceBefore[b]) * 0.5
        }

        // Follow the loudness of the song, so quiet and loud tracks move the light equally.
        let fade = Float(exp(-Double(hop) / rate / 7))
        peakRMS = max(peakRMS * fade, rms, 1e-3)
        peakBass = max(peakBass * fade, bass, 1e-4)
        var f = AudioFrame(time: time)
        guard rms > 2e-5 else { fluxes.removeAll(keepingCapacity: true); return (f, nil) }
        f.level = min(1, rms / peakRMS)
        f.voice = rise
        f.bass = pow(min(1, bass / peakBass), 1.4)

        let step = Double(hop) / rate, k = Float(1 - exp(-step / 0.35))
        age += step
        slowSound += (rms * rms - slowSound) * k
        slowBass += (bass * bass - slowBass) * k
        let forget = Float(exp(-step / (age < 20 ? 20 : 60)))     // learn a new volume quickly, then hold on to it
        Analyser.reference.sound = max(Analyser.reference.sound * forget, sqrt(slowSound), 0.004)
        Analyser.reference.bass = max(Analyser.reference.bass * forget, sqrt(slowBass), 0.002)
        func share(_ now: Float, _ top: Float, _ low: Float, _ high: Float) -> Float {
            let x = min(1, max(0, (20 * log10(max(now, 1e-6) / top) - low) / (high - low)))
            return x * x * (3 - 2 * x)
        }
        let body = 0.4 * share(sqrt(slowSound), Analyser.reference.sound, -15, -5) + 0.6 * share(sqrt(slowBass), Analyser.reference.bass, -20, -7)
        quickSound += (rms * rms - quickSound) * Float(1 - exp(-step / 0.12))
        let loud = min(1, max(0, (20 * log10(max(sqrt(quickSound), 1e-6) / Analyser.reference.sound) + 26) / 24))
        f.volume = pow(loud, 1.6)
        f.full = min(1, max(0, (body - 0.22) / 0.5))

        // A beat is a jump in bass energy that stands out from the last second or so.
        flux /= peakBass
        var beat: Beat?
        if fluxes.count > 16 {
            let mean = fluxes.reduce(0, +) / Float(fluxes.count)
            let dev = sqrt(fluxes.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(fluxes.count))
            if flux > mean + 1.5 * dev, flux > 0.12, time - lastBeat > 0.22 {
                beat = Beat(time: time, strength: min(1, 0.35 + flux * 0.8))
                lastBeat = time
            }
        }
        fluxes.append(flux)
        if fluxes.count > 110 { fluxes.removeFirst() }
        return (f, beat)
    }
}

/// Listens to the sound this Mac is already playing. Not the microphone; nothing is stored.
final class AudioTap {
    private let queue = DispatchQueue(label: "afterglow.audio", qos: .userInteractive)
    // The sound arrives on a queue of its own. Stopping the device waits for the sound in flight, and that waits for its
    // queue: on `queue` itself a pause, a change of speakers or a new tap could hang the tap for good (and with it every
    // try to open it again), as on 2026-12-20.
    private let io = DispatchQueue(label: "afterglow.audio.io", qos: .userInteractive)
    private var tap = AudioObjectID(kAudioObjectUnknown), device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var analyser: Analyser?
    private var wanted = false
    private var listening = false

    private struct Shared {
        var frames: [AudioFrame] = []
        var beats: [Beat] = []
        var delay = 0.0
        var started: Double?
        var heardAt: Double?                    // when this tap last heard any sound
        var error: String?
        var wanted = false, opening = false     // macOS holds `open()` back for as long as its permission question is on screen
        var everHeard = false                   // some tap has heard sound since launch: the permission is there
    }
    private let shared = OSAllocatedUnfairLock(initialState: Shared())

    var simulated = false                   // film mode: sound comes from `inject`, nothing is opened
    func inject(_ frames: [AudioFrame], _ beats: [Beat]) {
        shared.withLock { s in
            s.wanted = true; s.started = s.started ?? 0
            if frames.contains(where: { $0.level > 0 }) { s.heardAt = CACurrentMediaTime(); s.everHeard = true }
            s.frames = (s.frames + frames).suffix(120)
            s.beats = (s.beats + beats).suffix(12)
        }
    }

    func start() {
        guard !simulated else { return }
        shared.withLock { $0.wanted = true }
        queue.async { [self] in
            guard !wanted else { return }
            wanted = true
            if let path = UserDefaults.standard.string(forKey: "testSound") { return pretend(path) }
            watchOutput()
            open()
        }
    }

    func stop() {
        guard !simulated else { return }
        shared.withLock { $0.wanted = false }
        queue.async { [self] in
            guard wanted else { return }
            wanted = false
            close()
        }
    }

    /// Opens the tap again, if it's wanted: after a sleep or an unlock, or while it can't hear.
    func restart() {
        restarts += 1
        guard !simulated, !shared.withLock({ $0.opening }) else { return }
        queue.async { [self] in
            guard wanted else { return }
            if let path = UserDefaults.standard.string(forKey: "testSound") { pretend(path) } else { open() }     // (a test sound: its feed)
        }
    }
    private(set) var restarts = 0           // asked for so far (--check light counts them)

    /// Its queue gets to new work within `seconds` (--check tap: it must never hang).
    func answers(within seconds: Double) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        return done.wait(timeout: .now() + seconds) == .success
    }

    var speakerDelay: Double { shared.withLock { $0.delay } }

    /// The sound that is leaving the speakers at `now` (Bluetooth plays it late).
    func frame(at now: Double) -> AudioFrame {
        shared.withLock { s in
            let t = now - s.delay
            guard let f = s.frames.last(where: { $0.time <= t }), t - f.time < 0.15 else { return AudioFrame() }
            return f
        }
    }

    func takeBeats(at now: Double) -> [Beat] {
        shared.withLock { s in
            let due = s.beats.filter { $0.time <= now - s.delay }
            s.beats.removeAll { $0.time <= now - s.delay }
            return due.filter { now - s.delay - $0.time < 0.2 }
        }
    }

    /// How late the speakers or headphones play what the tap hears, in seconds.
    var delay: Double { shared.withLock { $0.delay } }

    /// `hearing` is sound in the last 3 s, not sound ever: a tap can go deaf (in a sleep, a lock or a change of speakers)
    /// and must not go on looking fine. `quiet`: it heard sound before but none lately, a pause in the music or a deaf
    /// tap. `silent`: it has heard nothing at all since launch, most likely for want of the permission. A new tap is
    /// `starting` for 5 s, or 2 s once some tap has heard (the permission is there, so it should hear at once).
    enum State: Equatable { case off, starting, hearing, quiet, silent, failed(String) }
    var state: State { state(at: CACurrentMediaTime()) }
    var forced: State?                      // --check light: the tap says this, whatever it hears
    func state(at now: Double) -> State {
        if let forced { return forced }
        return shared.withLock { s in
            guard s.wanted else { return .off }
            if let e = s.error { return .failed(e) }
            guard let t = s.started else { return .off }
            if let h = s.heardAt, now - h < 3 { return .hearing }
            if s.heardAt == nil, now - t <= (s.everHeard ? 2 : 5) { return .starting }
            return s.everHeard ? .quiet : .silent
        }
    }

    private func open() {
        shared.withLock { $0.opening = true }
        defer { shared.withLock { $0.opening = false } }
        close()
        let d = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        d.name = "Afterglow"
        d.isPrivate = true
        d.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(d, &tap) == noErr else { return fail("macOS refused the audio tap.") }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32, format.mSampleRate > 0
        else { return fail("The output device uses an unexpected audio format.") }

        // The private device holds only the tap: no input, so Bluetooth headphones stay in music mode.
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Afterglow",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: d.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &device) == noErr else { return fail("Could not open the audio tap.") }

        let analyser = Analyser(rate: format.mSampleRate)
        self.analyser = analyser
        let delay = AudioTap.outputDelay()
        let deafFrom = AudioTap.deaf.from > 0 && Date().timeIntervalSince1970 < AudioTap.deaf.to ? AudioTap.deaf.from : nil
        shared.withLock { $0.delay = delay; $0.started = CACurrentMediaTime(); $0.error = nil }     // (an earlier failure no longer stands)
        var mono: [Float] = []
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, io) { [weak self] _, input, _, _, _ in
            guard let self else { return }
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = buffers.first, first.mNumberChannels > 0 else { return }
            let count = Int(first.mDataByteSize) / 4 / Int(first.mNumberChannels)
            mono.removeAll(keepingCapacity: true)
            mono.append(contentsOf: repeatElement(0, count: count))
            var channels: Float = 0
            for b in buffers {
                guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let c = Int(b.mNumberChannels)
                for ch in 0..<c {
                    vDSP_vadd(mono, 1, p + ch, vDSP_Stride(c), &mono, 1, vDSP_Length(min(count, Int(b.mDataByteSize) / 4 / c)))
                    channels += 1
                }
            }
            var gain = 1 / max(1, channels)
            vDSP_vsmul(mono, 1, &gain, &mono, 1, vDSP_Length(count))
            if let deafFrom, Date().timeIntervalSince1970 >= deafFrom { vDSP_vclr(&mono, 1, vDSP_Length(count)) }
            let heardAt = CACurrentMediaTime(), found = mono.withUnsafeBufferPointer { analyser.feed($0, time: heardAt) }
            self.shared.withLock { s in
                s.frames.append(contentsOf: found.frames)
                if s.frames.count > 120 { s.frames.removeFirst(s.frames.count - 120) }
                s.beats.append(contentsOf: found.beats)
                if s.beats.count > 12 { s.beats.removeFirst(s.beats.count - 12) }
                if let h = analyser.heardAt { s.heardAt = h; s.everHeard = true }
            }
        }
        guard status == noErr, AudioDeviceStart(device, proc) == noErr else { return fail("Could not start the audio tap.") }
    }

    /// For testing a tap that goes deaf, as after a sleep: `-testDeafFrom <unix time> -testDeafTo <unix time>`. A tap opened
    /// before `to` hears only silence from `from` on, for good; one opened after `to` hears. Unset, nothing changes.
    private static let deaf = (from: UserDefaults.standard.double(forKey: "testDeafFrom"), to: UserDefaults.standard.double(forKey: "testDeafTo"))

    /// For testing without the sound permission: `-testSound <file> -testSoundAt <unix time it started>`.
    /// Feeds a looping file through the same path, as if it were being heard.
    /// Opened again like a tap (`restart`), and deaf like one with `-testDeafFrom` and `-testDeafTo`.
    private func pretend(_ path: String) {
        close()
        guard let (mono, rate) = try? Check.samples(path), !mono.isEmpty else { return fail("cannot read \(path)") }
        let analyser = Analyser(rate: rate)
        let began = UserDefaults.standard.double(forKey: "testSoundAt") - Date().timeIntervalSince1970 + CACurrentMediaTime()
        var fed = Int((CACurrentMediaTime() - began) * rate)
        let deafFrom = AudioTap.deaf.from > 0 && Date().timeIntervalSince1970 < AudioTap.deaf.to ? AudioTap.deaf.from : nil
        shared.withLock { $0.started = CACurrentMediaTime(); $0.error = nil }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(1))
        t.setEventHandler { [self] in
            guard wanted else { return t.cancel() }
            let now = CACurrentMediaTime(), due = Int((now - began) * rate)
            guard due > fed, fed >= 0 else { return }
            var part = (fed..<due).map { mono[$0 % mono.count] }
            fed = due
            if let deafFrom, Date().timeIntervalSince1970 >= deafFrom { part = [Float](repeating: 0, count: part.count) }
            let found = part.withUnsafeBufferPointer { analyser.feed($0, time: now) }
            shared.withLock { s in
                s.frames = (s.frames + found.frames).suffix(120)
                s.beats = (s.beats + found.beats).suffix(12)
                if let h = analyser.heardAt { s.heardAt = h; s.everHeard = true }
            }
        }
        t.resume()
        feeder = t
    }
    private var feeder: DispatchSourceTimer?

    private func close() {
        feeder?.cancel()
        feeder = nil
        if let proc, device != kAudioObjectUnknown {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        proc = nil
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
        analyser = nil
        shared.withLock { $0 = Shared(wanted: $0.wanted, opening: $0.opening, everHeard: $0.everHeard) }
    }

    private func fail(_ text: String) {
        close()
        shared.withLock { $0.error = text }
    }

    /// Speakers or headphones changed: start again on the new device (`open` clears a failure on the old one).
    private func watchOutput() {
        guard !listening else { return }
        listening = true
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue) { [weak self] _, _ in
            guard let self, self.wanted else { return }
            self.open()
        }
    }

    private static func outputDelay() -> Double {
        func read<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ value: T) -> T {
            var a = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            var v = value, size = UInt32(MemoryLayout<T>.size)
            return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : value
        }
        let out = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, AudioObjectID(0))
        guard out != 0 else { return 0 }
        let rate = read(out, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(48000))
        let latency = read(out, kAudioDevicePropertyLatency, kAudioObjectPropertyScopeOutput, UInt32(0))
        let safety = read(out, kAudioDevicePropertySafetyOffset, kAudioObjectPropertyScopeOutput, UInt32(0))
        return min(0.6, Double(latency + safety) / max(rate, 8000))
    }
}
