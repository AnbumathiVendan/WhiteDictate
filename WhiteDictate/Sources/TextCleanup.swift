import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum TextCleanup {
    private static let fillerRegex: NSRegularExpression? = {
        try? NSRegularExpression(
            pattern: "(?i)(?:^|\\s)(?:um+|uh+|er+|ah+|hmm+)(?:,\\s*|\\b)",
            options: []
        )
    }()

    static func cleanFast(_ text: String, removeFillers: Bool, customWords: [String] = []) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { return "" }

        if removeFillers, let regex = fillerRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: " ")
        }

        result = result.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: "\\s+([,.!?;:])", with: "$1", options: .regularExpression)
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)

        if !customWords.isEmpty {
            result = applyCustomWords(result, customWords: customWords)
        }

        if let first = result.first, first.isLowercase {
            result = first.uppercased() + result.dropFirst()
        }
        return result
    }

    /// Applies exact case normalization and fuzzy Levenshtein correction for user-defined custom words
    /// (including 2-word spoken splits such as "white dictate" -> "WhiteDictate").
    static func applyCustomWords(_ text: String, customWords: [String], threshold: Double = 0.23) -> String {
        let cleanedTargets = customWords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleanedTargets.isEmpty else { return text }

        let rawTokens = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard !rawTokens.isEmpty else { return text }

        struct WordParts {
            let leading: String
            let core: String
            let trailing: String
        }

        func splitParts(_ token: String) -> WordParts {
            let chars = Array(token)
            var start = 0
            while start < chars.count && !chars[start].isLetter && !chars[start].isNumber {
                start += 1
            }
            var end = chars.count
            while end > start && !chars[end - 1].isLetter && !chars[end - 1].isNumber {
                end -= 1
            }
            return WordParts(
                leading: String(chars[..<start]),
                core: String(chars[start..<end]),
                trailing: String(chars[end...])
            )
        }

        let normalizedTargets: [(target: String, norm: String)] = cleanedTargets.map {
            let norm = String($0.lowercased().filter { $0.isLetter || $0.isNumber })
            return ($0, norm)
        }.filter { !$0.norm.isEmpty }

        var out: [String] = []
        var i = 0
        while i < rawTokens.count {
            let p1 = splitParts(rawTokens[i])
            guard !p1.core.isEmpty else {
                out.append(rawTokens[i])
                i += 1
                continue
            }

            // Try 2-word join first (e.g. "white dictate" -> "WhiteDictate")
            var matchedBigram = false
            if i + 1 < rawTokens.count {
                let p2 = splitParts(rawTokens[i + 1])
                if !p2.core.isEmpty && p1.trailing.isEmpty && p2.leading.isEmpty {
                    let combinedNorm = String((p1.core + p2.core).lowercased().filter { $0.isLetter || $0.isNumber })
                    if combinedNorm.count >= 5 {
                        if let best = bestMatch(for: combinedNorm, targets: normalizedTargets, threshold: threshold) {
                            out.append(p1.leading + best + p2.trailing)
                            i += 2
                            matchedBigram = true
                        }
                    }
                }
            }
            if matchedBigram { continue }

            // Single-word exact or fuzzy match
            let norm1 = String(p1.core.lowercased().filter { $0.isLetter || $0.isNumber })
            if let exact = cleanedTargets.first(where: { $0.caseInsensitiveCompare(p1.core) == .orderedSame }) {
                out.append(p1.leading + exact + p1.trailing)
            } else if norm1.count >= 3, let best = bestMatch(for: norm1, targets: normalizedTargets, threshold: threshold) {
                out.append(p1.leading + best + p1.trailing)
            } else {
                out.append(rawTokens[i])
            }
            i += 1
        }
        return out.joined(separator: " ")
    }

    private static func bestMatch(
        for normWord: String,
        targets: [(target: String, norm: String)],
        threshold: Double
    ) -> String? {
        var bestTarget: String?
        var bestScore = Double.greatestFiniteMagnitude
        for entry in targets {
            let maxLen = max(normWord.count, entry.norm.count)
            guard maxLen >= 3 else { continue }
            // Avoid aggressive false positives on very short words
            if min(normWord.count, entry.norm.count) <= 3 && normWord.first != entry.norm.first {
                continue
            }
            let dist = levenshtein(Array(normWord), Array(entry.norm))
            let ratio = Double(dist) / Double(maxLen)
            if ratio <= threshold && ratio < bestScore {
                bestScore = ratio
                bestTarget = entry.target
            }
        }
        return bestTarget
    }

    private static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        let m = a.count
        let n = b.count
        if m == 0 { return n }
        if n == 0 { return m }
        var dp = Array(0...n)
        for i in 1...m {
            var prev = dp[0]
            dp[0] = i
            for j in 1...n {
                let temp = dp[j]
                if a[i - 1] == b[j - 1] {
                    dp[j] = prev
                } else {
                    dp[j] = min(prev, min(dp[j], dp[j - 1])) + 1
                }
                prev = temp
            }
        }
        return dp[n]
    }

    static func applyVoiceSnippets(_ text: String, snippets: [VoiceSnippet]) -> String {
        let active = snippets
            .map {
                VoiceSnippet(
                    id: $0.id,
                    trigger: $0.trigger.trimmingCharacters(in: .whitespacesAndNewlines),
                    expansion: $0.expansion,
                    isEnabled: $0.isEnabled
                )
            }
            .filter { $0.isEnabled && !$0.trigger.isEmpty && !$0.expansion.isEmpty }
            .sorted { $0.trigger.count > $1.trigger.count }

        guard !active.isEmpty, !text.isEmpty else { return text }

        var result = text
        for snippet in active {
            let escapedTrigger = NSRegularExpression.escapedPattern(for: snippet.trigger)
            let pattern = "(?i)(?<![A-Za-z0-9_])\(escapedTrigger)(?![A-Za-z0-9_])"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            let template = NSRegularExpression.escapedTemplate(for: snippet.expansion)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: template)
        }
        return result
    }

    static var isAppleIntelligenceAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.availability == .available
        }
        #endif
        return false
    }

    static func cleanWithAppleIntelligenceIfEnabled(_ text: String, enabled: Bool) async -> String {
        guard enabled, !text.isEmpty else { return text }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.availability == .available else {
                return text
            }
            do {
                let instructions = """
                Clean the dictated transcript: fix capitalization, spelling, punctuation, and remove speech fillers. \
                Preserve exact meaning and word order. Do not answer questions or add commentary. Return only the cleaned text.
                """
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(to: text)
                let cleaned = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                return cleaned.isEmpty ? text : cleaned
            } catch {
                return text
            }
        }
        #endif
        return text
    }
}
