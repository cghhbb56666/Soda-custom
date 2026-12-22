import Foundation
import os
import AVFoundation
import MediaToolbox

enum EQPreset: String, CaseIterable, Identifiable {
    case off, pop, rock, jazz, classical, bass, vocal, bright, electronic, acoustic
    var id: String { rawValue }
    var name: String {
        switch self {
        case .off: return "关闭"
        case .bass: return "低音增强"
        case .vocal: return "人声"
        case .bright: return "明亮"
        case .pop: return "流行"
        case .classical: return "古典"
        case .rock: return "摇滚"
        case .jazz: return "爵士"
        case .electronic: return "电子"
        case .acoustic: return "原声"
        }
    }
    // Gains in dB at 60 / 230 / 910 / 3600 / 14000 Hz.
    var gains: [Double] {
        switch self {
        case .off: return [0, 0, 0, 0, 0]
        case .bass: return [6, 4, 0, 0, 0]
        case .vocal: return [-2, 0, 4, 3, 0]
        case .bright: return [0, 0, 1, 4, 6]
        case .pop: return [4, 2, 0, 3, 4]
        case .classical: return [3, 1, 0, 2, 3]
        case .rock: return [5, 3, -1, 3, 5]
        case .jazz: return [3, 2, 2, 2, 3]
        case .electronic: return [6, 3, 0, 2, 5]
        case .acoustic: return [3, 2, 3, 3, 2]
        }
    }
}

/// One complete, consistent view of the EQ settings: the five
/// band gains, the makeup gain and the version they belong to
/// always travel together, so a render callback can never mix
/// half of one preset with half of the next.
struct EQSnapshot: Equatable {
    var gains: [Double]
    var makeup: Double
    var version: Int

    static let flat = EQSnapshot(gains: [0, 0, 0, 0, 0], makeup: 1, version: 0)

    /// Gains are clamped to a sane range and non-finite values
    /// become flat, so no caller can poison the filters.
    static func sanitized(gains: [Double], makeup: Double,
                          version: Int) -> EQSnapshot {
        var clean = [Double](repeating: 0, count: 5)
        for band in 0..<5 where band < gains.count {
            let gain = gains[band]
            clean[band] = gain.isFinite ? min(max(gain, -12), 12) : 0
        }
        let cleanMakeup = makeup.isFinite ? min(max(makeup, 0.25), 1) : 1
        return EQSnapshot(gains: clean, makeup: cleanMakeup, version: version)
    }
}

/// EQ settings shared between the thread that picks a preset and
/// every audio render callback that reads it (the playing deck,
/// a prepared next deck and a fading deck can all hold taps on
/// the same state at once).
///
/// The writer takes an unfair lock for the few stores that
/// publish a new snapshot. The render callback only ever
/// *try*-locks: if a preset change is mid-publish it keeps its
/// previous targets for that one buffer and picks the new
/// snapshot up on the next, so the realtime path never blocks,
/// never allocates and never reads a torn mix of two presets.
final class EQState: @unchecked Sendable {
    static let frequencies: [Double] = [60, 230, 910, 3600, 14000]

    private let lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
    private var published = EQSnapshot.flat

    init() { lock.initialize(to: os_unfair_lock()) }
    deinit {
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    func set(_ preset: EQPreset) {
        set(gains: preset.gains, makeup: preset == .off ? 1.0 : 0.9)
    }

    func set(gains: [Double], makeup: Double) {
        os_unfair_lock_lock(lock)
        published = EQSnapshot.sanitized(gains: gains, makeup: makeup,
                                         version: published.version + 1)
        os_unfair_lock_unlock(lock)
    }

    /// The current snapshot, or nil when a publish is in flight
    /// and the caller should keep what it already has. Safe on
    /// the realtime path: no blocking and no allocation (the
    /// gains array is shared copy-on-write and is never mutated
    /// after publishing, so copying the snapshot only retains).
    func snapshot() -> EQSnapshot? {
        guard os_unfair_lock_trylock(lock) else { return nil }
        let copy = published
        os_unfair_lock_unlock(lock)
        return copy
    }

    /// Blocking read for non-realtime callers (tests, settings).
    var currentSnapshot: EQSnapshot {
        os_unfair_lock_lock(lock)
        let copy = published
        os_unfair_lock_unlock(lock)
        return copy
    }
}

private struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    mutating func resetHistory() { x1 = 0; x2 = 0; y1 = 0; y2 = 0 }
    mutating func setPeaking(frequency: Double, gainDB: Double, sampleRate: Double) {
        // Above ~45% of the sample rate the peaking section goes
        // unstable (poles leave the unit circle) and the state
        // blows up to NaN; bypass the band instead.
        // Never reset x/y history on a coefficient change:
        // zeroing the state mid-stream is an audible click.
        // Identity coefficients keep tracking the signal, so
        // ramping a band to/from 0 dB stays seamless.
        if !gainDB.isFinite || abs(gainDB) < 0.01 || !sampleRate.isFinite
            || sampleRate <= 0 || !frequency.isFinite
            || frequency <= 0 || frequency >= sampleRate * 0.45 {
            b0 = 1; b1 = 0; b2 = 0; a1 = 0; a2 = 0
            return
        }
        let a = pow(10.0, gainDB / 40.0)
        let w = 2.0 * Double.pi * frequency / sampleRate
        let alpha = sin(w) / 2.0 // Q = 1
        let cosw = cos(w)
        let a0 = 1.0 + alpha / a
        b0 = (1.0 + alpha * a) / a0
        b1 = (-2.0 * cosw) / a0
        b2 = (1.0 - alpha * a) / a0
        a1 = (-2.0 * cosw) / a0
        a2 = (1.0 - alpha / a) / a0
    }
    mutating func process(_ rawX: Double) -> Double {
        // A non-finite sample must not enter the history: stored
        // as-is it would poison the next two outputs as well.
        let x = rawX.isFinite ? rawX : 0
        var y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        if !y.isFinite {
            resetHistory()
            y = x
        } else if abs(y) < 1e-15 {
            // Flush denormals: a decaying tail crawling through
            // subnormal values can cost far more CPU per sample.
            y = 0
        }
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}

/// Per-tap render state. Everything the callback touches lives
/// in fixed buffers allocated once here: no arrays to copy, no
/// reference-count traffic, no growth on the realtime path.
private final class EQTapContext {
    static let maxChannels = 8
    static let bandCount = 5
    let state: EQState
    var sampleRate = 44100.0
    var isFloat32 = false
    private let filters: UnsafeMutableBufferPointer<Biquad>
    private let currentGains: UnsafeMutableBufferPointer<Double>
    private let targetGains: UnsafeMutableBufferPointer<Double>
    var appliedVersion = -1
    var appliedChannels = 0
    // Smoothed values actually driving the filters. On a preset
    // switch these glide to the new targets over ~60 ms instead
    // of jumping in one buffer, which clicked and felt abrupt.
    var currentMakeup = 1.0
    var targetMakeup = 1.0
    var smoothing = false
    var framesSinceCoeffUpdate = 0

    init(state: EQState) {
        self.state = state
        filters = UnsafeMutableBufferPointer.allocate(
            capacity: Self.maxChannels * Self.bandCount)
        filters.initialize(repeating: Biquad())
        currentGains = UnsafeMutableBufferPointer.allocate(capacity: Self.bandCount)
        currentGains.initialize(repeating: 0)
        targetGains = UnsafeMutableBufferPointer.allocate(capacity: Self.bandCount)
        targetGains.initialize(repeating: 0)
    }

    deinit {
        filters.deinitialize()
        filters.deallocate()
        currentGains.deinitialize()
        currentGains.deallocate()
        targetGains.deinitialize()
        targetGains.deallocate()
    }

    /// A new format (sample rate or layout change) invalidates
    /// the filter history: samples recorded at the old rate
    /// would ring through coefficients computed for the new one.
    func prepare(sampleRate newRate: Double, isFloat32 newIsFloat32: Bool) {
        sampleRate = newRate.isFinite && newRate > 0 ? newRate : 44100
        isFloat32 = newIsFloat32
        appliedVersion = -1
        appliedChannels = 0
        smoothing = false
        framesSinceCoeffUpdate = 0
        for index in filters.indices { filters[index].resetHistory() }
    }

    /// Pick up a preset change. First sight (song start) snaps
    /// so playback begins at the chosen preset; later changes
    /// only move the targets and let advanceFrame() glide. A
    /// publish caught mid-flight keeps the old targets for this
    /// buffer instead of blocking the render thread.
    func refreshTargets(channelCount: Int) {
        let count = min(max(channelCount, 0), Self.maxChannels)
        if appliedChannels != count {
            appliedChannels = count
            writeCoefficients(channelCount: count)
        }
        guard let snapshot = state.snapshot(),
              appliedVersion != snapshot.version else { return }
        let first = appliedVersion < 0
        appliedVersion = snapshot.version
        for band in 0..<Self.bandCount {
            targetGains[band] = snapshot.gains[band]
        }
        targetMakeup = snapshot.makeup
        if first {
            for band in 0..<Self.bandCount {
                currentGains[band] = targetGains[band]
            }
            currentMakeup = targetMakeup
            smoothing = false
            writeCoefficients(channelCount: count)
        } else {
            smoothing = true
            framesSinceCoeffUpdate = 0
        }
    }

    func writeCoefficients(channelCount: Int) {
        for channel in 0..<channelCount {
            for band in 0..<Self.bandCount {
                filters[channel * Self.bandCount + band].setPeaking(
                    frequency: EQState.frequencies[band],
                    gainDB: currentGains[band], sampleRate: sampleRate)
            }
        }
    }

    /// One frame of the glide. Coefficients are rewritten every
    /// 32 frames (~0.7 ms): per-sample trig would burn the
    /// render thread, and 32-frame steps are inaudible.
    func advanceFrame() {
        guard smoothing else { return }
        let alpha = 1.0 - exp(-1.0 / (0.06 * sampleRate))
        var settled = true
        for band in 0..<Self.bandCount {
            currentGains[band] += (targetGains[band] - currentGains[band]) * alpha
            if abs(targetGains[band] - currentGains[band]) > 0.01 { settled = false }
        }
        currentMakeup += (targetMakeup - currentMakeup) * alpha
        if abs(targetMakeup - currentMakeup) > 0.001 { settled = false }
        framesSinceCoeffUpdate += 1
        if framesSinceCoeffUpdate >= 32 || settled {
            framesSinceCoeffUpdate = 0
            if settled {
                for band in 0..<Self.bandCount {
                    currentGains[band] = targetGains[band]
                }
                currentMakeup = targetMakeup
                smoothing = false
            }
            writeCoefficients(channelCount: appliedChannels)
        }
    }

    /// Run one interleaved sample through its channel's bands.
    func process(channel: Int, sample: Float) -> Float {
        var value = Double(sample) * currentMakeup
        let base = channel * Self.bandCount
        for band in 0..<Self.bandCount {
            value = filters[base + band].process(value)
        }
        guard value.isFinite else { return 0 }
        return Float(min(max(value, -1), 1))
    }
}


/// Real PCM tap feed for the visualizer. The EQ tap already runs
/// on every item; after processing, the mono mix of the actual
/// output samples is copied into a fixed ring buffer. The render
/// callback only try-locks and copies, so it never blocks audio.
/// No samples means no motion: the visualizer decays to rest
/// instead of drawing a decorative pattern.
final class SodaVisualizerFeed: @unchecked Sendable {
    static let shared = SodaVisualizerFeed()
    private let capacity = 4096
    private let buffer: UnsafeMutableBufferPointer<Float>
    private let lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
    private var writeIndex = 0
    private var totalWritten: UInt64 = 0
    private var sampleRate: Double = 44100

    init() {
        buffer = UnsafeMutableBufferPointer.allocate(capacity: capacity)
        buffer.initialize(repeating: 0)
        lock.initialize(to: os_unfair_lock())
    }

    deinit {
        buffer.deinitialize()
        buffer.deallocate()
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    /// Called on the audio render thread with the processed
    /// buffers. Copies at most one buffer of mono samples.
    func ingest(buffers: UnsafeMutableAudioBufferListPointer,
                frames: Int, rate: Double) {
        guard frames > 0, os_unfair_lock_trylock(lock) else { return }
        defer { os_unfair_lock_unlock(lock) }
        if rate.isFinite, rate > 0 { sampleRate = rate }
        for frame in 0..<frames {
            var sum: Float = 0
            var channels = 0
            for bufferIndex in buffers.indices {
                let audioBuffer = buffers[bufferIndex]
                let perChannel = Int(audioBuffer.mNumberChannels)
                guard perChannel > 0, let data = audioBuffer.mData else { continue }
                let samples = data.assumingMemoryBound(to: Float.self)
                for offset in 0..<perChannel {
                    let value = samples[frame * perChannel + offset]
                    if value.isFinite { sum += value }
                    channels += 1
                }
            }
            buffer[writeIndex] = channels > 0 ? sum / Float(channels) : 0
            writeIndex = (writeIndex + 1) % capacity
            totalWritten &+= 1
        }
    }

    /// Latest samples in playback order, plus a counter the UI
    /// uses to tell live audio from a paused deck.
    func snapshot(count: Int = 2048) -> (samples: [Float], sampleRate: Double, counter: UInt64) {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        let wanted = min(max(count, 0), capacity)
        var samples: [Float] = []
        samples.reserveCapacity(wanted)
        let start = (writeIndex - wanted + capacity) % capacity
        for offset in 0..<wanted {
            samples.append(buffer[(start + offset) % capacity])
        }
        return (samples, sampleRate, totalWritten)
    }
}

enum AudioEQ {
    /// Only plain 32-bit float linear PCM is processed; anything
    /// else (integer PCM, packed formats, a non-PCM stream)
    /// passes through untouched rather than being reinterpreted
    /// as floats.
    static func isProcessableFormat(_ format: AudioStreamBasicDescription) -> Bool {
        format.mFormatID == kAudioFormatLinearPCM
            && (format.mFormatFlags & AudioFormatFlags(kAudioFormatFlagIsFloat)) != 0
            && (format.mFormatFlags & AudioFormatFlags(kAudioFormatFlagIsSignedInteger)) == 0
            && format.mBitsPerChannel == 32
            && format.mChannelsPerFrame > 0
    }

    static func attach(to item: AVPlayerItem, state: EQState) async {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
        let context = EQTapContext(state: state)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(context).toOpaque(),
            init: { _, clientInfo, tapStorage in
                tapStorage.pointee = clientInfo
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<EQTapContext>.fromOpaque(storage).release()
            },
            prepare: { tap, _, format in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let ctx = Unmanaged<EQTapContext>.fromOpaque(storage).takeUnretainedValue()
                ctx.prepare(sampleRate: format.pointee.mSampleRate,
                            isFloat32: AudioEQ.isProcessableFormat(format.pointee))
            },
            unprepare: { _ in },
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
                guard status == noErr else { return }
                let storage = MTAudioProcessingTapGetStorage(tap)
                let ctx = Unmanaged<EQTapContext>.fromOpaque(storage).takeUnretainedValue()
                guard ctx.isFloat32 else { return }
                let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                let channelCount = buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
                guard channelCount > 0 else { return }
                ctx.refreshTargets(channelCount: channelCount)
                // Only the frames the source actually produced:
                // writing past them would scribble on stale
                // buffer contents the caller never asked for.
                let produced = max(Int(numberFramesOut.pointee), 0)
                var frameLimit = Int.max
                for buffer in buffers where buffer.mNumberChannels > 0 && buffer.mData != nil {
                    let capacity = Int(buffer.mDataByteSize)
                        / (MemoryLayout<Float>.size * Int(buffer.mNumberChannels))
                    frameLimit = min(frameLimit, capacity)
                }
                let frames = min(frameLimit == Int.max ? 0 : frameLimit, produced)
                guard frames > 0 else { return }
                // Frame-outer so the preset glide advances once
                // per frame across every buffer layout.
                for frame in 0..<frames {
                    ctx.advanceFrame()
                    var channel = 0
                    for bufferIndex in buffers.indices {
                        let buffer = buffers[bufferIndex]
                        let perChannel = Int(buffer.mNumberChannels)
                        defer { channel += perChannel }
                        guard perChannel > 0, let data = buffer.mData,
                              channel + perChannel <= EQTapContext.maxChannels else { continue }
                        let samples = data.assumingMemoryBound(to: Float.self)
                        for offset in 0..<perChannel {
                            let idx = frame * perChannel + offset
                            samples[idx] = ctx.process(
                                channel: channel + offset, sample: samples[idx])
                        }
                    }
                }
                SodaVisualizerFeed.shared.ingest(
                    buffers: buffers, frames: frames, rate: ctx.sampleRate)
            })
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault, &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard status == noErr, let tap else {
            // Creation failed before the tap took ownership:
            // release the retained context here or it leaks.
            Unmanaged<EQTapContext>.fromOpaque(callbacks.clientInfo!).release()
            return
        }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.setVolume(1, at: .zero)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        await MainActor.run { item.audioMix = mix }
    }
}
