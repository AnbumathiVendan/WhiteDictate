import AppKit
import Foundation

/// Watches a configured directory for new `.m4a`, `.mp3`, `.wav`, `.mov`, `.mp4` files
/// and automatically queues them for transcription, saving `<filename>.md` beside each file.
@MainActor
final class WatchFolderService: ObservableObject {
    @Published private(set) var isWatching = false
    @Published private(set) var lastProcessedFile: String?

    private let settingsStore: SettingsStore
    private let secretsStore: AISecretsStore
    private let modelManager: ModelManager
    private let historyStore: HistoryStore
    private let fileTranscriber: FileTranscriber

    private var fileDescriptor: Int32 = -1
    private var dirSource: DispatchSourceFileSystemObject?
    private var fallbackTimer: Timer?
    private var seenOrPendingPaths: Set<String> = []

    private static let supportedExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aac", "flac", "ogg", "opus", "mov", "mp4"
    ]

    init(
        settingsStore: SettingsStore,
        secretsStore: AISecretsStore,
        modelManager: ModelManager,
        historyStore: HistoryStore,
        fileTranscriber: FileTranscriber
    ) {
        self.settingsStore = settingsStore
        self.secretsStore = secretsStore
        self.modelManager = modelManager
        self.historyStore = historyStore
        self.fileTranscriber = fileTranscriber
        refreshWatcherState()
    }

    deinit {
        dirSource?.cancel()
        fallbackTimer?.invalidate()
        if fileDescriptor >= 0 {
            close(fileDescriptor)
        }
    }

    func chooseWatchFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Choose Watch Folder"
        panel.message = "WhiteDictate will automatically transcribe new audio files dropped here and save .md notes beside them."
        panel.prompt = "Watch This Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if !settingsStore.settings.watchFolderPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: settingsStore.settings.watchFolderPath, isDirectory: true)
        } else {
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
        }

        guard panel.runModal() == .OK, let url = panel.url else { return }
        settingsStore.settings.watchFolderPath = url.path
        settingsStore.settings.watchFolderEnabled = true
        refreshWatcherState()
    }

    func refreshWatcherState() {
        stopWatching()
        let s = settingsStore.settings
        guard s.watchFolderEnabled, !s.watchFolderPath.isEmpty else { return }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: s.watchFolderPath, isDirectory: &isDir), isDir.boolValue else {
            return
        }

        // Baseline existing files so enabling watch folder only processes newly added recordings
        seedBaseline(folderPath: s.watchFolderPath)

        let fd = open(s.watchFolderPath, O_EVTONLY)
        if fd >= 0 {
            fileDescriptor = fd
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            src.setEventHandler { [weak self] in
                self?.scheduleDelayedScan()
            }
            src.setCancelHandler { [weak self] in
                if let self, self.fileDescriptor >= 0 {
                    close(self.fileDescriptor)
                    self.fileDescriptor = -1
                }
            }
            src.resume()
            dirSource = src
        }

        fallbackTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scanForNewFiles(includeBaselineFiles: false)
            }
        }
        isWatching = true
    }

    func scanExistingNow() {
        let s = settingsStore.settings
        guard !s.watchFolderPath.isEmpty else { return }
        scanForNewFiles(includeBaselineFiles: true)
    }

    private func stopWatching() {
        dirSource?.cancel()
        dirSource = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        if fileDescriptor >= 0 {
            close(fileDescriptor)
            fileDescriptor = -1
        }
        isWatching = false
    }

    private func seedBaseline(folderPath: String) {
        let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for url in contents where Self.supportedExtensions.contains(url.pathExtension.lowercased()) {
            seenOrPendingPaths.insert(url.standardizedFileURL.path)
        }
    }

    private func scheduleDelayedScan() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.scanForNewFiles(includeBaselineFiles: false)
        }
    }

    private func scanForNewFiles(includeBaselineFiles: Bool) {
        let s = settingsStore.settings
        guard !s.watchFolderPath.isEmpty else { return }
        if !includeBaselineFiles && !s.watchFolderEnabled { return }

        let folderURL = URL(fileURLWithPath: s.watchFolderPath, isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        var toEnqueue: [URL] = []
        for url in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let ext = url.pathExtension.lowercased()
            guard Self.supportedExtensions.contains(ext) else { continue }

            let stdPath = url.standardizedFileURL.path
            let mdSibling = url.deletingPathExtension().appendingPathExtension("md")
            if FileManager.default.fileExists(atPath: mdSibling.path) {
                seenOrPendingPaths.insert(stdPath)
                continue
            }

            if !includeBaselineFiles && seenOrPendingPaths.contains(stdPath) {
                continue
            }

            seenOrPendingPaths.insert(stdPath)
            toEnqueue.append(url)
        }

        guard !toEnqueue.isEmpty else { return }
        lastProcessedFile = toEnqueue.last?.lastPathComponent
        fileTranscriber.enqueue(
            urls: toEnqueue,
            saveMarkdownBesideSource: true,
            isFromWatchFolder: true,
            settings: s,
            apiKey: secretsStore.apiKey(for: s.aiProvider),
            historyStore: historyStore,
            diarizerPath: modelManager.diarizerPathIfInstalled
        )
    }
}
