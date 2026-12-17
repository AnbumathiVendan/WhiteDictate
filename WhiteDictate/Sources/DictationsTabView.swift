import AppKit
import Combine
import SwiftUI

@MainActor
final class DictationsTabLocalState: ObservableObject {
    @Published var searchQuery: String = ""
    @Published var copiedID: Int64?
    @Published var polishingID: Int64?
    @Published var aiError: String?
    let multiSelect = MultiSelectTracker<Int64>()
    private var selectCancellable: AnyCancellable?

    init() {
        selectCancellable = multiSelect.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}

struct DictationsTabView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var historyStore: HistoryStore
    @ObservedObject var secretsStore: AISecretsStore
    @ObservedObject var documentStore: TranscriptDocumentStore
    @ObservedObject var audioHelper: HistoryAudioPlayer
    @ObservedObject var localState: DictationsTabLocalState
    @ObservedObject var scrollState: SettingsWindowLocalState
    let isDark: Bool
    let onOpenReader: (TranscriptDocument) -> Void

    private var palette: ThemePalette { ThemePalette(isDark: isDark) }
    private var accent: Color { ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark) }

    private var filteredEntries: [TranscriptionEntry] {
        let base = historyStore.dictationEntries
        let q = localState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter { entry in
            entry.finalText.localizedCaseInsensitiveContains(q)
                || entry.rawText.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        let items = filteredEntries
        let orderedIDs = items.map(\.id)
        let selectedCount = localState.multiSelect.selectedIDs.count

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dictations")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                    Text("Quick voice dictations separated from Live Notes, File Transcriptions, and Notetaker.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer()
            }
            .padding(.top, 18)

            HStack(spacing: 8) {
                statPill("Dictations", "\(historyStore.dictationUsageStats.totalRecordings)", "mic.fill")
                statPill("Words", historyStore.dictationUsageStats.totalWords.formatted(), "text.word.spacing")
                statPill("Speaking", historyStore.dictationUsageStats.formattedDuration, "clock.fill")
                statPill("Speed", historyStore.dictationUsageStats.averageWPM > 0 ? "\(historyStore.dictationUsageStats.averageWPM) WPM" : "—", "gauge.medium")
                statPill("Saved", historyStore.dictationUsageStats.formattedTimeSaved, "bolt.fill")
            }

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(palette.secondaryText)
                    TextField("Search dictations…", text: $localState.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !localState.searchQuery.isEmpty {
                        Button { localState.searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(palette.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.cardBackground)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                )

                if selectedCount > 0 {
                    Menu("Move to Folder") {
                        Button("Unfiled") {
                            historyStore.moveEntries(ids: localState.multiSelect.selectedIDs, toFolderID: nil)
                            localState.multiSelect.clear()
                        }
                        ForEach(documentStore.folders) { folder in
                            Button(folder.name) {
                                historyStore.moveEntries(ids: localState.multiSelect.selectedIDs, toFolderID: folder.id)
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
                            title: "Delete \(count) Dictation\(count == 1 ? "" : "s")?",
                            message: "The selected dictation transcript\(count == 1 ? "" : "s") and saved audio recording\(count == 1 ? "" : "s") will be permanently deleted.",
                            confirmLabel: "Delete"
                        ) {
                            if let playing = audioHelper.playingEntryID, selectedIDs.contains(playing) {
                                audioHelper.stop()
                            }
                            historyStore.deleteEntries(ids: selectedIDs)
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

            if let err = localState.aiError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(err).font(.system(size: 11.5))
                    Spacer()
                    Button("Dismiss") { localState.aiError = nil }.buttonStyle(.bordered).controlSize(.mini)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
            }

            if items.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "mic.slash")
                        .font(.system(size: 26))
                        .foregroundStyle(palette.secondaryText)
                    Text("No dictations yet")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.secondaryText)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                SearchScrollContainer(
                    pendingAnchor: $scrollState.pendingScrollAnchor,
                    highlightedAnchor: $scrollState.highlightedAnchor
                ) {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { entry in
                            let checked = localState.multiSelect.selectedIDs.contains(entry.id)
                            HStack(alignment: .top, spacing: 10) {
                                Button {
                                    localState.multiSelect.toggle(id: entry.id, orderedIDs: orderedIDs)
                                } label: {
                                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(checked ? accent : palette.secondaryText)
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Click to select • Shift+Click to select range")

                                VStack(alignment: .leading, spacing: 5) {
                                    Text(entry.finalText)
                                        .font(.system(size: 13))
                                        .foregroundStyle(palette.primaryText)
                                        .textSelection(.enabled)

                                    HStack(spacing: 8) {
                                        Text(entry.timestamp.formatted(date: .abbreviated, time: .shortened))
                                        Text("•")
                                        Text(String(format: "%.1fs", Double(entry.durationMs) / 1000.0))
                                        if let fID = entry.folderID,
                                           let folder = documentStore.folders.first(where: { $0.id == fID }) {
                                            Text("•")
                                            Label(folder.name, systemImage: "folder")
                                        }
                                    }
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.secondaryText)

                                    if audioHelper.playingEntryID == entry.id {
                                        HStack(spacing: 8) {
                                            Text(audioHelper.currentTimeText)
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(palette.secondaryText)
                                            Slider(
                                                value: Binding(
                                                    get: { audioHelper.playbackProgress },
                                                    set: { audioHelper.seek(toFraction: $0) }
                                                ),
                                                in: 0...1
                                            )
                                            .tint(accent)
                                            Text(audioHelper.totalTimeText)
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(palette.secondaryText)
                                        }
                                        .padding(.top, 2)
                                    }
                                }

                                Spacer()

                                HStack(spacing: 6) {
                                    if let url = historyStore.recordingURL(for: entry) {
                                        Button {
                                            audioHelper.togglePlayback(entryID: entry.id, url: url)
                                        } label: {
                                            Image(systemName: audioHelper.playingEntryID == entry.id ? "stop.circle.fill" : "play.circle")
                                                .font(.system(size: 16))
                                                .foregroundStyle(accent)
                                                .frame(width: 30, height: 30)
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    Button {
                                        onOpenReader(documentStore.documentOrFallback(from: entry, historyStore: historyStore))
                                    } label: {
                                        Image(systemName: "doc.richtext")
                                            .font(.system(size: 14))
                                            .foregroundStyle(palette.secondaryText)
                                            .frame(width: 30, height: 30)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Open in Reader")

                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(entry.finalText, forType: .string)
                                        localState.copiedID = entry.id
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                            if localState.copiedID == entry.id { localState.copiedID = nil }
                                        }
                                    } label: {
                                        Image(systemName: localState.copiedID == entry.id ? "checkmark" : "doc.on.doc")
                                            .font(.system(size: 14))
                                            .foregroundStyle(localState.copiedID == entry.id ? .green : palette.secondaryText)
                                            .frame(width: 30, height: 30)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Copy")
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(checked ? accent.opacity(isDark ? 0.14 : 0.08) : palette.cardBackground)
                                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(checked ? accent.opacity(0.55) : palette.divider, lineWidth: 1))
                            )
                            .settingAnchor("dict_\(entry.id)", highlightedID: scrollState.highlightedAnchor, accent: accent, cornerRadius: 11)
                        }
                    }
                    .padding(.bottom, 14)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 12)
    }

    private func statPill(_ title: String, _ value: String, _ icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
    }
}
