import Foundation
import SQLite3

struct TranscriptionEntry: Identifiable, Hashable {
    let id: Int64
    let timestamp: Date
    let fileName: String?
    let durationMs: Int
    let rawText: String
    let finalText: String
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
    @Published private(set) var usageStats: UsageStats = .empty

    let recordingsDir: URL
    private let dbURL: URL
    private let queue = DispatchQueue(label: "com.anbu.whitedictate.history")
    private var db: OpaquePointer?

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
            final_text TEXT NOT NULL
        );
        """
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    func reload(limit: Int = 100) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let query = "SELECT id, timestamp, file_name, duration_ms, raw_text, final_text FROM transcriptions ORDER BY timestamp DESC LIMIT ?;"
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
                    list.append(TranscriptionEntry(
                        id: id,
                        timestamp: Date(timeIntervalSince1970: ts),
                        fileName: fileName,
                        durationMs: dur,
                        rawText: raw,
                        finalText: fin
                    ))
                }
            }
            sqlite3_finalize(stmt)

            var statsCount = 0
            var statsWords = 0
            var statsDurationMs = 0
            let statsQuery = "SELECT duration_ms, final_text FROM transcriptions;"
            var statsStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, statsQuery, -1, &statsStmt, nil) == SQLITE_OK {
                while sqlite3_step(statsStmt) == SQLITE_ROW {
                    statsCount += 1
                    statsDurationMs += Int(sqlite3_column_int(statsStmt, 0))
                    if let cText = sqlite3_column_text(statsStmt, 1) {
                        let text = String(cString: cText)
                        statsWords += text.split(whereSeparator: { $0.isWhitespace }).count
                    }
                }
            }
            sqlite3_finalize(statsStmt)
            let computedStats = UsageStats(
                totalRecordings: statsCount,
                totalWords: statsWords,
                totalDurationMs: statsDurationMs
            )

            DispatchQueue.main.async {
                self.entries = list
                self.usageStats = computedStats
            }
        }
    }

    func saveEntry(
        samples: [Float],
        durationMs: Int,
        rawText: String,
        finalText: String,
        saveAudio: Bool,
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

            let insert = "INSERT INTO transcriptions (timestamp, file_name, duration_ms, raw_text, final_text) VALUES (?, ?, ?, ?, ?);"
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

    func clearAll() {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            if let files = try? FileManager.default.contentsOfDirectory(at: self.recordingsDir, includingPropertiesForKeys: nil) {
                for file in files {
                    try? FileManager.default.removeItem(at: file)
                }
            }
            sqlite3_exec(db, "DELETE FROM transcriptions;", nil, nil, nil)
            self.reload()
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

    func deleteEntry(_ entry: TranscriptionEntry) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            if let fileName = entry.fileName {
                try? FileManager.default.removeItem(at: self.recordingsDir.appendingPathComponent(fileName))
            }
            let del = "DELETE FROM transcriptions WHERE id = ?;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, del, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt, 1, entry.id)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
            self.reload()
        }
    }

    func recordingURL(for entry: TranscriptionEntry) -> URL? {
        guard let fileName = entry.fileName else { return nil }
        let url = recordingsDir.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func writeWav16kMono(samples: [Float], to url: URL) -> Bool {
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
