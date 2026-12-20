import AppKit
import AVFoundation
import CoreAudio
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

struct RunningAudioApp: Identifiable, Hashable, Sendable {
    var id: String { bundleIdentifier }
    let name: String
    let bundleIdentifier: String

    func resolveAppIcon() -> NSImage? {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first,
           let icon = running.icon {
            return icon
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return nil
    }
}

/// Captures synchronized 16 kHz mono Float32 audio from the microphone and/or
/// macOS system audio (whole system or a specific app) via `ScreenCaptureKit`.
final class SystemAudioRecorder: NSObject, @unchecked Sendable {
    private let micRecorder = AudioRecorder()
    private let audioQueue = DispatchQueue(label: "com.anbu.whitedictate.systemaudio", qos: .userInteractive)
    private let lock = NSLock()

    private var stream: SCStream?
    private var mixedSamples: [Float] = []
    private var sysPendingSamples: [Float] = []
    private var isCapturing = false
    private var includeMicrophoneAudio = true
    private(set) var isSystemAudioActive = false
    private var onChunkCallback: (([Float]) -> Void)?
    private var onWaveformCallback: (([CGFloat]) -> Void)?

    static func hasScreenAudioPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestScreenAudioPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Instant synchronous snapshot of running regular GUI apps so popovers never open empty.
    static func instantRunningApps() -> [RunningAudioApp] {
        let ownBundle = Bundle.main.bundleIdentifier
        var seen: Set<String> = []
        var list: [RunningAudioApp] = []
        for app in NSWorkspace.shared.runningApplications {
            guard !app.isTerminated,
                  app.activationPolicy == .regular,
                  let bid = app.bundleIdentifier,
                  !bid.isEmpty,
                  bid != ownBundle,
                  !seen.contains(bid) else { continue }
            let name = (app.localizedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            seen.insert(bid)
            list.append(RunningAudioApp(name: name, bundleIdentifier: bid))
        }
        return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func listRunningAudioApps() async -> [RunningAudioApp] {
        // Strictly list regular foreground/Dock user apps (never background helpers or XPC services)
        return instantRunningApps()
    }

    func start(
        deviceUID: String?,
        includeMicrophone: Bool = true,
        micVoiceIsolation: Bool = false,
        includeSystemAudio: Bool,
        targetApplicationBundleID: String? = nil,
        onChunk: @escaping ([Float]) -> Void,
        onWaveform: @escaping ([CGFloat]) -> Void,
        onSystemAudioStatus: @escaping @Sendable (Bool, String?) -> Void
    ) throws {
        stopAndDiscard()

        lock.lock()
        mixedSamples.removeAll(keepingCapacity: true)
        sysPendingSamples.removeAll(keepingCapacity: true)
        isCapturing = true
        includeMicrophoneAudio = includeMicrophone
        isSystemAudioActive = false
        onChunkCallback = onChunk
        onWaveformCallback = onWaveform
        lock.unlock()

        if includeMicrophone {
            try micRecorder.start(
                deviceUID: deviceUID,
                voiceIsolation: micVoiceIsolation,
                onSamples: { [weak self] micChunk in
                    self?.handleMicChunk(micChunk)
                },
                onWaveform: { [weak self] bars in
                    self?.lock.lock()
                    let cb = self?.onWaveformCallback
                    let active = self?.isCapturing ?? false
                    self?.lock.unlock()
                    if active {
                        cb?(bars)
                    }
                }
            )
        }

        guard includeSystemAudio else {
            onSystemAudioStatus(false, nil)
            return
        }

        Task { [weak self] in
            guard let self else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard let display = content.displays.first else {
                    onSystemAudioStatus(false, "No active display found for system audio capture.")
                    return
                }

                let filter: SCContentFilter
                if let targetBID = targetApplicationBundleID {
                    let matchingApps = content.applications.filter {
                        $0.bundleIdentifier == targetBID || $0.bundleIdentifier.hasPrefix(targetBID + ".")
                    }
                    if !matchingApps.isEmpty {
                        filter = SCContentFilter(
                            display: display,
                            including: matchingApps,
                            exceptingWindows: []
                        )
                    } else {
                        onSystemAudioStatus(false, "Selected app is not running anymore; capturing system audio instead.")
                        let excludedApps = content.applications.filter {
                            $0.bundleIdentifier == Bundle.main.bundleIdentifier
                        }
                        filter = SCContentFilter(
                            display: display,
                            excludingApplications: excludedApps,
                            exceptingWindows: []
                        )
                    }
                } else {
                    let excludedApps = content.applications.filter {
                        $0.bundleIdentifier == Bundle.main.bundleIdentifier
                    }
                    filter = SCContentFilter(
                        display: display,
                        excludingApplications: excludedApps,
                        exceptingWindows: []
                    )
                }

                let config = SCStreamConfiguration()
                config.capturesAudio = true
                config.excludesCurrentProcessAudio = true
                config.sampleRate = 16000
                config.channelCount = 1
                config.width = 2
                config.height = 2
                config.minimumFrameInterval = CMTime(value: 1, timescale: 2)

                let newStream = SCStream(filter: filter, configuration: config, delegate: self)
                try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: self.audioQueue)
                try await newStream.startCapture()

                let stillActive = self.attachActiveStreamIfCapturing(newStream)

                if !stillActive {
                    try? await newStream.stopCapture()
                } else {
                    onSystemAudioStatus(true, nil)
                }
            } catch {
                self.markSystemAudioInactive()
                onSystemAudioStatus(false, "System audio capture unavailable (mic-only): \(error.localizedDescription)")
            }
        }
    }

    private func attachActiveStreamIfCapturing(_ newStream: SCStream) -> Bool {
        lock.lock()
        let stillActive = isCapturing
        if stillActive {
            stream = newStream
            isSystemAudioActive = true
        }
        lock.unlock()
        return stillActive
    }

    private func markSystemAudioInactive() {
        lock.lock()
        isSystemAudioActive = false
        lock.unlock()
    }

    func stopAndCollect() -> [Float] {
        _ = micRecorder.stopAndCollect()

        lock.lock()
        isCapturing = false
        isSystemAudioActive = false
        let collected = mixedSamples
        mixedSamples.removeAll()
        sysPendingSamples.removeAll()
        let activeStream = stream
        stream = nil
        onChunkCallback = nil
        onWaveformCallback = nil
        lock.unlock()

        if let activeStream {
            Task {
                try? await activeStream.stopCapture()
            }
        }
        return collected
    }

    func stopAndDiscard() {
        _ = stopAndCollect()
    }

    func snapshotMixedSamples() -> [Float] {
        lock.lock()
        let copy = mixedSamples
        lock.unlock()
        return copy
    }

    private func handleMicChunk(_ mic: [Float]) {
        guard !mic.isEmpty else { return }

        lock.lock()
        guard isCapturing else {
            lock.unlock()
            return
        }

        var mixed = [Float](repeating: 0, count: mic.count)
        let sysAvail = min(mic.count, sysPendingSamples.count)
        for i in 0..<mic.count {
            let sysSample: Float = i < sysAvail ? sysPendingSamples[i] : 0
            let sum = mic[i] + sysSample
            mixed[i] = max(-0.98, min(0.98, sum))
        }
        if sysAvail > 0 {
            sysPendingSamples.removeFirst(sysAvail)
        }
        mixedSamples.append(contentsOf: mixed)
        let cb = onChunkCallback
        lock.unlock()

        cb?(mixed)
    }

    private func appendSystemAudioSamples(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        lock.lock()
        guard isCapturing else {
            lock.unlock()
            return
        }
        if includeMicrophoneAudio {
            sysPendingSamples.append(contentsOf: samples)
            // Keep queue bounded within ~0.5s at 16 kHz so mic and system audio never drift apart
            let maxBuffered = 8000
            if sysPendingSamples.count > maxBuffered {
                sysPendingSamples.removeFirst(sysPendingSamples.count - maxBuffered)
            }
            lock.unlock()
        } else {
            mixedSamples.append(contentsOf: samples)
            let cb = onChunkCallback
            lock.unlock()
            cb?(samples)
        }
    }

    private static func extractMono16kFloat32(from sampleBuffer: CMSampleBuffer) -> [Float] {
        guard CMSampleBufferIsValid(sampleBuffer),
              let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return []
        }

        let asbd = asbdPtr.pointee
        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frameCount > 0, asbd.mSampleRate > 0 else { return [] }

        var blockBuffer: CMBlockBuffer?
        var bufferListSize = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &bufferListSize,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard bufferListSize > 0 else { return [] }

        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: bufferListSize,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }

        let ablPtr = rawPtr.assumingMemoryBound(to: AudioBufferList.self)
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: bufferListSize,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return [] }

        let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let channels = max(1, Int(asbd.mChannelsPerFrame))

        var monoNative = [Float](repeating: 0, count: frameCount)
        if isFloat && asbd.mBitsPerChannel == 32 {
            if isNonInterleaved || buffers.count > 1 {
                let planeCount = max(1, buffers.count)
                let inv = 1.0 / Float(planeCount)
                for buf in buffers {
                    guard let ptr = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    let n = min(frameCount, Int(buf.mDataByteSize) / MemoryLayout<Float>.size)
                    for i in 0..<n {
                        monoNative[i] += ptr[i] * inv
                    }
                }
            } else if let first = buffers.first, let ptr = first.mData?.assumingMemoryBound(to: Float.self) {
                let totalFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
                let availableFrames = min(frameCount, totalFloats / channels)
                let inv = 1.0 / Float(channels)
                for i in 0..<availableFrames {
                    var acc: Float = 0
                    let base = i * channels
                    for c in 0..<channels {
                        acc += ptr[base + c]
                    }
                    monoNative[i] = acc * inv
                }
            }
        } else if !isFloat && asbd.mBitsPerChannel == 16,
                  let first = buffers.first,
                  let ptr = first.mData?.assumingMemoryBound(to: Int16.self) {
            let totalInts = Int(first.mDataByteSize) / MemoryLayout<Int16>.size
            let availableFrames = min(frameCount, totalInts / channels)
            let inv = 1.0 / (Float(channels) * 32768.0)
            for i in 0..<availableFrames {
                var acc: Float = 0
                let base = i * channels
                for c in 0..<channels {
                    acc += Float(ptr[base + c])
                }
                monoNative[i] = acc * inv
            }
        }

        if abs(asbd.mSampleRate - 16000.0) < 1.0 {
            return monoNative
        }

        // Linear downsample/resample to 16 kHz when macOS delivers 44.1 / 48 kHz
        let step = asbd.mSampleRate / 16000.0
        let outCount = max(1, Int(Double(monoNative.count) / step))
        var out = [Float](repeating: 0, count: outCount)
        for i in 0..<outCount {
            let srcPos = Double(i) * step
            let idx0 = min(monoNative.count - 1, Int(srcPos))
            let idx1 = min(monoNative.count - 1, idx0 + 1)
            let frac = Float(srcPos - Double(idx0))
            out[i] = monoNative[idx0] * (1 - frac) + monoNative[idx1] * frac
        }
        return out
    }
}

extension SystemAudioRecorder: SCStreamOutput, SCStreamDelegate {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        let samples = Self.extractMono16kFloat32(from: sampleBuffer)
        if !samples.isEmpty {
            appendSystemAudioSamples(samples)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.lock()
        isSystemAudioActive = false
        lock.unlock()
    }
}
