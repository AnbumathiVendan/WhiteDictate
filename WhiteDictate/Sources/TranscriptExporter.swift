import AppKit
import CoreText
import Foundation
import UniformTypeIdentifiers

enum TranscriptExportFormat: String, CaseIterable, Identifiable {
    case vtt
    case json
    case md
    case pdf
    case html
    case csv
    case srt
    case docx
    case txt
    case dote
    case whitedictate

    var id: String { rawValue }

    var fileExtension: String {
        rawValue
    }

    var badgeTitle: String {
        ".\(rawValue)"
    }

    var descriptionName: String {
        switch self {
        case .vtt: return "WebVTT Subtitles (.vtt)"
        case .json: return "Structured JSON (.json)"
        case .md: return "Markdown (.md)"
        case .pdf: return "PDF Document (.pdf)"
        case .html: return "HTML Web Page (.html)"
        case .csv: return "CSV Spreadsheet (.csv)"
        case .srt: return "SubRip Subtitles (.srt)"
        case .docx: return "Word Document (.docx)"
        case .txt: return "Plain Text (.txt)"
        case .dote: return "DOTE Transcript (.dote)"
        case .whitedictate: return "WhiteDictate Bundle (.whitedictate)"
        }
    }

    var contentType: UTType {
        switch self {
        case .vtt, .srt, .txt, .md, .dote:
            return UTType(filenameExtension: fileExtension) ?? .plainText
        case .json, .whitedictate:
            return UTType(filenameExtension: fileExtension) ?? .json
        case .pdf:
            return .pdf
        case .html:
            return .html
        case .csv:
            return .commaSeparatedText
        case .docx:
            return UTType(filenameExtension: "docx") ?? .data
        }
    }
}

enum TranscriptExporter {
    @MainActor
    static func saveInteractive(
        document: TranscriptDocument,
        format: TranscriptExportFormat,
        includeTimestamps: Bool = true
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.contentType]
        let cleanTitle = sanitizedFilename(document.title)
        panel.nameFieldStringValue = "\(cleanTitle).\(format.fileExtension)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try renderData(document: document, format: format, includeTimestamps: includeTimestamps)
            try data.write(to: url, options: .atomic)
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Export Failed"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @MainActor
    static func batchExport(
        documents: [TranscriptDocument],
        format: TranscriptExportFormat,
        includeTimestamps: Bool = true
    ) -> (exportedCount: Int, folderURL: URL)? {
        guard !documents.isEmpty else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Export \(documents.count) Transcript\(documents.count == 1 ? "" : "s")"
        guard panel.runModal() == .OK, let dir = panel.url else { return nil }

        var count = 0
        for doc in documents {
            let baseName = sanitizedFilename(doc.title)
            var outURL = dir.appendingPathComponent("\(baseName).\(format.fileExtension)")
            var suffix = 2
            while FileManager.default.fileExists(atPath: outURL.path) {
                outURL = dir.appendingPathComponent("\(baseName)-\(suffix).\(format.fileExtension)")
                suffix += 1
            }
            if let data = try? renderData(document: doc, format: format, includeTimestamps: includeTimestamps) {
                if (try? data.write(to: outURL, options: .atomic)) != nil {
                    count += 1
                }
            }
        }
        return (count, dir)
    }

    static func renderData(
        document: TranscriptDocument,
        format: TranscriptExportFormat,
        includeTimestamps: Bool = true
    ) throws -> Data {
        switch format {
        case .txt:
            let text = renderPlainText(document: document, includeTimestamps: includeTimestamps)
            return Data(text.utf8)

        case .md:
            let md = renderMarkdown(document: document, includeTimestamps: includeTimestamps)
            return Data(md.utf8)

        case .srt:
            let srt = TranscriptFormatter.renderSRT(
                segments: effectiveSegments(for: document),
                speakerNames: document.speakerNames
            )
            return Data(srt.utf8)

        case .vtt:
            let vtt = TranscriptFormatter.renderVTT(
                segments: effectiveSegments(for: document),
                speakerNames: document.speakerNames
            )
            return Data(vtt.utf8)

        case .csv:
            return Data(renderCSV(document: document).utf8)

        case .json:
            return try renderJSON(document: document)

        case .html:
            return Data(renderHTML(document: document, includeTimestamps: includeTimestamps).utf8)

        case .dote:
            return try renderDOTE(document: document)

        case .docx:
            return try renderDOCX(document: document, includeTimestamps: includeTimestamps)

        case .pdf:
            return renderPDF(document: document, includeTimestamps: includeTimestamps)

        case .whitedictate:
            return try renderWhiteDictateBundle(document: document)
        }
    }

    // MARK: - Helpers

    private static func effectiveSegments(for doc: TranscriptDocument) -> [TranscriptSegmentItem] {
        if !doc.segments.isEmpty { return doc.segments }
        let body = doc.previewSnippet
        guard !body.isEmpty else { return [] }
        return [TranscriptSegmentItem(t0Ms: 0, t1Ms: Int64(max(1000, doc.durationMs)), speakerID: 0, text: body)]
    }

    private static func translationLookup(for doc: TranscriptDocument) -> [UUID: String] {
        var map: [UUID: String] = [:]
        for (idx, tSeg) in doc.translatedSegments.enumerated() {
            if idx < doc.segments.count {
                map[doc.segments[idx].id] = tSeg.text
            } else {
                map[tSeg.id] = tSeg.text
            }
        }
        return map
    }

    private static func renderPlainText(document: TranscriptDocument, includeTimestamps: Bool) -> String {
        let segs = effectiveSegments(for: document)
        return TranscriptFormatter.renderPlainText(
            segments: segs,
            includeTimestamps: includeTimestamps,
            speakerNames: document.speakerNames
        )
    }

    private static func renderMarkdown(document: TranscriptDocument, includeTimestamps: Bool) -> String {
        var parts: [String] = []
        parts.append("# \(document.title)")
        let dateStr = document.createdAt.formatted(date: .abbreviated, time: .shortened)
        let speakers = document.distinctSpeakerIDs.map {
            TranscriptFormatter.speakerLabel(for: $0, customNames: document.speakerNames)
        }
        var meta = "*Recorded \(dateStr) • Category: \(document.category.displayName) • Duration: \(document.formattedDuration)"
        if !speakers.isEmpty {
            meta += " • Speakers: \(speakers.joined(separator: ", "))"
        }
        meta += "*"
        parts.append(meta)

        if let summary = document.summaryMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            parts.append(summary)
        }

        let segs = effectiveSegments(for: document)
        if !segs.isEmpty {
            parts.append("## Transcript")
            parts.append(TranscriptFormatter.renderPlainText(
                segments: segs,
                includeTimestamps: includeTimestamps,
                speakerNames: document.speakerNames
            ))
        }

        if !document.translatedSegments.isEmpty, let targetLang = document.translatedLanguageCode {
            parts.append("## Translation (\(targetLang))")
            parts.append(TranscriptFormatter.renderPlainText(
                segments: document.translatedSegments,
                includeTimestamps: includeTimestamps,
                speakerNames: document.speakerNames
            ))
        }

        return parts.joined(separator: "\n\n") + "\n"
    }

    private static func renderCSV(document: TranscriptDocument) -> String {
        let transMap = translationLookup(for: document)
        var rows: [String] = ["Start,End,StartMs,EndMs,Speaker,Text,Translation"]
        for seg in effectiveSegments(for: document) {
            let start = TranscriptFormatter.formatVTTTimestamp(seg.t0Ms)
            let end = TranscriptFormatter.formatVTTTimestamp(max(seg.t1Ms, seg.t0Ms))
            let spk = TranscriptFormatter.speakerLabel(for: seg.speakerID, customNames: document.speakerNames)
            let tr = transMap[seg.id] ?? ""
            rows.append([
                csvCell(start),
                csvCell(end),
                "\(seg.t0Ms)",
                "\(max(seg.t1Ms, seg.t0Ms))",
                csvCell(spk),
                csvCell(seg.text),
                csvCell(tr),
            ].joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    private static func csvCell(_ raw: String) -> String {
        let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private static func renderJSON(document: TranscriptDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(document)
    }

    private static func renderDOTE(document: TranscriptDocument) throws -> Data {
        struct DOTELine: Encodable {
            let startTime: String
            let endTime: String
            let speakerDesignation: String
            let text: String
        }
        struct DOTEFile: Encodable {
            let lines: [DOTELine]
        }
        let lines = effectiveSegments(for: document).map { seg in
            DOTELine(
                startTime: TranscriptFormatter.formatVTTTimestamp(seg.t0Ms),
                endTime: TranscriptFormatter.formatVTTTimestamp(max(seg.t1Ms, seg.t0Ms)),
                speakerDesignation: TranscriptFormatter.speakerLabel(for: seg.speakerID, customNames: document.speakerNames),
                text: seg.text
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        return try encoder.encode(DOTEFile(lines: lines))
    }

    private static func renderHTML(document: TranscriptDocument, includeTimestamps: Bool) -> String {
        let escTitle = htmlEscape(document.title)
        let dateStr = htmlEscape(document.createdAt.formatted(date: .abbreviated, time: .shortened))
        let transMap = translationLookup(for: document)
        var rowsHTML = ""
        for seg in effectiveSegments(for: document) {
            let ts = includeTimestamps ? "<span class=\"ts\">\(htmlEscape(TranscriptFormatter.formatRangeTimestamp(t0Ms: seg.t0Ms, t1Ms: seg.t1Ms)))</span>" : ""
            let spkName = TranscriptFormatter.speakerLabel(for: seg.speakerID, customNames: document.speakerNames)
            let spk = spkName.isEmpty ? "" : "<span class=\"spk\">\(htmlEscape(spkName))</span>"
            let tr = (transMap[seg.id] ?? "").isEmpty ? "" : "<div class=\"tr\">\(htmlEscape(transMap[seg.id] ?? ""))</div>"
            rowsHTML += "<div class=\"seg\"><div class=\"meta\">\(spk) \(ts)</div><div class=\"txt\">\(htmlEscape(seg.text))</div>\(tr)</div>\n"
        }

        var summaryHTML = ""
        if let sum = document.summaryMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines), !sum.isEmpty {
            summaryHTML = "<section class=\"summary\"><h2>Summary</h2><pre>\(htmlEscape(sum))</pre></section>"
        }

        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <title>\(escTitle)</title>
        <style>
          body { font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; max-width: 820px; margin: 40px auto; padding: 0 20px; color: #16181d; line-height: 1.6; }
          h1 { margin-bottom: 4px; font-size: 26px; }
          .sub { color: #666c7a; font-size: 13px; margin-bottom: 24px; }
          .summary { background: #f5f6f8; border-radius: 10px; padding: 14px 18px; margin-bottom: 24px; }
          .summary h2 { margin-top: 0; font-size: 16px; }
          .summary pre { white-space: pre-wrap; font-family: inherit; margin: 0; }
          .seg { padding: 10px 0; border-bottom: 1px solid #eceef2; }
          .meta { font-size: 12px; margin-bottom: 4px; display: flex; gap: 10px; align-items: center; }
          .spk { font-weight: 600; color: #1d64e8; }
          .ts { color: #7e8594; font-family: ui-monospace, monospace; font-size: 11px; }
          .txt { font-size: 15px; }
          .tr { margin-top: 5px; font-size: 14px; color: #4a505c; padding-left: 10px; border-left: 2px solid #cbd3e0; }
        </style>
        </head>
        <body>
          <h1>\(escTitle)</h1>
          <div class="sub">\(htmlEscape(document.category.displayName)) &bull; \(dateStr) &bull; \(htmlEscape(document.formattedDuration))</div>
          \(summaryHTML)
          \(rowsHTML)
        </body>
        </html>
        """
    }

    private static func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
         .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func buildAttributedDocument(document: TranscriptDocument, includeTimestamps: Bool) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 20),
            .foregroundColor: NSColor.textColor,
        ]
        let metaAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let speakerAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 12),
            .foregroundColor: NSColor.systemBlue,
        ]
        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5),
            .foregroundColor: NSColor.textColor,
        ]

        out.append(NSAttributedString(string: "\(document.title)\n", attributes: titleAttrs))
        out.append(NSAttributedString(
            string: "\(document.category.displayName) • \(document.createdAt.formatted(date: .abbreviated, time: .shortened)) • \(document.formattedDuration)\n\n",
            attributes: metaAttrs
        ))

        if let summary = document.summaryMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            out.append(NSAttributedString(string: "Summary\n", attributes: speakerAttrs))
            out.append(NSAttributedString(string: "\(summary)\n\n", attributes: bodyAttrs))
        }

        let transMap = translationLookup(for: document)
        for seg in effectiveSegments(for: document) {
            let spk = TranscriptFormatter.speakerLabel(for: seg.speakerID, customNames: document.speakerNames)
            let ts = includeTimestamps ? TranscriptFormatter.formatRangeTimestamp(t0Ms: seg.t0Ms, t1Ms: seg.t1Ms) : ""
            if !spk.isEmpty || !ts.isEmpty {
                if !spk.isEmpty {
                    out.append(NSAttributedString(string: spk, attributes: speakerAttrs))
                }
                if !ts.isEmpty {
                    let prefix = spk.isEmpty ? "" : "  "
                    out.append(NSAttributedString(string: "\(prefix)\(ts)", attributes: metaAttrs))
                }
                out.append(NSAttributedString(string: "\n", attributes: bodyAttrs))
            }
            out.append(NSAttributedString(string: "\(seg.text)\n", attributes: bodyAttrs))
            if let tr = transMap[seg.id], !tr.isEmpty {
                out.append(NSAttributedString(string: "\(tr)\n", attributes: metaAttrs))
            }
            out.append(NSAttributedString(string: "\n", attributes: bodyAttrs))
        }
        return out
    }

    private static func renderDOCX(document: TranscriptDocument, includeTimestamps: Bool) throws -> Data {
        let attr = buildAttributedDocument(document: document, includeTimestamps: includeTimestamps)
        return try attr.data(
            from: NSRange(location: 0, length: attr.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]
        )
    }

    private static func renderPDF(document: TranscriptDocument, includeTimestamps: Bool) -> Data {
        let attr = buildAttributedDocument(document: document, includeTimestamps: includeTimestamps)
        let pdfData = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792) // US Letter
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return Data()
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attr as CFAttributedString)
        let marginX: CGFloat = 52
        let marginY: CGFloat = 56
        let pageRect = CGRect(
            x: marginX,
            y: marginY,
            width: mediaBox.width - marginX * 2,
            height: mediaBox.height - marginY * 2
        )

        var currentIndex = 0
        let totalLength = attr.length
        while currentIndex < totalLength {
            ctx.beginPDFPage(nil)
            ctx.textMatrix = .identity
            let path = CGMutablePath()
            path.addRect(pageRect)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: currentIndex, length: 0), path, nil)
            CTFrameDraw(frame, ctx)
            let visibleRange = CTFrameGetVisibleStringRange(frame)
            ctx.endPDFPage()
            if visibleRange.length <= 0 { break }
            currentIndex += visibleRange.length
        }
        ctx.closePDF()
        return pdfData as Data
    }

    private static func renderWhiteDictateBundle(document: TranscriptDocument) throws -> Data {
        struct BundleEnvelope: Encodable {
            let formatVersion: Int
            let document: TranscriptDocument
            let audioFileName: String?
            let audioBase64: String?
        }
        var audioName: String?
        var audioB64: String?
        if let path = document.mediaFilePath,
           let rawData = try? Data(contentsOf: URL(fileURLWithPath: path)),
           rawData.count <= 40 * 1024 * 1024 {
            audioName = URL(fileURLWithPath: path).lastPathComponent
            audioB64 = rawData.base64EncodedString()
        }
        let env = BundleEnvelope(
            formatVersion: 1,
            document: document,
            audioFileName: audioName,
            audioBase64: audioB64
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(env)
    }

    private static func sanitizedFilename(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "transcript" : trimmed
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        return base.components(separatedBy: invalid).joined(separator: "-")
    }
}
