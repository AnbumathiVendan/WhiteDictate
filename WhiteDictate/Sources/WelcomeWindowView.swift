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
    @Published var notetakerFolderNotice: String?
    @Published var showPrivacySheet: Bool = false
    @Published var shortcutTestText: String = ""
    var aiValidationTask: Task<Void, Never>?
}

struct LivingWaveformLogo: View {
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !appearsActive)) { context in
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
    @ObservedObject var notetakerManager: NotetakerManager
    @ObservedObject var localState: WelcomeLocalState
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.appearsActive) private var appearsActive

    let onFinish: () -> Void

    private let lastStepIndex = 5

    private var isDark: Bool {
        ThemePalette.resolveIsDark(theme: settingsStore.settings.theme, systemColorScheme: systemColorScheme)
    }

    private var primaryText: Color {
        isDark ? Color.white.opacity(0.96) : Color(white: 0.08)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.60) : Color(white: 0.34)
    }

    private var monoAccentFill: Color {
        isDark ? Color.white : Color(white: 0.10)
    }

    private var monoAccentForeground: Color {
        isDark ? Color.black : Color.white
    }

    private var cardFill: Color {
        isDark ? Color.white.opacity(0.055) : Color.white.opacity(0.66)
    }

    private var cardBorder: Color {
        isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.09)
    }

    private var isStep0Complete: Bool {
        settingsStore.settings.hasAcceptedPrivacyPolicy
    }

    private var isStep1Complete: Bool {
        modelManager.activeModelDisplayName != "No model installed"
    }

    private var isStep2Complete: Bool {
        hotkeyManager.captureTarget != .dictation
    }

    private var isStep5Complete: Bool {
        localState.hasMicPermission && hotkeyManager.isAccessibilityTrusted
    }

    private var canAdvanceCurrentStep: Bool {
        switch localState.step {
        case 0: return isStep0Complete
        case 1: return isStep1Complete
        case 2: return isStep2Complete
        case 3: return hotkeyManager.captureTarget != .aiDictation
        case 4: return hotkeyManager.captureTarget != .notetaker
        default: return isStep5Complete
        }
    }

    private var notesFolderValidation: (valid: Bool, message: String) {
        let raw = settingsStore.settings.notetakerFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            return (false, "No folder chosen yet. Pick a folder now or configure later in Notetaker.")
        }
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: raw, isDirectory: &isDir)
        if !exists || !isDir.boolValue {
            return (false, "Selected folder does not exist. Choose a valid directory.")
        }
        if !FileManager.default.isWritableFile(atPath: raw) {
            return (false, "Selected folder is not writable. Choose another location.")
        }
        return (true, raw)
    }

    var body: some View {
        GeometryReader { geo in
            let hPad = max(28, min(68, geo.size.width * 0.06))
            let spacious = geo.size.height >= 640
            let topHeroHeight = max(200, (geo.size.height - 28) * (2.6 / 7.0))

            ZStack {
                // Clean white/black/neutral frosted monochrome backdrop (zero blue tint)
                ZStack {
                    RoundedRectangle(cornerRadius: 0)
                        .fill(
                            LinearGradient(
                                colors: isDark
                                    ? [Color(white: 0.05).opacity(0.72), Color(white: 0.02).opacity(0.84)]
                                    : [Color.white.opacity(0.86), Color(white: 0.94).opacity(0.76)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    Circle()
                        .fill(isDark ? Color.white.opacity(0.06) : Color.white.opacity(0.90))
                        .frame(width: max(320, geo.size.width * 0.44), height: max(320, geo.size.width * 0.44))
                        .blur(radius: 90)
                        .offset(
                            x: localState.glowPhase ? -geo.size.width * 0.22 : -geo.size.width * 0.14,
                            y: localState.glowPhase ? -geo.size.height * 0.20 : -geo.size.height * 0.12
                        )

                    Circle()
                        .fill(isDark ? Color(white: 0.35).opacity(0.10) : Color.black.opacity(0.04))
                        .frame(width: max(340, geo.size.width * 0.46), height: max(340, geo.size.width * 0.46))
                        .blur(radius: 100)
                        .offset(
                            x: localState.glowPhase ? geo.size.width * 0.22 : geo.size.width * 0.14,
                            y: localState.glowPhase ? geo.size.height * 0.20 : geo.size.height * 0.12
                        )
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)

                VStack(spacing: 0) {
                    Color.clear.frame(height: 28)

                    VStack(spacing: 0) {
                        Spacer(minLength: 6)
                        headerSection(spacious: spacious, windowHeight: geo.size.height)
                        Spacer(minLength: 12)
                        stepIndicator(spacious: spacious)
                        Spacer(minLength: 8)
                    }
                    .frame(height: topHeroHeight)

                    Rectangle()
                        .fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
                        .frame(height: 1)

                    ScrollView(.vertical, showsIndicators: false) {
                        Group {
                            switch localState.step {
                            case 0:
                                step0PrivacyConsentView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            case 1:
                                step1ModelView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            case 2:
                                step2ShortcutView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            case 3:
                                step3AIOptionalView(spacious: spacious, availableWidth: geo.size.width - (hPad * 2))
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            case 4:
                                step4NotetakerOptionalView(spacious: spacious, availableWidth: geo.size.width - (hPad * 2))
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            default:
                                step5PermissionsView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            }
                        }
                        .padding(.vertical, spacious ? 20 : 14)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }

                    Rectangle()
                        .fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
                        .frame(height: 1)

                    footerNav
                        .padding(.vertical, spacious ? 16 : 12)
                }
                .padding(.horizontal, hPad)
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .tint(monoAccentFill)
        .onAppear {
            hotkeyManager.refreshTrustStatus()
            localState.hasMicPermission = AudioRecorder.hasPermission()
            if appearsActive {
                withAnimation(.easeInOut(duration: 4.5).repeatForever(autoreverses: true)) {
                    localState.glowPhase = true
                }
            }
        }
        .onChange(of: appearsActive) { _, active in
            if active {
                withAnimation(.easeInOut(duration: 4.5).repeatForever(autoreverses: true)) {
                    localState.glowPhase = true
                }
            } else {
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    localState.glowPhase = false
                }
            }
        }
        .onDisappear {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                localState.glowPhase = false
            }
        }
        .onReceive(Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()) { _ in
            guard appearsActive else { return }
            let mic = AudioRecorder.hasPermission()
            if mic != localState.hasMicPermission {
                localState.hasMicPermission = mic
            }
            hotkeyManager.refreshTrustStatus()
        }
        .onChange(of: localState.step) { _, _ in
            hotkeyManager.captureTarget = nil
            settingsStore.clearShortcutConflict()
        }
        .onDisappear {
            hotkeyManager.captureTarget = nil
            settingsStore.clearShortcutConflict()
        }
        .sheet(isPresented: $localState.showPrivacySheet) {
            PrivacyPolicySheetView(
                isDark: isDark,
                acceptedAt: settingsStore.settings.privacyAcceptedAt
            ) {
                localState.showPrivacySheet = false
            }
        }
    }

    private func headerSection(spacious: Bool, windowHeight: CGFloat) -> some View {
        let logoScale: CGFloat = windowHeight >= 660 ? 1.24 : (spacious ? 1.12 : 1.0)
        let titleSize: CGFloat = windowHeight >= 660 ? 30 : (spacious ? 26 : 22)
        let subSize: CGFloat = windowHeight >= 660 ? 14.5 : (spacious ? 13.5 : 12)

        return VStack(spacing: spacious ? 14 : 10) {
            LivingWaveformLogo()
                .scaleEffect(logoScale)
                .padding(.bottom, 2)

            VStack(spacing: 5) {
                Text("Welcome to WhiteDictate")
                    .font(.system(size: titleSize, weight: .bold))
                    .foregroundStyle(primaryText)
                Text("Fast, private live speech-to-text powered by a local model.")
                    .font(.system(size: subSize))
                    .foregroundStyle(secondaryText)
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func stepIndicator(spacious: Bool) -> some View {
        let items: [(title: String, icon: String, done: Bool)] = [
            ("Privacy", "lock.shield", localState.step > 0 && isStep0Complete),
            ("Model", "cpu", localState.step > 1 && isStep1Complete),
            ("Shortcut", "command", localState.step > 2 && isStep2Complete),
            ("AI", "sparkles", localState.step > 3),
            ("Notetaker", "note.text", localState.step > 4),
            ("Permissions", "checkmark.shield", isStep5Complete && localState.step == 5),
        ]

        return HStack(spacing: 5) {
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
                            .font(.system(size: spacious ? 12 : 11, weight: .semibold))
                        Text("\(idx + 1). \(items[idx].title)")
                            .font(.system(size: spacious ? 12.5 : 11.5, weight: isCurrent ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(
                        isCurrent
                            ? monoAccentForeground
                            : (items[idx].done ? primaryText : secondaryText)
                    )
                    .padding(.horizontal, spacious ? 11 : 9)
                    .padding(.vertical, spacious ? 7 : 5.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isCurrent ? monoAccentFill : cardFill)
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(isCurrent ? monoAccentFill : cardBorder, lineWidth: 1)
                            )
                    )
                    .shadow(color: isCurrent ? Color.black.opacity(isDark ? 0.35 : 0.12) : .clear, radius: 6, x: 0, y: 2)
                }
                .buttonStyle(.plain)
                .disabled(!canJumpBack)

                if idx < items.count - 1 {
                    Rectangle()
                        .fill(items[idx].done ? primaryText.opacity(0.35) : cardBorder)
                        .frame(height: 1.2)
                        .frame(maxWidth: 14)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Step 0: Privacy & Consent

    private func step0PrivacyConsentView(spacious: Bool) -> some View {
        let accepted = settingsStore.settings.hasAcceptedPrivacyPolicy
        let items: [FeatureCardItem] = [
            FeatureCardItem(
                id: "privacy_local",
                icon: "lock.shield.fill",
                shape: .circle,
                title: "On-Device by Default",
                description: "Audio stays on your Mac with local models. History, recordings, and notes are saved locally with no analytics or accounts.",
                example: nil
            ),
            FeatureCardItem(
                id: "privacy_cloud",
                icon: "network",
                shape: .hexagon,
                title: "Opt-In Cloud AI & Speech",
                description: "Text (plus optional cursor context) is sent over HTTPS only if you enable a Cloud AI key or select Apple Built-in Speech.",
                example: nil
            ),
            FeatureCardItem(
                id: "privacy_keys",
                icon: "key.fill",
                shape: .diamond,
                title: "Keys & Password Safety",
                description: "API keys are AES-GCM encrypted locally in secrets.json (0600). Password fields (AXSecureTextField) are always ignored.",
                example: nil
            ),
            FeatureCardItem(
                id: "privacy_risks",
                icon: "exclamationmark.triangle.fill",
                shape: .capsule,
                title: "Risks & MIT License Terms",
                description: "Speech/AI output can make mistakes—always verify critical text. Avoid dictating secrets into Cloud AI. Provided AS-IS.",
                example: nil
            ),
        ]

        return VStack(alignment: .leading, spacing: spacious ? 14 : 11) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Privacy, Security & Terms")
                        .font(.system(size: spacious ? 16 : 14.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("Please review how WhiteDictate protects your data and handles optional cloud features before getting started.")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryText)
                }
                Spacer(minLength: 10)
                Button("Full Privacy Policy…") {
                    localState.showPrivacySheet = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            MonochromeFeatureGrid(items: items, isDark: isDark, columnsCount: 2)

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    let next = !accepted
                    settingsStore.settings.hasAcceptedPrivacyPolicy = next
                    settingsStore.settings.privacyAcceptedAt = next ? Date() : nil
                }
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: accepted ? "checkmark.square.fill" : "square")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(accepted ? primaryText : secondaryText)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("I understand how WhiteDictate handles audio, transcripts, and optional AI keys, and accept the Privacy Notice & MIT Terms.")
                            .font(.system(size: spacious ? 13 : 12, weight: .semibold))
                            .foregroundStyle(primaryText)
                            .multilineTextAlignment(.leading)
                        Text("Required to continue. You can review or delete local data anytime in General → Privacy, Security & Legal.")
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .padding(spacious ? 14 : 11)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(accepted ? (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.05)) : cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(accepted ? primaryText.opacity(0.55) : cardBorder, lineWidth: accepted ? 1.4 : 1)
                        )
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Step 1: Model

    private func step1ModelView(spacious: Bool) -> some View {
        let models = DictationModelInfo.catalog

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

            VStack(spacing: spacious ? 10 : 8) {
                if let primaryModel = models.first {
                    step1CatalogModelRow(primaryModel, spacious: spacious)
                }

                // Built-in macOS Speech as 2nd option right below Parakeet (no download required)
                let appleActive = modelManager.isAppleSpeechActive
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Text("Apple Built-in Speech (macOS)")
                                .font(.system(size: spacious ? 14 : 13, weight: .semibold))
                                .foregroundStyle(primaryText)
                            pill("No Download", fill: cardFill, text: secondaryText)
                            pill("Multilingual", fill: cardFill, text: secondaryText)
                            if appleActive {
                                pill("Active", fill: monoAccentFill, text: monoAccentForeground)
                            }
                        }
                        Text("Uses macOS built-in speech recognizer. Zero disk space used.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryText)
                    }

                    Spacer()

                    if appleActive {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(primaryText)
                            .font(.system(size: 19))
                    } else {
                        Button("Use Built-in") {
                            modelManager.activateAppleSpeech()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(spacious ? .regular : .small)
                    }
                }
                .padding(spacious ? 14 : 11)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(appleActive ? (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.05)) : cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(appleActive ? primaryText.opacity(0.55) : cardBorder, lineWidth: appleActive ? 1.4 : 1)
                        )
                )

                ForEach(Array(models.dropFirst())) { model in
                    step1CatalogModelRow(model, spacious: spacious)
                }
            }

            if modelManager.isActiveModelMultilingual {
                HStack(spacing: 12) {
                    MonochromeBadgeShape(shape: .circle, icon: "globe", isDark: isDark, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dictation Language")
                            .font(.system(size: spacious ? 13.5 : 12.5, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("Choose Auto-Detect or pin a spoken language for this multilingual model.")
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                    }
                    Spacer()
                    Picker("", selection: $settingsStore.settings.dictationLanguageCode) {
                        ForEach(DictationLanguageOption.presets) { lang in
                            Text(lang.name).tag(lang.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
                .padding(spacious ? 14 : 11)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(cardFill)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                )
            }

            if !isStep1Complete {
                Text("Install a model, choose Apple Built-in Speech, or browse a .gguf file to continue.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 12) {
                MonochromeBadgeShape(shape: .diamond, icon: "paintbrush.fill", isDark: isDark, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Appearance Theme")
                        .font(.system(size: spacious ? 13.5 : 12.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("Pick System, Light, or Dark mode—you can toggle Light/Dark anytime from the titlebar.")
                        .font(.system(size: 11))
                        .foregroundStyle(secondaryText)
                }
                Spacer()
                Picker("", selection: $settingsStore.settings.theme) {
                    ForEach(AppTheme.allCases) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
            }
            .padding(spacious ? 14 : 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
            )
        }
    }

    @ViewBuilder
    private func step1CatalogModelRow(_ model: DictationModelInfo, spacious: Bool) -> some View {
        let installed = modelManager.isInstalled(model)
        let active = modelManager.isActive(model)
        let dl = modelManager.activeDownloads[model.id]

        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Text(model.name)
                        .font(.system(size: spacious ? 14 : 13, weight: .semibold))
                        .foregroundStyle(primaryText)
                    if model.isRecommended {
                        pill("Recommended", fill: isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), text: primaryText)
                    }
                    pill(model.languageSummary, fill: cardFill, text: secondaryText)
                    if active {
                        pill("Active", fill: monoAccentFill, text: monoAccentForeground)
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
                        .tint(primaryText)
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
                    .tint(monoAccentFill)
                    .foregroundStyle(monoAccentForeground)
                    .controlSize(spacious ? .regular : .small)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(primaryText)
                        .font(.system(size: 19))
                }
            } else {
                Button {
                    modelManager.downloadModel(model)
                } label: {
                    Label("Install", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(monoAccentFill)
                .foregroundStyle(monoAccentForeground)
                .controlSize(spacious ? .regular : .small)
            }
        }
        .padding(spacious ? 14 : 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(active ? (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.05)) : cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(active ? primaryText.opacity(0.55) : cardBorder, lineWidth: active ? 1.4 : 1)
                )
        )
    }

    // MARK: - Step 2: Normal Dictation Shortcut

    private func step2ShortcutView(spacious: Bool) -> some View {
        VStack(alignment: .leading, spacing: spacious ? 16 : 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Configure Normal Dictation Hotkey")
                    .font(.system(size: spacious ? 16 : 14.5, weight: .semibold))
                    .foregroundStyle(primaryText)
                Text("Normal Dictation converts your speech directly into text without sending it to AI, preserving your exact wording.")
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryText)
            }

            ShortcutCaptureRow(
                settingsStore: settingsStore,
                hotkeyManager: hotkeyManager,
                target: .dictation,
                title: "Normal Dictation Shortcut (No AI)",
                subtitle: "Default is ⌥Q. You can customize an AI-enhanced shortcut on the next step.",
                isDark: isDark,
                monochrome: true
            )
            .padding(spacious ? 16 : 13)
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
                                    Text(mode.shortName)
                                        .font(.system(size: spacious ? 13 : 12.5, weight: .semibold))
                                        .foregroundStyle(primaryText)
                                    Spacer()
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 14))
                                        .foregroundStyle(selected ? primaryText : secondaryText)
                                }
                                Text(mode.explanation)
                                    .font(.system(size: 11))
                                    .foregroundStyle(secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(spacious ? 13 : 11)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? (isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.055)) : cardFill)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(selected ? primaryText.opacity(0.60) : cardBorder, lineWidth: selected ? 1.3 : 1)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Model Unload Timing")
                            .font(.system(size: spacious ? 14 : 13, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text(settingsStore.settings.modelKeepAlivePolicy.explanation)
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Picker("", selection: $settingsStore.settings.modelKeepAlivePolicy) {
                        ForEach(ModelKeepAlivePolicy.allCases) { policy in
                            Text(policy.shortName).tag(policy)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
            }
            .padding(spacious ? 15 : 12)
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

    // MARK: - Step 3: AI (Optional)

    private func step3AIOptionalView(spacious: Bool, availableWidth: CGFloat) -> some View {
        let selected = settingsStore.settings.aiProvider

        return VStack(alignment: .leading, spacing: spacious ? 14 : 11) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("AI-Enhanced Dictation (Optional)")
                        .font(.system(size: spacious ? 16 : 14.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("Use a dedicated shortcut (\(ShortcutDisplay.format(keyCode: settingsStore.settings.aiHotkeyKeyCode, modifiers: settingsStore.settings.aiHotkeyModifiers))) whenever you want AI cleanup. Normal dictation stays untouched.")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryText)
                }
                Spacer(minLength: 10)
                Button("Skip for now") {
                    settingsStore.settings.aiProvider = .off
                    settingsStore.settings.appleIntelligenceCleanup = false
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        localState.step = 4
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            ShortcutCaptureRow(
                settingsStore: settingsStore,
                hotkeyManager: hotkeyManager,
                target: .aiDictation,
                title: "AI-Enhanced Dictation Hotkey",
                subtitle: "Default is ⇧⌥Q. Transcribes speech, then formats grammar, emails, lists, and prompts via AI.",
                isDark: isDark,
                monochrome: true
            )
            .padding(13)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
            )

            VStack(alignment: .leading, spacing: 9) {
                Text("Select AI Provider (Optional)")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(primaryText)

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
                                .foregroundStyle(active ? monoAccentForeground : primaryText)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(active ? monoAccentFill : cardFill)
                                        .overlay(Capsule(style: .continuous).strokeBorder(active ? monoAccentFill : cardBorder, lineWidth: 1))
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
                                    .fill(isDark ? Color.black.opacity(0.30) : Color.white.opacity(0.75))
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
                                .foregroundStyle(Color(red: 0.22, green: 0.78, blue: 0.45))
                        case .invalid:
                            Label("Invalid", systemImage: "xmark.octagon.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color(red: 0.90, green: 0.30, blue: 0.30))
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
                                        .fill(isDark ? Color.black.opacity(0.30) : Color.white.opacity(0.75))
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
                                .fill(isDark ? Color.black.opacity(0.30) : Color.white.opacity(0.75))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                        )
                    }
                }
            }

            MonochromeFeatureGrid(
                items: FeatureCardItem.aiCapabilities,
                isDark: isDark,
                columnsCount: 2
            )
        }
    }

    // MARK: - Step 4: Notetaker (Optional)

    private func step4NotetakerOptionalView(spacious: Bool, availableWidth: CGFloat) -> some View {
        let validation = notesFolderValidation

        return VStack(alignment: .leading, spacing: spacious ? 14 : 11) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Notetaker Setup (Optional)")
                        .font(.system(size: spacious ? 16 : 14.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("Capture voice notes directly to Markdown (.md) files and review before saving. You can skip and configure this anytime.")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryText)
                }
                Spacer(minLength: 10)
                Button("Skip for now") {
                    localState.notetakerFolderNotice = nil
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        localState.step = 5
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 12) {
                ShortcutCaptureRow(
                    settingsStore: settingsStore,
                    hotkeyManager: hotkeyManager,
                    target: .notetaker,
                    title: "Notetaker Hotkey",
                    subtitle: "Why needed: launches voice note recording from anywhere without overwriting your clipboard.",
                    isDark: isDark,
                    monochrome: true
                )

                Divider().opacity(0.25)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notetaker Trigger Mode")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text(settingsStore.settings.notetakerActivationMode.explanation)
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                    }
                    Spacer()
                    Picker("", selection: $settingsStore.settings.notetakerActivationMode) {
                        ForEach(ActivationMode.allCases) { mode in
                            Text(mode.shortName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                }
            }
            .padding(13)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
            )

            HStack(spacing: 12) {
                MonochromeBadgeShape(
                    shape: .hexagon,
                    icon: validation.valid ? "folder.fill" : "folder.badge.questionmark",
                    isDark: isDark,
                    size: 34
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Notes Storage Location")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(primaryText)
                        if validation.valid {
                            Label("Verified", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color(red: 0.22, green: 0.78, blue: 0.45))
                        }
                    }
                    Text("Why needed: tells WhiteDictate where to save your reviewed .md notes on disk.")
                        .font(.system(size: 11))
                        .foregroundStyle(secondaryText)
                    Text(validation.message)
                        .font(.system(size: 11, weight: validation.valid ? .medium : .regular))
                        .foregroundStyle(validation.valid ? primaryText.opacity(0.82) : secondaryText)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                if validation.valid {
                    Button("Clear") {
                        settingsStore.settings.notetakerFolderPath = ""
                        notetakerManager.reloadNotes()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button(validation.valid ? "Change Folder…" : "Choose Folder…") {
                    if let selected = notetakerManager.ensureFolderSelected(forcePrompt: true) {
                        if !FileManager.default.isWritableFile(atPath: selected.path) {
                            localState.notetakerFolderNotice = "That folder is read-only. Pick a writable folder."
                        } else {
                            localState.notetakerFolderNotice = nil
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(monoAccentFill)
                .foregroundStyle(monoAccentForeground)
                .controlSize(.small)
            }
            .padding(13)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
            )

            if let err = localState.notetakerFolderNotice {
                Text(err)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
            }

            MonochromeFeatureGrid(
                items: FeatureCardItem.notetakerCapabilities,
                isDark: isDark,
                columnsCount: 2
            )
        }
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

    // MARK: - Step 5: Permissions

    private func step5PermissionsView(spacious: Bool) -> some View {
        let normalKey = ShortcutDisplay.format(keyCode: settingsStore.settings.hotkeyKeyCode, modifiers: settingsStore.settings.hotkeyModifiers)
        let aiKey = ShortcutDisplay.format(keyCode: settingsStore.settings.aiHotkeyKeyCode, modifiers: settingsStore.settings.aiHotkeyModifiers)
        let noteKey = ShortcutDisplay.format(keyCode: settingsStore.settings.notetakerHotkeyKeyCode, modifiers: settingsStore.settings.notetakerHotkeyModifiers)

        return VStack(alignment: .leading, spacing: spacious ? 16 : 12) {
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
                subtitle: "Enables global hotkeys (\(normalKey), \(aiKey), \(noteKey)) and Cmd+V auto-paste.",
                granted: hotkeyManager.isAccessibilityTrusted,
                actionTitle: "Enable Access",
                spacious: spacious
            ) {
                hotkeyManager.promptForAccessibility()
            }

            if !isStep5Complete {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(primaryText)
                    Text("Enable both Microphone and Accessibility permissions to finish setup.")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryText)
                }
                .padding(.top, 4)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Test Your Shortcut", systemImage: "waveform.and.mic")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Spacer()
                        if !localState.shortcutTestText.isEmpty {
                            Button("Clear") {
                                localState.shortcutTestText = ""
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(secondaryText)
                        }
                    }

                    Text("Click inside the box below and press \(normalKey) (or \(aiKey)) to try live dictation right here.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)

                    ZStack(alignment: .topLeading) {
                        if localState.shortcutTestText.isEmpty {
                            Text("Click here, press \(normalKey), and speak a sentence…")
                                .font(.system(size: 12.5))
                                .foregroundStyle(secondaryText.opacity(0.65))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $localState.shortcutTestText)
                            .font(.system(size: 12.5))
                            .scrollContentBackground(.hidden)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(height: 68)
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(isDark ? Color.black.opacity(0.30) : Color.white.opacity(0.75))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                    )
                }
                .padding(spacious ? 16 : 13)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(cardFill)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                )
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
            if granted {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(red: 0.22, green: 0.78, blue: 0.45))
                    .frame(width: 38, height: 38)
                    .background(
                        Circle()
                            .fill(Color.green.opacity(0.14))
                    )
            } else {
                MonochromeBadgeShape(
                    shape: icon == "mic.fill" ? .circle : .capsule,
                    icon: icon,
                    isDark: isDark,
                    size: 36
                )
            }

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
                    .foregroundStyle(Color(red: 0.22, green: 0.78, blue: 0.45))
            } else {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(monoAccentFill)
                    .foregroundStyle(monoAccentForeground)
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

            if localState.step < lastStepIndex {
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
                .tint(monoAccentFill)
                .foregroundStyle(monoAccentForeground)
                .disabled(!canAdvanceCurrentStep)
            } else {
                Button {
                    settingsStore.settings.hasCompletedOnboarding = true
                    onFinish()
                } label: {
                    Label("Get Started", systemImage: "checkmark")
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(monoAccentFill)
                .foregroundStyle(monoAccentForeground)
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
                    .fill(primaryText)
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
