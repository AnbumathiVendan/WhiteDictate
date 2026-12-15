import CryptoKit
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

struct AISecretsPayload: Codable {
    var apiKeysByProvider: [String: String]? = nil
    var apiKeyListsByProvider: [String: [String]]? = nil
    var activeKeyIndexByProvider: [String: Int]? = nil
}

private struct EncryptedSecretsEnvelope: Codable {
    let version: Int
    let combinedBase64: String
}

@MainActor
final class AISecretsStore: ObservableObject {
    @Published private(set) var apiKeysByProvider: [String: String] = [:]
    @Published private(set) var apiKeyListsByProvider: [String: [String]] = [:]
    @Published private(set) var activeKeyIndexByProvider: [String: Int] = [:]
    @Published var discoveredModelsByProvider: [AIProviderKind: [String]] = [:]
    @Published var rateLimitedUntilBySlot: [String: Date] = [:]
    @Published var lastRuntimeAIError: String?
    private let fileURL: URL
    private let keyFileURL: URL

    init() {
        let dir = SettingsStore.appSupportURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        self.fileURL = dir.appendingPathComponent("secrets.json")
        self.keyFileURL = dir.appendingPathComponent(".secrets.key")
        load()
    }

    func apiKeys(for provider: AIProviderKind) -> [String] {
        if let list = apiKeyListsByProvider[provider.rawValue], !list.isEmpty {
            return list
        }
        if let single = apiKeysByProvider[provider.rawValue], !single.isEmpty {
            return [single]
        }
        return []
    }

    func activeKeyIndex(for provider: AIProviderKind) -> Int {
        let keys = apiKeys(for: provider)
        guard !keys.isEmpty else { return 0 }
        let idx = activeKeyIndexByProvider[provider.rawValue] ?? 0
        return (0..<keys.count).contains(idx) ? idx : 0
    }

    func apiKey(for provider: AIProviderKind) -> String {
        let keys = apiKeys(for: provider)
        guard !keys.isEmpty else { return "" }
        let idx = activeKeyIndex(for: provider)
        let candidate = keys[idx].trimmingCharacters(in: .whitespacesAndNewlines)
        if !candidate.isEmpty { return candidate }
        return keys.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
    }

    func setAPIKey(_ key: String, for provider: AIProviderKind) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = apiKeys(for: provider)
        if list.isEmpty {
            if !trimmed.isEmpty {
                list = [trimmed]
            }
            activeKeyIndexByProvider[provider.rawValue] = 0
        } else {
            let idx = activeKeyIndex(for: provider)
            list[idx] = trimmed
            list.removeAll { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if list.isEmpty {
                activeKeyIndexByProvider.removeValue(forKey: provider.rawValue)
            } else if idx >= list.count {
                activeKeyIndexByProvider[provider.rawValue] = 0
            }
        }
        commitKeyList(list, for: provider)
    }

    func updateAPIKey(_ key: String, at index: Int, for provider: AIProviderKind) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = apiKeys(for: provider)
        guard index >= 0 else { return }
        if index < list.count {
            list[index] = trimmed
        } else if !trimmed.isEmpty {
            list.append(trimmed)
        }
        commitKeyList(list, for: provider)
    }

    @discardableResult
    func addAPIKey(_ key: String = "", for provider: AIProviderKind) -> Int {
        var list = apiKeys(for: provider)
        list.append(key.trimmingCharacters(in: .whitespacesAndNewlines))
        let newIdx = list.count - 1
        if list.count == 1 {
            activeKeyIndexByProvider[provider.rawValue] = 0
        }
        commitKeyList(list, for: provider)
        return newIdx
    }

    func removeAPIKey(at index: Int, for provider: AIProviderKind) {
        var list = apiKeys(for: provider)
        guard list.indices.contains(index) else { return }
        list.remove(at: index)
        let currentActive = activeKeyIndex(for: provider)
        if list.isEmpty {
            activeKeyIndexByProvider.removeValue(forKey: provider.rawValue)
        } else if currentActive >= list.count {
            activeKeyIndexByProvider[provider.rawValue] = list.count - 1
        } else if index < currentActive {
            activeKeyIndexByProvider[provider.rawValue] = max(0, currentActive - 1)
        }
        commitKeyList(list, for: provider)
    }

    func setActiveKeyIndex(_ index: Int, for provider: AIProviderKind) {
        let list = apiKeys(for: provider)
        guard list.indices.contains(index) else { return }
        activeKeyIndexByProvider[provider.rawValue] = index
        syncSingleKeyCache(for: provider, list: list)
        save()
    }

    func hasAPIKey(for provider: AIProviderKind) -> Bool {
        apiKeys(for: provider).contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func commitKeyList(_ list: [String], for provider: AIProviderKind) {
        let cleaned = list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if cleaned.allSatisfy({ $0.isEmpty }) && cleaned.isEmpty {
            apiKeyListsByProvider.removeValue(forKey: provider.rawValue)
        } else {
            apiKeyListsByProvider[provider.rawValue] = cleaned
        }
        syncSingleKeyCache(for: provider, list: cleaned)
        save()
    }

    private func syncSingleKeyCache(for provider: AIProviderKind, list: [String]) {
        let idx = activeKeyIndexByProvider[provider.rawValue] ?? 0
        let active = (list.indices.contains(idx) ? list[idx] : list.first) ?? ""
        if active.isEmpty {
            apiKeysByProvider.removeValue(forKey: provider.rawValue)
        } else {
            apiKeysByProvider[provider.rawValue] = active
        }
    }

    func clearAllAPIKeys() {
        apiKeysByProvider.removeAll()
        apiKeyListsByProvider.removeAll()
        activeKeyIndexByProvider.removeAll()
        discoveredModelsByProvider.removeAll()
        rateLimitedUntilBySlot.removeAll()
        lastRuntimeAIError = nil
        save()
    }

    static func slotKey(provider: AIProviderKind, index: Int) -> String {
        "\(provider.rawValue)#\(index)"
    }

    func markRateLimited(provider: AIProviderKind, index: Int, durationSeconds: TimeInterval = 300) {
        let key = Self.slotKey(provider: provider, index: index)
        rateLimitedUntilBySlot[key] = Date().addingTimeInterval(durationSeconds)
    }

    func cooldownRemainingSeconds(for provider: AIProviderKind, index: Int) -> Int {
        let key = Self.slotKey(provider: provider, index: index)
        guard let until = rateLimitedUntilBySlot[key] else { return 0 }
        let rem = Int(ceil(until.timeIntervalSinceNow))
        if rem <= 0 {
            rateLimitedUntilBySlot.removeValue(forKey: key)
            return 0
        }
        return rem
    }

    func bestAvailableKeyIndex(for provider: AIProviderKind) -> Int {
        let keys = apiKeys(for: provider)
        guard !keys.isEmpty else { return 0 }
        let preferred = activeKeyIndex(for: provider)
        if cooldownRemainingSeconds(for: provider, index: preferred) == 0,
           !keys[preferred].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return preferred
        }
        if let openIdx = keys.indices.first(where: {
            !keys[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            cooldownRemainingSeconds(for: provider, index: $0) == 0
        }) {
            return openIdx
        }
        return preferred
    }

    private func loadOrCreateSymmetricKey() -> SymmetricKey {
        if let raw = try? Data(contentsOf: keyFileURL), raw.count == 32 {
            return SymmetricKey(data: raw)
        }
        let generated = SymmetricKey(size: .bits256)
        let keyData = generated.withUnsafeBytes { Data($0) }
        try? keyData.write(to: keyFileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFileURL.path)
        return generated
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }

        let decodedPayload: AISecretsPayload?
        var shouldMigratePlaintext = false

        if let envelope = try? JSONDecoder().decode(EncryptedSecretsEnvelope.self, from: data),
           envelope.version == 1,
           let combined = Data(base64Encoded: envelope.combinedBase64),
           let sealedBox = try? AES.GCM.SealedBox(combined: combined),
           let decrypted = try? AES.GCM.open(sealedBox, using: loadOrCreateSymmetricKey()),
           let payload = try? JSONDecoder().decode(AISecretsPayload.self, from: decrypted) {
            decodedPayload = payload
        } else if let legacyPayload = try? JSONDecoder().decode(AISecretsPayload.self, from: data) {
            decodedPayload = legacyPayload
            shouldMigratePlaintext = true
        } else {
            return
        }

        guard let decoded = decodedPayload else { return }
        let legacy = decoded.apiKeysByProvider ?? [:]
        var lists = decoded.apiKeyListsByProvider ?? [:]
        for (raw, single) in legacy {
            let trimmed = single.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && (lists[raw]?.isEmpty ?? true) {
                lists[raw] = [trimmed]
            }
        }
        apiKeysByProvider = legacy
        apiKeyListsByProvider = lists
        activeKeyIndexByProvider = decoded.activeKeyIndexByProvider ?? [:]
        if shouldMigratePlaintext {
            save()
        }
    }

    private func save() {
        let payload = AISecretsPayload(
            apiKeysByProvider: apiKeysByProvider,
            apiKeyListsByProvider: apiKeyListsByProvider,
            activeKeyIndexByProvider: activeKeyIndexByProvider
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let plaintext = try? encoder.encode(payload) else { return }

        if let sealed = try? AES.GCM.seal(plaintext, using: loadOrCreateSymmetricKey()),
           let combined = sealed.combined {
            let envelope = EncryptedSecretsEnvelope(version: 1, combinedBase64: combined.base64EncodedString())
            if let wrappedData = try? encoder.encode(envelope) {
                try? wrappedData.write(to: fileURL, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
                return
            }
        }
        try? plaintext.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

struct AIFallbackCandidate: Identifiable {
    let provider: AIProviderKind
    let model: String
    let apiKey: String
    let keyIndex: Int?

    var id: String { "\(provider.rawValue)#\(keyIndex ?? -1)" }

    var displayLabel: String {
        if let idx = keyIndex {
            return "\(provider.shortName) (Key #\(idx + 1))"
        }
        return provider == .appleIntelligence ? "Apple Intelligence (On-Device)" : provider.displayName
    }
}

struct AIPromptPreset: Identifiable {
    let id: String
    let title: String
    let prompt: String

    static let presets: [AIPromptPreset] = [
        AIPromptPreset(
            id: "polish",
            title: "Clean & Polish",
            prompt: AppSettings.defaultAIPrompt
        ),
        AIPromptPreset(
            id: "grammar",
            title: "Light Grammar Fix",
            prompt: "Fix punctuation, capitalization, and obvious transcription typos only. Keep every word and phrasing as spoken. Return only the corrected text."
        ),
        AIPromptPreset(
            id: "email",
            title: "Crisp Email",
            prompt: "Rewrite the dictated speech into a clear, concise, polite email or message while keeping all facts and names intact. Return only the polished message."
        ),
        AIPromptPreset(
            id: "bullets",
            title: "Structured Bullets",
            prompt: "Organize the dictated speech into clean, concise Markdown bullet points without omitting any facts, names, or numbers. Return only the Markdown."
        ),
    ]
}

enum AIPostProcessorError: LocalizedError {
    case missingAPIKey(AIProviderKind)
    case invalidEndpoint(String)
    case httpError(Int, String)
    case emptyResponse
    case appleIntelligenceUnavailable

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "Add your \(provider.displayName) API key first."
        case .invalidEndpoint(let msg):
            return msg
        case .httpError(let code, let detail):
            return "API error (\(code)): \(detail)"
        case .emptyResponse:
            return "The AI model returned an empty response."
        case .appleIntelligenceUnavailable:
            return "Apple Intelligence is not available on this Mac."
        }
    }
}

enum APIKeyValidationState: Equatable {
    case idle
    case checking
    case valid(String)
    case invalid(String)
}

struct APIValidationOutcome {
    let state: APIKeyValidationState
    let models: [String]
}

enum AITextTransformMode {
    case cleanGrammar
    case promptEngineering
    case custom(name: String, prompt: String)

    var dockHeader: String {
        switch self {
        case .cleanGrammar: return "CLEAN TEXT"
        case .promptEngineering: return "PROMPT FORMAT"
        case .custom(let name, _):
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "CUSTOM STYLE" : String(clean.uppercased().prefix(18))
        }
    }
}

enum AIPostProcessor {
    static func validateAPIKeyAndFetchModels(
        provider: AIProviderKind,
        apiKey: String,
        localBaseURL: String
    ) async -> APIValidationOutcome {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        switch provider {
        case .off, .appleIntelligence:
            return APIValidationOutcome(state: .idle, models: [])
        case .local:
            do {
                let models = try await fetchLocalModels(baseURL: localBaseURL, apiKey: key)
                let msg = models.isEmpty ? "Connected to local server" : "Connected (\(models.count) models)"
                return APIValidationOutcome(state: .valid(msg), models: models)
            } catch {
                return APIValidationOutcome(state: .invalid(error.localizedDescription), models: [])
            }
        case .google:
            guard !key.isEmpty else { return APIValidationOutcome(state: .idle, models: []) }
            guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models") else {
                return APIValidationOutcome(state: .invalid("Invalid Gemini endpoint."), models: [])
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            return await runValidationRequest(req, provider: .google)
        case .openai, .groq, .openRouter, .mistral, .deepSeek:
            guard !key.isEmpty else { return APIValidationOutcome(state: .idle, models: []) }
            guard let base = provider.openAICompatibleBaseURL,
                  let url = URL(string: "\(base)/models") else {
                return APIValidationOutcome(state: .invalid("Invalid \(provider.shortName) endpoint."), models: [])
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            return await runValidationRequest(req, provider: provider)
        case .anthropic:
            guard !key.isEmpty else { return APIValidationOutcome(state: .idle, models: []) }
            guard let url = URL(string: "https://api.anthropic.com/v1/models") else {
                return APIValidationOutcome(state: .invalid("Invalid Anthropic endpoint."), models: [])
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            return await runValidationRequest(req, provider: .anthropic)
        }
    }

    static func validateAPIKey(
        provider: AIProviderKind,
        apiKey: String,
        localBaseURL: String
    ) async -> APIKeyValidationState {
        await validateAPIKeyAndFetchModels(provider: provider, apiKey: apiKey, localBaseURL: localBaseURL).state
    }

    private static func runValidationRequest(_ req: URLRequest, provider: AIProviderKind) async -> APIValidationOutcome {
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return APIValidationOutcome(state: .invalid("No HTTP response from \(provider.shortName)."), models: [])
            }
            if (200...299).contains(http.statusCode) {
                let models = parseModelsList(from: data, provider: provider)
                return APIValidationOutcome(state: .valid("Valid \(provider.shortName) API key"), models: models)
            }
            let detail = parseErrorMessage(from: data)
            if http.statusCode == 401 || http.statusCode == 403 || http.statusCode == 400 {
                return APIValidationOutcome(state: .invalid("Invalid API key (\(http.statusCode)): \(detail)"), models: [])
            }
            return APIValidationOutcome(state: .invalid("HTTP \(http.statusCode): \(detail)"), models: [])
        } catch {
            return APIValidationOutcome(state: .invalid(error.localizedDescription), models: [])
        }
    }

    private static func parseModelsList(from data: Data, provider: AIProviderKind) -> [String] {
        switch provider {
        case .google:
            struct GoogleModelsResp: Decodable {
                struct Entry: Decodable {
                    let name: String
                    let supportedGenerationMethods: [String]?
                }
                let models: [Entry]?
            }
            guard let decoded = try? JSONDecoder().decode(GoogleModelsResp.self, from: data),
                  let entries = decoded.models else { return [] }
            let filtered = entries.filter { entry in
                let methods = entry.supportedGenerationMethods ?? []
                return methods.isEmpty || methods.contains("generateContent")
            }
            let rawIDs = filtered.map { entry in
                entry.name.hasPrefix("models/") ? String(entry.name.dropFirst(7)) : entry.name
            }
            return orderGoogleModels(rawIDs.filter { isRelevantGoogleTextModel($0) })
        case .openai, .anthropic, .groq, .openRouter, .mistral, .deepSeek, .local:
            struct ListResp: Decodable {
                struct Entry: Decodable { let id: String }
                let data: [Entry]?
            }
            guard let decoded = try? JSONDecoder().decode(ListResp.self, from: data),
                  let entries = decoded.data else { return [] }
            let rawIDs = entries.map(\.id)
            return orderAndFilterModels(rawIDs, provider: provider)
        case .off, .appleIntelligence:
            return []
        }
    }

    @MainActor
    static func fallbackCandidates(
        fromPrimary provider: AIProviderKind,
        primaryKeyIndex: Int?,
        settings: AppSettings,
        secrets: AISecretsStore
    ) -> [AIFallbackCandidate] {
        var candidates: [AIFallbackCandidate] = []
        if provider.requiresAPIKey {
            let sameProviderKeys = secrets.apiKeys(for: provider)
            let readyIndices = sameProviderKeys.indices.filter {
                $0 != primaryKeyIndex &&
                !sameProviderKeys[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                secrets.cooldownRemainingSeconds(for: provider, index: $0) == 0
            }
            let cooledIndices = sameProviderKeys.indices.filter {
                $0 != primaryKeyIndex &&
                !sameProviderKeys[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                secrets.cooldownRemainingSeconds(for: provider, index: $0) > 0
            }
            for idx in (readyIndices + cooledIndices) {
                candidates.append(
                    AIFallbackCandidate(
                        provider: provider,
                        model: settings.selectedModel(for: provider),
                        apiKey: sameProviderKeys[idx].trimmingCharacters(in: .whitespacesAndNewlines),
                        keyIndex: idx
                    )
                )
            }
        }

        for other in AIProviderKind.allCases where other != provider && other.requiresAPIKey {
            let keys = secrets.apiKeys(for: other)
            guard !keys.isEmpty else { continue }
            let preferredIdx = secrets.bestAvailableKeyIndex(for: other)
            let orderedIndices = ([preferredIdx] + keys.indices.filter { $0 != preferredIdx })
                .sorted { lhs, rhs in
                    let lc = secrets.cooldownRemainingSeconds(for: other, index: lhs) == 0
                    let rc = secrets.cooldownRemainingSeconds(for: other, index: rhs) == 0
                    return lc && !rc
                }
            for idx in orderedIndices {
                let clean = keys[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    candidates.append(
                        AIFallbackCandidate(
                            provider: other,
                            model: settings.selectedModel(for: other),
                            apiKey: clean,
                            keyIndex: idx
                        )
                    )
                }
            }
        }

        if provider != .appleIntelligence && TextCleanup.isAppleIntelligenceAvailable {
            candidates.append(
                AIFallbackCandidate(
                    provider: .appleIntelligence,
                    model: AIProviderKind.appleIntelligence.defaultModel,
                    apiKey: "",
                    keyIndex: nil
                )
            )
        }
        return candidates
    }

    @MainActor
    static func isProviderReady(settings: AppSettings, secrets: AISecretsStore) -> Bool {
        switch settings.aiProvider {
        case .off:
            return false
        case .appleIntelligence:
            return TextCleanup.isAppleIntelligenceAvailable
        case .google, .openai, .anthropic, .groq, .openRouter, .mistral, .deepSeek:
            return secrets.hasAPIKey(for: settings.aiProvider)
        case .local:
            return !settings.aiLocalBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !settings.selectedModel(for: .local).isEmpty
        }
    }

    static func polishText(
        _ text: String,
        settings: AppSettings,
        apiKey: String,
        providerOverride: AIProviderKind? = nil,
        modelOverride: String? = nil,
        appContextHint: String? = nil,
        precedingContext: String? = nil
    ) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let activeProvider = providerOverride ?? settings.aiProvider
        guard activeProvider != .off else { return trimmed }
        let activeModel = modelOverride ?? settings.selectedModel(for: activeProvider)

        var systemPrompt = buildSystemPrompt(
            basePrompt: settings.aiSystemPrompt,
            customWords: settings.aiIncludeCustomWordsInPrompt ? settings.customWords : [],
            appContextHint: settings.appAwareAIFormatting ? appContextHint : nil
        )
        if let ctx = precedingContext?.trimmingCharacters(in: .whitespacesAndNewlines), !ctx.isEmpty {
            systemPrompt += """


            Preceding Paragraph Context (READ-ONLY):
            The cursor currently sits immediately after the following text:
            "\(ctx)"
            Use this only to match capitalization, continuation punctuation, tense, and names—never repeat or rewrite the preceding text in your output.
            """
        }
        if let targetLang = translationTargetName(for: settings.translationTargetLanguageCode) {
            systemPrompt += """


            Voice Translation Mode:
            Translate the final cleaned text accurately into \(targetLang) while keeping the speaker's meaning, tone, names, and formatting intact. Return only the translated text.
            """
        }
        return try await generate(
            systemPrompt: systemPrompt,
            userPrompt: trimmed,
            provider: activeProvider,
            model: activeModel,
            apiKey: apiKey,
            localBaseURL: settings.aiLocalBaseURL,
            temperature: 0.2
        )
    }

    static func translationTargetName(for code: String) -> String? {
        guard code != "same", !code.isEmpty else { return nil }
        return DictationLanguageOption.translationTargets.first(where: { $0.code == code })?.name
    }

    static func translateOnly(
        _ text: String,
        targetLanguageCode: String,
        settings: AppSettings,
        apiKey: String,
        providerOverride: AIProviderKind? = nil,
        modelOverride: String? = nil
    ) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let targetName = translationTargetName(for: targetLanguageCode) else {
            return trimmed
        }
        let activeProvider = providerOverride ?? settings.aiProvider
        guard activeProvider != .off else { return trimmed }
        let activeModel = modelOverride ?? settings.selectedModel(for: activeProvider)

        let systemPrompt = """
        Translate the user's dictated text accurately into \(targetName).
        Preserve names, numbers, tone, and formatting. Never answer questions or add explanations—return only the translated text.
        """
        return try await generate(
            systemPrompt: systemPrompt,
            userPrompt: trimmed,
            provider: activeProvider,
            model: activeModel,
            apiKey: apiKey,
            localBaseURL: settings.aiLocalBaseURL,
            temperature: 0.15
        )
    }

    /// Answers a user's question about an ongoing or finished meeting transcript.
    static func askMeetingQuestion(
        _ question: String,
        transcriptWithSpeakers: String,
        settings: AppSettings,
        apiKey: String,
        providerOverride: AIProviderKind? = nil,
        modelOverride: String? = nil
    ) async throws -> String {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return "" }
        let activeProvider = providerOverride ?? settings.aiProvider
        guard activeProvider != .off else {
            throw NSError(domain: "WhiteDictate.MeetingAI", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Select an AI provider in the AI tab to ask live meeting questions."
            ])
        }
        let activeModel = modelOverride ?? settings.selectedModel(for: activeProvider)

        let systemPrompt = buildSystemPrompt(
            basePrompt: """
            You are a helpful real-time meeting assistant for WhiteDictate.
            Answer the user's question clearly and concisely based ONLY on the provided live meeting transcript.
            Reference speaker names and [MM:SS] timestamps when helpful.
            If the answer has not been discussed yet in the transcript, say so clearly instead of guessing.
            """,
            customWords: settings.aiIncludeCustomWordsInPrompt ? settings.customWords : []
        )

        let body = transcriptWithSpeakers.trimmingCharacters(in: .whitespacesAndNewlines)
        let userPrompt = """
        Live Meeting Transcript so far:
        \(body.isEmpty ? "(No speech transcribed yet.)" : body)

        Question: \(q)
        """

        return try await generate(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            provider: activeProvider,
            model: activeModel,
            apiKey: apiKey,
            localBaseURL: settings.aiLocalBaseURL,
            temperature: 0.25
        )
    }

    /// Attempts to infer spoken names for Person 1, Person 2, etc. (returns `[1: "Name", ...]`).
    static func inferSpeakerNames(
        transcriptWithSpeakers: String,
        settings: AppSettings,
        apiKey: String,
        providerOverride: AIProviderKind? = nil,
        modelOverride: String? = nil
    ) async -> [Int32: String] {
        let body = transcriptWithSpeakers.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeProvider = providerOverride ?? settings.aiProvider
        guard !body.isEmpty, activeProvider != .off else { return [:] }
        let activeModel = modelOverride ?? settings.selectedModel(for: activeProvider)

        let systemPrompt = """
        Identify any speaker names that are explicitly stated in the meeting transcript (for example, "Hi, I'm Anbu" or "Thanks Priya" when addressing the speaker).
        Return ONLY lines in the exact format:
        Person 1: Name
        Only include a line when you are confident of a real person's name. Do not guess or invent names. If no names are identifiable, return NONE.
        """

        guard let reply = try? await generate(
            systemPrompt: systemPrompt,
            userPrompt: String(body.prefix(4000)),
            provider: activeProvider,
            model: activeModel,
            apiKey: apiKey,
            localBaseURL: settings.aiLocalBaseURL,
            temperature: 0.1
        ) else {
            return [:]
        }

        var map: [Int32: String] = [:]
        for line in reply.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.lowercased().hasPrefix("person "),
                  let colonIdx = trimmed.firstIndex(of: ":") else { continue }
            let idPart = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 7)..<colonIdx]
                .trimmingCharacters(in: .whitespaces)
            let namePart = trimmed[trimmed.index(after: colonIdx)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let spkID = Int32(idPart),
               spkID > 0,
               !namePart.isEmpty,
               namePart.caseInsensitiveCompare("none") != .orderedSame,
               namePart.caseInsensitiveCompare("unknown") != .orderedSame {
                map[spkID] = namePart
            }
        }
        return map
    }

    /// Translates each segment individually (in batches) so side-by-side translation preserves timestamps & speakers.
    static func translateSegments(
        _ segments: [TranscriptSegmentItem],
        targetLanguageName: String,
        settings: AppSettings,
        apiKey: String,
        providerOverride: AIProviderKind? = nil,
        modelOverride: String? = nil
    ) async throws -> [TranscriptSegmentItem] {
        guard !segments.isEmpty else { return [] }
        let activeProvider = providerOverride ?? settings.aiProvider
        guard activeProvider != .off else {
            throw AIPostProcessorError.missingAPIKey(activeProvider)
        }
        let activeModel = modelOverride ?? settings.selectedModel(for: activeProvider)
        let batchSize = 24
        var translatedOutput: [TranscriptSegmentItem] = []

        var start = 0
        while start < segments.count {
            let end = min(segments.count, start + batchSize)
            let slice = Array(segments[start..<end])
            let indexedInput = slice.enumerated().map { "[\($0.offset + 1)] \($0.element.text)" }.joined(separator: "\n")
            let sysPrompt = """
            Translate every numbered line accurately into \(targetLanguageName).
            Preserve the exact `[N]` prefix at the start of every line, one line per input item.
            Do not merge or skip lines and do not add commentary.
            """
            let reply = try await generate(
                systemPrompt: sysPrompt,
                userPrompt: indexedInput,
                provider: activeProvider,
                model: activeModel,
                apiKey: apiKey,
                localBaseURL: settings.aiLocalBaseURL,
                temperature: 0.15
            )

            var parsedByNumber: [Int: String] = [:]
            for line in reply.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("["),
                      let closeIdx = trimmed.firstIndex(of: "]"),
                      let num = Int(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx]) else { continue }
                let after = String(trimmed[trimmed.index(after: closeIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !after.isEmpty {
                    parsedByNumber[num] = after
                }
            }

            for (idx, seg) in slice.enumerated() {
                let translatedText = parsedByNumber[idx + 1] ?? seg.text
                translatedOutput.append(
                    TranscriptSegmentItem(
                        id: seg.id,
                        t0Ms: seg.t0Ms,
                        t1Ms: seg.t1Ms,
                        speakerID: seg.speakerID,
                        text: translatedText
                    )
                )
            }
            start = end
        }
        return translatedOutput
    }

    /// Produces a structured Markdown summary for any transcript document with configurable summary options.
    static func summarizeDocument(
        _ document: TranscriptDocument,
        includeTimestamps: Bool = true,
        includeSpeakers: Bool = true,
        useSections: Bool = true,
        useBullets: Bool = true,
        settings: AppSettings,
        apiKey: String,
        providerOverride: AIProviderKind? = nil,
        modelOverride: String? = nil
    ) async throws -> String {
        let activeProvider = providerOverride ?? settings.aiProvider
        let activeModel = modelOverride ?? settings.selectedModel(for: activeProvider)
        guard activeProvider != .off else {
            throw AIPostProcessorError.missingAPIKey(activeProvider)
        }
        let transcriptBody = TranscriptFormatter.renderPlainText(
            segments: document.segments,
            includeTimestamps: includeTimestamps,
            speakerNames: includeSpeakers ? document.speakerNames : [:]
        )
        let inputText = transcriptBody.isEmpty ? document.previewSnippet : transcriptBody
        guard !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ""
        }

        let sectionRule = useSections
            ? "Use clear Markdown `##` section headings (such as Overview, Key Topics, Decisions, Action Items)."
            : "Write compact flowing prose without section subheadings."
        let bulletRule = useBullets
            ? "Use concise bullet points (`- `) for key takeaways and action items."
            : "Prefer clean short paragraphs instead of bullet lists."
        let refRule = includeTimestamps || includeSpeakers
            ? "Reference \(includeSpeakers ? "speaker names" : "")\(includeSpeakers && includeTimestamps ? " and " : "")\(includeTimestamps ? "[MM:SS] timestamps" : "") where helpful."
            : "Focus purely on the substance."

        let sysPrompt = buildSystemPrompt(
            basePrompt: """
            Summarize this \(document.category.displayName.lowercased()) transcript ("\(document.title)").
            1. \(sectionRule)
            2. \(bulletRule)
            3. \(refRule)
            4. Do not invent facts or reproduce the full verbatim transcript. Return only clean Markdown.
            """,
            customWords: settings.aiIncludeCustomWordsInPrompt ? settings.customWords : []
        )

        return try await generate(
            systemPrompt: sysPrompt,
            userPrompt: inputText,
            provider: activeProvider,
            model: activeModel,
            apiKey: apiKey,
            localBaseURL: settings.aiLocalBaseURL,
            temperature: 0.25
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Produces a complete structured Markdown summary after a meeting finishes.
    static func summarizeMeeting(
        _ transcriptWithSpeakers: String,
        meetingApp: String,
        durationSeconds: Int,
        speakerList: [String],
        qaHistory: [(question: String, answer: String)],
        settings: AppSettings,
        apiKey: String,
        providerOverride: AIProviderKind? = nil,
        modelOverride: String? = nil
    ) async throws -> (title: String, markdownBody: String) {
        let body = transcriptWithSpeakers.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeProvider = providerOverride ?? settings.aiProvider
        let activeModel = modelOverride ?? settings.selectedModel(for: activeProvider)
        let mins = max(1, durationSeconds / 60)

        guard activeProvider != .off, !body.isEmpty else {
            let fallbackTitle = "\(meetingApp) Meeting Notes"
            let md = """
            ## Summary
            Recorded \(mins)m session from \(meetingApp).

            ## Transcript
            \(body)
            """
            return (fallbackTitle, md)
        }

        let participantsLine = speakerList.isEmpty ? "Unknown" : speakerList.joined(separator: ", ")
        let qaSection = qaHistory.isEmpty ? "" : "\n\nLive Q&A Asked During Meeting:\n" + qaHistory.map {
            "- Q: \($0.question)\n  A: \($0.answer)"
        }.joined(separator: "\n")

        let systemPrompt = buildSystemPrompt(
            basePrompt: """
            You create crisp, accurate, Markdown meeting notes (Wispr Flow / Granola style).
            Given a timestamped, speaker-attributed meeting transcript:
            1. First line MUST be a concise Markdown H1 title: `# <Short Descriptive Title>`
            2. Include:
               `## Executive Summary` (3–5 clear sentences)
               `## Key Decisions & Takeaways` (concise bullet list citing speakers & `[MM:SS]` timestamps)
               `## Action Items` (checkbox bullets `- [ ] **Owner** — Task`, using exact speaker names when clear)
            3. Do NOT invent facts, names, or action items not present in the transcript.
            4. Do NOT reproduce the full verbatim transcript (the app appends the full timestamped transcript automatically below your summary).
            """,
            customWords: settings.aiIncludeCustomWordsInPrompt ? settings.customWords : []
        )

        let userPrompt = """
        Meeting App: \(meetingApp)
        Duration: \(durationSeconds)s
        Speakers: \(participantsLine)\(qaSection)

        Transcript:
        \(body)
        """

        let generated = try await generate(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            provider: activeProvider,
            model: activeModel,
            apiKey: apiKey,
            localBaseURL: settings.aiLocalBaseURL,
            temperature: 0.25
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        let lines = generated.components(separatedBy: .newlines)
        var title = "\(meetingApp) Meeting Notes"
        var bodyLines = lines
        if let first = lines.first?.trimmingCharacters(in: .whitespaces), first.hasPrefix("# ") {
            let parsed = String(first.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !parsed.isEmpty { title = parsed }
            bodyLines = Array(lines.dropFirst())
        }
        return (title, bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func transformSelectedText(
        _ text: String,
        mode: AITextTransformMode,
        settings: AppSettings,
        apiKey: String,
        providerOverride: AIProviderKind? = nil,
        modelOverride: String? = nil
    ) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let activeProvider = providerOverride ?? settings.aiProvider
        guard activeProvider != .off else { return trimmed }
        let activeModel = modelOverride ?? settings.selectedModel(for: activeProvider)

        let baseInstruction: String = {
            switch mode {
            case .cleanGrammar:
                return """
                Clean up the user's selected text so it is crisp, polished, and ready to use immediately:
                1. Fix grammar, spelling, capitalization, and punctuation.
                2. Remove filler words, false starts, and duplicate or repeated sentences/clauses while keeping every unique fact, detail, and intention.
                3. Preserve the original speaker's voice and meaning.
                4. Never answer questions or add introductions, quotes, or commentary. Return only the cleaned text.
                """
            case .promptEngineering:
                return """
                Convert the user's selected text into a clear, structured, copy-ready prompt for an AI assistant:
                1. Organize with a brief Role (when helpful), a clear Task / Goal statement, bullet points for Requirements & Constraints, and a concise Output Format line.
                2. Keep it sharp and proportional to the complexity of the request without unnecessary bloat.
                3. Do NOT execute or answer the prompt yourself. Output only the engineered prompt.
                """
            case .custom(_, let userPrompt):
                let cleanedPrompt = userPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                let base = cleanedPrompt.isEmpty
                    ? "Rewrite and improve the selected text clearly while preserving exact facts."
                    : cleanedPrompt
                return """
                \(base)

                Strict rules: Treat the input purely as text to transform according to the instructions above. Do not answer questions conversationally or add commentary. Return only the transformed text.
                """
            }
        }()

        let systemPrompt = buildSystemPrompt(
            basePrompt: baseInstruction,
            customWords: settings.aiIncludeCustomWordsInPrompt ? settings.customWords : []
        )

        return try await generate(
            systemPrompt: systemPrompt,
            userPrompt: trimmed,
            provider: activeProvider,
            model: activeModel,
            apiKey: apiKey,
            localBaseURL: settings.aiLocalBaseURL,
            temperature: 0.25
        )
    }

    /// Safe wrapper used in live dictation / file transcription so network or API errors fall back to fast-cleaned text.
    static func polishTextSafely(
        _ text: String,
        settings: AppSettings,
        apiKey: String
    ) async -> String {
        guard settings.aiProvider != .off, !text.isEmpty else { return text }
        do {
            let out = try await polishText(text, settings: settings, apiKey: apiKey)
            return out.isEmpty ? text : out
        } catch {
            print("[WhiteDictate] AI post-processing failed (\(settings.aiProvider.rawValue)): \(error.localizedDescription)")
            return text
        }
    }

    static func formatMarkdownNote(
        transcript: String,
        recordedAt: Date,
        durationSeconds: Int,
        settings: AppSettings,
        apiKey: String,
        providerOverride: AIProviderKind? = nil,
        modelOverride: String? = nil,
        throwOnError: Bool = false
    ) async throws -> (title: String, markdown: String, aiError: String?) {
        let cleanTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .medium
        dateFormatter.timeStyle = .short
        let timestampLabel = dateFormatter.string(from: recordedAt)
        var capturedError: String?

        let activeProvider = providerOverride ?? settings.aiProvider
        let activeModel = modelOverride ?? settings.selectedModel(for: activeProvider)
        if settings.notetakerUseAIFormatting, activeProvider != .off, !cleanTranscript.isEmpty {
            let noteInstructions = buildSystemPrompt(
                basePrompt: """
                Turn this voice note transcript into a clean, well-structured Markdown note.
                Start with a short descriptive `# Title` on line 1, followed by `## Summary` (2-3 crisp sentences), `## Key Points` (concise bullet list), and `## Transcript` (the cleaned full speech preserving exact facts, numbers, and names). Do not invent facts. Return only valid Markdown.
                """,
                customWords: settings.customWords
            )
            do {
                let aiMarkdown = try await generate(
                    systemPrompt: noteInstructions,
                    userPrompt: cleanTranscript,
                    provider: activeProvider,
                    model: activeModel,
                    apiKey: apiKey,
                    localBaseURL: settings.aiLocalBaseURL,
                    temperature: 0.25
                )
                if !aiMarkdown.isEmpty {
                    let parsedTitle = extractMarkdownTitle(from: aiMarkdown) ?? "Voice Note \(timestampLabel)"
                    let metadataLine = "_Recorded \(timestampLabel) • \(formatDuration(durationSeconds)) • \(activeProvider.shortName)_"
                    let withMeta = insertMetadataAfterTitle(aiMarkdown, metadataLine: metadataLine)
                    return (parsedTitle, withMeta, nil)
                }
            } catch {
                if throwOnError {
                    throw error
                }
                capturedError = error.localizedDescription
                print("[WhiteDictate] Notetaker AI formatting fallback: \(error.localizedDescription)")
            }
        }

        let title = "Voice Note — \(timestampLabel)"
        let md = """
        # \(title)

        _Recorded \(timestampLabel) • \(formatDuration(durationSeconds))_

        ## Transcript

        \(cleanTranscript)
        """
        return (title, md + "\n", capturedError)
    }

    static func fetchLocalModels(baseURL: String, apiKey: String) async throws -> [String] {
        let root = try validatedLocalOpenAIRoot(baseURL)
        guard let url = URL(string: "\(root)/models") else {
            throw AIPostProcessorError.invalidEndpoint("Invalid local server URL.")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        }

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AIPostProcessorError.httpError(http.statusCode, parseErrorMessage(from: data))
        }

        struct ModelsListResponse: Decodable {
            struct Entry: Decodable { let id: String }
            let data: [Entry]?
        }
        if let decoded = try? JSONDecoder().decode(ModelsListResponse.self, from: data), let list = decoded.data {
            return list.map(\.id)
        }
        // Fallback for native Ollama `/api/tags` if user pasted root URL
        struct OllamaTagsResponse: Decodable {
            struct Tag: Decodable { let name: String }
            let models: [Tag]?
        }
        if let ollama = try? JSONDecoder().decode(OllamaTagsResponse.self, from: data), let list = ollama.models {
            return list.map(\.name)
        }
        return []
    }

    // MARK: - Provider Dispatch

    private static func generate(
        systemPrompt: String,
        userPrompt: String,
        provider: AIProviderKind,
        model: String,
        apiKey: String,
        localBaseURL: String,
        temperature: Double
    ) async throws -> String {
        let raw: String
        switch provider {
        case .off:
            raw = userPrompt
        case .appleIntelligence:
            raw = try await runAppleIntelligence(systemPrompt: systemPrompt, userPrompt: userPrompt)
        case .google:
            raw = try await runGemini(systemPrompt: systemPrompt, userPrompt: userPrompt, model: model, apiKey: apiKey, temperature: temperature)
        case .openai, .groq, .openRouter, .mistral, .deepSeek:
            let base = provider.openAICompatibleBaseURL ?? "https://api.openai.com/v1"
            raw = try await runOpenAICompatible(
                endpointURL: "\(base)/chat/completions",
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                model: model,
                apiKey: apiKey,
                requireKey: true,
                provider: provider,
                temperature: temperature
            )
        case .anthropic:
            raw = try await runAnthropic(systemPrompt: systemPrompt, userPrompt: userPrompt, model: model, apiKey: apiKey, temperature: temperature)
        case .local:
            let root = try validatedLocalOpenAIRoot(localBaseURL)
            raw = try await runOpenAICompatible(
                endpointURL: "\(root)/chat/completions",
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                model: model,
                apiKey: apiKey,
                requireKey: false,
                provider: .local,
                temperature: temperature
            )
        }
        return stripReasoningTags(raw)
    }

    private static func stripReasoningTags(_ text: String) -> String {
        var result = text
        while let openRange = result.range(of: "<think>"),
              let closeRange = result.range(of: "</think>", range: openRange.upperBound..<result.endIndex) {
            result.removeSubrange(openRange.lowerBound..<closeRange.upperBound)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func runAppleIntelligence(systemPrompt: String, userPrompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.availability == .available else {
                throw AIPostProcessorError.appleIntelligenceUnavailable
            }
            let session = LanguageModelSession(instructions: systemPrompt)
            let response = try await session.respond(to: userPrompt)
            let cleaned = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { throw AIPostProcessorError.emptyResponse }
            return cleaned
        }
        #endif
        throw AIPostProcessorError.appleIntelligenceUnavailable
    }

    private static func runGemini(
        systemPrompt: String,
        userPrompt: String,
        model: String,
        apiKey: String,
        temperature: Double
    ) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AIPostProcessorError.missingAPIKey(.google) }

        var safeModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if safeModel.hasPrefix("models/") {
            safeModel = String(safeModel.dropFirst(7))
        }

        do {
            return try await performGeminiRequest(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                model: safeModel,
                apiKey: key,
                temperature: temperature
            )
        } catch let AIPostProcessorError.httpError(code, _) where code == 404 {
            // If a preset/default model ID isn't available on this API key, discover an available flash model and retry once.
            let outcome = await validateAPIKeyAndFetchModels(provider: .google, apiKey: key, localBaseURL: "")
            if let fallback = preferredGoogleModel(from: outcome.models, excluding: safeModel) {
                return try await performGeminiRequest(
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    model: fallback,
                    apiKey: key,
                    temperature: temperature
                )
            }
            throw AIPostProcessorError.httpError(404, "Model '\(safeModel)' was not found on your Gemini API key.")
        }
    }

    static func isRelevantChatModel(_ modelID: String, provider: AIProviderKind) -> Bool {
        let id = modelID.lowercased()
        switch provider {
        case .off, .appleIntelligence:
            return false
        case .google:
            return isRelevantGoogleTextModel(modelID)
        case .groq:
            let excluded = [
                "whisper", "tts", "orpheus", "playai", "guard", "safeguard",
                "compound", "allam", "embed", "moderation", "audio", "speech",
                "transcribe", "vision"
            ]
            return !excluded.contains(where: { id.contains($0) })
        case .openai:
            let excluded = [
                "whisper", "tts", "dall-e", "gpt-image", "chatgpt-image",
                "embed", "moderation", "sora", "realtime", "audio",
                "transcribe", "search", "babbage", "davinci", "instruct",
                "codex-mini"
            ]
            if excluded.contains(where: { id.contains($0) }) { return false }
            return id.hasPrefix("gpt-") || id.hasPrefix("o1") || id.hasPrefix("o3") || id.hasPrefix("o4") || id == "chatgpt-4o-latest"
        case .anthropic:
            return id.hasPrefix("claude-") && !id.contains("instant")
        case .openRouter:
            let excluded = [
                "dall-e", "flux", "midjourney", "stable-diffusion", "whisper",
                "tts", "embed", "sora", "imagen", "veo", "lyria", "moderat",
                "speech", "transcribe", "audio"
            ]
            return !excluded.contains(where: { id.contains($0) })
        case .mistral:
            let excluded = ["embed", "ocr", "moderation", "voxtral", "transcribe", "audio"]
            return !excluded.contains(where: { id.contains($0) })
        case .deepSeek:
            return id.contains("deepseek") && !id.contains("embed")
        case .local:
            return !id.contains("embed")
        }
    }

    static func orderAndFilterModels(_ rawIDs: [String], provider: AIProviderKind) -> [String] {
        let filtered = rawIDs.filter { isRelevantChatModel($0, provider: provider) }
        var seen = Set<String>()
        var ordered: [String] = []
        for preset in provider.presetModels where filtered.contains(preset) && seen.insert(preset).inserted {
            ordered.append(preset)
        }
        for id in filtered where seen.insert(id).inserted {
            ordered.append(id)
        }
        return ordered
    }

    static func isRelevantGoogleTextModel(_ modelID: String) -> Bool {
        let id = modelID.lowercased()
        guard id.contains("gemini") else { return false }

        // Exclude deprecated 1.x / 2.x generations
        if id.hasPrefix("gemini-1.") || id.hasPrefix("gemini-2.") || id == "gemini-pro" || id == "gemini-pro-vision" {
            return false
        }

        // Exclude non-text/specialty modalities (TTS, image, live audio/video, embeddings, etc.)
        let excludedTokens = [
            "tts", "image", "live", "embedding", "aqa", "robotics",
            "nano-banana", "omni", "transcribe", "vision", "computer-use",
            "audio", "learnlm", "exp-"
        ]
        if excludedTokens.contains(where: { id.contains($0) }) {
            return false
        }
        return true
    }

    static func orderGoogleModels(_ models: [String]) -> [String] {
        let priority = [
            "gemini-flash-lite-latest",
            "gemini-flash-latest",
            "gemini-4-hydrogen",
            "gemini-3.5-flash-lite",
            "gemini-3.8-flash",
            "gemini-3.6-flash",
            "gemini-4-neon",
            "gemini-4-argon",
            "gemini-4-carbon",
            "gemini-3.1-flash-lite",
            "gemini-3.1-pro-preview"
        ]
        var seen = Set<String>()
        var ordered: [String] = []
        for p in priority where models.contains(p) && seen.insert(p).inserted {
            ordered.append(p)
        }
        for m in models where seen.insert(m).inserted {
            ordered.append(m)
        }
        return ordered
    }

    static func preferredGoogleModel(from available: [String], excluding excluded: String? = nil) -> String? {
        let candidates = available.filter { $0 != excluded && isRelevantGoogleTextModel($0) }
        let preferredOrder = [
            "gemini-flash-lite-latest",
            "gemini-3.5-flash-lite",
            "gemini-flash-latest",
            "gemini-4-hydrogen",
            "gemini-3.8-flash",
            "gemini-3.6-flash",
        ]
        for pref in preferredOrder {
            if let match = candidates.first(where: { $0 == pref }) {
                return match
            }
        }
        if let anyFlash = candidates.first(where: { $0.contains("flash") }) {
            return anyFlash
        }
        return candidates.first
    }

    private static func performGeminiRequest(
        systemPrompt: String,
        userPrompt: String,
        model: String,
        apiKey: String,
        temperature: Double
    ) async throws -> String {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent") else {
            throw AIPostProcessorError.invalidEndpoint("Invalid Gemini model name.")
        }

        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": userPrompt]]
                ]
            ],
            "generationConfig": [
                "temperature": temperature
            ]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AIPostProcessorError.httpError(http.statusCode, parseErrorMessage(from: data))
        }

        struct GeminiResponse: Decodable {
            struct Candidate: Decodable {
                struct Content: Decodable {
                    struct Part: Decodable { let text: String? }
                    let parts: [Part]?
                }
                let content: Content?
            }
            let candidates: [Candidate]?
        }
        let decoded = try JSONDecoder().decode(GeminiResponse.self, from: data)
        let text = decoded.candidates?.first?.content?.parts?.compactMap(\.text).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { throw AIPostProcessorError.emptyResponse }
        return text
    }

    private static func runOpenAICompatible(
        endpointURL: String,
        systemPrompt: String,
        userPrompt: String,
        model: String,
        apiKey: String,
        requireKey: Bool,
        provider: AIProviderKind,
        temperature: Double
    ) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if requireKey && key.isEmpty {
            throw AIPostProcessorError.missingAPIKey(provider)
        }
        guard let url = URL(string: endpointURL) else {
            throw AIPostProcessorError.invalidEndpoint("Invalid endpoint URL: \(endpointURL)")
        }

        let body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": temperature,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AIPostProcessorError.httpError(http.statusCode, parseErrorMessage(from: data))
        }

        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message?
            }
            let choices: [Choice]?
        }
        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        let text = decoded.choices?.first?.message?.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { throw AIPostProcessorError.emptyResponse }
        return text
    }

    private static func runAnthropic(
        systemPrompt: String,
        userPrompt: String,
        model: String,
        apiKey: String,
        temperature: Double
    ) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AIPostProcessorError.missingAPIKey(.anthropic) }
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else {
            throw AIPostProcessorError.invalidEndpoint("Invalid Anthropic endpoint URL.")
        }

        let body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "max_tokens": 2048,
            "temperature": temperature,
            "system": systemPrompt,
            "messages": [
                ["role": "user", "content": userPrompt]
            ]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AIPostProcessorError.httpError(http.statusCode, parseErrorMessage(from: data))
        }

        struct AnthropicResponse: Decodable {
            struct Block: Decodable {
                let type: String?
                let text: String?
            }
            let content: [Block]?
        }
        let decoded = try JSONDecoder().decode(AnthropicResponse.self, from: data)
        let text = decoded.content?.filter { $0.type == "text" }.compactMap(\.text).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { throw AIPostProcessorError.emptyResponse }
        return text
    }

    // MARK: - Helpers

    static func buildSystemPrompt(
        basePrompt: String,
        customWords: [String],
        appContextHint: String? = nil
    ) -> String {
        let base = basePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBase = base.isEmpty ? AppSettings.defaultAIPrompt : base
        var parts: [String] = [effectiveBase]

        let cleanedWords = customWords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !cleanedWords.isEmpty {
            parts.append("Important custom vocabulary — always spell and capitalize these exact terms/names properly if they or phonetically close variants appear: \(cleanedWords.joined(separator: ", ")).")
        }

        if let hint = appContextHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            parts.append(hint)
        }
        return parts.joined(separator: "\n\n")
    }

    private static func validatedLocalOpenAIRoot(_ raw: String) throws -> String {
        let root = normalizedOpenAIRoot(raw)
        guard let url = URL(string: root),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased() else {
            throw AIPostProcessorError.invalidEndpoint("Invalid endpoint URL.")
        }
        let isLoopback = (host == "localhost" || host == "127.0.0.1" || host == "::1")
        if scheme == "https" || (scheme == "http" && isLoopback) {
            return root
        }
        throw AIPostProcessorError.invalidEndpoint("Remote AI endpoints must use HTTPS. Plain HTTP is allowed only for localhost.")
    }

    private static func normalizedOpenAIRoot(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { trimmed = "http://localhost:11434/v1" }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if trimmed.hasSuffix("/chat/completions") {
            trimmed = String(trimmed.dropLast("/chat/completions".count))
        }
        if !trimmed.hasSuffix("/v1") && (trimmed.contains("11434") || trimmed.contains("1234")) {
            trimmed += "/v1"
        }
        return trimmed
    }

    private static func parseErrorMessage(from data: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String {
                return msg
            }
            if let msg = obj["message"] as? String {
                return msg
            }
        }
        return String(data: data, encoding: .utf8)?.prefix(200).description ?? "Unknown error"
    }

    private static func extractMarkdownTitle(from md: String) -> String? {
        for line in md.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("# ") {
                let heading = String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty { return heading }
            }
        }
        return nil
    }

    private static func insertMetadataAfterTitle(_ md: String, metadataLine: String) -> String {
        var lines = md.components(separatedBy: .newlines)
        if let firstHeadingIdx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("# ") }) {
            lines.insert("", at: firstHeadingIdx + 1)
            lines.insert(metadataLine, at: firstHeadingIdx + 2)
            return lines.joined(separator: "\n") + "\n"
        }
        return "\(metadataLine)\n\n\(md)\n"
    }

    private static func formatDuration(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return mins > 0 ? "\(mins)m \(secs)s" : "\(secs)s"
    }
}

enum ActiveAppContext {
    static func formattingHint(bundleIdentifier: String?, appName: String?) -> String? {
        let bid = (bundleIdentifier ?? "").lowercased()
        let name = (appName ?? "").lowercased()
        if bid.isEmpty && name.isEmpty { return nil }

        if bid.contains("mail") || bid.contains("spark") || bid.contains("mimestream")
            || bid.contains("outlook") || name.contains("mail") || name.contains("gmail") {
            return "Target application: Email client (\(appName ?? "Mail")). Format greetings with line breaks, readable body paragraphs, and a separated sign-off when appropriate."
        }
        if bid.contains("slack") || bid.contains("mobilesms") || bid.contains("whatsapp")
            || bid.contains("discord") || bid.contains("telegram") || bid.contains("teams")
            || name.contains("slack") || name.contains("messages") || name.contains("whatsapp") {
            return "Target application: Messaging/Chat (\(appName ?? "Chat")). Keep tone natural, concise, and conversational."
        }
        if bid.contains("vscode") || bid.contains("cursor") || bid.contains("dt.xcode")
            || bid.contains("terminal") || bid.contains("iterm") || bid.contains("ghostty")
            || bid.contains("warp") || bid.contains("jetbrains") || name.contains("code") || name.contains("terminal") {
            return "Target application: Code editor or Terminal (\(appName ?? "IDE")). Preserve camelCase, snake_case, flags, file paths, and technical terms accurately."
        }
        if bid.contains("obsidian") || bid.contains("notion") || bid.contains("notes")
            || bid.contains("bear") || bid.contains("craft") || name.contains("notes") || name.contains("obsidian") {
            return "Target application: Notes & documentation (\(appName ?? "Notes")). Favor clean Markdown structure and bullet points when appropriate."
        }
        return nil
    }
}
