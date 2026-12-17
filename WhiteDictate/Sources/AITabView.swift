import SwiftUI

@MainActor
final class AITabLocalState: ObservableObject {
    @Published var apiKeyInput: String = ""
    @Published var showAPIKey: Bool = false
    @Published var discoveredLocalModels: [String] = []
    @Published var isFetchingModels: Bool = false
    @Published var fetchError: String?

    @Published var testInput: String = "um hey my name is anbu mathi and i am testing white dictate ai post processing"
    @Published var testOutput: String = ""
    @Published var testError: String?
    @Published var isTesting: Bool = false
    @Published var validationByProvider: [AIProviderKind: APIKeyValidationState] = [:]
    @Published var validationByKeySlot: [String: APIKeyValidationState] = [:]
    @Published var revealedKeySlots: Set<String> = []
    @Published var expandedModelsByProvider: [AIProviderKind: Bool] = [:]
    var validationTasks: [AIProviderKind: Task<Void, Never>] = [:]
    var slotValidationTasks: [String: Task<Void, Never>] = [:]
}

struct AITabView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var secretsStore: AISecretsStore
    @ObservedObject var hotkeyManager: HotkeyManager
    @ObservedObject var localState: AITabLocalState
    @ObservedObject var scrollState: SettingsWindowLocalState
    let isDark: Bool

    private var accentBlue: Color {
        ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private var accentFg: Color {
        ThemePalette.accentForeground(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private var primaryText: Color {
        isDark ? Color.white.opacity(0.95) : Color(red: 0.08, green: 0.09, blue: 0.12)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.58) : Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.58)
    }

    private var cardFill: Color {
        isDark ? Color.white.opacity(0.06) : Color.white.opacity(0.45)
    }

    private var cardBorder: Color {
        isDark ? Color.white.opacity(0.11) : Color.white.opacity(0.75)
    }

    private var selectedProvider: AIProviderKind {
        settingsStore.settings.aiProvider
    }

    var body: some View {
        SearchScrollContainer(
            pendingAnchor: $scrollState.pendingScrollAnchor,
            highlightedAnchor: $scrollState.highlightedAnchor
        ) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text("AI Post-Processing")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(primaryText)
                    Spacer()
                    statusPill
                }
                .padding(.top, 18)

                if let runtimeErr = secretsStore.lastRuntimeAIError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Last dictation AI error: \(runtimeErr)")
                            .font(.system(size: 12))
                            .foregroundStyle(primaryText)
                            .textSelection(.enabled)
                        Spacer()
                        Button("Dismiss") {
                            secretsStore.lastRuntimeAIError = nil
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(11)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(isDark ? 0.16 : 0.12))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.4), lineWidth: 1))
                    )
                }

                aiShortcutSection
                    .settingAnchor("ai_hotkey", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                providerSelectorSection
                    .settingAnchor("ai_provider", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                if selectedProvider != .off {
                    providerConfigSection
                        .settingAnchor("ai_model", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)
                }

                promptInjectionSection
                    .settingAnchor("ai_prompt", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                smartAppProfilesSection
                    .settingAnchor("smart_app_profiles", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                if selectedProvider != .off {
                    testConnectionSection
                }

                sectionCard(title: "What AI Dictation Does") {
                    MonochromeFeatureGrid(
                        items: FeatureCardItem.aiCapabilities,
                        isDark: isDark,
                        columnsCount: 2
                    )
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
        .onAppear {
            syncAPIKeyInput(for: selectedProvider)
            validateSavedCloudKeysIfNeeded()
        }
        .onDisappear {
            if hotkeyManager.captureTarget == .aiDictation {
                hotkeyManager.captureTarget = nil
            }
            settingsStore.clearShortcutConflict()
        }
        .onChange(of: settingsStore.settings.aiProvider) { _, newProvider in
            syncAPIKeyInput(for: newProvider)
            localState.testError = nil
            localState.fetchError = nil
            if newProvider.requiresAPIKey && secretsStore.hasAPIKey(for: newProvider),
               localState.validationByProvider[newProvider] == nil {
                scheduleValidation(for: newProvider, key: secretsStore.apiKey(for: newProvider), debounce: false)
            }
        }
    }

    private var statusPill: some View {
        let ready = AIPostProcessor.isProviderReady(settings: settingsStore.settings, secrets: secretsStore)
        let validation = localState.validationByProvider[selectedProvider] ?? .idle
        let (label, color): (String, Color) = {
            if selectedProvider == .off { return ("Disabled", secondaryText) }
            switch validation {
            case .checking:
                return ("Checking \(selectedProvider.shortName)…", accentBlue)
            case .valid:
                return ("\(selectedProvider.shortName) Valid", Color(red: 0.25, green: 0.85, blue: 0.50))
            case .invalid:
                return ("\(selectedProvider.shortName) Invalid Key", Color(red: 0.96, green: 0.36, blue: 0.36))
            case .idle:
                return (
                    ready ? "\(selectedProvider.shortName) Ready" : "\(selectedProvider.shortName) Needs Setup",
                    ready ? Color(red: 0.25, green: 0.85, blue: 0.50) : .orange
                )
            }
        }()

        return HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(primaryText)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(cardFill)
                .overlay(Capsule(style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
        )
    }

    private var aiShortcutSection: some View {
        let normalSC = ShortcutDisplay.format(
            keyCode: settingsStore.settings.hotkeyKeyCode,
            modifiers: settingsStore.settings.hotkeyModifiers
        )
        return sectionCard(title: "AI Dictation Shortcut") {
            ShortcutCaptureRow(
                settingsStore: settingsStore,
                hotkeyManager: hotkeyManager,
                target: .aiDictation,
                title: "AI-Enhanced Dictation Hotkey",
                subtitle: "Sends your dictation through AI cleanup (default ⇧⌥Q). Normal Dictation (\(normalSC)) skips AI.",
                isDark: isDark
            )
        }
    }

    // MARK: - Provider Selection

    private var providerSelectorSection: some View {
        sectionCard(title: "AI Provider") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(AIProviderKind.allCases) { provider in
                    let isSelected = selectedProvider == provider
                    let disabled = (provider == .appleIntelligence && !TextCleanup.isAppleIntelligenceAvailable)

                    Button {
                        settingsStore.settings.aiProvider = provider
                        settingsStore.settings.appleIntelligenceCleanup = (provider == .appleIntelligence)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: provider.iconName)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(isSelected ? accentBlue : secondaryText)
                                    .frame(width: 18, height: 18, alignment: .leading)
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(accentBlue)
                                }
                            }
                            .frame(height: 18)

                            Text(provider.displayName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(primaryText)
                                .lineLimit(1)
                            Text(providerSubtitle(provider))
                                .font(.system(size: 10.5))
                                .foregroundStyle(providerSubtitleColor(provider))
                                .lineLimit(1)
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, minHeight: 74, maxHeight: .infinity, alignment: .topLeading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isSelected ? accentBlue.opacity(isDark ? 0.18 : 0.12) : cardFill)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(isSelected ? accentBlue.opacity(0.65) : cardBorder, lineWidth: isSelected ? 1.3 : 1)
                                )
                        )
                        .opacity(disabled ? 0.45 : 1.0)
                    }
                    .buttonStyle(.plain)
                    .disabled(disabled)
                }
            }
        }
    }

    private func providerSubtitle(_ provider: AIProviderKind) -> String {
        if provider.requiresAPIKey {
            let state = localState.validationByProvider[provider] ?? .idle
            switch state {
            case .checking: return "Checking key…"
            case .valid: return "Valid API key"
            case .invalid: return "Invalid API key"
            case .idle: return secretsStore.hasAPIKey(for: provider) ? "API key saved" : "API key needed"
            }
        }
        switch provider {
        case .off: return "Fast cleanup only"
        case .appleIntelligence: return TextCleanup.isAppleIntelligenceAvailable ? "On-device macOS" : "Unavailable"
        case .local: return "Ollama / LM Studio"
        case .google, .openai, .anthropic, .groq, .openRouter, .mistral, .deepSeek: return ""
        }
    }

    private func providerSubtitleColor(_ provider: AIProviderKind) -> Color {
        if provider.requiresAPIKey {
            switch localState.validationByProvider[provider] ?? .idle {
            case .valid: return Color(red: 0.25, green: 0.85, blue: 0.50)
            case .invalid: return Color(red: 0.96, green: 0.36, blue: 0.36)
            case .checking: return accentBlue
            case .idle: return secondaryText
            }
        }
        return secondaryText
    }

    // MARK: - Provider Config

    private var providerConfigSection: some View {
        sectionCard(title: "\(selectedProvider.displayName) Configuration") {
            VStack(alignment: .leading, spacing: 12) {
                if selectedProvider == .appleIntelligence {
                    HStack(spacing: 10) {
                        Image(systemName: "apple.intelligence")
                            .font(.system(size: 18))
                            .foregroundStyle(accentBlue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("On-Device System Language Model")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(primaryText)
                            Text("Runs privately using Apple Intelligence without sending text to external servers.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryText)
                        }
                    }
                } else {
                    if selectedProvider == .local {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Local Endpoint (OpenAI-Compatible)")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Spacer()
                                Button("Ollama") {
                                    settingsStore.settings.aiLocalBaseURL = "http://localhost:11434/v1"
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                Button("LM Studio") {
                                    settingsStore.settings.aiLocalBaseURL = "http://localhost:1234/v1"
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }

                            HStack(spacing: 8) {
                                TextField("http://localhost:11434/v1", text: $settingsStore.settings.aiLocalBaseURL)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(inputFieldBackground)

                                Button {
                                    fetchLocalModels()
                                } label: {
                                    if localState.isFetchingModels {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Label("Fetch Models", systemImage: "arrow.clockwise")
                                            .font(.system(size: 11.5, weight: .semibold))
                                    }
                                }
                                .buttonStyle(.bordered)
                                .disabled(localState.isFetchingModels)
                            }

                            if let fetchError = localState.fetchError {
                                Text(fetchError)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.orange)
                            }
                        }

                        Divider().opacity(0.35)
                    }

                    // Model Name + Presets
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Model ID")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(primaryText)

                        TextField(
                            selectedProvider.defaultModel,
                            text: Binding(
                                get: { settingsStore.settings.selectedModel(for: selectedProvider) },
                                set: { settingsStore.settings.aiModelByProvider[selectedProvider.rawValue] = $0 }
                            )
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(inputFieldBackground)

                        let discovered = secretsStore.discoveredModelsByProvider[selectedProvider] ?? []
                        let rawChips: [String] = {
                            if selectedProvider == .local && !localState.discoveredLocalModels.isEmpty {
                                return localState.discoveredLocalModels
                            }
                            if selectedProvider == .google {
                                let filteredDiscovered = discovered.filter { AIPostProcessor.isRelevantGoogleTextModel($0) }
                                return filteredDiscovered.isEmpty
                                    ? selectedProvider.presetModels
                                    : AIPostProcessor.orderGoogleModels(filteredDiscovered)
                            }
                            let filtered = AIPostProcessor.orderAndFilterModels(discovered, provider: selectedProvider)
                            return !filtered.isEmpty ? filtered : selectedProvider.presetModels
                        }()
                        if !rawChips.isEmpty {
                            let isExpanded = localState.expandedModelsByProvider[selectedProvider] ?? false
                            let collapseLimit = (selectedProvider == .google) ? 3 : 6
                            let hasOverflow = rawChips.count > collapseLimit
                            let visibleChips = (hasOverflow && !isExpanded) ? Array(rawChips.prefix(collapseLimit)) : rawChips

                            if hasOverflow && isExpanded {
                                VStack(alignment: .leading, spacing: 8) {
                                    LazyVGrid(
                                        columns: [GridItem(.adaptive(minimum: 158), spacing: 6)],
                                        alignment: .leading,
                                        spacing: 6
                                    ) {
                                        ForEach(visibleChips, id: \.self) { modelID in
                                            modelChipButton(modelID)
                                        }
                                    }

                                    Button {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            localState.expandedModelsByProvider[selectedProvider] = false
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text("Show fewer models")
                                            Image(systemName: "chevron.up")
                                                .font(.system(size: 9.5, weight: .semibold))
                                        }
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(secondaryText)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(cardFill)
                                                .overlay(Capsule(style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            } else {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(visibleChips, id: \.self) { modelID in
                                            modelChipButton(modelID)
                                        }

                                        if hasOverflow {
                                            Button {
                                                withAnimation(.easeInOut(duration: 0.18)) {
                                                    localState.expandedModelsByProvider[selectedProvider] = true
                                                }
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Text("+\(rawChips.count - collapseLimit) more")
                                                    Image(systemName: "chevron.down")
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                }
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(secondaryText)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 4)
                                                .background(
                                                    Capsule(style: .continuous)
                                                        .fill(cardFill)
                                                        .overlay(Capsule(style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Divider().opacity(0.35)

                    // API Keys (single optional token for local server, multi-key backup list for cloud providers)
                    if selectedProvider == .local {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text("Bearer Token (Optional)")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(primaryText)
                                Spacer()
                                if secretsStore.hasAPIKey(for: .local) {
                                    Button {
                                        localState.apiKeyInput = ""
                                        secretsStore.setAPIKey("", for: .local)
                                    } label: {
                                        Text("Clear")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(isDark ? Color(red: 0.96, green: 0.40, blue: 0.40) : Color(red: 0.80, green: 0.18, blue: 0.18))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            HStack(spacing: 8) {
                                Group {
                                    if localState.showAPIKey {
                                        TextField(apiKeyPlaceholder, text: $localState.apiKeyInput)
                                    } else {
                                        SecureField(apiKeyPlaceholder, text: $localState.apiKeyInput)
                                    }
                                }
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, design: .monospaced))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(inputFieldBackground)
                                .onChange(of: localState.apiKeyInput) { _, newValue in
                                    secretsStore.setAPIKey(newValue, for: .local)
                                }

                                Button {
                                    localState.showAPIKey.toggle()
                                } label: {
                                    Image(systemName: localState.showAPIKey ? "eye.slash" : "eye")
                                        .font(.system(size: 12))
                                        .foregroundStyle(secondaryText)
                                        .frame(width: 28, height: 28)
                                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(cardFill))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        multiKeyManagementSection
                    }
                }
            }
        }
    }

    // MARK: - Prompt Injection

    private var promptInjectionSection: some View {
        sectionCard(title: "Prompt Injection & Instructions") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Customize how AI polishes your dictated text.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)
                    Spacer()
                    Button("Reset Prompt") {
                        settingsStore.settings.aiSystemPrompt = AppSettings.defaultAIPrompt
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(accentBlue)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(AIPromptPreset.presets) { preset in
                            let selected = settingsStore.settings.aiSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                                == preset.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                            Button(preset.title) {
                                settingsStore.settings.aiSystemPrompt = preset.prompt
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? accentFg : primaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selected ? accentBlue : cardFill)
                                    .overlay(Capsule(style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                            )
                        }
                    }
                }

                TextEditor(text: $settingsStore.settings.aiSystemPrompt)
                    .font(.system(size: 12.5))
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .frame(minHeight: 165, maxHeight: 250)
                    .background(inputFieldBackground)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Include Preceding Paragraph Context")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(primaryText)
                        Text("Reads text right before your cursor so mid-paragraph dictation matches capitalization, tense, and names.")
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                    }
                    Spacer()
                    Toggle("", isOn: $settingsStore.settings.aiUseParagraphContext)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(6)
                .settingAnchor("ai_context", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 9)
                .animation(.easeInOut(duration: 0.16), value: settingsStore.settings.aiUseParagraphContext)

                HStack(spacing: 12) {
                    Text("Automatically inject Custom Words into AI prompt")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(primaryText)
                    Spacer()
                    Toggle("", isOn: $settingsStore.settings.aiIncludeCustomWordsInPrompt)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .animation(.easeInOut(duration: 0.16), value: settingsStore.settings.aiIncludeCustomWordsInPrompt)

                HStack(spacing: 12) {
                Text("App-Aware AI Formatting (adapt tone for Mail, Slack, Code Editors & Notes)")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(primaryText)
                Spacer()
                Toggle("", isOn: $settingsStore.settings.appAwareAIFormatting)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .animation(.easeInOut(duration: 0.16), value: settingsStore.settings.appAwareAIFormatting)
        }
    }
}

    // MARK: - Smart App Profiles

    private var smartAppProfilesSection: some View {
        sectionCard(title: "Smart App Profiles") {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable Smart App Profiles")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(primaryText)
                        Text("Automatically overrides Normal or AI Dictation with each app's preferred behavior or Custom Style.")
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                    }
                    Spacer()
                    Toggle("", isOn: $settingsStore.settings.enableSmartAppProfiles)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                if settingsStore.settings.enableSmartAppProfiles {
                    Divider().opacity(0.35)

                    ForEach($settingsStore.settings.smartAppProfiles) { $profile in
                        HStack(spacing: 8) {
                            Toggle("", isOn: $profile.isEnabled)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(profile.appName)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(primaryText)
                                    .lineLimit(1)
                                Text(profile.bundleIdentifier)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(secondaryText)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 6)

                            Picker("", selection: $profile.action) {
                                ForEach(SmartAppAction.allCases) { action in
                                    Text(action.displayName).tag(action)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 175)

                            if profile.action == .customStyle {
                                Picker(
                                    "",
                                    selection: Binding(
                                        get: { profile.customStyleID ?? settingsStore.settings.customStyles.first?.id ?? UUID() },
                                        set: { profile.customStyleID = $0 }
                                    )
                                ) {
                                    ForEach(settingsStore.settings.customStyles) { style in
                                        Text(style.name).tag(style.id)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 135)
                            }

                            Button {
                                settingsStore.settings.smartAppProfiles.removeAll { $0.id == profile.id }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(secondaryText)
                            }
                            .buttonStyle(.plain)
                            .help("Remove profile")
                        }
                        .padding(.vertical, 3)
                    }

                    HStack {
                        Button {
                            pickMacAppForProfile()
                        } label: {
                            Label("Add Mac App…", systemImage: "plus")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()

                        Button("Restore Defaults") {
                            settingsStore.settings.smartAppProfiles = SmartAppProfile.starterProfiles
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accentBlue)
                    }
                }
            }
        }
    }

    private func pickMacAppForProfile() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        if panel.runModal() == .OK, let appURL = panel.url,
           let bundle = Bundle(url: appURL),
           let bundleID = bundle.bundleIdentifier {
            let displayName = (bundle.infoDictionary?["CFBundleDisplayName"] as? String)
                ?? (bundle.infoDictionary?["CFBundleName"] as? String)
                ?? appURL.deletingPathExtension().lastPathComponent
            if !settingsStore.settings.smartAppProfiles.contains(where: { $0.bundleIdentifier.caseInsensitiveCompare(bundleID) == .orderedSame }) {
                settingsStore.settings.smartAppProfiles.append(
                    SmartAppProfile(
                        appName: displayName,
                        bundleIdentifier: bundleID,
                        isEnabled: true,
                        action: .aiDictation,
                        customStyleID: settingsStore.settings.customStyles.first?.id
                    )
                )
            }
        }
    }

    // MARK: - Test Connection

    private var testConnectionSection: some View {
        sectionCard(title: "Test Prompt & Connection") {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Sample raw transcript…", text: $localState.testInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(inputFieldBackground)

                HStack {
                    Button {
                        runTest()
                    } label: {
                        HStack(spacing: 6) {
                            if localState.isTesting {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "play.fill")
                            }
                            Text(localState.isTesting ? "Testing…" : "Test AI Polish")
                        }
                        .foregroundStyle(accentFg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentBlue)
                    .disabled(localState.isTesting || localState.testInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Spacer()
                }

                if let testError = localState.testError {
                    Text(testError)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.red.opacity(0.9))
                        .textSelection(.enabled)
                } else if !localState.testOutput.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Polished Output")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accentBlue)
                        Text(localState.testOutput)
                            .font(.system(size: 12.5))
                            .foregroundStyle(primaryText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accentBlue.opacity(isDark ? 0.12 : 0.08))
                    )
                }
            }
        }
    }

    // MARK: - Helpers

    private var apiKeyPlaceholder: String {
        switch selectedProvider {
        case .google: return "AIza…"
        case .openai: return "sk-…"
        case .anthropic: return "sk-ant-…"
        case .groq: return "gsk_…"
        case .openRouter: return "sk-or-…"
        case .mistral, .deepSeek: return "API key…"
        default: return "Optional token"
        }
    }

    private var inputFieldBackground: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.65))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(cardBorder, lineWidth: 1)
            )
    }

    private func sectionCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(secondaryText)
                .padding(.leading, 4)

            content()
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(cardBorder, lineWidth: 1)
                        )
                )
        }
    }

    @ViewBuilder
    private var multiKeyManagementSection: some View {
        let keys = secretsStore.apiKeys(for: selectedProvider)
        let rowCount = max(1, keys.count)
        let activeIdx = secretsStore.activeKeyIndex(for: selectedProvider)

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(selectedProvider.displayName) API Keys")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(primaryText)
                    Text("Add backup keys in case a primary key hits its quota. Failover order: backup keys → other providers → Apple Intelligence.")
                        .font(.system(size: 11))
                        .foregroundStyle(secondaryText)
                }
                Spacer()
                Button {
                    let newIdx = secretsStore.addAPIKey("", for: selectedProvider)
                    let slot = keySlotID(provider: selectedProvider, index: newIdx)
                    localState.revealedKeySlots.insert(slot)
                } label: {
                    Label("Add Backup Key", systemImage: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            ForEach(0..<rowCount, id: \.self) { idx in
                let keyVal = idx < keys.count ? keys[idx] : ""
                let slotID = keySlotID(provider: selectedProvider, index: idx)
                let isActive = idx == activeIdx
                let isRevealed = localState.revealedKeySlots.contains(slotID)
                let slotState = localState.validationByKeySlot[slotID] ?? (isActive ? (localState.validationByProvider[selectedProvider] ?? .idle) : .idle)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Button {
                            secretsStore.setActiveKeyIndex(idx, for: selectedProvider)
                            if let cachedSlot = localState.validationByKeySlot[slotID] {
                                localState.validationByProvider[selectedProvider] = cachedSlot
                            } else if !keyVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                scheduleSlotValidation(for: selectedProvider, index: idx, key: keyVal, debounce: false)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(idx == 0 && keys.count <= 1 ? "Primary" : (isActive ? "Active #\(idx + 1)" : "Key #\(idx + 1)"))
                                    .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                            }
                            .foregroundStyle(isActive ? accentFg : secondaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isActive ? accentBlue : cardFill)
                                    .overlay(Capsule(style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                            )
                        }
                        .buttonStyle(.plain)
                        .help(isActive ? "Currently active key" : "Use this key as primary")

                        Group {
                            if isRevealed {
                                TextField(apiKeyPlaceholder, text: Binding(
                                    get: { idx < secretsStore.apiKeys(for: selectedProvider).count ? secretsStore.apiKeys(for: selectedProvider)[idx] : "" },
                                    set: { newVal in
                                        secretsStore.updateAPIKey(newVal, at: idx, for: selectedProvider)
                                        scheduleSlotValidation(for: selectedProvider, index: idx, key: newVal, debounce: true)
                                    }
                                ))
                            } else {
                                SecureField(apiKeyPlaceholder, text: Binding(
                                    get: { idx < secretsStore.apiKeys(for: selectedProvider).count ? secretsStore.apiKeys(for: selectedProvider)[idx] : "" },
                                    set: { newVal in
                                        secretsStore.updateAPIKey(newVal, at: idx, for: selectedProvider)
                                        scheduleSlotValidation(for: selectedProvider, index: idx, key: newVal, debounce: true)
                                    }
                                ))
                            }
                        }
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background(inputFieldBackground)
                        .onSubmit {
                            scheduleSlotValidation(for: selectedProvider, index: idx, key: keyVal, debounce: false)
                        }

                        Button {
                            if isRevealed {
                                localState.revealedKeySlots.remove(slotID)
                            } else {
                                localState.revealedKeySlots.insert(slotID)
                            }
                        } label: {
                            Image(systemName: isRevealed ? "eye.slash" : "eye")
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryText)
                                .frame(width: 26, height: 26)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(cardFill))
                        }
                        .buttonStyle(.plain)

                        Button("Verify") {
                            scheduleSlotValidation(for: selectedProvider, index: idx, key: keyVal, debounce: false)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(keyVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if keys.count > 1 || !keyVal.isEmpty {
                            Button {
                                localState.slotValidationTasks[slotID]?.cancel()
                                localState.validationByKeySlot.removeValue(forKey: slotID)
                                if keys.count <= 1 {
                                    secretsStore.setAPIKey("", for: selectedProvider)
                                    localState.validationByProvider[selectedProvider] = .idle
                                } else {
                                    secretsStore.removeAPIKey(at: idx, for: selectedProvider)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(isDark ? Color(red: 0.96, green: 0.40, blue: 0.40) : Color(red: 0.80, green: 0.18, blue: 0.18))
                                    .frame(width: 26, height: 26)
                                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(cardFill))
                            }
                            .buttonStyle(.plain)
                            .help(keys.count <= 1 ? "Clear API key" : "Remove backup key")
                        }
                    }

                    HStack(spacing: 8) {
                        validationStatusRow(for: selectedProvider, state: slotState)
                        let cooldownSecs = secretsStore.cooldownRemainingSeconds(for: selectedProvider, index: idx)
                        if cooldownSecs > 0 {
                            Text("Cooldown \((cooldownSecs + 59) / 60)m (HTTP 429)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }

            Divider().opacity(0.35).padding(.top, 2)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-switch on API error without asking")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(primaryText)
                    Text("Off by default: WhiteDictate asks before moving to the next key or Apple Intelligence when a key fails.")
                        .font(.system(size: 11))
                        .foregroundStyle(secondaryText)
                }
                Spacer()
                Toggle("", isOn: $settingsStore.settings.autoFailoverAIWithoutAsking)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
        }
    }

    private func keySlotID(provider: AIProviderKind, index: Int) -> String {
        "\(provider.rawValue)#\(index)"
    }

    @ViewBuilder
    private func validationStatusRow(for provider: AIProviderKind, state: APIKeyValidationState? = nil) -> some View {
        let resolvedState = state ?? (localState.validationByProvider[provider] ?? .idle)
        switch resolvedState {
        case .idle:
            EmptyView()
        case .checking:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking \(provider.shortName) API key…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryText)
            }
        case .valid(let message):
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(red: 0.25, green: 0.85, blue: 0.50))
                Text(message)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.25, green: 0.85, blue: 0.50))
            }
        case .invalid(let message):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "xmark.octagon.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(red: 0.96, green: 0.36, blue: 0.36))
                Text(message)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.96, green: 0.36, blue: 0.36))
                    .textSelection(.enabled)
            }
        }
    }

    private func validateSavedCloudKeysIfNeeded() {
        for provider in AIProviderKind.allCases where provider.requiresAPIKey {
            let key = secretsStore.apiKey(for: provider)
            if !key.isEmpty && localState.validationByProvider[provider] == nil {
                scheduleValidation(for: provider, key: key, debounce: false)
            }
        }
    }

    private func scheduleSlotValidation(for provider: AIProviderKind, index: Int, key: String, debounce: Bool) {
        let slotID = keySlotID(provider: provider, index: index)
        localState.slotValidationTasks[slotID]?.cancel()
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            localState.validationByKeySlot[slotID] = .idle
            if index == secretsStore.activeKeyIndex(for: provider) {
                localState.validationByProvider[provider] = .idle
            }
            return
        }

        localState.validationByKeySlot[slotID] = .checking
        if index == secretsStore.activeKeyIndex(for: provider) {
            localState.validationByProvider[provider] = .checking
        }
        let localURL = settingsStore.settings.aiLocalBaseURL
        localState.slotValidationTasks[slotID] = Task {
            if debounce {
                try? await Task.sleep(nanoseconds: 650_000_000)
                if Task.isCancelled { return }
            }
            let outcome = await AIPostProcessor.validateAPIKeyAndFetchModels(
                provider: provider,
                apiKey: trimmed,
                localBaseURL: localURL
            )
            if Task.isCancelled { return }
            await MainActor.run {
                let currentList = secretsStore.apiKeys(for: provider)
                if currentList.indices.contains(index), currentList[index] == trimmed {
                    localState.validationByKeySlot[slotID] = outcome.state
                    if index == secretsStore.activeKeyIndex(for: provider) {
                        localState.validationByProvider[provider] = outcome.state
                    }
                    if !outcome.models.isEmpty {
                        secretsStore.discoveredModelsByProvider[provider] = outcome.models
                        applyPreferredDefaultIfInvalid(provider: provider, available: outcome.models)
                    }
                }
            }
        }
    }

    private func applyPreferredDefaultIfInvalid(provider: AIProviderKind, available: [String]) {
        let current = settingsStore.settings.selectedModel(for: provider)
        if provider == .google {
            if !available.contains(current) || !AIPostProcessor.isRelevantGoogleTextModel(current),
               let best = AIPostProcessor.preferredGoogleModel(from: available) {
                settingsStore.settings.aiModelByProvider[AIProviderKind.google.rawValue] = best
            }
        } else if !AIPostProcessor.isRelevantChatModel(current, provider: provider) || (!available.isEmpty && !available.contains(current)) {
            if available.contains(provider.defaultModel) {
                settingsStore.settings.aiModelByProvider[provider.rawValue] = provider.defaultModel
            } else if let first = available.first {
                settingsStore.settings.aiModelByProvider[provider.rawValue] = first
            }
        }
    }

    private func scheduleValidation(for provider: AIProviderKind, key: String, debounce: Bool) {
        localState.validationTasks[provider]?.cancel()
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            localState.validationByProvider[provider] = .idle
            return
        }

        localState.validationByProvider[provider] = .checking
        let localURL = settingsStore.settings.aiLocalBaseURL
        localState.validationTasks[provider] = Task {
            if debounce {
                try? await Task.sleep(nanoseconds: 650_000_000)
                if Task.isCancelled { return }
            }
            let outcome = await AIPostProcessor.validateAPIKeyAndFetchModels(
                provider: provider,
                apiKey: trimmed,
                localBaseURL: localURL
            )
            if Task.isCancelled { return }
            await MainActor.run {
                if secretsStore.apiKey(for: provider) == trimmed {
                    localState.validationByProvider[provider] = outcome.state
                    let activeSlot = keySlotID(provider: provider, index: secretsStore.activeKeyIndex(for: provider))
                    localState.validationByKeySlot[activeSlot] = outcome.state
                    if !outcome.models.isEmpty {
                        secretsStore.discoveredModelsByProvider[provider] = outcome.models
                        applyPreferredDefaultIfInvalid(provider: provider, available: outcome.models)
                    }
                }
            }
        }
    }

    private func modelChipButton(_ modelID: String) -> some View {
        let active = settingsStore.settings.selectedModel(for: selectedProvider) == modelID
        return Button(modelID) {
            settingsStore.settings.aiModelByProvider[selectedProvider.rawValue] = modelID
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: active ? .semibold : .medium, design: .monospaced))
        .foregroundStyle(active ? accentFg : primaryText)
        .lineLimit(1)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(active ? accentBlue : cardFill)
                .overlay(Capsule(style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
        )
    }

    private func syncAPIKeyInput(for provider: AIProviderKind) {
        localState.apiKeyInput = secretsStore.apiKey(for: provider)
    }

    private func fetchLocalModels() {
        localState.isFetchingModels = true
        localState.fetchError = nil
        let url = settingsStore.settings.aiLocalBaseURL
        let key = secretsStore.apiKey(for: .local)
        Task {
            do {
                let models = try await AIPostProcessor.fetchLocalModels(baseURL: url, apiKey: key)
                await MainActor.run {
                    localState.discoveredLocalModels = models
                    if let first = models.first,
                       (settingsStore.settings.aiModelByProvider[AIProviderKind.local.rawValue] ?? "").isEmpty {
                        settingsStore.settings.aiModelByProvider[AIProviderKind.local.rawValue] = first
                    }
                    if models.isEmpty {
                        localState.fetchError = "Server responded, but no models were listed."
                    }
                    localState.isFetchingModels = false
                }
            } catch {
                await MainActor.run {
                    localState.fetchError = error.localizedDescription
                    localState.isFetchingModels = false
                }
            }
        }
    }

    private func runTest() {
        localState.isTesting = true
        localState.testError = nil
        localState.testOutput = ""
        let settings = settingsStore.settings
        let key = secretsStore.apiKey(for: settings.aiProvider)
        let input = TextCleanup.cleanFast(
            localState.testInput,
            removeFillers: settings.removeFillerWords,
            customWords: settings.customWords
        )
        Task {
            do {
                let result = try await AIPostProcessor.polishText(input, settings: settings, apiKey: key)
                await MainActor.run {
                    localState.testOutput = result
                    localState.isTesting = false
                }
            } catch {
                await MainActor.run {
                    localState.testError = error.localizedDescription
                    localState.isTesting = false
                }
            }
        }
    }
}
