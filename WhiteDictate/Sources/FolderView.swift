import AppKit
import Combine
import SwiftUI

@MainActor
final class FolderViewLocalState: ObservableObject {
    @Published var isRenaming: Bool = false
    @Published var renameDraft: String = ""
    @Published var showAddFromHistorySheet: Bool = false
    @Published var pickerSearchQuery: String = ""
    @Published var pickerTypeFilter: FolderPickerFilter = .all
    @Published var pendingDelete: PendingDeleteConfirmation?
    let docSelect = MultiSelectTracker<UUID>()
    let entrySelect = MultiSelectTracker<Int64>()
    let pickerDocSelect = MultiSelectTracker<UUID>()
    let pickerEntrySelect = MultiSelectTracker<Int64>()
    private var cancellables: Set<AnyCancellable> = []

    init() {
        docSelect.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        entrySelect.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        pickerDocSelect.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        pickerEntrySelect.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
    }
}

enum FolderPickerFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case transcriptions = "Transcriptions"
    case meetings = "Live Notes"
    case dictations = "Dictations"
    var id: String { rawValue }
}

struct FolderDetailView: View {
    let folder: TranscriptFolder
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var documentStore: TranscriptDocumentStore
    @ObservedObject var historyStore: HistoryStore
    @ObservedObject var localState: FolderViewLocalState
    let isDark: Bool

    let onOpenDocument: (TranscriptDocument) -> Void
    let onFolderDeleted: () -> Void

    private var palette: ThemePalette { ThemePalette(isDark: isDark) }
    private var accent: Color { ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark) }
    private var accentFg: Color { ThemePalette.accentForeground(hex: settingsStore.settings.accentColorHex, isDark: isDark) }

    private var folderDocs: [TranscriptDocument] {
        documentStore.documents(inFolderID: folder.id)
    }

    private var folderEntries: [TranscriptionEntry] {
        historyStore.entries.filter { $0.folderID == folder.id && $0.documentID == nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(accent)

                if localState.isRenaming {
                    TextField("Folder name", text: $localState.renameDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onSubmit {
                            documentStore.renameFolder(id: folder.id, to: localState.renameDraft)
                            localState.isRenaming = false
                        }
                    Button("Save") {
                        documentStore.renameFolder(id: folder.id, to: localState.renameDraft)
                        localState.isRenaming = false
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .foregroundStyle(accentFg)
                    .controlSize(.small)
                } else {
                    Text(folder.name)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                }

                Spacer()

                Button {
                    localState.pickerSearchQuery = ""
                    localState.pickerTypeFilter = .all
                    localState.pickerDocSelect.clear()
                    localState.pickerEntrySelect.clear()
                    localState.showAddFromHistorySheet = true
                } label: {
                    Label("Add from History", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accentFg)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .controlSize(.small)

                Button("Rename") {
                    localState.renameDraft = folder.name
                    localState.isRenaming = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Delete Folder", role: .destructive) {
                    localState.pendingDelete = PendingDeleteConfirmation(
                        title: "Delete Folder \"\(folder.name)\"?",
                        message: "This removes the folder organization. Your saved transcripts and recordings inside it will be kept as unfiled.",
                        confirmLabel: "Delete Folder"
                    ) {
                        documentStore.deleteFolder(id: folder.id)
                        historyStore.moveEntries(ids: Set(folderEntries.map(\.id)), toFolderID: nil)
                        onFolderDeleted()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.top, 18)

            let selDocCount = localState.docSelect.selectedIDs.count
            let selEntryCount = localState.entrySelect.selectedIDs.count
            if selDocCount + selEntryCount > 0 {
                HStack(spacing: 8) {
                    Text("\(selDocCount + selEntryCount) selected")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    Spacer()
                    Button("Remove from Folder") {
                        documentStore.moveDocuments(ids: localState.docSelect.selectedIDs, toFolderID: nil)
                        historyStore.moveEntries(ids: localState.entrySelect.selectedIDs, toFolderID: nil)
                        localState.docSelect.clear()
                        localState.entrySelect.clear()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Delete Permanently", role: .destructive) {
                        let docIDs = localState.docSelect.selectedIDs
                        let entryIDs = localState.entrySelect.selectedIDs
                        let count = docIDs.count + entryIDs.count
                        localState.pendingDelete = PendingDeleteConfirmation(
                            title: "Permanently Delete \(count) Item\(count == 1 ? "" : "s")?",
                            message: "This will permanently delete the selected transcript\(count == 1 ? "" : "s") and saved audio recording\(count == 1 ? "" : "s") from your Mac.",
                            confirmLabel: "Delete Permanently"
                        ) {
                            documentStore.deleteDocuments(ids: docIDs)
                            historyStore.deleteEntries(ids: entryIDs)
                            localState.docSelect.clear()
                            localState.entrySelect.clear()
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(palette.cardBackground))
            }

            if folderDocs.isEmpty && folderEntries.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 28))
                        .foregroundStyle(palette.secondaryText)
                    Text("This folder is empty")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("Add saved transcriptions, meetings, or dictations from History right away.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 400)
                    Button {
                        localState.showAddFromHistorySheet = true
                    } label: {
                        Label("Select from History…", systemImage: "plus")
                            .foregroundStyle(accentFg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        let docIDs = folderDocs.map(\.id)
                        ForEach(folderDocs) { doc in
                            let checked = localState.docSelect.selectedIDs.contains(doc.id)
                            HStack(spacing: 10) {
                                Button {
                                    localState.docSelect.toggle(id: doc.id, orderedIDs: docIDs)
                                } label: {
                                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 15))
                                        .foregroundStyle(checked ? accent : palette.secondaryText)
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    onOpenDocument(doc)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: doc.category.systemImage)
                                            .foregroundStyle(accent)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(doc.title)
                                                .font(.system(size: 13.5, weight: .semibold))
                                                .foregroundStyle(palette.primaryText)
                                            Text("\(doc.category.displayName) • \(doc.formattedDuration) • \(doc.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                                .font(.system(size: 11))
                                                .foregroundStyle(palette.secondaryText)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 11))
                                            .foregroundStyle(palette.secondaryText)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(11)
                            .background(RoundedRectangle(cornerRadius: 11).fill(palette.cardBackground))
                        }

                        let entryIDs = folderEntries.map(\.id)
                        ForEach(folderEntries) { entry in
                            let checked = localState.entrySelect.selectedIDs.contains(entry.id)
                            HStack(spacing: 10) {
                                Button {
                                    localState.entrySelect.toggle(id: entry.id, orderedIDs: entryIDs)
                                } label: {
                                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 15))
                                        .foregroundStyle(checked ? accent : palette.secondaryText)
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    onOpenDocument(documentStore.documentOrFallback(from: entry, historyStore: historyStore))
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: entry.sourceKind.systemImage)
                                            .foregroundStyle(accent)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(entry.finalText)
                                                .font(.system(size: 13))
                                                .foregroundStyle(palette.primaryText)
                                                .lineLimit(2)
                                            Text("\(entry.sourceKind.displayName) • \(entry.timestamp.formatted(date: .abbreviated, time: .shortened))")
                                                .font(.system(size: 11))
                                                .foregroundStyle(palette.secondaryText)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 11))
                                            .foregroundStyle(palette.secondaryText)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(11)
                            .background(RoundedRectangle(cornerRadius: 11).fill(palette.cardBackground))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 22)
        .sheet(isPresented: $localState.showAddFromHistorySheet) {
            addFromHistorySheet
        }
        .deleteConfirmationAlert($localState.pendingDelete)
    }

    private var addFromHistorySheet: some View {
        let q = localState.pickerSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateDocs = documentStore.documents.filter { doc in
            guard doc.folderID != folder.id else { return false }
            switch localState.pickerTypeFilter {
            case .all: break
            case .transcriptions: guard !documentStore.isLiveNoteDocument(doc) && doc.category != .dictation else { return false }
            case .meetings: guard documentStore.isLiveNoteDocument(doc) else { return false }
            case .dictations: return false
            }
            if q.isEmpty { return true }
            return doc.title.localizedCaseInsensitiveContains(q) || doc.previewSnippet.localizedCaseInsensitiveContains(q)
        }
        let candidateEntries = historyStore.entries.filter { entry in
            guard entry.folderID != folder.id && entry.documentID == nil else { return false }
            switch localState.pickerTypeFilter {
            case .all: break
            case .transcriptions: guard entry.sourceKind == .file else { return false }
            case .meetings: guard entry.sourceKind == .meeting || entry.sourceKind == .audioCapture else { return false }
            case .dictations: guard entry.sourceKind == .dictation else { return false }
            }
            if q.isEmpty { return true }
            return entry.finalText.localizedCaseInsensitiveContains(q)
        }

        let orderedDocIDs = candidateDocs.map(\.id)
        let orderedEntryIDs = candidateEntries.map(\.id)
        let totalSelected = localState.pickerDocSelect.selectedIDs.count + localState.pickerEntrySelect.selectedIDs.count

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Add Items to \"\(folder.name)\"")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Button("Close") { localState.showAddFromHistorySheet = false }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            HStack(spacing: 8) {
                TextField("Search transcripts, meetings, dictations…", text: $localState.pickerSearchQuery)
                    .textFieldStyle(.roundedBorder)

                Picker("", selection: $localState.pickerTypeFilter) {
                    ForEach(FolderPickerFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .labelsHidden()
                .frame(width: 136)
            }

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(candidateDocs) { doc in
                        let checked = localState.pickerDocSelect.selectedIDs.contains(doc.id)
                        Button {
                            localState.pickerDocSelect.toggle(id: doc.id, orderedIDs: orderedDocIDs)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 15))
                                    .foregroundStyle(checked ? accent : .secondary)
                                Image(systemName: doc.category.systemImage)
                                    .font(.system(size: 12))
                                    .foregroundStyle(accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(doc.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .lineLimit(1)
                                    Text("\(doc.category.displayName) • \(doc.formattedDuration)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(checked ? accent.opacity(0.14) : Color.primary.opacity(0.05)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(candidateEntries) { entry in
                        let checked = localState.pickerEntrySelect.selectedIDs.contains(entry.id)
                        Button {
                            localState.pickerEntrySelect.toggle(id: entry.id, orderedIDs: orderedEntryIDs)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 15))
                                    .foregroundStyle(checked ? accent : .secondary)
                                Image(systemName: entry.sourceKind.systemImage)
                                    .font(.system(size: 12))
                                    .foregroundStyle(accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.finalText)
                                        .font(.system(size: 12.5))
                                        .lineLimit(2)
                                    Text("\(entry.sourceKind.displayName) • \(entry.timestamp.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(checked ? accent.opacity(0.14) : Color.primary.opacity(0.05)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(minHeight: 280, maxHeight: 360)

            HStack {
                Text("\(totalSelected) selected (Shift+Click supported)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    documentStore.moveDocuments(ids: localState.pickerDocSelect.selectedIDs, toFolderID: folder.id)
                    historyStore.moveEntries(ids: localState.pickerEntrySelect.selectedIDs, toFolderID: folder.id)
                    localState.showAddFromHistorySheet = false
                } label: {
                    Text("Add to Folder (\(totalSelected))")
                        .foregroundStyle(accentFg)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(totalSelected == 0)
            }
        }
        .padding(18)
        .frame(width: 520)
    }
}
