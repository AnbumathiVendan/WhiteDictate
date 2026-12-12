import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

struct AISecretsPayload: Codable {
    var apiKeysByProvider: [String: String] = [:]
}

@MainActor
final class AISecretsStore: ObservableObject {
    @Published private(set) var apiKeysByProvider: [String: String] = [:]
    @Published var discoveredModelsByProvider: [AIProviderKind: [String]] = [:]
    @Published var lastRuntimeAIError: String?
    private let fileURL: URL

    init() {
        let dir = SettingsStore.appSupportURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("secrets.json")
        load()
    }

    func apiKey(for provider: AIProviderKind) -> String {
        apiKeysByProvider[provider.rawValue] ?? ""
    }

    func setAPIKey(_ key: String, for provider: AIProviderKind) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            apiKeysByProvider.removeValue(forKey: provider.rawValue)
        } else {
            apiKeysByProvider[provider.rawValue] = trimmed
        }
        save()
    }

    func hasAPIKey(for provider: AIProviderKind) -> Bool {
        !apiKey(for: provider).isEmpty
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(AISecretsPayload.self, from: data) else {
            return
        }
        apiKeysByProvider = decoded.apiKeysByProvider
    }

    private func save() {
        let payload = AISecretsPayload(apiKeysByProvider: apiKeysByProvider)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(payload) else { return }
        try? data.write(to: fileURL, options: .atomic)
        // Keep API keys readable only by the current macOS user.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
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
        case .openai:
            guard !key.isEmpty else { return APIValidationOutcome(state: .idle, models: []) }
            guard let url = URL(string: "https://api.openai.com/v1/models") else {
                return APIValidationOutcome(state: .invalid("Invalid OpenAI endpoint."), models: [])
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            return await runValidationRequest(req, provider: .openai)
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
        case .openai, .anthropic, .local:
            struct ListResp: Decodable {
                struct Entry: Decodable { let id: String }
                let data: [Entry]?
            }
            guard let decoded = try? JSONDecoder().decode(ListResp.self, from: data),
                  let entries = decoded.data else { return [] }
            return entries.map(\.id)
        case .off, .appleIntelligence:
            return []
        }
    }

    @MainActor
    static func isProviderReady(settings: AppSettings, secrets: AISecretsStore) -> Bool {
        switch settings.aiProvider {
        case .off:
            return false
        case .appleIntelligence:
            return TextCleanup.isAppleIntelligenceAvailable
        case .google, .openai, .anthropic:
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
        appContextHint: String? = nil
    ) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard settings.aiProvider != .off else { return trimmed }

        let systemPrompt = buildSystemPrompt(
            basePrompt: settings.aiSystemPrompt,
            customWords: settings.aiIncludeCustomWordsInPrompt ? settings.customWords : [],
            appContextHint: settings.appAwareAIFormatting ? appContextHint : nil
        )
        return try await generate(
            systemPrompt: systemPrompt,
            userPrompt: trimmed,
            provider: settings.aiProvider,
            model: settings.selectedModel(for: settings.aiProvider),
            apiKey: apiKey,
            localBaseURL: settings.aiLocalBaseURL,
            temperature: 0.2
        )
    }

    static func transformSelectedText(
        _ text: String,
        mode: AITextTransformMode,
        settings: AppSettings,
        apiKey: String
    ) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard settings.aiProvider != .off else { return trimmed }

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
            provider: settings.aiProvider,
            model: settings.selectedModel(for: settings.aiProvider),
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
        apiKey: String
    ) async -> (title: String, markdown: String, aiError: String?) {
        let cleanTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .medium
        dateFormatter.timeStyle = .short
        let timestampLabel = dateFormatter.string(from: recordedAt)
        var capturedError: String?

        if settings.notetakerUseAIFormatting, settings.aiProvider != .off, !cleanTranscript.isEmpty {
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
                    provider: settings.aiProvider,
                    model: settings.selectedModel(for: settings.aiProvider),
                    apiKey: apiKey,
                    localBaseURL: settings.aiLocalBaseURL,
                    temperature: 0.25
                )
                if !aiMarkdown.isEmpty {
                    let parsedTitle = extractMarkdownTitle(from: aiMarkdown) ?? "Voice Note \(timestampLabel)"
                    let metadataLine = "_Recorded \(timestampLabel) • \(formatDuration(durationSeconds)) • \(settings.aiProvider.shortName)_"
                    let withMeta = insertMetadataAfterTitle(aiMarkdown, metadataLine: metadataLine)
                    return (parsedTitle, withMeta, nil)
                }
            } catch {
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
        let root = normalizedOpenAIRoot(baseURL)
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
        switch provider {
        case .off:
            return userPrompt
        case .appleIntelligence:
            return try await runAppleIntelligence(systemPrompt: systemPrompt, userPrompt: userPrompt)
        case .google:
            return try await runGemini(systemPrompt: systemPrompt, userPrompt: userPrompt, model: model, apiKey: apiKey, temperature: temperature)
        case .openai:
            return try await runOpenAICompatible(
                endpointURL: "https://api.openai.com/v1/chat/completions",
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                model: model,
                apiKey: apiKey,
                requireKey: true,
                provider: .openai,
                temperature: temperature
            )
        case .anthropic:
            return try await runAnthropic(systemPrompt: systemPrompt, userPrompt: userPrompt, model: model, apiKey: apiKey, temperature: temperature)
        case .local:
            let root = normalizedOpenAIRoot(localBaseURL)
            return try await runOpenAICompatible(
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
