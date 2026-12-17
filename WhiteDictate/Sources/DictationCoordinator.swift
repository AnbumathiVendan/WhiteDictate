import AppKit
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
        onDeleteNote: { [weak self] in self?.confirmDeleteReviewedNote() },
        onAcceptSuggestedWord: { [weak self] word in self?.acceptSuggestedCustomWord(word) },
        onDismissSuggestedWord: { [weak self] in self?.dismissSuggestedCustomWord() }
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
    private var activeFocusedTextContext: FocusedTextContext?
    private var activeTargetApp: NSRunningApplication?
    private var activeProfileCustomStyle: CustomStylePreset?
    private var activeSessionUsedLocalTranslate = false
    private var wordWatchTask: Task<Void, Never>?
    private var wordSuggestDismissTask: Task<Void, Never>?
    private var pendingRecordedSamples: [Float] = []
    private var pendingNoteDraft: PendingNoteDraft?
    private var recordingStartDate = Date()
    private var elapsedTimer: Timer?
    private var modelUnloadTimer: Timer?
    private var previewTask: Task<Void, Never>?
    private var isPreviewingOverlay = false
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

        activeTargetApp = NSWorkspace.shared.frontmostApplication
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
                let (formatted, _) = try await self.executeAIWithFailover(settings: settings) { provider, model, apiKey in
                    try await AIPostProcessor.transformSelectedText(
                        captured.text,
                        mode: mode,
                        settings: settings,
                        apiKey: apiKey,
                        providerOverride: provider,
                        modelOverride: model
                    )
                }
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

                    let transformDelivery: DictationDeliveryMode = captured.isEditable
                        ? (settings.deliveryMode == .copyOnly ? .pasteOnlyPreserveClipboard : settings.deliveryMode)
                        : .copyOnly
                    PasteService.copyAndOptionallyPaste(formatted, deliveryMode: transformDelivery) { [weak self] outcome in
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
        dismissPreviewIfNeeded()
        guard state == .idle else { return }

        let settings = settingsStore.settings
        guard ModelManager.isModelPathValidOrAppleSpeech(settings.modelPath) else {
            hotkeyManager.resetToIdle()
            showTransientError("Speech model not found. Select one in Models.")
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
        activeTargetApp = frontApp
        activeAppContextHint = ActiveAppContext.formattingHint(
            bundleIdentifier: frontApp?.bundleIdentifier,
            appName: frontApp?.localizedName
        )

        var effectiveKind = kind
        var matchedProfileStyle: CustomStylePreset?
        var profileHeader: String?
        if kind.isDictation,
           let profile = settings.matchingAppProfile(bundleID: frontApp?.bundleIdentifier, appName: frontApp?.localizedName) {
            switch profile.action {
            case .normalDictation:
                effectiveKind = .dictation
                profileHeader = "RAW • PROFILE"
            case .aiDictation:
                effectiveKind = .aiDictation
                profileHeader = "AI • PROFILE"
            case .customStyle:
                effectiveKind = .aiDictation
                let chosen = profile.customStyleID.flatMap { id in
                    settings.customStyles.first(where: { $0.id == id })
                } ?? settings.activeCustomStyle
                matchedProfileStyle = chosen
                profileHeader = chosen.map { $0.name.uppercased() } ?? "STYLE • PROFILE"
            }
        }
        activeProfileCustomStyle = matchedProfileStyle

        wordWatchTask?.cancel()
        wordWatchTask = nil
        wordSuggestDismissTask?.cancel()
        wordSuggestDismissTask = nil
        overlayViewModel.suggestedCustomWord = nil
        activeFocusedTextContext = effectiveKind.isDictation
            ? PasteService.captureFocusedTextContext()
            : nil

        lastError = nil
        pendingNoteDraft = nil
        sessionKind = effectiveKind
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
        overlayViewModel.sessionKind = effectiveKind
        overlayViewModel.customHeaderText = profileHeader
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
        let languageCode = settings.dictationLanguageCode
        let modelFilename = URL(fileURLWithPath: modelPath).lastPathComponent.lowercased()
        let isWhisperOrCustomGGUF = (modelPath != ModelManager.appleSpeechModelToken) && (
            modelFilename.contains("whisper") ||
            !DictationModelInfo.catalog.contains(where: { $0.filename.lowercased() == modelFilename })
        )
        let useLocalTranslate = (
            settings.translationTargetLanguageCode == "en" &&
            effectiveKind == .dictation &&
            settings.aiProvider == .off &&
            isWhisperOrCustomGGUF
        )
        activeSessionUsedLocalTranslate = useLocalTranslate
        inferenceQueue.async { [weak self] in
            self?.runInferenceSession(
                modelPath: modelPath,
                customWords: customWords,
                keepCached: keepCached,
                language: languageCode,
                translateToEnglish: useLocalTranslate,
                shared: shared
            )
        }
    }

    func stopDictation() {
        if isPreviewingOverlay {
            dismissPreviewIfNeeded()
            return
        }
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
        if isPreviewingOverlay {
            dismissPreviewIfNeeded()
            return
        }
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
        _ = settings
        historyStore.saveEntry(
            samples: draft.samples,
            durationMs: draft.durationMs,
            rawText: draft.rawText,
            finalText: editedMarkdown,
            saveAudio: settings.saveRecordings,
            sourceKind: .notetaker,
            noteFilename: savedNote.filename,
            maxEntries: nil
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

    func previewOverlayStyle() {
        guard state == .idle else { return }
        previewTask?.cancel()
        isPreviewingOverlay = true

        overlayController.setKeyWindowEnabled(false)
        overlayViewModel.sessionKind = .dictation
        overlayViewModel.customHeaderText = "PREVIEW"
        overlayViewModel.isLoadingModel = false
        overlayViewModel.isFinalizing = false
        overlayViewModel.isPolishingAI = false
        overlayViewModel.isNoteReviewing = false
        overlayViewModel.savedBadgeText = nil
        overlayViewModel.errorMessage = nil
        overlayViewModel.suggestedCustomWord = nil
        overlayViewModel.elapsedSeconds = 2
        overlayViewModel.committedText = "Testing your popup style — "
        overlayViewModel.tentativeText = "clean frosted glass & live text"
        overlayViewModel.waveformBars = [0.28, 0.55, 0.80, 0.42, 0.90, 0.65, 0.35, 0.72, 0.30]
        overlayController.show()

        previewTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let frames = 28
            for step in 0..<frames {
                try? await Task.sleep(nanoseconds: 125_000_000)
                if Task.isCancelled || !self.isPreviewingOverlay || self.state != .idle {
                    return
                }
                self.overlayViewModel.waveformBars = (0..<9).map { idx in
                    let wave = sin(Double(step) * 0.55 + Double(idx) * 0.85)
                    return CGFloat(0.22 + 0.68 * ((wave + 1.0) * 0.5))
                }
            }
            self.dismissPreviewIfNeeded()
        }
    }

    private func dismissPreviewIfNeeded() {
        previewTask?.cancel()
        previewTask = nil
        guard isPreviewingOverlay else { return }
        isPreviewingOverlay = false
        guard state == .idle else { return }
        overlayViewModel.customHeaderText = nil
        overlayViewModel.committedText = ""
        overlayViewModel.tentativeText = ""
        overlayController.hide()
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
    nonisolated private func runInferenceSession(modelPath: String, customWords: [String], keepCached: Bool, language: String, translateToEnglish: Bool, shared: StreamSharedState) {
        if modelPath == ModelManager.appleSpeechModelToken {
            runAppleSpeechSession(language: language, customWords: customWords, shared: shared)
            return
        }

        var errBuf = [CChar](repeating: 0, count: 512)
        guard let engine = wd_engine_create_cached(modelPath, 5600, 480, 320, keepCached, language, translateToEnglish, &errBuf, Int32(errBuf.count)) else {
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
                        return wd_offline_run(engine, pcmBuf.baseAddress, Int32(pcmBuf.count), nil, 0, language, translateToEnglish, &outPtr, &runErr, Int32(runErr.count))
                    } else {
                        return cVocabPtrs.withUnsafeBufferPointer { vocabBuf in
                            wd_offline_run(engine, pcmBuf.baseAddress, Int32(pcmBuf.count), vocabBuf.baseAddress, Int32(vocabBuf.count), language, translateToEnglish, &outPtr, &runErr, Int32(runErr.count))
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

    nonisolated private func runAppleSpeechSession(language: String, customWords: [String], shared: StreamSharedState) {
        var initError: String?
        let session = AppleSpeechTranscriber.createStreamingSession(
            languageCode: language,
            customWords: customWords,
            onReady: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.overlayViewModel.isLoadingModel = false
                }
            },
            onPartial: { [weak self] committed, tentative in
                Task { @MainActor [weak self] in
                    guard let self, !shared.isCancelled() else { return }
                    self.overlayViewModel.committedText = committed
                    self.overlayViewModel.tentativeText = tentative
                }
            },
            onError: { err in
                initError = err
            }
        )

        guard let session else {
            let errMsg = initError ?? "Failed to start Apple Built-in Speech."
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !shared.isCancelled() {
                    self.audioRecorder.stopAndDiscard()
                    self.mediaPauser.restoreIfSilenced()
                    self.hotkeyManager.resetToIdle()
                    self.state = .idle
                    self.showTransientError(errMsg)
                }
            }
            return
        }

        var cancelled = false
        appleLoop: while true {
            switch shared.pollNextChunk(minSamples: 2048) {
            case .cancelled:
                cancelled = true
                break appleLoop
            case .finish:
                break appleLoop
            case .wait:
                Thread.sleep(forTimeInterval: 0.03)
            case .feed(let chunk):
                AppleSpeechTranscriber.appendPCM(chunk, to: session.request)
            }
        }

        let result = session.finishAndWait(cancelled)
        let wasCancelled = cancelled || shared.isCancelled()
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isModelCachedInMemory = false
            if !wasCancelled {
                if let err = result.error, result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.state = .idle
                    self.showTransientError(err)
                } else {
                    await self.finishWithTranscript(rawText: result.text)
                }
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

    private enum AIFailoverDecision {
        case useFallback(startIndex: Int)
        case cancel
    }

    private static func isRateLimitError(_ error: Error) -> Bool {
        if case let AIPostProcessorError.httpError(code, _) = error, code == 429 {
            return true
        }
        let msg = error.localizedDescription.lowercased()
        return msg.contains("429") || msg.contains("rate limit") || msg.contains("quota") || msg.contains("resource_exhausted")
    }

    private func executeAIWithFailover<T>(
        settings: AppSettings,
        perform: (_ provider: AIProviderKind, _ model: String, _ apiKey: String) async throws -> T
    ) async throws -> (result: T, fallbackNotice: String?) {
        let primaryProvider = settings.aiProvider
        let primaryModel = settings.selectedModel(for: primaryProvider)
        let primaryKeyIndex = primaryProvider.requiresAPIKey ? secretsStore.bestAvailableKeyIndex(for: primaryProvider) : nil
        let primaryKey: String = {
            guard let idx = primaryKeyIndex else { return "" }
            let list = secretsStore.apiKeys(for: primaryProvider)
            return list.indices.contains(idx) ? list[idx] : secretsStore.apiKey(for: primaryProvider)
        }()

        do {
            let value = try await perform(primaryProvider, primaryModel, primaryKey)
            return (value, nil)
        } catch {
            let primaryError = error
            if let idx = primaryKeyIndex, Self.isRateLimitError(primaryError) {
                secretsStore.markRateLimited(provider: primaryProvider, index: idx)
            }
            let failedLabel: String = {
                if let idx = primaryKeyIndex {
                    return "\(primaryProvider.shortName) (Key #\(idx + 1))"
                }
                return primaryProvider.displayName
            }()
            secretsStore.lastRuntimeAIError = "\(failedLabel): \(primaryError.localizedDescription)"

            let candidates = AIPostProcessor.fallbackCandidates(
                fromPrimary: primaryProvider,
                primaryKeyIndex: primaryKeyIndex,
                settings: settings,
                secrets: secretsStore
            )
            guard !candidates.isEmpty else {
                throw primaryError
            }

            let startIndex: Int
            if settings.autoFailoverAIWithoutAsking {
                startIndex = 0
            } else {
                switch await promptAIFailoverChoice(
                    failedLabel: failedLabel,
                    errorMessage: primaryError.localizedDescription,
                    candidates: candidates
                ) {
                case .useFallback(let idx):
                    startIndex = idx
                case .cancel:
                    throw primaryError
                }
            }

            var lastErr: Error = primaryError
            for candidate in candidates[startIndex...] {
                do {
                    let val = try await perform(candidate.provider, candidate.model, candidate.apiKey)
                    if candidate.provider == primaryProvider, let idx = candidate.keyIndex {
                        secretsStore.setActiveKeyIndex(idx, for: primaryProvider)
                    } else if candidate.provider != primaryProvider {
                        if let idx = candidate.keyIndex {
                            secretsStore.setActiveKeyIndex(idx, for: candidate.provider)
                        }
                        settingsStore.settings.aiProvider = candidate.provider
                        settingsStore.settings.appleIntelligenceCleanup = (candidate.provider == .appleIntelligence)
                    }
                    secretsStore.lastRuntimeAIError = nil
                    return (val, candidate.displayLabel)
                } catch {
                    if let idx = candidate.keyIndex, Self.isRateLimitError(error) {
                        secretsStore.markRateLimited(provider: candidate.provider, index: idx)
                    }
                    lastErr = error
                    secretsStore.lastRuntimeAIError = "\(candidate.displayLabel): \(error.localizedDescription)"
                }
            }
            throw lastErr
        }
    }

    private func promptAIFailoverChoice(
        failedLabel: String,
        errorMessage: String,
        candidates: [AIFallbackCandidate]
    ) async -> AIFailoverDecision {
        let next = candidates[0]
        let appleIdx = candidates.firstIndex(where: { $0.provider == .appleIntelligence })

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\(failedLabel) is not responding"
        let chainHint = candidates.count > 1
            ? "\n\nFallback chain: " + candidates.prefix(3).map(\.displayLabel).joined(separator: " → ") + (candidates.count > 3 ? " → …" : "")
            : ""
        alert.informativeText = "\(errorMessage)\n\nMove to \(next.displayLabel)?\(chainHint)"
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Always auto-switch next time without asking"

        alert.addButton(withTitle: "Switch to \(next.displayLabel)")
        if let appleIdx, appleIdx > 0 {
            alert.addButton(withTitle: "Use Apple Intelligence")
        }
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        let alwaysAutoSwitch = (alert.suppressionButton?.state == .on)

        if let targetApp = activeTargetApp,
           targetApp.bundleIdentifier != Bundle.main.bundleIdentifier {
            targetApp.activate(options: [])
            try? await Task.sleep(nanoseconds: 120_000_000)
        }

        if response == .alertFirstButtonReturn {
            if alwaysAutoSwitch {
                settingsStore.settings.autoFailoverAIWithoutAsking = true
            }
            return .useFallback(startIndex: 0)
        }
        if let appleIdx, appleIdx > 0, response == .alertSecondButtonReturn {
            if alwaysAutoSwitch {
                settingsStore.settings.autoFailoverAIWithoutAsking = true
            }
            return .useFallback(startIndex: appleIdx)
        }
        return .cancel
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
        let capturedTextContext = activeFocusedTextContext
        activeFocusedTextContext = nil

        if currentKind == .notetaker {
            guard !cleaned.isEmpty else {
                overlayController.hide()
                state = .idle
                return
            }

            if settings.notetakerUseAIFormatting && canSendToAI {
                overlayViewModel.isPolishingAI = true
            }
            let noteResult: (title: String, markdown: String, aiError: String?)
            if settings.notetakerUseAIFormatting && canSendToAI {
                do {
                    let (res, _) = try await executeAIWithFailover(settings: settings) { provider, model, key in
                        try await AIPostProcessor.formatMarkdownNote(
                            transcript: cleaned,
                            recordedAt: recordingStartDate,
                            durationSeconds: max(1, durationMs / 1000),
                            settings: settings,
                            apiKey: key,
                            providerOverride: provider,
                            modelOverride: model,
                            throwOnError: true
                        )
                    }
                    noteResult = res
                } catch {
                    let fallback = (try? await AIPostProcessor.formatMarkdownNote(
                        transcript: cleaned,
                        recordedAt: recordingStartDate,
                        durationSeconds: max(1, durationMs / 1000),
                        settings: settings,
                        apiKey: "",
                        providerOverride: .off,
                        throwOnError: false
                    )) ?? ("Voice Note", "## Transcript\n\n\(cleaned)\n", error.localizedDescription)
                    noteResult = (fallback.title, fallback.markdown, error.localizedDescription)
                }
            } else {
                noteResult = (try? await AIPostProcessor.formatMarkdownNote(
                    transcript: cleaned,
                    recordedAt: recordingStartDate,
                    durationSeconds: max(1, durationMs / 1000),
                    settings: settings,
                    apiKey: apiKey
                )) ?? ("Voice Note", "## Transcript\n\n\(cleaned)\n", nil)
            }
            overlayViewModel.isPolishingAI = false
            if let aiErr = noteResult.aiError {
                secretsStore.lastRuntimeAIError = "\(settingsStore.settings.aiProvider.shortName): \(aiErr)"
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
        let profileStyle = activeProfileCustomStyle
        activeProfileCustomStyle = nil
        let usedLocalTranslate = activeSessionUsedLocalTranslate
        activeSessionUsedLocalTranslate = false
        let translationTarget = settings.translationTargetLanguageCode

        if currentKind == .aiDictation && !cleaned.isEmpty {
            if canSendToAI {
                overlayViewModel.isPolishingAI = true
                do {
                    let (polished, fallbackNotice) = try await executeAIWithFailover(settings: settings) { provider, model, key in
                        if let style = profileStyle {
                            let styled = try await AIPostProcessor.transformSelectedText(
                                cleaned,
                                mode: .custom(name: style.name, prompt: style.prompt),
                                settings: settings,
                                apiKey: key,
                                providerOverride: provider,
                                modelOverride: model
                            )
                            if translationTarget != "same" {
                                return try await AIPostProcessor.translateOnly(
                                    styled,
                                    targetLanguageCode: translationTarget,
                                    settings: settings,
                                    apiKey: key,
                                    providerOverride: provider,
                                    modelOverride: model
                                )
                            }
                            return styled
                        }
                        return try await AIPostProcessor.polishText(
                            cleaned,
                            settings: settings,
                            apiKey: key,
                            providerOverride: provider,
                            modelOverride: model,
                            appContextHint: contextHint,
                            precedingContext: settings.aiUseParagraphContext ? capturedTextContext?.beforeCursor : nil
                        )
                    }
                    if !polished.isEmpty {
                        cleaned = polished
                    }
                    if let fallbackNotice {
                        aiUnavailableNotice = "Switched to \(fallbackNotice)"
                    }
                    secretsStore.lastRuntimeAIError = nil
                } catch {
                    aiFailureMessage = error.localizedDescription
                    secretsStore.lastRuntimeAIError = "\(settingsStore.settings.aiProvider.shortName): \(error.localizedDescription)"
                }
                overlayViewModel.isPolishingAI = false
            } else {
                aiUnavailableNotice = settings.aiProvider == .off
                    ? "AI is Off — pasted fast cleanup"
                    : "AI needs setup — pasted fast cleanup"
            }
        } else if currentKind == .dictation && !cleaned.isEmpty && translationTarget != "same" && !usedLocalTranslate {
            if canSendToAI {
                overlayViewModel.isPolishingAI = true
                do {
                    let (translated, fallbackNotice) = try await executeAIWithFailover(settings: settings) { provider, model, key in
                        try await AIPostProcessor.translateOnly(
                            cleaned,
                            targetLanguageCode: translationTarget,
                            settings: settings,
                            apiKey: key,
                            providerOverride: provider,
                            modelOverride: model
                        )
                    }
                    if !translated.isEmpty {
                        cleaned = translated
                    }
                    if let fallbackNotice {
                        aiUnavailableNotice = "Switched to \(fallbackNotice)"
                    }
                } catch {
                    aiFailureMessage = error.localizedDescription
                }
                overlayViewModel.isPolishingAI = false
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
            sourceKind: .dictation,
            maxEntries: nil
        )

        PasteService.copyAndOptionallyPaste(cleaned, deliveryMode: settings.deliveryMode) { [weak self] outcome in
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
            if outcome == .copiedOnlySettingOff && settings.deliveryMode == .copyOnly {
                self.overlayViewModel.savedBadgeText = "Copied to clipboard"
                self.overlayController.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                    guard let self, self.state == .idle else { return }
                    self.overlayViewModel.savedBadgeText = nil
                    self.overlayController.hide()
                }
            } else if outcome == .copiedOnlyNoTextField {
                self.overlayViewModel.savedBadgeText = "Copied (no text field)"
                self.overlayController.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                    guard let self, self.state == .idle else { return }
                    self.overlayViewModel.savedBadgeText = nil
                    self.overlayController.hide()
                }
            } else {
                self.overlayController.hide()
                if outcome == .pasted,
                   self.settingsStore.settings.autoSuggestCustomWordsOnEdit,
                   let watchedElement = capturedTextContext?.element {
                    self.startPostPasteCorrectionWatcher(for: watchedElement)
                }
            }
        }
    }

    func pasteLastTranscript() {
        guard state == .idle else { return }
        guard let lastText = historyStore.entries.first?.finalText.trimmingCharacters(in: .whitespacesAndNewlines),
              !lastText.isEmpty else {
            showTransientError("No transcript recorded yet.")
            return
        }

        let mode: DictationDeliveryMode = settingsStore.settings.deliveryMode == .copyOnly
            ? .pasteOnlyPreserveClipboard
            : settingsStore.settings.deliveryMode
        PasteService.copyAndOptionallyPaste(lastText, deliveryMode: mode) { [weak self] outcome in
            guard let self else { return }
            if outcome == .copiedOnlyNoTextField {
                self.overlayViewModel.savedBadgeText = "Copied last transcript"
                self.overlayController.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                    guard let self, self.state == .idle else { return }
                    self.overlayViewModel.savedBadgeText = nil
                    self.overlayController.hide()
                }
            }
        }
    }

    private func startPostPasteCorrectionWatcher(for element: AXUIElement) {
        wordWatchTask?.cancel()
        wordWatchTask = Task { [weak self] in
            // Let Cmd+V settle in target app first, then read post-paste baseline text
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, let self, self.state == .idle else { return }
            guard let baseline = PasteService.readTextValue(from: element), !baseline.isEmpty else { return }

            let checkpoints: [UInt64] = [2_200_000_000, 2_500_000_000, 2_800_000_000]
            for waitNs in checkpoints {
                try? await Task.sleep(nanoseconds: waitNs)
                guard !Task.isCancelled, self.state == .idle else { return }
                guard let current = PasteService.readTextValue(from: element) else { return }
                if let candidate = PasteService.extractCustomWordCandidate(
                    baseline: baseline,
                    current: current,
                    existingWords: self.settingsStore.settings.customWords
                ) {
                    self.presentSuggestedCustomWord(candidate)
                    return
                }
            }
        }
    }

    private func presentSuggestedCustomWord(_ word: String) {
        wordSuggestDismissTask?.cancel()
        overlayViewModel.savedBadgeText = nil
        overlayViewModel.errorMessage = nil
        overlayViewModel.suggestedCustomWord = word
        overlayController.show()

        wordSuggestDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_500_000_000)
            guard !Task.isCancelled, let self, self.state == .idle else { return }
            if self.overlayViewModel.suggestedCustomWord == word {
                self.overlayViewModel.suggestedCustomWord = nil
                self.overlayController.hide()
            }
        }
    }

    private func acceptSuggestedCustomWord(_ word: String) {
        wordSuggestDismissTask?.cancel()
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty,
           !settingsStore.settings.customWords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            settingsStore.settings.customWords.append(trimmed)
        }
        overlayViewModel.suggestedCustomWord = nil
        overlayViewModel.savedBadgeText = "Added \"\(trimmed)\" to Dictionary"
        overlayController.show()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self, self.state == .idle else { return }
            self.overlayViewModel.savedBadgeText = nil
            self.overlayController.hide()
        }
    }

    private func dismissSuggestedCustomWord() {
        wordSuggestDismissTask?.cancel()
        overlayViewModel.suggestedCustomWord = nil
        if state == .idle {
            overlayController.hide()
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
