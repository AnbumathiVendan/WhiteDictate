import Combine
import Foundation
import SwiftUI

enum DictationState: Equatable {
    case idle
    case recording
    case finalizing
    case noteReview
    case transformingText
}

enum RecordingSessionKind: Equatable {
    case dictation
    case aiDictation
    case notetaker

    var isDictation: Bool {
        self == .dictation || self == .aiDictation
    }
}

private struct PendingNoteDraft {
    let title: String
    let rawText: String
    let samples: [Float]
    let durationMs: Int
    let recordedAt: Date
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
    @Published private(set) var isModelCachedInMemory: Bool = false

    let overlayViewModel = OverlayViewModel()
    private lazy var overlayController = OverlayPanelController(
        viewModel: overlayViewModel,
        settingsStore: settingsStore,
        onCancel: { [weak self] in self?.cancelDictation() },
        onStop: { [weak self] in self?.stopDictation() },
        onSaveNote: { [weak self] in self?.saveReviewedNote() },
        onDeleteNote: { [weak self] in self?.confirmDeleteReviewedNote() }
    )

    private let settingsStore: SettingsStore
    private let historyStore: HistoryStore
    private let hotkeyManager: HotkeyManager
    private let secretsStore: AISecretsStore
    private let notetakerManager: NotetakerManager
    private let audioRecorder = AudioRecorder()

    private let inferenceQueue = DispatchQueue(label: "com.anbu.whitedictate.inference", qos: .userInitiated)
    private let streamState = StreamSharedState()
    private let mediaPauser = MediaPlaybackPauser()
    private var activeAppContextHint: String?
    private var pendingRecordedSamples: [Float] = []
    private var pendingNoteDraft: PendingNoteDraft?
    private var recordingStartDate = Date()
    private var elapsedTimer: Timer?
    private var modelUnloadTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var lastObservedModelPath: String
    private var lastObservedKeepAlive: ModelKeepAlivePolicy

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
        self.lastObservedModelPath = settingsStore.settings.modelPath
        self.lastObservedKeepAlive = settingsStore.settings.modelKeepAlivePolicy

        settingsStore.$settings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updated in
                guard let self else { return }
                if updated.modelPath != self.lastObservedModelPath {
                    self.lastObservedModelPath = updated.modelPath
                    self.unloadCachedModelNow()
                }
                if updated.modelKeepAlivePolicy != self.lastObservedKeepAlive {
                    self.lastObservedKeepAlive = updated.modelKeepAlivePolicy
                    if updated.modelKeepAlivePolicy == .immediately {
                        self.unloadCachedModelNow()
                    } else if self.state == .idle && self.isModelCachedInMemory {
                        self.scheduleModelUnloadIfNeeded()
                    }
                }
            }
            .store(in: &cancellables)
    }

    func toggleOrStartManual() {
        switch state {
        case .idle:
            startDictation()
        case .recording:
            stopDictation()
        case .finalizing, .noteReview, .transformingText:
            break
        }
    }

    func toggleOrStartAIDictation() {
        switch state {
        case .idle:
            startAIDictation()
        case .recording:
            stopDictation()
        case .finalizing, .noteReview, .transformingText:
            break
        }
    }

    func toggleOrStartNotetaker() {
        switch state {
        case .idle:
            startNotetaker()
        case .recording:
            stopDictation()
        case .finalizing, .noteReview, .transformingText:
            break
        }
    }

    func performTextTransform(_ kind: ShortcutCaptureTarget) {
        guard state == .idle else { return }
        let settings = settingsStore.settings

        guard AIPostProcessor.isProviderReady(settings: settings, secrets: secretsStore) else {
            showTransientError(settings.aiProvider == .off
                ? "Configure an AI provider in the AI tab first."
                : "Finish setting up \(settings.aiProvider.displayName) in the AI tab.")
            return
        }

        let mode: AITextTransformMode
        switch kind {
        case .transformClean:
            mode = .cleanGrammar
        case .transformPrompt:
            mode = .promptEngineering
        case .transformCustom:
            guard let style = settings.activeCustomStyle else {
                showTransientError("Create or activate a style in Custom Styles first.")
                return
            }
            mode = .custom(name: style.name, prompt: style.prompt)
        default:
            return
        }

        state = .transformingText
        lastError = nil
        overlayController.setKeyWindowEnabled(false)
        overlayViewModel.sessionKind = .aiDictation
        overlayViewModel.customHeaderText = mode.dockHeader
        overlayViewModel.isLoadingModel = false
        overlayViewModel.isFinalizing = false
        overlayViewModel.isPolishingAI = true
        overlayViewModel.isNoteReviewing = false
        overlayViewModel.savedBadgeText = nil
        overlayViewModel.committedText = ""
        overlayViewModel.tentativeText = ""
        overlayViewModel.errorMessage = nil

        let apiKey = secretsStore.apiKey(for: settings.aiProvider)

        Task { [weak self] in
            guard let self else { return }
            guard let captured = await PasteService.captureSelectedText() else {
                await MainActor.run {
                    guard self.state == .transformingText else { return }
                    self.overlayViewModel.isPolishingAI = false
                    self.overlayViewModel.customHeaderText = nil
                    self.state = .idle
                    self.showTransientError("Highlight or select text first.")
                }
                return
            }

            await MainActor.run {
                guard self.state == .transformingText else { return }
                self.overlayController.show()
            }

            do {
                let formatted = try await AIPostProcessor.transformSelectedText(
                    captured.text,
                    mode: mode,
                    settings: settings,
                    apiKey: apiKey
                )
                await MainActor.run {
                    guard self.state == .transformingText else { return }
                    self.overlayViewModel.isPolishingAI = false
                    self.overlayViewModel.customHeaderText = nil
                    self.secretsStore.lastRuntimeAIError = nil
                    self.state = .idle

                    guard !formatted.isEmpty else {
                        self.overlayController.hide()
                        return
                    }

                    PasteService.copyAndOptionallyPaste(formatted, autoPaste: captured.isEditable) { [weak self] outcome in
                        guard let self else { return }
                        if outcome == .copiedOnlyNoTextField || !captured.isEditable {
                            self.overlayViewModel.savedBadgeText = "Copied formatted text"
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
            } catch {
                await MainActor.run {
                    guard self.state == .transformingText else { return }
                    self.overlayViewModel.isPolishingAI = false
                    self.overlayViewModel.customHeaderText = nil
                    self.state = .idle
                    let msg = error.localizedDescription
                    self.secretsStore.lastRuntimeAIError = "\(settings.aiProvider.shortName): \(msg)"
                    self.showTransientError("AI format failed: \(msg)")
                }
            }
        }
    }

    func startDictation() {
        startSession(kind: .dictation)
    }

    func startAIDictation() {
        startSession(kind: .aiDictation)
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

        let frontApp = NSWorkspace.shared.frontmostApplication
        activeAppContextHint = ActiveAppContext.formattingHint(
            bundleIdentifier: frontApp?.bundleIdentifier,
            appName: frontApp?.localizedName
        )

        lastError = nil
        pendingNoteDraft = nil
        sessionKind = kind
        state = .recording
        recordingStartDate = Date()
        streamState.reset()
        cancelModelUnloadTimer()

        let soundCueEnabled = settings.playRecordingSounds && (MediaPlaybackPauser.appleScriptIsMuted() != true)
        if soundCueEnabled {
            SoundCuePlayer.playStart()
        }
        if settings.autoPauseMediaWhileDictating {
            if soundCueEnabled {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [weak self] in
                    guard let self, self.state == .recording else { return }
                    self.mediaPauser.silenceIfNeeded(enabled: true)
                }
            } else {
                mediaPauser.silenceIfNeeded(enabled: true)
            }
        }

        overlayController.setKeyWindowEnabled(false)
        overlayViewModel.sessionKind = kind
        overlayViewModel.customHeaderText = nil
        overlayViewModel.isLoadingModel = true
        overlayViewModel.isFinalizing = false
        overlayViewModel.isPolishingAI = false
        overlayViewModel.isNoteReviewing = false
        overlayViewModel.noteReviewContent = ""
        overlayViewModel.noteReviewError = nil
        overlayViewModel.showDeleteConfirmation = false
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
            mediaPauser.restoreIfSilenced()
            hotkeyManager.resetToIdle()
            state = .idle
            showTransientError(error.localizedDescription)
            return
        }

        let modelPath = settings.modelPath
        let customWords = settings.customWords
        let keepCached = (settings.modelKeepAlivePolicy != .immediately)
        inferenceQueue.async { [weak self] in
            self?.runInferenceSession(modelPath: modelPath, customWords: customWords, keepCached: keepCached, shared: shared)
        }
    }

    func stopDictation() {
        guard state == .recording else { return }
        stopElapsedTimer()
        state = .finalizing
        hotkeyManager.resetToIdle()
        mediaPauser.restoreIfSilenced()
        if settingsStore.settings.playRecordingSounds && (MediaPlaybackPauser.appleScriptIsMuted() != true) {
            SoundCuePlayer.playStop()
        }

        let recordedSamples = audioRecorder.stopAndCollect()
        overlayViewModel.isFinalizing = true
        pendingRecordedSamples = recordedSamples
        streamState.requestStop()
    }

    func cancelDictation() {
        if state == .transformingText {
            overlayViewModel.isPolishingAI = false
            overlayViewModel.customHeaderText = nil
            overlayController.hide()
            state = .idle
            return
        }
        if state == .noteReview {
            overlayViewModel.showDeleteConfirmation = true
            return
        }
        guard state != .idle else { return }
        stopElapsedTimer()
        hotkeyManager.resetToIdle()
        mediaPauser.restoreIfSilenced()
        if settingsStore.settings.playRecordingSounds && (MediaPlaybackPauser.appleScriptIsMuted() != true) {
            SoundCuePlayer.playStop()
        }
        audioRecorder.stopAndDiscard()
        streamState.requestCancel()

        pendingRecordedSamples = []
        pendingNoteDraft = nil
        overlayViewModel.isPolishingAI = false
        overlayViewModel.isNoteReviewing = false
        overlayController.hide()
        state = .idle
    }

    func saveReviewedNote() {
        guard state == .noteReview, let draft = pendingNoteDraft else { return }
        let editedMarkdown = overlayViewModel.noteReviewContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !editedMarkdown.isEmpty else {
            overlayViewModel.noteReviewError = "Note cannot be empty. Type some text or delete it."
            return
        }

        // Ensure configured notes directory is valid (prompt user if removed/unwritable)
        guard let _ = notetakerManager.ensureFolderSelected(forcePrompt: !notetakerManager.hasConfiguredFolder) else {
            overlayViewModel.noteReviewError = "Choose a valid folder to save your .md note."
            return
        }

        let resolvedTitle = Self.extractMarkdownTitle(from: editedMarkdown) ?? draft.title
        guard let savedNote = notetakerManager.saveNote(
            title: resolvedTitle,
            markdown: editedMarkdown,
            date: draft.recordedAt
        ) else {
            overlayViewModel.noteReviewError = "Could not save note file. Check folder permissions."
            return
        }

        let settings = settingsStore.settings
        historyStore.saveEntry(
            samples: draft.samples,
            durationMs: draft.durationMs,
            rawText: draft.rawText,
            finalText: editedMarkdown,
            saveAudio: settings.saveRecordings,
            maxEntries: settings.keepLastFiveRecordings ? 5 : nil
        )

        pendingNoteDraft = nil
        overlayViewModel.isNoteReviewing = false
        overlayViewModel.showDeleteConfirmation = false
        overlayViewModel.noteReviewError = nil
        overlayController.setKeyWindowEnabled(false)
        state = .idle
        overlayViewModel.savedBadgeText = "Saved \(savedNote.filename)"

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self, self.state == .idle else { return }
            self.overlayViewModel.savedBadgeText = nil
            self.overlayController.hide()
        }
    }

    func confirmDeleteReviewedNote() {
        guard state == .noteReview else { return }
        pendingNoteDraft = nil
        overlayViewModel.isNoteReviewing = false
        overlayViewModel.showDeleteConfirmation = false
        overlayViewModel.noteReviewContent = ""
        overlayViewModel.noteReviewError = nil
        overlayController.setKeyWindowEnabled(false)
        hotkeyManager.resetToIdle()
        state = .idle
        overlayController.hide()
    }

    private static func extractMarkdownTitle(from markdown: String) -> String? {
        for rawLine in markdown.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("#") {
                let title = trimmed.drop(while: { $0 == "#" || $0 == " " }).trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty { return title }
            }
            if !trimmed.isEmpty {
                return String(trimmed.prefix(48))
            }
        }
        return nil
    }

    func restoreAudioIfNeeded() {
        mediaPauser.restoreIfSilenced()
    }

    func unloadCachedModelNow() {
        cancelModelUnloadTimer()
        wd_unload_cached_model()
        isModelCachedInMemory = wd_is_cached_model_loaded()
    }

    private func cancelModelUnloadTimer() {
        modelUnloadTimer?.invalidate()
        modelUnloadTimer = nil
    }

    private func scheduleModelUnloadIfNeeded() {
        cancelModelUnloadTimer()
        guard let timeout = settingsStore.settings.modelKeepAlivePolicy.timeoutSeconds else {
            // Keep always loaded ("Never")
            isModelCachedInMemory = wd_is_cached_model_loaded()
            return
        }
        if timeout <= 0 {
            unloadCachedModelNow()
            return
        }
        modelUnloadTimer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.state == .idle else { return }
                self.unloadCachedModelNow()
            }
        }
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
    nonisolated private func runInferenceSession(modelPath: String, customWords: [String], keepCached: Bool, shared: StreamSharedState) {
        var errBuf = [CChar](repeating: 0, count: 512)
        // L=5600ms, C=480ms, R=320ms gives snappy ~0.8s live streaming on Parakeet Unified
        guard let engine = wd_engine_create_cached(modelPath, 5600, 480, 320, keepCached, &errBuf, Int32(errBuf.count)) else {
            let loaded = wd_is_cached_model_loaded()
            let errMsg = String(cString: errBuf)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isModelCachedInMemory = loaded
                if !shared.isCancelled() {
                    self.audioRecorder.stopAndDiscard()
                    self.mediaPauser.restoreIfSilenced()
                    self.hotkeyManager.resetToIdle()
                    self.state = .idle
                    self.showTransientError(errMsg.isEmpty ? "Failed to load model" : errMsg)
                }
            }
            return
        }

        Task { @MainActor [weak self] in
            self?.isModelCachedInMemory = wd_is_cached_model_loaded()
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

        // Destroy per-session context; keep cached model weights if policy > immediately
        let wasCancelled = shared.clearEngineAndCheckCancelled()
        wd_engine_destroy(engine)
        let stillLoaded = wd_is_cached_model_loaded()

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isModelCachedInMemory = stillLoaded
            self.scheduleModelUnloadIfNeeded()
            if !wasCancelled {
                await self.finishWithTranscript(rawText: finalRawText)
            }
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
        cleaned = TextCleanup.applyVoiceSnippets(cleaned, snippets: settings.voiceSnippets)

        let durationMs = samples.count * 1000 / 16000
        let apiKey = secretsStore.apiKey(for: settings.aiProvider)
        let canSendToAI = AIPostProcessor.isProviderReady(settings: settings, secrets: secretsStore)
        let contextHint = activeAppContextHint
        activeAppContextHint = nil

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

            // Hold note in editable popup preview so the user can review, edit, save, or discard with confirmation
            pendingNoteDraft = PendingNoteDraft(
                title: noteResult.title,
                rawText: rawText,
                samples: samples,
                durationMs: durationMs,
                recordedAt: recordingStartDate
            )
            overlayViewModel.isFinalizing = false
            overlayViewModel.noteReviewContent = noteResult.markdown
            overlayViewModel.noteReviewError = noteResult.aiError.map { "AI formatting fallback used (\($0)). Edit freely before saving." }
            overlayViewModel.showDeleteConfirmation = false
            overlayViewModel.isNoteReviewing = true
            state = .noteReview
            overlayController.show()
            overlayController.setKeyWindowEnabled(true)
            return
        }

        var aiFailureMessage: String?
        var aiUnavailableNotice: String?
        if currentKind == .aiDictation && !cleaned.isEmpty {
            if canSendToAI {
                overlayViewModel.isPolishingAI = true
                do {
                    let polished = try await AIPostProcessor.polishText(
                        cleaned,
                        settings: settings,
                        apiKey: apiKey,
                        appContextHint: contextHint
                    )
                    if !polished.isEmpty {
                        cleaned = polished
                    }
                    secretsStore.lastRuntimeAIError = nil
                } catch {
                    aiFailureMessage = error.localizedDescription
                    secretsStore.lastRuntimeAIError = "\(settings.aiProvider.shortName): \(error.localizedDescription)"
                }
                overlayViewModel.isPolishingAI = false
            } else {
                aiUnavailableNotice = settings.aiProvider == .off
                    ? "AI is Off — pasted fast cleanup"
                    : "AI needs setup — pasted fast cleanup"
            }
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
            if let aiUnavailableNotice {
                self.overlayViewModel.savedBadgeText = outcome == .copiedOnlyNoTextField ? "Copied • \(aiUnavailableNotice)" : aiUnavailableNotice
                self.overlayController.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    guard let self, self.state == .idle else { return }
                    self.overlayViewModel.savedBadgeText = nil
                    self.overlayController.hide()
                }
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

private enum SoundCuePlayer {
    @MainActor
    static func playStart() {
        playSystemSound(named: "Tink", volume: 0.24)
    }

    @MainActor
    static func playStop() {
        playSystemSound(named: "Pop", volume: 0.22)
    }

    @MainActor
    private static func playSystemSound(named name: String, volume: Float) {
        if let sound = NSSound(named: NSSound.Name(name)) {
            sound.volume = volume
            sound.play()
        }
    }
}
