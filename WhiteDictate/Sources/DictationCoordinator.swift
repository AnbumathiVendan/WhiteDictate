import Foundation
import SwiftUI

enum DictationState: Equatable {
    case idle
    case recording
    case finalizing
}

enum RecordingSessionKind: Equatable {
    case dictation
    case notetaker
}

private final class StreamSharedState: @unchecked Sendable {
    private let lock = NSLock()
    private var pendingPCM: [Float] = []
    private var stopRequested = false
    private var cancelRequested = false
    private var activeEngine: OpaquePointer? // wd_engine_t*

    func reset() {
        lock.lock()
        pendingPCM.removeAll(keepingCapacity: true)
        stopRequested = false
        cancelRequested = false
        activeEngine = nil
        lock.unlock()
    }

    func appendPCM(_ samples: [Float]) {
        lock.lock()
        pendingPCM.append(contentsOf: samples)
        lock.unlock()
    }

    func requestStop() {
        lock.lock()
        stopRequested = true
        lock.unlock()
    }

    func requestCancel() {
        lock.lock()
        cancelRequested = true
        stopRequested = true
        pendingPCM.removeAll()
        if let eng = activeEngine {
            wd_engine_request_abort(eng)
        }
        lock.unlock()
    }

    func setEngineIfNotCancelled(_ engine: OpaquePointer) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelRequested { return false }
        activeEngine = engine
        return true
    }

    func clearEngineAndCheckCancelled() -> Bool {
        lock.lock()
        activeEngine = nil
        let c = cancelRequested
        lock.unlock()
        return c
    }

    func isCancelled() -> Bool {
        lock.lock()
        let c = cancelRequested
        lock.unlock()
        return c
    }

    enum NextStep {
        case feed([Float])
        case wait
        case finish
        case cancelled
    }

    func pollNextChunk(minSamples: Int) -> NextStep {
        lock.lock()
        defer { lock.unlock() }
        if cancelRequested { return .cancelled }
        if pendingPCM.count >= minSamples || (stopRequested && !pendingPCM.isEmpty) {
            let chunk = pendingPCM
            pendingPCM.removeAll(keepingCapacity: true)
            return .feed(chunk)
        }
        if stopRequested { return .finish }
        return .wait
    }
}

@MainActor
final class DictationCoordinator: ObservableObject {
    @Published private(set) var state: DictationState = .idle
    @Published private(set) var sessionKind: RecordingSessionKind = .dictation
    @Published private(set) var lastError: String?

    let overlayViewModel = OverlayViewModel()
    private lazy var overlayController = OverlayPanelController(
        viewModel: overlayViewModel,
        settingsStore: settingsStore,
        onCancel: { [weak self] in self?.cancelDictation() },
        onStop: { [weak self] in self?.stopDictation() }
    )

    private let settingsStore: SettingsStore
    private let historyStore: HistoryStore
    private let hotkeyManager: HotkeyManager
    private let secretsStore: AISecretsStore
    private let notetakerManager: NotetakerManager
    private let audioRecorder = AudioRecorder()

    private let inferenceQueue = DispatchQueue(label: "com.anbu.whitedictate.inference", qos: .userInitiated)
    private let streamState = StreamSharedState()
    private var pendingRecordedSamples: [Float] = []
    private var recordingStartDate = Date()
    private var elapsedTimer: Timer?

    init(
        settingsStore: SettingsStore,
        historyStore: HistoryStore,
        hotkeyManager: HotkeyManager,
        secretsStore: AISecretsStore,
        notetakerManager: NotetakerManager
    ) {
        self.settingsStore = settingsStore
        self.historyStore = historyStore
        self.hotkeyManager = hotkeyManager
        self.secretsStore = secretsStore
        self.notetakerManager = notetakerManager
    }

    func toggleOrStartManual() {
        switch state {
        case .idle:
            startDictation()
        case .recording:
            stopDictation()
        case .finalizing:
            break
        }
    }

    func toggleOrStartNotetaker() {
        switch state {
        case .idle:
            startNotetaker()
        case .recording:
            stopDictation()
        case .finalizing:
            break
        }
    }

    func startDictation() {
        startSession(kind: .dictation)
    }

    func startNotetaker() {
        guard state == .idle else { return }
        // Prompt user where to store .md notes on first use if not configured yet
        guard notetakerManager.ensureFolderSelected(forcePrompt: false) != nil else {
            hotkeyManager.resetToIdle()
            return
        }
        startSession(kind: .notetaker)
    }

    private func startSession(kind: RecordingSessionKind) {
        guard state == .idle else { return }

        let settings = settingsStore.settings
        guard !settings.modelPath.isEmpty, FileManager.default.fileExists(atPath: settings.modelPath) else {
            hotkeyManager.resetToIdle()
            showTransientError("Parakeet model not found. Select it in Models.")
            return
        }

        guard AudioRecorder.hasPermission() else {
            hotkeyManager.resetToIdle()
            AudioRecorder.requestPermission { [weak self] granted in
                if !granted {
                    self?.showTransientError("Microphone permission denied.")
                }
            }
            return
        }

        lastError = nil
        sessionKind = kind
        state = .recording
        recordingStartDate = Date()
        streamState.reset()

        overlayViewModel.sessionKind = kind
        overlayViewModel.isLoadingModel = true
        overlayViewModel.isFinalizing = false
        overlayViewModel.isPolishingAI = false
        overlayViewModel.savedBadgeText = nil
        overlayViewModel.elapsedSeconds = 0
        overlayViewModel.committedText = ""
        overlayViewModel.tentativeText = ""
        overlayViewModel.errorMessage = nil
        overlayViewModel.waveformBars = Array(repeating: 0.14, count: 9)
        startElapsedTimer()
        overlayController.show()

        let shared = streamState
        do {
            try audioRecorder.start(
                deviceUID: settings.selectedInputDeviceUID,
                onSamples: { samples in
                    shared.appendPCM(samples)
                },
                onWaveform: { [weak self] bars in
                    Task { @MainActor [weak self] in
                        guard let self, self.state == .recording else { return }
                        self.overlayViewModel.waveformBars = bars
                    }
                }
            )
        } catch {
            stopElapsedTimer()
            hotkeyManager.resetToIdle()
            state = .idle
            showTransientError(error.localizedDescription)
            return
        }

        let modelPath = settings.modelPath
        let customWords = settings.customWords
        inferenceQueue.async { [weak self] in
            self?.runInferenceSession(modelPath: modelPath, customWords: customWords, shared: shared)
        }
    }

    func stopDictation() {
        guard state == .recording else { return }
        stopElapsedTimer()
        state = .finalizing
        hotkeyManager.resetToIdle()

        let recordedSamples = audioRecorder.stopAndCollect()
        overlayViewModel.isFinalizing = true
        pendingRecordedSamples = recordedSamples
        streamState.requestStop()
    }

    func cancelDictation() {
        guard state != .idle else { return }
        stopElapsedTimer()
        hotkeyManager.resetToIdle()
        audioRecorder.stopAndDiscard()
        streamState.requestCancel()

        pendingRecordedSamples = []
        overlayViewModel.isPolishingAI = false
        overlayController.hide()
        state = .idle
    }

    private func startElapsedTimer() {
        stopElapsedTimer()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.state == .recording else { return }
                self.overlayViewModel.elapsedSeconds = max(0, Int(Date().timeIntervalSince(self.recordingStartDate)))
            }
        }
    }

    private func stopElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    private func showTransientError(_ message: String) {
        lastError = message
        overlayViewModel.errorMessage = message
        overlayViewModel.isLoadingModel = false
        overlayViewModel.isFinalizing = false
        overlayController.show()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.state == .idle else { return }
            self.overlayController.hide()
            self.overlayViewModel.errorMessage = nil
        }
    }

    // Runs on `inferenceQueue`
    nonisolated private func runInferenceSession(modelPath: String, customWords: [String], shared: StreamSharedState) {
        var errBuf = [CChar](repeating: 0, count: 512)
        // L=5600ms, C=480ms, R=320ms gives snappy ~0.8s live streaming on Parakeet Unified
        guard let engine = wd_engine_create(modelPath, 5600, 480, 320, &errBuf, Int32(errBuf.count)) else {
            let errMsg = String(cString: errBuf)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !shared.isCancelled() {
                    self.audioRecorder.stopAndDiscard()
                    self.hotkeyManager.resetToIdle()
                    self.state = .idle
                    self.showTransientError(errMsg.isEmpty ? "Failed to load model" : errMsg)
                }
            }
            return
        }

        guard shared.setEngineIfNotCancelled(engine) else {
            wd_engine_destroy(engine)
            return
        }

        Task { @MainActor [weak self] in
            self?.overlayViewModel.isLoadingModel = false
        }

        var finalRawText = ""
        if wd_engine_is_streaming(engine) {
            streamLoop: while true {
                switch shared.pollNextChunk(minSamples: 5120) {
                case .cancelled, .finish:
                    break streamLoop
                case .wait:
                    Thread.sleep(forTimeInterval: 0.035)
                case .feed(let chunkToFeed):
                    var snap = wd_stream_snapshot_t()
                    let st = chunkToFeed.withUnsafeBufferPointer { buf -> Int32 in
                        wd_engine_feed(engine, buf.baseAddress, Int32(buf.count), &snap)
                    }
                    if st == 0 {
                        if snap.result_changed {
                            let committed = snap.committed_text.map { String(cString: $0) } ?? ""
                            let full = snap.full_text.map { String(cString: $0) } ?? ""
                            let (dispCommitted, dispTentative) = Self.splitDisplayText(committed: committed, full: full)
                            Task { @MainActor [weak self] in
                                guard let self, !shared.isCancelled() else { return }
                                self.overlayViewModel.committedText = dispCommitted
                                self.overlayViewModel.tentativeText = dispTentative
                            }
                        }
                        wd_snapshot_free(&snap)
                    }
                }
            }

            if !shared.isCancelled() {
                var finSnap = wd_stream_snapshot_t()
                if wd_engine_finalize(engine, &finSnap) == 0 {
                    finalRawText = finSnap.full_text.map { String(cString: $0) } ?? ""
                    wd_snapshot_free(&finSnap)
                }
            }
        } else {
            // Non-streaming / offline model fallback: accumulate audio while recording, transcribe on stop
            var allAudio: [Float] = []
            offlineLoop: while true {
                switch shared.pollNextChunk(minSamples: 1600) {
                case .cancelled:
                    break offlineLoop
                case .wait:
                    Thread.sleep(forTimeInterval: 0.04)
                case .feed(let chunk):
                    allAudio.append(contentsOf: chunk)
                case .finish:
                    break offlineLoop
                }
            }

            if !shared.isCancelled() && !allAudio.isEmpty {
                let cVocabStorage = customWords
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .map { strdup($0) }
                defer { for ptr in cVocabStorage { free(ptr) } }
                let cVocabPtrs: [UnsafePointer<CChar>?] = cVocabStorage.map { UnsafePointer($0) }

                var outPtr: UnsafeMutablePointer<CChar>?
                var runErr = [CChar](repeating: 0, count: 512)
                let st = allAudio.withUnsafeBufferPointer { pcmBuf -> Int32 in
                    if cVocabPtrs.isEmpty {
                        return wd_offline_run(engine, pcmBuf.baseAddress, Int32(pcmBuf.count), nil, 0, &outPtr, &runErr, Int32(runErr.count))
                    } else {
                        return cVocabPtrs.withUnsafeBufferPointer { vocabBuf in
                            wd_offline_run(engine, pcmBuf.baseAddress, Int32(pcmBuf.count), vocabBuf.baseAddress, Int32(vocabBuf.count), &outPtr, &runErr, Int32(runErr.count))
                        }
                    }
                }
                if st == 0, let outPtr {
                    finalRawText = String(cString: outPtr)
                    wd_string_free(outPtr)
                }
            }
        }

        // Unload model immediately after transcription finishes
        let wasCancelled = shared.clearEngineAndCheckCancelled()
        wd_engine_destroy(engine)

        if wasCancelled {
            return
        }

        Task { @MainActor [weak self] in
            await self?.finishWithTranscript(rawText: finalRawText)
        }
    }

    nonisolated private static func splitDisplayText(committed: String, full: String) -> (String, String) {
        if !committed.isEmpty, full.hasPrefix(committed) {
            return (committed, String(full.dropFirst(committed.count)))
        }
        if committed.isEmpty {
            return ("", full)
        }
        return (full, "")
    }

    private func finishWithTranscript(rawText: String) async {
        let samples = pendingRecordedSamples
        let currentKind = sessionKind
        pendingRecordedSamples = []

        let settings = settingsStore.settings
        var cleaned = TextCleanup.cleanFast(
            rawText,
            removeFillers: settings.removeFillerWords,
            customWords: settings.customWords
        )

        let durationMs = samples.count * 1000 / 16000
        let apiKey = secretsStore.apiKey(for: settings.aiProvider)
        let canSendToAI = AIPostProcessor.isProviderReady(settings: settings, secrets: secretsStore)

        if currentKind == .notetaker {
            guard !cleaned.isEmpty else {
                overlayController.hide()
                state = .idle
                return
            }

            if settings.notetakerUseAIFormatting && canSendToAI {
                overlayViewModel.isPolishingAI = true
            }
            let noteResult = await AIPostProcessor.formatMarkdownNote(
                transcript: cleaned,
                recordedAt: recordingStartDate,
                durationSeconds: max(1, durationMs / 1000),
                settings: settings,
                apiKey: apiKey
            )
            overlayViewModel.isPolishingAI = false
            if let aiErr = noteResult.aiError {
                secretsStore.lastRuntimeAIError = "\(settings.aiProvider.shortName): \(aiErr)"
            } else if settings.notetakerUseAIFormatting && canSendToAI {
                secretsStore.lastRuntimeAIError = nil
            }

            let savedNote = notetakerManager.saveNote(
                title: noteResult.title,
                markdown: noteResult.markdown,
                date: recordingStartDate
            )
            historyStore.saveEntry(
                samples: samples,
                durationMs: durationMs,
                rawText: rawText,
                finalText: noteResult.markdown,
                saveAudio: settings.saveRecordings,
                maxEntries: settings.keepLastFiveRecordings ? 5 : nil
            )

            state = .idle
            overlayViewModel.isFinalizing = false
            overlayViewModel.savedBadgeText = savedNote != nil ? "Saved \(savedNote!.filename)" : "Note saved"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                guard let self, self.state == .idle else { return }
                self.overlayViewModel.savedBadgeText = nil
                self.overlayController.hide()
            }
            return
        }

        var aiFailureMessage: String?
        if canSendToAI && !cleaned.isEmpty {
            overlayViewModel.isPolishingAI = true
            do {
                let polished = try await AIPostProcessor.polishText(cleaned, settings: settings, apiKey: apiKey)
                if !polished.isEmpty {
                    cleaned = polished
                }
                secretsStore.lastRuntimeAIError = nil
            } catch {
                aiFailureMessage = error.localizedDescription
                secretsStore.lastRuntimeAIError = "\(settings.aiProvider.shortName): \(error.localizedDescription)"
            }
            overlayViewModel.isPolishingAI = false
        }

        state = .idle
        overlayViewModel.isFinalizing = false

        guard !cleaned.isEmpty else {
            overlayController.hide()
            return
        }

        historyStore.saveEntry(
            samples: samples,
            durationMs: durationMs,
            rawText: rawText,
            finalText: cleaned,
            saveAudio: settings.saveRecordings,
            maxEntries: settings.keepLastFiveRecordings ? 5 : nil
        )

        PasteService.copyAndOptionallyPaste(cleaned, autoPaste: settings.autoPaste) { [weak self] outcome in
            guard let self else { return }
            if let aiFailureMessage {
                self.showTransientError("AI cleanup failed: \(aiFailureMessage)")
                return
            }
            if outcome == .copiedOnlyNoTextField {
                self.overlayViewModel.savedBadgeText = "Copied (no text field)"
                self.overlayController.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                    guard let self, self.state == .idle else { return }
                    self.overlayViewModel.savedBadgeText = nil
                    self.overlayController.hide()
                }
            } else {
                self.overlayController.hide()
            }
        }
    }
}
