import AppKit
import Foundation

struct MarkdownNoteItem: Identifiable, Hashable {
    let id: String
    let url: URL
    let title: String
    let modifiedAt: Date
    let preview: String
    let markdownContent: String

    var filename: String { url.lastPathComponent }
}

@MainActor
final class NotetakerManager: ObservableObject {
    @Published private(set) var notes: [MarkdownNoteItem] = []
    @Published var lastSavedNote: MarkdownNoteItem?

    private let settingsStore: SettingsStore
    weak var documentStore: TranscriptDocumentStore?
    var onCascadeDeleteHistoryForNote: ((MarkdownNoteItem) -> Void)?

    init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
        reloadNotes()
    }

    var notesFolderURL: URL? {
        let path = settingsStore.settings.notetakerFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    var hasConfiguredFolder: Bool {
        guard let url = notesFolderURL else { return false }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Ensures a notes directory is selected; prompts with an NSOpenPanel when missing or when `forcePrompt` is true.
    @discardableResult
    func ensureFolderSelected(forcePrompt: Bool = false) -> URL? {
        if !forcePrompt, let existing = notesFolderURL {
            try? FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
            return existing
        }

        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Choose Notetaker Storage Folder"
        panel.message = "Select where WhiteDictate should save your Markdown (.md) notes."
        panel.prompt = "Store Notes Here"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let existing = notesFolderURL {
            panel.directoryURL = existing
        } else {
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
        }

        guard panel.runModal() == .OK, let selected = panel.url else {
            return nil
        }

        settingsStore.settings.notetakerFolderPath = selected.path
        reloadNotes()
        return selected
    }

    func reloadNotes() {
        guard let folder = notesFolderURL else {
            notes = []
            return
        }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            notes = []
            return
        }

        var loaded: [MarkdownNoteItem] = []
        for url in files where url.pathExtension.lowercased() == "md" {
            guard let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let attrs = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            let modDate = attrs?.contentModificationDate ?? Date.distantPast
            let title = parseTitle(from: content, fallbackURL: url)
            let preview = parsePreview(from: content)
            loaded.append(
                MarkdownNoteItem(
                    id: url.path,
                    url: url,
                    title: title,
                    modifiedAt: modDate,
                    preview: preview,
                    markdownContent: content
                )
            )
        }

        notes = loaded.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    @discardableResult
    func saveNote(title: String, markdown: String, date: Date = Date(), recordDocument: Bool = false) -> MarkdownNoteItem? {
        guard let folder = ensureFolderSelected(forcePrompt: false) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = df.string(from: date)
        let slug = slugify(title)
        let filename = slug.isEmpty ? "\(stamp)_note.md" : "\(stamp)_\(slug).md"
        var fileURL = folder.appendingPathComponent(filename)

        var counter = 2
        while FileManager.default.fileExists(atPath: fileURL.path) {
            let altName = slug.isEmpty ? "\(stamp)_note-\(counter).md" : "\(stamp)_\(slug)-\(counter).md"
            fileURL = folder.appendingPathComponent(altName)
            counter += 1
        }

        do {
            try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
            reloadNotes()
            let saved = notes.first(where: { $0.url == fileURL })
            lastSavedNote = saved
            _ = recordDocument
            return saved
        } catch {
            print("[WhiteDictate] Failed to save Markdown note: \(error.localizedDescription)")
            return nil
        }
    }

    @discardableResult
    func updateNote(_ note: MarkdownNoteItem, markdown: String) -> MarkdownNoteItem? {
        do {
            try markdown.write(to: note.url, atomically: true, encoding: .utf8)
            reloadNotes()
            return notes.first(where: { $0.url == note.url })
        } catch {
            print("[WhiteDictate] Failed to update Markdown note: \(error.localizedDescription)")
            return nil
        }
    }

    func deleteNote(_ note: MarkdownNoteItem, cascadeHistory: Bool = true) {
        try? FileManager.default.removeItem(at: note.url)
        if lastSavedNote?.id == note.id {
            lastSavedNote = nil
        }
        reloadNotes()
        if cascadeHistory {
            onCascadeDeleteHistoryForNote?(note)
        }
    }

    func deleteNotesMatching(entries: [TranscriptionEntry]) {
        guard !entries.isEmpty else { return }
        reloadNotes()
        var deletedAny = false
        for entry in entries where entry.sourceKind == .notetaker {
            let targetFilename = entry.noteFilename?.trimmingCharacters(in: .whitespacesAndNewlines)
            let entryTrimmed = entry.finalText.trimmingCharacters(in: .whitespacesAndNewlines)
            let matched: MarkdownNoteItem? = {
                if let fname = targetFilename, !fname.isEmpty,
                   let exactFile = notes.first(where: { $0.filename == fname }) {
                    return exactFile
                }
                if !entryTrimmed.isEmpty,
                   let exactBody = notes.first(where: { $0.markdownContent.trimmingCharacters(in: .whitespacesAndNewlines) == entryTrimmed }) {
                    return exactBody
                }
                return notes.min(by: {
                    abs($0.modifiedAt.timeIntervalSince(entry.timestamp)) < abs($1.modifiedAt.timeIntervalSince(entry.timestamp))
                }).flatMap { abs($0.modifiedAt.timeIntervalSince(entry.timestamp)) < 120 ? $0 : nil }
            }()
            if let note = matched {
                try? FileManager.default.removeItem(at: note.url)
                if lastSavedNote?.id == note.id {
                    lastSavedNote = nil
                }
                deletedAny = true
            }
        }
        if deletedAny {
            reloadNotes()
        }
    }

    func deleteAllNotesWithoutCascade() {
        reloadNotes()
        for note in notes {
            try? FileManager.default.removeItem(at: note.url)
        }
        lastSavedNote = nil
        reloadNotes()
    }

    func revealNotesFolder() {
        if let folder = notesFolderURL {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
    }

    func revealNoteInFinder(_ note: MarkdownNoteItem) {
        NSWorkspace.shared.activateFileViewerSelecting([note.url])
    }

    private func parseTitle(from md: String, fallbackURL: URL) -> String {
        for line in md.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# ") {
                let heading = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty { return heading }
            }
        }
        return fallbackURL.deletingPathExtension().lastPathComponent
    }

    private func parsePreview(from md: String) -> String {
        let lines = md.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !($0.hasPrefix("_") && $0.hasSuffix("_")) }
        let joined = lines.joined(separator: " ")
        return String(joined.prefix(180))
    }

    private func slugify(_ raw: String) -> String {
        let lowered = raw.lowercased()
        let allowed = lowered.map { ch -> Character in
            if ch.isLetter || ch.isNumber { return ch }
            return "-"
        }
        let collapsed = String(allowed)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String(collapsed.prefix(48))
    }
}
