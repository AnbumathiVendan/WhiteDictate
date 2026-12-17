import AVFoundation
import Foundation

enum FileQueueItemStatus: String, Equatable {
    case pending = "Queued"
    case transcribing = "Transcribing"
    case completed = "Done"
    case failed = "Failed"
    case cancelled = "Cancelled"
}

struct FileQueueItem: Identifiable, Hashable {
    let id: UUID
    let url: URL
    var fileName: String { url.lastPathComponent }
    var status: FileQueueItemStatus
    var progress: Double
    var statusDetail: String
    var transcript: String
    var segments: [TranscriptSegmentItem]
    var speakerNames: [Int32: String]
    var durationMs: Int
    var errorMessage: String?
    var category: TranscriptCategory
    var documentID: UUID?
    let saveMarkdownBesideSource: Bool
    let isFromWatchFolder: Bool

    init(
        id: UUID = UUID(),
        url: URL,
        category: TranscriptCategory? = nil,
        saveMarkdownBesideSource: Bool = false,
        isFromWatchFolder: Bool = false
    ) {
        self.id = id
        self.url = url
        self.status = .pending
        self.progress = 0
        self.statusDetail = "Waiting in queue…"
        self.transcript = ""
        self.segments = []
        self.speakerNames = [:]
        self.durationMs = 0
        self.errorMessage = nil
        let ext = url.pathExtension.lowercased()
        self.category = category ?? (["mp4", "mov", "m4v", "mkv", "webm"].contains(ext) ? .subtitles : .voiceMemo)
        self.documentID = nil
        self.saveMarkdownBesideSource = saveMarkdownBesideSource
        self.isFromWatchFolder = isFromWatchFolder
    }
}

private final class FileEngineControl: @unchecked Sendable {
    private let lock = NSLock()
    private var activeEngine: OpaquePointer?
    private var activeDiarizer: OpaquePointer?
    private var cancelRequested = false

    func reset() {
        lock.lock()
        activeEngine = nil
        activeDiarizer = nil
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

    func setDiarizerIfNotCancelled(_ diarizer: OpaquePointer) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelRequested { return false }
        activeDiarizer = diarizer
        return true
    }

    func clearHandles() {
        lock.lock()
        activeEngine = nil
        activeDiarizer = nil
        lock.unlock()
    }

    func requestCancel() {
        lock.lock()
        cancelRequested = true
        if let eng = activeEngine {
            wd_engine_request_abort(eng)
        }
        if let d = activeDiarizer {
            wd_diarizer_request_abort(d)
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
    @Published var segments: [TranscriptSegmentItem] = []
    @Published var speakerNames: [Int32: String] = [:]
    @Published var errorMessage: String?
    @Published var selectedFileURL: URL?

    @Published private(set) var queue: [FileQueueItem] = []
    @Published var selectedQueueItemID: UUID?

    weak var documentStore: TranscriptDocumentStore?
    private let control = FileEngineControl()
    private var queueTask: Task<Void, Never>?

    var activeOrSelectedItem: FileQueueItem? {
        if let sel = selectedQueueItemID, let match = queue.first(where: { $0.id == sel }) {
            return match
        }
        return queue.first(where: { $0.status == .transcribing }) ?? queue.last
    }

    /// Legacy single-file entrypoint preserved for callers; delegates to batch queue.
    func transcribe(
        url: URL,
        modelPath: String,
        customWords: [String],
        removeFillers: Bool,
        settings: AppSettings,
        apiKey: String,
        historyStore: HistoryStore,
        keepLastFive: Bool,
        diarizerPath: String? = nil
    ) {
        enqueue(
            urls: [url],
            saveMarkdownBesideSource: false,
            isFromWatchFolder: false,
            settings: settings,
            apiKey: apiKey,
            historyStore: historyStore,
            diarizerPath: diarizerPath
        )
    }

    func enqueue(
        urls: [URL],
        preferredCategory: TranscriptCategory? = nil,
        saveMarkdownBesideSource: Bool = false,
        isFromWatchFolder: Bool = false,
        settings: AppSettings,
        apiKey: String,
        historyStore: HistoryStore,
        diarizerPath: String? = nil
    ) {
        let supported = Set(["mp3", "wav", "m4a", "aac", "flac", "ogg", "opus", "mov", "mp4", "m4v"])
        let cleanURLs = urls.filter { url in
            supported.contains(url.pathExtension.lowercased()) && FileManager.default.fileExists(atPath: url.path)
        }
        guard !cleanURLs.isEmpty else { return }

        guard ModelManager.isModelPathValidOrAppleSpeech(settings.modelPath) else {
            errorMessage = "Speech model not found. Select one in Models."
            return
        }

        var newlyAdded: [FileQueueItem] = []
        for url in cleanURLs {
            let alreadyQueued = queue.contains {
                $0.url.standardizedFileURL == url.standardizedFileURL &&
                ($0.status == .pending || $0.status == .transcribing)
            }
            if !alreadyQueued {
                let item = FileQueueItem(
                    url: url,
                    category: preferredCategory,
                    saveMarkdownBesideSource: saveMarkdownBesideSource,
                    isFromWatchFolder: isFromWatchFolder
                )
                queue.append(item)
                newlyAdded.append(item)
            }
        }

        if selectedQueueItemID == nil, let first = newlyAdded.first {
            selectedQueueItemID = first.id
            selectedFileURL = first.url
        }

        if !isTranscribing {
            startQueueWorker(settings: settings, apiKey: apiKey, historyStore: historyStore, diarizerPath: diarizerPath)
        }
    }

    func selectQueueItem(_ item: FileQueueItem) {
        selectedQueueItemID = item.id
        syncPublishedFields(from: item)
    }

    func removeQueueItem(_ item: FileQueueItem) {
        guard item.status != .transcribing else {
            cancel()
            return
        }
        queue.removeAll { $0.id == item.id }
        if selectedQueueItemID == item.id {
            selectedQueueItemID = queue.first?.id
            if let first = queue.first {
                syncPublishedFields(from: first)
            } else {
                transcript = ""
                segments = []
                speakerNames = [:]
                selectedFileURL = nil
                errorMessage = nil
                statusMessage = ""
                progress = 0
            }
        }
    }

    func clearFinishedQueueItems() {
        queue.removeAll { $0.status == .completed || $0.status == .failed || $0.status == .cancelled }
        if let active = queue.first {
            selectedQueueItemID = active.id
            syncPublishedFields(from: active)
        } else {
            selectedQueueItemID = nil
            transcript = ""
            segments = []
            speakerNames = [:]
            selectedFileURL = nil
            errorMessage = nil
            statusMessage = ""
            progress = 0
        }
    }

    func renameSpeaker(id: Int32, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let targetID = selectedQueueItemID ?? queue.last?.id,
              let idx = queue.firstIndex(where: { $0.id == targetID }) else {
            return
        }
        if trimmed.isEmpty {
            queue[idx].speakerNames.removeValue(forKey: id)
        } else {
            queue[idx].speakerNames[id] = trimmed
        }
        let updated = TranscriptFormatter.renderPlainText(
            segments: queue[idx].segments,
            includeTimestamps: true,
            speakerNames: queue[idx].speakerNames
        )
        if !updated.isEmpty {
            queue[idx].transcript = updated
        }
        syncPublishedFields(from: queue[idx])
    }

    func renderActiveSRT() -> String {
        TranscriptFormatter.renderSRT(segments: segments, speakerNames: speakerNames)
    }

    func renderActiveVTT() -> String {
        TranscriptFormatter.renderVTT(segments: segments, speakerNames: speakerNames)
    }

    func renderActiveMarkdown() -> String {
        let name = selectedFileURL?.deletingPathExtension().lastPathComponent ?? "Transcript"
        let body = TranscriptFormatter.renderPlainText(
            segments: segments,
            includeTimestamps: true,
            speakerNames: speakerNames
        )
        let content = body.isEmpty ? transcript : body
        return """
        # \(name)

        _Transcribed \(Date().formatted(date: .abbreviated, time: .shortened))_

        \(content)
        """
    }

    func cancel() {
        control.requestCancel()
    }

    private func syncPublishedFields(from item: FileQueueItem) {
        selectedFileURL = item.url
        progress = item.progress
        statusMessage = item.statusDetail
        transcript = item.transcript
        segments = item.segments
        speakerNames = item.speakerNames
        errorMessage = item.errorMessage
    }

    private func startQueueWorker(
        settings: AppSettings,
        apiKey: String,
        historyStore: HistoryStore,
        diarizerPath: String?
    ) {
        queueTask?.cancel()
        isTranscribing = true
        queueTask = Task { [weak self] in
            guard let self else { return }
            while let nextIndex = self.queue.firstIndex(where: { $0.status == .pending }) {
                let item = self.queue[nextIndex]
                await self.processSingleItem(
                    itemID: item.id,
                    url: item.url,
                    saveMarkdownBesideSource: item.saveMarkdownBesideSource,
                    settings: settings,
                    apiKey: apiKey,
                    historyStore: historyStore,
                    diarizerPath: diarizerPath
                )
            }
            self.isTranscribing = false
        }
    }

    private func processSingleItem(
        itemID: UUID,
        url: URL,
        saveMarkdownBesideSource: Bool,
        settings: AppSettings,
        apiKey: String,
        historyStore: HistoryStore,
        diarizerPath: String?
    ) async {
        control.reset()
        updateItem(itemID) { item in
            item.status = .transcribing
            item.progress = 0.05
            item.statusDetail = settings.modelPath == ModelManager.appleSpeechModelToken
                ? "Preparing Apple Speech…"
                : "Decoding audio…"
            item.errorMessage = nil
        }
        if selectedQueueItemID == nil || selectedQueueItemID == itemID {
            selectedQueueItemID = itemID
        }

        let ctrl = control
        let modelPath = settings.modelPath
        let customWords = settings.customWords
        let removeFillers = settings.removeFillerWords
        let languageCode = settings.dictationLanguageCode
        let includeTimestamps = settings.fileIncludeTimestamps
        let runDiarize = (settings.meetingEnableDiarization && diarizerPath != nil)

        let result: Result<(segments: [TranscriptSegmentItem], plainText: String, rawText: String, durationMs: Int), Error> =
            await Task.detached(priority: .userInitiated) {
                do {
                    var segs: [TranscriptSegmentItem] = []
                    let durationMs: Int

                    if modelPath == ModelManager.appleSpeechModelToken {
                        await self.updateProgress(itemID, progress: 0.25, detail: "Transcribing with Apple Speech…")
                        let asset = AVURLAsset(url: url)
                        let durSecs = (try? await asset.load(.duration).seconds) ?? 0
                        let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
                        var effectiveSecs = durSecs
                        if videoTracks.isEmpty,
                           let af = try? AVAudioFile(forReading: url),
                           af.fileFormat.sampleRate > 0,
                           af.length > 0 {
                            let packetSecs = Double(af.length) / af.fileFormat.sampleRate
                            if packetSecs.isFinite && packetSecs > 0 && (!effectiveSecs.isFinite || effectiveSecs <= 0 || effectiveSecs > packetSecs + 1.5) {
                                effectiveSecs = packetSecs
                            }
                        }
                        durationMs = max(0, Int((effectiveSecs.isFinite ? effectiveSecs : 0) * 1000))
                        let text = try AppleSpeechTranscriber.transcribeAudioFile(
                            url: url,
                            languageCode: languageCode,
                            customWords: customWords,
                            isCancelled: { ctrl.isCancelled() }
                        )
                        let cleaned = TextCleanup.cleanFast(text, removeFillers: removeFillers, customWords: customWords)
                        if !cleaned.isEmpty {
                            segs = [TranscriptSegmentItem(t0Ms: 0, t1Ms: Int64(max(500, durationMs)), speakerID: 0, text: cleaned)]
                        }
                    } else {
                        let pcm = try await Self.decodeTo16kMonoFloat32(url: url)
                        guard !pcm.isEmpty else {
                            throw NSError(domain: "WhiteDictate.File", code: 1, userInfo: [
                                NSLocalizedDescriptionKey: "Audio file contains no readable audio samples."
                            ])
                        }
                        durationMs = pcm.count * 1000 / 16000
                        if ctrl.isCancelled() {
                            throw CancellationError()
                        }

                        await self.updateProgress(itemID, progress: 0.14, detail: "Loading speech model…")
                        var errBuf = [CChar](repeating: 0, count: 512)
                        guard let eng = wd_offline_create(modelPath, &errBuf, Int32(errBuf.count)) else {
                            let msg = String(cString: errBuf)
                            throw NSError(domain: "WhiteDictate.File", code: 2, userInfo: [
                                NSLocalizedDescriptionKey: msg.isEmpty ? "Failed to open model." : msg
                            ])
                        }
                        guard ctrl.setEngineIfNotCancelled(eng) else {
                            wd_engine_destroy(eng)
                            throw CancellationError()
                        }
                        defer {
                            ctrl.clearHandles()
                            wd_engine_destroy(eng)
                        }

                        let chunkSize = 90 * 16000
                        let totalChunks = max(1, (pcm.count + chunkSize - 1) / chunkSize)
                        let cVocabStorage = customWords
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                            .map { strdup($0) }
                        defer { for ptr in cVocabStorage { free(ptr) } }
                        let cVocabPtrs: [UnsafePointer<CChar>?] = cVocabStorage.map { UnsafePointer($0) }
                        let translateToEnglish = (settings.translationTargetLanguageCode == "en" && settings.aiProvider == .off)

                        for idx in 0..<totalChunks {
                            if ctrl.isCancelled() { throw CancellationError() }
                            await self.updateProgress(
                                itemID,
                                progress: 0.16 + 0.60 * (Double(idx) / Double(totalChunks)),
                                detail: totalChunks > 1 ? "Transcribing part \(idx + 1) of \(totalChunks)…" : "Transcribing audio…"
                            )

                            let start = idx * chunkSize
                            let end = min(pcm.count, start + chunkSize)
                            let slice = Array(pcm[start..<end])
                            let chunkOffsetMs = Int64(start) * 1000 / 16000

                            var segsPtr: UnsafeMutablePointer<wd_transcript_segment_t>?
                            var nSegs: Int32 = 0
                            var runErr = [CChar](repeating: 0, count: 512)
                            let st = slice.withUnsafeBufferPointer { pcmBuf -> Int32 in
                                if cVocabPtrs.isEmpty {
                                    return wd_offline_run_segments(
                                        eng, pcmBuf.baseAddress, Int32(pcmBuf.count),
                                        nil, 0, languageCode, translateToEnglish,
                                        &segsPtr, &nSegs, &runErr, Int32(runErr.count)
                                    )
                                } else {
                                    return cVocabPtrs.withUnsafeBufferPointer { vocabBuf in
                                        wd_offline_run_segments(
                                            eng, pcmBuf.baseAddress, Int32(pcmBuf.count),
                                            vocabBuf.baseAddress, Int32(vocabBuf.count),
                                            languageCode, translateToEnglish,
                                            &segsPtr, &nSegs, &runErr, Int32(runErr.count)
                                        )
                                    }
                                }
                            }

                            if ctrl.isCancelled() {
                                if let segsPtr { wd_segments_free(segsPtr, nSegs) }
                                throw CancellationError()
                            }
                            guard st == 0 else {
                                let msg = String(cString: runErr)
                                throw NSError(domain: "WhiteDictate.File", code: Int(st), userInfo: [
                                    NSLocalizedDescriptionKey: msg.isEmpty ? "Transcription failed." : msg
                                ])
                            }

                            if let segsPtr, nSegs > 0 {
                                for i in 0..<Int(nSegs) {
                                    let raw = segsPtr[i]
                                    let rawStr = raw.text.map { String(cString: $0) } ?? ""
                                    let cleanPart = TextCleanup.cleanFast(rawStr, removeFillers: removeFillers, customWords: customWords)
                                    guard !cleanPart.isEmpty else { continue }
                                    let shiftedWords = TranscriptSegmentItem.extractShiftedWords(from: raw, offsetMs: chunkOffsetMs)
                                    let t0 = chunkOffsetMs + max(0, raw.t0_ms)
                                    let t1 = chunkOffsetMs + max(raw.t1_ms, raw.t0_ms + 120)
                                    segs.append(
                                        TranscriptSegmentItem(
                                            t0Ms: t0,
                                            t1Ms: t1,
                                            speakerID: raw.speaker_id,
                                            text: cleanPart,
                                            words: shiftedWords
                                        )
                                    )
                                }
                                wd_segments_free(segsPtr, nSegs)
                            }
                        }

                        // Optional Sortformer speaker diarization pass on decoded PCM
                        if runDiarize, let dPath = diarizerPath, !segs.isEmpty {
                            await self.updateProgress(itemID, progress: 0.80, detail: "Identifying speakers (Sortformer)…")
                            var dErr = [CChar](repeating: 0, count: 512)
                            if let diarizer = wd_diarizer_create(dPath, &dErr, Int32(dErr.count)) {
                                if ctrl.setDiarizerIfNotCancelled(diarizer) {
                                    var turnsPtr: UnsafeMutablePointer<wd_speaker_turn_t>?
                                    var nTurns: Int32 = 0
                                    let dst = pcm.withUnsafeBufferPointer { buf in
                                        wd_diarizer_run(diarizer, buf.baseAddress, Int32(buf.count), &turnsPtr, &nTurns, &dErr, Int32(dErr.count))
                                    }
                                    if dst == 0, let turnsPtr, nTurns > 0 {
                                        var turns: [SpeakerTurnItem] = []
                                        for i in 0..<Int(nTurns) {
                                            let t = turnsPtr[i]
                                            turns.append(SpeakerTurnItem(t0Ms: t.t0_ms, t1Ms: t.t1_ms, speakerID: t.speaker_id))
                                        }
                                        wd_speaker_turns_free(turnsPtr)
                                        segs = TranscriptFormatter.attributeSpeakers(segments: segs, turns: turns)
                                    }
                                }
                                wd_diarizer_destroy(diarizer)
                            }
                        }
                    }

                    let rawJoined = segs.map(\.text).joined(separator: " ")
                    var displayText = TranscriptFormatter.renderPlainText(
                        segments: segs,
                        includeTimestamps: includeTimestamps
                    )

                    if settings.aiProvider != .off && !rawJoined.isEmpty && !includeTimestamps && segs.allSatisfy({ $0.speakerID <= 0 }) {
                        await self.updateProgress(itemID, progress: 0.92, detail: "Polishing with \(settings.aiProvider.shortName)…")
                        displayText = await AIPostProcessor.polishTextSafely(rawJoined, settings: settings, apiKey: apiKey)
                        if segs.count == 1 {
                            segs[0].text = displayText
                        }
                    }

                    return .success((segs, displayText, rawJoined, durationMs))
                } catch {
                    return .failure(error)
                }
            }.value

        switch result {
        case .success(let payload):
            var finalSpeakerNames: [Int32: String] = [:]
            if settings.aiProvider != .off && payload.segments.contains(where: { $0.speakerID > 0 }) {
                let preview = TranscriptFormatter.renderPlainText(segments: payload.segments, includeTimestamps: true)
                finalSpeakerNames = await AIPostProcessor.inferSpeakerNames(
                    transcriptWithSpeakers: preview,
                    settings: settings,
                    apiKey: apiKey
                )
            }
            let rendered = TranscriptFormatter.renderPlainText(
                segments: payload.segments,
                includeTimestamps: includeTimestamps,
                speakerNames: finalSpeakerNames
            )
            let finalOut = rendered.isEmpty ? payload.plainText : rendered

            let inferredCategory: TranscriptCategory = {
                if let explicit = queue.first(where: { $0.id == itemID })?.category {
                    if explicit == .voiceMemo && payload.segments.contains(where: { $0.speakerID > 0 }) {
                        return TranscriptFormatter.inferCategory(
                            fileName: url.lastPathComponent,
                            durationMs: payload.durationMs,
                            segments: payload.segments,
                            isMeeting: false
                        )
                    }
                    return explicit
                }
                return TranscriptFormatter.inferCategory(
                    fileName: url.lastPathComponent,
                    durationMs: payload.durationMs,
                    segments: payload.segments,
                    isMeeting: false
                )
            }()

            var savedDocID: UUID?
            if !finalOut.isEmpty, let docStore = documentStore {
                let doc = TranscriptDocument(
                    title: url.deletingPathExtension().lastPathComponent,
                    category: inferredCategory,
                    appOrSourceName: url.lastPathComponent,
                    mediaFilePath: url.path,
                    durationMs: payload.durationMs,
                    languageCode: settings.dictationLanguageCode,
                    segments: payload.segments,
                    speakerNames: finalSpeakerNames
                )
                docStore.saveDocument(doc)
                savedDocID = doc.id
            }

            updateItem(itemID) { item in
                item.status = .completed
                item.progress = 1.0
                item.statusDetail = finalOut.isEmpty ? "No speech detected." : "Done"
                item.segments = payload.segments
                item.speakerNames = finalSpeakerNames
                item.transcript = finalOut
                item.durationMs = payload.durationMs
                item.category = inferredCategory
                item.documentID = savedDocID
            }

            if saveMarkdownBesideSource && !finalOut.isEmpty {
                let mdURL = url.deletingPathExtension().appendingPathExtension("md")
                let title = url.deletingPathExtension().lastPathComponent
                let md = """
                # \(title)

                _Auto-transcribed from \(url.lastPathComponent) on \(Date().formatted(date: .abbreviated, time: .shortened))_

                \(finalOut)
                """
                try? md.write(to: mdURL, atomically: true, encoding: .utf8)
            }

            if !finalOut.isEmpty {
                historyStore.saveEntry(
                    samples: [],
                    durationMs: payload.durationMs,
                    rawText: payload.rawText,
                    finalText: finalOut,
                    saveAudio: false,
                    sourceKind: .file,
                    documentID: savedDocID,
                    maxEntries: nil
                )
            }

        case .failure(let error):
            if error is CancellationError || control.isCancelled() {
                updateItem(itemID) { item in
                    item.status = .cancelled
                    item.progress = 0
                    item.statusDetail = "Cancelled"
                }
            } else {
                updateItem(itemID) { item in
                    item.status = .failed
                    item.progress = 0
                    item.statusDetail = "Failed"
                    item.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func updateProgress(_ itemID: UUID, progress: Double, detail: String) {
        updateItem(itemID) { item in
            item.progress = progress
            item.statusDetail = detail
        }
    }

    private func updateItem(_ itemID: UUID, mutate: (inout FileQueueItem) -> Void) {
        guard let idx = queue.firstIndex(where: { $0.id == itemID }) else { return }
        mutate(&queue[idx])
        if selectedQueueItemID == itemID || selectedQueueItemID == nil {
            syncPublishedFields(from: queue[idx])
        }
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
