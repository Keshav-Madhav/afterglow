// NOT part of the app. Follows the singer with the system's voice isolation to time words inside a line.
// On synthetic speech it was far better than estimating (142 against 469 ms); on real singing it was no better
// and sometimes worse, so it was taken out. Tuning it needs measurements from more real songs.

import AVFoundation
import Accelerate

/// What the singer is doing, every hundredth of a second.
struct VoiceFrame { var time: Double, level: Float, rise: Float }      // level in dB; rise: how much the sound just changed, as at a new syllable

/// Picks the voice out of the music with the system's own sound isolation, on this Mac, as it plays.
final class VoiceFinder {
    private let engine = AVAudioEngine(), format: AVAudioFormat, out: AVAudioPCMBuffer
    private var waiting: [Float] = [], chunk: [Float] = []
    private var ring: [Float], power: [Float] = [0, 0, 0], window: [Float], base = [Float](repeating: -5, count: 18)
    private let hop: Int, size = 2048, width: Int, setup: FFTSetup, rate: Double, delay: Double

    init?(rate: Double) {
        guard let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 4096), let s = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2)) else { return nil }
        (format, out, setup, self.rate, hop, width) = (f, b, s, rate, Int(rate / 100), Int(rate * 0.032))
        ring = [Float](repeating: 0, count: width)
        window = ring
        vDSP_hann_window(&window, vDSP_Length(width), Int32(vDSP_HANN_NORM))
        let isolate = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        delay = isolate.auAudioUnit.latency + 0.016
        let source = AVAudioSourceNode(format: f) { _, _, n, list in
            let p = UnsafeMutableAudioBufferListPointer(list)[0].mData!.assumingMemoryBound(to: Float.self), have = min(Int(n), VoiceFinder.feeding.count)
            for i in 0..<have { p[i] = VoiceFinder.feeding[i] }
            for i in have..<Int(n) { p[i] = 0 }
            return noErr
        }
        engine.attach(source)
        engine.attach(isolate)
        engine.connect(source, to: isolate, format: f)
        engine.connect(isolate, to: engine.mainMixerNode, format: f)
        AudioUnitSetParameter(isolate.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0)
        AudioUnitSetParameter(isolate.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), kAudioUnitScope_Global, 0, Float(kAUSoundIsolationSoundType_Voice), 0)
        do { try engine.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 4096); try engine.start() } catch { return nil }
    }
    deinit { engine.stop(); vDSP_destroy_fftsetup(setup) }
    private var loud: Float = 0, gain: Float = 1
    private static var feeding: [Float] = []                              // only touched on the audio queue, during `feed`

    /// `time` is when the last sample was captured.
    func feed(_ mono: UnsafeBufferPointer<Float>, time: Double) -> [VoiceFrame] {
        var frames: [VoiceFrame] = [], done = 0
        while done < mono.count {
            let n = min(4096, mono.count - done)
            var e: Float = 0
            vDSP_measqv(mono.baseAddress! + done, 1, &e, vDSP_Length(n))
            if e > 1e-10 {
                loud += (e - loud) * Float(1 - exp(-Double(n) / rate / (e > loud ? 0.4 : 4)))
                let want = min(300, max(0.2, 0.12 / sqrt(max(loud, 1e-10))))
                gain += (want - gain) * 0.1
            }
            VoiceFinder.feeding = mono[done..<done + n].map { max(-1, min(1, $0 * gain)) }
            guard (try? engine.renderOffline(AVAudioFrameCount(n), to: out)) == .success, let p = out.floatChannelData?[0] else { return frames }
            done += n
            waiting.append(contentsOf: UnsafeBufferPointer(start: p, count: Int(out.frameLength)))
            while waiting.count >= hop {
                let part = Array(waiting[0..<hop])
                waiting.removeFirst(hop)
                frames.append(look(part, time - Double(mono.count - done + waiting.count) / rate - delay))
            }
        }
        return frames
    }

    private func look(_ part: [Float], _ time: Double) -> VoiceFrame {
        var e: Float = 0
        vDSP_measqv(part, 1, &e, vDSP_Length(hop))
        power.removeFirst()
        power.append(e)
        ring.removeFirst(hop)
        ring.append(contentsOf: part)
        var x = [Float](repeating: 0, count: size)
        vDSP_vmul(ring, 1, window, 1, &x, 1, vDSP_Length(width))
        var re = [Float](repeating: 0, count: size / 2), im = re, mag = re
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in
            var split = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
            x.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(size / 2)) }
            vDSP_fft_zrip(setup, &split, 1, 11, FFTDirection(FFT_FORWARD))
            vDSP_zvmags(&split, 1, &mag, 1, vDSP_Length(size / 2))
        } }
        var rise: Float = 0
        let bin = Float(rate) / Float(size)
        for b in 0..<18 {
            let lo = max(1, Int(200 * pow(25, Float(b) / 18) / bin)), hi = max(lo + 1, Int(200 * pow(25, Float(b + 1) / 18) / bin))
            var s: Float = 0
            for k in lo..<hi { s += mag[k] }
            let v = log10(1e-6 + sqrt(s / Float(hi - lo)) * 0.5)
            rise += max(0, v - base[b]) / 18
            base[b] += (v - base[b]) * 0.35
        }
        return VoiceFrame(time: time, level: 10 * log10((power[0] + power[1] + power[2]) / 3 + 1e-12), rise: rise)
    }
}

/// Moves the words of a line with the singer: they wait when the voice pauses or holds a note, hurry when it hurries,
/// and land on new syllables. Line starts come from the lyrics; only what is inside a line is paced.
/// The numbers were tuned against lines with known word times (`--check pace`).
final class WordPacer {
    private(set) var live: Lyrics                          // word times as they are turning out
    private let syllables: [[Double]], ends: [[Double]]    // per line: where every syllable starts, and where every word does, in weight
    private var line = -1, at = 0.0, voiced = 0.0, snaps = 0, linePace: Double?, pace: Double, past: [Double] = []
    private var peak: Float = -40, recent: [Float] = [], r1: Float = 0, r2: Float = 0, sinceOnset = 9.0, started = false, shown = 0
    private let usual: Double
    private var heard = 0, sung = 0, lastSung = -1.0, early: [(guess: Double, live: Double)] = []
    private let guess: Lyrics
    /// For `-trace`: how much of what it heard was singing, and the pace it has learnt against the first guess.
    var status: String { heard == 0 ? "voice: none yet" : String(format: "voice: singing %.0f%%, pace %.2f of the guess, last word %.2f s before the voice ends (guess %.2f) over %d lines", Double(sung) / Double(heard) * 100, pace / usual, mean(\.live), mean(\.guess), early.count) }
    private func mean(_ k: KeyPath<(guess: Double, live: Double), Double>) -> Double { early.isEmpty ? 0 : early.map { $0[keyPath: k] }.reduce(0, +) / Double(early.count) }

    init(_ l: Lyrics) {
        live = l
        guess = l
        ends = l.lines.map { $0.words.reduce(into: [0.0]) { $0.append($0.last! + Lyrics.weight($1.text)) } }
        syllables = l.lines.enumerated().map { n, line in
            var out: [Double] = [], from = 0.0
            for w in line.words { let k = Lyrics.weight(w.text), c = max(1, Lyrics.syllables(w.text)); out += (0..<c).map { from + Double($0) * k / Double(c) }; from += k }
            return out + [from]
        }
        usual = l.pace
        pace = l.pace
    }

    /// `position`: where in the song this frame was sung. `now`: where it is at this moment, as the words are shown.
    func hear(_ f: VoiceFrame, position t: Double, now: Double) {
        let dt = 0.01
        peak = max(peak - 0.002, f.level)
        let singing = f.level > max(peak - 26, -55)
        heard += 1
        if singing { sung += 1; if line < 0 || line + 1 >= live.lines.count || t < live.lines[line + 1].start - 0.12 { lastSung = t } }
        recent.append(f.rise)
        if recent.count > 120 { recent.removeFirst() }
        sinceOnset += dt
        let usually = recent.reduce(0, +) / Float(recent.count), onset = r1 >= f.rise && r1 > r2 && r1 > max(0.11, 1.2 * usually) && sinceOnset > 0.09 && singing
        (r2, r1) = (r1, f.rise)
        if onset { sinceOnset = 0 }

        while line + 1 < live.lines.count, t >= live.lines[line + 1].start - 0.05 { begin(line + 1) }
        guard line >= 0, shown < live.lines[line].words.count else { if line >= 0, singing { voiced += dt }; return }
        let all = ends[line][ends[line].count - 1], start = live.lines[line].start, next = line + 1 < live.lines.count ? live.lines[line + 1].start : .infinity
        if singing { started = true; voiced += dt }
        // No voice found although the line has begun: the isolation may miss this singer, so go at the usual pace.
        let deaf = voiced < 0.05 && t > start + 0.9
        let speed = linePace.map { 0.15 * pace + 0.85 * $0 } ?? pace
        if started || t > start + 0.35 {
            var r = singing || deaf ? 1 / speed : 0
            let left = max(0.05, next - 0.10 - t), need = (all - at) / left
            if next.isFinite, need > 0.9 / pace, singing || left < 0.5 { r = max(r, min(need, 4 / pace)) }
            let s = syllables[line], i = s.firstIndex { $0 > at + 1e-6 } ?? s.count - 1, to = s[i], from = s[max(0, i - 1)], part = (at - from) / max(1e-6, to - from)
            if onset, part > 0.25 {
                at = to
                snaps += 1
                if snaps > 1 { linePace = min(max(voiced / max(at, 1e-3), usual * 0.35), usual * 4) }
            } else { at += dt * r * (part > 0.92 ? 0.7 : 1) }
            at = min(at, all)
        }
        // Show what has been reached, a moment ahead so it lands on time, and expect the rest at this speed.
        let reach = at + (started || deaf ? 0.12 / speed : 0)
        var words = live.lines[line].words
        while shown < words.count, reach >= ends[line][shown] - 1e-4 {
            words[shown].start = now
            if shown > 0 { words[shown - 1].end = now }
            shown += 1
        }
        for j in shown..<max(shown, words.count) { words[j].start = now + max(0.02, (ends[line][j] - reach) * speed) }
        for j in max(0, shown - 1)..<words.count { words[j].end = j + 1 < words.count ? words[j + 1].start : min(next, words[j].start + (all - ends[line][j]) * speed) }
        live.set(words, line: line)
    }

    private func begin(_ n: Int) {
        if line >= 0, voiced > 0.3, live.lines[line].words.count > 2, lastSung > live.lines[line].start { early.append((lastSung - guess.lines[line].words.last!.start, lastSung - live.lines[line].words.last!.start)) }
        if line >= 0, voiced > 0.3, let all = ends[line].last {
            past.append(voiced / all)
            if past.count > 6 { past.removeFirst() }
            let s = (past + [usual]).sorted()
            pace = s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
        (line, at, voiced, snaps, linePace, started) = (n, 0, 0, 0, nil, false)
        shown = 1                                              // the first word comes with the line
        if n > 0, var last = live.lines[n - 1].words.last, last.end > live.lines[n].start { last.end = live.lines[n].start; var w = live.lines[n - 1].words; w[w.count - 1] = last; live.set(w, line: n - 1) }
    }

    /// After a jump: forget where it was, keep what was learnt about the singer.
    func jumped(to t: Double, original: Lyrics) {
        line = (original.lines.lastIndex { $0.start <= t }) ?? -1
        live = original
        (at, voiced, snaps, linePace, started) = (0, 0, 0, nil, false)
        shown = line >= 0 ? original.lines[line].words.count : 0              // joined in the middle of a line: leave that one as it is
    }
}
