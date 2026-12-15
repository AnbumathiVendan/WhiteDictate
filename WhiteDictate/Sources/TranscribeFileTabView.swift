import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class TranscribeFileLocalState: ObservableObject {
    @Published var searchQuery: String = ""
    @Published var showWatchFolderOptions: Bool = false
    @Published var showAudioTranscriberPicker: Bool = false
    @Published var runningApps: [RunningAudioApp] = []
    @Published var isLoadingApps: Bool = false
    @Published var selectedCategory: TranscriptCategory?
    let multiSelect = MultiSelectTracker<UUID>()
    private var selectCancellable: AnyCancellable?

    init() {
        selectCancellable = multiSelect.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}

struct TranscribeFileTabView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var historyStore: HistoryStore
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var secretsStore: AISecretsStore
    @ObservedObject var fileTranscriber: FileTranscriber
    @ObservedObject var documentStore: TranscriptDocumentStore
    @ObservedObject var meetingCoordinator: MeetingCoordinator
    @ObservedObject var watchFolderService: WatchFolderService
    @ObservedObject var localState: TranscribeFileLocalState
    @ObservedObject var scrollState: SettingsWindowLocalState
    let isDark: Bool

    let onOpenDocument: (TranscriptDocument) -> Void

    private var palette: ThemePalette { ThemePalette(isDark: isDark) }
    private var accent: Color { ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark) }
    private var accentFg: Color { ThemePalette.accentForeground(hex: settingsStore.settings.accentColorHex, isDark: isDark) }

    private var savedTranscriptions: [TranscriptDocument] {
        let base = documentStore.transcriptionDocuments
        let q = localState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter { doc in
            doc.title.localizedCaseInsensitiveContains(q)
                || doc.previewSnippet.localizedCaseInsensitiveContains(q)
                || doc.category.displayName.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        SearchScrollContainer(
            pendingAnchor: $scrollState.pendingScrollAnchor,
            highlightedAnchor: $scrollState.highlightedAnchor
        ) {
            VStack(alignment: .leading, spacing: 16) {
                headerToolbar
                    .padding(.top, 18)

                dropBarAndControls

                if localState.showWatchFolderOptions {
                    watchFolderCard
                }

                if !fileTranscriber.queue.isEmpty {
                    activeBatchQueueCard
                }

                savedTranscriptionsSection
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 26)
        }
    }

    private var headerToolbar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Transcriptions")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                Text("Drop audio/video files anywhere or record live system/app audio cleanly without microphone input.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.secondaryText)
            }

            Spacer()

            Button {
                localState.showAudioTranscriberPicker = true
                Task {
                    localState.isLoadingApps = true
                    localState.runningApps = await SystemAudioRecorder.listRunningAudioApps()
                    localState.isLoadingApps = false
                }
            } label: {
                Label("Audio Transcriber", systemImage: "waveform.badge.mic")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .disabled(meetingCoordinator.state != .idle)
            .popover(isPresented: $localState.showAudioTranscriberPicker, arrowEdge: .bottom) {
                audioTranscriberSourcePopover
            }

            Button {
                chooseAudioFiles()
            } label: {
                Label("Add Files…", systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentFg)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
        }
    }

    private var audioTranscriberSourcePopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Audio Transcriber (System Audio Only)")
                .font(.system(size: 13, weight: .bold))
            Text("Records computer audio only (no microphone) — ideal for YouTube lectures, podcasts, and videos.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                localState.showAudioTranscriberPicker = false
                meetingCoordinator.startAudioTranscriber(sourceLabel: "System Audio", targetApplicationBundleID: nil)
            } label: {
                HStack {
                    Image(systemName: "speaker.wave.3.fill")
                        .foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Entire System Audio")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("Captures all audio playing on your Mac")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "play.fill")
                        .font(.system(size: 11))
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider()

            HStack {
                Text("OR CAPTURE A SPECIFIC APP")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if localState.isLoadingApps {
                    ProgressView().controlSize(.mini)
                }
            }

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(localState.runningApps) { app in
                        Button {
                            localState.showAudioTranscriberPicker = false
                            meetingCoordinator.startAudioTranscriber(
                                sourceLabel: app.name,
                                targetApplicationBundleID: app.bundleIdentifier
                            )
                        } label: {
                            HStack {
                                Image(systemName: "app.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(accent)
                                Text(app.name)
                                    .font(.system(size: 12))
                                Spacer()
                                Image(systemName: "record.circle")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.04)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 200)
        }
        .padding(14)
        .frame(width: 310)
    }

    private var dropBarAndControls: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.up.doc")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent)
            Text("Drop files anywhere on this page")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(palette.primaryText)

            Spacer()

            Picker("Context", selection: Binding(
                get: { localState.selectedCategory?.rawValue ?? "auto" },
                set: { localState.selectedCategory = TranscriptCategory(rawValue: $0) }
            )) {
                Text("Auto Context").tag("auto")
                Text("Voice Memo").tag(TranscriptCategory.voiceMemo.rawValue)
                Text("Interview").tag(TranscriptCategory.interview.rawValue)
                Text("Lecture").tag(TranscriptCategory.lecture.rawValue)
                Text("Subtitles").tag(TranscriptCategory.subtitles.rawValue)
            }
            .labelsHidden()
            .frame(width: 130)

            Toggle("Timestamps", isOn: $settingsStore.settings.fileIncludeTimestamps)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 11.5))

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    localState.showWatchFolderOptions.toggle()
                }
            } label: {
                Label("Watch Folder", systemImage: watchFolderService.isWatching ? "folder.fill.badge.gearshape" : "folder.badge.gearshape")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
    }

    private var watchFolderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Watch Folder Auto-Transcription")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("Automatically transcribes new .m4a, .mp3, .wav, and .mp4 files dropped into your chosen folder.")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { settingsStore.settings.watchFolderEnabled },
                    set: { val in
                        settingsStore.settings.watchFolderEnabled = val
                        watchFolderService.refreshWatcherState()
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                Text(settingsStore.settings.watchFolderPath.isEmpty ? "No folder chosen" : settingsStore.settings.watchFolderPath)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if !settingsStore.settings.watchFolderPath.isEmpty {
                    Button("Scan Existing") { watchFolderService.scanExistingNow() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Button(settingsStore.settings.watchFolderPath.isEmpty ? "Choose Folder…" : "Change…") {
                    watchFolderService.chooseWatchFolder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
        .settingAnchor("watch_folder", highlightedID: scrollState.highlightedAnchor, accent: accent, cornerRadius: 12)
    }

    private var activeBatchQueueCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ACTIVE QUEUE (\(fileTranscriber.queue.count))")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                if fileTranscriber.isTranscribing {
                    Button("Cancel") { fileTranscriber.cancel() }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
                Button("Clear Done") {
                    fileTranscriber.clearFinishedQueueItems()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            ForEach(fileTranscriber.queue) { item in
                HStack(spacing: 10) {
                    Image(systemName: item.status == .completed ? "checkmark.circle.fill" : (item.status == .failed ? "exclamationmark.triangle.fill" : "waveform"))
                        .foregroundStyle(item.status == .completed ? Color.green : (item.status == .failed ? .red : accent))
                    Text(item.fileName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Spacer()
                    if item.status == .transcribing {
                        ProgressView(value: item.progress)
                            .frame(width: 90)
                            .tint(accent)
                        Text("\(Int(item.progress * 100))%")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(palette.secondaryText)
                    } else if item.status == .completed,
                              let docID = item.documentID,
                              let doc = documentStore.document(forID: docID) {
                        Button("Open Reader") { onOpenDocument(doc) }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    } else {
                        Text(item.status.rawValue)
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
    }

    private var savedTranscriptionsSection: some View {
        let items = savedTranscriptions
        let orderedIDs = items.map(\.id)
        let selectedCount = localState.multiSelect.selectedIDs.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                    TextField("Search transcriptions…", text: $localState.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !localState.searchQuery.isEmpty {
                        Button { localState.searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(palette.cardBackground)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                )

                if selectedCount > 0 {
                    Menu("Move to Folder") {
                        Button("Unfiled") {
                            documentStore.moveDocuments(ids: localState.multiSelect.selectedIDs, toFolderID: nil)
                            localState.multiSelect.clear()
                        }
                        ForEach(documentStore.folders) { folder in
                            Button(folder.name) {
                                documentStore.moveDocuments(ids: localState.multiSelect.selectedIDs, toFolderID: folder.id)
                                localState.multiSelect.clear()
                            }
                        }
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)

                    Button("Delete (\(selectedCount))", role: .destructive) {
                        let selectedIDs = localState.multiSelect.selectedIDs
                        let count = selectedIDs.count
                        scrollState.pendingDelete = PendingDeleteConfirmation(
                            title: "Delete \(count) Transcription\(count == 1 ? "" : "s")?",
                            message: "The selected transcription\(count == 1 ? "" : "s") and copied media file\(count == 1 ? "" : "s") will be permanently deleted.",
                            confirmLabel: "Delete"
                        ) {
                            documentStore.deleteDocuments(ids: selectedIDs)
                            localState.multiSelect.clear()
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Clear") { localState.multiSelect.clear() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText)
                } else if !items.isEmpty {
                    Button("Select All") { localState.multiSelect.selectAll(orderedIDs) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 26))
                        .foregroundStyle(accent)
                    Text("No saved transcriptions yet")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("Drag audio or video files anywhere onto this window, or use Audio Transcriber above.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.cardBackground)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                )
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(items) { doc in
                        let checked = localState.multiSelect.selectedIDs.contains(doc.id)
                        HStack(spacing: 12) {
                            Button {
                                localState.multiSelect.toggle(id: doc.id, orderedIDs: orderedIDs)
                            } label: {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(checked ? accent : palette.secondaryText)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Click to select • Shift+Click to select range")

                            Button {
                                onOpenDocument(doc)
                            } label: {
                                HStack(spacing: 12) {
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .fill(accent)
                                        .frame(width: 3, height: 36)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(doc.title)
                                                .font(.system(size: 13.5, weight: .semibold))
                                                .foregroundStyle(palette.primaryText)
                                                .lineLimit(1)
                                            Text(doc.category.displayName)
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(accent.opacity(isDark ? 0.16 : 0.11)))
                                            if let fID = doc.folderID,
                                               let folder = documentStore.folders.first(where: { $0.id == fID }) {
                                                Text(folder.name)
                                                    .font(.system(size: 10, weight: .medium))
                                                    .foregroundStyle(palette.secondaryText)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Capsule().fill(palette.cardBackground))
                                            }
                                        }

                                        Text(doc.previewSnippet)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(palette.secondaryText)
                                            .lineLimit(2)

                                        HStack(spacing: 6) {
                                            Text(doc.createdAt.formatted(date: .abbreviated, time: .shortened))
                                            Text("•")
                                            Text(doc.formattedDuration)
                                            if !doc.distinctSpeakerIDs.isEmpty {
                                                Text("•")
                                                Text("\(doc.distinctSpeakerIDs.count) speakers")
                                            }
                                        }
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(palette.secondaryText.opacity(0.85))
                                    }

                                    Spacer()

                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(palette.secondaryText)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(checked ? accent.opacity(isDark ? 0.14 : 0.08) : palette.cardBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(checked ? accent.opacity(0.55) : palette.divider, lineWidth: 1)
                                )
                        )
                        .settingAnchor("doc_\(doc.id.uuidString)", highlightedID: scrollState.highlightedAnchor, accent: accent, cornerRadius: 12)
                    }
                }
            }
        }
    }

    private func chooseAudioFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .mpeg4Movie, .movie]
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            enqueue(urls: panel.urls)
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
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                lock.lock()
                urls.append(url)
                lock.unlock()
            }
        }
        group.notify(queue: .main) {
            if !urls.isEmpty {
                self.enqueue(urls: urls)
            }
        }
        return true
    }

    private func enqueue(urls: [URL]) {
        let s = settingsStore.settings
        fileTranscriber.enqueue(
            urls: urls,
            preferredCategory: localState.selectedCategory,
            saveMarkdownBesideSource: false,
            isFromWatchFolder: false,
            settings: s,
            apiKey: secretsStore.apiKey(for: s.aiProvider),
            historyStore: historyStore,
            diarizerPath: modelManager.diarizerPathIfInstalled
        )
    }
}
