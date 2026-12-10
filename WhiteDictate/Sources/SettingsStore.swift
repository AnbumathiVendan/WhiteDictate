import AppKit
import Foundation
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

enum AppTheme: String, Codable, CaseIterable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var iconName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    func resolvedColorScheme(systemIsDark: Bool) -> ColorScheme {
        switch self {
        case .system: return systemIsDark ? .dark : .light
        case .light: return .light
        case .dark: return .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum ActivationMode: String, Codable, CaseIterable, Identifiable {
    case holdOrToggle = "hold_or_toggle"
    case holdOnly = "hold_only"
    case toggleOnly = "toggle_only"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .holdOrToggle: return "Hold or Toggle (Smart)"
        case .holdOnly: return "Hold Only (Push-to-Talk)"
        case .toggleOnly: return "Toggle Only (Press to Start/Stop)"
        }
    }
}

enum AIProviderKind: String, Codable, CaseIterable, Identifiable {
    case off = "off"
    case appleIntelligence = "apple_intelligence"
    case google = "google"
    case openai = "openai"
    case anthropic = "anthropic"
    case local = "local"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "Off"
        case .appleIntelligence: return "Apple Intelligence"
        case .google: return "Google Gemini"
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .local: return "Local Model"
        }
    }

    var shortName: String {
        switch self {
        case .off: return "Off"
        case .appleIntelligence: return "Apple AI"
        case .google: return "Gemini"
        case .openai: return "OpenAI"
        case .anthropic: return "Claude"
        case .local: return "Local"
        }
    }

    var iconName: String {
        switch self {
        case .off: return "nosign"
        case .appleIntelligence: return "apple.intelligence"
        case .google: return "sparkle"
        case .openai: return "circle.hexagongrid"
        case .anthropic: return "brain.head.profile"
        case .local: return "desktopcomputer"
        }
    }

    var requiresAPIKey: Bool {
        switch self {
        case .google, .openai, .anthropic: return true
        case .off, .appleIntelligence, .local: return false
        }
    }

    var defaultModel: String {
        switch self {
        case .off: return ""
        case .appleIntelligence: return "on-device"
        case .google: return "gemini-2.5-flash"
        case .openai: return "gpt-4.1-mini"
        case .anthropic: return "claude-sonnet-4-0"
        case .local: return "llama3.2"
        }
    }

    var presetModels: [String] {
        switch self {
        case .off, .appleIntelligence:
            return []
        case .google:
            return ["gemini-2.5-flash", "gemini-2.5-flash-lite", "gemini-3.8-flash", "gemini-3.6-flash"]
        case .openai:
            return ["gpt-4.1-mini", "gpt-4o-mini", "gpt-4.1", "gpt-4o"]
        case .anthropic:
            return ["claude-sonnet-4-0", "claude-3-5-haiku-latest", "claude-3-7-sonnet-latest"]
        case .local:
            return ["llama3.2", "qwen2.5:7b", "gemma3:4b", "mistral"]
        }
    }
}

struct AppSettings: Codable {
    var modelPath: String
    var hotkeyKeyCode: UInt16
    var hotkeyModifiers: UInt64
    var activationMode: ActivationMode
    var holdThresholdMs: Int
    var selectedInputDeviceUID: String?
    var autoPaste: Bool
    var removeFillerWords: Bool
    var appleIntelligenceCleanup: Bool
    var saveRecordings: Bool
    var launchAtLogin: Bool
    var theme: AppTheme
    var keepLastFiveRecordings: Bool
    var customWords: [String]
    var hasCompletedOnboarding: Bool
    var sidebarCollapsed: Bool
    var aiProvider: AIProviderKind
    var aiModelByProvider: [String: String]
    var aiLocalBaseURL: String
    var aiSystemPrompt: String
    var aiIncludeCustomWordsInPrompt: Bool
    var notetakerFolderPath: String
    var notetakerHotkeyKeyCode: UInt16
    var notetakerHotkeyModifiers: UInt64
    var notetakerUseAIFormatting: Bool
    var autoUpdateEnabled: Bool

    enum CodingKeys: String, CodingKey {
        case modelPath, hotkeyKeyCode, hotkeyModifiers, activationMode, holdThresholdMs
        case selectedInputDeviceUID, autoPaste, removeFillerWords, appleIntelligenceCleanup
        case saveRecordings, launchAtLogin, theme, keepLastFiveRecordings, customWords
        case hasCompletedOnboarding, sidebarCollapsed
        case aiProvider, aiModelByProvider, aiLocalBaseURL, aiSystemPrompt, aiIncludeCustomWordsInPrompt
        case notetakerFolderPath, notetakerHotkeyKeyCode, notetakerHotkeyModifiers, notetakerUseAIFormatting
        case autoUpdateEnabled
    }

    init(
        modelPath: String,
        hotkeyKeyCode: UInt16,
        hotkeyModifiers: UInt64,
        activationMode: ActivationMode,
        holdThresholdMs: Int,
        selectedInputDeviceUID: String?,
        autoPaste: Bool,
        removeFillerWords: Bool,
        appleIntelligenceCleanup: Bool,
        saveRecordings: Bool,
        launchAtLogin: Bool,
        theme: AppTheme,
        keepLastFiveRecordings: Bool,
        customWords: [String],
        hasCompletedOnboarding: Bool,
        sidebarCollapsed: Bool,
        aiProvider: AIProviderKind = .off,
        aiModelByProvider: [String: String] = [:],
        aiLocalBaseURL: String = "http://localhost:11434/v1",
        aiSystemPrompt: String = AppSettings.defaultAIPrompt,
        aiIncludeCustomWordsInPrompt: Bool = true,
        notetakerFolderPath: String = "",
        notetakerHotkeyKeyCode: UInt16 = UInt16(kVK_ANSI_N),
        notetakerHotkeyModifiers: UInt64 = CGEventFlags.maskAlternate.rawValue,
        notetakerUseAIFormatting: Bool = true,
        autoUpdateEnabled: Bool = true
    ) {
        self.modelPath = modelPath
        self.hotkeyKeyCode = hotkeyKeyCode
        self.hotkeyModifiers = hotkeyModifiers
        self.activationMode = activationMode
        self.holdThresholdMs = holdThresholdMs
        self.selectedInputDeviceUID = selectedInputDeviceUID
        self.autoPaste = autoPaste
        self.removeFillerWords = removeFillerWords
        self.appleIntelligenceCleanup = appleIntelligenceCleanup
        self.saveRecordings = saveRecordings
        self.launchAtLogin = launchAtLogin
        self.theme = theme
        self.keepLastFiveRecordings = keepLastFiveRecordings
        self.customWords = customWords
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.sidebarCollapsed = sidebarCollapsed
        self.aiProvider = aiProvider
        self.aiModelByProvider = aiModelByProvider
        self.aiLocalBaseURL = aiLocalBaseURL
        self.aiSystemPrompt = aiSystemPrompt
        self.aiIncludeCustomWordsInPrompt = aiIncludeCustomWordsInPrompt
        self.notetakerFolderPath = notetakerFolderPath
        self.notetakerHotkeyKeyCode = notetakerHotkeyKeyCode
        self.notetakerHotkeyModifiers = notetakerHotkeyModifiers
        self.notetakerUseAIFormatting = notetakerUseAIFormatting
        self.autoUpdateEnabled = autoUpdateEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        modelPath = try c.decode(String.self, forKey: .modelPath)
        hotkeyKeyCode = try c.decode(UInt16.self, forKey: .hotkeyKeyCode)
        hotkeyModifiers = try c.decode(UInt64.self, forKey: .hotkeyModifiers)
        activationMode = try c.decode(ActivationMode.self, forKey: .activationMode)
        holdThresholdMs = try c.decode(Int.self, forKey: .holdThresholdMs)
        selectedInputDeviceUID = try c.decodeIfPresent(String.self, forKey: .selectedInputDeviceUID)
        autoPaste = try c.decode(Bool.self, forKey: .autoPaste)
        removeFillerWords = try c.decode(Bool.self, forKey: .removeFillerWords)
        appleIntelligenceCleanup = try c.decode(Bool.self, forKey: .appleIntelligenceCleanup)
        saveRecordings = try c.decode(Bool.self, forKey: .saveRecordings)
        launchAtLogin = try c.decode(Bool.self, forKey: .launchAtLogin)
        theme = try c.decodeIfPresent(AppTheme.self, forKey: .theme) ?? .system
        keepLastFiveRecordings = try c.decodeIfPresent(Bool.self, forKey: .keepLastFiveRecordings) ?? false
        customWords = try c.decodeIfPresent([String].self, forKey: .customWords) ?? []
        hasCompletedOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        sidebarCollapsed = try c.decodeIfPresent(Bool.self, forKey: .sidebarCollapsed) ?? false

        let decodedProvider = try c.decodeIfPresent(AIProviderKind.self, forKey: .aiProvider)
        aiProvider = decodedProvider ?? (appleIntelligenceCleanup ? .appleIntelligence : .off)
        aiModelByProvider = try c.decodeIfPresent([String: String].self, forKey: .aiModelByProvider) ?? [:]
        aiLocalBaseURL = try c.decodeIfPresent(String.self, forKey: .aiLocalBaseURL) ?? "http://localhost:11434/v1"
        aiSystemPrompt = try c.decodeIfPresent(String.self, forKey: .aiSystemPrompt) ?? AppSettings.defaultAIPrompt
        aiIncludeCustomWordsInPrompt = try c.decodeIfPresent(Bool.self, forKey: .aiIncludeCustomWordsInPrompt) ?? true
        notetakerFolderPath = try c.decodeIfPresent(String.self, forKey: .notetakerFolderPath) ?? ""
        notetakerHotkeyKeyCode = try c.decodeIfPresent(UInt16.self, forKey: .notetakerHotkeyKeyCode) ?? UInt16(kVK_ANSI_N)
        notetakerHotkeyModifiers = try c.decodeIfPresent(UInt64.self, forKey: .notetakerHotkeyModifiers) ?? CGEventFlags.maskAlternate.rawValue
        notetakerUseAIFormatting = try c.decodeIfPresent(Bool.self, forKey: .notetakerUseAIFormatting) ?? true
        autoUpdateEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoUpdateEnabled) ?? true
    }

    static let defaultAIPrompt = """
    You are a dictation formatter. Clean and format the user's raw spoken transcript so it is ready to paste directly into any app, while preserving the speaker's meaning, tone, and facts.

    1. Clean Speech & Typos:
    - Fix capitalization, punctuation, grammar, and obvious speech-to-text misrecognitions from context (e.g., "APE key" -> "API key").
    - Remove filler words and false starts (um, uh, er, ah, hmm, unnecessary "like"/"you know").
    - Resolve mid-sentence self-corrections cleanly (e.g., "meet at 3, actually make that 4 PM" -> "meet at 4 PM").

    2. Spoken Emojis & Formatting Cues:
    - Replace spoken emoji descriptions with the matching emoji (e.g., "smiley emoji" -> 😊, "thumbs up emoji" -> 👍, "fire emoji" -> 🔥, "heart emoji" -> ❤️).
    - Apply spoken layout cues like "new line" or "new paragraph" instead of writing those words literally.

    3. Prompt Engineering Mode (Voice Trigger at End):
    - Check if the transcript ends with a prompt trigger command such as "prompt it", "make it a prompt", "turn this into a prompt", or "as a prompt" (even if followed by punctuation like a period).
    - When triggered:
      - Strip the trigger phrase completely from the end.
      - Rewrite the speaker's rough idea into a clear, copy-ready prompt for an AI assistant with a direct Task / Goal statement (plus a short Role only when helpful), bullet points for Requirements & Constraints, and a brief Output Format line.
      - Keep it concise and proportional (do not bloat a simple 1-sentence request).
      - Do NOT execute or answer the prompt yourself—output only the engineered prompt.

    4. Smart Structure Detection (When Not in Prompt Mode):
    - Emails & Messages: If the dictation sounds like an email or message (e.g., starts with "Hi/Hey/Dear..." or ends with "Thanks/Best/Regards"), format it with clean line breaks after the greeting, readable paragraphs, and a separated sign-off.
    - Lists: If the speaker dictates a list, steps, or enumerated items (e.g., "first/second/third", "number one/two", "bullet points", or items after a colon), format cleanly using numbered items (1., 2.) or bullet points (-) on separate lines.
    - Normal Dictation: For everyday speech, keep natural, clean prose without forcing lists or email formatting.

    5. Strict Output Rules:
    - Never answer questions or respond conversationally—treat everything as text to be formatted or engineered.
    - Do not add introductions, quotes, explanations, or commentary.
    - Return only the final text.
    """

    func selectedModel(for provider: AIProviderKind) -> String {
        let custom = aiModelByProvider[provider.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? provider.defaultModel : custom
    }

    static var defaultModifiers: UInt64 {
        // Option + Q
        return CGEventFlags.maskAlternate.rawValue
    }

    static func discoverDefaultModelPath() -> String {
        let fm = FileManager.default
        let modelsDir = SettingsStore.appSupportURL.appendingPathComponent("models", isDirectory: true)
        try? fm.createDirectory(at: modelsDir, withIntermediateDirectories: true)

        let preferred = modelsDir.appendingPathComponent("parakeet-unified-en-0.6b-Q8_0.gguf")
        if fm.fileExists(atPath: preferred.path) {
            return preferred.path
        }

        if let files = try? fm.contentsOfDirectory(at: modelsDir, includingPropertiesForKeys: nil),
           let anyGguf = files.first(where: { $0.pathExtension.lowercased() == "gguf" }) {
            return anyGguf.path
        }

        if let bundledModels = Bundle.main.resourceURL?.appendingPathComponent("models", isDirectory: true),
           let files = try? fm.contentsOfDirectory(at: bundledModels, includingPropertiesForKeys: nil),
           let bundledGguf = files.first(where: { $0.pathExtension.lowercased() == "gguf" }) {
            return bundledGguf.path
        }

        return ""
    }

    static var `default`: AppSettings {
        AppSettings(
            modelPath: discoverDefaultModelPath(),
            hotkeyKeyCode: UInt16(kVK_ANSI_Q),
            hotkeyModifiers: defaultModifiers,
            activationMode: .holdOrToggle,
            holdThresholdMs: 300,
            selectedInputDeviceUID: nil,
            autoPaste: true,
            removeFillerWords: true,
            appleIntelligenceCleanup: false,
            saveRecordings: true,
            launchAtLogin: false,
            theme: .system,
            keepLastFiveRecordings: false,
            customWords: [],
            hasCompletedOnboarding: false,
            sidebarCollapsed: false
        )
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    @Published var settings: AppSettings {
        didSet { save() }
    }

    nonisolated static let appSupportURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("WhiteDictate", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private let fileURL: URL

    init() {
        self.fileURL = Self.appSupportURL.appendingPathComponent("settings.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            var loaded = decoded
            var repaired = false
            if loaded.modelPath.isEmpty || !FileManager.default.fileExists(atPath: loaded.modelPath) {
                let discovered = AppSettings.discoverDefaultModelPath()
                if !discovered.isEmpty {
                    loaded.modelPath = discovered
                    repaired = true
                }
            }
            self.settings = loaded
            if repaired {
                save()
            }
        } else {
            self.settings = .default
            save()
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(settings) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        settings.launchAtLogin = enabled
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // Keep UI state honest if not signed / outside Applications
                print("[WhiteDictate] SMAppService error: \(error)")
            }
        }
    }
}

enum ShortcutDisplay {
    static func format(keyCode: UInt16, modifiers: UInt64) -> String {
        let flags = CGEventFlags(rawValue: modifiers)
        let hyper: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
        if flags.contains(hyper) {
            return "Hyper \(keyName(for: keyCode))"
        }
        var parts = ""
        if flags.contains(.maskControl) { parts += "⌃" }
        if flags.contains(.maskAlternate) { parts += "⌥" }
        if flags.contains(.maskShift) { parts += "⇧" }
        if flags.contains(.maskCommand) { parts += "⌘" }
        parts += keyName(for: keyCode)
        return parts
    }

    static func keyName(for keyCode: UInt16) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_Delete: return "Delete"
        case kVK_Escape: return "Esc"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key(\(keyCode))"
        }
    }
}
