import Accelerate
import Foundation

/// High-clarity real-time speech enhancement for 16 kHz mono Float32 microphone audio.
/// Pipeline:
///   1. 4th-order Butterworth high-pass (115 Hz, -24 dB/oct) + low-pass (7.0 kHz)
///   2. 512-pt Sine-windowed STFT spectral suppression with speech-band SNR noise tracking
///   3. Speech-aware soft pause gate (crushes loud fan/AC roar between words without chopping tails)
///   4. Speech presence peaking EQ (+4 dB @ 2.6 kHz) for crisp consonants & ASR clarity
///   5. Speech-gated Automatic Gain Control (AGC, up to +15.5 dB) + soft limiter (loud & clear voice)
final class VoiceIsolationProcessor {
    private struct BiquadState {
        var b0: Float
        var b1: Float
        var b2: Float
        var a1: Float
        var a2: Float
        var z1: Float = 0
        var z2: Float = 0

        mutating func reset() {
            z1 = 0
            z2 = 0
        }

        mutating func process(_ x: Float) -> Float {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }

        static func highPass(sampleRate: Float, cutoffHz: Float, q: Float = 0.70710678) -> BiquadState {
            let w0 = 2.0 * Float.pi * cutoffHz / sampleRate
            let cosW = cosf(w0)
            let alpha = sinf(w0) / (2.0 * q)
            let a0 = 1.0 + alpha
            return BiquadState(
                b0: ((1.0 + cosW) * 0.5) / a0,
                b1: -(1.0 + cosW) / a0,
                b2: ((1.0 + cosW) * 0.5) / a0,
                a1: (-2.0 * cosW) / a0,
                a2: (1.0 - alpha) / a0
            )
        }

        static func lowPass(sampleRate: Float, cutoffHz: Float, q: Float = 0.70710678) -> BiquadState {
            let w0 = 2.0 * Float.pi * cutoffHz / sampleRate
            let cosW = cosf(w0)
            let alpha = sinf(w0) / (2.0 * q)
            let a0 = 1.0 + alpha
            return BiquadState(
                b0: ((1.0 - cosW) * 0.5) / a0,
                b1: (1.0 - cosW) / a0,
                b2: ((1.0 - cosW) * 0.5) / a0,
                a1: (-2.0 * cosW) / a0,
                a2: (1.0 - alpha) / a0
            )
        }

        static func peakingEQ(sampleRate: Float, centerHz: Float, q: Float, gainDB: Float) -> BiquadState {
            let A = powf(10.0, gainDB / 40.0)
            let w0 = 2.0 * Float.pi * centerHz / sampleRate
            let cosW = cosf(w0)
            let alpha = sinf(w0) / (2.0 * q)
            let a0 = 1.0 + alpha / A
            return BiquadState(
                b0: (1.0 + alpha * A) / a0,
                b1: (-2.0 * cosW) / a0,
                b2: (1.0 - alpha * A) / a0,
                a1: (-2.0 * cosW) / a0,
                a2: (1.0 - alpha / A) / a0
            )
        }
    }

    private let frameSize = 512
    private let hopSize = 256
    private let log2n: vDSP_Length = 9
    private let binCount = 257 // frameSize / 2 + 1
    private let fftScale: Float = 1.0 / Float(2 * 512)

    // Bin indices at 16 kHz / 512 = 31.25 Hz per bin
    private let speechBinStart = 8   // ~250 Hz
    private let speechBinEnd = 128   // ~4000 Hz
    private let lowFanBinEnd = 16    // ~500 Hz
    private let highHissBinStart = 128 // ~4000 Hz

    private let fftSetup: FFTSetup?
    private let window: [Float]

    // Pre-filtering (4th-order HPF + LPF)
    private var hpf1: BiquadState
    private var hpf2: BiquadState
    private var lpf: BiquadState
    // Post-filtering presence EQ for vocal clarity
    private var presenceEQ: BiquadState

    private var inputBuffer: [Float] = []
    private var overlapBuffer: [Float]
    private var noisePSD: [Float]
    private var prevGain: [Float]
    private var mag2: [Float]
    private var rawGain: [Float]
    private var smoothedGain: [Float]
    private var windowedFrame: [Float]
    private var realBuf: [Float]
    private var imagBuf: [Float]

    private var framesProcessed: Int = 0
    private var gateGain: Float = 0.08
    private var hangoverFrames: Int = 0
    private var smoothedSpeechRMS: Float = 0.14
    private var currentAGCGain: Float = 1.0

    init(sampleRate: Float = 16_000) {
        self.fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        // Sine window satisfies w[n]^2 + w[n + N/2]^2 == 1.0 exactly (zero overlap-add ripple)
        var win = [Float](repeating: 0, count: frameSize)
        let nFloat = Float(frameSize)
        for i in 0..<frameSize {
            win[i] = sinf(Float.pi * (Float(i) + 0.5) / nFloat)
        }
        self.window = win
        // Cascaded Butterworth Q values for a maximally flat 4th-order 115 Hz high-pass (-24 dB/oct)
        self.hpf1 = BiquadState.highPass(sampleRate: sampleRate, cutoffHz: 115.0, q: 0.5411961)
        self.hpf2 = BiquadState.highPass(sampleRate: sampleRate, cutoffHz: 115.0, q: 1.3065630)
        self.lpf = BiquadState.lowPass(sampleRate: sampleRate, cutoffHz: 7_000.0)
        self.presenceEQ = BiquadState.peakingEQ(sampleRate: sampleRate, centerHz: 2_600.0, q: 0.85, gainDB: 4.0)

        self.overlapBuffer = [Float](repeating: 0, count: frameSize)
        self.noisePSD = [Float](repeating: 1e-6, count: binCount)
        self.prevGain = [Float](repeating: 1.0, count: binCount)
        self.mag2 = [Float](repeating: 0, count: binCount)
        self.rawGain = [Float](repeating: 1.0, count: binCount)
        self.smoothedGain = [Float](repeating: 1.0, count: binCount)
        self.windowedFrame = [Float](repeating: 0, count: frameSize)
        self.realBuf = [Float](repeating: 0, count: frameSize / 2)
        self.imagBuf = [Float](repeating: 0, count: frameSize / 2)
        self.inputBuffer.reserveCapacity(frameSize * 4)
    }

    deinit {
        if let setup = fftSetup {
            vDSP_destroy_fftsetup(setup)
        }
    }

    func reset() {
        hpf1.reset()
        hpf2.reset()
        lpf.reset()
        presenceEQ.reset()
        inputBuffer.removeAll(keepingCapacity: true)
        for i in 0..<frameSize { overlapBuffer[i] = 0 }
        for i in 0..<binCount {
            noisePSD[i] = 1e-6
            prevGain[i] = 1.0
        }
        framesProcessed = 0
        gateGain = 0.08
        hangoverFrames = 0
        smoothedSpeechRMS = 0.14
        currentAGCGain = 1.0
    }

    func process(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty else { return [] }
        guard fftSetup != nil else {
            return samples.map { s in
                let f = presenceEQ.process(lpf.process(hpf2.process(hpf1.process(s.isFinite ? s : 0))))
                return softLimit(f)
            }
        }

        inputBuffer.reserveCapacity(inputBuffer.count + samples.count)
        for s in samples {
            let clean = s.isFinite ? s : 0
            let filtered = lpf.process(hpf2.process(hpf1.process(clean)))
            inputBuffer.append(filtered)
        }

        var output: [Float] = []
        output.reserveCapacity(inputBuffer.count)

        var readOffset = 0
        while inputBuffer.count - readOffset >= frameSize {
            processOneFrame(from: readOffset, into: &output)
            readOffset += hopSize
        }

        if readOffset > 0 {
            inputBuffer.removeFirst(readOffset)
        }
        return output
    }

    /// Flushes remaining buffered tail samples when recording stops so final syllables are preserved.
    func flush() -> [Float] {
        guard fftSetup != nil, !inputBuffer.isEmpty else {
            reset()
            return []
        }

        let remaining = inputBuffer.count
        let padNeeded = max(0, frameSize - remaining)
        if padNeeded > 0 {
            inputBuffer.append(contentsOf: repeatElement(0, count: padNeeded))
        }

        var output: [Float] = []
        output.reserveCapacity(remaining + hopSize)
        processOneFrame(from: 0, into: &output)

        if output.count > remaining {
            output = Array(output.prefix(remaining))
        }
        reset()
        return output
    }

    private func softLimit(_ x: Float) -> Float {
        guard x.isFinite else { return 0 }
        let knee: Float = 0.80
        let absX = abs(x)
        if absX <= knee {
            return x
        }
        let sign: Float = x >= 0 ? 1.0 : -1.0
        let excess = (absX - knee) / (1.0 - knee)
        let compressed = knee + (1.0 - knee) * tanhf(excess * 0.92)
        return sign * min(0.98, compressed)
    }

    private func processOneFrame(from offset: Int, into output: inout [Float]) {
        guard let setup = fftSetup else { return }
        let halfN = frameSize / 2

        // 1. Apply analysis Sine window
        inputBuffer.withUnsafeBufferPointer { inBuf in
            guard let base = inBuf.baseAddress else { return }
            vDSP_vmul(base + offset, 1, window, 1, &windowedFrame, 1, vDSP_Length(frameSize))
        }

        var speechBandPower: Float = 0
        var speechBandNoise: Float = 0

        // 2. Pack real signal into DSPSplitComplex and run forward FFT
        realBuf.withUnsafeMutableBufferPointer { rPtr in
            imagBuf.withUnsafeMutableBufferPointer { iPtr in
                var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)

                windowedFrame.withUnsafeBufferPointer { wPtr in
                    wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                        vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                    }
                }

                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))

                // 3. Compute power spectrum per bin (0..N/2)
                let dc = rPtr[0]
                let nyq = iPtr[0]
                mag2[0] = dc * dc
                mag2[halfN] = nyq * nyq
                for k in 1..<halfN {
                    let re = rPtr[k]
                    let im = iPtr[k]
                    mag2[k] = re * re + im * im
                }

                // Current speech-band SNR against existing noise floor
                for k in speechBinStart...speechBinEnd {
                    speechBandPower += mag2[k]
                    speechBandNoise += noisePSD[k]
                }
                let snrRatio = speechBandPower / max(speechBandNoise, 1e-8)

                // 4. Adaptive unbiased noise PSD estimation (freeze during active speech to prevent downward ratchet!)
                if framesProcessed < 12 {
                    for k in 0..<binCount {
                        let p = max(mag2[k], 1e-8)
                        if framesProcessed == 0 {
                            noisePSD[k] = p
                        } else {
                            noisePSD[k] += (p - noisePSD[k]) / Float(framesProcessed + 1)
                        }
                    }
                } else {
                    let isNoiseOnlyFrame = (snrRatio < 2.5) // < +4.0 dB above noise floor
                    if isNoiseOnlyFrame {
                        for k in 0..<binCount {
                            let p = mag2[k]
                            let n = noisePSD[k]
                            if p < n {
                                noisePSD[k] = n * 0.88 + p * 0.12
                            } else if p < n * 3.8 {
                                noisePSD[k] = n * 0.90 + p * 0.10
                            }
                        }
                    } else {
                        // Track slight noise drops very gently during long speech without collapsing the floor
                        for k in 0..<binCount {
                            let p = mag2[k]
                            let n = noisePSD[k]
                            if p < n * 0.7 {
                                noisePSD[k] = n * 0.992 + p * 0.008
                            }
                        }
                    }
                }
                framesProcessed += 1

                // Recompute SNR after warmup update
                var updatedNoise: Float = 0
                for k in speechBinStart...speechBinEnd {
                    updatedNoise += noisePSD[k]
                }
                let frameSNR = speechBandPower / max(updatedNoise, 1e-8)
                let frameSNRDB = 10.0 * log10f(max(frameSNR, 1e-6))

                // 5. Frequency-weighted strong spectral subtraction for loud fan/AC roar
                let gainFloor: Float = 0.025 // -32 dB spectral floor
                for k in 0..<binCount {
                    let overSub: Float
                    if k < lowFanBinEnd {
                        overSub = 4.2 // strongest cut on fan/AC rumble
                    } else if k >= highHissBinStart {
                        overSub = 3.8 // strong cut on broadband hiss
                    } else {
                        overSub = 3.0 // clean speech-band cut
                    }
                    let p = max(mag2[k], 1e-10)
                    let subtracted = p - overSub * noisePSD[k]
                    rawGain[k] = max(gainFloor, min(1.0, subtracted / p))
                }

                // 5-tap frequency smoothing eliminates metallic/musical artifacts
                for k in 0..<binCount {
                    let gm2 = rawGain[max(0, k - 2)]
                    let gm1 = rawGain[max(0, k - 1)]
                    let g0 = rawGain[k]
                    let gp1 = rawGain[min(binCount - 1, k + 1)]
                    let gp2 = rawGain[min(binCount - 1, k + 2)]
                    smoothedGain[k] = 0.10 * gm2 + 0.20 * gm1 + 0.40 * g0 + 0.20 * gp1 + 0.10 * gp2
                }

                // Temporal smoothing: fast attack to preserve consonants, smooth release
                for k in 0..<binCount {
                    let target = smoothedGain[k]
                    let prev = prevGain[k]
                    let alpha: Float = target > prev ? 0.70 : 0.32
                    prevGain[k] = prev + alpha * (target - prev)
                }

                // Speech-aware soft pause gate with ~112 ms hangover (7 frames * 16 ms)
                let isSpeechActive = (framesProcessed > 12) && (frameSNRDB >= 4.8)
                if isSpeechActive {
                    hangoverFrames = 7
                } else if hangoverFrames > 0 {
                    hangoverFrames -= 1
                }
                let gateTarget: Float
                if framesProcessed <= 12 {
                    gateTarget = 0.10
                } else if isSpeechActive {
                    // Ramp smoothly from 4.8 dB -> 8.8 dB for gentle onset
                    let t = min(1.0, max(0.0, (frameSNRDB - 4.8) / 4.0))
                    gateTarget = 0.55 + 0.45 * t
                } else if hangoverFrames > 0 {
                    gateTarget = 0.65
                } else {
                    gateTarget = 0.08 // -22 dB extra pause suppression
                }
                let gateAlpha: Float = gateTarget > gateGain ? 0.68 : 0.22
                gateGain += gateAlpha * (gateTarget - gateGain)

                // 6. Apply combined spectral gain
                rPtr[0] = dc * prevGain[0]
                iPtr[0] = nyq * prevGain[halfN]
                for k in 1..<halfN {
                    let g = prevGain[k]
                    rPtr[k] *= g
                    iPtr[k] *= g
                }

                // 7. Inverse FFT and unpack back to real time domain
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))

                windowedFrame.withUnsafeMutableBufferPointer { wPtr in
                    wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                        vDSP_ztoc(&split, 1, cPtr, 2, vDSP_Length(halfN))
                    }
                }
            }
        }

        // 8. Scale inverse FFT output and apply synthesis Sine window
        var scale = fftScale
        vDSP_vsmul(windowedFrame, 1, &scale, &windowedFrame, 1, vDSP_Length(frameSize))
        vDSP_vmul(windowedFrame, 1, window, 1, &windowedFrame, 1, vDSP_Length(frameSize))

        // 9. Overlap-add into ring buffer
        for i in 0..<frameSize {
            overlapBuffer[i] += windowedFrame[i]
        }

        // Compute active-speech RMS on the denoised hop to drive speech-gated AGC
        var hopSumSq: Float = 0
        for i in 0..<hopSize {
            let s = overlapBuffer[i]
            hopSumSq += s * s
        }
        let hopRMS = sqrtf(hopSumSq / Float(hopSize))
        if gateGain > 0.72 && hopRMS > 0.012 {
            let alpha: Float = hopRMS > smoothedSpeechRMS ? 0.22 : 0.08
            smoothedSpeechRMS += alpha * (hopRMS - smoothedSpeechRMS)
        }
        // Target ~ -15 dBFS (0.18 RMS) for loud, clear voice & optimal ASR decoding
        let targetRMS: Float = 0.18
        let desiredAGC = max(1.0, min(6.0, targetRMS / max(smoothedSpeechRMS, 0.012)))
        let agcAlpha: Float = desiredAGC < currentAGCGain ? 0.20 : 0.08
        currentAGCGain += agcAlpha * (desiredAGC - currentAGCGain)

        // Apply presence EQ, soft pause gate, AGC (only scaling speech up while keeping pauses quiet), and soft limiter
        let effectiveGain = gateGain * (1.0 + (currentAGCGain - 1.0) * gateGain)
        for i in 0..<hopSize {
            let rawSample = overlapBuffer[i] * effectiveGain
            let eqSample = presenceEQ.process(rawSample)
            output.append(softLimit(eqSample))
        }

        // Shift overlap tail left by hopSize and zero the new tail
        for i in 0..<hopSize {
            overlapBuffer[i] = overlapBuffer[i + hopSize]
        }
        for i in hopSize..<frameSize {
            overlapBuffer[i] = 0
        }
    }
}
