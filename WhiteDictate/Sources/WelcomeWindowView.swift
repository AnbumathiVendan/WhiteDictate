import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class WelcomeLocalState: ObservableObject {
    @Published var step: Int = 0
    @Published var hasMicPermission: Bool = AudioRecorder.hasPermission()
    @Published var glowPhase: Bool = false
    @Published var aiKeyInput: String = ""
    @Published var aiValidation: APIKeyValidationState = .idle
    var aiValidationTask: Task<Void, Never>?
}

struct LivingWaveformLogo: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let baseHeights: [CGFloat] = [7, 13, 19, 23, 19, 13, 7]

            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.11), Color(white: 0.03)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 48, height: 48)
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.45), Color.white.opacity(0.15)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.2
                            )
                    )
                    .shadow(color: Color.white.opacity(0.18), radius: 10, x: 0, y: 4)

                HStack(spacing: 2.5) {
                    ForEach(0..<7, id: \.self) { idx in
                        let wave = 0.72 + 0.28 * sin(t * 3.2 + Double(idx) * 0.75)
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white,
                                        Color(white: 0.82),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 2.8, height: max(4, baseHeights[idx] * wave))
                    }
                }
            }
        }
    }
}

struct WelcomeExperienceView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var hotkeyManager: HotkeyManager
    @ObservedObject var secretsStore: AISecretsStore
    @ObservedObject var localState: WelcomeLocalState
    @Environment(\.colorScheme) private var systemColorScheme

    let onFinish: () -> Void

    private let accentBlue = Color(red: 0.22, green: 0.56, blue: 1.0)
    private let accentCyan = Color(red: 0.18, green: 0.88, blue: 0.98)

    private var isDark: Bool {
        ThemePalette.resolveIsDark(theme: settingsStore.settings.theme, systemColorScheme: systemColorScheme)
    }

    private var primaryText: Color {
        isDark ? Color.white.opacity(0.96) : Color(red: 0.08, green: 0.09, blue: 0.12)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.58) : Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.58)
    }

    private var cardFill: Color {
        isDark ? Color.white.opacity(0.06) : Color.white.opacity(0.50)
    }

    private var cardBorder: Color {
        isDark ? Color.white.opacity(0.12) : Color.white.opacity(0.80)
    }

    private var isStep1Complete: Bool {
        modelManager.activeModelDisplayName != "No model installed"
    }

    private var isStep2Complete: Bool {
        !hotkeyManager.isCapturingShortcut
    }

    private var isStep4Complete: Bool {
        localState.hasMicPermission && hotkeyManager.isAccessibilityTrusted
    }

    private var canAdvanceCurrentStep: Bool {
        switch localState.step {
        case 0: return isStep1Complete
        case 1: return isStep2Complete
        case 2: return true // AI step is optional
        default: return isStep4Complete
        }
    }

    var body: some View {
        GeometryReader { geo in
            let hPad = max(28, min(68, geo.size.width * 0.06))
            let spacious = geo.size.height >= 640
            let topHeroHeight = max(210, (geo.size.height - 28) * (3.0 / 7.0))

            ZStack {
                // Animated ambient aurora glow
                ZStack {
                    Circle()
                        .fill(accentCyan.opacity(isDark ? 0.16 : 0.14))
                        .frame(width: max(300, geo.size.width * 0.40), height: max(300, geo.size.width * 0.40))
                        .blur(radius: 85)
                        .offset(
                            x: localState.glowPhase ? -geo.size.width * 0.22 : -geo.size.width * 0.14,
                            y: localState.glowPhase ? -geo.size.height * 0.20 : -geo.size.height * 0.12
                        )

                    Circle()
                        .fill(accentBlue.opacity(isDark ? 0.20 : 0.15))
                        .frame(width: max(340, geo.size.width * 0.44), height: max(340, geo.size.width * 0.44))
                        .blur(radius: 95)
                        .offset(
                            x: localState.glowPhase ? geo.size.width * 0.22 : geo.size.width * 0.14,
                            y: localState.glowPhase ? geo.size.height * 0.20 : geo.size.height * 0.12
                        )
                }
                .allowsHitTesting(false)

                VStack(spacing: 0) {
                    Color.clear.frame(height: 28)

                    // Top ~3/7 hero: logo + title + 3-step progress
                    VStack(spacing: 0) {
                        Spacer(minLength: 8)
                        headerSection(spacious: spacious, windowHeight: geo.size.height)
                        Spacer(minLength: 14)
                        stepIndicator(spacious: spacious)
                        Spacer(minLength: 10)
                    }
                    .frame(height: topHeroHeight)

                    Rectangle()
                        .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                        .frame(height: 1)

                    ScrollView(.vertical, showsIndicators: false) {
                        Group {
                            switch localState.step {
                            case 0:
                                step1ModelView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            case 1:
                                step2ShortcutView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            case 2:
                                step3AIOptionalView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            default:
                                step4PermissionsView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            }
                        }
                        .padding(.vertical, spacious ? 22 : 16)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }

                    Rectangle()
                        .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                        .frame(height: 1)

                    footerNav
                        .padding(.vertical, spacious ? 18 : 14)
                }
                .padding(.horizontal, hPad)
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .onAppear {
            hotkeyManager.refreshTrustStatus()
            localState.hasMicPermission = AudioRecorder.hasPermission()
            withAnimation(.easeInOut(duration: 4.5).repeatForever(autoreverses: true)) {
                localState.glowPhase = true
            }
        }
        .onReceive(Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()) { _ in
            let mic = AudioRecorder.hasPermission()
            if mic != localState.hasMicPermission {
                localState.hasMicPermission = mic
            }
            hotkeyManager.refreshTrustStatus()
        }
        .onChange(of: localState.step) { _, newStep in
            if newStep != 1 {
                hotkeyManager.isCapturingShortcut = false
            }
        }
        .onDisappear {
            hotkeyManager.isCapturingShortcut = false
        }
    }

    private func headerSection(spacious: Bool, windowHeight: CGFloat) -> some View {
        let logoScale: CGFloat = windowHeight >= 660 ? 1.32 : (spacious ? 1.18 : 1.04)
        let titleSize: CGFloat = windowHeight >= 660 ? 32 : (spacious ? 28 : 23)
        let subSize: CGFloat = windowHeight >= 660 ? 15 : (spacious ? 14 : 12.5)

        return VStack(spacing: spacious ? 18 : 12) {
            LivingWaveformLogo()
                .scaleEffect(logoScale)
                .padding(.bottom, 4)

            VStack(spacing: 6) {
                Text("Welcome to WhiteDictate")
                    .font(.system(size: titleSize, weight: .bold))
                    .foregroundStyle(primaryText)
                Text("Fast, private live speech-to-text powered by Parakeet.")
                    .font(.system(size: subSize))
                    .foregroundStyle(secondaryText)
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func stepIndicator(spacious: Bool) -> some View {
        let items: [(title: String, icon: String, done: Bool)] = [
            ("Model", "cpu", localState.step > 0 && isStep1Complete),
            ("Shortcut", "command", localState.step > 1 && isStep2Complete),
            ("AI (Optional)", "sparkles", localState.step > 2),
            ("Permissions", "checkmark.shield", isStep4Complete && localState.step == 3),
        ]

        return HStack(spacing: 6) {
            Spacer(minLength: 0)
            ForEach(0..<items.count, id: \.self) { idx in
                let isCurrent = localState.step == idx
                let canJumpBack = idx <= localState.step

                Button {
                    guard canJumpBack else { return }
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        localState.step = idx
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: items[idx].done ? "checkmark.circle.fill" : items[idx].icon)
                            .font(.system(size: spacious ? 12.5 : 11.5, weight: .semibold))
                        Text("\(idx + 1). \(items[idx].title)")
                            .font(.system(size: spacious ? 13 : 12, weight: isCurrent ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(
                        isCurrent ? Color.white : (items[idx].done ? Color(red: 0.25, green: 0.85, blue: 0.50) : secondaryText)
                    )
                    .padding(.horizontal, spacious ? 13 : 10)
                    .padding(.vertical, spacious ? 8 : 6.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(
                                isCurrent
                                    ? LinearGradient(colors: [accentBlue, accentBlue.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing)
                                    : LinearGradient(colors: [cardFill, cardFill], startPoint: .top, endPoint: .bottom)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(isCurrent ? Color.white.opacity(0.25) : cardBorder, lineWidth: 1)
                            )
                    )
                    .shadow(color: isCurrent ? accentBlue.opacity(0.30) : .clear, radius: 8, x: 0, y: 3)
                }
                .buttonStyle(.plain)
                .disabled(!canJumpBack)

                if idx < items.count - 1 {
                    Rectangle()
                        .fill(items[idx].done ? accentBlue.opacity(0.55) : cardBorder)
                        .frame(height: 1.5)
                        .frame(maxWidth: 20)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Step 1: Model

    private func step1ModelView(spacious: Bool) -> some View {
        let featuredIDs = ["parakeet-unified-en-0.6b", "nemotron-labs-unified-asr-0.6b", "moonshine-streaming-small"]
        let models = DictationModelInfo.catalog.filter { featuredIDs.contains($0.id) }

        return VStack(alignment: .leading, spacing: spacious ? 14 : 10) {
            HStack {
                Text("Select a dictation model")
                    .font(.system(size: spacious ? 16 : 14.5, weight: .semibold))
                    .foregroundStyle(primaryText)
                Spacer()
                Button {
                    chooseCustomModel()
                } label: {
                    Label("Browse .gguf…", systemImage: "folder")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(spacious ? .regular : .small)
            }

            VStack(spacing: spacious ? 12 : 9) {
                ForEach(models) { model in
                    let installed = modelManager.isInstalled(model)
                    let active = modelManager.isActive(model)
                    let dl = modelManager.activeDownloads[model.id]

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 7) {
                                Text(model.name)
                                    .font(.system(size: spacious ? 14.5 : 13.5, weight: .semibold))
                                    .foregroundStyle(primaryText)
                                if model.isRecommended {
                                    pill("Recommended", fill: accentBlue.opacity(0.22), text: accentBlue)
                                }
                                if active {
                                    pill("Active", fill: Color.green.opacity(0.22), text: Color(red: 0.25, green: 0.85, blue: 0.50))
                                } else if installed {
                                    pill("Installed", fill: cardFill, text: secondaryText)
                                }
                            }

                            HStack(spacing: 18) {
                                miniPercentBar(label: "Speed", percent: model.speedPercent)
                                miniPercentBar(label: "Accuracy", percent: model.accuracyPercent)
                                HStack(spacing: 5) {
                                    Text("Size")
                                        .font(.system(size: 11))
                                        .foregroundStyle(secondaryText)
                                    Text(model.formattedSize)
                                        .font(.system(size: 11, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(primaryText)
                                }
                            }
                        }

                        Spacer()

                        if let dl {
                            HStack(spacing: 8) {
                                ProgressView(value: dl.fractionCompleted)
                                    .frame(width: 96)
                                    .tint(accentBlue)
                                Button("Cancel") {
                                    modelManager.cancelDownload(id: model.id)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        } else if installed {
                            if !active {
                                Button("Use") {
                                    modelManager.activateModel(model)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(accentBlue)
                                .controlSize(spacious ? .regular : .small)
                            } else {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color(red: 0.25, green: 0.85, blue: 0.50))
                                    .font(.system(size: 19))
                            }
                        } else {
                            Button {
                                modelManager.downloadModel(model)
                            } label: {
                                Label("Install", systemImage: "arrow.down.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accentBlue)
                            .controlSize(spacious ? .regular : .small)
                        }
                    }
                    .padding(spacious ? 16 : 12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(active ? accentBlue.opacity(isDark ? 0.12 : 0.08) : cardFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(active ? accentBlue.opacity(0.65) : cardBorder, lineWidth: active ? 1.4 : 1)
                            )
                    )
                }
            }

            if !isStep1Complete {
                Text("Install or choose a GGUF model to continue.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: - Step 2: Shortcut

    private func step2ShortcutView(spacious: Bool) -> some View {
        VStack(alignment: .leading, spacing: spacious ? 18 : 13) {
            Text("Configure your trigger hotkey")
                .font(.system(size: spacious ? 16 : 14.5, weight: .semibold))
                .foregroundStyle(primaryText)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Trigger Hotkey")
                        .font(.system(size: spacious ? 14 : 13.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("Click the shortcut pill to record any custom key combination")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryText)
                }

                Spacer()

                Button {
                    hotkeyManager.isCapturingShortcut.toggle()
                } label: {
                    Text(
                        hotkeyManager.isCapturingShortcut
                            ? "Press keys… (Esc cancels)"
                            : ShortcutDisplay.format(
                                keyCode: settingsStore.settings.hotkeyKeyCode,
                                modifiers: settingsStore.settings.hotkeyModifiers
                            )
                    )
                    .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(hotkeyManager.isCapturingShortcut ? accentBlue : primaryText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(hotkeyManager.isCapturingShortcut ? accentBlue.opacity(0.22) : cardFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(hotkeyManager.isCapturingShortcut ? accentBlue : cardBorder, lineWidth: 1.2)
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("Click to change hotkey")

                Button("Reset") {
                    hotkeyManager.isCapturingShortcut = false
                    settingsStore.settings.hotkeyKeyCode = UInt16(kVK_ANSI_Q)
                    settingsStore.settings.hotkeyModifiers = AppSettings.defaultModifiers
                }
                .buttonStyle(.bordered)
            }
            .padding(spacious ? 18 : 14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(cardBorder, lineWidth: 1)
                    )
            )

            VStack(alignment: .leading, spacing: 10) {
                Text("Activation Mode")
                    .font(.system(size: spacious ? 14 : 13, weight: .semibold))
                    .foregroundStyle(primaryText)

                HStack(spacing: 12) {
                    ForEach(ActivationMode.allCases) { mode in
                        let selected = settingsStore.settings.activationMode == mode
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                settingsStore.settings.activationMode = mode
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(shortModeTitle(mode))
                                        .font(.system(size: spacious ? 13 : 12.5, weight: .semibold))
                                        .foregroundStyle(primaryText)
                                    Spacer()
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 14))
                                        .foregroundStyle(selected ? accentBlue : secondaryText)
                                }
                                Text(shortModeDesc(mode))
                                    .font(.system(size: 11))
                                    .foregroundStyle(secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(spacious ? 14 : 11)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? accentBlue.opacity(isDark ? 0.18 : 0.12) : cardFill)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(selected ? accentBlue.opacity(0.65) : cardBorder, lineWidth: selected ? 1.3 : 1)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Step 3: AI (Optional)

    private func step3AIOptionalView(spacious: Bool) -> some View {
        let selected = settingsStore.settings.aiProvider
        return VStack(alignment: .leading, spacing: spacious ? 14 : 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add AI Post-Processing (Optional)")
                        .font(.system(size: spacious ? 16 : 14.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("You can skip this now and configure it anytime in the AI tab.")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryText)
                }
                Spacer()
                Button("Skip") {
                    settingsStore.settings.aiProvider = .off
                    settingsStore.settings.appleIntelligenceCleanup = false
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        localState.step = 3
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                aiFeatureTile(icon: "list.bullet.rectangle", title: "Smart Lists & Emails", desc: "Auto-formats spoken lists, paragraphs, and email greetings.")
                aiFeatureTile(icon: "face.smiling", title: "Spoken Emojis", desc: "Converts \"smiley emoji\" or \"thumbs up\" into real emojis.")
                aiFeatureTile(icon: "wand.and.stars", title: "Prompt Engineering", desc: "End with \"prompt it\" to turn rough ideas into ready prompts.")
                aiFeatureTile(icon: "textformat", title: "Custom Words", desc: "Keeps your personal names and technical terms accurate.")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AIProviderKind.allCases) { provider in
                        let active = selected == provider
                        let disabled = (provider == .appleIntelligence && !TextCleanup.isAppleIntelligenceAvailable)
                        Button {
                            selectWelcomeProvider(provider)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: provider.iconName)
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text(provider.displayName)
                                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                            }
                            .foregroundStyle(active ? Color.white : primaryText)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(active ? accentBlue : cardFill)
                                    .overlay(Capsule(style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                            )
                            .opacity(disabled ? 0.45 : 1.0)
                        }
                        .buttonStyle(.plain)
                        .disabled(disabled)
                    }
                }
            }

            if selected.requiresAPIKey {
                HStack(spacing: 8) {
                    SecureField("Paste \(selected.displayName) API key…", text: $localState.aiKeyInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.65))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                        )
                        .onChange(of: localState.aiKeyInput) { _, newValue in
                            secretsStore.setAPIKey(newValue, for: selected)
                            validateWelcomeAPIKey(provider: selected, key: newValue)
                        }

                    switch localState.aiValidation {
                    case .checking:
                        ProgressView().controlSize(.small)
                    case .valid:
                        Label("Valid", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.25, green: 0.85, blue: 0.50))
                    case .invalid:
                        Label("Invalid", systemImage: "xmark.octagon.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.96, green: 0.36, blue: 0.36))
                    case .idle:
                        EmptyView()
                    }
                }
                .onAppear {
                    let saved = secretsStore.apiKey(for: selected)
                    localState.aiKeyInput = saved
                    if !saved.isEmpty && localState.aiValidation == .idle {
                        validateWelcomeAPIKey(provider: selected, key: saved)
                    }
                }
            } else if selected == .local {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("http://localhost:11434/v1", text: $settingsStore.settings.aiLocalBaseURL)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.65))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                            )
                        Button("Ollama") {
                            settingsStore.settings.aiLocalBaseURL = "http://localhost:11434/v1"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button("LM Studio") {
                            settingsStore.settings.aiLocalBaseURL = "http://localhost:1234/v1"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    TextField(
                        "Model ID (e.g. llama3.2)",
                        text: Binding(
                            get: { settingsStore.settings.selectedModel(for: .local) },
                            set: { settingsStore.settings.aiModelByProvider[AIProviderKind.local.rawValue] = $0 }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.65))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                    )
                }
            }
        }
    }

    private func aiFeatureTile(icon: String, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(accentBlue)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accentBlue.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(primaryText)
                Text(desc)
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(cardFill)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
        )
    }

    private func selectWelcomeProvider(_ provider: AIProviderKind) {
        localState.aiValidationTask?.cancel()
        settingsStore.settings.aiProvider = provider
        settingsStore.settings.appleIntelligenceCleanup = (provider == .appleIntelligence)
        let saved = secretsStore.apiKey(for: provider)
        localState.aiKeyInput = saved
        localState.aiValidation = .idle
        if provider.requiresAPIKey && !saved.isEmpty {
            validateWelcomeAPIKey(provider: provider, key: saved)
        }
    }

    private func validateWelcomeAPIKey(provider: AIProviderKind, key: String) {
        localState.aiValidationTask?.cancel()
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            localState.aiValidation = .idle
            return
        }
        localState.aiValidation = .checking
        localState.aiValidationTask = Task {
            try? await Task.sleep(nanoseconds: 650_000_000)
            if Task.isCancelled { return }
            let outcome = await AIPostProcessor.validateAPIKeyAndFetchModels(
                provider: provider,
                apiKey: trimmed,
                localBaseURL: settingsStore.settings.aiLocalBaseURL
            )
            if Task.isCancelled { return }
            await MainActor.run {
                if secretsStore.apiKey(for: provider) == trimmed {
                    localState.aiValidation = outcome.state
                    if !outcome.models.isEmpty {
                        secretsStore.discoveredModelsByProvider[provider] = outcome.models
                        if provider == .google {
                            let current = settingsStore.settings.selectedModel(for: .google)
                            if !outcome.models.contains(current),
                               let best = AIPostProcessor.preferredGoogleModel(from: outcome.models) {
                                settingsStore.settings.aiModelByProvider[AIProviderKind.google.rawValue] = best
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Step 4: Permissions

    private func step4PermissionsView(spacious: Bool) -> some View {
        VStack(alignment: .leading, spacing: spacious ? 16 : 12) {
            Text("Enable macOS Permissions")
                .font(.system(size: spacious ? 16 : 14.5, weight: .semibold))
                .foregroundStyle(primaryText)

            permissionCard(
                icon: "mic.fill",
                title: "Microphone Access",
                subtitle: "Captures your voice locally on your Mac.",
                granted: localState.hasMicPermission,
                actionTitle: "Grant Access",
                spacious: spacious
            ) {
                AudioRecorder.requestPermission { granted in
                    localState.hasMicPermission = granted
                    if !granted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }

            permissionCard(
                icon: "keyboard",
                title: "Accessibility Access",
                subtitle: "Enables the global \(ShortcutDisplay.format(keyCode: settingsStore.settings.hotkeyKeyCode, modifiers: settingsStore.settings.hotkeyModifiers)) hotkey and Cmd+V auto-paste.",
                granted: hotkeyManager.isAccessibilityTrusted,
                actionTitle: "Enable Access",
                spacious: spacious
            ) {
                hotkeyManager.promptForAccessibility()
            }

            if !isStep4Complete {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(accentBlue)
                    Text("Enable both Microphone and Accessibility permissions to finish setup.")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryText)
                }
                .padding(.top, 4)
            }
        }
    }

    private func permissionCard(
        icon: String,
        title: String,
        subtitle: String,
        granted: Bool,
        actionTitle: String,
        spacious: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(granted ? Color(red: 0.25, green: 0.85, blue: 0.50) : accentBlue)
                .frame(width: 38, height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(granted ? Color.green.opacity(0.14) : accentBlue.opacity(0.14))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: spacious ? 14 : 13.5, weight: .semibold))
                    .foregroundStyle(primaryText)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryText)
            }

            Spacer()

            if granted {
                Label("Enabled", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.25, green: 0.85, blue: 0.50))
            } else {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(accentBlue)
                    .controlSize(spacious ? .regular : .small)
            }
        }
        .padding(spacious ? 18 : 14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(granted ? Color.green.opacity(0.35) : cardBorder, lineWidth: 1)
                )
        )
    }

    private var footerNav: some View {
        HStack {
            if localState.step > 0 {
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        localState.step -= 1
                    }
                } label: {
                    Label("Back", systemImage: "chevron.left")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.bordered)
            }

            Spacer()

            if localState.step < 3 {
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        localState.step += 1
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text("Continue")
                        Image(systemName: "chevron.right")
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentBlue)
                .disabled(!canAdvanceCurrentStep)
            } else {
                Button {
                    settingsStore.settings.hasCompletedOnboarding = true
                    onFinish()
                } label: {
                    Label("Get Started", systemImage: "sparkles")
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentBlue)
                .disabled(!canAdvanceCurrentStep)
            }
        }
    }

    private func miniPercentBar(label: String, percent: Int) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(secondaryText)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(secondaryText.opacity(0.22))
                    .frame(width: 52, height: 5)
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(accentBlue)
                    .frame(width: 52.0 * CGFloat(percent) / 100.0, height: 5)
            }
            Text("\(percent)%")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(primaryText)
        }
    }

    private func pill(_ title: String, fill: Color, text: Color) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(text)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule(style: .continuous).fill(fill))
    }

    private func shortModeTitle(_ mode: ActivationMode) -> String {
        switch mode {
        case .holdOrToggle: return "Smart Hold / Tap"
        case .holdOnly: return "Hold to Speak"
        case .toggleOnly: return "Tap to Toggle"
        }
    }

    private func shortModeDesc(_ mode: ActivationMode) -> String {
        switch mode {
        case .holdOrToggle: return "Tap to toggle or hold >300ms."
        case .holdOnly: return "Release key to finish."
        case .toggleOnly: return "Press once to start & stop."
        }
    }

    private func chooseCustomModel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "gguf") ?? .data]
        if panel.runModal() == .OK, let url = panel.url {
            modelManager.activateCustomFile(url)
        }
    }
}
