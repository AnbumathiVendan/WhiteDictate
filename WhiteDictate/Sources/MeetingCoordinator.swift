import AppKit
import Foundation

private final class MeetingEngineBox: @unchecked Sendable {
    private let lock = NSLock()
    private var asrEngine: OpaquePointer?
    private var diarizer: OpaquePointer?
    private var latestTurns: [SpeakerTurnItem] = []
    private var rawSampleCursor: Int = 0
    private var isProcessingChunk: Bool = false

    func reset() {
        lock.lock()
        rawSampleCursor = 0
        isProcessingChunk = false
        latestTurns = []
        lock.unlock()
    }

    func setEngines(asr: OpaquePointer?, diarizer d: OpaquePointer?) {
        lock.lock()
        asrEngine = asr
        diarizer = d
        lock.unlock()
    }

    func finishCursor(totalSamples: Int) -> Int {
        lock.lock()
        let prev = rawSampleCursor
        rawSampleCursor = totalSamples
        lock.unlock()
        return prev
    }

    func claimChunk(totalSamples: Int, minSamples: Int = 72_000) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard !isProcessingChunk else { return nil }
        let avail = totalSamples - rawSampleCursor
        guard avail >= minSamples else { return nil }
        let start = rawSampleCursor
        rawSampleCursor = totalSamples
        isProcessingChunk = true
        return start
    }

    func finishChunk() {
        lock.lock()
        isProcessingChunk = false
        lock.unlock()
    }

    func currentASREngine() -> OpaquePointer? {
        lock.lock()
        defer { lock.unlock() }
        return asrEngine
    }

    func currentDiarizer() -> OpaquePointer? {
        lock.lock()
        defer { lock.unlock() }
        return diarizer
    }

    func setLatestTurns(_ turns: [SpeakerTurnItem]) {
        lock.lock()
        latestTurns = turns
        lock.unlock()
    }

    func getLatestTurns() -> [SpeakerTurnItem] {
        lock.lock()
        defer { lock.unlock() }
        return latestTurns
    }

    func releaseAll() {
        lock.lock()
        let eng = asrEngine
        asrEngine = nil
        let d = diarizer
        diarizer = nil
        lock.unlock()
        if let eng { wd_engine_destroy(eng) }
        if let d { wd_diarizer_destroy(d) }
    }
}

struct MeetingQAItem: Identifiable, Hashable {
    let id: UUID
    let askedAt: Date
    let elapsedSeconds: Int
    let question: String
    var answer: String
    var isPending: Bool
    var errorMessage: String?

    init(
        id: UUID = UUID(),
        askedAt: Date = Date(),
        elapsedSeconds: Int,
        question: String,
        answer: String = "",
        isPending: Bool = true,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.askedAt = askedAt
        self.elapsedSeconds = elapsedSeconds
        self.question = question
        self.answer = answer
        self.isPending = isPending
        self.errorMessage = errorMessage
    }
}

enum CaptureSessionMode: Equatable {
    case meeting
    case audioTranscriber
}

enum MeetingSessionState: Equatable {
    case idle
    case recording
    case summarizing
    case reviewing
}

@MainActor
final class MeetingCoordinator: ObservableObject {
    @Published private(set) var state: MeetingSessionState = .idle
    @Published private(set) var sessionMode: CaptureSessionMode = .meeting
    @Published private(set) var sessionIncludesMicrophone: Bool = true
    @Published private(set) var activeAppName: String = "Live Note"
    @Published private(set) var elapsedSeconds: Int = 0
    @Published private(set) var isSystemAudioActive: Bool = false
    @Published private(set) var systemAudioWarning: String?
    @Published private(set) var segments: [TranscriptSegmentItem] = []
    @Published var speakerNames: [Int32: String] = [:]
    @Published private(set) var qaItems: [MeetingQAItem] = []
    @Published private(set) var statusBanner: String?
    @Published var reviewTitle: String = ""
    @Published var reviewMarkdown: String = ""
    @Published private(set) var detectedPromptApp: String?
    @Published var isCollapsedToPill: Bool = false

    private let settingsStore: SettingsStore
    private let secretsStore: AISecretsStore
    private let modelManager: ModelManager
    private let historyStore: HistoryStore
    private let notetakerManager: NotetakerManager
    weak var documentStore: TranscriptDocumentStore?

    @Published private(set) var lastSavedDocumentID: UUID?

    private let recorder = SystemAudioRecorder()
    private let inferenceQueue = DispatchQueue(label: "com.anbu.whitedictate.meeting.inference", qos: .userInitiated)
    private let engineBox = MeetingEngineBox()

    private var chunkTimer: DispatchSourceTimer?
    private var elapsedTimer: DispatchSourceTimer?
    private var backgroundActivityToken: NSObjectProtocol?
    private var lastNameInferAt: Date = .distantPast
    private var manuallyRenamedSpeakers: Set<Int32> = []
    private var allRecordedSamples: [Float] = []

    var onOpenPanelRequested: (() -> Void)?
    var onClosePanelRequested: (() -> Void)?
    var onOpenCompletedDocumentRequested: ((TranscriptDocument) -> Void)?

    init(
        settingsStore: SettingsStore,
        secretsStore: AISecretsStore,
        modelManager: ModelManager,
        historyStore: HistoryStore,
        notetakerManager: NotetakerManager
    ) {
        self.settingsStore = settingsStore
        self.secretsStore = secretsStore
        self.modelManager = modelManager
        self.historyStore = historyStore
        self.notetakerManager = notetakerManager
    }

    var distinctSpeakerIDs: [Int32] {
        let ids = Set(segments.map(\.speakerID).filter { $0 > 0 })
        if ids.isEmpty && !segments.isEmpty {
            return [1]
        }
        return ids.sorted()
    }

    func speakerDisplayName(for id: Int32) -> String {
        TranscriptFormatter.speakerLabel(for: id, customNames: speakerNames)
    }

    func renameSpeaker(id: Int32, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        manuallyRenamedSpeakers.insert(id)
        if trimmed.isEmpty {
            speakerNames.removeValue(forKey: id)
        } else {
            speakerNames[id] = trimmed
        }
    }

    func presentCallDetectedPrompt(appName: String, autoStart: Bool) {
        guard state == .idle else { return }
        if autoStart {
            startMeeting(appName: appName)
        } else {
            detectedPromptApp = appName
            onOpenPanelRequested?()
        }
    }

    func dismissCallDetectedPrompt() {
        detectedPromptApp = nil
        if state == .idle {
            onClosePanelRequested?()
        }
    }

    func startMeeting(appName: String = "Meeting") {
        let captureSys = settingsStore.settings.meetingCaptureSystemAudio
        startLiveNote(
            includeMicrophone: true,
            includeSystemAudio: captureSys,
            sourceLabel: appName,
            targetApplicationBundleID: nil
        )
    }

    func startAudioTranscriber(sourceLabel: String = "System Audio", targetApplicationBundleID: String? = nil) {
        startLiveNote(
            includeMicrophone: false,
            includeSystemAudio: true,
            sourceLabel: sourceLabel,
            targetApplicationBundleID: targetApplicationBundleID
        )
    }

    func startLiveNote(
        includeMicrophone: Bool,
        includeSystemAudio: Bool,
        sourceLabel: String = "Live Note",
        targetApplicationBundleID: String? = nil
    ) {
        let mode: CaptureSessionMode = includeMicrophone ? .meeting : .audioTranscriber
        let effectiveSys = (!includeMicrophone && !includeSystemAudio) ? true : includeSystemAudio
        startCaptureSession(
            mode: mode,
            includeMicrophone: includeMicrophone,
            includeSystemAudio: effectiveSys,
            appName: sourceLabel,
            targetApplicationBundleID: targetApplicationBundleID
        )
    }

    private func startCaptureSession(
        mode: CaptureSessionMode,
        includeMicrophone needsMic: Bool,
        includeSystemAudio captureSys: Bool,
        appName: String,
        targetApplicationBundleID: String?
    ) {
        guard state == .idle else { return }
        let s = settingsStore.settings
        guard ModelManager.isModelPathValidOrAppleSpeech(s.modelPath) else {
            statusBanner = "Download or select a speech model in Models first."
            onOpenPanelRequested?()
            return
        }

        if needsMic && !AudioRecorder.hasPermission() {
            AudioRecorder.requestPermission { [weak self] granted in
                if granted {
                    self?.startCaptureSession(
                        mode: mode,
                        includeMicrophone: needsMic,
                        includeSystemAudio: captureSys,
                        appName: appName,
                        targetApplicationBundleID: targetApplicationBundleID
                    )
                } else {
                    self?.statusBanner = "Microphone permission required for Mic + System Audio Live Notes."
                    self?.onOpenPanelRequested?()
                }
            }
            return
        }

        if captureSys && !SystemAudioRecorder.hasScreenAudioPermission() {
            systemAudioWarning = "Enable Screen & System Audio Recording in System Settings for remote audio."
        }

        sessionMode = mode
        sessionIncludesMicrophone = needsMic
        lastSavedDocumentID = nil
        detectedPromptApp = nil
        activeAppName = appName
        elapsedSeconds = 0
        isSystemAudioActive = false
        systemAudioWarning = nil
        segments = []
        speakerNames = [:]
        qaItems = []
        statusBanner = nil
        reviewTitle = ""
        reviewMarkdown = ""
        manuallyRenamedSpeakers = []
        allRecordedSamples = []
        lastNameInferAt = .distantPast
        isCollapsedToPill = false

        engineBox.reset()

        let modelPath = s.modelPath
        let diarizerPath = (s.meetingEnableDiarization ? modelManager.diarizerPathIfInstalled : nil)

        state = .recording
        onOpenPanelRequested?()

        // Initialize ASR & Diarizer engines on inferenceQueue
        let box = self.engineBox
        inferenceQueue.async {
            var loadedASR: OpaquePointer?
            if modelPath != ModelManager.appleSpeechModelToken {
                var err = [CChar](repeating: 0, count: 512)
                loadedASR = wd_offline_create(modelPath, &err, Int32(err.count))
            }
            var loadedDiarizer: OpaquePointer?
            if let dPath = diarizerPath {
                var err = [CChar](repeating: 0, count: 512)
                if let d = wd_diarizer_create(dPath, &err, Int32(err.count)) {
                    _ = wd_diarizer_stream_begin(d, &err, Int32(err.count))
                    loadedDiarizer = d
                }
            }
            box.setEngines(asr: loadedASR, diarizer: loadedDiarizer)
        }

        do {
            try recorder.start(
                deviceUID: s.selectedInputDeviceUID,
                includeMicrophone: needsMic,
                micVoiceIsolation: s.voiceIsolationEnabled,
                includeSystemAudio: captureSys,
                targetApplicationBundleID: targetApplicationBundleID,
                onChunk: { _ in },
                onWaveform: { _ in },
                onSystemAudioStatus: { [weak self] active, warning in
                    Task { @MainActor [weak self] in
                        guard let self, self.state == .recording else { return }
                        self.isSystemAudioActive = active
                        self.systemAudioWarning = warning
                    }
                }
            )
        } catch {
            state = .idle
            statusBanner = error.localizedDescription
            releaseNativeEnginesAsync()
            return
        }

        stopTimersAndActivity()
        backgroundActivityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "WhiteDictate Live Note audio capture and transcription"
        )

        let eTimer = DispatchSource.makeTimerSource(flags: .strict, queue: DispatchQueue.main)
        eTimer.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(50))
        eTimer.setEventHandler { [weak self] in
            guard let self, self.state == .recording else { return }
            self.elapsedSeconds += 1
        }
        eTimer.resume()
        elapsedTimer = eTimer

        let cTimer = DispatchSource.makeTimerSource(flags: .strict, queue: DispatchQueue.main)
        cTimer.schedule(deadline: .now() + 4.0, repeating: 4.0, leeway: .milliseconds(100))
        cTimer.setEventHandler { [weak self] in
            self?.processPendingAudioChunk()
        }
        cTimer.resume()
        chunkTimer = cTimer
    }

    private func stopTimersAndActivity() {
        elapsedTimer?.cancel()
        elapsedTimer = nil
        chunkTimer?.cancel()
        chunkTimer = nil
        if let token = backgroundActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            backgroundActivityToken = nil
        }
    }

    func stopAndSummarize() {
        guard state == .recording else { return }
        elapsedTimer?.cancel()
        elapsedTimer = nil
        chunkTimer?.cancel()
        chunkTimer = nil

        state = .summarizing
        statusBanner = "Finalizing transcript & speakers…"
        isCollapsedToPill = false

        let fullSamples = recorder.stopAndCollect()
        allRecordedSamples = fullSamples
        let snapshotStartSample = engineBox.finishCursor(totalSamples: fullSamples.count)

        let tailSamples: [Float] = snapshotStartSample < fullSamples.count
            ? Array(fullSamples[snapshotStartSample..<fullSamples.count])
            : []
        let tailOffsetMs = Int64(snapshotStartSample) * 1000 / 16000
        let settings = settingsStore.settings
        let appName = activeAppName
        let durationSecs = max(elapsedSeconds, fullSamples.count / 16000)
        let includeDiarization = settings.meetingEnableDiarization
        let diarizerPath = modelManager.diarizerPathIfInstalled

        inferenceQueue.async { [weak self] in
            guard let self else { return }

            // 1. Transcribe any remaining tail slice
            if tailSamples.count >= 4000 {
                let tailSegs = self.transcribeSliceLocked(
                    samples: tailSamples,
                    offsetMs: tailOffsetMs,
                    settings: settings
                )
                if !tailSegs.isEmpty {
                    Task { @MainActor [weak self] in
                        self?.segments.append(contentsOf: tailSegs)
                    }
                }
            }

            // 2. Final Sortformer diarization pass on full meeting for maximum accuracy
            var finalTurns: [SpeakerTurnItem] = []
            if includeDiarization, let dPath = diarizerPath, !fullSamples.isEmpty {
                if let activeD = self.engineBox.currentDiarizer() {
                    var turnsPtr: UnsafeMutablePointer<wd_speaker_turn_t>?
                    var nTurns: Int32 = 0
                    if wd_diarizer_stream_flush(activeD, &turnsPtr, &nTurns) == 0,
                       let turnsPtr, nTurns > 0 {
                        for i in 0..<Int(nTurns) {
                            let t = turnsPtr[i]
                            finalTurns.append(SpeakerTurnItem(t0Ms: t.t0_ms, t1Ms: t.t1_ms, speakerID: t.speaker_id))
                        }
                        wd_speaker_turns_free(turnsPtr)
                    }
                }
                if finalTurns.isEmpty {
                    var err = [CChar](repeating: 0, count: 512)
                    if let d = wd_diarizer_create(dPath, &err, Int32(err.count)) {
                        var turnsPtr: UnsafeMutablePointer<wd_speaker_turn_t>?
                        var nTurns: Int32 = 0
                        let st = fullSamples.withUnsafeBufferPointer { buf in
                            wd_diarizer_run(d, buf.baseAddress, Int32(buf.count), &turnsPtr, &nTurns, &err, Int32(err.count))
                        }
                        if st == 0, let turnsPtr, nTurns > 0 {
                            for i in 0..<Int(nTurns) {
                                let t = turnsPtr[i]
                                finalTurns.append(SpeakerTurnItem(t0Ms: t.t0_ms, t1Ms: t.t1_ms, speakerID: t.speaker_id))
                            }
                            wd_speaker_turns_free(turnsPtr)
                        }
                        wd_diarizer_destroy(d)
                    }
                }
            }

            self.engineBox.releaseAll()

            Task { @MainActor [weak self] in
                guard let self else { return }
                if !finalTurns.isEmpty {
                    self.segments = TranscriptFormatter.attributeSpeakers(
                        segments: self.segments,
                        turns: finalTurns
                    )
                }

                let includeTS = self.settingsStore.settings.meetingIncludeTimestamps
                let transcriptBlock = self.buildFormattedTranscript(includeTimestamps: includeTS)
                let cleanTitle = "\(appName) — \(Date().formatted(date: .abbreviated, time: .shortened))"

                let modeSnapshot = self.sessionMode
                let docCategory: TranscriptCategory = .liveNote
                let historyKind: HistorySourceKind = (modeSnapshot == .audioTranscriber) ? .audioCapture : .meeting
                var createdDocID: UUID?
                var savedDocumentForOpen: TranscriptDocument?

                if let docStore = self.documentStore, !transcriptBlock.isEmpty || !fullSamples.isEmpty {
                    let docID = UUID()
                    createdDocID = docID
                    var audioPath: String?
                    if !fullSamples.isEmpty {
                        let prefix = (modeSnapshot == .audioTranscriber) ? "audio" : "meeting"
                        let audioURL = docStore.documentsDir.appendingPathComponent("\(prefix)-\(docID.uuidString).wav")
                        if HistoryStore.writeWav16kMono(samples: fullSamples, to: audioURL) {
                            audioPath = audioURL.path
                        }
                    }
                    let qaEntries = self.qaItems.map {
                        DocumentQAEntry(
                            id: $0.id,
                            askedAt: $0.askedAt,
                            elapsedSeconds: $0.elapsedSeconds,
                            question: $0.question,
                            answer: $0.answer
                        )
                    }
                    let doc = TranscriptDocument(
                        id: docID,
                        title: cleanTitle,
                        category: docCategory,
                        appOrSourceName: appName,
                        mediaFilePath: audioPath,
                        durationMs: durationSecs * 1000,
                        languageCode: settings.dictationLanguageCode,
                        segments: self.segments,
                        speakerNames: self.speakerNames,
                        summaryMarkdown: nil,
                        qaHistory: qaEntries
                    )
                    docStore.saveDocument(doc)
                    savedDocumentForOpen = doc
                }

                if !transcriptBlock.isEmpty {
                    let rawFull = self.segments.map(\.text).joined(separator: " ")
                    self.historyStore.saveEntry(
                        samples: fullSamples,
                        durationMs: durationSecs * 1000,
                        rawText: rawFull,
                        finalText: transcriptBlock,
                        saveAudio: settings.saveRecordings,
                        sourceKind: historyKind,
                        documentID: createdDocID,
                        maxEntries: nil
                    )
                }

                self.lastSavedDocumentID = nil
                self.allRecordedSamples = []
                self.statusBanner = nil
                self.stopTimersAndActivity()
                self.state = .idle
                self.onClosePanelRequested?()
                if let savedDocumentForOpen {
                    self.onOpenCompletedDocumentRequested?(savedDocumentForOpen)
                }
            }
        }
    }

    func discardMeeting() {
        stopTimersAndActivity()
        recorder.stopAndDiscard()
        releaseNativeEnginesAsync()
        if let docID = lastSavedDocumentID {
            documentStore?.deleteDocument(id: docID, cascadeHistory: true)
            lastSavedDocumentID = nil
        }
        segments = []
        speakerNames = [:]
        qaItems = []
        reviewTitle = ""
        reviewMarkdown = ""
        statusBanner = nil
        allRecordedSamples = []
        state = .idle
        onClosePanelRequested?()
    }

    @discardableResult
    func saveReviewedNote() -> Bool {
        let trimmedTitle = reviewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty ? "\(activeAppName) Live Note" : trimmedTitle
        let docCategory: TranscriptCategory = (sessionMode == .audioTranscriber) ? .liveNote : .meeting

        if let docID = lastSavedDocumentID,
           let docStore = documentStore,
           var existing = docStore.document(forID: docID) {
            existing.title = resolvedTitle
            existing.summaryMarkdown = reviewMarkdown
            docStore.saveDocument(existing)
            historyStore.updateFinalTextForDocument(documentID: docID, finalText: reviewMarkdown)
        } else if let docStore = documentStore, !reviewMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let docID = UUID()
            let doc = TranscriptDocument(
                id: docID,
                title: resolvedTitle,
                category: docCategory,
                appOrSourceName: activeAppName,
                durationMs: max(1000, elapsedSeconds * 1000),
                languageCode: settingsStore.settings.dictationLanguageCode,
                segments: segments,
                speakerNames: speakerNames,
                summaryMarkdown: reviewMarkdown,
                qaHistory: qaItems.map {
                    DocumentQAEntry(
                        id: $0.id,
                        askedAt: $0.askedAt,
                        elapsedSeconds: $0.elapsedSeconds,
                        question: $0.question,
                        answer: $0.answer
                    )
                }
            )
            docStore.saveDocument(doc)
            historyStore.saveEntry(
                samples: allRecordedSamples,
                durationMs: max(1000, elapsedSeconds * 1000),
                rawText: segments.map(\.text).joined(separator: " "),
                finalText: reviewMarkdown,
                saveAudio: settingsStore.settings.saveRecordings,
                sourceKind: (sessionMode == .audioTranscriber) ? .audioCapture : .meeting,
                documentID: docID,
                maxEntries: nil
            )
        }

        lastSavedDocumentID = nil
        allRecordedSamples = []
        stopTimersAndActivity()
        state = .idle
        onClosePanelRequested?()
        return true
    }

    func askQuestion(_ rawQuestion: String) {
        let q = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }

        let item = MeetingQAItem(
            elapsedSeconds: elapsedSeconds,
            question: q,
            answer: "",
            isPending: true,
            errorMessage: nil
        )
        qaItems.append(item)
        let itemID = item.id
        let transcriptSnapshot = buildFormattedTranscript(includeTimestamps: true)
        let settings = settingsStore.settings

        Task { [weak self] in
            guard let self else { return }
            do {
                let answer = try await self.runAIAskQuestion(question: q, transcript: transcriptSnapshot, settings: settings)
                if let idx = self.qaItems.firstIndex(where: { $0.id == itemID }) {
                    self.qaItems[idx].answer = answer
                    self.qaItems[idx].isPending = false
                }
            } catch {
                if let idx = self.qaItems.firstIndex(where: { $0.id == itemID }) {
                    self.qaItems[idx].isPending = false
                    self.qaItems[idx].errorMessage = error.localizedDescription
                }
            }
        }
    }

    func buildFormattedTranscript(includeTimestamps: Bool) -> String {
        TranscriptFormatter.renderPlainText(
            segments: segments,
            includeTimestamps: includeTimestamps,
            speakerNames: speakerNames
        )
    }

    // MARK: - Rolling Audio Chunk Pipeline

    private func processPendingAudioChunk() {
        guard state == .recording else { return }
        let snapshot = recorder.snapshotMixedSamples()
        guard let startIdx = engineBox.claimChunk(totalSamples: snapshot.count, minSamples: 72_000) else {
            return
        }

        let slice = Array(snapshot[startIdx..<snapshot.count])
        let offsetMs = Int64(startIdx) * 1000 / 16000
        let settings = settingsStore.settings
        let box = self.engineBox

        inferenceQueue.async { [weak self] in
            defer { box.finishChunk() }
            guard let self else { return }

            if let d = box.currentDiarizer() {
                var turnsPtr: UnsafeMutablePointer<wd_speaker_turn_t>?
                var nTurns: Int32 = 0
                let st = slice.withUnsafeBufferPointer { buf in
                    wd_diarizer_stream_feed(d, buf.baseAddress, Int32(buf.count), &turnsPtr, &nTurns)
                }
                if st == 0, let turnsPtr, nTurns > 0 {
                    var turns: [SpeakerTurnItem] = []
                    for i in 0..<Int(nTurns) {
                        let t = turnsPtr[i]
                        turns.append(SpeakerTurnItem(t0Ms: t.t0_ms, t1Ms: t.t1_ms, speakerID: t.speaker_id))
                    }
                    wd_speaker_turns_free(turnsPtr)
                    box.setLatestTurns(turns)
                }
            }

            let newSegs = self.transcribeSliceLocked(samples: slice, offsetMs: offsetMs, settings: settings)
            let turnsSnapshot = box.getLatestTurns()

            Task { @MainActor [weak self] in
                guard let self, self.state == .recording else { return }
                let attributedNew = TranscriptFormatter.attributeSpeakers(segments: newSegs, turns: turnsSnapshot)
                if !attributedNew.isEmpty {
                    self.segments.append(contentsOf: attributedNew)
                }
                if !turnsSnapshot.isEmpty {
                    self.segments = TranscriptFormatter.attributeSpeakers(segments: self.segments, turns: turnsSnapshot)
                }

                // Periodically infer spoken names every ~30s when AI is enabled
                if settings.aiProvider != .off,
                   self.segments.count >= 2,
                   Date().timeIntervalSince(self.lastNameInferAt) > 30 {
                    self.lastNameInferAt = Date()
                    let textSnapshot = self.buildFormattedTranscript(includeTimestamps: true)
                    let inferred = await self.runAIInferNames(transcript: textSnapshot)
                    for (spkID, name) in inferred where !self.manuallyRenamedSpeakers.contains(spkID) {
                        self.speakerNames[spkID] = name
                    }
                }
            }
        }
    }

    nonisolated private func transcribeSliceLocked(
        samples: [Float],
        offsetMs: Int64,
        settings: AppSettings
    ) -> [TranscriptSegmentItem] {
        guard !samples.isEmpty else { return [] }
        // Skip dead-silence slices so Whisper/Parakeet don't hallucinate on silence
        var sumSq: Float = 0
        for s in samples { sumSq += s * s }
        let rms = sqrt(sumSq / Float(samples.count))
        guard rms > 0.0025 else { return [] }

        if settings.modelPath == ModelManager.appleSpeechModelToken {
            let tmpURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("wd-meeting-\(UUID().uuidString.prefix(8)).wav")
            defer { try? FileManager.default.removeItem(at: tmpURL) }
            guard HistoryStore.writeWav16kMono(samples: samples, to: tmpURL),
                  let text = try? AppleSpeechTranscriber.transcribeAudioFile(
                      url: tmpURL,
                      languageCode: settings.dictationLanguageCode,
                      customWords: settings.customWords,
                      isCancelled: { false }
                  ) else {
                return []
            }
            let cleaned = TextCleanup.cleanFast(text, removeFillers: settings.removeFillerWords, customWords: settings.customWords)
            guard !cleaned.isEmpty else { return [] }
            let durMs = Int64(samples.count) * 1000 / 16000
            return [TranscriptSegmentItem(t0Ms: offsetMs, t1Ms: offsetMs + durMs, speakerID: 0, text: cleaned)]
        }

        guard let eng = engineBox.currentASREngine() else { return [] }
        let cVocabStorage = settings.customWords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { strdup($0) }
        defer { for ptr in cVocabStorage { free(ptr) } }
        let cVocabPtrs: [UnsafePointer<CChar>?] = cVocabStorage.map { UnsafePointer($0) }

        var segsPtr: UnsafeMutablePointer<wd_transcript_segment_t>?
        var nSegs: Int32 = 0
        var err = [CChar](repeating: 0, count: 512)
        let translateToEnglish = (settings.translationTargetLanguageCode == "en" && settings.aiProvider == .off)

        let st = samples.withUnsafeBufferPointer { pcmBuf -> Int32 in
            if cVocabPtrs.isEmpty {
                return wd_offline_run_segments(
                    eng,
                    pcmBuf.baseAddress,
                    Int32(pcmBuf.count),
                    nil,
                    0,
                    settings.dictationLanguageCode,
                    translateToEnglish,
                    &segsPtr,
                    &nSegs,
                    &err,
                    Int32(err.count)
                )
            } else {
                return cVocabPtrs.withUnsafeBufferPointer { vocabBuf in
                    wd_offline_run_segments(
                        eng,
                        pcmBuf.baseAddress,
                        Int32(pcmBuf.count),
                        vocabBuf.baseAddress,
                        Int32(vocabBuf.count),
                        settings.dictationLanguageCode,
                        translateToEnglish,
                        &segsPtr,
                        &nSegs,
                        &err,
                        Int32(err.count)
                    )
                }
            }
        }

        guard st == 0, let segsPtr, nSegs > 0 else { return [] }
        defer { wd_segments_free(segsPtr, nSegs) }

        var items: [TranscriptSegmentItem] = []
        for i in 0..<Int(nSegs) {
            let raw = segsPtr[i]
            let rawText = raw.text.map { String(cString: $0) } ?? ""
            let cleaned = TextCleanup.cleanFast(
                rawText,
                removeFillers: settings.removeFillerWords,
                customWords: settings.customWords
            )
            guard !cleaned.isEmpty else { continue }
            let shiftedWords = TranscriptSegmentItem.extractShiftedWords(from: raw, offsetMs: offsetMs)
            let t0 = offsetMs + max(0, raw.t0_ms)
            let t1 = offsetMs + max(raw.t1_ms, raw.t0_ms + 120)
            items.append(
                TranscriptSegmentItem(
                    t0Ms: t0,
                    t1Ms: t1,
                    speakerID: raw.speaker_id,
                    text: cleaned,
                    words: shiftedWords
                )
            )
        }
        return items
    }

    private func releaseNativeEnginesAsync() {
        let box = self.engineBox
        inferenceQueue.async {
            box.releaseAll()
        }
    }

    // MARK: - AI Helpers with Key Failover

    private func buildExecutionCandidates(settings: AppSettings) -> [AIFallbackCandidate] {
        var candidates: [AIFallbackCandidate] = []
        let primary = settings.aiProvider
        var primaryKeyIdx: Int?
        if primary != .off {
            if primary.requiresAPIKey {
                let keys = secretsStore.apiKeys(for: primary)
                let idx = secretsStore.bestAvailableKeyIndex(for: primary)
                let key = (keys.indices.contains(idx) ? keys[idx] : keys.first ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty {
                    primaryKeyIdx = idx
                    candidates.append(
                        AIFallbackCandidate(
                            provider: primary,
                            model: settings.selectedModel(for: primary),
                            apiKey: key,
                            keyIndex: idx
                        )
                    )
                }
            } else if primary == .appleIntelligence && TextCleanup.isAppleIntelligenceAvailable {
                candidates.append(
                    AIFallbackCandidate(
                        provider: .appleIntelligence,
                        model: AIProviderKind.appleIntelligence.defaultModel,
                        apiKey: "",
                        keyIndex: nil
                    )
                )
            } else if primary == .local {
                candidates.append(
                    AIFallbackCandidate(
                        provider: .local,
                        model: settings.selectedModel(for: .local),
                        apiKey: "",
                        keyIndex: nil
                    )
                )
            }
        }
        let seedProvider = (primary == .off) ? .google : primary
        candidates.append(
            contentsOf: AIPostProcessor.fallbackCandidates(
                fromPrimary: seedProvider,
                primaryKeyIndex: primaryKeyIdx,
                settings: settings,
                secrets: secretsStore
            )
        )
        return candidates
    }

    private func isRateLimitError(_ error: Error) -> Bool {
        let msg = error.localizedDescription.lowercased()
        return msg.contains("429") || msg.contains("rate limit") || msg.contains("quota")
    }

    private func runAIAskQuestion(question: String, transcript: String, settings: AppSettings) async throws -> String {
        let candidates = buildExecutionCandidates(settings: settings)
        guard !candidates.isEmpty else {
            throw NSError(domain: "WhiteDictate.MeetingAI", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Configure an AI provider & API key in the AI tab first."
            ])
        }
        var lastErr: Error?
        for cand in candidates {
            do {
                return try await AIPostProcessor.askMeetingQuestion(
                    question,
                    transcriptWithSpeakers: transcript,
                    settings: settings,
                    apiKey: cand.apiKey,
                    providerOverride: cand.provider,
                    modelOverride: cand.model
                )
            } catch {
                lastErr = error
                if isRateLimitError(error), cand.provider.requiresAPIKey, let idx = cand.keyIndex {
                    secretsStore.markRateLimited(provider: cand.provider, index: idx)
                }
            }
        }
        throw lastErr ?? NSError(domain: "WhiteDictate.MeetingAI", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "All configured AI keys failed."
        ])
    }

    private func runAIInferNames(transcript: String) async -> [Int32: String] {
        let settings = settingsStore.settings
        guard let first = buildExecutionCandidates(settings: settings).first else { return [:] }
        return await AIPostProcessor.inferSpeakerNames(
            transcriptWithSpeakers: transcript,
            settings: settings,
            apiKey: first.apiKey,
            providerOverride: first.provider,
            modelOverride: first.model
        )
    }

    private func runAISummarizeMeeting(
        transcript: String,
        appName: String,
        durationSeconds: Int,
        speakers: [String],
        qaHistory: [(question: String, answer: String)]
    ) async -> (title: String, body: String) {
        let settings = settingsStore.settings
        let candidates = buildExecutionCandidates(settings: settings)
        for cand in candidates {
            if let res = try? await AIPostProcessor.summarizeMeeting(
                transcript,
                meetingApp: appName,
                durationSeconds: durationSeconds,
                speakerList: speakers,
                qaHistory: qaHistory,
                settings: settings,
                apiKey: cand.apiKey,
                providerOverride: cand.provider,
                modelOverride: cand.model
            ) {
                return (res.title, res.markdownBody)
            }
        }
        return ("\(appName) Meeting Notes", "## Summary\nRecorded \(max(1, durationSeconds / 60))m session.")
    }

    private func composeMeetingMarkdownDocument(
        title: String,
        appName: String,
        durationSeconds: Int,
        speakers: [String],
        summaryBody: String,
        transcriptBody: String
    ) -> String {
        let mins = durationSeconds / 60
        let secs = durationSeconds % 60
        let durText = mins > 0 ? "\(mins)m \(secs)s" : "\(secs)s"
        let dateText = Date().formatted(date: .abbreviated, time: .shortened)
        let speakerLine = speakers.isEmpty ? "Single Speaker" : speakers.joined(separator: ", ")

        return """
        # \(title)

        _Recorded \(dateText) • \(appName) • \(durText) • Speakers: \(speakerLine)_

        \(summaryBody)

        ## Timestamped Transcript
        \(transcriptBody.isEmpty ? "_No speech captured._" : transcriptBody)
        """
    }
}
