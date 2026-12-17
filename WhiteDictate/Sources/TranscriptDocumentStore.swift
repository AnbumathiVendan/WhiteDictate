import Foundation

struct TranscriptFolder: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String
    var createdAt: Date

    init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

struct TranscriptDocument: Identifiable, Hashable, Codable {
    let id: UUID
    var createdAt: Date
    var title: String
    var category: TranscriptCategory
    var appOrSourceName: String?
    var mediaFilePath: String?
    var historyEntryID: Int64?
    var folderID: UUID?
    var durationMs: Int
    var languageCode: String
    var translatedLanguageCode: String?
    var segments: [TranscriptSegmentItem]
    var translatedSegments: [TranscriptSegmentItem]
    var speakerNames: [Int32: String]
    var summaryMarkdown: String?
    var qaHistory: [DocumentQAEntry]

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        title: String,
        category: TranscriptCategory,
        appOrSourceName: String? = nil,
        mediaFilePath: String? = nil,
        historyEntryID: Int64? = nil,
        folderID: UUID? = nil,
        durationMs: Int,
        languageCode: String = "auto",
        translatedLanguageCode: String? = nil,
        segments: [TranscriptSegmentItem],
        translatedSegments: [TranscriptSegmentItem] = [],
        speakerNames: [Int32: String] = [:],
        summaryMarkdown: String? = nil,
        qaHistory: [DocumentQAEntry] = []
    ) {
        self.id = id
        self.createdAt = createdAt
        self.title = title
        self.category = category
        self.appOrSourceName = appOrSourceName
        self.mediaFilePath = mediaFilePath
        self.historyEntryID = historyEntryID
        self.folderID = folderID
        self.durationMs = durationMs
        self.languageCode = languageCode
        self.translatedLanguageCode = translatedLanguageCode
        self.segments = segments
        self.translatedSegments = translatedSegments
        self.speakerNames = speakerNames
        self.summaryMarkdown = summaryMarkdown
        self.qaHistory = qaHistory
    }

    var distinctSpeakerIDs: [Int32] {
        let fromSegs = Set(segments.map(\.speakerID).filter { $0 > 0 })
        let fromNames = Set(speakerNames.keys.filter { $0 > 0 })
        return Array(fromSegs.union(fromNames)).sorted()
    }

    var previewSnippet: String {
        let joined = segments.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if !joined.isEmpty { return joined }
        return summaryMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var formattedDuration: String {
        let secs = max(0, durationMs / 1000)
        let h = secs / 3600
        let m = (secs % 3600) / 60
        let s = secs % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    var isVideoMedia: Bool {
        guard let mediaFilePath else { return false }
        let ext = URL(fileURLWithPath: mediaFilePath).pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "mkv", "webm"].contains(ext)
    }
}

struct PersonSummaryItem: Identifiable, Hashable {
    var id: String { name.lowercased() }
    let name: String
    let initials: String
    let colorIndex: Int32
    let count: Int
}

@MainActor
final class TranscriptDocumentStore: ObservableObject {
    @Published private(set) var documents: [TranscriptDocument] = []
    @Published private(set) var folders: [TranscriptFolder] = []
    @Published private(set) var peopleSummary: [PersonSummaryItem] = []

    let documentsDir: URL
    private let foldersURL: URL
    private let ioQueue = DispatchQueue(label: "com.anbu.whitedictate.docstore")
    var onCascadeDeleteHistoryForDocuments: ((Set<UUID>) -> Void)?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("WhiteDictate", isDirectory: true)
        self.documentsDir = base.appendingPathComponent("documents", isDirectory: true)
        self.foldersURL = base.appendingPathComponent("folders.json")
        try? FileManager.default.createDirectory(at: documentsDir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: documentsDir.path)
        loadFolders()
        reloadAll()
    }

    func reloadAll() {
        let dir = documentsDir
        ioQueue.async { [weak self] in
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { return }

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var loaded: [TranscriptDocument] = []
            for file in files where file.pathExtension.lowercased() == "json" {
                if let data = try? Data(contentsOf: file),
                   let doc = try? decoder.decode(TranscriptDocument.self, from: data) {
                    loaded.append(doc)
                }
            }
            loaded.sort { $0.createdAt > $1.createdAt }
            DispatchQueue.main.async {
                self?.documents = loaded
                self?.rebuildPeopleSummary()
            }
        }
    }

    @discardableResult
    func saveDocument(_ doc: TranscriptDocument) -> TranscriptDocument {
        if let idx = documents.firstIndex(where: { $0.id == doc.id }) {
            documents[idx] = doc
        } else {
            documents.insert(doc, at: 0)
        }
        documents.sort { $0.createdAt > $1.createdAt }
        rebuildPeopleSummary()
        persistToDisk(doc)
        return doc
    }

    func updateDocument(_ doc: TranscriptDocument) {
        _ = saveDocument(doc)
    }

    func deleteDocument(id: UUID, cascadeHistory: Bool = true) {
        deleteDocuments(ids: [id], cascadeHistory: cascadeHistory)
    }

    func deleteDocuments(ids: Set<UUID>, cascadeHistory: Bool = true) {
        guard !ids.isEmpty else { return }
        var audioPaths: [String] = []
        var jsonURLs: [URL] = []
        for id in ids {
            if let target = document(forID: id), let audioPath = target.mediaFilePath {
                audioPaths.append(audioPath)
            }
            jsonURLs.append(documentsDir.appendingPathComponent("\(id.uuidString).json"))
        }
        documents.removeAll { ids.contains($0.id) }
        rebuildPeopleSummary()
        let docsDirPath = documentsDir.path
        ioQueue.async {
            for url in jsonURLs {
                try? FileManager.default.removeItem(at: url)
            }
            for audioPath in audioPaths where audioPath.hasPrefix(docsDirPath) {
                try? FileManager.default.removeItem(atPath: audioPath)
            }
        }
        if cascadeHistory {
            onCascadeDeleteHistoryForDocuments?(ids)
        }
    }

    func clearAllDocumentsWithoutCascade() {
        let allIDs = Set(documents.map(\.id))
        guard !allIDs.isEmpty else { return }
        deleteDocuments(ids: allIDs, cascadeHistory: false)
    }

    func moveDocuments(ids: Set<UUID>, toFolderID folderID: UUID?) {
        guard !ids.isEmpty else { return }
        for idx in documents.indices where ids.contains(documents[idx].id) {
            documents[idx].folderID = folderID
            persistToDisk(documents[idx])
        }
    }

    func documents(inFolderID folderID: UUID) -> [TranscriptDocument] {
        documents.filter { $0.folderID == folderID }
    }

    func mergeImportedFolders(_ imported: [TranscriptFolder]) {
        guard !imported.isEmpty else { return }
        var changed = false
        for folder in imported {
            let clean = folder.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let existsByID = folders.contains { $0.id == folder.id }
            let existsByName = folders.contains { $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame }
            if !existsByID && !existsByName {
                folders.append(TranscriptFolder(id: folder.id, name: clean, createdAt: folder.createdAt))
                changed = true
            }
        }
        if changed {
            folders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            saveFolders()
        }
    }

    func createFolder(name: String) -> TranscriptFolder? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let folder = TranscriptFolder(name: clean)
        folders.append(folder)
        folders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        saveFolders()
        return folder
    }

    func renameFolder(id: UUID, to newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[idx].name = clean
        folders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        saveFolders()
    }

    func deleteFolder(id: UUID) {
        folders.removeAll { $0.id == id }
        for idx in documents.indices where documents[idx].folderID == id {
            documents[idx].folderID = nil
            persistToDisk(documents[idx])
        }
        saveFolders()
    }

    private func loadFolders() {
        guard let data = try? Data(contentsOf: foldersURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let decoded = try? dec.decode([TranscriptFolder].self, from: data) {
            folders = decoded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private func saveFolders() {
        let snapshot = folders
        let url = foldersURL
        ioQueue.async {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted]
            enc.dateEncodingStrategy = .iso8601
            if let data = try? enc.encode(snapshot) {
                try? data.write(to: url, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
        }
    }

    func document(forID id: UUID) -> TranscriptDocument? {
        documents.first { $0.id == id }
    }

    func document(forHistoryEntryID historyID: Int64) -> TranscriptDocument? {
        documents.first { $0.historyEntryID == historyID }
    }

    /// Creates a rich transient TranscriptDocument wrapper for older History entries
    /// that predate the v2.1.0 document store.
    func documentOrFallback(from entry: TranscriptionEntry, historyStore: HistoryStore) -> TranscriptDocument {
        if let docID = entry.documentID, let exact = document(forID: docID) {
            return exact
        }
        if let existing = document(forHistoryEntryID: entry.id) {
            return existing
        }
        if entry.sourceKind == .meeting || entry.sourceKind == .audioCapture {
            if let liveMatch = liveNoteDocuments.first(where: {
                abs($0.createdAt.timeIntervalSince(entry.timestamp)) < 120
            }) {
                return liveMatch
            }
        } else if entry.sourceKind == .file {
            if let fileMatch = transcriptionDocuments.first(where: {
                abs($0.createdAt.timeIntervalSince(entry.timestamp)) < 120
            }) {
                return fileMatch
            }
        }
        let wavPath = historyStore.recordingURL(for: entry)?.path
        let durMs = max(entry.durationMs, 1000)
        let seg = TranscriptSegmentItem(
            t0Ms: 0,
            t1Ms: Int64(durMs),
            speakerID: 0,
            text: entry.finalText
        )
        return TranscriptDocument(
            createdAt: entry.timestamp,
            title: entry.fileName ?? "Dictation — \(entry.timestamp.formatted(date: .abbreviated, time: .shortened))",
            category: entry.fileName == nil ? .dictation : .voiceMemo,
            appOrSourceName: entry.fileName,
            mediaFilePath: wavPath,
            historyEntryID: entry.id,
            durationMs: durMs,
            segments: entry.finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [seg]
        )
    }

    func renameSpeaker(inDocumentID id: UUID, speakerID: Int32, to newName: String) {
        guard var doc = document(forID: id) else { return }
        let cleaned = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            doc.speakerNames.removeValue(forKey: speakerID)
        } else {
            doc.speakerNames[speakerID] = cleaned
        }
        updateDocument(doc)
    }

    func assignSegmentSpeaker(inDocumentID id: UUID, segmentID: UUID, speakerID: Int32) {
        guard var doc = document(forID: id),
              let idx = doc.segments.firstIndex(where: { $0.id == segmentID }) else { return }
        doc.segments[idx].speakerID = speakerID
        updateDocument(doc)
    }

    func addCustomSpeaker(inDocumentID id: UUID, name: String) -> Int32? {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, var doc = document(forID: id) else { return nil }
        let nextID = (doc.distinctSpeakerIDs.max() ?? 0) + 1
        doc.speakerNames[nextID] = cleaned
        updateDocument(doc)
        return nextID
    }

    func updateCategory(inDocumentID id: UUID, category: TranscriptCategory) {
        guard var doc = document(forID: id) else { return }
        doc.category = category
        updateDocument(doc)
    }

    func isLiveNoteDocument(_ doc: TranscriptDocument) -> Bool {
        if doc.category == .meeting || doc.category == .liveNote { return true }
        if let path = doc.mediaFilePath,
           path.contains("/documents/audio-") || path.contains("/documents/meeting-") {
            return true
        }
        return false
    }

    var transcriptionDocuments: [TranscriptDocument] {
        documents.filter { !isLiveNoteDocument($0) && $0.category != .dictation }
    }

    var liveNoteDocuments: [TranscriptDocument] {
        documents.filter { isLiveNoteDocument($0) }
    }

    var meetingDocuments: [TranscriptDocument] {
        liveNoteDocuments
    }

    func documents(featuringPersonName name: String) -> [TranscriptDocument] {
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return documents }
        return documents.filter { doc in
            doc.distinctSpeakerIDs.contains { spkID in
                guard let custom = doc.speakerNames[spkID]?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !custom.isEmpty,
                      !Self.isGenericPersonPlaceholder(custom) else {
                    return false
                }
                return custom.lowercased() == target
            }
        }
    }

    private static func isGenericPersonPlaceholder(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.range(of: #"^(person|speaker)\s+\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func rebuildPeopleSummary() {
        var counts: [String: (display: String, colorID: Int32, docIDs: Set<UUID>)] = [:]
        for doc in documents {
            for spkID in doc.distinctSpeakerIDs {
                guard let custom = doc.speakerNames[spkID]?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !custom.isEmpty,
                      !Self.isGenericPersonPlaceholder(custom) else {
                    continue
                }
                let key = custom.lowercased()
                if var existing = counts[key] {
                    existing.docIDs.insert(doc.id)
                    counts[key] = existing
                } else {
                    counts[key] = (display: custom, colorID: spkID, docIDs: [doc.id])
                }
            }
        }
        peopleSummary = counts.values
            .map { entry in
                PersonSummaryItem(
                    name: entry.display,
                    initials: Self.computeInitials(from: entry.display),
                    colorIndex: entry.colorID,
                    count: entry.docIDs.count
                )
            }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }

    private static func computeInitials(from name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace })
        if words.count >= 2, let a = words[0].first, let b = words[1].first {
            return String([a, b]).uppercased()
        }
        return String(name.prefix(2)).uppercased()
    }

    private func persistToDisk(_ doc: TranscriptDocument) {
        let url = documentsDir.appendingPathComponent("\(doc.id.uuidString).json")
        ioQueue.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(doc) else { return }
            try? data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}
