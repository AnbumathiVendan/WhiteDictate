import Foundation
import SQLite3

enum HistorySourceKind: String, CaseIterable, Codable {
    case dictation
    case notetaker
    case file
    case audioCapture = "audio_capture"
    case meeting

    var displayName: String {
        switch self {
        case .dictation: return "Dictation"
        case .notetaker: return "Notetaker"
        case .file: return "Transcription"
        case .audioCapture, .meeting: return "Live Notes"
        }
    }

    var systemImage: String {
        switch self {
        case .dictation: return "mic.fill"
        case .notetaker: return "note.text"
        case .file: return "doc.text.fill"
        case .audioCapture, .meeting: return "waveform.and.mic"
        }
    }
}

struct TranscriptionEntry: Identifiable, Hashable {
    let id: Int64
    let timestamp: Date
    let fileName: String?
    let durationMs: Int
    let rawText: String
    let finalText: String
    let sourceKind: HistorySourceKind
    let documentID: UUID?
    let folderID: UUID?
    let noteFilename: String?

    init(
        id: Int64,
        timestamp: Date,
        fileName: String?,
        durationMs: Int,
        rawText: String,
        finalText: String,
        sourceKind: HistorySourceKind = .dictation,
        documentID: UUID? = nil,
        folderID: UUID? = nil,
        noteFilename: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.fileName = fileName
        self.durationMs = durationMs
        self.rawText = rawText
        self.finalText = finalText
        self.sourceKind = sourceKind
        self.documentID = documentID
        self.folderID = folderID
        self.noteFilename = noteFilename
    }
}

struct UsageStats: Equatable {
    let totalRecordings: Int
    let totalWords: Int
    let totalDurationMs: Int

    static let empty = UsageStats(totalRecordings: 0, totalWords: 0, totalDurationMs: 0)

    var formattedDuration: String {
        let secs = max(0, totalDurationMs / 1000)
        if secs < 60 {
            return "\(secs)s"
        }
        let mins = secs / 60
        let rem = secs % 60
        if mins < 60 {
            return rem > 0 ? "\(mins)m \(rem)s" : "\(mins)m"
        }
        let hrs = mins / 60
        let remMins = mins % 60
        return "\(hrs)h \(remMins)m"
    }

    var averageWPM: Int {
        guard totalDurationMs >= 1000, totalWords > 0 else { return 0 }
        let minutes = Double(totalDurationMs) / 60000.0
        return max(1, Int(round(Double(totalWords) / minutes)))
    }

    var formattedTimeSaved: String {
        guard totalWords > 0 else { return "0m" }
        // Compare speaking time against average ~40 WPM keyboard typing
        let typingMinutes = Double(totalWords) / 40.0
        let speakingMinutes = Double(totalDurationMs) / 60000.0
        let savedSecs = max(0, Int(round((typingMinutes - speakingMinutes) * 60.0)))
        if savedSecs < 60 {
            return "\(savedSecs)s"
        }
        let mins = savedSecs / 60
        if mins < 60 {
            return "\(mins)m"
        }
        return "\(mins / 60)h \(mins % 60)m"
    }
}

final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [TranscriptionEntry] = []
    @Published private(set) var dictationEntries: [TranscriptionEntry] = []
    @Published private(set) var usageStats: UsageStats = .empty
    @Published private(set) var dictationUsageStats: UsageStats = .empty

    let recordingsDir: URL
    private let dbURL: URL
    private let queue = DispatchQueue(label: "com.anbu.whitedictate.history")
    private var db: OpaquePointer?
    var onCascadeDeleteDocumentIDs: ((Set<UUID>) -> Void)?
    var onCascadeDeleteNotetakerEntries: (([TranscriptionEntry]) -> Void)?
    var onCascadeClearAllDocumentsAndNotes: (() -> Void)?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("WhiteDictate", isDirectory: true)
        self.recordingsDir = base.appendingPathComponent("recordings", isDirectory: true)
        self.dbURL = base.appendingPathComponent("history.db")

        try? FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: recordingsDir.path)
        openDatabase()
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dbURL.path)
        reload()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private func openDatabase() {
        if sqlite3_open(dbURL.path, &db) != SQLITE_OK {
            print("[WhiteDictate] Failed to open history.db")
            return
        }
        let sql = """
        CREATE TABLE IF NOT EXISTS transcriptions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp REAL NOT NULL,
            file_name TEXT,
            duration_ms INTEGER NOT NULL,
            raw_text TEXT NOT NULL,
            final_text TEXT NOT NULL,
            source_kind TEXT NOT NULL DEFAULT 'dictation',
            document_id TEXT,
            folder_id TEXT,
            note_filename TEXT
        );
        """
        sqlite3_exec(db, sql, nil, nil, nil)
        sqlite3_exec(db, "ALTER TABLE transcriptions ADD COLUMN source_kind TEXT NOT NULL DEFAULT 'dictation';", nil, nil, nil)
        sqlite3_exec(db, "ALTER TABLE transcriptions ADD COLUMN document_id TEXT;", nil, nil, nil)
        sqlite3_exec(db, "ALTER TABLE transcriptions ADD COLUMN folder_id TEXT;", nil, nil, nil)
        sqlite3_exec(db, "ALTER TABLE transcriptions ADD COLUMN note_filename TEXT;", nil, nil, nil)
    }

    func reload(limit: Int = 250) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let query = "SELECT id, timestamp, file_name, duration_ms, raw_text, final_text, source_kind, document_id, folder_id, note_filename FROM transcriptions ORDER BY timestamp DESC LIMIT ?;"
            var stmt: OpaquePointer?
            var list: [TranscriptionEntry] = []

            if sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int(stmt, 1, Int32(limit))
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let id = sqlite3_column_int64(stmt, 0)
                    let ts = sqlite3_column_double(stmt, 1)
                    let fileName = sqlite3_column_text(stmt, 2).map { String(cString: $0) }
                    let dur = Int(sqlite3_column_int(stmt, 3))
                    let raw = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
                    let fin = sqlite3_column_text(stmt, 5).map { String(cString: $0) } ?? ""
                    let kindRaw = sqlite3_column_text(stmt, 6).map { String(cString: $0) } ?? "dictation"
                    var kind = HistorySourceKind(rawValue: kindRaw) ?? .dictation
                    // Reclassify legacy meeting/file rows that were stored before source_kind existed
                    if kindRaw == "dictation" && fileName == nil {
                        let trim = fin.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trim.hasPrefix("# ") && (trim.contains("## Summary") || trim.contains("## Key Decisions") || trim.contains("## Key Points")) {
                            kind = trim.contains("Timestamped Transcript") ? .meeting : .notetaker
                        } else if trim.hasPrefix("[00:") && trim.contains("Person ") {
                            kind = .file
                        }
                    }
                    let docUUID = sqlite3_column_text(stmt, 7).flatMap { UUID(uuidString: String(cString: $0)) }
                    let folderUUID = sqlite3_column_text(stmt, 8).flatMap { UUID(uuidString: String(cString: $0)) }
                    let noteFile = sqlite3_column_text(stmt, 9).map { String(cString: $0) }
                    list.append(TranscriptionEntry(
                        id: id,
                        timestamp: Date(timeIntervalSince1970: ts),
                        fileName: fileName,
                        durationMs: dur,
                        rawText: raw,
                        finalText: fin,
                        sourceKind: kind,
                        documentID: docUUID,
                        folderID: folderUUID,
                        noteFilename: noteFile
                    ))
                }
            }
            sqlite3_finalize(stmt)

            var statsCount = 0
            var statsWords = 0
            var statsDurationMs = 0
            var dictCount = 0
            var dictWords = 0
            var dictDurationMs = 0
            for item in list {
                let wc = item.finalText.split(whereSeparator: { $0.isWhitespace }).count
                statsCount += 1
                statsDurationMs += item.durationMs
                statsWords += wc
                if item.sourceKind == .dictation {
                    dictCount += 1
                    dictDurationMs += item.durationMs
                    dictWords += wc
                }
            }
            let computedStats = UsageStats(
                totalRecordings: statsCount,
                totalWords: statsWords,
                totalDurationMs: statsDurationMs
            )
            let computedDictStats = UsageStats(
                totalRecordings: dictCount,
                totalWords: dictWords,
                totalDurationMs: dictDurationMs
            )
            let onlyDictations = list.filter { $0.sourceKind == .dictation }

            DispatchQueue.main.async {
                self.entries = list
                self.dictationEntries = onlyDictations
                self.usageStats = computedStats
                self.dictationUsageStats = computedDictStats
            }
        }
    }

    func saveEntry(
        samples: [Float],
        durationMs: Int,
        rawText: String,
        finalText: String,
        saveAudio: Bool,
        sourceKind: HistorySourceKind = .dictation,
        documentID: UUID? = nil,
        folderID: UUID? = nil,
        noteFilename: String? = nil,
        maxEntries: Int? = nil
    ) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let now = Date()
            var savedFileName: String?

            if saveAudio && !samples.isEmpty {
                let tsMillis = Int64(now.timeIntervalSince1970 * 1000)
                let fileName = "wd-\(tsMillis).wav"
                let fileURL = self.recordingsDir.appendingPathComponent(fileName)
                if Self.writeWav16kMono(samples: samples, to: fileURL) {
                    savedFileName = fileName
                }
            }

            let insert = "INSERT INTO transcriptions (timestamp, file_name, duration_ms, raw_text, final_text, source_kind, document_id, folder_id, note_filename) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, insert, -1, &stmt, nil) == SQLITE_OK {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970)
                if let savedFileName {
                    sqlite3_bind_text(stmt, 2, savedFileName, -1, transient)
                } else {
                    sqlite3_bind_null(stmt, 2)
                }
                sqlite3_bind_int(stmt, 3, Int32(durationMs))
                sqlite3_bind_text(stmt, 4, rawText, -1, transient)
                sqlite3_bind_text(stmt, 5, finalText, -1, transient)
                sqlite3_bind_text(stmt, 6, sourceKind.rawValue, -1, transient)
                if let documentID {
                    sqlite3_bind_text(stmt, 7, documentID.uuidString, -1, transient)
                } else {
                    sqlite3_bind_null(stmt, 7)
                }
                if let folderID {
                    sqlite3_bind_text(stmt, 8, folderID.uuidString, -1, transient)
                } else {
                    sqlite3_bind_null(stmt, 8)
                }
                if let noteFilename {
                    sqlite3_bind_text(stmt, 9, noteFilename, -1, transient)
                } else {
                    sqlite3_bind_null(stmt, 9)
                }
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)

            if let maxEntries, maxEntries > 0 {
                self.pruneToLatestLocked(limit: maxEntries)
            }
            self.reload()
        }
    }

    func pruneToLatest(limit: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            self.pruneToLatestLocked(limit: limit)
            self.reload()
        }
    }

    func clearAll(cascade: Bool = true) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            if let files = try? FileManager.default.contentsOfDirectory(at: self.recordingsDir, includingPropertiesForKeys: nil) {
                for file in files {
                    try? FileManager.default.removeItem(at: file)
                }
            }
            sqlite3_exec(db, "DELETE FROM transcriptions;", nil, nil, nil)
            self.reload()
            if cascade {
                DispatchQueue.main.async {
                    self.onCascadeClearAllDocumentsAndNotes?()
                }
            }
        }
    }

    private func pruneToLatestLocked(limit: Int) {
        guard let db else { return }
        let query = "SELECT id, file_name FROM transcriptions ORDER BY timestamp DESC LIMIT -1 OFFSET ?;"
        var stmt: OpaquePointer?
        var idsToDelete: [Int64] = []

        if sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int(stmt, 1, Int32(limit))
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                idsToDelete.append(id)
                if let namePtr = sqlite3_column_text(stmt, 1) {
                    let name = String(cString: namePtr)
                    try? FileManager.default.removeItem(at: self.recordingsDir.appendingPathComponent(name))
                }
            }
        }
        sqlite3_finalize(stmt)

        for id in idsToDelete {
            var delStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM transcriptions WHERE id = ?;", -1, &delStmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(delStmt, 1, id)
                sqlite3_step(delStmt)
            }
            sqlite3_finalize(delStmt)
        }
    }

    func updateFinalText(id: Int64, finalText: String) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let upd = "UPDATE transcriptions SET final_text = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, upd, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, finalText, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                sqlite3_bind_int64(stmt, 2, id)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
            self.reload()
        }
    }

    func deleteEntry(_ entry: TranscriptionEntry, cascade: Bool = true) {
        deleteEntries(ids: [entry.id], cascade: cascade)
    }

    func deleteEntries(ids: Set<Int64>, cascade: Bool = true) {
        guard !ids.isEmpty else { return }
        let matchedEntries = entries.filter { ids.contains($0.id) }
        let docIDs = Set(matchedEntries.compactMap(\.documentID))
        let noteEntries = matchedEntries.filter { $0.sourceKind == .notetaker }

        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            for targetID in ids {
                var qStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT file_name FROM transcriptions WHERE id = ?;", -1, &qStmt, nil) == SQLITE_OK {
                    sqlite3_bind_int64(qStmt, 1, targetID)
                    if sqlite3_step(qStmt) == SQLITE_ROW, let ptr = sqlite3_column_text(qStmt, 0) {
                        let name = String(cString: ptr)
                        try? FileManager.default.removeItem(at: self.recordingsDir.appendingPathComponent(name))
                    }
                }
                sqlite3_finalize(qStmt)

                var dStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM transcriptions WHERE id = ?;", -1, &dStmt, nil) == SQLITE_OK {
                    sqlite3_bind_int64(dStmt, 1, targetID)
                    sqlite3_step(dStmt)
                }
                sqlite3_finalize(dStmt)
            }
            self.reload()
            if cascade {
                DispatchQueue.main.async {
                    if !docIDs.isEmpty {
                        self.onCascadeDeleteDocumentIDs?(docIDs)
                    }
                    if !noteEntries.isEmpty {
                        self.onCascadeDeleteNotetakerEntries?(noteEntries)
                    }
                }
            }
        }
    }

    func deleteEntriesForDocuments(documentIDs: Set<UUID>) {
        guard !documentIDs.isEmpty else { return }
        let matchingIDs = Set(entries.filter {
            if let did = $0.documentID { return documentIDs.contains(did) }
            return false
        }.map(\.id))
        if !matchingIDs.isEmpty {
            deleteEntries(ids: matchingIDs, cascade: false)
        }
        // Also delete directly in SQLite in case entries list hasn't reloaded yet
        let uuidStrings = documentIDs.map(\.uuidString)
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for uuidStr in uuidStrings {
                var qStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT file_name FROM transcriptions WHERE document_id = ?;", -1, &qStmt, nil) == SQLITE_OK {
                    sqlite3_bind_text(qStmt, 1, uuidStr, -1, transient)
                    while sqlite3_step(qStmt) == SQLITE_ROW {
                        if let ptr = sqlite3_column_text(qStmt, 0) {
                            let name = String(cString: ptr)
                            try? FileManager.default.removeItem(at: self.recordingsDir.appendingPathComponent(name))
                        }
                    }
                }
                sqlite3_finalize(qStmt)

                var dStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM transcriptions WHERE document_id = ?;", -1, &dStmt, nil) == SQLITE_OK {
                    sqlite3_bind_text(dStmt, 1, uuidStr, -1, transient)
                    sqlite3_step(dStmt)
                }
                sqlite3_finalize(dStmt)
            }
            self.reload()
        }
    }

    func deleteEntryForNote(filename: String, markdown: String, modifiedAt: Date) {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = entries.filter { entry in
            guard entry.sourceKind == .notetaker else { return false }
            if let fn = entry.noteFilename, fn == filename { return true }
            if !trimmed.isEmpty && entry.finalText.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed { return true }
            return abs(entry.timestamp.timeIntervalSince(modifiedAt)) < 90
        }
        if !matching.isEmpty {
            deleteEntries(ids: Set(matching.map(\.id)), cascade: false)
        }
    }

    func updateFinalTextForDocument(documentID: UUID, finalText: String) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let upd = "UPDATE transcriptions SET final_text = ? WHERE document_id = ?;"
            var stmt: OpaquePointer?
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            if sqlite3_prepare_v2(db, upd, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, finalText, -1, transient)
                sqlite3_bind_text(stmt, 2, documentID.uuidString, -1, transient)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
            self.reload()
        }
    }

    func moveEntries(ids: Set<Int64>, toFolderID folderID: UUID?) {
        guard !ids.isEmpty else { return }
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for targetID in ids {
                var uStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "UPDATE transcriptions SET folder_id = ? WHERE id = ?;", -1, &uStmt, nil) == SQLITE_OK {
                    if let folderID {
                        sqlite3_bind_text(uStmt, 1, folderID.uuidString, -1, transient)
                    } else {
                        sqlite3_bind_null(uStmt, 1)
                    }
                    sqlite3_bind_int64(uStmt, 2, targetID)
                    sqlite3_step(uStmt)
                }
                sqlite3_finalize(uStmt)
            }
            self.reload()
        }
    }

    func recordingURL(for entry: TranscriptionEntry) -> URL? {
        guard let fileName = entry.fileName else { return nil }
        let url = recordingsDir.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func writeWav16kMono(samples: [Float], to url: URL) -> Bool {
        let sampleRate: UInt32 = 16000
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize

        var data = Data(capacity: Int(44 + dataSize))
        func appendLE<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: "RIFF".utf8)
        appendLE(chunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(channels)
        appendLE(sampleRate)
        appendLE(sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8))
        appendLE(channels * (bitsPerSample / 8))
        appendLE(bitsPerSample)
        data.append(contentsOf: "data".utf8)
        appendLE(dataSize)

        for sample in samples {
            let clamped = max(-1.0, min(1.0, sample))
            let int16Val = Int16(clamped * Float(Int16.max))
            appendLE(int16Val)
        }

        do {
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }
}
