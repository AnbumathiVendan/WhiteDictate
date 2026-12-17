import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

@MainActor
final class NotetakerTabLocalState: ObservableObject {
    @Published var viewingNote: MarkdownNoteItem?
    @Published var isEditingViewingNote: Bool = false
    @Published var editingNoteContent: String = ""
    @Published var copiedNoteID: String?
    @Published var searchText: String = ""
    let multiSelect = MultiSelectTracker<String>()
    private var selectCancellable: AnyCancellable?

    init() {
        selectCancellable = multiSelect.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}

struct NotetakerTabView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var notetakerManager: NotetakerManager
    @ObservedObject var coordinator: DictationCoordinator
    @ObservedObject var hotkeyManager: HotkeyManager
    @ObservedObject var localState: NotetakerTabLocalState
    @ObservedObject var scrollState: SettingsWindowLocalState
    let isDark: Bool

    private var accentBlue: Color {
        ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private var accentFg: Color {
        ThemePalette.accentForeground(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private let noteAmber = Color(red: 1.0, green: 0.68, blue: 0.24)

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

    private var isRecordingNote: Bool {
        coordinator.state == .recording && coordinator.sessionKind == .notetaker
    }

    var body: some View {
        SearchScrollContainer(
            pendingAnchor: $scrollState.pendingScrollAnchor,
            highlightedAnchor: $scrollState.highlightedAnchor
        ) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center) {
                    Text("Notetaker")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(primaryText)

                    Spacer()

                    Button {
                        useNotetakerAction()
                    } label: {
                        Label(
                            isRecordingNote ? "Stop & Review Note" : (coordinator.state == .noteReview ? "Reviewing Note…" : "Use Notetaker"),
                            systemImage: isRecordingNote ? "stop.circle.fill" : "mic.badge.plus"
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(isRecordingNote ? .white : accentFg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isRecordingNote ? noteAmber : accentBlue)
                    .disabled(coordinator.state == .finalizing || coordinator.state == .noteReview || (coordinator.state == .recording && !isRecordingNote))
                }
                .padding(.top, 18)

                storageFolderSection
                    .settingAnchor("notetaker_folder", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)
                shortcutAndFormattingSection
                    .settingAnchor("notetaker_hotkey", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)
                notesListSection
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
        .onAppear {
            notetakerManager.reloadNotes()
        }
        .onDisappear {
            if hotkeyManager.captureTarget == .notetaker {
                hotkeyManager.captureTarget = nil
            }
            settingsStore.clearShortcutConflict()
        }
        .onChange(of: localState.viewingNote) { _, newNote in
            localState.isEditingViewingNote = false
            localState.editingNoteContent = newNote?.markdownContent ?? ""
        }
        .sheet(item: $localState.viewingNote) { note in
            notePreviewSheet(note)
        }
    }

    private func useNotetakerAction() {
        if isRecordingNote {
            coordinator.stopDictation()
            return
        }
        if !notetakerManager.hasConfiguredFolder {
            // Ask where to store .md notes before starting
            guard notetakerManager.ensureFolderSelected(forcePrompt: true) != nil else { return }
        }
        coordinator.startNotetaker()
    }

    private var storageFolderSection: some View {
        sectionCard(title: "Notes Storage (.md)") {
            HStack(spacing: 12) {
                Image(systemName: notetakerManager.hasConfiguredFolder ? "folder.fill" : "folder.badge.questionmark")
                    .font(.system(size: 18))
                    .foregroundStyle(notetakerManager.hasConfiguredFolder ? noteAmber : accentBlue)

                VStack(alignment: .leading, spacing: 3) {
                    Text(notetakerManager.hasConfiguredFolder ? "Markdown Notes Folder" : "No Folder Selected")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text(notetakerManager.hasConfiguredFolder ? settingsStore.settings.notetakerFolderPath : "Press Use Notetaker or Choose Folder to pick where .md notes are saved.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                if notetakerManager.hasConfiguredFolder {
                    Button("Reveal") {
                        notetakerManager.revealNotesFolder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    _ = notetakerManager.ensureFolderSelected(forcePrompt: true)
                } label: {
                    Text(notetakerManager.hasConfiguredFolder ? "Change…" : "Choose Folder…")
                        .foregroundStyle(accentFg)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentBlue)
                .controlSize(.small)
            }
        }
    }

    private var shortcutAndFormattingSection: some View {
        sectionCard(title: "Hotkey, Activation & Markdown") {
            VStack(alignment: .leading, spacing: 12) {
                ShortcutCaptureRow(
                    settingsStore: settingsStore,
                    hotkeyManager: hotkeyManager,
                    target: .notetaker,
                    title: "Notetaker Shortcut",
                    subtitle: "Starts voice capture and opens a compact preview where you can edit, Save (.md), or Delete.",
                    isDark: isDark
                )

                Divider().opacity(0.35)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Notetaker Trigger Mode")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(primaryText)
                        Spacer()
                        Picker("", selection: $settingsStore.settings.notetakerActivationMode) {
                            ForEach(ActivationMode.allCases) { mode in
                                Text(mode.shortName).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                    }
                    Text(settingsStore.settings.notetakerActivationMode.explanation)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)

                    if settingsStore.settings.notetakerActivationMode == .holdOrToggle {
                        HStack {
                            Text("Smart Hold Threshold")
                                .font(.system(size: 12.5))
                                .foregroundStyle(primaryText)
                            Slider(
                                value: Binding(
                                    get: { Double(settingsStore.settings.notetakerHoldThresholdMs) },
                                    set: { settingsStore.settings.notetakerHoldThresholdMs = Int($0) }
                                ),
                                in: 150...600,
                                step: 25
                            )
                            Text("\(settingsStore.settings.notetakerHoldThresholdMs) ms")
                                .monospacedDigit()
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryText)
                                .frame(width: 54, alignment: .trailing)
                        }
                        .padding(.top, 4)
                    }
                }

                Divider().opacity(0.35)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Format Saved .md Notes with AI")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(primaryText)
                        Text("Automatically structure notes with a title, summary, and bullet key points.")
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                    }
                    Spacer()
                    Toggle("", isOn: $settingsStore.settings.notetakerUseAIFormatting)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(6)
                .settingAnchor("notetaker_ai", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)
                .animation(.easeInOut(duration: 0.16), value: settingsStore.settings.notetakerUseAIFormatting)
            }
        }
    }

    private var notesListSection: some View {
        sectionCard(title: "Saved Notes (\(notetakerManager.notes.count))", headerAction: {
            Button {
                notetakerManager.reloadNotes()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(secondaryText)
            }
            .buttonStyle(.plain)
            .help("Refresh notes")
        }) {
            if notetakerManager.notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(notetakerManager.hasConfiguredFolder ? "No Markdown notes found in this folder yet." : "Select a folder or press Use Notetaker to record your first Markdown note.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(secondaryText)
                }
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(secondaryText)
                        TextField("Search notes…", text: $localState.searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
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
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.60))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                    )

                    let query = localState.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let filteredNotes = query.isEmpty
                        ? notetakerManager.notes
                        : notetakerManager.notes.filter {
                            $0.title.localizedCaseInsensitiveContains(query)
                                || $0.markdownContent.localizedCaseInsensitiveContains(query)
                                || $0.filename.localizedCaseInsensitiveContains(query)
                        }
                    let orderedIDs = filteredNotes.map(\.id)
                    let selectedCount = localState.multiSelect.selectedIDs.count

                    if !filteredNotes.isEmpty {
                        HStack(spacing: 8) {
                            if selectedCount > 0 {
                                Button("Delete (\(selectedCount))", role: .destructive) {
                                    let idsToDelete = localState.multiSelect.selectedIDs
                                    let notesToDelete = filteredNotes.filter { idsToDelete.contains($0.id) }
                                    let count = notesToDelete.count
                                    scrollState.pendingDelete = PendingDeleteConfirmation(
                                        title: "Delete \(count) Note\(count == 1 ? "" : "s")?",
                                        message: "This will permanently delete the selected Markdown note\(count == 1 ? "" : "s") and matching History entries. This cannot be undone.",
                                        confirmLabel: "Delete"
                                    ) {
                                        for n in notesToDelete {
                                            notetakerManager.deleteNote(n)
                                        }
                                        localState.multiSelect.clear()
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button("Clear") {
                                    localState.multiSelect.clear()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryText)
                            } else {
                                Button("Select All") {
                                    localState.multiSelect.selectAll(orderedIDs)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Spacer()
                        }
                    }

                    if filteredNotes.isEmpty {
                        Text("No matching notes for \"\(query)\".")
                            .font(.system(size: 12))
                            .foregroundStyle(secondaryText)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(filteredNotes) { note in
                        let checked = localState.multiSelect.selectedIDs.contains(note.id)
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                localState.multiSelect.toggle(id: note.id, orderedIDs: orderedIDs)
                            } label: {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 15))
                                    .foregroundStyle(checked ? accentBlue : secondaryText)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Click to select • Shift+Click to select range")

                            VStack(alignment: .leading, spacing: 4) {
                                Text(note.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(primaryText)
                                    .lineLimit(1)
                                if !note.preview.isEmpty {
                                    Text(note.preview)
                                        .font(.system(size: 12))
                                        .foregroundStyle(secondaryText)
                                        .lineLimit(2)
                                }
                                Text("\(note.modifiedAt.formatted(date: .abbreviated, time: .shortened)) • \(note.filename)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(secondaryText.opacity(0.85))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                localState.viewingNote = note
                            }

                            HStack(spacing: 8) {
                                actionIconButton("doc.text.magnifyingglass", color: accentBlue, help: "View Markdown") {
                                    localState.viewingNote = note
                                }
                                actionIconButton("folder", color: primaryText.opacity(0.82), help: "Reveal in Finder") {
                                    notetakerManager.revealNoteInFinder(note)
                                }
                                actionIconButton(
                                    localState.copiedNoteID == note.id ? "checkmark" : "doc.on.doc",
                                    color: localState.copiedNoteID == note.id ? Color(red: 0.25, green: 0.85, blue: 0.50) : primaryText.opacity(0.82),
                                    help: "Copy Markdown"
                                ) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(note.markdownContent, forType: .string)
                                    localState.copiedNoteID = note.id
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                        if localState.copiedNoteID == note.id { localState.copiedNoteID = nil }
                                    }
                                }
                                actionIconButton("trash", color: Color(red: 0.96, green: 0.36, blue: 0.36), help: "Delete Note") {
                                    scrollState.pendingDelete = PendingDeleteConfirmation(
                                        title: "Delete Note \"\(note.title)\"?",
                                        message: "This will permanently delete \"\(note.filename)\" from your Notes folder. This cannot be undone.",
                                        confirmLabel: "Delete"
                                    ) {
                                        notetakerManager.deleteNote(note)
                                    }
                                }
                            }
                        }
                        .padding(11)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(checked ? accentBlue.opacity(isDark ? 0.14 : 0.08) : (isDark ? Color.white.opacity(0.04) : Color.white.opacity(0.35)))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(checked ? accentBlue.opacity(0.55) : cardBorder, lineWidth: 1))
                        )
                        .settingAnchor("note_\(note.id)", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 10)
                        }
                    }
                }
            }
        }
    }

    private func notePreviewSheet(_ note: MarkdownNoteItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.title)
                        .font(.system(size: 16.5, weight: .bold))
                        .foregroundStyle(primaryText)
                    Text(note.filename)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(secondaryText)
                }
                Spacer()

                if localState.isEditingViewingNote {
                    Button("Cancel") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            localState.editingNoteContent = note.markdownContent
                            localState.isEditingViewingNote = false
                        }
                    }
                    .buttonStyle(.bordered)

                    Button {
                        if let updated = notetakerManager.updateNote(note, markdown: localState.editingNoteContent) {
                            localState.viewingNote = updated
                        }
                        withAnimation(.easeInOut(duration: 0.15)) {
                            localState.isEditingViewingNote = false
                        }
                    } label: {
                        Label("Save", systemImage: "checkmark")
                            .foregroundStyle(accentFg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentBlue)
                } else {
                    Button {
                        localState.editingNoteContent = note.markdownContent
                        withAnimation(.easeInOut(duration: 0.15)) {
                            localState.isEditingViewingNote = true
                        }
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    .buttonStyle(.bordered)

                    Button("Open in Editor") {
                        NSWorkspace.shared.open(note.url)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        localState.viewingNote = nil
                    } label: {
                        Text("Done")
                            .foregroundStyle(accentFg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentBlue)
                }
            }

            Divider()

            if localState.isEditingViewingNote {
                TextEditor(text: $localState.editingNoteContent)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(primaryText)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isDark ? Color.black.opacity(0.28) : Color.black.opacity(0.04))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(cardBorder, lineWidth: 1)
                            )
                    )
            } else {
                ScrollView {
                    MarkdownDocumentView(markdown: note.markdownContent, isDark: isDark)
                        .textSelection(.enabled)
                        .padding(6)
                }
            }
        }
        .padding(20)
        .frame(width: 640, height: 520)
        .preferredColorScheme(isDark ? .dark : .light)
    }

    private func actionIconButton(_ systemName: String, color: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.05))
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func sectionCard<HeaderAction: View, Content: View>(
        title: String,
        @ViewBuilder headerAction: () -> HeaderAction = { EmptyView() },
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title.uppercased())
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(secondaryText)
                    .padding(.leading, 4)
                Spacer()
                headerAction()
            }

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
}
