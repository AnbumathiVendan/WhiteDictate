import AppKit
import AVFoundation
import Carbon.HIToolbox
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppWindowNavigation: ObservableObject {
    struct NavLocation: Equatable {
        var tab: Int
        var folderID: UUID?
        var readerDocumentID: UUID?
    }

    @Published var showWelcome: Bool
    @Published var selectedTab: Int
    @Published private(set) var historyStack: [NavLocation] = []
    @Published private(set) var historyIndex: Int = -1
    var isNavigatingHistory: Bool = false

    let welcomeState = WelcomeLocalState()
    let settingsLocalState = SettingsWindowLocalState()

    init(showWelcome: Bool, selectedTab: Int = 8) {
        self.showWelcome = showWelcome
        self.selectedTab = selectedTab
        if !showWelcome {
            self.historyStack = [NavLocation(tab: selectedTab, folderID: nil, readerDocumentID: nil)]
            self.historyIndex = 0
        }
    }

    var canGoBack: Bool {
        historyIndex > 0 && historyIndex < historyStack.count
    }

    var canGoForward: Bool {
        historyIndex >= 0 && historyIndex < historyStack.count - 1
    }

    func seedHistoryIfNeeded() {
        guard historyStack.isEmpty else { return }
        let current = NavLocation(
            tab: selectedTab,
            folderID: settingsLocalState.activeFolder?.id,
            readerDocumentID: settingsLocalState.activeReaderDocument?.id
        )
        historyStack = [current]
        historyIndex = 0
    }

    func recordLocation(_ location: NavLocation) {
        guard !isNavigatingHistory else { return }
        if historyStack.isEmpty || historyIndex < 0 {
            historyStack = [location]
            historyIndex = 0
            return
        }
        if historyStack[historyIndex] == location {
            return
        }
        if historyIndex < historyStack.count - 1 {
            historyStack = Array(historyStack.prefix(historyIndex + 1))
        }
        historyStack.append(location)
        if historyStack.count > 60 {
            let trim = historyStack.count - 60
            historyStack.removeFirst(trim)
        }
        historyIndex = historyStack.count - 1
    }

    func stepBack(documentStore: TranscriptDocumentStore) {
        guard canGoBack else { return }
        let targetIndex = historyIndex - 1
        applyHistory(at: targetIndex, documentStore: documentStore)
    }

    func stepForward(documentStore: TranscriptDocumentStore) {
        guard canGoForward else { return }
        let targetIndex = historyIndex + 1
        applyHistory(at: targetIndex, documentStore: documentStore)
    }

    private func applyHistory(at index: Int, documentStore: TranscriptDocumentStore) {
        guard index >= 0 && index < historyStack.count else { return }
        let loc = historyStack[index]
        historyIndex = index
        isNavigatingHistory = true
        hotkeyResetIfNeeded()
        selectedTab = loc.tab
        settingsLocalState.activeFolder = loc.folderID.flatMap { fid in documentStore.folders.first(where: { $0.id == fid }) }
        settingsLocalState.activeReaderDocument = loc.readerDocumentID.flatMap { did in documentStore.document(forID: did) }
        DispatchQueue.main.async { [weak self] in
            self?.isNavigatingHistory = false
        }
    }

    private func hotkeyResetIfNeeded() {
        // Keep Tab state transitions clean when hopping across views
    }

    func resetHistoryOnClose() {
        historyStack = []
        historyIndex = -1
        isNavigatingHistory = false
        settingsLocalState.activeFolder = nil
        settingsLocalState.activeReaderDocument = nil
    }
}

struct MainAppWindowView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var historyStore: HistoryStore
    @ObservedObject var hotkeyManager: HotkeyManager
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var fileTranscriber: FileTranscriber
    @ObservedObject var secretsStore: AISecretsStore
    @ObservedObject var notetakerManager: NotetakerManager
    @ObservedObject var documentStore: TranscriptDocumentStore
    @ObservedObject var coordinator: DictationCoordinator
    @ObservedObject var meetingCoordinator: MeetingCoordinator
    @ObservedObject var watchFolderService: WatchFolderService
    @ObservedObject var updateManager: UpdateManager
    @ObservedObject var navigation: AppWindowNavigation
    @Environment(\.colorScheme) private var systemColorScheme

    private var accentBlue: Color {
        ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private var isDark: Bool {
        ThemePalette.resolveIsDark(theme: settingsStore.settings.theme, systemColorScheme: systemColorScheme)
    }

    private var windowTint: Color {
        isDark ? Color(white: 0.04).opacity(0.54) : Color.white.opacity(0.28)
    }

    var body: some View {
        ZStack {
            ZStack {
                WindowFrostedGlassBackground(isDark: isDark)
                windowTint
            }
            .ignoresSafeArea()

            if navigation.showWelcome {
                WelcomeExperienceView(
                    settingsStore: settingsStore,
                    modelManager: modelManager,
                    hotkeyManager: hotkeyManager,
                    secretsStore: secretsStore,
                    notetakerManager: notetakerManager,
                    localState: navigation.welcomeState,
                    onFinish: {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
                            navigation.showWelcome = false
                            navigation.selectedTab = 8
                            navigation.resetHistoryOnClose()
                            navigation.seedHistoryIfNeeded()
                        }
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                SettingsWindowView(
                    settingsStore: settingsStore,
                    historyStore: historyStore,
                    hotkeyManager: hotkeyManager,
                    modelManager: modelManager,
                    fileTranscriber: fileTranscriber,
                    secretsStore: secretsStore,
                    notetakerManager: notetakerManager,
                    documentStore: documentStore,
                    coordinator: coordinator,
                    meetingCoordinator: meetingCoordinator,
                    watchFolderService: watchFolderService,
                    updateManager: updateManager,
                    navigation: navigation,
                    localState: navigation.settingsLocalState
                )
                .tint(accentBlue)
                .transition(.opacity.combined(with: .scale(scale: 1.01)))
            }
        }
        .frame(minWidth: 680, minHeight: 500)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(isDark ? .dark : .light)
    }
}

@MainActor
final class HistoryAudioPlayer: NSObject, AVAudioPlayerDelegate, ObservableObject {
    @Published var playingEntryID: Int64?
    @Published var playbackProgress: Double = 0
    @Published var currentTimeText: String = "0:00"
    @Published var totalTimeText: String = "0:00"
    private var player: AVAudioPlayer?
    private var avPlayer: AVPlayer?
    private var avEndObserver: Any?
    private var progressTimer: Timer?

    func togglePlayback(entryID: Int64, url: URL) {
        if playingEntryID == entryID {
            stop()
            return
        }
        stop()
        if let newPlayer = try? AVAudioPlayer(contentsOf: url) {
            newPlayer.delegate = self
            self.player = newPlayer
            self.playingEntryID = entryID
            self.totalTimeText = Self.formatTime(newPlayer.duration)
            self.currentTimeText = "0:00"
            self.playbackProgress = 0
            newPlayer.play()
            startTimer()
            return
        }

        // Fallback to AVPlayer so MP4 / MOV / video or AAC transcribed files play cleanly in History
        let item = AVPlayerItem(url: url)
        let fallbackPlayer = AVPlayer(playerItem: item)
        self.avPlayer = fallbackPlayer
        self.playingEntryID = entryID
        self.currentTimeText = "0:00"
        self.playbackProgress = 0
        self.totalTimeText = Self.formatTime(CMTimeGetSeconds(item.asset.duration))
        avEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stop()
            }
        }
        Task { [weak self] in
            if let dur = try? await item.asset.load(.duration) {
                let secs = dur.seconds
                if secs.isFinite && secs > 0 {
                    await MainActor.run {
                        guard self?.playingEntryID == entryID else { return }
                        self?.totalTimeText = Self.formatTime(secs)
                    }
                }
            }
        }
        fallbackPlayer.play()
        startTimer()
    }

    func seek(toFraction fraction: Double) {
        let clamped = max(0, min(1, fraction))
        if let player, player.duration > 0 {
            player.currentTime = clamped * player.duration
            playbackProgress = clamped
            currentTimeText = Self.formatTime(player.currentTime)
        } else if let avPlayer, let item = avPlayer.currentItem {
            let dur = item.duration.seconds
            guard dur.isFinite && dur > 0 else { return }
            let targetSecs = clamped * dur
            avPlayer.seek(to: CMTime(seconds: targetSecs, preferredTimescale: 600))
            playbackProgress = clamped
            currentTimeText = Self.formatTime(targetSecs)
        }
    }

    func stop() {
        progressTimer?.invalidate()
        progressTimer = nil
        player?.stop()
        player = nil
        if let obs = avEndObserver {
            NotificationCenter.default.removeObserver(obs)
            avEndObserver = nil
        }
        avPlayer?.pause()
        avPlayer = nil
        playingEntryID = nil
        playbackProgress = 0
        currentTimeText = "0:00"
        totalTimeText = "0:00"
    }

    private func startTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let p = self.player, p.duration > 0 {
                    self.playbackProgress = min(1.0, max(0, p.currentTime / p.duration))
                    self.currentTimeText = Self.formatTime(p.currentTime)
                } else if let ap = self.avPlayer, let item = ap.currentItem {
                    let dur = item.duration.seconds
                    let cur = ap.currentTime().seconds
                    if dur.isFinite && dur > 0 && cur.isFinite {
                        self.playbackProgress = min(1.0, max(0, cur / dur))
                        self.currentTimeText = Self.formatTime(cur)
                        self.totalTimeText = Self.formatTime(dur)
                    }
                }
            }
        }
    }

    private static func formatTime(_ secs: TimeInterval) -> String {
        let s = max(0, Int(secs.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.stop()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            self?.stop()
        }
    }
}

@MainActor
final class SettingsWindowLocalState: ObservableObject {
    @Published var inputDevices: [AudioInputDevice] = []
    @Published var searchText = ""
    @Published var newCustomWord = ""
    @Published var newSnippetTrigger = ""
    @Published var newSnippetExpansion = ""
    @Published var isDropTargeted = false
    @Published var copiedTranscript = false
    @Published var copiedHistoryEntryID: Int64?
    @Published var polishingEntryID: Int64?
    @Published var historyAIError: String?
    @Published var customURLText = ""
    @Published var settingsSearchQuery = ""
    @Published var selectedSearchIndex: Int = 0
    @Published var pendingScrollAnchor: String?
    @Published var highlightedAnchor: String?
    @Published var showPrivacySheet: Bool = false
    @Published var showClearAllDataAlert: Bool = false
    @Published var pendingDelete: PendingDeleteConfirmation?
    @Published var backupStatusMessage: String?
    @Published var backupStatusIsError: Bool = false
    @Published var editingFileSpeakerID: Int32?
    @Published var editingFileSpeakerDraft: String = ""
    @Published var activeReaderDocument: TranscriptDocument?
    @Published var activeFolder: TranscriptFolder?
    @Published var selectedPersonFilter: String?
    @Published var selectedFileCategory: TranscriptCategory?
    @Published var isAddingSidebarFolder: Bool = false
    @Published var newSidebarFolderDraft: String = ""
    @Published var isSidebarFoldersExpanded: Bool = true
    @Published var isSidebarPeopleExpanded: Bool = true
    @Published var isGlobalDropTargeted: Bool = false
    let readerState = TranscriptReaderLocalState()
    let audioHelper = HistoryAudioPlayer()
    let aiState = AITabLocalState()
    let customStylesState = CustomStylesLocalState()
    let notetakerState = NotetakerTabLocalState()
    let transcribeLocalState = TranscribeFileLocalState()
    let dictationsLocalState = DictationsTabLocalState()
    let folderLocalState = FolderViewLocalState()
    let historyMultiSelect = MultiSelectTracker<Int64>()
    private var selectCancellable: AnyCancellable?

    init() {
        selectCancellable = historyMultiSelect.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}

struct WindowFrostedGlassBackground: NSViewRepresentable {
    let isDark: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }
}

private struct GitHubMarkIcon: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 24.0
            var path = Path()
            // Standard 24x24 GitHub Octocat mark path
            path.move(to: CGPoint(x: 12, y: 1.27))
            path.addCurve(
                to: CGPoint(x: 1.0, y: 12.27),
                control1: CGPoint(x: 5.92, y: 1.27),
                control2: CGPoint(x: 1.0, y: 6.19)
            )
            path.addCurve(
                to: CGPoint(x: 8.52, y: 22.71),
                control1: CGPoint(x: 1.0, y: 17.13),
                control2: CGPoint(x: 4.15, y: 21.25)
            )
            path.addCurve(
                to: CGPoint(x: 9.24, y: 22.02),
                control1: CGPoint(x: 9.07, y: 22.81),
                control2: CGPoint(x: 9.24, y: 22.47)
            )
            path.addLine(to: CGPoint(x: 9.24, y: 19.65))
            path.addCurve(
                to: CGPoint(x: 5.79, y: 18.23),
                control1: CGPoint(x: 6.18, y: 20.31),
                control2: CGPoint(x: 5.79, y: 18.23)
            )
            path.addCurve(
                to: CGPoint(x: 4.56, y: 16.61),
                control1: CGPoint(x: 5.29, y: 16.96),
                control2: CGPoint(x: 4.56, y: 16.61)
            )
            path.addCurve(
                to: CGPoint(x: 4.64, y: 16.33),
                control1: CGPoint(x: 3.56, y: 15.92),
                control2: CGPoint(x: 4.64, y: 16.33)
            )
            path.addCurve(
                to: CGPoint(x: 6.32, y: 17.46),
                control1: CGPoint(x: 5.75, y: 16.41),
                control2: CGPoint(x: 6.32, y: 17.46)
            )
            path.addCurve(
                to: CGPoint(x: 9.3, y: 18.43),
                control1: CGPoint(x: 7.3, y: 19.14),
                control2: CGPoint(x: 8.88, y: 18.65)
            )
            path.addCurve(
                to: CGPoint(x: 9.95, y: 16.84),
                control1: CGPoint(x: 9.4, y: 17.72),
                control2: CGPoint(x: 9.68, y: 17.24)
            )
            path.addCurve(
                to: CGPoint(x: 4.94, y: 11.42),
                control1: CGPoint(x: 7.51, y: 16.56),
                control2: CGPoint(x: 4.94, y: 15.62)
            )
            path.addCurve(
                to: CGPoint(x: 6.08, y: 8.15),
                control1: CGPoint(x: 4.94, y: 10.22),
                control2: CGPoint(x: 5.37, y: 9.24)
            )
            path.addCurve(
                to: CGPoint(x: 6.19, y: 4.93),
                control1: CGPoint(x: 5.97, y: 7.87),
                control2: CGPoint(x: 5.59, y: 6.73)
            )
            path.addCurve(
                to: CGPoint(x: 9.21, y: 6.08),
                control1: CGPoint(x: 6.19, y: 4.93),
                control2: CGPoint(x: 7.12, y: 4.63)
            )
            path.addCurve(
                to: CGPoint(x: 12.0, y: 5.7),
                control1: CGPoint(x: 10.09, y: 5.83),
                control2: CGPoint(x: 11.04, y: 5.7)
            )
            path.addCurve(
                to: CGPoint(x: 14.79, y: 6.08),
                control1: CGPoint(x: 12.96, y: 5.7),
                control2: CGPoint(x: 13.91, y: 5.83)
            )
            path.addCurve(
                to: CGPoint(x: 17.81, y: 4.93),
                control1: CGPoint(x: 16.88, y: 4.63),
                control2: CGPoint(x: 17.81, y: 4.93)
            )
            path.addCurve(
                to: CGPoint(x: 17.92, y: 8.15),
                control1: CGPoint(x: 18.41, y: 6.73),
                control2: CGPoint(x: 18.03, y: 7.87)
            )
            path.addCurve(
                to: CGPoint(x: 19.06, y: 11.42),
                control1: CGPoint(x: 18.63, y: 9.24),
                control2: CGPoint(x: 19.06, y: 10.22)
            )
            path.addCurve(
                to: CGPoint(x: 14.04, y: 16.83),
                control1: CGPoint(x: 19.06, y: 15.63),
                control2: CGPoint(x: 16.49, y: 16.55)
            )
            path.addCurve(
                to: CGPoint(x: 14.76, y: 19.0),
                control1: CGPoint(x: 14.48, y: 17.21),
                control2: CGPoint(x: 14.76, y: 17.95)
            )
            path.addLine(to: CGPoint(x: 14.76, y: 22.02))
            path.addCurve(
                to: CGPoint(x: 15.49, y: 22.71),
                control1: CGPoint(x: 14.76, y: 22.47),
                control2: CGPoint(x: 14.93, y: 22.81)
            )
            path.addCurve(
                to: CGPoint(x: 23.0, y: 12.27),
                control1: CGPoint(x: 19.86, y: 21.25),
                control2: CGPoint(x: 23.0, y: 17.12)
            )
            path.addCurve(
                to: CGPoint(x: 12, y: 1.27),
                control1: CGPoint(x: 23.0, y: 6.19),
                control2: CGPoint(x: 18.08, y: 1.27)
            )
            path.closeSubpath()

            context.scaleBy(x: scale, y: scale)
            context.fill(path, with: .foreground)
        }
    }
}

struct SettingSearchItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let tab: Int
    let tabName: String
    let icon: String
    let keywords: String

    static let allItems: [SettingSearchItem] = [
        SettingSearchItem(id: "theme", title: "App Theme", subtitle: "System, Light, or Dark appearance", tab: 0, tabName: "General", icon: "paintbrush.fill", keywords: "dark light system appearance theme"),
        SettingSearchItem(id: "accent_color", title: "Accent Color Palette", subtitle: "Choose White, Blue, Cyan, Red, Yellow, or custom color", tab: 0, tabName: "General", icon: "paintpalette.fill", keywords: "accent color palette white red yellow cyan green purple orange custom"),
        SettingSearchItem(id: "popup_style", title: "Dictation Popup Style", subtitle: "Classic Card, Compact Pill, or Siri Sphere floating orb", tab: 0, tabName: "General", icon: "rectangle.compress.vertical", keywords: "popup style card pill circle sphere siri overlay floating"),
        SettingSearchItem(id: "compact_sidebar", title: "Compact Sidebar", subtitle: "Minimize left navigation rail to icons", tab: 0, tabName: "General", icon: "sidebar.left", keywords: "sidebar minimize collapse compact rail"),
        SettingSearchItem(id: "dictation_shortcut", title: "Normal Dictation Shortcut", subtitle: "Global hotkey for raw dictation (default ⌥Q)", tab: 0, tabName: "General", icon: "keyboard", keywords: "hotkey shortcut dictate option q hyper"),
        SettingSearchItem(id: "paste_last_shortcut", title: "Paste Last Transcript Shortcut", subtitle: "Paste most recent app transcript directly (default ⇧⌥V)", tab: 0, tabName: "General", icon: "doc.on.clipboard", keywords: "paste last transcript hotkey shortcut recent"),
        SettingSearchItem(id: "activation_mode", title: "Dictation Activation Mode", subtitle: "Hold, Tap to Toggle, or Smart Toggle & threshold", tab: 0, tabName: "General", icon: "hand.tap", keywords: "hold toggle smart threshold tap activation"),
        SettingSearchItem(id: "active_model", title: "Active Model & Unload Timer", subtitle: "Manage RAM unload timing & active speech model", tab: 0, tabName: "General", icon: "cpu", keywords: "unload ram memory keep alive model whisper parakeet apple speech"),
        SettingSearchItem(id: "dictation_language", title: "Dictation Language", subtitle: "Auto-Detect or select language for multilingual models", tab: 0, tabName: "General", icon: "globe", keywords: "language multilingual auto english spanish french german hindi tamil chinese japanese"),
        SettingSearchItem(id: "translation_language", title: "Voice Translation Output", subtitle: "Speak in one language and automatically output English or another target language", tab: 0, tabName: "General", icon: "character.bubble", keywords: "translate translation output english spanish hindi tamil french german"),
        SettingSearchItem(id: "microphone", title: "Microphone Input Device", subtitle: "Choose System Default or an external mic", tab: 0, tabName: "General", icon: "mic", keywords: "microphone input audio device default"),
        SettingSearchItem(id: "voice_isolation", title: "Voice Isolation", subtitle: "Filter constant background noise (fans, AC, hiss) before transcription", tab: 0, tabName: "General", icon: "waveform.badge.minus", keywords: "voice isolation noise suppression background denoise fan ac hiss filter clean audio"),
        SettingSearchItem(id: "delivery_mode", title: "After Dictation Delivery Mode", subtitle: "Paste Only (Keep Clipboard), Copy Only, or Paste & Copy", tab: 0, tabName: "General", icon: "doc.on.doc", keywords: "paste clipboard copy preserve delivery output"),
        SettingSearchItem(id: "fillers", title: "Remove Filler Words", subtitle: "Strip um, uh, er automatically", tab: 0, tabName: "General", icon: "text.badge.minus", keywords: "filler um uh remove cleanup"),
        SettingSearchItem(id: "sound_cues", title: "Recording Sound Cues", subtitle: "Play subtle chimes on start and stop", tab: 0, tabName: "General", icon: "bell", keywords: "sound chime tink pop cue"),
        SettingSearchItem(id: "launch_login", title: "Launch at Login", subtitle: "Start WhiteDictate automatically on sign-in", tab: 0, tabName: "General", icon: "power", keywords: "startup login autostart launch"),
        SettingSearchItem(id: "recordings_storage", title: "WAV Recordings & Audio Clips", subtitle: "Save audio clips for playback and open folder", tab: 0, tabName: "General", icon: "waveform.path", keywords: "wav recordings clear delete folder"),
        SettingSearchItem(id: "welcome_guide", title: "Welcome Setup Guide", subtitle: "Reopen onboarding walkthrough", tab: 0, tabName: "General", icon: "hand.wave", keywords: "welcome onboarding setup guide"),
        SettingSearchItem(id: "backup_restore", title: "Export & Import Backup", subtitle: "Back up or restore Custom Words, Snippets, Styles & settings (.json)", tab: 0, tabName: "General", icon: "externaldrive.badge.checkmark", keywords: "backup export import restore json dictionary snippets styles"),
        SettingSearchItem(id: "privacy_legal", title: "Privacy Policy, Security & Legal", subtitle: "Data practices, risk disclaimer, consent, and clear all local data", tab: 0, tabName: "General", icon: "lock.shield", keywords: "privacy policy legal consent risk security delete data keys"),
        SettingSearchItem(id: "updates", title: "Software Updates", subtitle: "Check for updates and auto-check toggle", tab: 0, tabName: "General", icon: "arrow.down.circle", keywords: "update github check version"),

        SettingSearchItem(id: "notetaker_folder", title: "Markdown Notes Folder", subtitle: "Choose Obsidian vault or local folder for .md notes", tab: 5, tabName: "Notetaker", icon: "folder", keywords: "notetaker markdown md obsidian vault folder"),
        SettingSearchItem(id: "notetaker_hotkey", title: "Notetaker Shortcut & Mode", subtitle: "Hotkey (default ⌥N) and Hold / Tap / Smart Toggle", tab: 5, tabName: "Notetaker", icon: "note.text", keywords: "notetaker hotkey mode hold tap toggle"),
        SettingSearchItem(id: "notetaker_ai", title: "Format Saved .md Notes with AI", subtitle: "Generate Title, Summary, and Key Points", tab: 5, tabName: "Notetaker", icon: "sparkles", keywords: "notetaker ai markdown summary format"),
        SettingSearchItem(id: "meeting_recorder", title: "Live Notes (Meetings & System Audio)", subtitle: "Record Mic + System Audio or System Audio Only, & hide floating panel on screen share", tab: 9, tabName: "Live Notes", icon: "waveform.and.mic", keywords: "live notes meeting audio transcriber zoom meet teams discord system audio youtube lecture screencapturekit screen share hide qa summary"),
        SettingSearchItem(id: "meeting_blacklist", title: "Live Notes Auto-Detect Blacklist", subtitle: "Prevent specific apps from triggering automatic call popups", tab: 9, tabName: "Live Notes", icon: "hand.raised.slash", keywords: "blacklist ignore block auto detect popup meeting live notes discord zoom"),
        SettingSearchItem(id: "speaker_diarization", title: "Speaker Diarization (Person 1 / Person 2)", subtitle: "Sortformer v2.1 voice separation & speaker naming", tab: 9, tabName: "Live Notes", icon: "person.2.wave.2", keywords: "speaker diarization sortformer person 1 2 rename voice"),

        SettingSearchItem(id: "ai_provider", title: "AI Provider & Backup API Keys", subtitle: "Gemini, OpenAI, Anthropic, Groq, OpenRouter, Mistral, DeepSeek, Multi-Key Failover", tab: 2, tabName: "AI", icon: "sparkles", keywords: "ai gemini openai anthropic claude groq openrouter mistral deepseek ollama lm studio key backup failover multiple"),
        SettingSearchItem(id: "ai_model", title: "AI Model & Presets", subtitle: "Choose gemini-flash-lite-latest or another model", tab: 2, tabName: "AI", icon: "cpu", keywords: "ai model flash lite llama qwen gpt claude mistral deepseek"),
        SettingSearchItem(id: "ai_hotkey", title: "AI-Enhanced Dictation Hotkey", subtitle: "Shortcut for AI cleanup dictation (default ⇧⌥Q)", tab: 2, tabName: "AI", icon: "keyboard", keywords: "ai hotkey shortcut shift option q"),
        SettingSearchItem(id: "ai_prompt", title: "Custom AI System Prompt", subtitle: "Customize formatting, email, list, and prompt rules", tab: 2, tabName: "AI", icon: "text.alignleft", keywords: "prompt instruction system wispr flow emoji"),
        SettingSearchItem(id: "ai_context", title: "Paragraph Context & App-Aware AI", subtitle: "Read preceding words before cursor and adapt tone per app", tab: 2, tabName: "AI", icon: "text.quote", keywords: "paragraph context preceding app aware tone"),
        SettingSearchItem(id: "smart_app_profiles", title: "Smart App Profiles", subtitle: "Automatically apply Raw, AI, or a Custom Style per app (Mail, Slack, VS Code)", tab: 2, tabName: "AI", icon: "app.badge.checkmark", keywords: "app profiles rules automatic mail slack terminal vscode obsidian style"),

        SettingSearchItem(id: "custom_styles", title: "Custom Styles & Formatting Shortcuts", subtitle: "Configure ⌥1 Clean, ⌥2 Prompt, and ⌥3 Custom Styles", tab: 6, tabName: "Custom Styles", icon: "wand.and.stars", keywords: "styles clean prompt option 1 2 3 rewrite"),

        SettingSearchItem(id: "auto_learn_words", title: "Suggest Custom Words on Edit", subtitle: "Auto-prompt to save manually corrected names & acronyms", tab: 7, tabName: "Dictionary", icon: "book.closed", keywords: "learn suggest custom word correction popup"),
        SettingSearchItem(id: "custom_words", title: "Custom Words", subtitle: "Names, acronyms, and technical terms for speech accuracy", tab: 7, tabName: "Dictionary", icon: "textformat", keywords: "custom words names acronyms spelling vocabulary"),
        SettingSearchItem(id: "voice_snippets", title: "Voice Snippets", subtitle: "Spoken trigger phrases that expand into full text", tab: 7, tabName: "Dictionary", icon: "text.insert", keywords: "snippets expander trigger email phrase"),

        SettingSearchItem(id: "models_manage", title: "Download & Manage Dictation Models", subtitle: "Local speech models, Apple Speech, Whisper, Moonshine, custom .gguf", tab: 1, tabName: "Models", icon: "cpu", keywords: "models download parakeet whisper moonshine cohere gguf install apple"),
        SettingSearchItem(id: "apple_speech", title: "Apple Built-in Speech (macOS)", subtitle: "Use native macOS Speech Recognition with zero model download", tab: 1, tabName: "Models", icon: "apple.logo", keywords: "apple macos speech sfspeechrecognizer built in native no download"),
        SettingSearchItem(id: "transcribe_file", title: "Transcriptions & Batch File Queue", subtitle: "Drop multiple audio or video files anywhere to transcribe cleanly", tab: 3, tabName: "Transcriptions", icon: "doc.badge.plus", keywords: "file batch queue multi audio video mp3 wav m4a mov"),
        SettingSearchItem(id: "subtitle_export", title: "Export Formats (.srt, .vtt, .pdf, .docx, .dote, .html)", subtitle: "Include audio timecodes and export in 11 formats", tab: 3, tabName: "Transcriptions", icon: "captions.bubble", keywords: "srt vtt subtitle pdf docx html csv json dote whitedictate timestamp timecode export markdown"),
        SettingSearchItem(id: "watch_folder", title: "Watch Folder Auto-Transcription", subtitle: "Automatically save .md beside dropped .m4a / .mp3 / .wav files", tab: 3, tabName: "Transcriptions", icon: "folder.badge.gearshape", keywords: "watch folder auto transcribe voice memos m4a mp3 wav"),
        SettingSearchItem(id: "dictations", title: "Dictations Archive", subtitle: "View all voice dictations separated from meetings and files", tab: 10, tabName: "Dictations", icon: "mic.fill", keywords: "dictations voice snippets playback delete multi select"),
        SettingSearchItem(id: "history", title: "Unified Activity History", subtitle: "Browse all dictations, files, meetings, and notes across tabs", tab: 4, tabName: "History", icon: "clock.arrow.circlepath", keywords: "history search playback stats words duration clear multi select"),
    ]
}

struct SettingsWindowView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var historyStore: HistoryStore
    @ObservedObject var hotkeyManager: HotkeyManager
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var fileTranscriber: FileTranscriber
    @ObservedObject var secretsStore: AISecretsStore
    @ObservedObject var notetakerManager: NotetakerManager
    @ObservedObject var documentStore: TranscriptDocumentStore
    @ObservedObject var coordinator: DictationCoordinator
    @ObservedObject var meetingCoordinator: MeetingCoordinator
    @ObservedObject var watchFolderService: WatchFolderService
    @ObservedObject var updateManager: UpdateManager
    @ObservedObject var navigation: AppWindowNavigation
    @ObservedObject var localState: SettingsWindowLocalState
    @ObservedObject var audioHelper: HistoryAudioPlayer
    @Environment(\.colorScheme) private var systemColorScheme
    @FocusState private var isSearchFocused: Bool

    private var accentBlue: Color {
        ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private var accentFg: Color {
        ThemePalette.accentForeground(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    init(
        settingsStore: SettingsStore,
        historyStore: HistoryStore,
        hotkeyManager: HotkeyManager,
        modelManager: ModelManager,
        fileTranscriber: FileTranscriber,
        secretsStore: AISecretsStore,
        notetakerManager: NotetakerManager,
        documentStore: TranscriptDocumentStore,
        coordinator: DictationCoordinator,
        meetingCoordinator: MeetingCoordinator,
        watchFolderService: WatchFolderService,
        updateManager: UpdateManager,
        navigation: AppWindowNavigation,
        localState: SettingsWindowLocalState
    ) {
        self.settingsStore = settingsStore
        self.historyStore = historyStore
        self.hotkeyManager = hotkeyManager
        self.modelManager = modelManager
        self.fileTranscriber = fileTranscriber
        self.secretsStore = secretsStore
        self.notetakerManager = notetakerManager
        self.documentStore = documentStore
        self.coordinator = coordinator
        self.meetingCoordinator = meetingCoordinator
        self.watchFolderService = watchFolderService
        self.updateManager = updateManager
        self.navigation = navigation
        self.localState = localState
        self.audioHelper = localState.audioHelper
    }

    private var isDark: Bool {
        ThemePalette.resolveIsDark(theme: settingsStore.settings.theme, systemColorScheme: systemColorScheme)
    }

    private var primaryText: Color {
        isDark ? Color.white.opacity(0.95) : Color(red: 0.08, green: 0.09, blue: 0.12)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.58) : Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.58)
    }

    private var cardFill: Color {
        isDark ? Color.white.opacity(0.06) : Color.white.opacity(0.45)
    }

    private var cardBorder: Color {
        isDark ? Color.white.opacity(0.11) : Color.white.opacity(0.75)
    }

    private var windowTint: Color {
        isDark ? Color(white: 0.04).opacity(0.54) : Color.white.opacity(0.28)
    }

    private var outerChromeTint: Color {
        isDark ? Color.black.opacity(0.26) : Color.white.opacity(0.18)
    }

    private var innerPanelFill: Color {
        isDark ? Color(white: 0.09).opacity(0.62) : Color.white.opacity(0.42)
    }

    private var innerPanelBorder: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.10)
    }

    private var currentNavLocation: AppWindowNavigation.NavLocation {
        AppWindowNavigation.NavLocation(
            tab: navigation.selectedTab,
            folderID: localState.activeFolder?.id,
            readerDocumentID: localState.activeReaderDocument?.id
        )
    }

    private var titlebarNavigationArrows: some View {
        HStack(spacing: 4) {
            Button {
                navigation.stepBack(documentStore: documentStore)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(navigation.canGoBack ? primaryText.opacity(0.88) : secondaryText.opacity(0.35))
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(cardFill.opacity(navigation.canGoBack ? 1.0 : 0.45))
                    )
            }
            .buttonStyle(.plain)
            .disabled(!navigation.canGoBack)
            .help("Back")

            Button {
                navigation.stepForward(documentStore: documentStore)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(navigation.canGoForward ? primaryText.opacity(0.88) : secondaryText.opacity(0.35))
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(cardFill.opacity(navigation.canGoForward ? 1.0 : 0.45))
                    )
            }
            .buttonStyle(.plain)
            .disabled(!navigation.canGoForward)
            .help("Forward")
        }
    }

    var body: some View {
        ZStack {
            outerChromeTint
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top titlebar strip connected seamlessly with left sidebar
                HStack(spacing: 8) {
                    Spacer().frame(width: 72)

                    collapseToggleButton

                    titlebarNavigationArrows

                    Spacer()

                    HStack(spacing: 8) {
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) {
                                localState.activeReaderDocument = nil
                                navigation.selectedTab = 0
                            }
                        } label: {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(navigation.selectedTab == 0 ? accentBlue : secondaryText)
                                .frame(width: 26, height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(cardFill)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("General Settings")

                        Button {
                            if let url = URL(string: "https://github.com/AnbumathiVendan/WhiteDictate") {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            GitHubMarkIcon()
                                .frame(width: 14, height: 14)
                                .foregroundStyle(secondaryText)
                                .frame(width: 26, height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(cardFill)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("Open WhiteDictate on GitHub")

                        Button {
                            cycleTheme()
                        } label: {
                            Image(systemName: isDark ? "sun.max.fill" : "moon.fill")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(secondaryText)
                                .frame(width: 26, height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(cardFill)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(isDark ? "Switch to Light Mode" : "Switch to Dark Mode")
                    }
                    .padding(.trailing, 12)
                }
                .frame(height: 38)

                // Sidebar + bordered inset content panel (Wispr Flow style)
                HStack(spacing: 0) {
                    sidebar

                    VStack(spacing: 0) {
                        if !hotkeyManager.isAccessibilityTrusted {
                            accessibilityWarningBanner
                                .padding(.horizontal, 22)
                                .padding(.top, 14)
                                .padding(.bottom, 2)
                        }

                        if updateBannerInfo != nil {
                            updateAvailableBanner
                                .padding(.horizontal, 22)
                                .padding(.top, hotkeyManager.isAccessibilityTrusted ? 14 : 8)
                                .padding(.bottom, 2)
                        }

                        mainContent
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(innerPanelFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(innerPanelBorder, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.trailing, 10)
                    .padding(.bottom, 10)
                }
            }

            if localState.isGlobalDropTargeted {
                FullWindowFileDropOverlay(
                    title: "Drop Files to Transcribe",
                    subtitle: "Audio & video files open directly in Transcriptions.",
                    accent: accentBlue,
                    isDark: isDark
                )
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $localState.isGlobalDropTargeted) { providers in
            handleGlobalFileDrop(providers)
        }
        .onAppear {
            localState.inputDevices = AudioDeviceHelper.listInputDevices()
            hotkeyManager.refreshTrustStatus()
            navigation.seedHistoryIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hotkeyManager.refreshTrustStatus()
        }
        .onChange(of: navigation.selectedTab) { _, _ in
            hotkeyManager.captureTarget = nil
            if !navigation.isNavigatingHistory {
                localState.activeReaderDocument = nil
                localState.activeFolder = nil
            }
        }
        .onChange(of: currentNavLocation) { _, newLocation in
            navigation.recordLocation(newLocation)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("WhiteDictateFocusSettingsSearch"))) { _ in
            if settingsStore.settings.sidebarCollapsed {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    settingsStore.settings.sidebarCollapsed = false
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                isSearchFocused = true
            }
        }
        .onChange(of: localState.settingsSearchQuery) { _, _ in
            localState.selectedSearchIndex = 0
        }
        .onKeyPress(.escape) {
            if !localState.settingsSearchQuery.isEmpty {
                localState.settingsSearchQuery = ""
                isSearchFocused = false
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.downArrow) {
            let results = filteredSearchItems
            guard !localState.settingsSearchQuery.isEmpty, !results.isEmpty else { return .ignored }
            localState.selectedSearchIndex = min(results.count - 1, localState.selectedSearchIndex + 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            let results = filteredSearchItems
            guard !localState.settingsSearchQuery.isEmpty, !results.isEmpty else { return .ignored }
            localState.selectedSearchIndex = max(0, localState.selectedSearchIndex - 1)
            return .handled
        }
        .onKeyPress(.return) {
            let results = filteredSearchItems
            guard !localState.settingsSearchQuery.isEmpty, !results.isEmpty else { return .ignored }
            let idx = max(0, min(results.count - 1, localState.selectedSearchIndex))
            jumpToSearchResult(results[idx])
            return .handled
        }
        .onDisappear {
            hotkeyManager.captureTarget = nil
        }
        .alert("Delete All History & Saved API Keys?", isPresented: $localState.showClearAllDataAlert) {
            Button("Delete Everything", role: .destructive) {
                audioHelper.stop()
                historyStore.clearAll()
                secretsStore.clearAllAPIKeys()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes all transcription history, saved .wav audio clips, and encrypted Cloud AI API keys stored on this Mac.")
        }
        .deleteConfirmationAlert($localState.pendingDelete)
        .sheet(isPresented: $localState.showPrivacySheet) {
            PrivacyPolicySheetView(
                isDark: isDark,
                acceptedAt: settingsStore.settings.privacyAcceptedAt
            ) {
                localState.showPrivacySheet = false
            }
        }
        .sheet(item: $updateManager.pendingWhatsNew) { info in
            WhatsNewSheetView(info: info, isDark: isDark) {
                updateManager.dismissWhatsNew()
            }
        }
    }

    private var updateBannerInfo: ReleaseUpdateInfo? {
        switch updateManager.status {
        case .available(let info), .downloading(_, let info), .installing(let info):
            return info
        default:
            return nil
        }
    }

    @ViewBuilder
    private var updateAvailableBanner: some View {
        if let info = updateBannerInfo {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accentBlue)

                VStack(alignment: .leading, spacing: 2) {
                    Text("WhiteDictate v\(info.version) is available")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text(updateStatusSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)
                }

                Spacer(minLength: 8)

                switch updateManager.status {
                case .downloading(let pct, _):
                    ProgressView(value: pct)
                        .frame(width: 90)
                        .tint(accentBlue)
                case .installing:
                    ProgressView().controlSize(.small)
                default:
                    Button {
                        updateManager.installAvailableUpdate()
                    } label: {
                        Text("Install & Relaunch")
                            .foregroundStyle(accentFg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentBlue)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(accentBlue.opacity(isDark ? 0.16 : 0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(accentBlue.opacity(0.40), lineWidth: 1)
                    )
            )
        }
    }

    private var accessibilityWarningBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("Accessibility needs to be turned on")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(primaryText)
                Text("Enable Accessibility so the global \(ShortcutDisplay.format(keyCode: settingsStore.settings.hotkeyKeyCode, modifiers: settingsStore.settings.hotkeyModifiers)) hotkey and auto-paste work.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryText)
            }

            Spacer(minLength: 8)

            Button("Enable") {
                hotkeyManager.promptForAccessibility()
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(isDark ? 0.16 : 0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.40), lineWidth: 1)
                )
        )
    }

    private func cycleTheme() {
        withAnimation(.easeInOut(duration: 0.18)) {
            settingsStore.settings.theme = isDark ? .light : .dark
        }
    }

    // MARK: - Sidebar

    private var isCollapsed: Bool {
        settingsStore.settings.sidebarCollapsed
    }

    private var sidebar: some View {
        VStack(alignment: isCollapsed ? .center : .leading, spacing: 6) {
            if isCollapsed {
                logoBadge
                    .padding(.top, 8)
                    .padding(.bottom, 8)

                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        settingsStore.settings.sidebarCollapsed = false
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        isSearchFocused = true
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(secondaryText)
                        .frame(width: 42, height: 32)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(cardFill))
                }
                .buttonStyle(.plain)
                .help("Search settings (⌘F)")
                .padding(.bottom, 4)
            } else {
                HStack(spacing: 11) {
                    logoBadge
                    VStack(alignment: .leading, spacing: 2) {
                        Text("WhiteDictate")
                            .font(.system(size: 15.5, weight: .bold))
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                        Text("Voice Dictation")
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 8)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(secondaryText)
                    TextField("Search settings…", text: $localState.settingsSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .focused($isSearchFocused)
                    if !localState.settingsSearchQuery.isEmpty {
                        Button {
                            localState.settingsSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(secondaryText)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text("⌘F")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(secondaryText.opacity(0.7))
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isSearchFocused ? accentBlue.opacity(0.65) : cardBorder, lineWidth: 1)
                        )
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: isCollapsed ? .center : .leading, spacing: 5) {
                    sidebarButton(tag: 8, title: "Home", icon: "house.fill")
                    sidebarButton(tag: 3, title: "Transcriptions", icon: "doc.badge.plus")
                    sidebarButton(tag: 9, title: "Live Notes", icon: "waveform.and.mic")
                    sidebarButton(tag: 10, title: "Dictations", icon: "mic.fill")
                    sidebarButton(tag: 5, title: "Notetaker", icon: "note.text")
                    sidebarButton(tag: 4, title: "History", icon: "clock.arrow.circlepath")

                    Divider()
                        .opacity(0.35)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 3)

                    sidebarButton(tag: 0, title: "General", icon: "slider.horizontal.3")
                    sidebarButton(tag: 2, title: "AI", icon: "sparkles")
                    sidebarButton(tag: 6, title: "Custom Styles", icon: "wand.and.stars")
                    sidebarButton(tag: 7, title: "Dictionary", icon: "book.closed")

                    if !isCollapsed {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        localState.isSidebarFoldersExpanded.toggle()
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: localState.isSidebarFoldersExpanded ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(secondaryText)
                                            .frame(width: 10)
                                        Text("FOLDERS")
                                            .font(.system(size: 10, weight: .semibold))
                                            .tracking(0.6)
                                            .foregroundStyle(secondaryText)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                Button {
                                    localState.isSidebarFoldersExpanded = true
                                    localState.isAddingSidebarFolder.toggle()
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(secondaryText)
                                }
                                .buttonStyle(.plain)
                                .help("Create Folder")
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 8)

                            if localState.isSidebarFoldersExpanded {
                                if localState.isAddingSidebarFolder {
                                    HStack(spacing: 4) {
                                        TextField("Folder…", text: $localState.newSidebarFolderDraft)
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: 11))
                                            .onSubmit {
                                                if let created = documentStore.createFolder(name: localState.newSidebarFolderDraft) {
                                                    localState.newSidebarFolderDraft = ""
                                                    localState.isAddingSidebarFolder = false
                                                    localState.activeReaderDocument = nil
                                                    localState.activeFolder = created
                                                }
                                            }
                                    }
                                    .padding(.horizontal, 10)
                                }

                                ForEach(documentStore.folders) { folder in
                                    let active = (localState.activeFolder?.id == folder.id && localState.activeReaderDocument == nil)
                                    let count = documentStore.documents(inFolderID: folder.id).count
                                        + historyStore.entries.filter { $0.folderID == folder.id && $0.documentID == nil }.count
                                    Button {
                                        withAnimation(.easeOut(duration: 0.14)) {
                                            localState.activeReaderDocument = nil
                                            localState.activeFolder = folder
                                        }
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: "folder.fill")
                                                .font(.system(size: 11))
                                                .foregroundStyle(active ? accentBlue : secondaryText)
                                            Text(folder.name)
                                                .font(.system(size: 12, weight: active ? .semibold : .regular))
                                                .foregroundStyle(active ? primaryText : secondaryText)
                                                .lineLimit(1)
                                            Spacer()
                                            Text("\(count)")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(secondaryText)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4.5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(active ? accentBlue.opacity(0.18) : Color.clear)
                                        )
                                        .padding(.horizontal, 8)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if !documentStore.peopleSummary.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        localState.isSidebarPeopleExpanded.toggle()
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: localState.isSidebarPeopleExpanded ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(secondaryText)
                                            .frame(width: 10)
                                        Text("PEOPLE")
                                            .font(.system(size: 10, weight: .semibold))
                                            .tracking(0.6)
                                            .foregroundStyle(secondaryText)
                                        Spacer()
                                        Text("\(documentStore.peopleSummary.count)")
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(secondaryText.opacity(0.8))
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 14)
                                .padding(.top, 8)

                                if localState.isSidebarPeopleExpanded {
                                    ForEach(documentStore.peopleSummary.prefix(12)) { person in
                                        let isSelected = (localState.selectedPersonFilter?.lowercased() == person.id)
                                        Button {
                                            withAnimation(.easeOut(duration: 0.14)) {
                                                localState.activeReaderDocument = nil
                                                localState.activeFolder = nil
                                                localState.selectedPersonFilter = isSelected ? nil : person.name
                                                navigation.selectedTab = 8
                                            }
                                        } label: {
                                            HStack(spacing: 8) {
                                                Text(person.initials)
                                                    .font(.system(size: 9.5, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .frame(width: 20, height: 20)
                                                    .background(Circle().fill(TranscriptFormatter.speakerColor(for: person.colorIndex)))
                                                Text(person.name)
                                                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                                    .foregroundStyle(isSelected ? primaryText : secondaryText)
                                                    .lineLimit(1)
                                                Spacer()
                                                Text("\(person.count)")
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(secondaryText)
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .fill(isSelected ? accentBlue.opacity(0.18) : Color.clear)
                                            )
                                            .padding(.horizontal, 8)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            bottomModelSwitcherCard
        }
        .frame(width: isCollapsed ? 66 : 204)
        .animation(.spring(response: 0.24, dampingFraction: 0.86), value: isCollapsed)
    }

    private var logoBadge: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black)
                .frame(width: 36, height: 36)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                )
            Image(systemName: "waveform")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Color.white)
        }
    }

    private var collapseToggleButton: some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                settingsStore.settings.sidebarCollapsed.toggle()
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(secondaryText)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(cardFill)
                )
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? "Expand sidebar" : "Minimize sidebar")
    }

    private var bottomModelSwitcherCard: some View {
        let modelsActive = navigation.selectedTab == 1
        let dotColor = modelManager.activeModelDisplayName == "No model installed" ? Color.orange : accentBlue

        return Group {
            if isCollapsed {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        navigation.selectedTab = 1
                    }
                } label: {
                    Image(systemName: "cpu")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(modelsActive ? accentBlue : dotColor)
                        .frame(width: 38, height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(modelsActive ? accentBlue.opacity(isDark ? 0.22 : 0.16) : cardFill)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(modelsActive ? accentBlue.opacity(0.55) : cardBorder, lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(.plain)
                .contextMenu {
                    modelSwitcherMenuItems
                }
                .help("Models • \(modelManager.activeModelDisplayName)")
                .padding(.bottom, 14)
            } else {
                HStack(spacing: 6) {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            navigation.selectedTab = 1
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ACTIVE MODEL")
                                .font(.system(size: 9.5, weight: .semibold))
                                .tracking(0.6)
                                .foregroundStyle(modelsActive ? accentBlue : secondaryText)

                            HStack(spacing: 6) {
                                Circle()
                                    .fill(dotColor)
                                    .frame(width: 7, height: 7)
                                Text(modelManager.activeModelDisplayName)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open Models")

                    Menu {
                        modelSwitcherMenuItems
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(secondaryText)
                            .frame(width: 24, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                            )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Quick Switch Model")
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(modelsActive ? accentBlue.opacity(isDark ? 0.20 : 0.14) : cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(modelsActive ? accentBlue.opacity(0.55) : cardBorder, lineWidth: 1)
                        )
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
            }
        }
    }

    @ViewBuilder
    private var modelSwitcherMenuItems: some View {
        let installed = modelManager.installedCatalogModels
        let customs = modelManager.installedCustomModels

        ForEach(installed) { model in
            Button {
                modelManager.activateModel(model)
            } label: {
                HStack {
                    Text(model.name)
                    if modelManager.isActive(model) {
                        Image(systemName: "checkmark")
                    }
                }
            }
        }

        Button {
            modelManager.activateAppleSpeech()
        } label: {
            HStack {
                Text("Apple Built-in Speech (macOS)")
                if modelManager.isAppleSpeechActive {
                    Image(systemName: "checkmark")
                }
            }
        }

        if !customs.isEmpty {
            Divider()
            ForEach(customs) { custom in
                Button {
                    modelManager.activateCustomFile(custom.url)
                } label: {
                    HStack {
                        Text(custom.name)
                        if settingsStore.settings.modelPath == custom.url.path {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        }

        Divider()
        Button("Manage Models…") {
            navigation.selectedTab = 1
        }
    }

    private func sidebarButton(tag: Int, title: String, icon: String) -> some View {
        let active = (navigation.selectedTab == tag && localState.activeReaderDocument == nil && localState.activeFolder == nil)
        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                localState.activeReaderDocument = nil
                localState.activeFolder = nil
                if tag != 8 {
                    localState.selectedPersonFilter = nil
                }
                navigation.selectedTab = tag
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? accentBlue : secondaryText)
                    .frame(width: 18)
                if !isCollapsed {
                    Text(title)
                        .font(.system(size: 13, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? primaryText : secondaryText)
                        .lineLimit(1)
                    Spacer()
                }
            }
            .padding(.horizontal, isCollapsed ? 0 : 12)
            .padding(.vertical, 8)
            .frame(maxWidth: isCollapsed ? 42 : .infinity, alignment: isCollapsed ? .center : .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? accentBlue.opacity(isDark ? 0.22 : 0.16) : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(active ? accentBlue.opacity(0.45) : Color.clear, lineWidth: 1)
                    )
            )
            .padding(.horizontal, isCollapsed ? 0 : 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
    }

    // MARK: - Main Content

    private var filteredSearchItems: [SettingSearchItem] {
        let q = localState.settingsSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return SettingSearchItem.allItems.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.subtitle.localizedCaseInsensitiveContains(q)
                || $0.tabName.localizedCaseInsensitiveContains(q)
                || $0.keywords.localizedCaseInsensitiveContains(q)
        }
    }

    private func jumpToSearchResult(_ item: SettingSearchItem) {
        withAnimation(.easeOut(duration: 0.14)) {
            navigation.selectedTab = item.tab
            localState.settingsSearchQuery = ""
        }
        localState.pendingScrollAnchor = item.id
        isSearchFocused = false
    }

    @ViewBuilder
    private var mainContent: some View {
        if !localState.settingsSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settingsSearchResultsView
        } else if let readerDoc = localState.activeReaderDocument {
            TranscriptReaderView(
                initialDocument: readerDoc,
                documentStore: documentStore,
                settingsStore: settingsStore,
                secretsStore: secretsStore,
                localState: localState.readerState,
                playerController: localState.readerState.playerController,
                onBack: {
                    withAnimation(.easeOut(duration: 0.14)) {
                        localState.activeReaderDocument = nil
                    }
                }
            )
        } else if let folder = localState.activeFolder {
            FolderDetailView(
                folder: folder,
                settingsStore: settingsStore,
                documentStore: documentStore,
                historyStore: historyStore,
                localState: localState.folderLocalState,
                isDark: isDark,
                onOpenDocument: { doc in
                    withAnimation(.easeOut(duration: 0.14)) {
                        localState.activeReaderDocument = doc
                    }
                },
                onFolderDeleted: {
                    withAnimation(.easeOut(duration: 0.14)) {
                        localState.activeFolder = nil
                    }
                }
            )
        } else {
            switch navigation.selectedTab {
            case 8:
                HomeTabView(
                    settingsStore: settingsStore,
                    historyStore: historyStore,
                    documentStore: documentStore,
                    notetakerManager: notetakerManager,
                    coordinator: coordinator,
                    meetingCoordinator: meetingCoordinator,
                    selectedPersonFilter: $localState.selectedPersonFilter,
                    isDark: isDark,
                    onOpenDocument: { doc in
                        withAnimation(.easeOut(duration: 0.14)) {
                            localState.activeReaderDocument = doc
                        }
                    },
                    onOpenFolder: { folder in
                        withAnimation(.easeOut(duration: 0.14)) {
                            localState.activeFolder = folder
                        }
                    },
                    onOpenFilesWithCategory: { cat in
                        localState.transcribeLocalState.selectedCategory = cat
                        navigation.selectedTab = 3
                        chooseAudioFile()
                    },
                    onDropFiles: { urls in
                        enqueueFileTranscriptions(urls: urls)
                        navigation.selectedTab = 3
                    },
                    onSwitchTab: { tab in
                        withAnimation(.easeOut(duration: 0.14)) {
                            navigation.selectedTab = tab
                        }
                    }
                )
            case 9:
                MeetingsTabView(
                    settingsStore: settingsStore,
                    notetakerManager: notetakerManager,
                    meetingCoordinator: meetingCoordinator,
                    coordinator: coordinator,
                    modelManager: modelManager,
                    documentStore: documentStore,
                    scrollState: localState,
                    isDark: isDark,
                    onOpenDocument: { doc in
                        withAnimation(.easeOut(duration: 0.14)) {
                            localState.activeReaderDocument = doc
                        }
                    }
                )
            case 10:
                DictationsTabView(
                    settingsStore: settingsStore,
                    historyStore: historyStore,
                    secretsStore: secretsStore,
                    documentStore: documentStore,
                    audioHelper: audioHelper,
                    localState: localState.dictationsLocalState,
                    scrollState: localState,
                    isDark: isDark,
                    onOpenReader: { doc in
                        withAnimation(.easeOut(duration: 0.14)) {
                            localState.activeReaderDocument = doc
                        }
                    }
                )
            case 1:
                modelsTab
            case 2:
                AITabView(
                    settingsStore: settingsStore,
                    secretsStore: secretsStore,
                    hotkeyManager: hotkeyManager,
                    localState: localState.aiState,
                    scrollState: localState,
                    isDark: isDark
                )
            case 3:
                TranscribeFileTabView(
                    settingsStore: settingsStore,
                    historyStore: historyStore,
                    modelManager: modelManager,
                    secretsStore: secretsStore,
                    fileTranscriber: fileTranscriber,
                    documentStore: documentStore,
                    meetingCoordinator: meetingCoordinator,
                    watchFolderService: watchFolderService,
                    localState: localState.transcribeLocalState,
                    scrollState: localState,
                    isDark: isDark,
                    onOpenDocument: { doc in
                        withAnimation(.easeOut(duration: 0.14)) {
                            localState.activeReaderDocument = doc
                        }
                    }
                )
            case 4:
                historyTab
            case 5:
                NotetakerTabView(
                    settingsStore: settingsStore,
                    notetakerManager: notetakerManager,
                    coordinator: coordinator,
                    hotkeyManager: hotkeyManager,
                    localState: localState.notetakerState,
                    scrollState: localState,
                    isDark: isDark
                )
            case 6:
                CustomStylesTabView(
                    settingsStore: settingsStore,
                    secretsStore: secretsStore,
                    hotkeyManager: hotkeyManager,
                    localState: localState.customStylesState,
                    scrollState: localState,
                    isDark: isDark,
                    onOpenAITab: {
                        withAnimation(.easeOut(duration: 0.14)) {
                            navigation.selectedTab = 2
                        }
                    }
                )
            case 7:
                dictionaryTab
            default:
                generalSettingsTab
            }
        }
    }

    private var settingsSearchResultsView: some View {
        let results = filteredSearchItems
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Search Results")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(primaryText)
                    Spacer()
                    Text("↑↓ Navigate • ⏎ Open • Esc Clear")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(secondaryText)
                }
                .padding(.top, 18)

                if results.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 24))
                            .foregroundStyle(secondaryText)
                        Text("No settings match \"\(localState.settingsSearchQuery)\"")
                            .font(.system(size: 13))
                            .foregroundStyle(secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else {
                    VStack(spacing: 8) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { idx, item in
                            let selected = idx == localState.selectedSearchIndex
                            Button {
                                jumpToSearchResult(item)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: item.icon)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(selected ? accentBlue : secondaryText)
                                        .frame(width: 30, height: 30)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(cardFill)
                                        )

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(primaryText)
                                        Text(item.subtitle)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(secondaryText)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    Text(item.tabName)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(selected ? accentFg : secondaryText)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(selected ? accentBlue : cardFill)
                                        )
                                }
                                .padding(12)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(selected ? accentBlue.opacity(isDark ? 0.18 : 0.12) : cardFill)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .strokeBorder(selected ? accentBlue.opacity(0.55) : cardBorder, lineWidth: 1)
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
    }

    // MARK: - General Tab

    private var generalSettingsTab: some View {
        SearchScrollContainer(
            pendingAnchor: $localState.pendingScrollAnchor,
            highlightedAnchor: $localState.highlightedAnchor
        ) {
            VStack(alignment: .leading, spacing: 16) {
                Text("General")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(primaryText)
                    .padding(.top, 18)

                glassSection(title: "Appearance") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("App Theme", systemImage: "paintbrush.fill")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Text("Titlebar button toggles Light/Dark quickly; System follows macOS.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryText)
                            }
                            Spacer()
                            Picker("", selection: $settingsStore.settings.theme) {
                                ForEach(AppTheme.allCases) { theme in
                                    Text(theme.displayName).tag(theme)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 210)
                        }
                        .padding(4)
                        .settingAnchor("theme", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)

                        Divider().opacity(0.35)

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("Accent Color", systemImage: "paintpalette.fill")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Text("Choose monochrome, preset highlights, or any color from the palette.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryText)
                            }
                            Spacer()
                            HStack(spacing: 6) {
                                ForEach(AccentColorPreset.presets) { preset in
                                    let isSelected = settingsStore.settings.accentColorHex.uppercased() == preset.id.uppercased()
                                    let swatchColor = ThemePalette.accentColor(hex: preset.id, isDark: isDark)
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.16)) {
                                            settingsStore.settings.accentColorHex = preset.id
                                        }
                                    } label: {
                                        Circle()
                                            .fill(swatchColor)
                                            .frame(width: 18, height: 18)
                                            .overlay(
                                                Circle()
                                                    .strokeBorder(
                                                        isSelected
                                                            ? (isDark ? Color.white : Color.black)
                                                            : (isDark ? Color.white.opacity(0.25) : Color.black.opacity(0.20)),
                                                        lineWidth: isSelected ? 2 : 1
                                                    )
                                            )
                                            .scaleEffect(isSelected ? 1.12 : 1.0)
                                    }
                                    .buttonStyle(.plain)
                                    .help(preset.name)
                                }

                                ColorPicker(
                                    "",
                                    selection: Binding(
                                        get: { ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark) },
                                        set: { newColor in
                                            if let hex = newColor.toHexString() {
                                                settingsStore.settings.accentColorHex = hex
                                            }
                                        }
                                    ),
                                    supportsOpacity: false
                                )
                                .labelsHidden()
                                .help("Custom Accent Color")
                            }
                        }
                        .padding(4)
                        .settingAnchor("accent_color", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)

                        Divider().opacity(0.35)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Label("Dictation Popup Style", systemImage: "rectangle.compress.vertical")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Spacer()
                                Button("Preview") {
                                    coordinator.previewOverlayStyle()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Show a 3.5-second live preview of the selected popup style")

                                Picker("", selection: $settingsStore.settings.overlayPopupStyle) {
                                    ForEach(OverlayPopupStyle.allCases) { style in
                                        Text(style.shortName).tag(style)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 210)
                            }
                            Text(settingsStore.settings.overlayPopupStyle.explanation)
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryText)
                        }
                        .padding(4)
                        .settingAnchor("popup_style", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)

                        Divider().opacity(0.35)

                        switchRow(
                            title: "Compact Sidebar",
                            subtitle: "Show icon-only navigation rail along the left edge.",
                            isOn: Binding(
                                get: { settingsStore.settings.sidebarCollapsed },
                                set: { collapsed in
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                        settingsStore.settings.sidebarCollapsed = collapsed
                                    }
                                }
                            )
                        )
                        .padding(4)
                        .settingAnchor("compact_sidebar", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)
                    }
                }

                glassSection(title: "Hotkey & Activation") {
                    VStack(alignment: .leading, spacing: 12) {
                        ShortcutCaptureRow(
                            settingsStore: settingsStore,
                            hotkeyManager: hotkeyManager,
                            target: .dictation,
                            title: "Normal Dictation Shortcut (No AI)",
                            subtitle: "Direct speech-to-text keeping original wording. AI Dictation (\(ShortcutDisplay.format(keyCode: settingsStore.settings.aiHotkeyKeyCode, modifiers: settingsStore.settings.aiHotkeyModifiers))) is set in AI.",
                            isDark: isDark
                        )
                        .padding(4)
                        .settingAnchor("dictation_shortcut", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)

                        Divider().opacity(0.35)

                        ShortcutCaptureRow(
                            settingsStore: settingsStore,
                            hotkeyManager: hotkeyManager,
                            target: .pasteLastTranscript,
                            title: "Paste Last Transcript Shortcut",
                            subtitle: "Re-pastes your most recent dictation from WhiteDictate without relying on your system clipboard.",
                            isDark: isDark
                        )
                        .padding(4)
                        .settingAnchor("paste_last_shortcut", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)

                        Divider().opacity(0.35)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Dictation Activation Mode")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Spacer()
                                Picker("", selection: $settingsStore.settings.activationMode) {
                                    ForEach(ActivationMode.allCases) { mode in
                                        Text(mode.displayName).tag(mode)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 240)
                            }
                            Text(settingsStore.settings.activationMode.explanation)
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryText)

                            if settingsStore.settings.activationMode == .holdOrToggle {
                                Divider().opacity(0.35).padding(.vertical, 4)
                                HStack {
                                    Text("Hold Threshold")
                                        .font(.system(size: 13))
                                        .foregroundStyle(primaryText)
                                    Slider(
                                        value: Binding(
                                            get: { Double(settingsStore.settings.holdThresholdMs) },
                                            set: { settingsStore.settings.holdThresholdMs = Int($0) }
                                        ),
                                        in: 150...600,
                                        step: 25
                                    )
                                    Text("\(settingsStore.settings.holdThresholdMs) ms")
                                        .monospacedDigit()
                                        .font(.system(size: 12))
                                        .foregroundStyle(secondaryText)
                                        .frame(width: 54, alignment: .trailing)
                                }
                            }
                        }
                        .padding(4)
                        .settingAnchor("activation_mode", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)
                    }
                }

                glassSection(title: "Audio & Model Memory") {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Active Model")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(primaryText)
                                    Text(modelManager.activeModelDisplayName)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button("Reveal in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([modelManager.activeModelRevealTarget])
                                }
                                .buttonStyle(.bordered)
                                Button("Models") {
                                    navigation.selectedTab = 1
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(accentBlue)
                            }

                            Divider().opacity(0.35)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Text("Unload Model After Use")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(primaryText)

                                    Text(coordinator.isModelCachedInMemory ? "Loaded in RAM" : "Unloaded")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(coordinator.isModelCachedInMemory ? Color(red: 0.25, green: 0.85, blue: 0.50) : secondaryText)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(coordinator.isModelCachedInMemory ? Color.green.opacity(isDark ? 0.18 : 0.12) : cardFill)
                                        )

                                    Spacer()

                                    if coordinator.isModelCachedInMemory {
                                        Button("Unload Now") {
                                            coordinator.unloadCachedModelNow()
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }

                                    Picker("", selection: $settingsStore.settings.modelKeepAlivePolicy) {
                                        ForEach(ModelKeepAlivePolicy.allCases) { policy in
                                            Text(policy.displayName).tag(policy)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 190)
                                }
                                Text(settingsStore.settings.modelKeepAlivePolicy.explanation)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryText)
                            }
                        }
                        .padding(4)
                        .settingAnchor("active_model", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)

                        if modelManager.isActiveModelMultilingual {
                            Divider().opacity(0.35)

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("Dictation Language", systemImage: "globe")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(primaryText)
                                    Text("Auto-Detect or pin a spoken language for this multilingual model.")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(secondaryText)
                                }
                                Spacer()
                                Picker("", selection: $settingsStore.settings.dictationLanguageCode) {
                                    ForEach(DictationLanguageOption.presets) { lang in
                                        Text(lang.name).tag(lang.id)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 210)
                            }
                            .padding(4)
                            .settingAnchor("dictation_language", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)
                        }

                        Divider().opacity(0.35)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("Translate Output To", systemImage: "character.bubble")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Text("Uses on-device Whisper translate for English when AI is Off, or AI for any target language.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryText)
                            }
                            Spacer()
                            Picker("", selection: $settingsStore.settings.translationTargetLanguageCode) {
                                ForEach(DictationLanguageOption.translationTargets) { lang in
                                    Text(lang.name).tag(lang.code)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 210)
                        }
                        .padding(4)
                        .settingAnchor("translation_language", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)

                        Divider().opacity(0.35)

                        HStack {
                            Text("Microphone")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryText)
                            Spacer()
                            Picker(
                                "",
                                selection: Binding(
                                    get: { settingsStore.settings.selectedInputDeviceUID ?? "" },
                                    set: { settingsStore.settings.selectedInputDeviceUID = $0.isEmpty ? nil : $0 }
                                )
                            ) {
                                Text("System Default").tag("")
                                ForEach(localState.inputDevices) { dev in
                                    Text(dev.name).tag(dev.uid)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 240)
                        }
                        .padding(4)
                        .settingAnchor("microphone", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)

                        Divider().opacity(0.35)

                        switchRow(
                            title: "Voice Isolation",
                            subtitle: "Filters constant background noise (fans, AC, hiss) from your microphone before decoding.",
                            isOn: $settingsStore.settings.voiceIsolationEnabled
                        )
                        .padding(4)
                        .settingAnchor("voice_isolation", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)
                    }
                }

                glassSection(title: "Behavior & Delivery") {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("After Dictation Delivery")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Spacer()
                                Picker(
                                    "",
                                    selection: Binding(
                                        get: { settingsStore.settings.deliveryMode },
                                        set: { mode in
                                            settingsStore.settings.deliveryMode = mode
                                            settingsStore.settings.autoPaste = (mode != .copyOnly)
                                        }
                                    )
                                ) {
                                    ForEach(DictationDeliveryMode.allCases) { mode in
                                        Text(mode.displayName).tag(mode)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 240)
                            }
                            Text(settingsStore.settings.deliveryMode.explanation)
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryText)
                        }
                        .padding(4)
                        .settingAnchor("delivery_mode", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)

                        Divider().opacity(0.35)

                        switchRow(
                            title: "Remove Filler Words",
                            subtitle: "Strips spoken fillers like um, uh, and er automatically.",
                            isOn: $settingsStore.settings.removeFillerWords
                        )
                        .padding(4)
                        .settingAnchor("fillers", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)

                        Divider().opacity(0.35)

                        switchRow(
                            title: "Play Subtle Recording Sound Cues",
                            subtitle: "Soft chime when dictation starts and finishes.",
                            isOn: $settingsStore.settings.playRecordingSounds
                        )
                        .padding(4)
                        .settingAnchor("sound_cues", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)

                        Divider().opacity(0.35)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("AI Post-Processing")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Text(aiSummaryLabel)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryText)
                            }
                            Spacer()
                            Button("Configure AI…") {
                                navigation.selectedTab = 2
                            }
                            .buttonStyle(.bordered)
                        }

                        Divider().opacity(0.35)

                        switchRow(
                            title: "Launch at Login",
                            subtitle: "Start WhiteDictate automatically in the menu bar when signing in.",
                            isOn: Binding(
                                get: { settingsStore.settings.launchAtLogin },
                                set: { settingsStore.setLaunchAtLogin($0) }
                            )
                        )
                        .padding(4)
                        .settingAnchor("launch_login", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)
                    }
                }

                glassSection(title: "Recordings & Storage") {
                    VStack(alignment: .leading, spacing: 12) {
                        switchRow(
                            title: "Save WAV Audio Recordings",
                            subtitle: "Keep audio clips alongside Dictations and History entries for playback.",
                            isOn: $settingsStore.settings.saveRecordings
                        )

                        Divider().opacity(0.35)

                        HStack {
                            Button("Reveal Folder") {
                                NSWorkspace.shared.activateFileViewerSelecting([historyStore.recordingsDir])
                            }
                            .buttonStyle(.bordered)

                            Spacer()

                            neutralDestructiveButton(title: "Clear All Recordings", icon: "trash") {
                                let count = historyStore.entries.count
                                localState.pendingDelete = PendingDeleteConfirmation(
                                    title: "Clear All Recordings?",
                                    message: "This will permanently delete all \(count) recording\(count == 1 ? "" : "s"), transcripts, and saved audio files. This cannot be undone.",
                                    confirmLabel: "Clear All"
                                ) {
                                    audioHelper.stop()
                                    historyStore.clearAll()
                                }
                            }
                            .disabled(historyStore.entries.isEmpty)
                            .opacity(historyStore.entries.isEmpty ? 0.45 : 1)
                        }
                    }
                }
                .settingAnchor("recordings_storage", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                glassSection(title: "Onboarding") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Welcome Setup Guide")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryText)
                            Text("Revisit the initial setup for model, shortcuts, AI, and permissions.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryText)
                        }
                        Spacer()
                        Button("Show Welcome Guide") {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                                navigation.welcomeState.step = 0
                                navigation.showWelcome = true
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .settingAnchor("welcome_guide", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                glassSection(title: "Backup & Restore") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Export or Restore Settings & Dictionary")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Text("Includes Custom Words, Voice Snippets, Custom Styles, App Profiles, Hotkeys, Folders, Blacklist, and preferences (API keys are never exported).")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryText)
                            }
                            Spacer()
                            Button("Import…") {
                                importSettingsBackup()
                            }
                            .buttonStyle(.bordered)

                            Button {
                                exportSettingsBackup()
                            } label: {
                                Text("Export Backup…")
                                    .foregroundStyle(accentFg)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accentBlue)
                        }

                        if let msg = localState.backupStatusMessage {
                            Text(msg)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(localState.backupStatusIsError ? Color.orange : Color(red: 0.25, green: 0.85, blue: 0.50))
                        }
                    }
                }
                .settingAnchor("backup_restore", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                glassSection(title: "Privacy, Security & Legal") {
                    VStack(alignment: .leading, spacing: 11) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("Privacy Policy & Risk Notice", systemImage: "lock.shield.fill")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Text(settingsStore.settings.hasAcceptedPrivacyPolicy
                                     ? "Local-first storage (0700/0600), AES-GCM encrypted API keys, AXSecureTextField blocking, HTTPS-verified updates."
                                     : "Review how audio, transcripts, and optional AI keys are handled.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryText)
                            }
                            Spacer()
                            Button("View Policy & Risks…") {
                                localState.showPrivacySheet = true
                            }
                            .buttonStyle(.bordered)
                        }

                        Divider().opacity(0.35)

                        HStack {
                            Button("Reveal App Data Folder") {
                                NSWorkspace.shared.activateFileViewerSelecting([SettingsStore.appSupportURL])
                            }
                            .buttonStyle(.bordered)

                            Spacer()

                            neutralDestructiveButton(title: "Delete History & API Keys", icon: "trash") {
                                localState.showClearAllDataAlert = true
                            }
                        }
                    }
                }
                .settingAnchor("privacy_legal", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                glassSection(title: "Software Updates") {
                    softwareUpdatesContent
                }
                .settingAnchor("updates", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
    }

    // MARK: - Dictionary Tab

    private var dictionaryTab: some View {
        SearchScrollContainer(
            pendingAnchor: $localState.pendingScrollAnchor,
            highlightedAnchor: $localState.highlightedAnchor
        ) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Dictionary")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(primaryText)
                    .padding(.top, 18)

                glassSection(title: "Smart Word Learning") {
                    switchRow(
                        title: "Suggest Custom Words After Manual Edits",
                        subtitle: "Watches pasted text briefly for spelling fixes on names, acronyms, or rare terms and offers a subtle one-click Add pill.",
                        isOn: $settingsStore.settings.autoSuggestCustomWordsOnEdit
                    )
                }
                .settingAnchor("auto_learn_words", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                glassSection(title: "Custom Words") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Add names, technical terms, or acronyms. Applied to live dictation (fuzzy correction) and file transcription (phrase boosting).")
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryText)

                        HStack(spacing: 8) {
                            TextField("e.g. Anbu, WhiteDictate, Kubernetes…", text: $localState.newCustomWord)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.65))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(cardBorder, lineWidth: 1)
                                        )
                                )
                                .onSubmit { addCustomWord() }

                            Button {
                                addCustomWord()
                            } label: {
                                Label("Add", systemImage: "plus")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(accentFg)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accentBlue)
                            .disabled(localState.newCustomWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if !settingsStore.settings.customWords.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(settingsStore.settings.customWords, id: \.self) { word in
                                        HStack(spacing: 5) {
                                            Text(word)
                                                .font(.system(size: 11.5, weight: .medium))
                                                .foregroundStyle(primaryText)
                                            Button {
                                                withAnimation(.easeOut(duration: 0.14)) {
                                                    settingsStore.settings.customWords.removeAll { $0 == word }
                                                }
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 9, weight: .bold))
                                                    .foregroundStyle(secondaryText)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(accentBlue.opacity(isDark ? 0.22 : 0.14))
                                                .overlay(
                                                    Capsule(style: .continuous)
                                                        .strokeBorder(accentBlue.opacity(0.40), lineWidth: 1)
                                                )
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                .settingAnchor("custom_words", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                glassSection(title: "Voice Snippets (Text Expanders)") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Speak a trigger phrase anywhere in dictation to expand it automatically (works in Normal & AI Dictation).")
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryText)

                        HStack(spacing: 8) {
                            TextField("Trigger (e.g. my email)", text: $localState.newSnippetTrigger)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(width: 170)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.65))
                                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                                )

                            TextField("Expands to (e.g. anbu@example.com)", text: $localState.newSnippetExpansion)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.65))
                                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                                )
                                .onSubmit { addVoiceSnippet() }

                            Button {
                                addVoiceSnippet()
                            } label: {
                                Label("Add", systemImage: "plus")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(accentFg)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accentBlue)
                            .disabled(
                                localState.newSnippetTrigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    || localState.newSnippetExpansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            )
                        }

                        if !settingsStore.settings.voiceSnippets.isEmpty {
                            VStack(spacing: 6) {
                                ForEach(settingsStore.settings.voiceSnippets) { snippet in
                                    HStack(spacing: 8) {
                                        Text("\"\(snippet.trigger)\"")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(snippet.isEnabled ? primaryText : secondaryText)

                                        Image(systemName: "arrow.right")
                                            .font(.system(size: 10))
                                            .foregroundStyle(secondaryText)

                                        Text(snippet.expansion)
                                            .font(.system(size: 12))
                                            .foregroundStyle(snippet.isEnabled ? primaryText.opacity(0.85) : secondaryText)
                                            .lineLimit(1)
                                            .truncationMode(.tail)

                                        Spacer()

                                        Toggle(
                                            "",
                                            isOn: Binding(
                                                get: { snippet.isEnabled },
                                                set: { enabled in
                                                    withAnimation(.easeInOut(duration: 0.16)) {
                                                        if let idx = settingsStore.settings.voiceSnippets.firstIndex(where: { $0.id == snippet.id }) {
                                                            settingsStore.settings.voiceSnippets[idx].isEnabled = enabled
                                                        }
                                                    }
                                                }
                                            )
                                        )
                                        .labelsHidden()
                                        .toggleStyle(.switch)
                                        .controlSize(.small)

                                        neutralDestructiveButton(title: nil, icon: "trash") {
                                            withAnimation(.easeOut(duration: 0.14)) {
                                                settingsStore.settings.voiceSnippets.removeAll { $0.id == snippet.id }
                                            }
                                        }
                                        .help("Delete snippet")
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(isDark ? Color.white.opacity(0.04) : Color.white.opacity(0.45))
                                    )
                                }
                            }
                        }
                    }
                }
                .settingAnchor("voice_snippets", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
    }

    private func switchRow(title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(primaryText)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)
                }
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .animation(.easeInOut(duration: 0.16), value: isOn.wrappedValue)
    }

    private func neutralDestructiveButton(title: String?, icon: String, action: @escaping () -> Void) -> some View {
        let destructiveRed = isDark ? Color(red: 0.96, green: 0.40, blue: 0.40) : Color(red: 0.80, green: 0.18, blue: 0.18)
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                if let title {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .foregroundStyle(destructiveRed)
            .padding(.horizontal, title == nil ? 8 : 11)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(cardBorder, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var softwareUpdatesContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("WhiteDictate v\(updateManager.currentVersion)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text(updateStatusSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(updateStatusColor)
                }

                Spacer()

                switch updateManager.status {
                case .checking:
                    ProgressView().controlSize(.small)
                case .downloading(let pct, _):
                    ProgressView(value: pct)
                        .frame(width: 90)
                        .tint(accentBlue)
                case .installing:
                    ProgressView().controlSize(.small)
                case .available:
                    Button {
                        updateManager.installAvailableUpdate()
                    } label: {
                        Text("Install & Relaunch")
                            .foregroundStyle(accentFg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentBlue)
                default:
                    Button {
                        updateManager.checkForUpdates(userInitiated: true)
                    } label: {
                        Text("Check for Updates")
                            .foregroundStyle(accentFg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentBlue)
                }
            }

            if case .available(let info) = updateManager.status, !info.releaseNotes.isEmpty {
                Text(info.releaseNotes)
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryText)
                    .lineLimit(4)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(cardFill)
                    )
            }

            Divider().opacity(0.35)

            switchRow(
                title: "Automatically Check for Updates",
                subtitle: "Checks periodically in the background without auto-installing.",
                isOn: $settingsStore.settings.autoUpdateEnabled
            )
        }
    }

    private var updateStatusSubtitle: String {
        switch updateManager.status {
        case .idle:
            return "Updates are delivered from GitHub Releases"
        case .checking:
            return "Checking GitHub Releases…"
        case .upToDate:
            return "You are on the latest version"
        case .available(let info):
            return "Version \(info.version) is available"
        case .downloading(_, let info):
            return "Downloading v\(info.version)…"
        case .installing(let info):
            return "Installing v\(info.version) and restarting…"
        case .error(let msg):
            return msg
        }
    }

    private var updateStatusColor: Color {
        switch updateManager.status {
        case .upToDate: return Color(red: 0.25, green: 0.85, blue: 0.50)
        case .available, .downloading, .installing: return accentBlue
        case .error: return Color(red: 0.96, green: 0.36, blue: 0.36)
        case .idle, .checking: return secondaryText
        }
    }

    // MARK: - Models Tab

    private var modelsTab: some View {
        SearchScrollContainer(
            pendingAnchor: $localState.pendingScrollAnchor,
            highlightedAnchor: $localState.highlightedAnchor
        ) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Models")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(primaryText)
                    Spacer()
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([modelManager.modelsDir])
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 18)
                .settingAnchor("models_manage", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 10)

                if let err = modelManager.lastError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundStyle(primaryText)
                        Spacer()
                        Button("Dismiss") {
                            modelManager.lastError = nil
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accentBlue)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(isDark ? 0.18 : 0.12))
                    )
                }

                // Multilingual Language Selection when active model supports multiple languages
                if modelManager.isActiveModelMultilingual {
                    glassSection(title: "Dictation Language") {
                        HStack(spacing: 12) {
                            Image(systemName: "globe")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(accentBlue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Spoken Language")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Text("Choose Auto-Detect or pin a specific language for \(modelManager.activeModelDisplayName).")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryText)
                            }
                            Spacer()
                            Picker("", selection: $settingsStore.settings.dictationLanguageCode) {
                                ForEach(DictationLanguageOption.presets) { lang in
                                    Text(lang.name).tag(lang.id)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 210)
                        }
                    }
                }

                // Section 1: Installed & Built-in Models
                let installedModels = modelManager.installedCatalogModels
                let customModels = modelManager.installedCustomModels

                VStack(alignment: .leading, spacing: 8) {
                    Text("INSTALLED (\(installedModels.count + customModels.count))")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(Color(red: 0.25, green: 0.85, blue: 0.50))
                        .padding(.leading, 4)

                    if installedModels.isEmpty && customModels.isEmpty && !modelManager.isAppleSpeechActive {
                        Text("No local .gguf models downloaded. Install a model below or activate Apple Built-in Speech.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(secondaryText)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(cardFill)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(cardBorder, lineWidth: 1)
                                    )
                            )
                    } else {
                        ForEach(installedModels) { model in
                            catalogModelCard(model, isInstalled: true)
                        }
                        ForEach(customModels) { custom in
                            installedCustomModelCard(custom)
                        }
                    }
                }

                // Built-in macOS Speech
                VStack(alignment: .leading, spacing: 8) {
                    Text("MACOS BUILT-IN")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(secondaryText)
                        .padding(.leading, 4)

                    let appleActive = modelManager.isAppleSpeechActive
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text("Apple Built-in Speech (macOS)")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(primaryText)
                                pillBadge("No Download", fill: cardFill, text: secondaryText)
                                pillBadge("Multilingual", fill: cardFill, text: secondaryText)
                                if appleActive {
                                    pillBadge("Active", fill: Color.green.opacity(0.22), text: Color(red: 0.25, green: 0.85, blue: 0.50))
                                }
                            }
                            Text("Uses Apple's native Speech framework built into macOS. Uses zero disk space.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryText)
                        }

                        Spacer()

                        if !appleActive {
                            Button("Use Built-in") {
                                modelManager.activateAppleSpeech()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accentBlue)
                            .controlSize(.small)
                        }
                    }
                    .padding(13)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(cardFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(appleActive ? accentBlue.opacity(0.65) : cardBorder, lineWidth: appleActive ? 1.4 : 1)
                            )
                    )
                    .settingAnchor("apple_speech", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)
                }

                // Section 2: Available to Download
                let availableModels = modelManager.availableCatalogModels
                if !availableModels.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("AVAILABLE TO DOWNLOAD (\(availableModels.count))")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(secondaryText)
                            .padding(.leading, 4)

                        ForEach(availableModels) { model in
                            catalogModelCard(model, isInstalled: false)
                        }
                    }
                }

                // Section 3: Speaker Diarizer (Sortformer v2.1)
                VStack(alignment: .leading, spacing: 8) {
                    Text("SPEAKER DIARIZATION (MEETINGS & FILES)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(secondaryText)
                        .padding(.leading, 4)

                    diarizerModelCard
                }

                // Section 4: Custom Model
                VStack(alignment: .leading, spacing: 8) {
                    Text("CUSTOM MODEL")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(secondaryText)
                        .padding(.leading, 4)

                    customModelCard
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
    }

    private func catalogModelCard(_ model: DictationModelInfo, isInstalled: Bool) -> some View {
        let active = modelManager.isActive(model)
        let download = modelManager.activeDownloads[model.id]

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text(model.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(primaryText)

                if model.isRecommended {
                    pillBadge("Recommended", fill: accentBlue.opacity(0.18), text: primaryText)
                }

                pillBadge(model.languageSummary, fill: cardFill, text: secondaryText)

                if active {
                    pillBadge("Active", fill: Color.green.opacity(0.22), text: Color(red: 0.25, green: 0.85, blue: 0.50))
                } else if isInstalled {
                    pillBadge("Installed", fill: cardFill, text: secondaryText)
                }

                Spacer()

                if download != nil {
                    Button("Cancel") {
                        modelManager.cancelDownload(id: model.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else if isInstalled {
                    HStack(spacing: 8) {
                        if !active {
                            Button {
                                modelManager.activateModel(model)
                            } label: {
                                Text("Use")
                                    .foregroundStyle(accentFg)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accentBlue)
                            .controlSize(.small)
                        }
                        neutralDestructiveButton(title: nil, icon: "trash") {
                            modelManager.deleteModel(model)
                        }
                        .controlSize(.small)
                    }
                } else {
                    Button {
                        modelManager.downloadModel(model)
                    } label: {
                        Label("Install", systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accentFg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentBlue)
                    .controlSize(.small)
                }
            }

            if let dl = download {
                HStack(spacing: 10) {
                    ProgressView(value: dl.fractionCompleted)
                        .tint(accentBlue)
                    Text("\(Int(dl.fractionCompleted * 100))%")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(accentBlue)
                }
            }

            HStack(spacing: 20) {
                percentMetric(title: "Speed", percent: model.speedPercent)
                percentMetric(title: "Accuracy", percent: model.accuracyPercent)
                sizeMetric(model.formattedSize)
                Spacer()
            }
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isInstalled ? cardFill : cardFill.opacity(0.55))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(active ? accentBlue.opacity(0.65) : cardBorder, lineWidth: active ? 1.4 : 1)
                )
        )
    }

    private func installedCustomModelCard(_ custom: InstalledCustomModel) -> some View {
        let active = settingsStore.settings.modelPath == custom.url.path
        return HStack(spacing: 8) {
            Text(custom.name)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(primaryText)

            pillBadge("Custom", fill: accentBlue.opacity(0.18), text: accentBlue)
            pillBadge(custom.formattedSize, fill: cardFill, text: secondaryText)

            if active {
                pillBadge("Active", fill: Color.green.opacity(0.22), text: Color(red: 0.25, green: 0.85, blue: 0.50))
            }

            Spacer()

            if !active {
                Button("Use") {
                    modelManager.activateCustomFile(custom.url)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentBlue)
                .controlSize(.small)
            }

            neutralDestructiveButton(title: nil, icon: "trash") {
                modelManager.deleteCustomModel(custom)
            }
            .controlSize(.small)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(active ? accentBlue.opacity(0.65) : cardBorder, lineWidth: active ? 1.4 : 1)
                )
        )
    }

    private var customModelCard: some View {
        let customDL = modelManager.activeDownloads["custom-url"]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Custom GGUF")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(primaryText)
                Spacer()
                Button {
                    chooseCustomModelFile()
                } label: {
                    Label("Choose .gguf…", systemImage: "folder")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                TextField("https://huggingface.co/.../model.gguf", text: $localState.customURLText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.65))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(cardBorder, lineWidth: 1)
                            )
                    )

                if customDL != nil {
                    Button("Cancel") {
                        modelManager.cancelDownload(id: "custom-url")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button("Download") {
                        modelManager.downloadCustomURL(localState.customURLText)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentBlue)
                    .controlSize(.small)
                    .disabled(localState.customURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if let dl = customDL {
                ProgressView(value: dl.fractionCompleted)
                    .tint(accentBlue)
            }
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(cardBorder, lineWidth: 1)
                )
        )
    }

    private var diarizerModelCard: some View {
        let info = DiarizationModelInfo.sortformer
        let installed = modelManager.isDiarizerInstalled
        let dl = modelManager.activeDownloads[info.id]

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text(info.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(primaryText)

                pillBadge("Up to 4 Speakers", fill: cardFill, text: secondaryText)

                if installed {
                    pillBadge("Installed", fill: Color.green.opacity(0.20), text: Color(red: 0.25, green: 0.85, blue: 0.50))
                }

                Spacer()

                if let dl {
                    Text("\(Int(dl.fractionCompleted * 100))%")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(accentBlue)
                    Button("Cancel") {
                        modelManager.cancelDownload(id: info.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else if installed {
                    neutralDestructiveButton(title: "Delete", icon: "trash") {
                        modelManager.deleteDiarizer()
                    }
                } else {
                    Button {
                        modelManager.downloadDiarizer()
                    } label: {
                        Label("Download", systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accentFg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentBlue)
                    .controlSize(.small)
                }
            }

            Text(info.summary)
                .font(.system(size: 11.5))
                .foregroundStyle(secondaryText)

            HStack(spacing: 14) {
                sizeMetric(info.formattedSize)
                Spacer()
            }

            if let dl {
                ProgressView(value: dl.fractionCompleted)
                    .tint(accentBlue)
            }
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(cardBorder, lineWidth: 1)
                )
        )
    }

    private func pillBadge(_ title: String, fill: Color, text: Color) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(text)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(fill)
            )
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    private func sizeMetric(_ sizeText: String) -> some View {
        HStack(spacing: 6) {
            Text("Size")
                .font(.system(size: 11))
                .foregroundStyle(secondaryText)
            Text(sizeText)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(primaryText)
        }
    }

    private func percentMetric(title: String, percent: Int) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(secondaryText)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(secondaryText.opacity(0.20))
                    .frame(width: 72, height: 6)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(accentBlue)
                    .frame(width: 72.0 * CGFloat(max(0, min(100, percent))) / 100.0, height: 6)
            }

            Text("\(percent)%")
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(primaryText)
        }
    }

    private func glassSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(secondaryText)
                .padding(.leading, 4)

            content()
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(cardBorder, lineWidth: 1)
                        )
                )
        }
    }

    // MARK: - Transcribe File Tab

    private var transcribeFileTab: some View {
        SearchScrollContainer(
            pendingAnchor: $localState.pendingScrollAnchor,
            highlightedAnchor: $localState.highlightedAnchor
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Transcribe Audio & Video")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(primaryText)
                    Spacer()
                    Picker("Context", selection: Binding(
                        get: { localState.selectedFileCategory?.rawValue ?? "auto" },
                        set: { raw in
                            localState.selectedFileCategory = TranscriptCategory(rawValue: raw)
                        }
                    )) {
                        Text("Auto-Detect Context").tag("auto")
                        Text("Voice Memo").tag(TranscriptCategory.voiceMemo.rawValue)
                        Text("Interview").tag(TranscriptCategory.interview.rawValue)
                        Text("Lecture").tag(TranscriptCategory.lecture.rawValue)
                        Text("Subtitles").tag(TranscriptCategory.subtitles.rawValue)
                    }
                    .labelsHidden()
                    .frame(width: 158)

                    Toggle("Timestamps", isOn: $settingsStore.settings.fileIncludeTimestamps)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.top, 18)

                VStack(spacing: 10) {
                    Image(systemName: fileTranscriber.isTranscribing ? "waveform.circle.fill" : "arrow.up.doc.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(accentBlue)

                    if let url = fileTranscriber.selectedFileURL {
                        Text(url.lastPathComponent)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(primaryText)
                    } else {
                        Text("Drop 1 or multiple audio/video files here")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(primaryText)
                    }

                    Text("Batch Queue supports WAV, M4A, MP3, AAC, FLAC, OGG, MOV, MP4")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)

                    HStack(spacing: 10) {
                        Button {
                            chooseAudioFile()
                        } label: {
                            Label("Choose Files…", systemImage: "folder")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(accentFg)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accentBlue)

                        if fileTranscriber.isTranscribing {
                            Button("Cancel Current") {
                                fileTranscriber.cancel()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(18)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(localState.isDropTargeted ? accentBlue.opacity(0.16) : cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    localState.isDropTargeted ? accentBlue : cardBorder,
                                    style: StrokeStyle(lineWidth: 1.4, dash: [6, 4])
                                )
                        )
                )
                .onDrop(of: [.fileURL], isTargeted: $localState.isDropTargeted) { providers in
                    handleFileDrop(providers)
                }
                .settingAnchor("transcribe_file", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 14)

                // Batch Queue List
                if !fileTranscriber.queue.isEmpty {
                    glassSection(title: "Batch Queue (\(fileTranscriber.queue.count))") {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Files process sequentially one after another. Click any item to view or export.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(secondaryText)
                                Spacer()
                                Button("Clear Finished") {
                                    fileTranscriber.clearFinishedQueueItems()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }

                            ForEach(fileTranscriber.queue) { qItem in
                                let selected = (fileTranscriber.selectedQueueItemID == qItem.id)
                                Button {
                                    fileTranscriber.selectQueueItem(qItem)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: qItem.status == .completed ? "checkmark.circle.fill" : (qItem.status == .failed ? "exclamationmark.triangle.fill" : (qItem.status == .transcribing ? "waveform" : "clock")))
                                            .font(.system(size: 12))
                                            .foregroundStyle(qItem.status == .completed ? Color(red: 0.25, green: 0.85, blue: 0.50) : (qItem.status == .failed ? .red : accentBlue))
                                        Text(qItem.fileName)
                                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                            .foregroundStyle(primaryText)
                                            .lineLimit(1)
                                        if qItem.isFromWatchFolder {
                                            pillBadge("Watch Folder", fill: cardFill, text: secondaryText)
                                        }
                                        Spacer()
                                        Text(qItem.status == .transcribing ? "\(Int(qItem.progress * 100))%" : qItem.status.rawValue)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(secondaryText)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? accentBlue.opacity(0.14) : Color.clear))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Watch Folder Auto-Transcription
                glassSection(title: "Watch Folder Auto-Transcription") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Automatically Transcribe New Audio Files")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Text("Any .m4a, .mp3, or .wav dropped into the watched folder saves a .md transcript beside it.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(secondaryText)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { settingsStore.settings.watchFolderEnabled },
                                set: { newVal in
                                    settingsStore.settings.watchFolderEnabled = newVal
                                    watchFolderService.refreshWatcherState()
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }

                        HStack(spacing: 8) {
                            Image(systemName: watchFolderService.isWatching ? "folder.fill.badge.gearshape" : "folder")
                                .foregroundStyle(watchFolderService.isWatching ? Color(red: 0.25, green: 0.85, blue: 0.50) : secondaryText)
                            Text(settingsStore.settings.watchFolderPath.isEmpty ? "No watch folder selected" : settingsStore.settings.watchFolderPath)
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if !settingsStore.settings.watchFolderPath.isEmpty {
                                Button("Scan Existing") {
                                    watchFolderService.scanExistingNow()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Button {
                                watchFolderService.chooseWatchFolder()
                            } label: {
                                Text(settingsStore.settings.watchFolderPath.isEmpty ? "Choose Folder…" : "Change…")
                                    .foregroundStyle(accentFg)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accentBlue)
                            .controlSize(.small)
                        }
                    }
                }
                .settingAnchor("watch_folder", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                if fileTranscriber.isTranscribing || fileTranscriber.progress > 0 {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(fileTranscriber.statusMessage)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(secondaryText)
                            Spacer()
                            Text("\(Int(fileTranscriber.progress * 100))%")
                                .font(.system(size: 11.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(accentBlue)
                        }
                        ProgressView(value: fileTranscriber.progress)
                            .tint(accentBlue)
                    }
                }

                if let err = fileTranscriber.errorMessage {
                    Text(err)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.red)
                }

                // Inline speaker rename chips if diarization identified speakers
                let spkIDs = Set(fileTranscriber.segments.map(\.speakerID).filter { $0 > 0 }).sorted()
                if !spkIDs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text("Speakers:")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(secondaryText)
                            ForEach(spkIDs, id: \.self) { spkID in
                                if localState.editingFileSpeakerID == spkID {
                                    HStack(spacing: 4) {
                                        TextField("Name", text: $localState.editingFileSpeakerDraft)
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 100)
                                            .onSubmit {
                                                fileTranscriber.renameSpeaker(id: spkID, to: localState.editingFileSpeakerDraft)
                                                localState.editingFileSpeakerID = nil
                                            }
                                        Button("OK") {
                                            fileTranscriber.renameSpeaker(id: spkID, to: localState.editingFileSpeakerDraft)
                                            localState.editingFileSpeakerID = nil
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.mini)
                                    }
                                } else {
                                    Button {
                                        localState.editingFileSpeakerDraft = fileTranscriber.speakerNames[spkID] ?? ""
                                        localState.editingFileSpeakerID = spkID
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(TranscriptFormatter.speakerLabel(for: spkID, customNames: fileTranscriber.speakerNames))
                                                .font(.system(size: 11, weight: .medium))
                                            Image(systemName: "pencil")
                                                .font(.system(size: 9))
                                                .foregroundStyle(secondaryText)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Capsule(style: .continuous).fill(cardFill))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Text("Transcript")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(secondaryText)
                        Spacer()
                        if !fileTranscriber.transcript.isEmpty {
                            if let activeItem = fileTranscriber.activeOrSelectedItem,
                               let docID = activeItem.documentID,
                               let doc = documentStore.document(forID: docID) {
                                Button {
                                    localState.activeReaderDocument = doc
                                } label: {
                                    Label("Open Reader", systemImage: "doc.richtext")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(accentFg)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(accentBlue)
                                .controlSize(.small)
                            }

                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(fileTranscriber.transcript, forType: .string)
                                localState.copiedTranscript = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                    localState.copiedTranscript = false
                                }
                            } label: {
                                Label(
                                    localState.copiedTranscript ? "Copied" : "Copy",
                                    systemImage: localState.copiedTranscript ? "checkmark" : "doc.on.doc"
                                )
                                .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Menu("Export ▾") {
                                ForEach(TranscriptExportFormat.allCases) { fmt in
                                    Button(fmt.descriptionName) {
                                        exportActiveFileTranscript(format: fmt)
                                    }
                                }
                            }
                            .menuStyle(.borderedButton)
                            .controlSize(.small)
                        }
                    }
                    .settingAnchor("subtitle_export", highlightedID: localState.highlightedAnchor, accent: accentBlue, cornerRadius: 8)

                    ScrollView {
                        Text(fileTranscriber.transcript.isEmpty ? "Transcribed text will appear here…" : fileTranscriber.transcript)
                            .font(.system(size: 13))
                            .foregroundStyle(fileTranscriber.transcript.isEmpty ? secondaryText : primaryText)
                            .lineSpacing(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(minHeight: 150)
                }
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(cardBorder, lineWidth: 1)
                        )
                )
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
    }

    // MARK: - History Tab

    private var historyTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("History")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(primaryText)
                Spacer()
                neutralDestructiveButton(title: "Clear All", icon: "trash") {
                    let count = historyStore.entries.count
                    localState.pendingDelete = PendingDeleteConfirmation(
                        title: "Clear Entire History?",
                        message: "This will permanently delete all \(count) transcript\(count == 1 ? "" : "s") and saved audio files from History. This cannot be undone.",
                        confirmLabel: "Clear All"
                    ) {
                        audioHelper.stop()
                        historyStore.clearAll()
                    }
                }
                .disabled(historyStore.entries.isEmpty)
                .opacity(historyStore.entries.isEmpty ? 0.45 : 1)
            }
            .padding(.top, 18)

            HStack(spacing: 8) {
                usageStatCard(
                    title: "Recordings",
                    value: "\(historyStore.usageStats.totalRecordings)",
                    icon: "mic.fill"
                )
                usageStatCard(
                    title: "Words Dictated",
                    value: historyStore.usageStats.totalWords.formatted(),
                    icon: "text.word.spacing"
                )
                usageStatCard(
                    title: "Speaking Time",
                    value: historyStore.usageStats.formattedDuration,
                    icon: "clock.fill"
                )
                usageStatCard(
                    title: "Avg Speed",
                    value: historyStore.usageStats.averageWPM > 0 ? "\(historyStore.usageStats.averageWPM) WPM" : "—",
                    icon: "gauge.medium"
                )
                usageStatCard(
                    title: "Time Saved",
                    value: historyStore.usageStats.formattedTimeSaved,
                    icon: "bolt.fill"
                )
            }

            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(secondaryText)
                TextField("Search transcriptions…", text: $localState.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                if !localState.searchText.isEmpty {
                    Button {
                        localState.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(cardBorder, lineWidth: 1)
                    )
            )

            let q = localState.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let filtered = historyStore.entries.filter { entry in
                if q.isEmpty { return true }
                return entry.finalText.localizedCaseInsensitiveContains(q)
                    || entry.rawText.localizedCaseInsensitiveContains(q)
                    || entry.sourceKind.displayName.localizedCaseInsensitiveContains(q)
                    || (entry.fileName?.localizedCaseInsensitiveContains(q) ?? false)
            }
            let orderedHistoryIDs = filtered.map(\.id)
            let selHistCount = localState.historyMultiSelect.selectedIDs.count

            if !filtered.isEmpty {
                HStack(spacing: 8) {
                    if selHistCount > 0 {
                        Menu("Move to Folder") {
                            Button("Unfiled") {
                                historyStore.moveEntries(ids: localState.historyMultiSelect.selectedIDs, toFolderID: nil)
                                localState.historyMultiSelect.clear()
                            }
                            ForEach(documentStore.folders) { folder in
                                Button(folder.name) {
                                    historyStore.moveEntries(ids: localState.historyMultiSelect.selectedIDs, toFolderID: folder.id)
                                    localState.historyMultiSelect.clear()
                                }
                            }
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)

                        Button("Delete (\(selHistCount))", role: .destructive) {
                            let selectedIDs = localState.historyMultiSelect.selectedIDs
                            let count = selectedIDs.count
                            localState.pendingDelete = PendingDeleteConfirmation(
                                title: "Delete \(count) History Item\(count == 1 ? "" : "s")?",
                                message: "The selected transcript\(count == 1 ? "" : "s") and saved audio recording\(count == 1 ? "" : "s") will be permanently deleted.",
                                confirmLabel: "Delete"
                            ) {
                                if let playing = audioHelper.playingEntryID, selectedIDs.contains(playing) {
                                    audioHelper.stop()
                                }
                                historyStore.deleteEntries(ids: selectedIDs)
                                localState.historyMultiSelect.clear()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Clear") { localState.historyMultiSelect.clear() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryText)
                    } else {
                        Button("Select All") { localState.historyMultiSelect.selectAll(orderedHistoryIDs) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    Spacer()
                }
            }

            if let histErr = localState.historyAIError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(histErr)
                        .font(.system(size: 12))
                        .foregroundStyle(primaryText)
                    Spacer()
                    Button("Dismiss") { localState.historyAIError = nil }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.orange.opacity(isDark ? 0.15 : 0.10))
                )
            }

            if filtered.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.system(size: 26))
                        .foregroundStyle(secondaryText)
                    Text("No transcriptions yet")
                        .font(.system(size: 13))
                        .foregroundStyle(secondaryText)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered) { entry in
                            let checked = localState.historyMultiSelect.selectedIDs.contains(entry.id)
                            HStack(alignment: .top, spacing: 10) {
                                Button {
                                    localState.historyMultiSelect.toggle(id: entry.id, orderedIDs: orderedHistoryIDs)
                                } label: {
                                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(checked ? accentBlue : secondaryText)
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Click to select • Shift+Click to select range")

                                Button {
                                    openHistoryEntryInRespectiveTab(entry)
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 6) {
                                            Label(entry.sourceKind.displayName, systemImage: entry.sourceKind.systemImage)
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(accentBlue)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(accentBlue.opacity(isDark ? 0.16 : 0.11)))

                                            if let fID = entry.folderID,
                                               let folder = documentStore.folders.first(where: { $0.id == fID }) {
                                                Label(folder.name, systemImage: "folder")
                                                    .font(.system(size: 10, weight: .medium))
                                                    .foregroundStyle(secondaryText)
                                            }
                                        }

                                        let rowDisplay = historyRowDisplay(for: entry)
                                        if let cleanTitle = rowDisplay.title, !cleanTitle.isEmpty {
                                            Text(cleanTitle)
                                                .font(.system(size: 13.5, weight: .semibold))
                                                .foregroundStyle(primaryText)
                                                .lineLimit(1)
                                        }
                                        if !rowDisplay.preview.isEmpty {
                                            Text(rowDisplay.preview)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(rowDisplay.title != nil ? secondaryText : primaryText)
                                                .lineLimit(rowDisplay.title != nil ? 2 : 3)
                                                .multilineTextAlignment(.leading)
                                        }

                                        HStack(spacing: 8) {
                                            Text(entry.timestamp.formatted(date: .abbreviated, time: .shortened))
                                            Text("•")
                                            Text(String(format: "%.1fs", Double(entry.durationMs) / 1000.0))
                                        }
                                        .font(.system(size: 11))
                                        .foregroundStyle(secondaryText)

                                        if audioHelper.playingEntryID == entry.id {
                                            HStack(spacing: 8) {
                                                Text(audioHelper.currentTimeText)
                                                    .font(.system(size: 10.5, design: .monospaced))
                                                    .foregroundStyle(secondaryText)
                                                Slider(
                                                    value: Binding(
                                                        get: { audioHelper.playbackProgress },
                                                        set: { audioHelper.seek(toFraction: $0) }
                                                    ),
                                                    in: 0...1
                                                )
                                                .tint(accentBlue)
                                                Text(audioHelper.totalTimeText)
                                                    .font(.system(size: 10.5, design: .monospaced))
                                                    .foregroundStyle(secondaryText)
                                            }
                                            .padding(.top, 2)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                HStack(spacing: 8) {
                                    if let url = resolvedPlaybackURL(for: entry) {
                                        Button {
                                            audioHelper.togglePlayback(entryID: entry.id, url: url)
                                        } label: {
                                            Image(systemName: audioHelper.playingEntryID == entry.id ? "stop.circle.fill" : "play.circle")
                                                .font(.system(size: 17, weight: .medium))
                                                .foregroundStyle(accentBlue)
                                                .frame(width: 34, height: 34)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                        .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                                                )
                                        }
                                        .buttonStyle(.plain)
                                        .help(audioHelper.playingEntryID == entry.id ? "Stop playback" : "Play recording")
                                    }

                                    Button {
                                        localState.activeReaderDocument = documentStore.documentOrFallback(from: entry, historyStore: historyStore)
                                    } label: {
                                        Image(systemName: "doc.richtext")
                                            .font(.system(size: 14.5, weight: .medium))
                                            .foregroundStyle(secondaryText)
                                            .frame(width: 34, height: 34)
                                            .background(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .help("Open in Rich Transcript Reader")

                                    Button {
                                        polishHistoryEntry(entry)
                                    } label: {
                                        Group {
                                            if localState.polishingEntryID == entry.id {
                                                ProgressView().controlSize(.small)
                                            } else {
                                                Image(systemName: "sparkles")
                                                    .font(.system(size: 15, weight: .medium))
                                                    .foregroundStyle(AIPostProcessor.isProviderReady(settings: settingsStore.settings, secrets: secretsStore) ? accentBlue : secondaryText)
                                            }
                                        }
                                        .frame(width: 34, height: 34)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(localState.polishingEntryID != nil)
                                    .help("Polish with AI & Copy")

                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(entry.finalText, forType: .string)
                                        localState.copiedHistoryEntryID = entry.id
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                            if localState.copiedHistoryEntryID == entry.id {
                                                localState.copiedHistoryEntryID = nil
                                            }
                                        }
                                    } label: {
                                        let isCopied = localState.copiedHistoryEntryID == entry.id
                                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                            .font(.system(size: 15.5, weight: .semibold))
                                            .foregroundStyle(isCopied ? Color(red: 0.25, green: 0.85, blue: 0.50) : secondaryText)
                                            .frame(width: 34, height: 34)
                                            .background(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .help("Copy")

                                    Button {
                                        localState.pendingDelete = PendingDeleteConfirmation(
                                            title: "Delete Recording?",
                                            message: "This will permanently delete this transcript and any saved audio clip from your Mac.",
                                            confirmLabel: "Delete"
                                        ) {
                                            if audioHelper.playingEntryID == entry.id {
                                                audioHelper.stop()
                                            }
                                            historyStore.deleteEntry(entry)
                                        }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 15.5, weight: .medium))
                                            .foregroundStyle(.red.opacity(0.85))
                                            .frame(width: 34, height: 34)
                                            .background(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .fill(Color.red.opacity(isDark ? 0.12 : 0.08))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .help("Delete")
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(cardFill)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .strokeBorder(cardBorder, lineWidth: 1)
                                    )
                            )
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 12)
    }

    // MARK: - Helpers

    private func usageStatCard(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accentBlue)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(accentBlue.opacity(0.14)))
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 14.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(primaryText)
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(cardFill)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
        )
    }

    private func addVoiceSnippet() {
        let trigger = localState.newSnippetTrigger.trimmingCharacters(in: .whitespacesAndNewlines)
        let expansion = localState.newSnippetExpansion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trigger.isEmpty, !expansion.isEmpty else { return }

        if let existingIdx = settingsStore.settings.voiceSnippets.firstIndex(where: {
            $0.trigger.caseInsensitiveCompare(trigger) == .orderedSame
        }) {
            settingsStore.settings.voiceSnippets[existingIdx].expansion = expansion
            settingsStore.settings.voiceSnippets[existingIdx].isEnabled = true
        } else {
            settingsStore.settings.voiceSnippets.append(VoiceSnippet(trigger: trigger, expansion: expansion))
        }
        localState.newSnippetTrigger = ""
        localState.newSnippetExpansion = ""
    }

    private func polishHistoryEntry(_ entry: TranscriptionEntry) {
        let settings = settingsStore.settings
        guard AIPostProcessor.isProviderReady(settings: settings, secrets: secretsStore) else {
            localState.historyAIError = settings.aiProvider == .off
                ? "Select an AI provider in the AI tab first."
                : "Configure \(settings.aiProvider.displayName) in the AI tab first."
            return
        }

        localState.historyAIError = nil
        localState.polishingEntryID = entry.id
        let apiKey = secretsStore.apiKey(for: settings.aiProvider)

        Task {
            do {
                let polished = try await AIPostProcessor.polishText(entry.finalText, settings: settings, apiKey: apiKey)
                await MainActor.run {
                    localState.polishingEntryID = nil
                    guard !polished.isEmpty else { return }
                    historyStore.updateFinalText(id: entry.id, finalText: polished)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(polished, forType: .string)
                    localState.copiedHistoryEntryID = entry.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        if localState.copiedHistoryEntryID == entry.id {
                            localState.copiedHistoryEntryID = nil
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    localState.polishingEntryID = nil
                    localState.historyAIError = "\(settings.aiProvider.shortName): \(error.localizedDescription)"
                }
            }
        }
    }

    private func addCustomWord() {
        let parts = localState.newCustomWord
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for word in parts {
            if !settingsStore.settings.customWords.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) {
                settingsStore.settings.customWords.append(word)
            }
        }
        localState.newCustomWord = ""
    }

    private func chooseCustomModelFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "gguf") ?? .data]
        if panel.runModal() == .OK, let url = panel.url {
            modelManager.activateCustomFile(url)
        }
    }

    private func chooseAudioFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .mpeg4Movie, .movie]
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            enqueueFileTranscriptions(urls: panel.urls)
        }
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else {
                    return
                }
                lock.lock()
                urls.append(url)
                lock.unlock()
            }
        }
        group.notify(queue: .main) {
            self.enqueueFileTranscriptions(urls: urls)
        }
        return true
    }

    private func handleGlobalFileDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                lock.lock()
                urls.append(url)
                lock.unlock()
            }
        }
        group.notify(queue: .main) {
            guard !urls.isEmpty else { return }
            withAnimation(.easeOut(duration: 0.14)) {
                self.localState.settingsSearchQuery = ""
                self.localState.activeReaderDocument = nil
                self.localState.activeFolder = nil
                self.navigation.selectedTab = 3
            }
            self.enqueueFileTranscriptions(urls: urls)
        }
        return true
    }

    private var aiSummaryLabel: String {
        let p = settingsStore.settings.aiProvider
        if p == .off { return "Off (Fast cleanup & Custom Words only)" }
        let model = settingsStore.settings.selectedModel(for: p)
        return p == .appleIntelligence ? "Apple Intelligence (On-Device)" : "\(p.displayName) • \(model)"
    }

    private func enqueueFileTranscriptions(urls: [URL]) {
        let s = settingsStore.settings
        fileTranscriber.enqueue(
            urls: urls,
            preferredCategory: localState.transcribeLocalState.selectedCategory,
            saveMarkdownBesideSource: false,
            isFromWatchFolder: false,
            settings: s,
            apiKey: secretsStore.apiKey(for: s.aiProvider),
            historyStore: historyStore,
            diarizerPath: modelManager.diarizerPathIfInstalled
        )
    }

    private func historyRowDisplay(for entry: TranscriptionEntry) -> (title: String?, preview: String) {
        if entry.sourceKind == .dictation {
            return (nil, entry.finalText)
        }

        // 1. Prefer resolved rich document title + transcript snippet for Live Notes and File Transcriptions
        let linkedDoc: TranscriptDocument? = {
            if let docID = entry.documentID, let exact = documentStore.document(forID: docID) {
                return exact
            }
            if let direct = documentStore.document(forHistoryEntryID: entry.id) {
                return direct
            }
            if entry.sourceKind == .meeting || entry.sourceKind == .audioCapture {
                return documentStore.liveNoteDocuments.first(where: {
                    abs($0.createdAt.timeIntervalSince(entry.timestamp)) < 120
                })
            } else if entry.sourceKind == .file {
                return documentStore.transcriptionDocuments.first(where: {
                    abs($0.createdAt.timeIntervalSince(entry.timestamp)) < 120
                })
            }
            return nil
        }()

        if let doc = linkedDoc {
            let docTitle = doc.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawSnippet = doc.previewSnippet.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackPlain = cleanMarkdownForHistoryPreview(entry.finalText, skipTitle: docTitle)
            return (docTitle.isEmpty ? nil : docTitle, rawSnippet.isEmpty ? fallbackPlain : rawSnippet)
        }

        // 2. Fallback (e.g. Notetaker Markdown notes or legacy Live Notes): extract clean heading & plain preview
        var extractedTitle: String?
        for line in entry.finalText.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("#") {
                let candidate = trimmed.drop(while: { $0 == "#" || $0 == " " }).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    extractedTitle = candidate
                    break
                }
            }
        }
        let preview = cleanMarkdownForHistoryPreview(entry.finalText, skipTitle: extractedTitle)
        return (extractedTitle, preview.isEmpty ? entry.finalText : preview)
    }

    private func cleanMarkdownForHistoryPreview(_ raw: String, skipTitle: String?) -> String {
        var outLines: [String] = []
        for rawLine in raw.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            // Skip heading line if it matches the shown title
            if trimmed.hasPrefix("#") {
                let heading = trimmed.drop(while: { $0 == "#" || $0 == " " }).trimmingCharacters(in: .whitespacesAndNewlines)
                if let skipTitle, heading == skipTitle { continue }
                if heading.caseInsensitiveCompare("Summary") == .orderedSame
                    || heading.caseInsensitiveCompare("Timestamped Transcript") == .orderedSame
                    || heading.caseInsensitiveCompare("Key Points") == .orderedSame {
                    continue
                }
                if !heading.isEmpty { outLines.append(heading) }
                continue
            }
            // Skip italic _Recorded ..._ metadata lines
            if trimmed.hasPrefix("_Recorded ") && trimmed.hasSuffix("_") { continue }
            if trimmed.hasPrefix("_No speech") && trimmed.hasSuffix("_") { continue }

            var cleaned = trimmed
            if cleaned.hasPrefix("- ") || cleaned.hasPrefix("* ") {
                cleaned = String(cleaned.dropFirst(2))
            } else if cleaned.hasPrefix("> ") {
                cleaned = String(cleaned.dropFirst(2))
            }
            cleaned = cleaned.replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.hasPrefix("_") && cleaned.hasSuffix("_") && cleaned.count > 2 {
                cleaned = String(cleaned.dropFirst().dropLast())
            }
            if !cleaned.isEmpty {
                outLines.append(cleaned)
            }
            if outLines.count >= 3 { break }
        }
        return outLines.joined(separator: " ")
    }

    private func resolvedPlaybackURL(for entry: TranscriptionEntry) -> URL? {
        if let rec = historyStore.recordingURL(for: entry) {
            return rec
        }
        if let docID = entry.documentID,
           let doc = documentStore.document(forID: docID),
           let mediaPath = doc.mediaFilePath,
           FileManager.default.fileExists(atPath: mediaPath) {
            return URL(fileURLWithPath: mediaPath)
        }
        if let linkedDoc = documentStore.document(forHistoryEntryID: entry.id),
           let mediaPath = linkedDoc.mediaFilePath,
           FileManager.default.fileExists(atPath: mediaPath) {
            return URL(fileURLWithPath: mediaPath)
        }
        return nil
    }

    private func openHistoryEntryInRespectiveTab(_ entry: TranscriptionEntry) {
        withAnimation(.easeOut(duration: 0.14)) {
            localState.activeReaderDocument = nil
            localState.activeFolder = nil
        }

        switch entry.sourceKind {
        case .notetaker:
            localState.notetakerState.searchText = ""
            notetakerManager.reloadNotes()
            let trimmed = entry.finalText.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchedNote = notetakerManager.notes.first(where: {
                $0.markdownContent.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed
            }) ?? notetakerManager.notes.min(by: {
                abs($0.modifiedAt.timeIntervalSince(entry.timestamp)) < abs($1.modifiedAt.timeIntervalSince(entry.timestamp))
            })
            if let matchedNote {
                localState.pendingScrollAnchor = "note_\(matchedNote.id)"
            }
            withAnimation(.easeOut(duration: 0.14)) {
                navigation.selectedTab = 5
            }

        case .meeting, .audioCapture, .file:
            let resolvedDoc = documentStore.documentOrFallback(from: entry, historyStore: historyStore)
            withAnimation(.easeOut(duration: 0.14)) {
                localState.activeReaderDocument = resolvedDoc
            }

        case .dictation:
            localState.dictationsLocalState.searchQuery = ""
            localState.pendingScrollAnchor = "dict_\(entry.id)"
            withAnimation(.easeOut(duration: 0.14)) {
                navigation.selectedTab = 10
            }
        }
    }

    private func exportActiveFileTranscript(format: TranscriptExportFormat) {
        if let activeItem = fileTranscriber.activeOrSelectedItem,
           let docID = activeItem.documentID,
           let savedDoc = documentStore.document(forID: docID) {
            TranscriptExporter.saveInteractive(
                document: savedDoc,
                format: format,
                includeTimestamps: settingsStore.settings.fileIncludeTimestamps
            )
            return
        }
        let title = fileTranscriber.selectedFileURL?.deletingPathExtension().lastPathComponent ?? "Transcript"
        let doc = TranscriptDocument(
            title: title,
            category: localState.transcribeLocalState.selectedCategory ?? .voiceMemo,
            appOrSourceName: fileTranscriber.selectedFileURL?.lastPathComponent,
            mediaFilePath: fileTranscriber.selectedFileURL?.path,
            durationMs: fileTranscriber.activeOrSelectedItem?.durationMs ?? 0,
            languageCode: settingsStore.settings.dictationLanguageCode,
            segments: fileTranscriber.segments,
            speakerNames: fileTranscriber.speakerNames
        )
        TranscriptExporter.saveInteractive(
            document: doc,
            format: format,
            includeTimestamps: settingsStore.settings.fileIncludeTimestamps
        )
    }

    private func exportTranscriptText(_ text: String, ext: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .plainText]
        let baseName = fileTranscriber.selectedFileURL?.deletingPathExtension().lastPathComponent ?? "transcript"
        panel.nameFieldStringValue = "\(baseName).\(ext)"
        if panel.runModal() == .OK, let url = panel.url {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func exportSettingsBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "WhiteDictate-Backup.json"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try settingsStore.exportBackupData(folders: documentStore.folders)
                try data.write(to: url, options: .atomic)
                localState.backupStatusIsError = false
                localState.backupStatusMessage = "Exported full setup backup to \(url.lastPathComponent)."
            } catch {
                localState.backupStatusIsError = true
                localState.backupStatusMessage = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    private func importSettingsBackup() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                try settingsStore.importBackupData(data) { importedFolders in
                    documentStore.mergeImportedFolders(importedFolders)
                }
                localState.backupStatusIsError = false
                localState.backupStatusMessage = "Restored settings, hotkeys, dictionary, styles, blacklist, and folders."
            } catch {
                localState.backupStatusIsError = true
                localState.backupStatusMessage = "Invalid backup file: \(error.localizedDescription)"
            }
        }
    }
}

private struct WhatsNewSheetView: View {
    let info: WhatsNewInfo
    let isDark: Bool
    let onDismiss: () -> Void

    private var primaryText: Color {
        isDark ? Color.white.opacity(0.95) : Color(white: 0.08)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.62) : Color(white: 0.36)
    }

    private var cardFill: Color {
        isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)
    }

    private var cardBorder: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.10)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.07))
                        .frame(width: 44, height: 44)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(cardBorder, lineWidth: 1)
                        )
                    Image(systemName: "waveform")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(primaryText)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("What's New in WhiteDictate")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(primaryText)
                        Text("v\(info.version)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isDark ? Color.black : Color.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isDark ? Color.white : Color(white: 0.12))
                            )
                    }
                    Text("Thanks for updating! Here is what changed in this release.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(secondaryText)
                }

                Spacer()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    let lines = info.notes
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    if lines.isEmpty {
                        Text("Updated to v\(info.version) with improvements and bug fixes.")
                            .font(.system(size: 13))
                            .foregroundStyle(primaryText)
                    } else {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 13))
                                .foregroundStyle(primaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity, minHeight: 130, maxHeight: 230)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(cardBorder, lineWidth: 1)
                    )
            )

            HStack {
                Button {
                    NSWorkspace.shared.open(info.htmlURL)
                } label: {
                    HStack(spacing: 5) {
                        Text("GitHub Release")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(secondaryText)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    onDismiss()
                } label: {
                    Text("Continue")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isDark ? Color.black : Color.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isDark ? Color.white : Color(white: 0.12))
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 480)
        .preferredColorScheme(isDark ? .dark : .light)
    }
}
