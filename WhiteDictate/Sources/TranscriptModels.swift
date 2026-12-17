import Foundation
import SwiftUI

enum TranscriptCategory: String, CaseIterable, Identifiable, Codable {
    case voiceMemo = "voice_memo"
    case interview = "interview"
    case lecture = "lecture"
    case subtitles = "subtitles"
    case meeting = "meeting"
    case liveNote = "live_note"
    case dictation = "dictation"

    var id: String { rawValue }

    /// Deduplicated user-facing categories (legacy `.meeting` and `.liveNote` both represent Live Note).
    static var selectableCases: [TranscriptCategory] {
        [.voiceMemo, .interview, .lecture, .subtitles, .liveNote, .dictation]
    }

    var canonicalCategory: TranscriptCategory {
        self == .meeting ? .liveNote : self
    }

    var displayName: String {
        switch self {
        case .voiceMemo: return "Voice Memo"
        case .interview: return "Interview"
        case .lecture: return "Lecture"
        case .subtitles: return "Subtitles"
        case .meeting, .liveNote: return "Live Note"
        case .dictation: return "Dictation"
        }
    }

    var systemImage: String {
        switch self {
        case .voiceMemo: return "mic.fill"
        case .interview: return "person.2.fill"
        case .lecture: return "graduationcap.fill"
        case .subtitles: return "captions.bubble.fill"
        case .meeting, .liveNote: return "waveform.and.mic"
        case .dictation: return "text.alignleft"
        }
    }

    var defaultDisplayMode: TranscriptDisplayMode {
        switch self {
        case .subtitles: return .segments
        case .voiceMemo, .interview, .lecture, .meeting, .liveNote, .dictation: return .transcript
        }
    }

    var defaultSpeakerGrouping: Bool {
        switch self {
        case .subtitles, .dictation: return false
        case .voiceMemo, .interview, .lecture, .meeting, .liveNote: return true
        }
    }
}

enum TranscriptDisplayMode: String, CaseIterable, Identifiable, Codable {
    case transcript
    case segments

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .transcript: return "Transcript"
        case .segments: return "Segments"
        }
    }
}

struct TranscriptWordTiming: Hashable, Codable {
    var t0Ms: Int64
    var t1Ms: Int64
    var text: String
}

struct TranscriptSegmentItem: Identifiable, Hashable, Codable {
    let id: UUID
    var t0Ms: Int64
    var t1Ms: Int64
    var speakerID: Int32
    var text: String
    var words: [TranscriptWordTiming]? = nil

    init(
        id: UUID = UUID(),
        t0Ms: Int64,
        t1Ms: Int64,
        speakerID: Int32 = 0,
        text: String,
        words: [TranscriptWordTiming]? = nil
    ) {
        self.id = id
        self.t0Ms = t0Ms
        self.t1Ms = t1Ms
        self.speakerID = speakerID
        self.text = text
        self.words = words
    }

    static func extractShiftedWords(
        from rawSegment: wd_transcript_segment_t,
        offsetMs: Int64
    ) -> [TranscriptWordTiming]? {
        guard rawSegment.n_words > 0, let ptr = rawSegment.words else { return nil }
        var out: [TranscriptWordTiming] = []
        out.reserveCapacity(Int(rawSegment.n_words))
        for i in 0..<Int(rawSegment.n_words) {
            let w = ptr[i]
            let wText = w.text.map { String(cString: $0) } ?? ""
            let trimmed = wText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let t0 = offsetMs + max(0, w.t0_ms)
            let t1 = offsetMs + max(w.t1_ms, w.t0_ms + 40)
            out.append(TranscriptWordTiming(t0Ms: t0, t1Ms: t1, text: trimmed))
        }
        return out.isEmpty ? nil : out
    }
}

struct SpeakerTurnItem: Hashable, Codable {
    let t0Ms: Int64
    let t1Ms: Int64
    let speakerID: Int32
}

struct SpeakerGroupBlock: Identifiable, Hashable {
    let id: UUID
    let speakerID: Int32
    let t0Ms: Int64
    let t1Ms: Int64
    let segments: [TranscriptSegmentItem]
    let translatedTexts: [UUID: String]

    var combinedText: String {
        segments.map(\.text).joined(separator: " ")
    }

    var combinedTranslation: String {
        segments.compactMap { translatedTexts[$0.id] }.joined(separator: " ")
    }
}

struct DocumentQAEntry: Identifiable, Hashable, Codable {
    let id: UUID
    let askedAt: Date
    let elapsedSeconds: Int
    let question: String
    let answer: String

    init(
        id: UUID = UUID(),
        askedAt: Date = Date(),
        elapsedSeconds: Int = 0,
        question: String,
        answer: String
    ) {
        self.id = id
        self.askedAt = askedAt
        self.elapsedSeconds = elapsedSeconds
        self.question = question
        self.answer = answer
    }
}

enum TranscriptFormatter {
    static func formatBracketTimestamp(_ ms: Int64) -> String {
        let totalSecs = max(0, Int(ms / 1000))
        let hrs = totalSecs / 3600
        let mins = (totalSecs % 3600) / 60
        let secs = totalSecs % 60
        if hrs > 0 {
            return String(format: "[%d:%02d:%02d]", hrs, mins, secs)
        }
        return String(format: "[%02d:%02d]", mins, secs)
    }

    static func formatSRTTimestamp(_ ms: Int64) -> String {
        let clamped = max(0, ms)
        let totalSecs = clamped / 1000
        let remMs = clamped % 1000
        let hrs = totalSecs / 3600
        let mins = (totalSecs % 3600) / 60
        let secs = totalSecs % 60
        return String(format: "%02d:%02d:%02d,%03d", hrs, mins, secs, remMs)
    }

    static func formatVTTTimestamp(_ ms: Int64) -> String {
        let clamped = max(0, ms)
        let totalSecs = clamped / 1000
        let remMs = clamped % 1000
        let hrs = totalSecs / 3600
        let mins = (totalSecs % 3600) / 60
        let secs = totalSecs % 60
        return String(format: "%02d:%02d:%02d.%03d", hrs, mins, secs, remMs)
    }

    static func formatRangeTimestamp(t0Ms: Int64, t1Ms: Int64) -> String {
        "\(formatCompactTimestamp(t0Ms)) - \(formatCompactTimestamp(t1Ms))"
    }

    static func formatCompactTimestamp(_ ms: Int64) -> String {
        let totalSecs = max(0, Int(ms / 1000))
        let hrs = totalSecs / 3600
        let mins = (totalSecs % 3600) / 60
        let secs = totalSecs % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }

    static func speakerColor(for speakerID: Int32) -> Color {
        let palette: [Color] = [
            Color(red: 0.24, green: 0.56, blue: 0.96), // blue
            Color(red: 0.67, green: 0.38, blue: 0.90), // purple
            Color(red: 0.14, green: 0.68, blue: 0.58), // teal
            Color(red: 0.90, green: 0.50, blue: 0.20), // orange
            Color(red: 0.88, green: 0.34, blue: 0.56), // pink
            Color(red: 0.35, green: 0.72, blue: 0.32), // green
            Color(red: 0.36, green: 0.44, blue: 0.92), // indigo
            Color(red: 0.80, green: 0.62, blue: 0.14), // amber
        ]
        guard speakerID > 0 else { return Color.secondary }
        let idx = Int(speakerID - 1) % palette.count
        return palette[idx]
    }

    static func groupSegments(
        _ segments: [TranscriptSegmentItem],
        speakerGrouping: Bool,
        translatedSegments: [TranscriptSegmentItem] = []
    ) -> [SpeakerGroupBlock] {
        var transMap: [UUID: String] = [:]
        for (idx, tSeg) in translatedSegments.enumerated() {
            if idx < segments.count {
                transMap[segments[idx].id] = tSeg.text
            } else {
                transMap[tSeg.id] = tSeg.text
            }
        }
        guard !segments.isEmpty else { return [] }
        if !speakerGrouping {
            return segments.map { seg in
                var subset: [UUID: String] = [:]
                if let tr = transMap[seg.id] { subset[seg.id] = tr }
                return SpeakerGroupBlock(
                    id: seg.id,
                    speakerID: seg.speakerID,
                    t0Ms: seg.t0Ms,
                    t1Ms: seg.t1Ms,
                    segments: [seg],
                    translatedTexts: subset
                )
            }
        }

        var groups: [SpeakerGroupBlock] = []
        var bucket: [TranscriptSegmentItem] = []

        func flushBucket() {
            guard let first = bucket.first, let last = bucket.last else { return }
            var subset: [UUID: String] = [:]
            for s in bucket {
                if let tr = transMap[s.id] { subset[s.id] = tr }
            }
            groups.append(
                SpeakerGroupBlock(
                    id: first.id,
                    speakerID: first.speakerID,
                    t0Ms: first.t0Ms,
                    t1Ms: max(last.t1Ms, first.t0Ms),
                    segments: bucket,
                    translatedTexts: subset
                )
            )
            bucket.removeAll()
        }

        for seg in segments {
            if let last = bucket.last, last.speakerID == seg.speakerID {
                bucket.append(seg)
            } else {
                flushBucket()
                bucket = [seg]
            }
        }
        flushBucket()
        return groups
    }

    static func inferCategory(
        fileName: String?,
        durationMs: Int,
        segments: [TranscriptSegmentItem],
        isMeeting: Bool
    ) -> TranscriptCategory {
        if isMeeting { return .meeting }
        let ext = URL(fileURLWithPath: fileName ?? "").pathExtension.lowercased()
        let distinctSpeakers = Set(segments.map(\.speakerID).filter { $0 > 0 })
        if ext == "mp4" || ext == "mov" || ext == "mkv" || ext == "webm" {
            if distinctSpeakers.count >= 2 && durationMs < 20 * 60 * 1000 {
                return .interview
            }
            return .subtitles
        }
        if distinctSpeakers.count >= 2 {
            return .interview
        }
        if durationMs >= 3 * 60 * 1000 {
            return .lecture
        }
        return .voiceMemo
    }

    static func speakerLabel(for speakerID: Int32, customNames: [Int32: String]) -> String {
        guard speakerID > 0 else { return "" }
        if let custom = customNames[speakerID]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return "Person \(speakerID)"
    }

    /// Assigns the Sortformer speaker ID with the greatest temporal overlap (or nearest midpoint)
    /// to each transcript segment.
    static func attributeSpeakers(
        segments: [TranscriptSegmentItem],
        turns: [SpeakerTurnItem]
    ) -> [TranscriptSegmentItem] {
        guard !turns.isEmpty else { return segments }
        return segments.map { seg in
            if seg.speakerID > 0 { return seg }
            var bestSpeaker: Int32 = 0
            var bestOverlap: Int64 = 0
            for turn in turns {
                let start = max(seg.t0Ms, turn.t0Ms)
                let end = min(seg.t1Ms, turn.t1Ms)
                let overlap = end - start
                if overlap > bestOverlap {
                    bestOverlap = overlap
                    bestSpeaker = turn.speakerID
                }
            }
            if bestSpeaker == 0 {
                let mid = (seg.t0Ms + seg.t1Ms) / 2
                var nearestDist = Int64.max
                for turn in turns {
                    let turnMid = (turn.t0Ms + turn.t1Ms) / 2
                    let dist = abs(mid - turnMid)
                    if dist < nearestDist {
                        nearestDist = dist
                        bestSpeaker = turn.speakerID
                    }
                }
            }
            var copy = seg
            if bestSpeaker > 0 {
                copy.speakerID = bestSpeaker
            }
            return copy
        }
    }

    static func renderPlainText(
        segments: [TranscriptSegmentItem],
        includeTimestamps: Bool,
        speakerNames: [Int32: String] = [:]
    ) -> String {
        guard !segments.isEmpty else { return "" }
        if !includeTimestamps && segments.allSatisfy({ $0.speakerID <= 0 }) {
            return segments.map(\.text).joined(separator: " ")
        }
        return segments.map { seg in
            var prefixes: [String] = []
            if includeTimestamps {
                prefixes.append(formatBracketTimestamp(seg.t0Ms))
            }
            let spk = speakerLabel(for: seg.speakerID, customNames: speakerNames)
            if !spk.isEmpty {
                prefixes.append("\(spk):")
            }
            if prefixes.isEmpty {
                return seg.text
            }
            return "\(prefixes.joined(separator: " ")) \(seg.text)"
        }.joined(separator: "\n")
    }

    static func renderSRT(
        segments: [TranscriptSegmentItem],
        speakerNames: [Int32: String] = [:]
    ) -> String {
        var blocks: [String] = []
        for (idx, seg) in segments.enumerated() {
            let trimmed = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let endMs = max(seg.t1Ms, seg.t0Ms + 500)
            let spk = speakerLabel(for: seg.speakerID, customNames: speakerNames)
            let line = spk.isEmpty ? trimmed : "\(spk): \(trimmed)"
            blocks.append("\(idx + 1)\n\(formatSRTTimestamp(seg.t0Ms)) --> \(formatSRTTimestamp(endMs))\n\(line)")
        }
        return blocks.joined(separator: "\n\n") + (blocks.isEmpty ? "" : "\n")
    }

    static func renderVTT(
        segments: [TranscriptSegmentItem],
        speakerNames: [Int32: String] = [:]
    ) -> String {
        var blocks: [String] = ["WEBVTT"]
        for seg in segments {
            let trimmed = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let endMs = max(seg.t1Ms, seg.t0Ms + 500)
            let spk = speakerLabel(for: seg.speakerID, customNames: speakerNames)
            let line = spk.isEmpty ? trimmed : "<v \(spk)>\(trimmed)"
            blocks.append("\(formatVTTTimestamp(seg.t0Ms)) --> \(formatVTTTimestamp(endMs))\n\(line)")
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }
}
