import AVFoundation
import CoreAudio
import CoreMedia
import Foundation

final class AudioRecorder {
    private final class CaptureDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
        var onBuffer: ((CMSampleBuffer) -> Void)?

        func captureOutput(
            _ output: AVCaptureOutput,
            didOutput sampleBuffer: CMSampleBuffer,
            from connection: AVCaptureConnection
        ) {
            onBuffer?(sampleBuffer)
        }
    }

    private var session: AVCaptureSession?
    private var captureDelegate: CaptureDelegate?
    private let captureQueue = DispatchQueue(label: "com.anbu.whitedictate.miccapture", qos: .userInteractive)
    private let lock = NSLock()
    private var capturedSamples: [Float] = []
    private var smoothedBars = [CGFloat](repeating: 0.12, count: 9)
    private var ambientFloorRMS: Float = 0.045
    private var isRunning = false
    private var voiceIsolationActive = false
    private let voiceIsolator = VoiceIsolationProcessor(sampleRate: 16_000)
    private var activeSamplesCallback: (([Float]) -> Void)?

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
        voiceIsolation: Bool = false,
        onSamples: @escaping ([Float]) -> Void,
        onWaveform: @escaping ([CGFloat]) -> Void
    ) throws {
        stopAndDiscard()

        let resolvedDevice: AVCaptureDevice? = {
            if let uid = deviceUID, !uid.isEmpty,
               let chosen = AVCaptureDevice(uniqueID: uid) {
                return chosen
            }
            return AVCaptureDevice.default(for: .audio)
        }()

        guard let micDevice = resolvedDevice else {
            throw NSError(domain: "WhiteDictate.Audio", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "No active microphone input available."
            ])
        }

        let input = try AVCaptureDeviceInput(device: micDevice)
        let captureSession = AVCaptureSession()
        guard captureSession.canAddInput(input) else {
            throw NSError(domain: "WhiteDictate.Audio", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Could not attach microphone input (\(micDevice.localizedName))."
            ])
        }
        captureSession.addInput(input)

        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false
        ]

        let delegate = CaptureDelegate()
        delegate.onBuffer = { [weak self] sampleBuffer in
            self?.processCapturedSampleBuffer(
                sampleBuffer,
                onSamples: onSamples,
                onWaveform: onWaveform
            )
        }
        output.setSampleBufferDelegate(delegate, queue: captureQueue)

        guard captureSession.canAddOutput(output) else {
            throw NSError(domain: "WhiteDictate.Audio", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Failed to configure 16 kHz audio capture output."
            ])
        }
        captureSession.addOutput(output)

        lock.lock()
        capturedSamples.removeAll(keepingCapacity: true)
        smoothedBars = [CGFloat](repeating: 0.12, count: 9)
        ambientFloorRMS = 0.045
        voiceIsolationActive = voiceIsolation
        voiceIsolator.reset()
        activeSamplesCallback = onSamples
        isRunning = true
        lock.unlock()

        captureSession.startRunning()
        guard captureSession.isRunning else {
            lock.lock()
            isRunning = false
            lock.unlock()
            throw NSError(domain: "WhiteDictate.Audio", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "Microphone session failed to start."
            ])
        }

        self.captureDelegate = delegate
        self.session = captureSession
    }

    func stopAndCollect() -> [Float] {
        if let activeSession = session {
            activeSession.stopRunning()
            session = nil
        }
        captureDelegate?.onBuffer = nil
        captureDelegate = nil
        captureQueue.sync {}

        lock.lock()
        let wasRunning = isRunning
        isRunning = false
        let useIsolation = voiceIsolationActive
        let tail: [Float] = (wasRunning && useIsolation) ? voiceIsolator.flush() : []
        if !tail.isEmpty {
            capturedSamples.append(contentsOf: tail)
        }
        let samplesCb = activeSamplesCallback
        activeSamplesCallback = nil
        let collected = capturedSamples
        capturedSamples.removeAll()
        voiceIsolationActive = false
        voiceIsolator.reset()
        lock.unlock()

        if wasRunning && !tail.isEmpty {
            samplesCb?(tail)
        }
        return collected
    }

    func stopAndDiscard() {
        lock.lock()
        isRunning = false
        activeSamplesCallback = nil
        capturedSamples.removeAll()
        voiceIsolationActive = false
        voiceIsolator.reset()
        lock.unlock()

        if let activeSession = session {
            activeSession.stopRunning()
            session = nil
        }
        captureDelegate?.onBuffer = nil
        captureDelegate = nil
    }

    private func processCapturedSampleBuffer(
        _ sampleBuffer: CMSampleBuffer,
        onSamples: ([Float]) -> Void,
        onWaveform: ([CGFloat]) -> Void
    ) {
        var blockBuffer: CMBlockBuffer?
        var audioBufferList = AudioBufferList()
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: &audioBufferList,
            bufferListSize: MemoryLayout<AudioBufferList>.size,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr,
              let rawData = audioBufferList.mBuffers.mData,
              audioBufferList.mBuffers.mDataByteSize >= 4 else {
            return
        }

        let count = Int(audioBufferList.mBuffers.mDataByteSize) / MemoryLayout<Float>.size
        guard count > 0 else { return }

        let floatPtr = rawData.assumingMemoryBound(to: Float.self)
        var chunk = Array(UnsafeBufferPointer(start: floatPtr, count: count))
        for i in 0..<count {
            let s = chunk[i]
            if s > 1.0 {
                chunk[i] = 1.0
            } else if s < -1.0 {
                chunk[i] = -1.0
            }
        }

        lock.lock()
        let stillRunning = isRunning
        guard stillRunning else {
            lock.unlock()
            return
        }
        let outputChunk: [Float]
        if voiceIsolationActive {
            outputChunk = voiceIsolator.process(chunk)
            if outputChunk.isEmpty {
                lock.unlock()
                return
            }
        } else {
            outputChunk = chunk
        }
        capturedSamples.append(contentsOf: outputChunk)
        let bars = computeBarsLocked(from: outputChunk)
        lock.unlock()

        onSamples(outputChunk)
        onWaveform(bars)
    }

    private func computeBarsLocked(from samples: [Float]) -> [CGFloat] {
        let barCount = 9
        guard !samples.isEmpty else { return smoothedBars }

        var chunkSumSq: Float = 0
        for s in samples {
            chunkSumSq += s * s
        }
        let chunkRMS = sqrtf(chunkSumSq / Float(samples.count))

        // Adaptive room-noise floor: drops quickly for quiet mics, drifts slowly up only if room noise is steady
        if chunkRMS < ambientFloorRMS {
            ambientFloorRMS = ambientFloorRMS * 0.65 + chunkRMS * 0.35
        } else if chunkRMS < ambientFloorRMS * 1.45 {
            ambientFloorRMS = min(0.085, ambientFloorRMS * 0.96 + chunkRMS * 0.04)
        }
        let speechGate = max(0.022, ambientFloorRMS * 1.42 + 0.012)

        // When quiet / not speaking, settle all waveform bars flat to resting 0.12
        guard chunkRMS >= speechGate else {
            for i in 0..<barCount {
                smoothedBars[i] = max(0.12, smoothedBars[i] * 0.68 + 0.12 * 0.32)
                if smoothedBars[i] < 0.13 {
                    smoothedBars[i] = 0.12
                }
            }
            return smoothedBars
        }

        // Active speech: scale dynamics above the room noise floor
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
            let aboveFloor = max(0, rms - speechGate * 0.75)
            let normalized = min(1.0, max(0.0, CGFloat(aboveFloor) * 7.8))
            let shaped = min(1.0, max(0.12, normalized * weights[i]))
            let alpha: CGFloat = shaped > smoothedBars[i] ? 0.55 : 0.25
            smoothedBars[i] = smoothedBars[i] * (1.0 - alpha) + shaped * alpha
        }
        return smoothedBars
    }
}
