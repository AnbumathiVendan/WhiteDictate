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
        case .holdOrToggle: return "Smart Toggle (Hold or Tap)"
        case .holdOnly: return "Hold to Record"
        case .toggleOnly: return "Tap to Toggle"
        }
    }

    var shortName: String {
        switch self {
        case .holdOrToggle: return "Smart Toggle"
        case .holdOnly: return "Hold to Record"
        case .toggleOnly: return "Tap to Toggle"
        }
    }

    var explanation: String {
        switch self {
        case .holdOrToggle:
            return "Hold the hotkey to record and release to stop, or tap once to start and tap again to finish."
        case .holdOnly:
            return "Press and hold the hotkey while speaking. Recording stops as soon as you release the key."
        case .toggleOnly:
            return "Tap once to start recording, then tap the same hotkey again when finished."
        }
    }
}

enum ModelKeepAlivePolicy: String, Codable, CaseIterable, Identifiable {
    case immediately = "immediately"
    case oneMinute = "1_min"
    case fiveMinutes = "5_min"
    case tenMinutes = "10_min"
    case never = "never"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .immediately: return "Unload Immediately"
        case .oneMinute: return "Keep for 1 Minute"
        case .fiveMinutes: return "Keep for 5 Minutes"
        case .tenMinutes: return "Keep for 10 Minutes"
        case .never: return "Keep Always Loaded"
        }
    }

    var shortName: String {
        switch self {
        case .immediately: return "Immediately"
        case .oneMinute: return "1 minute"
        case .fiveMinutes: return "5 minutes"
        case .tenMinutes: return "10 minutes"
        case .never: return "Never"
        }
    }

    var timeoutSeconds: TimeInterval? {
        switch self {
        case .immediately: return 0
        case .oneMinute: return 60
        case .fiveMinutes: return 300
        case .tenMinutes: return 600
        case .never: return nil
        }
    }

    var explanation: String {
        switch self {
        case .immediately:
            return "Frees memory right after each dictation. Best for low RAM (~0 MB idle)."
        case .oneMinute:
            return "Recommended: instant repeat dictations, then auto-unloads after 1 minute idle."
        case .fiveMinutes:
            return "Keeps the model warm for 5 minutes between dictations before unloading."
        case .tenMinutes:
            return "Keeps the model warm for 10 minutes between dictations before unloading."
        case .never:
            return "Keeps the model loaded permanently in memory for instant startup anytime."
        }
    }
}

enum DictationDeliveryMode: String, Codable, CaseIterable, Identifiable {
    case pasteOnlyPreserveClipboard
    case copyOnly
    case pasteAndCopy

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pasteOnlyPreserveClipboard: return "Paste Only (Keep Clipboard)"
        case .copyOnly: return "Copy to Clipboard Only"
        case .pasteAndCopy: return "Paste & Copy to Clipboard"
        }
    }

    var explanation: String {
        switch self {
        case .pasteOnlyPreserveClipboard:
            return "Recommended: pastes directly into the active text field and restores your previous clipboard."
        case .copyOnly:
            return "Never auto-pastes; places the transcript on your clipboard to paste manually."
        case .pasteAndCopy:
            return "Pastes into the active text field and also leaves the transcript on your clipboard."
        }
    }
}

enum ShortcutCaptureTarget: String, CaseIterable, Identifiable {
    case dictation
    case aiDictation
    case notetaker
    case pasteLastTranscript
    case transformClean
    case transformPrompt
    case transformCustom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .dictation: return "Normal Dictation"
        case .aiDictation: return "AI Dictation"
        case .notetaker: return "Notetaker"
        case .pasteLastTranscript: return "Paste Last Transcript"
        case .transformClean: return "Clean & Grammar (⌥1)"
        case .transformPrompt: return "Prompt Format (⌥2)"
        case .transformCustom: return "Custom Style (⌥3)"
        }
    }
}

struct CustomStylePreset: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var prompt: String

    init(id: UUID = UUID(), name: String, prompt: String) {
        self.id = id
        self.name = name
        self.prompt = prompt
    }

    static let starterStyles: [CustomStylePreset] = [
        CustomStylePreset(
            id: UUID(uuidString: "A1000001-0000-4000-8000-000000000001")!,
            name: "Formal Email",
            prompt: "Rewrite the selected text as a clear, polite, professional email with proper greeting line breaks, concise paragraphs, and a clean sign-off. Preserve all names, dates, and facts. Return only the email."
        ),
        CustomStylePreset(
            id: UUID(uuidString: "A1000001-0000-4000-8000-000000000002")!,
            name: "Concise Summary",
            prompt: "Summarize the selected text into crisp, high-signal bullet points highlighting the key points and action items without adding commentary. Return only the summary."
        ),
        CustomStylePreset(
            id: UUID(uuidString: "A1000001-0000-4000-8000-000000000003")!,
            name: "Friendly Reply",
            prompt: "Rewrite the selected text into a warm, approachable, concise message ready to send in Slack, iMessage, or email while keeping the original intent intact. Return only the message."
        )
    ]
}

enum OverlayPopupStyle: String, Codable, CaseIterable, Identifiable {
    case classicCard = "classic_card"
    case compactPill = "compact_pill"
    case siriSphere = "siri_sphere"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .classicCard: return "Classic Card"
        case .compactPill: return "Compact Pill"
        case .siriSphere: return "Siri Sphere"
        }
    }

    var shortName: String {
        switch self {
        case .classicCard: return "Card"
        case .compactPill: return "Pill"
        case .siriSphere: return "Sphere"
        }
    }

    var explanation: String {
        switch self {
        case .classicCard:
            return "Full glass card with mode label, elapsed timer, waveform, and live transcript drawer."
        case .compactPill:
            return "Sleek minimal capsule pill with compact waveform and live transcript drawer."
        case .siriSphere:
            return "Minimal floating circular orb with speech-reactive pulse and live transcript drawer."
        }
    }
}

struct DictationLanguageOption: Identifiable, Hashable {
    let code: String
    let name: String
    var id: String { code }

    static let presets: [DictationLanguageOption] = [
        DictationLanguageOption(code: "auto", name: "Auto-Detect"),
        DictationLanguageOption(code: "en", name: "English"),
        DictationLanguageOption(code: "es", name: "Spanish"),
        DictationLanguageOption(code: "fr", name: "French"),
        DictationLanguageOption(code: "de", name: "German"),
        DictationLanguageOption(code: "hi", name: "Hindi"),
        DictationLanguageOption(code: "ta", name: "Tamil"),
        DictationLanguageOption(code: "zh", name: "Chinese"),
        DictationLanguageOption(code: "ja", name: "Japanese"),
        DictationLanguageOption(code: "ko", name: "Korean"),
        DictationLanguageOption(code: "pt", name: "Portuguese"),
        DictationLanguageOption(code: "it", name: "Italian"),
        DictationLanguageOption(code: "ar", name: "Arabic"),
    ]

    static let translationTargets: [DictationLanguageOption] = [
        DictationLanguageOption(code: "same", name: "Off (Same as Spoken)"),
        DictationLanguageOption(code: "en", name: "English"),
        DictationLanguageOption(code: "es", name: "Spanish"),
        DictationLanguageOption(code: "fr", name: "French"),
        DictationLanguageOption(code: "de", name: "German"),
        DictationLanguageOption(code: "hi", name: "Hindi"),
        DictationLanguageOption(code: "ta", name: "Tamil"),
        DictationLanguageOption(code: "zh", name: "Chinese"),
        DictationLanguageOption(code: "ja", name: "Japanese"),
        DictationLanguageOption(code: "ko", name: "Korean"),
        DictationLanguageOption(code: "pt", name: "Portuguese"),
        DictationLanguageOption(code: "it", name: "Italian"),
        DictationLanguageOption(code: "ar", name: "Arabic"),
    ]
}

enum SmartAppAction: String, Codable, CaseIterable, Identifiable {
    case normalDictation = "normal_dictation"
    case aiDictation = "ai_dictation"
    case customStyle = "custom_style"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .normalDictation: return "Normal Dictation (No AI)"
        case .aiDictation: return "AI Dictation"
        case .customStyle: return "Apply Custom Style"
        }
    }
}

struct SmartAppProfile: Codable, Identifiable, Hashable {
    var id: UUID
    var appName: String
    var bundleIdentifier: String
    var isEnabled: Bool
    var action: SmartAppAction
    var customStyleID: UUID?

    init(
        id: UUID = UUID(),
        appName: String,
        bundleIdentifier: String,
        isEnabled: Bool = true,
        action: SmartAppAction,
        customStyleID: UUID? = nil
    ) {
        self.id = id
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.isEnabled = isEnabled
        self.action = action
        self.customStyleID = customStyleID
    }

    static let starterProfiles: [SmartAppProfile] = [
        SmartAppProfile(
            id: UUID(uuidString: "B2000001-0000-4000-8000-000000000001")!,
            appName: "Apple Mail / Outlook / Spark",
            bundleIdentifier: "com.apple.mail",
            isEnabled: true,
            action: .customStyle,
            customStyleID: UUID(uuidString: "A1000001-0000-4000-8000-000000000001")
        ),
        SmartAppProfile(
            id: UUID(uuidString: "B2000001-0000-4000-8000-000000000002")!,
            appName: "Slack / Messages / WhatsApp",
            bundleIdentifier: "com.tinyspeck.slackmacgap",
            isEnabled: true,
            action: .customStyle,
            customStyleID: UUID(uuidString: "A1000001-0000-4000-8000-000000000003")
        ),
        SmartAppProfile(
            id: UUID(uuidString: "B2000001-0000-4000-8000-000000000003")!,
            appName: "Terminal / VS Code / Xcode",
            bundleIdentifier: "com.apple.Terminal",
            isEnabled: true,
            action: .normalDictation
        ),
        SmartAppProfile(
            id: UUID(uuidString: "B2000001-0000-4000-8000-000000000004")!,
            appName: "Obsidian / Apple Notes / Notion",
            bundleIdentifier: "md.obsidian",
            isEnabled: true,
            action: .aiDictation
        )
    ]

    func matches(bundleID: String?, appName: String?) -> Bool {
        let bid = (bundleID ?? "").lowercased()
        let name = (appName ?? "").lowercased()
        let targetBid = bundleIdentifier.lowercased()
        if !bid.isEmpty && bid == targetBid {
            return true
        }
        // Built-in group fallbacks for starter bundles
        switch targetBid {
        case "com.apple.mail":
            return bid.contains("mail") || bid.contains("spark") || bid.contains("outlook") || name.contains("mail")
        case "com.tinyspeck.slackmacgap":
            return bid.contains("slack") || bid.contains("mobilesms") || bid.contains("whatsapp") || bid.contains("discord") || name.contains("messages")
        case "com.apple.terminal":
            return bid.contains("terminal") || bid.contains("iterm") || bid.contains("ghostty") || bid.contains("vscode") || bid.contains("cursor") || bid.contains("xcode")
        case "md.obsidian":
            return bid.contains("obsidian") || bid.contains("apple.notes") || bid.contains("notion")
        default:
            return !name.isEmpty && name == self.appName.lowercased()
        }
    }
}

struct WhiteDictateBackupPayload: Codable {
    let version: Int
    let exportedAt: Date
    let customWords: [String]
    let voiceSnippets: [VoiceSnippet]
    let customStyles: [CustomStylePreset]
    let activeCustomStyleID: UUID?
    let enableSmartAppProfiles: Bool
    let smartAppProfiles: [SmartAppProfile]
    let aiSystemPrompt: String
    let theme: AppTheme
    let accentColorHex: String
    let overlayPopupStyle: OverlayPopupStyle
    let dictationLanguageCode: String
    let translationTargetLanguageCode: String
    let deliveryMode: DictationDeliveryMode
    let activationMode: ActivationMode
    let modelKeepAlivePolicy: ModelKeepAlivePolicy
    let removeFillerWords: Bool
    let autoPauseMediaWhileDictating: Bool
    let playRecordingSounds: Bool
    let meetingIncludeTimestamps: Bool
    let meetingEnableDiarization: Bool
    let meetingAutoDetectCalls: Bool
    let meetingAutoStartWithoutPrompt: Bool
    let watchFolderEnabled: Bool
    let watchFolderPath: String
    let fileIncludeTimestamps: Bool

    // v2+ Extended Backup Fields (all optional for backwards-compatibility with v1 backups; never exports API keys)
    var hotkeyKeyCode: UInt16?
    var hotkeyModifiers: UInt64?
    var aiHotkeyKeyCode: UInt16?
    var aiHotkeyModifiers: UInt64?
    var holdThresholdMs: Int?
    var notetakerHotkeyKeyCode: UInt16?
    var notetakerHotkeyModifiers: UInt64?
    var notetakerActivationMode: ActivationMode?
    var notetakerHoldThresholdMs: Int?
    var pasteLastHotkeyKeyCode: UInt16?
    var pasteLastHotkeyModifiers: UInt64?
    var transformCleanHotkeyKeyCode: UInt16?
    var transformCleanHotkeyModifiers: UInt64?
    var transformPromptHotkeyKeyCode: UInt16?
    var transformPromptHotkeyModifiers: UInt64?
    var transformCustomHotkeyKeyCode: UInt16?
    var transformCustomHotkeyModifiers: UInt64?
    var aiProvider: AIProviderKind?
    var aiModelByProvider: [String: String]?
    var aiLocalBaseURL: String?
    var aiIncludeCustomWordsInPrompt: Bool?
    var appAwareAIFormatting: Bool?
    var appleIntelligenceCleanup: Bool?
    var aiUseParagraphContext: Bool?
    var autoSuggestCustomWordsOnEdit: Bool?
    var autoFailoverAIWithoutAsking: Bool?
    var notetakerFolderPath: String?
    var notetakerUseAIFormatting: Bool?
    var saveRecordings: Bool?
    var autoUpdateEnabled: Bool?
    var meetingAutoDetectBlacklist: [String]?
    var meetingHideFromScreenShare: Bool?
    var folders: [TranscriptFolder]?
}

struct AccentColorPreset: Identifiable, Hashable {
    let name: String
    let hex: String
    var id: String { hex }

    static let presets: [AccentColorPreset] = [
        AccentColorPreset(name: "White / Mono", hex: "MONOCHROME"),
        AccentColorPreset(name: "Blue", hex: "#388FFF"),
        AccentColorPreset(name: "Cyan", hex: "#14D9F0"),
        AccentColorPreset(name: "Red", hex: "#EF4444"),
        AccentColorPreset(name: "Yellow", hex: "#F5B81D"),
        AccentColorPreset(name: "Green", hex: "#22C55E"),
        AccentColorPreset(name: "Purple", hex: "#A855F7"),
        AccentColorPreset(name: "Orange", hex: "#F97316"),
    ]
}

enum AIProviderKind: String, Codable, CaseIterable, Identifiable {
    case off = "off"
    case appleIntelligence = "apple_intelligence"
    case google = "google"
    case openai = "openai"
    case anthropic = "anthropic"
    case groq = "groq"
    case openRouter = "openrouter"
    case mistral = "mistral"
    case deepSeek = "deepseek"
    case local = "local"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "Off"
        case .appleIntelligence: return "Apple Intelligence"
        case .google: return "Google Gemini"
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .groq: return "Groq"
        case .openRouter: return "OpenRouter"
        case .mistral: return "Mistral AI"
        case .deepSeek: return "DeepSeek"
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
        case .groq: return "Groq"
        case .openRouter: return "OpenRouter"
        case .mistral: return "Mistral"
        case .deepSeek: return "DeepSeek"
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
        case .groq: return "bolt.fill"
        case .openRouter: return "arrow.triangle.branch"
        case .mistral: return "wind"
        case .deepSeek: return "magnifyingglass.circle"
        case .local: return "desktopcomputer"
        }
    }

    var requiresAPIKey: Bool {
        switch self {
        case .google, .openai, .anthropic, .groq, .openRouter, .mistral, .deepSeek:
            return true
        case .off, .appleIntelligence, .local:
            return false
        }
    }

    var openAICompatibleBaseURL: String? {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .groq: return "https://api.groq.com/openai/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .mistral: return "https://api.mistral.ai/v1"
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .off, .appleIntelligence, .google, .anthropic, .local:
            return nil
        }
    }

    var defaultModel: String {
        switch self {
        case .off: return ""
        case .appleIntelligence: return "on-device"
        case .google: return "gemini-flash-lite-latest"
        case .openai: return "gpt-4.1-mini"
        case .anthropic: return "claude-sonnet-4-0"
        case .groq: return "llama-3.3-70b-versatile"
        case .openRouter: return "google/gemini-2.5-flash"
        case .mistral: return "mistral-small-latest"
        case .deepSeek: return "deepseek-chat"
        case .local: return "llama3.2"
        }
    }

    var presetModels: [String] {
        switch self {
        case .off, .appleIntelligence:
            return []
        case .google:
            return [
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
        case .openai:
            return ["gpt-4.1-mini", "gpt-4o-mini", "gpt-4.1", "gpt-4o"]
        case .anthropic:
            return ["claude-sonnet-4-0", "claude-3-5-haiku-latest", "claude-3-7-sonnet-latest"]
        case .groq:
            return ["llama-3.3-70b-versatile", "llama-3.1-8b-instant", "meta-llama/llama-4-scout-17b-16e-instruct"]
        case .openRouter:
            return ["google/gemini-2.5-flash", "openai/gpt-4.1-mini", "anthropic/claude-sonnet-4", "meta-llama/llama-3.3-70b-instruct"]
        case .mistral:
            return ["mistral-small-latest", "mistral-medium-latest", "mistral-large-latest", "open-mistral-nemo"]
        case .deepSeek:
            return ["deepseek-chat", "deepseek-reasoner"]
        case .local:
            return ["llama3.2", "qwen2.5:7b", "gemma3:4b", "mistral"]
        }
    }
}

struct VoiceSnippet: Codable, Identifiable, Hashable {
    var id: UUID
    var trigger: String
    var expansion: String
    var isEnabled: Bool

    init(id: UUID = UUID(), trigger: String, expansion: String, isEnabled: Bool = true) {
        self.id = id
        self.trigger = trigger
        self.expansion = expansion
        self.isEnabled = isEnabled
    }
}

struct AppSettings: Codable {
    var modelPath: String
    var hotkeyKeyCode: UInt16
    var hotkeyModifiers: UInt64
    var aiHotkeyKeyCode: UInt16
    var aiHotkeyModifiers: UInt64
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
    var notetakerActivationMode: ActivationMode
    var notetakerHoldThresholdMs: Int
    var notetakerUseAIFormatting: Bool
    var autoUpdateEnabled: Bool
    var voiceSnippets: [VoiceSnippet]
    var appAwareAIFormatting: Bool
    var autoPauseMediaWhileDictating: Bool
    var transformCleanHotkeyKeyCode: UInt16
    var transformCleanHotkeyModifiers: UInt64
    var transformPromptHotkeyKeyCode: UInt16
    var transformPromptHotkeyModifiers: UInt64
    var transformCustomHotkeyKeyCode: UInt16
    var transformCustomHotkeyModifiers: UInt64
    var customStyles: [CustomStylePreset]
    var activeCustomStyleID: UUID?
    var modelKeepAlivePolicy: ModelKeepAlivePolicy
    var playRecordingSounds: Bool
    var aiUseParagraphContext: Bool
    var autoSuggestCustomWordsOnEdit: Bool
    var deliveryMode: DictationDeliveryMode
    var pasteLastHotkeyKeyCode: UInt16
    var pasteLastHotkeyModifiers: UInt64
    var overlayPopupStyle: OverlayPopupStyle
    var accentColorHex: String
    var dictationLanguageCode: String
    var autoFailoverAIWithoutAsking: Bool
    var hasAcceptedPrivacyPolicy: Bool
    var privacyAcceptedAt: Date?
    var translationTargetLanguageCode: String
    var enableSmartAppProfiles: Bool
    var smartAppProfiles: [SmartAppProfile]
    var meetingCaptureSystemAudio: Bool
    var meetingAutoDetectCalls: Bool
    var meetingAutoStartWithoutPrompt: Bool
    var meetingIncludeTimestamps: Bool
    var meetingEnableDiarization: Bool
    var watchFolderEnabled: Bool
    var watchFolderPath: String
    var fileIncludeTimestamps: Bool
    var meetingAutoDetectBlacklist: [String]
    var meetingHideFromScreenShare: Bool
    var skippedSystemAudioPrompt: Bool

    enum CodingKeys: String, CodingKey {
        case modelPath, hotkeyKeyCode, hotkeyModifiers, aiHotkeyKeyCode, aiHotkeyModifiers
        case activationMode, holdThresholdMs
        case selectedInputDeviceUID, autoPaste, removeFillerWords, appleIntelligenceCleanup
        case saveRecordings, launchAtLogin, theme, keepLastFiveRecordings, customWords
        case hasCompletedOnboarding, sidebarCollapsed
        case aiProvider, aiModelByProvider, aiLocalBaseURL, aiSystemPrompt, aiIncludeCustomWordsInPrompt
        case notetakerFolderPath, notetakerHotkeyKeyCode, notetakerHotkeyModifiers
        case notetakerActivationMode, notetakerHoldThresholdMs, notetakerUseAIFormatting
        case autoUpdateEnabled, voiceSnippets, appAwareAIFormatting, autoPauseMediaWhileDictating
        case transformCleanHotkeyKeyCode, transformCleanHotkeyModifiers
        case transformPromptHotkeyKeyCode, transformPromptHotkeyModifiers
        case transformCustomHotkeyKeyCode, transformCustomHotkeyModifiers
        case customStyles, activeCustomStyleID, modelKeepAlivePolicy, playRecordingSounds
        case aiUseParagraphContext, autoSuggestCustomWordsOnEdit
        case deliveryMode, pasteLastHotkeyKeyCode, pasteLastHotkeyModifiers
        case overlayPopupStyle, accentColorHex, dictationLanguageCode, autoFailoverAIWithoutAsking
        case hasAcceptedPrivacyPolicy, privacyAcceptedAt
        case translationTargetLanguageCode, enableSmartAppProfiles, smartAppProfiles
        case meetingCaptureSystemAudio, meetingAutoDetectCalls, meetingAutoStartWithoutPrompt
        case meetingIncludeTimestamps, meetingEnableDiarization
        case watchFolderEnabled, watchFolderPath, fileIncludeTimestamps
        case meetingAutoDetectBlacklist, meetingHideFromScreenShare
        case skippedSystemAudioPrompt
    }

    init(
        modelPath: String,
        hotkeyKeyCode: UInt16,
        hotkeyModifiers: UInt64,
        aiHotkeyKeyCode: UInt16 = UInt16(kVK_ANSI_Q),
        aiHotkeyModifiers: UInt64 = AppSettings.defaultAIModifiers,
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
        notetakerActivationMode: ActivationMode = .holdOrToggle,
        notetakerHoldThresholdMs: Int = 300,
        notetakerUseAIFormatting: Bool = true,
        autoUpdateEnabled: Bool = true,
        voiceSnippets: [VoiceSnippet] = [],
        appAwareAIFormatting: Bool = true,
        autoPauseMediaWhileDictating: Bool = true,
        transformCleanHotkeyKeyCode: UInt16 = UInt16(kVK_ANSI_1),
        transformCleanHotkeyModifiers: UInt64 = CGEventFlags.maskAlternate.rawValue,
        transformPromptHotkeyKeyCode: UInt16 = UInt16(kVK_ANSI_2),
        transformPromptHotkeyModifiers: UInt64 = CGEventFlags.maskAlternate.rawValue,
        transformCustomHotkeyKeyCode: UInt16 = UInt16(kVK_ANSI_3),
        transformCustomHotkeyModifiers: UInt64 = CGEventFlags.maskAlternate.rawValue,
        customStyles: [CustomStylePreset] = CustomStylePreset.starterStyles,
        activeCustomStyleID: UUID? = CustomStylePreset.starterStyles.first?.id,
        modelKeepAlivePolicy: ModelKeepAlivePolicy = .oneMinute,
        playRecordingSounds: Bool = true,
        aiUseParagraphContext: Bool = true,
        autoSuggestCustomWordsOnEdit: Bool = true,
        deliveryMode: DictationDeliveryMode = .pasteOnlyPreserveClipboard,
        pasteLastHotkeyKeyCode: UInt16 = UInt16(kVK_ANSI_V),
        pasteLastHotkeyModifiers: UInt64 = CGEventFlags([.maskShift, .maskAlternate]).rawValue,
        overlayPopupStyle: OverlayPopupStyle = .classicCard,
        accentColorHex: String = "#388FFF",
        dictationLanguageCode: String = "auto",
        autoFailoverAIWithoutAsking: Bool = false,
        hasAcceptedPrivacyPolicy: Bool = false,
        privacyAcceptedAt: Date? = nil,
        translationTargetLanguageCode: String = "same",
        enableSmartAppProfiles: Bool = false,
        smartAppProfiles: [SmartAppProfile] = SmartAppProfile.starterProfiles,
        meetingCaptureSystemAudio: Bool = true,
        meetingAutoDetectCalls: Bool = true,
        meetingAutoStartWithoutPrompt: Bool = false,
        meetingIncludeTimestamps: Bool = true,
        meetingEnableDiarization: Bool = true,
        watchFolderEnabled: Bool = false,
        watchFolderPath: String = "",
        fileIncludeTimestamps: Bool = true,
        meetingAutoDetectBlacklist: [String] = [],
        meetingHideFromScreenShare: Bool = false,
        skippedSystemAudioPrompt: Bool = false
    ) {
        self.modelPath = modelPath
        self.hotkeyKeyCode = hotkeyKeyCode
        self.hotkeyModifiers = hotkeyModifiers
        self.aiHotkeyKeyCode = aiHotkeyKeyCode
        self.aiHotkeyModifiers = aiHotkeyModifiers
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
        self.notetakerActivationMode = notetakerActivationMode
        self.notetakerHoldThresholdMs = notetakerHoldThresholdMs
        self.notetakerUseAIFormatting = notetakerUseAIFormatting
        self.autoUpdateEnabled = autoUpdateEnabled
        self.voiceSnippets = voiceSnippets
        self.appAwareAIFormatting = appAwareAIFormatting
        self.autoPauseMediaWhileDictating = autoPauseMediaWhileDictating
        self.transformCleanHotkeyKeyCode = transformCleanHotkeyKeyCode
        self.transformCleanHotkeyModifiers = transformCleanHotkeyModifiers
        self.transformPromptHotkeyKeyCode = transformPromptHotkeyKeyCode
        self.transformPromptHotkeyModifiers = transformPromptHotkeyModifiers
        self.transformCustomHotkeyKeyCode = transformCustomHotkeyKeyCode
        self.transformCustomHotkeyModifiers = transformCustomHotkeyModifiers
        self.customStyles = customStyles
        self.activeCustomStyleID = activeCustomStyleID
        self.modelKeepAlivePolicy = modelKeepAlivePolicy
        self.playRecordingSounds = playRecordingSounds
        self.aiUseParagraphContext = aiUseParagraphContext
        self.autoSuggestCustomWordsOnEdit = autoSuggestCustomWordsOnEdit
        self.deliveryMode = deliveryMode
        self.pasteLastHotkeyKeyCode = pasteLastHotkeyKeyCode
        self.pasteLastHotkeyModifiers = pasteLastHotkeyModifiers
        self.overlayPopupStyle = overlayPopupStyle
        self.accentColorHex = accentColorHex
        self.dictationLanguageCode = dictationLanguageCode
        self.autoFailoverAIWithoutAsking = autoFailoverAIWithoutAsking
        self.hasAcceptedPrivacyPolicy = hasAcceptedPrivacyPolicy
        self.privacyAcceptedAt = privacyAcceptedAt
        self.translationTargetLanguageCode = translationTargetLanguageCode
        self.enableSmartAppProfiles = enableSmartAppProfiles
        self.smartAppProfiles = smartAppProfiles
        self.meetingCaptureSystemAudio = meetingCaptureSystemAudio
        self.meetingAutoDetectCalls = meetingAutoDetectCalls
        self.meetingAutoStartWithoutPrompt = meetingAutoStartWithoutPrompt
        self.meetingIncludeTimestamps = meetingIncludeTimestamps
        self.meetingEnableDiarization = meetingEnableDiarization
        self.watchFolderEnabled = watchFolderEnabled
        self.watchFolderPath = watchFolderPath
        self.fileIncludeTimestamps = fileIncludeTimestamps
        self.meetingAutoDetectBlacklist = meetingAutoDetectBlacklist
        self.meetingHideFromScreenShare = meetingHideFromScreenShare
        self.skippedSystemAudioPrompt = skippedSystemAudioPrompt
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
        var decodedModels = try c.decodeIfPresent([String: String].self, forKey: .aiModelByProvider) ?? [:]
        if let savedGoogle = decodedModels[AIProviderKind.google.rawValue]?.lowercased(),
           savedGoogle.hasPrefix("gemini-1.") || savedGoogle.hasPrefix("gemini-2.") || savedGoogle == "gemini-pro" {
            decodedModels[AIProviderKind.google.rawValue] = AIProviderKind.google.defaultModel
        }
        if let savedGroq = decodedModels[AIProviderKind.groq.rawValue],
           !AIPostProcessor.isRelevantChatModel(savedGroq, provider: .groq) {
            decodedModels[AIProviderKind.groq.rawValue] = AIProviderKind.groq.defaultModel
        }
        aiModelByProvider = decodedModels
        aiLocalBaseURL = try c.decodeIfPresent(String.self, forKey: .aiLocalBaseURL) ?? "http://localhost:11434/v1"
        let decodedPrompt = try c.decodeIfPresent(String.self, forKey: .aiSystemPrompt) ?? AppSettings.defaultAIPrompt
        if decodedPrompt.trimmingCharacters(in: .whitespacesAndNewlines) == AppSettings.previousDefaultAIPrompt.trimmingCharacters(in: .whitespacesAndNewlines) {
            aiSystemPrompt = AppSettings.defaultAIPrompt
        } else {
            aiSystemPrompt = decodedPrompt
        }
        aiIncludeCustomWordsInPrompt = try c.decodeIfPresent(Bool.self, forKey: .aiIncludeCustomWordsInPrompt) ?? true
        notetakerFolderPath = try c.decodeIfPresent(String.self, forKey: .notetakerFolderPath) ?? ""
        notetakerHotkeyKeyCode = try c.decodeIfPresent(UInt16.self, forKey: .notetakerHotkeyKeyCode) ?? UInt16(kVK_ANSI_N)
        notetakerHotkeyModifiers = try c.decodeIfPresent(UInt64.self, forKey: .notetakerHotkeyModifiers) ?? CGEventFlags.maskAlternate.rawValue
        notetakerActivationMode = try c.decodeIfPresent(ActivationMode.self, forKey: .notetakerActivationMode) ?? .holdOrToggle
        notetakerHoldThresholdMs = try c.decodeIfPresent(Int.self, forKey: .notetakerHoldThresholdMs) ?? 300
        notetakerUseAIFormatting = try c.decodeIfPresent(Bool.self, forKey: .notetakerUseAIFormatting) ?? true
        autoUpdateEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoUpdateEnabled) ?? true
        voiceSnippets = try c.decodeIfPresent([VoiceSnippet].self, forKey: .voiceSnippets) ?? []
        appAwareAIFormatting = try c.decodeIfPresent(Bool.self, forKey: .appAwareAIFormatting) ?? true
        autoPauseMediaWhileDictating = try c.decodeIfPresent(Bool.self, forKey: .autoPauseMediaWhileDictating) ?? true
        transformCleanHotkeyKeyCode = try c.decodeIfPresent(UInt16.self, forKey: .transformCleanHotkeyKeyCode) ?? UInt16(kVK_ANSI_1)
        transformCleanHotkeyModifiers = try c.decodeIfPresent(UInt64.self, forKey: .transformCleanHotkeyModifiers) ?? CGEventFlags.maskAlternate.rawValue
        transformPromptHotkeyKeyCode = try c.decodeIfPresent(UInt16.self, forKey: .transformPromptHotkeyKeyCode) ?? UInt16(kVK_ANSI_2)
        transformPromptHotkeyModifiers = try c.decodeIfPresent(UInt64.self, forKey: .transformPromptHotkeyModifiers) ?? CGEventFlags.maskAlternate.rawValue
        transformCustomHotkeyKeyCode = try c.decodeIfPresent(UInt16.self, forKey: .transformCustomHotkeyKeyCode) ?? UInt16(kVK_ANSI_3)
        transformCustomHotkeyModifiers = try c.decodeIfPresent(UInt64.self, forKey: .transformCustomHotkeyModifiers) ?? CGEventFlags.maskAlternate.rawValue
        let decodedStyles = try c.decodeIfPresent([CustomStylePreset].self, forKey: .customStyles)
        customStyles = decodedStyles ?? CustomStylePreset.starterStyles
        let decodedActiveID = try c.decodeIfPresent(UUID.self, forKey: .activeCustomStyleID)
        activeCustomStyleID = decodedActiveID ?? customStyles.first?.id
        modelKeepAlivePolicy = try c.decodeIfPresent(ModelKeepAlivePolicy.self, forKey: .modelKeepAlivePolicy) ?? .oneMinute
        playRecordingSounds = try c.decodeIfPresent(Bool.self, forKey: .playRecordingSounds) ?? true
        aiUseParagraphContext = try c.decodeIfPresent(Bool.self, forKey: .aiUseParagraphContext) ?? true
        autoSuggestCustomWordsOnEdit = try c.decodeIfPresent(Bool.self, forKey: .autoSuggestCustomWordsOnEdit) ?? true
        if let decodedDelivery = try c.decodeIfPresent(DictationDeliveryMode.self, forKey: .deliveryMode) {
            deliveryMode = decodedDelivery
        } else {
            deliveryMode = autoPaste ? .pasteOnlyPreserveClipboard : .copyOnly
        }
        pasteLastHotkeyKeyCode = try c.decodeIfPresent(UInt16.self, forKey: .pasteLastHotkeyKeyCode) ?? UInt16(kVK_ANSI_V)
        pasteLastHotkeyModifiers = try c.decodeIfPresent(UInt64.self, forKey: .pasteLastHotkeyModifiers) ?? CGEventFlags([.maskShift, .maskAlternate]).rawValue
        overlayPopupStyle = try c.decodeIfPresent(OverlayPopupStyle.self, forKey: .overlayPopupStyle) ?? .classicCard
        accentColorHex = try c.decodeIfPresent(String.self, forKey: .accentColorHex) ?? "#388FFF"
        dictationLanguageCode = try c.decodeIfPresent(String.self, forKey: .dictationLanguageCode) ?? "auto"
        autoFailoverAIWithoutAsking = try c.decodeIfPresent(Bool.self, forKey: .autoFailoverAIWithoutAsking) ?? false
        hasAcceptedPrivacyPolicy = try c.decodeIfPresent(Bool.self, forKey: .hasAcceptedPrivacyPolicy) ?? false
        privacyAcceptedAt = try c.decodeIfPresent(Date.self, forKey: .privacyAcceptedAt)
        translationTargetLanguageCode = try c.decodeIfPresent(String.self, forKey: .translationTargetLanguageCode) ?? "same"
        enableSmartAppProfiles = try c.decodeIfPresent(Bool.self, forKey: .enableSmartAppProfiles) ?? false
        smartAppProfiles = try c.decodeIfPresent([SmartAppProfile].self, forKey: .smartAppProfiles) ?? SmartAppProfile.starterProfiles
        meetingCaptureSystemAudio = try c.decodeIfPresent(Bool.self, forKey: .meetingCaptureSystemAudio) ?? true
        meetingAutoDetectCalls = try c.decodeIfPresent(Bool.self, forKey: .meetingAutoDetectCalls) ?? true
        meetingAutoStartWithoutPrompt = try c.decodeIfPresent(Bool.self, forKey: .meetingAutoStartWithoutPrompt) ?? false
        meetingIncludeTimestamps = try c.decodeIfPresent(Bool.self, forKey: .meetingIncludeTimestamps) ?? true
        meetingEnableDiarization = try c.decodeIfPresent(Bool.self, forKey: .meetingEnableDiarization) ?? true
        watchFolderEnabled = try c.decodeIfPresent(Bool.self, forKey: .watchFolderEnabled) ?? false
        watchFolderPath = try c.decodeIfPresent(String.self, forKey: .watchFolderPath) ?? ""
        fileIncludeTimestamps = try c.decodeIfPresent(Bool.self, forKey: .fileIncludeTimestamps) ?? true
        meetingAutoDetectBlacklist = try c.decodeIfPresent([String].self, forKey: .meetingAutoDetectBlacklist) ?? []
        meetingHideFromScreenShare = try c.decodeIfPresent(Bool.self, forKey: .meetingHideFromScreenShare) ?? false
        skippedSystemAudioPrompt = try c.decodeIfPresent(Bool.self, forKey: .skippedSystemAudioPrompt) ?? false

        if let savedAIKey = try c.decodeIfPresent(UInt16.self, forKey: .aiHotkeyKeyCode),
           let savedAIMods = try c.decodeIfPresent(UInt64.self, forKey: .aiHotkeyModifiers) {
            aiHotkeyKeyCode = savedAIKey
            aiHotkeyModifiers = savedAIMods
        } else {
            let mask = AppSettings.relevantModifierMask
            let existingDictKey = hotkeyKeyCode
            let existingDictMods = hotkeyModifiers & mask
            let existingNoteKey = notetakerHotkeyKeyCode
            let existingNoteMods = notetakerHotkeyModifiers & mask
            let candidates: [(UInt16, UInt64)] = [
                (UInt16(kVK_ANSI_Q), AppSettings.defaultAIModifiers),
                (UInt16(kVK_ANSI_Q), CGEventFlags([.maskControl, .maskAlternate]).rawValue),
                (UInt16(kVK_ANSI_D), CGEventFlags([.maskShift, .maskAlternate]).rawValue),
                (UInt16(kVK_ANSI_D), CGEventFlags([.maskControl, .maskAlternate]).rawValue)
            ]
            let chosen = candidates.first { key, mods in
                let norm = mods & mask
                let collidesDict = (existingDictKey == key && existingDictMods == norm)
                let collidesNote = (existingNoteKey == key && existingNoteMods == norm)
                return !collidesDict && !collidesNote
            } ?? (UInt16(kVK_ANSI_Q), AppSettings.defaultAIModifiers)
            aiHotkeyKeyCode = chosen.0
            aiHotkeyModifiers = chosen.1
        }
    }

    private static let previousDefaultAIPrompt = """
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
    - Do not answer any questions.
    - Return only the final text.

    6. Use correct punctuation, e.g., change “anti theft” to “anti-theft”. If it was a question, add a question mark. Basically, fix and add any missing symbols.
    """

    func selectedModel(for provider: AIProviderKind) -> String {
        let custom = aiModelByProvider[provider.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? provider.defaultModel : custom
    }

    static let relevantModifierMask: UInt64 = CGEventFlags([
        .maskControl, .maskAlternate, .maskShift, .maskCommand
    ]).rawValue

    static var defaultModifiers: UInt64 {
        // Option + Q (Normal Dictation)
        return CGEventFlags.maskAlternate.rawValue
    }

    static var defaultAIModifiers: UInt64 {
        // Shift + Option + Q (AI-Enhanced Dictation)
        return CGEventFlags([.maskShift, .maskAlternate]).rawValue
    }

    func matchingAppProfile(bundleID: String?, appName: String?) -> SmartAppProfile? {
        guard enableSmartAppProfiles else { return nil }
        return smartAppProfiles.first(where: { $0.isEnabled && $0.matches(bundleID: bundleID, appName: appName) })
    }

    var activeCustomStyle: CustomStylePreset? {
        if let activeID = activeCustomStyleID,
           let match = customStyles.first(where: { $0.id == activeID }) {
            return match
        }
        return customStyles.first
    }

    static func defaultShortcut(for target: ShortcutCaptureTarget) -> (keyCode: UInt16, modifiers: UInt64) {
        switch target {
        case .dictation:
            return (UInt16(kVK_ANSI_Q), defaultModifiers)
        case .aiDictation:
            return (UInt16(kVK_ANSI_Q), defaultAIModifiers)
        case .notetaker:
            return (UInt16(kVK_ANSI_N), CGEventFlags.maskAlternate.rawValue)
        case .pasteLastTranscript:
            return (UInt16(kVK_ANSI_V), CGEventFlags([.maskShift, .maskAlternate]).rawValue)
        case .transformClean:
            return (UInt16(kVK_ANSI_1), CGEventFlags.maskAlternate.rawValue)
        case .transformPrompt:
            return (UInt16(kVK_ANSI_2), CGEventFlags.maskAlternate.rawValue)
        case .transformCustom:
            return (UInt16(kVK_ANSI_3), CGEventFlags.maskAlternate.rawValue)
        }
    }

    func shortcut(for target: ShortcutCaptureTarget) -> (keyCode: UInt16, modifiers: UInt64) {
        switch target {
        case .dictation: return (hotkeyKeyCode, hotkeyModifiers)
        case .aiDictation: return (aiHotkeyKeyCode, aiHotkeyModifiers)
        case .notetaker: return (notetakerHotkeyKeyCode, notetakerHotkeyModifiers)
        case .pasteLastTranscript: return (pasteLastHotkeyKeyCode, pasteLastHotkeyModifiers)
        case .transformClean: return (transformCleanHotkeyKeyCode, transformCleanHotkeyModifiers)
        case .transformPrompt: return (transformPromptHotkeyKeyCode, transformPromptHotkeyModifiers)
        case .transformCustom: return (transformCustomHotkeyKeyCode, transformCustomHotkeyModifiers)
        }
    }

    func conflictingTarget(keyCode: UInt16, modifiers: UInt64, excluding target: ShortcutCaptureTarget) -> ShortcutCaptureTarget? {
        let normMods = modifiers & AppSettings.relevantModifierMask
        for candidate in ShortcutCaptureTarget.allCases where candidate != target {
            let existing = shortcut(for: candidate)
            if existing.keyCode == keyCode && (existing.modifiers & AppSettings.relevantModifierMask) == normMods {
                return candidate
            }
        }
        return nil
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
    @Published var shortcutConflictMessage: String?
    @Published var shortcutConflictTarget: ShortcutCaptureTarget?

    nonisolated static let appSupportURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("WhiteDictate", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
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
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
    }

    @discardableResult
    func assignShortcut(target: ShortcutCaptureTarget, keyCode: UInt16, modifiers: UInt64) -> String? {
        let normalizedMods = modifiers & AppSettings.relevantModifierMask
        if let conflict = settings.conflictingTarget(keyCode: keyCode, modifiers: normalizedMods, excluding: target) {
            let formatted = ShortcutDisplay.format(keyCode: keyCode, modifiers: normalizedMods)
            let msg = "\(formatted) is already assigned to \(conflict.displayName). Choose another shortcut."
            shortcutConflictTarget = target
            shortcutConflictMessage = msg
            return msg
        }

        shortcutConflictTarget = nil
        shortcutConflictMessage = nil
        switch target {
        case .dictation:
            settings.hotkeyKeyCode = keyCode
            settings.hotkeyModifiers = normalizedMods
        case .aiDictation:
            settings.aiHotkeyKeyCode = keyCode
            settings.aiHotkeyModifiers = normalizedMods
        case .notetaker:
            settings.notetakerHotkeyKeyCode = keyCode
            settings.notetakerHotkeyModifiers = normalizedMods
        case .pasteLastTranscript:
            settings.pasteLastHotkeyKeyCode = keyCode
            settings.pasteLastHotkeyModifiers = normalizedMods
        case .transformClean:
            settings.transformCleanHotkeyKeyCode = keyCode
            settings.transformCleanHotkeyModifiers = normalizedMods
        case .transformPrompt:
            settings.transformPromptHotkeyKeyCode = keyCode
            settings.transformPromptHotkeyModifiers = normalizedMods
        case .transformCustom:
            settings.transformCustomHotkeyKeyCode = keyCode
            settings.transformCustomHotkeyModifiers = normalizedMods
        }
        return nil
    }

    @discardableResult
    func resetShortcut(for target: ShortcutCaptureTarget) -> String? {
        let def = AppSettings.defaultShortcut(for: target)
        return assignShortcut(target: target, keyCode: def.keyCode, modifiers: def.modifiers)
    }

    func clearShortcutConflict() {
        shortcutConflictTarget = nil
        shortcutConflictMessage = nil
    }

    func exportBackupData(folders: [TranscriptFolder] = []) throws -> Data {
        let s = settings
        var payload = WhiteDictateBackupPayload(
            version: 2,
            exportedAt: Date(),
            customWords: s.customWords,
            voiceSnippets: s.voiceSnippets,
            customStyles: s.customStyles,
            activeCustomStyleID: s.activeCustomStyleID,
            enableSmartAppProfiles: s.enableSmartAppProfiles,
            smartAppProfiles: s.smartAppProfiles,
            aiSystemPrompt: s.aiSystemPrompt,
            theme: s.theme,
            accentColorHex: s.accentColorHex,
            overlayPopupStyle: s.overlayPopupStyle,
            dictationLanguageCode: s.dictationLanguageCode,
            translationTargetLanguageCode: s.translationTargetLanguageCode,
            deliveryMode: s.deliveryMode,
            activationMode: s.activationMode,
            modelKeepAlivePolicy: s.modelKeepAlivePolicy,
            removeFillerWords: s.removeFillerWords,
            autoPauseMediaWhileDictating: s.autoPauseMediaWhileDictating,
            playRecordingSounds: s.playRecordingSounds,
            meetingIncludeTimestamps: s.meetingIncludeTimestamps,
            meetingEnableDiarization: s.meetingEnableDiarization,
            meetingAutoDetectCalls: s.meetingAutoDetectCalls,
            meetingAutoStartWithoutPrompt: s.meetingAutoStartWithoutPrompt,
            watchFolderEnabled: s.watchFolderEnabled,
            watchFolderPath: s.watchFolderPath,
            fileIncludeTimestamps: s.fileIncludeTimestamps
        )
        payload.hotkeyKeyCode = s.hotkeyKeyCode
        payload.hotkeyModifiers = s.hotkeyModifiers
        payload.aiHotkeyKeyCode = s.aiHotkeyKeyCode
        payload.aiHotkeyModifiers = s.aiHotkeyModifiers
        payload.holdThresholdMs = s.holdThresholdMs
        payload.notetakerHotkeyKeyCode = s.notetakerHotkeyKeyCode
        payload.notetakerHotkeyModifiers = s.notetakerHotkeyModifiers
        payload.notetakerActivationMode = s.notetakerActivationMode
        payload.notetakerHoldThresholdMs = s.notetakerHoldThresholdMs
        payload.pasteLastHotkeyKeyCode = s.pasteLastHotkeyKeyCode
        payload.pasteLastHotkeyModifiers = s.pasteLastHotkeyModifiers
        payload.transformCleanHotkeyKeyCode = s.transformCleanHotkeyKeyCode
        payload.transformCleanHotkeyModifiers = s.transformCleanHotkeyModifiers
        payload.transformPromptHotkeyKeyCode = s.transformPromptHotkeyKeyCode
        payload.transformPromptHotkeyModifiers = s.transformPromptHotkeyModifiers
        payload.transformCustomHotkeyKeyCode = s.transformCustomHotkeyKeyCode
        payload.transformCustomHotkeyModifiers = s.transformCustomHotkeyModifiers
        payload.aiProvider = s.aiProvider
        payload.aiModelByProvider = s.aiModelByProvider
        payload.aiLocalBaseURL = s.aiLocalBaseURL
        payload.aiIncludeCustomWordsInPrompt = s.aiIncludeCustomWordsInPrompt
        payload.appAwareAIFormatting = s.appAwareAIFormatting
        payload.appleIntelligenceCleanup = s.appleIntelligenceCleanup
        payload.aiUseParagraphContext = s.aiUseParagraphContext
        payload.autoSuggestCustomWordsOnEdit = s.autoSuggestCustomWordsOnEdit
        payload.autoFailoverAIWithoutAsking = s.autoFailoverAIWithoutAsking
        payload.notetakerFolderPath = s.notetakerFolderPath
        payload.notetakerUseAIFormatting = s.notetakerUseAIFormatting
        payload.saveRecordings = s.saveRecordings
        payload.autoUpdateEnabled = s.autoUpdateEnabled
        payload.meetingAutoDetectBlacklist = s.meetingAutoDetectBlacklist
        payload.meetingHideFromScreenShare = s.meetingHideFromScreenShare
        payload.folders = folders
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    func importBackupData(_ data: Data, onRestoreFolders: (([TranscriptFolder]) -> Void)? = nil) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(WhiteDictateBackupPayload.self, from: data)
        var s = settings
        s.customWords = backup.customWords
        s.voiceSnippets = backup.voiceSnippets
        s.customStyles = backup.customStyles
        s.activeCustomStyleID = backup.activeCustomStyleID
        s.enableSmartAppProfiles = backup.enableSmartAppProfiles
        s.smartAppProfiles = backup.smartAppProfiles
        s.aiSystemPrompt = backup.aiSystemPrompt
        s.theme = backup.theme
        s.accentColorHex = backup.accentColorHex
        s.overlayPopupStyle = backup.overlayPopupStyle
        s.dictationLanguageCode = backup.dictationLanguageCode
        s.translationTargetLanguageCode = backup.translationTargetLanguageCode
        s.deliveryMode = backup.deliveryMode
        s.autoPaste = (backup.deliveryMode != .copyOnly)
        s.activationMode = backup.activationMode
        s.modelKeepAlivePolicy = backup.modelKeepAlivePolicy
        s.removeFillerWords = backup.removeFillerWords
        s.autoPauseMediaWhileDictating = backup.autoPauseMediaWhileDictating
        s.playRecordingSounds = backup.playRecordingSounds
        s.meetingIncludeTimestamps = backup.meetingIncludeTimestamps
        s.meetingEnableDiarization = backup.meetingEnableDiarization
        s.meetingAutoDetectCalls = backup.meetingAutoDetectCalls
        s.meetingAutoStartWithoutPrompt = backup.meetingAutoStartWithoutPrompt
        s.watchFolderEnabled = backup.watchFolderEnabled
        s.watchFolderPath = backup.watchFolderPath
        s.fileIncludeTimestamps = backup.fileIncludeTimestamps

        if let v = backup.hotkeyKeyCode { s.hotkeyKeyCode = v }
        if let v = backup.hotkeyModifiers { s.hotkeyModifiers = v }
        if let v = backup.aiHotkeyKeyCode { s.aiHotkeyKeyCode = v }
        if let v = backup.aiHotkeyModifiers { s.aiHotkeyModifiers = v }
        if let v = backup.holdThresholdMs { s.holdThresholdMs = v }
        if let v = backup.notetakerHotkeyKeyCode { s.notetakerHotkeyKeyCode = v }
        if let v = backup.notetakerHotkeyModifiers { s.notetakerHotkeyModifiers = v }
        if let v = backup.notetakerActivationMode { s.notetakerActivationMode = v }
        if let v = backup.notetakerHoldThresholdMs { s.notetakerHoldThresholdMs = v }
        if let v = backup.pasteLastHotkeyKeyCode { s.pasteLastHotkeyKeyCode = v }
        if let v = backup.pasteLastHotkeyModifiers { s.pasteLastHotkeyModifiers = v }
        if let v = backup.transformCleanHotkeyKeyCode { s.transformCleanHotkeyKeyCode = v }
        if let v = backup.transformCleanHotkeyModifiers { s.transformCleanHotkeyModifiers = v }
        if let v = backup.transformPromptHotkeyKeyCode { s.transformPromptHotkeyKeyCode = v }
        if let v = backup.transformPromptHotkeyModifiers { s.transformPromptHotkeyModifiers = v }
        if let v = backup.transformCustomHotkeyKeyCode { s.transformCustomHotkeyKeyCode = v }
        if let v = backup.transformCustomHotkeyModifiers { s.transformCustomHotkeyModifiers = v }
        if let v = backup.aiProvider { s.aiProvider = v }
        if let v = backup.aiModelByProvider { s.aiModelByProvider = v }
        if let v = backup.aiLocalBaseURL { s.aiLocalBaseURL = v }
        if let v = backup.aiIncludeCustomWordsInPrompt { s.aiIncludeCustomWordsInPrompt = v }
        if let v = backup.appAwareAIFormatting { s.appAwareAIFormatting = v }
        if let v = backup.appleIntelligenceCleanup { s.appleIntelligenceCleanup = v }
        if let v = backup.aiUseParagraphContext { s.aiUseParagraphContext = v }
        if let v = backup.autoSuggestCustomWordsOnEdit { s.autoSuggestCustomWordsOnEdit = v }
        if let v = backup.autoFailoverAIWithoutAsking { s.autoFailoverAIWithoutAsking = v }
        if let v = backup.notetakerFolderPath { s.notetakerFolderPath = v }
        if let v = backup.notetakerUseAIFormatting { s.notetakerUseAIFormatting = v }
        if let v = backup.saveRecordings { s.saveRecordings = v }
        if let v = backup.autoUpdateEnabled { s.autoUpdateEnabled = v }
        if let v = backup.meetingAutoDetectBlacklist { s.meetingAutoDetectBlacklist = v }
        if let v = backup.meetingHideFromScreenShare { s.meetingHideFromScreenShare = v }
        settings = s

        if let importedFolders = backup.folders, !importedFolders.isEmpty {
            onRestoreFolders?(importedFolders)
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
