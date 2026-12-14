import AVFoundation
import Foundation

private final class FileEngineControl: @unchecked Sendable {
    private let lock = NSLock()
    private var activeEngine: OpaquePointer?
    private var cancelRequested = false

    func reset() {
        lock.lock()
        activeEngine = nil
        cancelRequested = false
        lock.unlock()
    }

    func setEngineIfNotCancelled(_ engine: OpaquePointer) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelRequested { return false }
        activeEngine = engine
        return true
    }

    func clearEngine() {
        lock.lock()
        activeEngine = nil
        lock.unlock()
    }

    func requestCancel() {
        lock.lock()
        cancelRequested = true
        if let eng = activeEngine {
            wd_engine_request_abort(eng)
        }
        lock.unlock()
    }

    func isCancelled() -> Bool {
        lock.lock()
        let c = cancelRequested
        lock.unlock()
        return c
    }
}

@MainActor
final class FileTranscriber: ObservableObject {
    @Published var isTranscribing = false
    @Published var progress: Double = 0
    @Published var statusMessage = ""
    @Published var transcript = ""
    @Published var errorMessage: String?
    @Published var selectedFileURL: URL?

    private let control = FileEngineControl()

    func transcribe(
        url: URL,
        modelPath: String,
        customWords: [String],
        removeFillers: Bool,
        settings: AppSettings,
        apiKey: String,
        historyStore: HistoryStore,
        keepLastFive: Bool
    ) {
        guard !isTranscribing else { return }
        guard ModelManager.isModelPathValidOrAppleSpeech(modelPath) else {
            errorMessage = "Speech model not found. Select one in Models."
            return
        }

        selectedFileURL = url
        isTranscribing = true
        progress = 0.05
        statusMessage = modelPath == ModelManager.appleSpeechModelToken ? "Preparing Apple Speech…" : "Decoding audio…"
        transcript = ""
        errorMessage = nil
        control.reset()

        let ctrl = control
        let languageCode = settings.dictationLanguageCode
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                let rawText: String
                let durationMs: Int

                if modelPath == ModelManager.appleSpeechModelToken {
                    await MainActor.run {
                        self.progress = 0.25
                        self.statusMessage = "Transcribing with Apple Speech…"
                    }
                    let asset = AVURLAsset(url: url)
                    let dur = try? await asset.load(.duration)
                    durationMs = max(0, Int((dur?.seconds ?? 0) * 1000))
                    rawText = try AppleSpeechTranscriber.transcribeAudioFile(
                        url: url,
                        languageCode: languageCode,
                        customWords: customWords,
                        isCancelled: { ctrl.isCancelled() }
                    )
                } else {
                let pcm = try await Self.decodeTo16kMonoFloat32(url: url)
                guard !pcm.isEmpty else {
                    throw NSError(domain: "WhiteDictate.File", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "Audio file contains no readable audio samples."
                    ])
                }

                if ctrl.isCancelled() {
                    await self.finishCancelled()
                    return
                }

                await MainActor.run {
                    self.progress = 0.15
                    self.statusMessage = "Loading speech model…"
                }

                var errBuf = [CChar](repeating: 0, count: 512)
                guard let eng = wd_offline_create(modelPath, &errBuf, Int32(errBuf.count)) else {
                    let msg = String(cString: errBuf)
                    throw NSError(domain: "WhiteDictate.File", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: msg.isEmpty ? "Failed to open model." : msg
                    ])
                }

                guard ctrl.setEngineIfNotCancelled(eng) else {
                    wd_engine_destroy(eng)
                    await self.finishCancelled()
                    return
                }

                defer {
                    ctrl.clearEngine()
                    wd_engine_destroy(eng)
                }

                // Chunk in 90-second segments (within local model 120s offline attention cap)
                let chunkSize = 90 * 16000
                let totalChunks = max(1, (pcm.count + chunkSize - 1) / chunkSize)
                var rawParts: [String] = []

                let cVocabStorage = customWords
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .map { strdup($0) }
                defer {
                    for ptr in cVocabStorage { free(ptr) }
                }
                let cVocabPtrs: [UnsafePointer<CChar>?] = cVocabStorage.map { UnsafePointer($0) }

                for idx in 0..<totalChunks {
                    if ctrl.isCancelled() {
                        await self.finishCancelled()
                        return
                    }

                    await MainActor.run {
                        self.statusMessage = totalChunks > 1
                            ? "Transcribing part \(idx + 1) of \(totalChunks)…"
                            : "Transcribing audio…"
                    }

                    let start = idx * chunkSize
                    let end = min(pcm.count, start + chunkSize)
                    let slice = Array(pcm[start..<end])

                    var outTextPtr: UnsafeMutablePointer<CChar>?
                    var runErr = [CChar](repeating: 0, count: 512)
                    let translateToEnglish = (settings.translationTargetLanguageCode == "en" && settings.aiProvider == .off)
                    let st = slice.withUnsafeBufferPointer { pcmBuf -> Int32 in
                        if cVocabPtrs.isEmpty {
                            return wd_offline_run(
                                eng,
                                pcmBuf.baseAddress,
                                Int32(pcmBuf.count),
                                nil,
                                0,
                                languageCode,
                                translateToEnglish,
                                &outTextPtr,
                                &runErr,
                                Int32(runErr.count)
                            )
                        } else {
                            return cVocabPtrs.withUnsafeBufferPointer { vocabBuf in
                                wd_offline_run(
                                    eng,
                                    pcmBuf.baseAddress,
                                    Int32(pcmBuf.count),
                                    vocabBuf.baseAddress,
                                    Int32(vocabBuf.count),
                                    languageCode,
                                    translateToEnglish,
                                    &outTextPtr,
                                    &runErr,
                                    Int32(runErr.count)
                                )
                            }
                        }
                    }

                    if ctrl.isCancelled() {
                        if let outTextPtr { wd_string_free(outTextPtr) }
                        await self.finishCancelled()
                        return
                    }

                    guard st == 0 else {
                        let msg = String(cString: runErr)
                        throw NSError(domain: "WhiteDictate.File", code: Int(st), userInfo: [
                            NSLocalizedDescriptionKey: msg.isEmpty ? "Transcription failed." : msg
                        ])
                    }

                    if let outTextPtr {
                        let part = String(cString: outTextPtr).trimmingCharacters(in: .whitespacesAndNewlines)
                        wd_string_free(outTextPtr)
                        if !part.isEmpty {
                            rawParts.append(part)
                        }
                    }

                    let pct = 0.20 + 0.72 * (Double(idx + 1) / Double(totalChunks))
                    await MainActor.run {
                        self.progress = pct
                    }
                }

                rawText = rawParts.joined(separator: " ")
                durationMs = pcm.count * 1000 / 16000
                }
                var cleaned = TextCleanup.cleanFast(
                    rawText,
                    removeFillers: removeFillers,
                    customWords: customWords
                )
                if settings.aiProvider != .off && !cleaned.isEmpty {
                    await MainActor.run {
                        self.statusMessage = "Polishing with \(settings.aiProvider.shortName)…"
                    }
                    cleaned = await AIPostProcessor.polishTextSafely(cleaned, settings: settings, apiKey: apiKey)
                }

                let finalCleaned = cleaned
                await MainActor.run {
                    self.transcript = finalCleaned
                    self.progress = 1.0
                    self.statusMessage = finalCleaned.isEmpty ? "No speech detected." : "Done"
                    self.isTranscribing = false
                    if !finalCleaned.isEmpty {
                        historyStore.saveEntry(
                            samples: [],
                            durationMs: durationMs,
                            rawText: rawText,
                            finalText: finalCleaned,
                            saveAudio: false,
                            maxEntries: keepLastFive ? 5 : nil
                        )
                    }
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.statusMessage = ""
                    self.progress = 0
                    self.isTranscribing = false
                }
            }
        }
    }

    func cancel() {
        control.requestCancel()
    }

    private func finishCancelled() {
        isTranscribing = false
        progress = 0
        statusMessage = "Cancelled"
    }

    nonisolated private static func decodeTo16kMonoFloat32(url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else {
            throw NSError(domain: "WhiteDictate.File", code: 10, userInfo: [
                NSLocalizedDescriptionKey: "No audio track found in \(url.lastPathComponent)."
            ])
        }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw NSError(domain: "WhiteDictate.File", code: 11, userInfo: [
                NSLocalizedDescriptionKey: "Unsupported audio format."
            ])
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "WhiteDictate.File", code: 12, userInfo: [
                NSLocalizedDescriptionKey: "Failed to read audio file."
            ])
        }

        var samples: [Float] = []
        while reader.status == .reading, let sampleBuffer = output.copyNextSampleBuffer() {
            defer { CMSampleBufferInvalidate(sampleBuffer) }
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let length = CMBlockBufferGetDataLength(blockBuffer)
            guard length > 0 else { continue }
            let count = length / MemoryLayout<Float>.size
            var temp = [Float](repeating: 0, count: count)
            temp.withUnsafeMutableBytes { rawBuf in
                if let base = rawBuf.baseAddress {
                    CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: length, destination: base)
                }
            }
            samples.append(contentsOf: temp)
        }

        if reader.status == .failed {
            throw reader.error ?? NSError(domain: "WhiteDictate.File", code: 13, userInfo: [
                NSLocalizedDescriptionKey: "Failed while decoding audio."
            ])
        }
        return samples
    }
}
