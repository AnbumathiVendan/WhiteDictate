import Carbon.HIToolbox
import SwiftUI

@MainActor
final class CustomStylesLocalState: ObservableObject {
    @Published var isAddingNew: Bool = false
    @Published var newStyleName: String = ""
    @Published var newStylePrompt: String = ""
    @Published var editingStyleID: UUID?
    @Published var testSampleText: String = "hey can you check the report i sent yesterday and also please check the report from yesterday thanks"
    @Published var testOutput: String = ""
    @Published var testError: String?
    @Published var isTesting: Bool = false
}

struct CustomStylesTabView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var secretsStore: AISecretsStore
    @ObservedObject var hotkeyManager: HotkeyManager
    @ObservedObject var localState: CustomStylesLocalState
    @ObservedObject var scrollState: SettingsWindowLocalState
    let isDark: Bool
    let onOpenAITab: () -> Void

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

    private var inputFieldBackground: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.65))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(cardBorder, lineWidth: 1)
            )
    }

    private var isAIReady: Bool {
        AIPostProcessor.isProviderReady(settings: settingsStore.settings, secrets: secretsStore)
    }

    var body: some View {
        SearchScrollContainer(
            pendingAnchor: $scrollState.pendingScrollAnchor,
            highlightedAnchor: $scrollState.highlightedAnchor
        ) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Custom Styles")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(primaryText)
                    Spacer()
                    aiProviderPill
                }
                .padding(.top, 18)

                if !isAIReady {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(.orange)
                        Text("Configure an AI provider in the AI tab to run selected-text formatting shortcuts.")
                            .font(.system(size: 12))
                            .foregroundStyle(primaryText)
                        Spacer()
                        Button("Open AI Tab") {
                            onOpenAITab()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accentBlue)
                        .foregroundStyle(accentFg)
                        .controlSize(.small)
                    }
                    .padding(11)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(isDark ? 0.16 : 0.11))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.38), lineWidth: 1))
                    )
                }

                shortcutsSection
                    .settingAnchor("custom_styles", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)
                customStylesSection
                quickTestSection
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
        .onDisappear {
            if let target = hotkeyManager.captureTarget,
               target == .transformClean || target == .transformPrompt || target == .transformCustom {
                hotkeyManager.captureTarget = nil
            }
            settingsStore.clearShortcutConflict()
        }
    }

    private var aiProviderPill: some View {
        let p = settingsStore.settings.aiProvider
        return HStack(spacing: 6) {
            Circle()
                .fill(isAIReady ? Color(red: 0.25, green: 0.85, blue: 0.50) : .orange)
                .frame(width: 7, height: 7)
            Text(p == .off ? "AI Off" : (isAIReady ? "\(p.shortName) Ready" : "\(p.shortName) Needs Key"))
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

    // MARK: - Formatting Hotkeys

    private var shortcutsSection: some View {
        let activeName = settingsStore.settings.activeCustomStyle?.name ?? "None"
        return sectionCard(title: "Selected-Text Formatting Shortcuts") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Highlight text anywhere on your Mac and press a shortcut to transform and replace it (or copy in read-only apps).")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryText)

                ShortcutCaptureRow(
                    settingsStore: settingsStore,
                    hotkeyManager: hotkeyManager,
                    target: .transformClean,
                    title: "Clean Up & Grammar",
                    subtitle: "Fixes grammar & punctuation, and removes duplicate/repeated sentences.",
                    isDark: isDark
                )

                Divider().opacity(0.35)

                ShortcutCaptureRow(
                    settingsStore: settingsStore,
                    hotkeyManager: hotkeyManager,
                    target: .transformPrompt,
                    title: "Convert to Prompt Format",
                    subtitle: "Reshapes highlighted text into a structured, copy-ready AI prompt.",
                    isDark: isDark
                )

                Divider().opacity(0.35)

                ShortcutCaptureRow(
                    settingsStore: settingsStore,
                    hotkeyManager: hotkeyManager,
                    target: .transformCustom,
                    title: "Apply Active Custom Style (\(activeName))",
                    subtitle: "Runs whichever Custom Style below is selected as Active.",
                    isDark: isDark
                )
            }
        }
    }

    // MARK: - Custom Styles Manager

    private var customStylesSection: some View {
        let customSC = ShortcutDisplay.format(
            keyCode: settingsStore.settings.transformCustomHotkeyKeyCode,
            modifiers: settingsStore.settings.transformCustomHotkeyModifiers
        )
        return sectionCard(title: "Custom Styles (for \(customSC))", headerAction: {
            HStack(spacing: 8) {
                Button("Restore Starters") {
                    restoreMissingStarterStyles()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        localState.isAddingNew.toggle()
                    }
                } label: {
                    Label(localState.isAddingNew ? "Cancel" : "New Style", systemImage: localState.isAddingNew ? "xmark" : "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(accentFg)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentBlue)
                .controlSize(.mini)
            }
        }) {
            VStack(alignment: .leading, spacing: 10) {
                if localState.isAddingNew {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Style Name (e.g. Executive Summary, Tweet Thread…)", text: $localState.newStyleName)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(inputFieldBackground)

                        TextEditor(text: $localState.newStylePrompt)
                            .font(.system(size: 12.5))
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .frame(minHeight: 74, maxHeight: 110)
                            .background(inputFieldBackground)
                            .overlay(alignment: .topLeading) {
                                if localState.newStylePrompt.isEmpty {
                                    Text("Write instructions for how AI should rewrite selected text…")
                                        .font(.system(size: 12))
                                        .foregroundStyle(secondaryText)
                                        .padding(.horizontal, 13)
                                        .padding(.vertical, 12)
                                        .allowsHitTesting(false)
                                }
                            }

                        HStack {
                            Spacer()
                            Button {
                                addCustomStyle()
                            } label: {
                                Text("Save Style")
                                    .foregroundStyle(accentFg)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accentBlue)
                            .controlSize(.small)
                            .disabled(
                                localState.newStyleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    || localState.newStylePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            )
                        }
                    }
                    .padding(11)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(accentBlue.opacity(isDark ? 0.10 : 0.06))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(accentBlue.opacity(0.35), lineWidth: 1))
                    )
                }

                if settingsStore.settings.customStyles.isEmpty {
                    Text("No custom styles yet. Click \"New Style\" or \"Restore Starters\" to create one for \(customSC).")
                        .font(.system(size: 12.5))
                        .foregroundStyle(secondaryText)
                        .padding(.vertical, 8)
                } else {
                    ForEach(settingsStore.settings.customStyles) { style in
                        styleCard(style, customShortcutLabel: customSC)
                    }
                }
            }
        }
    }

    private func styleCard(_ style: CustomStylePreset, customShortcutLabel: String) -> some View {
        let isActive = settingsStore.settings.activeCustomStyle?.id == style.id
        let isEditing = localState.editingStyleID == style.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    settingsStore.settings.activeCustomStyleID = style.id
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(isActive ? accentBlue : secondaryText)
                        Text(style.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(primaryText)
                    }
                }
                .buttonStyle(.plain)
                .help("Set as active style for \(customShortcutLabel)")

                if isActive {
                    Text("Active for \(customShortcutLabel)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accentBlue)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule(style: .continuous).fill(accentBlue.opacity(0.16)))
                }

                Spacer()

                Button(isEditing ? "Done" : "Edit") {
                    withAnimation(.easeOut(duration: 0.15)) {
                        localState.editingStyleID = isEditing ? nil : style.id
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    deleteStyle(style.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isDark ? Color(red: 0.96, green: 0.40, blue: 0.40) : Color(red: 0.80, green: 0.18, blue: 0.18))
                        .frame(width: 26, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(cardFill)
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                        )
                }
                .buttonStyle(.plain)
                .help("Delete style")
            }

            if isEditing,
               let idx = settingsStore.settings.customStyles.firstIndex(where: { $0.id == style.id }) {
                TextField("Style Name", text: $settingsStore.settings.customStyles[idx].name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(inputFieldBackground)

                TextEditor(text: $settingsStore.settings.customStyles[idx].prompt)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .padding(7)
                    .frame(minHeight: 72, maxHeight: 120)
                    .background(inputFieldBackground)
            } else {
                Text(style.prompt)
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryText)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isActive ? accentBlue.opacity(isDark ? 0.12 : 0.08) : (isDark ? Color.white.opacity(0.04) : Color.white.opacity(0.40)))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(isActive ? accentBlue.opacity(0.55) : cardBorder, lineWidth: isActive ? 1.3 : 1)
                )
        )
    }

    // MARK: - Quick Test

    private var quickTestSection: some View {
        let activeStyle = settingsStore.settings.activeCustomStyle
        return sectionCard(title: "Test Active Formatting Style") {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Sample text to transform…", text: $localState.testSampleText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(inputFieldBackground)

                HStack(spacing: 8) {
                    Button {
                        runTransformTest(.cleanGrammar)
                    } label: {
                        Text("Test Clean (⌥1)")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!isAIReady || localState.isTesting)

                    Button {
                        runTransformTest(.promptEngineering)
                    } label: {
                        Text("Test Prompt (⌥2)")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!isAIReady || localState.isTesting)

                    if let activeStyle {
                        Button {
                            runTransformTest(.custom(name: activeStyle.name, prompt: activeStyle.prompt))
                        } label: {
                            Text("Test \"\(activeStyle.name)\" (⌥3)")
                        }
                        .buttonStyle(.bordered)
                        .disabled(!isAIReady || localState.isTesting)
                    }

                    if localState.isTesting {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                }

                if let testErr = localState.testError {
                    Text(testErr)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.red.opacity(0.9))
                } else if !localState.testOutput.isEmpty {
                    Text(localState.testOutput)
                        .font(.system(size: 12.5))
                        .foregroundStyle(primaryText)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(accentBlue.opacity(isDark ? 0.12 : 0.08))
                        )
                }
            }
        }
    }

    private func addCustomStyle() {
        let name = localState.newStyleName.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = localState.newStylePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !prompt.isEmpty else { return }
        let preset = CustomStylePreset(name: name, prompt: prompt)
        settingsStore.settings.customStyles.append(preset)
        settingsStore.settings.activeCustomStyleID = preset.id
        localState.newStyleName = ""
        localState.newStylePrompt = ""
        localState.isAddingNew = false
    }

    private func deleteStyle(_ id: UUID) {
        settingsStore.settings.customStyles.removeAll { $0.id == id }
        if settingsStore.settings.activeCustomStyleID == id {
            settingsStore.settings.activeCustomStyleID = settingsStore.settings.customStyles.first?.id
        }
        if localState.editingStyleID == id {
            localState.editingStyleID = nil
        }
    }

    private func restoreMissingStarterStyles() {
        for starter in CustomStylePreset.starterStyles {
            if !settingsStore.settings.customStyles.contains(where: { $0.name.caseInsensitiveCompare(starter.name) == .orderedSame }) {
                settingsStore.settings.customStyles.append(starter)
            }
        }
        if settingsStore.settings.activeCustomStyleID == nil {
            settingsStore.settings.activeCustomStyleID = settingsStore.settings.customStyles.first?.id
        }
    }

    private func runTransformTest(_ mode: AITextTransformMode) {
        let sample = localState.testSampleText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sample.isEmpty else { return }
        localState.testError = nil
        localState.testOutput = ""
        localState.isTesting = true
        let settings = settingsStore.settings
        let apiKey = secretsStore.apiKey(for: settings.aiProvider)

        Task {
            do {
                let result = try await AIPostProcessor.transformSelectedText(sample, mode: mode, settings: settings, apiKey: apiKey)
                await MainActor.run {
                    localState.isTesting = false
                    localState.testOutput = result
                }
            } catch {
                await MainActor.run {
                    localState.isTesting = false
                    localState.testError = error.localizedDescription
                }
            }
        }
    }

    private func sectionCard<HeaderAction: View, Content: View>(
        title: String,
        @ViewBuilder headerAction: () -> HeaderAction = { EmptyView() },
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title.uppercased())
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(secondaryText)
                Spacer()
                headerAction()
            }
            .padding(.horizontal, 4)

            content()
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(cardBorder, lineWidth: 1)
                        )
                )
        }
    }
}
