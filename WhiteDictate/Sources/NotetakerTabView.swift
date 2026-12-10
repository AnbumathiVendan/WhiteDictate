import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
final class NotetakerTabLocalState: ObservableObject {
    @Published var viewingNote: MarkdownNoteItem?
    @Published var copiedNoteID: String?
}

struct NotetakerTabView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var notetakerManager: NotetakerManager
    @ObservedObject var coordinator: DictationCoordinator
    @ObservedObject var hotkeyManager: HotkeyManager
    @ObservedObject var localState: NotetakerTabLocalState
    let isDark: Bool

    private let accentBlue = Color(red: 0.22, green: 0.56, blue: 1.0)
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
        ScrollView {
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
                            isRecordingNote ? "Stop & Save Note" : "Use Notetaker",
                            systemImage: isRecordingNote ? "stop.circle.fill" : "mic.badge.plus"
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isRecordingNote ? noteAmber : accentBlue)
                    .disabled(coordinator.state == .finalizing || (coordinator.state == .recording && !isRecordingNote))
                }
                .padding(.top, 18)

                storageFolderSection
                shortcutAndFormattingSection
                notesListSection
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
        .onAppear {
            notetakerManager.reloadNotes()
        }
        .onDisappear {
            if hotkeyManager.isCapturingNotetakerShortcut {
                hotkeyManager.isCapturingNotetakerShortcut = false
            }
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

                Button(notetakerManager.hasConfiguredFolder ? "Change…" : "Choose Folder…") {
                    _ = notetakerManager.ensureFolderSelected(forcePrompt: true)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentBlue)
                .controlSize(.small)
            }
        }
    }

    private var shortcutAndFormattingSection: some View {
        sectionCard(title: "Hotkey & Markdown Format") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notetaker Shortcut")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(primaryText)
                        Text("Press once to start recording a note, press again to save as .md")
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryText)
                    }

                    Spacer()

                    Button {
                        hotkeyManager.isCapturingNotetakerShortcut.toggle()
                    } label: {
                        Text(
                            hotkeyManager.isCapturingNotetakerShortcut
                                ? "Press keys… (Esc cancels)"
                                : ShortcutDisplay.format(
                                    keyCode: settingsStore.settings.notetakerHotkeyKeyCode,
                                    modifiers: settingsStore.settings.notetakerHotkeyModifiers
                                )
                        )
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(hotkeyManager.isCapturingNotetakerShortcut ? accentBlue : primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(hotkeyManager.isCapturingNotetakerShortcut ? accentBlue.opacity(0.20) : cardFill)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(hotkeyManager.isCapturingNotetakerShortcut ? accentBlue : cardBorder, lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)

                    Button("Reset") {
                        hotkeyManager.isCapturingNotetakerShortcut = false
                        settingsStore.settings.notetakerHotkeyKeyCode = UInt16(kVK_ANSI_N)
                        settingsStore.settings.notetakerHotkeyModifiers = CGEventFlags.maskAlternate.rawValue
                    }
                    .buttonStyle(.bordered)
                }

                Divider().opacity(0.35)

                Toggle("Format saved .md notes with AI (Title, Summary & Key Points)", isOn: $settingsStore.settings.notetakerUseAIFormatting)
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                VStack(spacing: 8) {
                    ForEach(notetakerManager.notes) { note in
                        HStack(alignment: .top, spacing: 10) {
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
                                    notetakerManager.deleteNote(note)
                                }
                            }
                        }
                        .padding(11)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.04) : Color.white.opacity(0.35))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                        )
                    }
                }
            }
        }
    }

    private func notePreviewSheet(_ note: MarkdownNoteItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.title)
                        .font(.system(size: 16, weight: .bold))
                    Text(note.filename)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open in Editor") {
                    NSWorkspace.shared.open(note.url)
                }
                .buttonStyle(.bordered)
                Button("Done") {
                    localState.viewingNote = nil
                }
                .buttonStyle(.borderedProminent)
                .tint(accentBlue)
            }

            Divider()

            ScrollView {
                Text(note.markdownContent)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .frame(width: 580, height: 460)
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
