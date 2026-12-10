import AVFoundation
import CoreAudio
import Foundation

final class AudioRecorder {
    private var engine: AVAudioEngine?
    private let lock = NSLock()
    private var capturedSamples: [Float] = []
    private var smoothedBars = [CGFloat](repeating: 0.12, count: 9)
    private var isRunning = false

    static func hasPermission() -> Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static func requestPermission(completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        default:
            completion(false)
        }
    }

    func start(
        deviceUID: String?,
        onSamples: @escaping ([Float]) -> Void,
        onWaveform: @escaping ([CGFloat]) -> Void
    ) throws {
        stopAndDiscard()

        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode

        if let uid = deviceUID, let devID = AudioDeviceHelper.deviceID(forUID: uid),
           let audioUnit = inputNode.audioUnit {
            var mutableDevID = devID
            AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &mutableDevID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }

        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(domain: "WhiteDictate.Audio", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "No active microphone input available."
            ])
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        ) else {
            throw NSError(domain: "WhiteDictate.Audio", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Failed to configure 16 kHz audio format."
            ])
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw NSError(domain: "WhiteDictate.Audio", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Failed to create audio resampler."
            ])
        }

        lock.lock()
        capturedSamples.removeAll(keepingCapacity: true)
        smoothedBars = [CGFloat](repeating: 0.12, count: 9)
        isRunning = true
        lock.unlock()

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let ratio = targetFormat.sampleRate / inputFormat.sampleRate
            let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
                return
            }

            var provided = false
            var convError: NSError?
            let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
                if provided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error,
                  let floatPtr = outBuffer.floatChannelData?[0],
                  outBuffer.frameLength > 0 else {
                return
            }

            let count = Int(outBuffer.frameLength)
            let chunk = Array(UnsafeBufferPointer(start: floatPtr, count: count))

            self.lock.lock()
            let stillRunning = self.isRunning
            if stillRunning {
                self.capturedSamples.append(contentsOf: chunk)
            }
            let bars = self.computeBarsLocked(from: chunk)
            self.lock.unlock()

            guard stillRunning else { return }
            onSamples(chunk)
            onWaveform(bars)
        }

        audioEngine.prepare()
        try audioEngine.start()
        self.engine = audioEngine
    }

    func stopAndCollect() -> [Float] {
        lock.lock()
        isRunning = false
        let collected = capturedSamples
        capturedSamples.removeAll()
        lock.unlock()

        if let audioEngine = engine {
            audioEngine.inputNode.removeTap(onBus: 0)
            audioEngine.stop()
            engine = nil
        }
        return collected
    }

    func stopAndDiscard() {
        _ = stopAndCollect()
    }

    private func computeBarsLocked(from samples: [Float]) -> [CGFloat] {
        let barCount = 9
        guard !samples.isEmpty else { return smoothedBars }

        // Split the chunk into 9 micro-slices for organic bar movement shaped by a gentle center arch
        let sliceSize = max(1, samples.count / barCount)
        let weights: [CGFloat] = [0.65, 0.80, 0.95, 1.0, 1.0, 0.95, 0.85, 0.72, 0.60]

        for i in 0..<barCount {
            let start = min(i * sliceSize, samples.count)
            let end = (i == barCount - 1) ? samples.count : min((i + 1) * sliceSize, samples.count)
            var sumSq: Float = 0
            if end > start {
                for j in start..<end {
                    let s = samples[j]
                    sumSq += s * s
                }
                sumSq /= Float(end - start)
            }
            let rms = sqrtf(sumSq)
            // Boost speech dynamic range cleanly into 0.14...1.0
            let normalized = min(1.0, max(0.0, CGFloat(rms) * 8.5))
            let shaped = min(1.0, max(0.12, normalized * weights[i]))
            let alpha: CGFloat = shaped > smoothedBars[i] ? 0.55 : 0.25
            smoothedBars[i] = smoothedBars[i] * (1.0 - alpha) + shaped * alpha
        }
        return smoothedBars
    }
}
