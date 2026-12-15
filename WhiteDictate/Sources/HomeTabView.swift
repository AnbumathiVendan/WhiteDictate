import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum HomeSearchFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case transcriptions = "Transcriptions"
    case meetings = "Meetings"
    case dictations = "Dictations"
    case voiceMemo = "Voice Memos"
    case interview = "Interviews"
    case lecture = "Lectures"
    case subtitles = "Subtitles"

    var id: String { rawValue }
}

struct HomeTabView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var historyStore: HistoryStore
    @ObservedObject var documentStore: TranscriptDocumentStore
    @ObservedObject var notetakerManager: NotetakerManager
    @ObservedObject var coordinator: DictationCoordinator
    @ObservedObject var meetingCoordinator: MeetingCoordinator
    @Binding var selectedPersonFilter: String?
    let isDark: Bool

    let onOpenDocument: (TranscriptDocument) -> Void
    let onOpenFolder: (TranscriptFolder) -> Void
    let onOpenFilesWithCategory: (TranscriptCategory?) -> Void
    let onDropFiles: ([URL]) -> Void
    let onSwitchTab: (Int) -> Void

    @ObservedObject private var localState = HomeLocalState()

    private var accent: Color {
        ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private var accentFg: Color {
        ThemePalette.accentForeground(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private var palette: ThemePalette {
        ThemePalette(isDark: isDark)
    }

    private var filteredDocuments: [TranscriptDocument] {
        var list = documentStore.documents
        if let person = selectedPersonFilter {
            list = documentStore.documents(featuringPersonName: person)
        }
        switch localState.searchFilter {
        case .all:
            break
        case .transcriptions:
            list = list.filter { $0.category != .meeting && $0.category != .dictation }
        case .meetings:
            list = list.filter { $0.category == .meeting }
        case .dictations:
            list = []
        case .voiceMemo:
            list = list.filter { $0.category == .voiceMemo }
        case .interview:
            list = list.filter { $0.category == .interview }
        case .lecture:
            list = list.filter { $0.category == .lecture }
        case .subtitles:
            list = list.filter { $0.category == .subtitles }
        }
        let q = localState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            list = list.filter { doc in
                doc.title.localizedCaseInsensitiveContains(q)
                    || doc.previewSnippet.localizedCaseInsensitiveContains(q)
                    || doc.category.displayName.localizedCaseInsensitiveContains(q)
                    || (doc.appOrSourceName?.localizedCaseInsensitiveContains(q) ?? false)
            }
        }
        return list
    }

    private var recentTranscriptions: [TranscriptDocument] {
        Array(filteredDocuments.filter { $0.category != .meeting && $0.category != .dictation }.prefix(15))
    }

    private var recentMeetings: [TranscriptDocument] {
        Array(filteredDocuments.filter { $0.category == .meeting }.prefix(15))
    }

    private var recentDictations: [TranscriptionEntry] {
        switch localState.searchFilter {
        case .all, .dictations:
            break
        default:
            return []
        }
        let base = historyStore.dictationEntries
        let q = localState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = base.filter { entry in
            guard q.isEmpty else {
                return entry.finalText.localizedCaseInsensitiveContains(q)
            }
            return true
        }
        return Array(list.prefix(15))
    }

    private var showTranscriptionsSection: Bool {
        switch localState.searchFilter {
        case .meetings, .dictations: return false
        default: return true
        }
    }

    private var showMeetingsSection: Bool {
        switch localState.searchFilter {
        case .all, .meetings: return true
        default: return false
        }
    }

    private var showDictationsSection: Bool {
        guard selectedPersonFilter == nil else { return false }
        switch localState.searchFilter {
        case .all, .dictations: return true
        default: return false
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                topQuickSearchBar
                    .padding(.top, 18)

                if let person = selectedPersonFilter {
                    HStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.fill")
                            .foregroundStyle(accent)
                        Text("Filtered by speaker: \(person)")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                        Spacer()
                        Button("Clear Filter") {
                            selectedPersonFilter = nil
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(accent.opacity(isDark ? 0.14 : 0.10))
                    )
                }

                quickActionsRow

                foldersStripSection

                peopleStripSection

                if showTranscriptionsSection {
                    transcriptionsCarouselSection
                }

                if showMeetingsSection {
                    meetingsCarouselSection
                }

                if showDictationsSection {
                    dictationsCarouselSection
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 26)
        }
        .alert("Batch Export", isPresented: $localState.showExportAlert) {
            Button("OK") {}
        } message: {
            Text(localState.exportAlertMessage)
        }
    }

    // MARK: - Search / Filter / Export Header

    private var topQuickSearchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.secondaryText)

            TextField("Search transcripts, meetings, or dictations — or drag & drop files anywhere…", text: $localState.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))

            if !localState.searchQuery.isEmpty {
                Button {
                    localState.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
            }

            Menu {
                Section("Category") {
                    ForEach(HomeSearchFilter.allCases) { f in
                        Button {
                            withAnimation(.easeInOut(duration: 0.14)) {
                                localState.searchFilter = f
                            }
                        } label: {
                            HStack {
                                Text(f.rawValue)
                                if localState.searchFilter == f {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }

                if !documentStore.peopleSummary.isEmpty {
                    Divider()
                    Section("People") {
                        Button {
                            withAnimation(.easeInOut(duration: 0.14)) {
                                selectedPersonFilter = nil
                            }
                        } label: {
                            HStack {
                                Text("All Speakers")
                                if selectedPersonFilter == nil {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        ForEach(documentStore.peopleSummary) { person in
                            Button {
                                withAnimation(.easeInOut(duration: 0.14)) {
                                    selectedPersonFilter = (selectedPersonFilter == person.name) ? nil : person.name
                                }
                            } label: {
                                HStack {
                                    Text("\(person.name) (\(person.count))")
                                    if selectedPersonFilter == person.name {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                }
            } label: {
                let hasFilter = (localState.searchFilter != .all || selectedPersonFilter != nil)
                let labelTitle: String = {
                    if let person = selectedPersonFilter, localState.searchFilter != .all {
                        return "\(localState.searchFilter.rawValue) • \(person)"
                    } else if let person = selectedPersonFilter {
                        return person
                    } else if localState.searchFilter != .all {
                        return localState.searchFilter.rawValue
                    }
                    return "Filter"
                }()
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 11.5))
                    Text(labelTitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(hasFilter ? accent : palette.primaryText)
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)

            Menu("Batch Export") {
                ForEach(TranscriptExportFormat.allCases) { fmt in
                    Button("Export All as \(fmt.badgeTitle)") {
                        runBatchExport(format: fmt)
                    }
                }
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .disabled(documentStore.documents.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
    }

    // MARK: - Quick Actions (6 Actions — 3 per row)

    private var quickActionsRow: some View {
        let cols = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
        ]
        let isDictating = (coordinator.state == .recording && coordinator.sessionKind != .notetaker)
        let isMeetingActive = (meetingCoordinator.state != .idle)

        return VStack(spacing: 10) {
            if isMeetingActive {
                HStack(spacing: 10) {
                    Image(systemName: meetingCoordinator.sessionMode == .audioTranscriber ? "waveform.badge.mic" : "video.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("\(meetingCoordinator.sessionMode == .audioTranscriber ? "Audio Transcriber" : "Meeting") session active — \(meetingCoordinator.activeAppName)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        meetingCoordinator.onOpenPanelRequested?()
                    } label: {
                        Label("Show Live Window", systemImage: "macwindow")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .foregroundStyle(accentFg)
                    .controlSize(.small)

                    if meetingCoordinator.state == .recording {
                        Button("Stop") {
                            meetingCoordinator.stopAndSummarize()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(accent.opacity(isDark ? 0.14 : 0.08))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(accent.opacity(0.45), lineWidth: 1))
                )
            }

            LazyVGrid(columns: cols, spacing: 10) {
                quickActionTile(
                    title: isDictating ? "Stop Dictation" : "Start Dictation",
                    subtitle: isDictating ? "Finish active speech capture" : "Live speech-to-text anywhere",
                    icon: isDictating ? "stop.circle.fill" : "waveform",
                    tint: isDictating ? .red : Color(red: 0.94, green: 0.42, blue: 0.24)
                ) {
                    coordinator.toggleOrStartManual()
                }

                quickActionTile(
                    title: "Start Audio Transcript",
                    subtitle: isMeetingActive && meetingCoordinator.sessionMode == .audioTranscriber ? "Show active Audio window" : "System or app audio only",
                    icon: "speaker.wave.2.fill",
                    tint: Color(red: 0.09, green: 0.72, blue: 0.64)
                ) {
                    if meetingCoordinator.state != .idle {
                        meetingCoordinator.onOpenPanelRequested?()
                    } else {
                        localState.runningApps = SystemAudioRecorder.instantRunningApps()
                        localState.isLoadingApps = true
                        localState.showAudioTranscriberPicker = true
                        Task {
                            localState.runningApps = await SystemAudioRecorder.listRunningAudioApps()
                            localState.isLoadingApps = false
                        }
                    }
                }
                .popover(isPresented: $localState.showAudioTranscriberPicker, arrowEdge: .bottom) {
                    AudioTranscriberSourcePopover(
                        runningApps: localState.runningApps,
                        isLoading: localState.isLoadingApps,
                        accent: accent,
                        onSelectSystemAudio: {
                            localState.showAudioTranscriberPicker = false
                            meetingCoordinator.startAudioTranscriber(sourceLabel: "System Audio", targetApplicationBundleID: nil)
                        },
                        onSelectApp: { app in
                            localState.showAudioTranscriberPicker = false
                            meetingCoordinator.startAudioTranscriber(
                                sourceLabel: app.name,
                                targetApplicationBundleID: app.bundleIdentifier
                            )
                        },
                        onRefresh: {
                            localState.runningApps = SystemAudioRecorder.instantRunningApps()
                            localState.isLoadingApps = true
                            Task {
                                localState.runningApps = await SystemAudioRecorder.listRunningAudioApps()
                                localState.isLoadingApps = false
                            }
                        }
                    )
                }

                quickActionTile(
                    title: "New Voice Memo",
                    subtitle: "Record & save Markdown note",
                    icon: "mic.fill",
                    tint: accent
                ) {
                    if !notetakerManager.hasConfiguredFolder {
                        guard notetakerManager.ensureFolderSelected(forcePrompt: true) != nil else { return }
                    }
                    coordinator.startNotetaker()
                }

                quickActionTile(
                    title: isMeetingActive && meetingCoordinator.sessionMode == .meeting ? "Show Meeting Window" : "New Meeting",
                    subtitle: "Mic + system audio & AI Q&A",
                    icon: "video.fill",
                    tint: Color(red: 0.24, green: 0.56, blue: 0.96)
                ) {
                    if !notetakerManager.hasConfiguredFolder {
                        _ = notetakerManager.ensureFolderSelected(forcePrompt: false)
                    }
                    if meetingCoordinator.state == .idle {
                        meetingCoordinator.startMeeting(appName: "Meeting")
                    } else {
                        meetingCoordinator.onOpenPanelRequested?()
                    }
                }

                quickActionTile(
                    title: "Transcribe Audio / Video",
                    subtitle: "Batch queue audio or video",
                    icon: "doc.badge.plus",
                    tint: Color(red: 0.14, green: 0.68, blue: 0.58)
                ) {
                    onOpenFilesWithCategory(nil)
                }

                quickActionTile(
                    title: "Models",
                    subtitle: "Speech & speaker engines",
                    icon: "cpu.fill",
                    tint: Color(red: 0.67, green: 0.38, blue: 0.90)
                ) {
                    onSwitchTab(1)
                }
            }
        }
    }

    private func quickActionTile(title: String, subtitle: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(isDark ? 0.16 : 0.11)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(13)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.cardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Folders Quick Access

    private var foldersStripSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Folders")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                if !documentStore.folders.isEmpty {
                    Text("\(documentStore.folders.count)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(palette.cardBackground))
                }
                Spacer()
                if localState.isAddingFolder {
                    TextField("Folder name…", text: $localState.newFolderDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 155)
                        .font(.system(size: 12))
                        .onSubmit { createFolder() }
                    Button("Add") { createFolder() }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        .foregroundStyle(accentFg)
                        .controlSize(.small)
                    Button("Cancel") {
                        localState.isAddingFolder = false
                        localState.newFolderDraft = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button {
                        localState.isAddingFolder = true
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if documentStore.folders.isEmpty {
                emptyCarouselCard(
                    icon: "folder.fill",
                    title: "Organize With Folders",
                    subtitle: "Create a folder above to group transcripts, meetings, and dictations together."
                )
            } else {
                HorizontalDragScrollView(height: 92) {
                    HStack(spacing: 12) {
                        ForEach(documentStore.folders) { folder in
                            let count = documentStore.documents(inFolderID: folder.id).count
                                + historyStore.entries.filter { $0.folderID == folder.id && $0.documentID == nil }.count
                            Button {
                                onOpenFolder(folder)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(accent)
                                        .frame(width: 40, height: 40)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(accent.opacity(isDark ? 0.16 : 0.11))
                                        )

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(folder.name)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(palette.primaryText)
                                            .lineLimit(1)
                                        Text(count == 1 ? "1 item" : "\(count) items")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(palette.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .frame(width: 190, height: 82)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.cardBackground)
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(height: 92)
            }
        }
    }

    // MARK: - People Quick Access

    private var peopleStripSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("People")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                if !documentStore.peopleSummary.isEmpty {
                    Text("\(documentStore.peopleSummary.count)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(palette.cardBackground))
                }
                Spacer()
                if selectedPersonFilter != nil {
                    Button("Show All") {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            selectedPersonFilter = nil
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if documentStore.peopleSummary.isEmpty {
                emptyCarouselCard(
                    icon: "person.2.fill",
                    title: "No Named Speakers Yet",
                    subtitle: "Rename any speaker (e.g. Person 1 → Alex) inside a transcript or meeting to browse by person."
                )
            } else {
                HorizontalDragScrollView(height: 92) {
                    HStack(spacing: 12) {
                        ForEach(documentStore.peopleSummary) { person in
                            let isSelected = (selectedPersonFilter == person.name)
                            let spkColor = TranscriptFormatter.speakerColor(for: person.colorIndex)
                            Button {
                                withAnimation(.easeInOut(duration: 0.14)) {
                                    selectedPersonFilter = isSelected ? nil : person.name
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Text(person.initials)
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 40, height: 40)
                                        .background(Circle().fill(spkColor))

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(person.name)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(palette.primaryText)
                                            .lineLimit(1)
                                        Text(person.count == 1 ? "1 transcript" : "\(person.count) transcripts")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(palette.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .frame(width: 190, height: 82)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isSelected ? accent.opacity(isDark ? 0.16 : 0.10) : palette.cardBackground)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(isSelected ? accent : palette.divider, lineWidth: isSelected ? 1.5 : 1)
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(height: 92)
            }
        }
    }

    // MARK: - Transcriptions Carousel

    private var transcriptionsCarouselSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "Transcriptions", count: recentTranscriptions.count) {
                onSwitchTab(3)
            }

            if recentTranscriptions.isEmpty {
                emptyCarouselCard(
                    icon: "doc.text.magnifyingglass",
                    title: "No file or system-audio transcriptions yet",
                    subtitle: "Drop audio or video files anywhere on Home, or use Audio Transcriber in Transcriptions."
                )
            } else {
                HorizontalDragScrollView(height: 158) {
                    HStack(spacing: 12) {
                        ForEach(recentTranscriptions) { doc in
                            studioDocumentCard(doc, barColor: accent)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 158)
            }
        }
    }

    // MARK: - Meetings Carousel

    private var meetingsCarouselSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "Meetings", count: recentMeetings.count) {
                onSwitchTab(9)
            }

            if recentMeetings.isEmpty {
                emptyCarouselCard(
                    icon: "video.fill",
                    title: "No recorded meetings yet",
                    subtitle: "Click New Meeting above or enable Auto-Detect in the Meetings tab."
                )
            } else {
                HorizontalDragScrollView(height: 158) {
                    HStack(spacing: 12) {
                        ForEach(recentMeetings) { doc in
                            studioDocumentCard(doc, barColor: Color(red: 0.24, green: 0.56, blue: 0.96))
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 158)
            }
        }
    }

    // MARK: - Dictations Carousel (Strictly Dictations Only)

    private var dictationsCarouselSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "Dictations", count: historyStore.dictationEntries.count) {
                onSwitchTab(10)
            }

            if recentDictations.isEmpty {
                emptyCarouselCard(
                    icon: "mic.fill",
                    title: "No voice dictations recorded yet",
                    subtitle: "Press your dictation hotkey in any app — quick spoken dictations appear here."
                )
            } else {
                HorizontalDragScrollView(height: 112) {
                    HStack(spacing: 12) {
                        ForEach(recentDictations) { entry in
                            Button {
                                onSwitchTab(10)
                            } label: {
                                HStack(spacing: 10) {
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .fill(accent.opacity(0.85))
                                        .frame(width: 3)

                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text(String(format: "%.0fs", Double(entry.durationMs) / 1000.0))
                                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(palette.secondaryText)
                                            Spacer()
                                            Text(entry.timestamp.formatted(date: .omitted, time: .shortened))
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(palette.secondaryText)
                                        }

                                        Text(entry.finalText)
                                            .font(.system(size: 12))
                                            .foregroundStyle(palette.primaryText)
                                            .lineLimit(3)
                                            .multilineTextAlignment(.leading)

                                        Spacer(minLength: 0)
                                    }
                                }
                                .padding(12)
                                .frame(width: 230, height: 104, alignment: .topLeading)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.cardBackground)
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 112)
            }
        }
    }

    // MARK: - Components

    private func sectionHeader(title: String, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Signature WhiteDictate Frosted Glass Studio card (left vertical accent bar + clean monochrome badges).
    private func studioDocumentCard(_ doc: TranscriptDocument, barColor: Color) -> some View {
        Button {
            onOpenDocument(doc)
        } label: {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(barColor)
                    .frame(width: 3)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(doc.formattedDuration)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(palette.secondaryText)
                            Text(doc.title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(palette.primaryText)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: doc.category.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(barColor)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(barColor.opacity(isDark ? 0.16 : 0.12)))
                    }

                    Text(doc.previewSnippet.isEmpty ? "No transcript preview" : doc.previewSnippet)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 0)

                    HStack(spacing: 6) {
                        Text(doc.category.displayName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(barColor.opacity(isDark ? 0.22 : 0.14)))

                        if !doc.distinctSpeakerIDs.isEmpty {
                            Text("\(doc.distinctSpeakerIDs.count) speakers")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.secondaryText)
                        }
                        Spacer()
                    }
                }
            }
            .padding(13)
            .frame(width: 254, height: 148, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(palette.cardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func emptyCarouselCard(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accent.opacity(0.12)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.secondaryText)
            }
            Spacer()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
    }

    private func createFolder() {
        let name = localState.newFolderDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let created = documentStore.createFolder(name: name) {
            localState.newFolderDraft = ""
            localState.isAddingFolder = false
            onOpenFolder(created)
        }
    }

    private func runBatchExport(format: TranscriptExportFormat) {
        let targets = filteredDocuments
        if let result = TranscriptExporter.batchExport(documents: targets, format: format) {
            localState.exportAlertMessage = "Exported \(result.exportedCount) transcript\(result.exportedCount == 1 ? "" : "s") to \(result.folderURL.lastPathComponent)/."
            localState.showExportAlert = true
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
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
                self.onDropFiles(urls)
            }
        }
        return true
    }
}

@MainActor
private final class HomeLocalState: ObservableObject {
    @Published var searchQuery: String = ""
    @Published var searchFilter: HomeSearchFilter = .all
    @Published var showExportAlert: Bool = false
    @Published var exportAlertMessage: String = ""
    @Published var isAddingFolder: Bool = false
    @Published var newFolderDraft: String = ""
    @Published var showAudioTranscriberPicker: Bool = false
    @Published var runningApps: [RunningAudioApp] = SystemAudioRecorder.instantRunningApps()
    @Published var isLoadingApps: Bool = false
}
