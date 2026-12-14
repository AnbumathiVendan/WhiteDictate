import SwiftUI

struct MarkdownDocumentView: View {
    let markdown: String
    let isDark: Bool
    var compact: Bool = false

    private var primaryText: Color {
        isDark ? Color.white.opacity(0.95) : Color(white: 0.08)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.62) : Color(white: 0.36)
    }

    private var codeBackground: Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            ForEach(Array(parseBlocks(markdown).enumerated()), id: \.offset) { _, block in
                renderBlock(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private enum MarkdownBlock {
        case heading(level: Int, text: String)
        case bullet(indent: Int, text: String)
        case numbered(prefix: String, text: String)
        case quote(text: String)
        case codeBlock(text: String)
        case divider
        case paragraph(text: String)
    }

    private func parseBlocks(_ source: String) -> [MarkdownBlock] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var inCodeBlock = false
        var codeBuffer: [String] = []

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCodeBlock {
                    blocks.append(.codeBlock(text: codeBuffer.joined(separator: "\n")))
                    codeBuffer.removeAll()
                    inCodeBlock = false
                } else {
                    inCodeBlock = true
                }
                continue
            }

            if inCodeBlock {
                codeBuffer.append(rawLine)
                continue
            }

            if trimmed.isEmpty {
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.divider)
                continue
            }

            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" })
                let level = hashes.count
                let after = trimmed.dropFirst(level)
                if (1...6).contains(level), after.first == " " {
                    blocks.append(.heading(level: level, text: after.trimmingCharacters(in: .whitespaces)))
                    continue
                }
            }

            if trimmed.hasPrefix("> ") {
                blocks.append(.quote(text: String(trimmed.dropFirst(2))))
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                let leadingSpaces = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
                blocks.append(.bullet(indent: leadingSpaces >= 2 ? 1 : 0, text: String(trimmed.dropFirst(2))))
                continue
            }

            if let dotRange = trimmed.range(of: ". "),
               dotRange.lowerBound > trimmed.startIndex,
               trimmed[..<dotRange.lowerBound].allSatisfy(\.isNumber) {
                let num = String(trimmed[..<dotRange.lowerBound])
                let rest = String(trimmed[dotRange.upperBound...])
                blocks.append(.numbered(prefix: "\(num).", text: rest))
                continue
            }

            blocks.append(.paragraph(text: trimmed))
        }

        if inCodeBlock && !codeBuffer.isEmpty {
            blocks.append(.codeBlock(text: codeBuffer.joined(separator: "\n")))
        }

        return blocks
    }

    @ViewBuilder
    private func renderBlock(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            let fontSize: CGFloat = {
                switch level {
                case 1: return compact ? 16.5 : 19
                case 2: return compact ? 14 : 15.5
                case 3: return compact ? 13 : 14
                default: return compact ? 12.5 : 13
                }
            }()
            VStack(alignment: .leading, spacing: 3) {
                inlineText(text, size: fontSize, weight: .bold)
                    .padding(.top, level <= 2 ? (compact ? 4 : 6) : 2)
                if level == 1 {
                    Rectangle()
                        .fill(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.10))
                        .frame(height: 1)
                }
            }

        case .bullet(let indent, let text):
            HStack(alignment: .top, spacing: 7) {
                Text("•")
                    .font(.system(size: compact ? 12.5 : 13.5, weight: .bold))
                    .foregroundStyle(secondaryText)
                    .padding(.top, 0.5)
                inlineText(text, size: compact ? 12.5 : 13.5, weight: .regular)
            }
            .padding(.leading, indent > 0 ? 16 : 4)

        case .numbered(let prefix, let text):
            HStack(alignment: .top, spacing: 7) {
                Text(prefix)
                    .font(.system(size: compact ? 12 : 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(secondaryText)
                inlineText(text, size: compact ? 12.5 : 13.5, weight: .regular)
            }
            .padding(.leading, 4)

        case .quote(let text):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(isDark ? Color.white.opacity(0.35) : Color.black.opacity(0.28))
                    .frame(width: 3)
                inlineText(text, size: compact ? 12 : 13, weight: .regular, color: secondaryText)
            }
            .padding(.vertical, 2)

        case .codeBlock(let text):
            Text(text)
                .font(.system(size: compact ? 11.5 : 12.5, design: .monospaced))
                .foregroundStyle(primaryText)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(codeBackground)
                )

        case .divider:
            Divider().opacity(0.35)

        case .paragraph(let text):
            inlineText(text, size: compact ? 12.5 : 13.5, weight: .regular)
        }
    }

    private func inlineText(
        _ raw: String,
        size: CGFloat,
        weight: Font.Weight,
        color: Color? = nil
    ) -> some View {
        let baseColor = color ?? primaryText
        let attributed: AttributedString = {
            if let parsed = try? AttributedString(
                markdown: raw,
                options: AttributedString.MarkdownParsingOptions(
                    interpretedSyntax: .inlineOnlyPreservingWhitespace
                )
            ) {
                return parsed
            }
            return AttributedString(raw)
        }()

        return Text(attributed)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(baseColor)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
