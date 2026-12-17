import AVFoundation
import MediaToolbox
import os

/// Parámetros del procesado de audio compartidos con el hilo de audio.
/// El hilo principal escribe con cerrojo; el de audio solo lee si el cerrojo está libre
/// (nunca se bloquea, como exige el audio en tiempo real).
final class DSPParams {
    static let shared = DSPParams()

    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var version = 0
    private var enabled = false
    private var gains = [Float](repeating: 0, count: 10)
    private var preamp: Float = 0
    private var balance: Float = 0
    private var mono = false
    private var limiter = true
    private var normalize = false

    private init() {
        lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
    }

    func set(enabled: Bool, gains: [Float], preamp: Float, balance: Float, mono: Bool, limiter: Bool, normalize: Bool = false) {
        os_unfair_lock_lock(lock)
        self.enabled = enabled
        for i in 0..<10 { self.gains[i] = i < gains.count ? gains[i] : 0 }
        self.preamp = preamp
        self.balance = balance
        self.mono = mono
        self.limiter = limiter
        self.normalize = normalize
        version &+= 1
        os_unfair_lock_unlock(lock)
    }

    /// Hilo de audio: copia los parámetros si cambiaron.
    func sync(into ctx: TapContext) {
        guard os_unfair_lock_trylock(lock) else { return }
        if ctx.version != version {
            ctx.version = version
            ctx.enabled = enabled
            for i in 0..<10 { ctx.gains[i] = gains[i] }
            ctx.preGain = enabled ? powf(10, preamp / 20) : 1
            ctx.balance = balance
            ctx.mono = mono
            ctx.limiter = limiter
            ctx.normalize = normalize
            ctx.needsCoefficients = true
        }
        os_unfair_lock_unlock(lock)
    }
}

/// Estado del ecualizador de una canción: filtros biquad de 10 bandas
/// (estante de graves, 8 picos y estante de agudos), preamplificador, limitador suave,
/// balance y mono.
final class TapContext {
    static let frequencies: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let maxChannels = 8

    var version = -1
    var enabled = false
    var preGain: Float = 1
    var balance: Float = 0
    var mono = false
    var limiter = true
    var normalize = false
    var needsCoefficients = true

    /// Volumen uniforme: nivel medio al que se lleva cada canción (unos −18 dBFS).
    static let levelTarget: Float = 0.12
    private var level: Float = TapContext.levelTarget
    private var levelGain: Float = 1

    private var sampleRate: Double = 44100
    private var supported = false
    private var interleaved = false

    let gains = UnsafeMutablePointer<Float>.allocate(capacity: 10)
    private let coeffs = UnsafeMutablePointer<Float>.allocate(capacity: 50)
    private let active = UnsafeMutablePointer<Bool>.allocate(capacity: 10)
    private let state = UnsafeMutablePointer<Float>.allocate(capacity: 10 * 8 * 2)

    init() {
        gains.initialize(repeating: 0, count: 10)
        coeffs.initialize(repeating: 0, count: 50)
        active.initialize(repeating: false, count: 10)
        state.initialize(repeating: 0, count: 160)
    }

    deinit {
        gains.deallocate()
        coeffs.deallocate()
        active.deallocate()
        state.deallocate()
    }

    func prepare(_ format: AudioStreamBasicDescription) {
        sampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44100
        let flags = format.mFormatFlags
        supported = (flags & kAudioFormatFlagIsFloat) != 0 && format.mBitsPerChannel == 32
        interleaved = (flags & kAudioFormatFlagIsNonInterleaved) == 0
        state.update(repeating: 0, count: 160)
        level = Self.levelTarget
        levelGain = 1
        needsCoefficients = true
    }

    private func computeCoefficients() {
        needsCoefficients = false
        for b in 0..<10 {
            let g = Double(gains[b])
            let f0 = Self.frequencies[b]
            let wasActive = active[b]
            if abs(g) < 0.05 || f0 >= sampleRate * 0.45 {
                active[b] = false
                continue
            }
            let A = pow(10.0, g / 40.0)
            let w0 = 2.0 * Double.pi * f0 / sampleRate
            let cs = cos(w0)
            let sn = sin(w0)
            var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
            if b == 0 || b == 9 {
                let alpha = sn / 2 * 2.0.squareRoot()
                let sq = 2 * A.squareRoot() * alpha
                if b == 0 {
                    b0 = A * ((A + 1) - (A - 1) * cs + sq)
                    b1 = 2 * A * ((A - 1) - (A + 1) * cs)
                    b2 = A * ((A + 1) - (A - 1) * cs - sq)
                    a0 = (A + 1) + (A - 1) * cs + sq
                    a1 = -2 * ((A - 1) + (A + 1) * cs)
                    a2 = (A + 1) + (A - 1) * cs - sq
                } else {
                    b0 = A * ((A + 1) + (A - 1) * cs + sq)
                    b1 = -2 * A * ((A - 1) + (A + 1) * cs)
                    b2 = A * ((A + 1) + (A - 1) * cs - sq)
                    a0 = (A + 1) - (A - 1) * cs + sq
                    a1 = 2 * ((A - 1) - (A + 1) * cs)
                    a2 = (A + 1) - (A - 1) * cs - sq
                }
            } else {
                let alpha = sn / (2 * 1.41)
                b0 = 1 + alpha * A
                b1 = -2 * cs
                b2 = 1 - alpha * A
                a0 = 1 + alpha / A
                a1 = -2 * cs
                a2 = 1 - alpha / A
            }
            coeffs[b * 5 + 0] = Float(b0 / a0)
            coeffs[b * 5 + 1] = Float(b1 / a0)
            coeffs[b * 5 + 2] = Float(b2 / a0)
            coeffs[b * 5 + 3] = Float(a1 / a0)
            coeffs[b * 5 + 4] = Float(a2 / a0)
            if !wasActive {
                for c in 0..<Self.maxChannels {
                    state[(b * Self.maxChannels + c) * 2] = 0
                    state[(b * Self.maxChannels + c) * 2 + 1] = 0
                }
            }
            active[b] = true
        }
    }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        DSPParams.shared.sync(into: self)
        let stereoStage = mono || abs(balance) > 0.01
        guard supported, frames > 0, enabled || stereoStage || normalize else { return }
        if needsCoefficients { computeCoefficients() }

        if interleaved {
            guard buffers.count > 0, let raw = buffers[0].mData else { return }
            let ch = max(1, Int(buffers[0].mNumberChannels))
            let data = raw.assumingMemoryBound(to: Float.self)
            let n = min(frames, Int(buffers[0].mDataByteSize) / (4 * ch))
            if enabled {
                for c in 0..<min(ch, Self.maxChannels) { processChannel(data + c, count: n, stride: ch, channel: c) }
            }
            if stereoStage && ch >= 2 { stereo(data, data + 1, count: n, stride: ch) }
        } else {
            var c = 0
            for buffer in buffers {
                if enabled, c < Self.maxChannels, let raw = buffer.mData {
                    let n = min(frames, Int(buffer.mDataByteSize) / 4)
                    processChannel(raw.assumingMemoryBound(to: Float.self), count: n, stride: 1, channel: c)
                }
                c += 1
            }
            if stereoStage, buffers.count >= 2, let l = buffers[0].mData, let r = buffers[1].mData {
                let n = min(frames, Int(buffers[0].mDataByteSize) / 4, Int(buffers[1].mDataByteSize) / 4)
                stereo(l.assumingMemoryBound(to: Float.self), r.assumingMemoryBound(to: Float.self), count: n, stride: 1)
            }
        }
        if normalize { applyLevel(buffers, frames: frames) }
    }

    /// Volumen uniforme: sigue el nivel medio de la canción (unos 3 s; más rápido si sube de golpe)
    /// y la sube o baja hacia el mismo nivel (entre −10 y +9,5 dB), con un limitador suave.
    private func applyLevel(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        var sum: Float = 0
        var count = 0
        for buffer in buffers {
            guard let raw = buffer.mData else { continue }
            let n = Int(buffer.mDataByteSize) / 4
            let p = raw.assumingMemoryBound(to: Float.self)
            var i = 0
            while i < n { let x = p[i]; sum += x * x; i += 1 }
            count += n
        }
        guard count > 0 else { return }
        let rms = (sum / Float(count)).squareRoot()
        if rms > 0.003 {   // los silencios no cuentan
            let seconds: Float = rms > level * 1.5 ? 0.6 : 3
            let a = min(1, Float(frames) / (Float(sampleRate) * seconds))
            level += (rms - level) * a
        }
        let wanted = min(max(Self.levelTarget / max(level, 0.0001), 0.3), 3.0)
        let start = levelGain
        let perFrame = (wanted - start) / Float(max(frames, 1))
        for buffer in buffers {
            guard let raw = buffer.mData else { continue }
            let channels = max(1, Int(buffer.mNumberChannels))
            let n = Int(buffer.mDataByteSize) / 4
            let p = raw.assumingMemoryBound(to: Float.self)
            var i = 0
            while i < n {
                let g = start + perFrame * Float(i / channels)
                var x = p[i] * g
                let a = abs(x)
                if a > 0.85 {
                    let y = 0.85 + 0.15 * tanh((a - 0.85) / 0.15)
                    x = x < 0 ? -y : y
                }
                p[i] = x
                i += 1
            }
        }
        levelGain = wanted
    }

    private func processChannel(_ p: UnsafeMutablePointer<Float>, count: Int, stride: Int, channel: Int) {
        let g = preGain
        if g != 1 {
            var i = 0
            while i < count { p[i * stride] *= g; i += 1 }
        }
        for b in 0..<10 where active[b] {
            let b0 = coeffs[b * 5], b1 = coeffs[b * 5 + 1], b2 = coeffs[b * 5 + 2]
            let a1 = coeffs[b * 5 + 3], a2 = coeffs[b * 5 + 4]
            let s = state + (b * Self.maxChannels + channel) * 2
            var z1 = s[0], z2 = s[1]
            var i = 0
            while i < count {
                let x = p[i * stride]
                let y = b0 * x + z1
                z1 = b1 * x - a1 * y + z2
                z2 = b2 * x - a2 * y
                p[i * stride] = y
                i += 1
            }
            // Evita números subnormales en silencios largos.
            s[0] = abs(z1) < 1e-15 ? 0 : z1
            s[1] = abs(z2) < 1e-15 ? 0 : z2
        }
        if limiter {
            let t: Float = 0.85
            var i = 0
            while i < count {
                let x = p[i * stride]
                let a = abs(x)
                if a > t {
                    let y = t + (1 - t) * tanh((a - t) / (1 - t))
                    p[i * stride] = x < 0 ? -y : y
                }
                i += 1
            }
        }
    }

    private func stereo(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int, stride: Int) {
        let lg: Float = balance > 0 ? 1 - balance : 1
        let rg: Float = balance < 0 ? 1 + balance : 1
        var i = 0
        while i < count {
            var a = l[i * stride], b = r[i * stride]
            if mono {
                let m = (a + b) * 0.5
                a = m
                b = m
            }
            l[i * stride] = a * lg
            r[i * stride] = b * rg
            i += 1
        }
    }
}

// MARK: - MTAudioProcessingTap (el ecualizador se engancha a cada canción de AVPlayer)

private let tapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, tapStorageOut in
    tapStorageOut.pointee = clientInfo
}

private let tapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let tapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
    let ctx = Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    ctx.prepare(format.pointee)
}

private let tapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let tapProcess: MTAudioProcessingTapProcessCallback = { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
    guard status == noErr else { return }
    let ctx = Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    ctx.process(UnsafeMutableAudioBufferListPointer(bufferListInOut), frames: Int(numberFramesOut.pointee))
}

enum EQTap {
    /// Crea un AVAudioMix con el ecualizador para la pista de audio indicada.
    static func audioMix(for track: AVAssetTrack) -> AVAudioMix? {
        let context = TapContext()
        let info = Unmanaged.passRetained(context).toOpaque()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: Int32(kMTAudioProcessingTapCallbacksVersion_0),
            clientInfo: info,
            init: tapInit,
            finalize: tapFinalize,
            prepare: tapPrepare,
            unprepare: tapUnprepare,
            process: tapProcess)
        var tapOut: Unmanaged<MTAudioProcessingTap>?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                                kMTAudioProcessingTapCreationFlag_PostEffects, &tapOut)
        guard status == noErr, let tapOut else {
            Unmanaged<TapContext>.fromOpaque(info).release()
            return nil
        }
        let tap = tapOut.takeRetainedValue()
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }

    /// Engancha el ecualizador a una canción (cuando AVFoundation ha leído sus pistas).
    static func attach(to item: AVPlayerItem) {
        let asset = item.asset
        Task {
            guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
                  let track = tracks.first,
                  let mix = audioMix(for: track) else { return }
            await MainActor.run { item.audioMix = mix }
        }
    }
}
