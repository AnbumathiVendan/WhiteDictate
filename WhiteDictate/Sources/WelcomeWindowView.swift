import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class WelcomeLocalState: ObservableObject {
    @Published var step: Int = 0
    @Published var hasMicPermission: Bool = AudioRecorder.hasPermission()
    @Published var hasScreenAudioPermission: Bool = SystemAudioRecorder.hasScreenAudioPermission()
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
    var primaryColor: Color = Color(red: 0.22, green: 0.56, blue: 1.0)
    var secondaryColor: Color = Color(red: 0.66, green: 0.34, blue: 0.95)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !appearsActive)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let baseHeights: [CGFloat] = [7, 13, 19, 23, 19, 13, 7]

            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                primaryColor.opacity(0.95),
                                secondaryColor.opacity(0.92),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 50, height: 50)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.55), Color.white.opacity(0.18)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.2
                            )
                    )
                    .shadow(color: primaryColor.opacity(0.35), radius: 14, x: 0, y: 6)

                HStack(spacing: 2.5) {
                    ForEach(0..<7, id: \.self) { idx in
                        let wave = 0.72 + 0.28 * sin(t * 3.2 + Double(idx) * 0.75)
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.96))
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

    private let lastStepIndex = 6

    private var isDark: Bool {
        ThemePalette.resolveIsDark(theme: settingsStore.settings.theme, systemColorScheme: systemColorScheme)
    }

    private var primaryText: Color {
        isDark ? Color.white.opacity(0.96) : Color(white: 0.08)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.62) : Color(white: 0.34)
    }

    private var cardFill: Color {
        isDark ? Color.white.opacity(0.055) : Color.white.opacity(0.72)
    }

    private var cardBorder: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.09)
    }

    private var stepAccent: Color {
        switch localState.step {
        case 0: return Color(red: 0.08, green: 0.72, blue: 0.65) // Teal — Privacy
        case 1: return Color(red: 0.39, green: 0.40, blue: 0.95) // Indigo — Models
        case 2: return Color(red: 0.22, green: 0.56, blue: 1.00) // Electric Blue — Dictation
        case 3: return Color(red: 0.66, green: 0.34, blue: 0.96) // Violet — AI
        case 4: return Color(red: 0.09, green: 0.72, blue: 0.48) // Emerald — Meetings & Audio
        case 5: return Color(red: 0.96, green: 0.58, blue: 0.14) // Amber — Notetaker & Organization
        default: return Color(red: 0.16, green: 0.76, blue: 0.44) // Green — Ready
        }
    }

    private var stepSecondaryAccent: Color {
        switch localState.step {
        case 0: return Color(red: 0.18, green: 0.56, blue: 0.96)
        case 1: return Color(red: 0.64, green: 0.36, blue: 0.96)
        case 2: return Color(red: 0.08, green: 0.80, blue: 0.88)
        case 3: return Color(red: 0.92, green: 0.36, blue: 0.64)
        case 4: return Color(red: 0.10, green: 0.78, blue: 0.82)
        case 5: return Color(red: 0.94, green: 0.36, blue: 0.32)
        default: return Color(red: 0.14, green: 0.72, blue: 0.88)
        }
    }

    private var accentForeground: Color {
        Color.white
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

    private var isStep6Complete: Bool {
        localState.hasMicPermission && hotkeyManager.isAccessibilityTrusted
    }

    private var canAdvanceCurrentStep: Bool {
        switch localState.step {
        case 0: return isStep0Complete
        case 1: return isStep1Complete
        case 2: return isStep2Complete
        case 3: return hotkeyManager.captureTarget != .aiDictation
        case 4: return true
        case 5: return hotkeyManager.captureTarget != .notetaker
        default: return isStep6Complete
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
            let hPad = max(28, min(64, geo.size.width * 0.055))
            let spacious = geo.size.height >= 640
            let topHeroHeight = max(190, (geo.size.height - 28) * (2.45 / 7.0))

            ZStack {
                // Rich colorful ambient frosted backdrop shifting per step
                ZStack {
                    RoundedRectangle(cornerRadius: 0)
                        .fill(
                            LinearGradient(
                                colors: isDark
                                    ? [Color(white: 0.05).opacity(0.80), Color(white: 0.025).opacity(0.90)]
                                    : [Color.white.opacity(0.90), Color(red: 0.95, green: 0.97, blue: 1.0).opacity(0.84)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    Circle()
                        .fill(stepAccent.opacity(isDark ? 0.22 : 0.16))
                        .frame(width: max(320, geo.size.width * 0.44), height: max(320, geo.size.width * 0.44))
                        .blur(radius: 95)
                        .offset(
                            x: localState.glowPhase ? -geo.size.width * 0.24 : -geo.size.width * 0.14,
                            y: localState.glowPhase ? -geo.size.height * 0.22 : -geo.size.height * 0.12
                        )

                    Circle()
                        .fill(stepSecondaryAccent.opacity(isDark ? 0.18 : 0.13))
                        .frame(width: max(340, geo.size.width * 0.46), height: max(340, geo.size.width * 0.46))
                        .blur(radius: 105)
                        .offset(
                            x: localState.glowPhase ? geo.size.width * 0.24 : geo.size.width * 0.14,
                            y: localState.glowPhase ? geo.size.height * 0.22 : geo.size.height * 0.12
                        )
                }
                .animation(.easeInOut(duration: 0.45), value: localState.step)
                .ignoresSafeArea()
                .allowsHitTesting(false)

                VStack(spacing: 0) {
                    Color.clear.frame(height: 26)

                    VStack(spacing: 0) {
                        Spacer(minLength: 4)
                        headerSection(spacious: spacious, windowHeight: geo.size.height)
                        Spacer(minLength: 10)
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
                                step2DictationAndStyleView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            case 3:
                                step3AIOptionalView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            case 4:
                                step4MeetingsOptionalView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            case 5:
                                step5NotetakerOptionalView(spacious: spacious)
                                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                            default:
                                step6PermissionsView(spacious: spacious)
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
        .tint(stepAccent)
        .onAppear {
            hotkeyManager.refreshTrustStatus()
            localState.hasMicPermission = AudioRecorder.hasPermission()
            localState.hasScreenAudioPermission = SystemAudioRecorder.hasScreenAudioPermission()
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
            hotkeyManager.captureTarget = nil
            settingsStore.clearShortcutConflict()
        }
        .onReceive(Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()) { _ in
            guard appearsActive else { return }
            let mic = AudioRecorder.hasPermission()
            if mic != localState.hasMicPermission {
                localState.hasMicPermission = mic
            }
            let screenAudio = SystemAudioRecorder.hasScreenAudioPermission()
            if screenAudio != localState.hasScreenAudioPermission {
                localState.hasScreenAudioPermission = screenAudio
            }
            hotkeyManager.refreshTrustStatus()
        }
        .onChange(of: localState.step) { _, _ in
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
        let logoScale: CGFloat = windowHeight >= 660 ? 1.18 : (spacious ? 1.08 : 0.96)
        let titleSize: CGFloat = windowHeight >= 660 ? 28 : (spacious ? 25 : 21)
        let subSize: CGFloat = windowHeight >= 660 ? 14 : (spacious ? 13 : 12)

        return VStack(spacing: spacious ? 12 : 8) {
            LivingWaveformLogo(primaryColor: stepAccent, secondaryColor: stepSecondaryAccent)
                .scaleEffect(logoScale)
                .padding(.bottom, 2)

            VStack(spacing: 4) {
                Text("Welcome to WhiteDictate")
                    .font(.system(size: titleSize, weight: .bold))
                    .foregroundStyle(primaryText)
                Text(headerSubtitle)
                    .font(.system(size: subSize))
                    .foregroundStyle(secondaryText)
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var headerSubtitle: String {
        switch localState.step {
        case 0: return "Private by design — review on-device guarantees & terms."
        case 1: return "Choose a fast local speech engine or Apple Built-in Speech."
        case 2: return "Customize your hotkey, floating popup shape, and accent style."
        case 3: return "Optional AI cleanup, voice translation, and smart app profiles."
        case 4: return "Capture Zoom, Meet, Teams, Discord, speakers, and media files."
        case 5: return "Dictate directly into Markdown notes saved in your local vault."
        default: return "Grant macOS permissions and test live dictation right here."
        }
    }

    private func stepIndicator(spacious: Bool) -> some View {
        let items: [(title: String, icon: String, color: Color, done: Bool)] = [
            ("Privacy", "lock.shield", Color(red: 0.08, green: 0.72, blue: 0.65), localState.step > 0 && isStep0Complete),
            ("Models", "cpu", Color(red: 0.39, green: 0.40, blue: 0.95), localState.step > 1 && isStep1Complete),
            ("Dictation", "command", Color(red: 0.22, green: 0.56, blue: 1.00), localState.step > 2 && isStep2Complete),
            ("AI", "sparkles", Color(red: 0.66, green: 0.34, blue: 0.96), localState.step > 3),
            ("Meetings", "video.fill", Color(red: 0.09, green: 0.72, blue: 0.48), localState.step > 4),
            ("Notetaker", "note.text", Color(red: 0.96, green: 0.58, blue: 0.14), localState.step > 5),
            ("Ready", "checkmark.shield", Color(red: 0.16, green: 0.76, blue: 0.44), isStep6Complete && localState.step == 6),
        ]

        return HStack(spacing: 4) {
            Spacer(minLength: 0)
            ForEach(0..<items.count, id: \.self) { idx in
                let isCurrent = localState.step == idx
                let canJumpBack = idx <= localState.step
                let itemColor = items[idx].color

                Button {
                    guard canJumpBack else { return }
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        localState.step = idx
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: items[idx].done ? "checkmark.circle.fill" : items[idx].icon)
                            .font(.system(size: spacious ? 11.5 : 10.5, weight: .semibold))
                            .foregroundStyle(isCurrent ? .white : (items[idx].done ? itemColor : secondaryText))
                        Text("\(idx + 1). \(items[idx].title)")
                            .font(.system(size: spacious ? 12 : 11, weight: isCurrent ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(
                        isCurrent
                            ? Color.white
                            : (items[idx].done ? primaryText : secondaryText)
                    )
                    .padding(.horizontal, spacious ? 9.5 : 8)
                    .padding(.vertical, spacious ? 6.5 : 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isCurrent ? itemColor : cardFill)
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(isCurrent ? itemColor : (items[idx].done ? itemColor.opacity(0.45) : cardBorder), lineWidth: 1)
                            )
                    )
                    .shadow(color: isCurrent ? itemColor.opacity(0.32) : .clear, radius: 7, x: 0, y: 2)
                }
                .buttonStyle(.plain)
                .disabled(!canJumpBack)

                if idx < items.count - 1 {
                    Rectangle()
                        .fill(items[idx].done ? itemColor.opacity(0.55) : cardBorder)
                        .frame(height: 1.5)
                        .frame(maxWidth: 10)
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
                description: "Audio stays on your Mac with local speech models and Sortformer. History, recordings, and notes are stored locally with zero accounts or telemetry.",
                example: nil,
                tint: Color(red: 0.08, green: 0.72, blue: 0.65)
            ),
            FeatureCardItem(
                id: "privacy_cloud",
                icon: "network",
                shape: .hexagon,
                title: "Opt-In Cloud AI & Speech",
                description: "Text (plus optional cursor context) is sent over HTTPS only if you configure a Cloud AI API key or choose Apple Built-in Speech.",
                example: nil,
                tint: Color(red: 0.22, green: 0.56, blue: 1.00)
            ),
            FeatureCardItem(
                id: "privacy_keys",
                icon: "key.fill",
                shape: .diamond,
                title: "Encrypted Keys & Password Safety",
                description: "API keys are AES-GCM encrypted locally in secrets.json (0600) and never included in .json backups. Password fields are always skipped.",
                example: nil,
                tint: Color(red: 0.66, green: 0.34, blue: 0.96)
            ),
            FeatureCardItem(
                id: "privacy_risks",
                icon: "exclamationmark.triangle.fill",
                shape: .capsule,
                title: "Accuracy & MIT License Terms",
                description: "Always review critical dictated text. Only record meetings with participant consent where required. Software is provided AS-IS under MIT.",
                example: nil,
                tint: Color(red: 0.96, green: 0.58, blue: 0.14)
            ),
        ]

        return VStack(alignment: .leading, spacing: spacious ? 14 : 11) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Privacy, Security & Terms")
                        .font(.system(size: spacious ? 16.5 : 14.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("Please review how WhiteDictate protects your audio, transcripts, and keys before setting up.")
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

            MonochromeFeatureGrid(items: items, isDark: isDark, columnsCount: 2, accent: stepAccent)

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    let next = !accepted
                    settingsStore.settings.hasAcceptedPrivacyPolicy = next
                    settingsStore.settings.privacyAcceptedAt = next ? Date() : nil
                }
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: accepted ? "checkmark.square.fill" : "square")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(accepted ? stepAccent : secondaryText)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("I understand how WhiteDictate handles audio, transcripts, and optional AI keys, and accept the Privacy Notice & MIT Terms.")
                            .font(.system(size: spacious ? 13 : 12, weight: .semibold))
                            .foregroundStyle(primaryText)
                            .multilineTextAlignment(.leading)
                        Text("Required to continue. Review or wipe all local data anytime in General → Privacy, Security & Legal.")
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .padding(spacious ? 14 : 11)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(accepted ? stepAccent.opacity(isDark ? 0.14 : 0.08) : cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(accepted ? stepAccent.opacity(0.65) : cardBorder, lineWidth: accepted ? 1.5 : 1)
                        )
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Step 1: Models & Appearance

    private func step1ModelView(spacious: Bool) -> some View {
        let models = DictationModelInfo.catalog

        return VStack(alignment: .leading, spacing: spacious ? 14 : 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Select a Speech Recognition Engine")
                        .font(.system(size: spacious ? 16.5 : 14.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("Runs locally on Apple Metal with zero cloud dependency, or use Apple Built-in Speech instantly.")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryText)
                }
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
                            pill("No Download", fill: Color(red: 0.16, green: 0.76, blue: 0.44).opacity(0.16), text: Color(red: 0.16, green: 0.76, blue: 0.44))
                            pill("Multilingual", fill: cardFill, text: secondaryText)
                            if appleActive {
                                pill("Active", fill: stepAccent, text: accentForeground)
                            }
                        }
                        Text("Uses macOS built-in speech recognizer. Zero disk space used.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryText)
                    }

                    Spacer()

                    if appleActive {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(stepAccent)
                            .font(.system(size: 20))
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
                        .fill(appleActive ? stepAccent.opacity(isDark ? 0.14 : 0.08) : cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(appleActive ? stepAccent.opacity(0.65) : cardBorder, lineWidth: appleActive ? 1.5 : 1)
                        )
                )

                ForEach(Array(models.dropFirst())) { model in
                    step1CatalogModelRow(model, spacious: spacious)
                }
            }

            if modelManager.isActiveModelMultilingual {
                HStack(spacing: 12) {
                    MonochromeBadgeShape(shape: .circle, icon: "globe", isDark: isDark, size: 32, accentColor: stepAccent)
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

            HStack(spacing: 12) {
                MonochromeBadgeShape(shape: .diamond, icon: "paintbrush.fill", isDark: isDark, size: 32, accentColor: stepSecondaryAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Appearance Theme")
                        .font(.system(size: spacious ? 13.5 : 12.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("Pick System, Light, or Dark mode—you can switch Light/Dark anytime from the top titlebar.")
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

            if !isStep1Complete {
                Text("Install a model, choose Apple Built-in Speech, or browse a .gguf file to continue.")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.orange)
            }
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
                        pill("Recommended", fill: stepAccent.opacity(0.18), text: stepAccent)
                    }
                    pill(model.languageSummary, fill: cardFill, text: secondaryText)
                    if active {
                        pill("Active", fill: stepAccent, text: accentForeground)
                    } else if installed {
                        pill("Installed", fill: cardFill, text: secondaryText)
                    }
                }

                HStack(spacing: 18) {
                    miniPercentBar(label: "Speed", percent: model.speedPercent, barColor: stepAccent)
                    miniPercentBar(label: "Accuracy", percent: model.accuracyPercent, barColor: stepSecondaryAccent)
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
                        .tint(stepAccent)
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
                    .tint(stepAccent)
                    .foregroundStyle(accentForeground)
                    .controlSize(spacious ? .regular : .small)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(stepAccent)
                        .font(.system(size: 20))
                }
            } else {
                Button {
                    modelManager.downloadModel(model)
                } label: {
                    Label("Install", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(stepAccent)
                .foregroundStyle(accentForeground)
                .controlSize(spacious ? .regular : .small)
            }
        }
        .padding(spacious ? 14 : 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(active ? stepAccent.opacity(isDark ? 0.14 : 0.08) : cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(active ? stepAccent.opacity(0.65) : cardBorder, lineWidth: active ? 1.5 : 1)
                )
        )
    }

    // MARK: - Step 2: Dictation Hotkey, Popup Style & Accent

    private func step2DictationAndStyleView(spacious: Bool) -> some View {
        VStack(alignment: .leading, spacing: spacious ? 15 : 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Dictation Hotkey, Popup Style & Color")
                    .font(.system(size: spacious ? 16.5 : 14.5, weight: .semibold))
                    .foregroundStyle(primaryText)
                Text("Press your global shortcut anywhere to dictate live into any text field. Customize how the floating popup looks and delivers text.")
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryText)
            }

            ShortcutCaptureRow(
                settingsStore: settingsStore,
                hotkeyManager: hotkeyManager,
                target: .dictation,
                title: "Normal Dictation Shortcut (No AI)",
                subtitle: "Default is ⌥Q. Outputs speech directly while keeping original wording.",
                isDark: isDark,
                monochrome: false
            )
            .padding(spacious ? 15 : 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
            )

            VStack(alignment: .leading, spacing: 9) {
                Text("Activation Mode")
                    .font(.system(size: spacious ? 14 : 13, weight: .semibold))
                    .foregroundStyle(primaryText)

                HStack(spacing: 10) {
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
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(primaryText)
                                    Spacer()
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 14))
                                        .foregroundStyle(selected ? stepAccent : secondaryText)
                                }
                                Text(mode.explanation)
                                    .font(.system(size: 11))
                                    .foregroundStyle(secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(spacious ? 12 : 10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? stepAccent.opacity(isDark ? 0.15 : 0.09) : cardFill)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(selected ? stepAccent.opacity(0.65) : cardBorder, lineWidth: selected ? 1.4 : 1)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Floating Overlay Style & App Accent Color")
                    .font(.system(size: spacious ? 14 : 13, weight: .semibold))
                    .foregroundStyle(primaryText)

                HStack(spacing: 10) {
                    ForEach(OverlayPopupStyle.allCases) { style in
                        let selected = settingsStore.settings.overlayPopupStyle == style
                        let iconName: String = {
                            switch style {
                            case .classicCard: return "rectangle.inset.filled"
                            case .compactPill: return "capsule.fill"
                            case .siriSphere: return "circle.hexagongrid.fill"
                            }
                        }()
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                settingsStore.settings.overlayPopupStyle = style
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: iconName)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(selected ? stepAccent : secondaryText)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(style.displayName)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(primaryText)
                                    Text(style.shortName)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(secondaryText)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? stepAccent.opacity(isDark ? 0.15 : 0.09) : cardFill)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(selected ? stepAccent.opacity(0.65) : cardBorder, lineWidth: selected ? 1.4 : 1)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 10) {
                    Text("Accent Color")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Spacer()
                    ForEach(AccentColorPreset.presets) { preset in
                        let swatchColor = ThemePalette.accentColor(hex: preset.hex, isDark: isDark)
                        let isSelected = settingsStore.settings.accentColorHex == preset.hex
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                settingsStore.settings.accentColorHex = preset.hex
                            }
                        } label: {
                            Circle()
                                .fill(swatchColor)
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .strokeBorder(primaryText.opacity(isSelected ? 0.95 : 0.2), lineWidth: isSelected ? 2.2 : 1)
                                )
                                .scaleEffect(isSelected ? 1.15 : 1.0)
                        }
                        .buttonStyle(.plain)
                        .help(preset.name)
                    }
                }
                .padding(.top, 2)
            }
            .padding(spacious ? 14 : 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
            )

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("After Dictation Delivery")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text(settingsStore.settings.deliveryMode.explanation)
                        .font(.system(size: 11))
                        .foregroundStyle(secondaryText)
                }
                Spacer(minLength: 8)
                Picker("", selection: Binding(
                    get: { settingsStore.settings.deliveryMode },
                    set: { mode in
                        settingsStore.settings.deliveryMode = mode
                        settingsStore.settings.autoPaste = (mode != .copyOnly)
                    }
                )) {
                    ForEach(DictationDeliveryMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
            }
            .padding(spacious ? 14 : 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
            )
        }
    }

    // MARK: - Step 3: AI (Optional)

    private func step3AIOptionalView(spacious: Bool) -> some View {
        let selected = settingsStore.settings.aiProvider

        return VStack(alignment: .leading, spacing: spacious ? 14 : 11) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("AI Cleanup, Translation & Smart Profiles (Optional)")
                        .font(.system(size: spacious ? 16.5 : 14.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("Trigger AI cleanup anytime with \(ShortcutDisplay.format(keyCode: settingsStore.settings.aiHotkeyKeyCode, modifiers: settingsStore.settings.aiHotkeyModifiers)) — or ask live questions inside Meetings & Transcripts.")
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
                subtitle: "Default is ⇧⌥Q. Normal dictation stays untouched; add backup API keys later in AI tab.",
                isDark: isDark,
                monochrome: false
            )
            .padding(13)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
            )

            VStack(alignment: .leading, spacing: 9) {
                Text("Choose AI Provider (Optional)")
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
                                .foregroundStyle(active ? accentForeground : primaryText)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(active ? stepAccent : cardFill)
                                        .overlay(Capsule(style: .continuous).strokeBorder(active ? stepAccent : cardBorder, lineWidth: 1))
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
                                    .fill(isDark ? Color.black.opacity(0.30) : Color.white.opacity(0.82))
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
                                        .fill(isDark ? Color.black.opacity(0.30) : Color.white.opacity(0.82))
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
                                .fill(isDark ? Color.black.opacity(0.30) : Color.white.opacity(0.82))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                        )
                    }
                }
            }

            MonochromeFeatureGrid(
                items: FeatureCardItem.aiCapabilities,
                isDark: isDark,
                columnsCount: 2,
                accent: stepAccent
            )
        }
    }

    // MARK: - Step 4: Meetings, Speaker Diarization (Sortformer) & Audio Transcriber

    private func step4MeetingsOptionalView(spacious: Bool) -> some View {
        let sortformerInfo = DiarizationModelInfo.sortformer
        let sortformerDL = modelManager.activeDownloads[sortformerInfo.id]

        return VStack(alignment: .leading, spacing: spacious ? 14 : 11) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Meetings, Audio Transcriber & Speakers (Optional)")
                        .font(.system(size: spacious ? 16.5 : 14.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("Record meetings (mic + system audio) or capture lectures/YouTube audio alone, identify speakers locally, and export subtitles.")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryText)
                }
                Spacer(minLength: 10)
                Button("Skip for now") {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        localState.step = 5
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            // Primary requirement for Meetings & Interviews: Sortformer v2.1 Speaker Diarizer
            HStack(spacing: 12) {
                MonochromeBadgeShape(shape: .hexagon, icon: "person.2.wave.2.fill", isDark: isDark, size: 36, accentColor: stepAccent)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(sortformerInfo.name)
                            .font(.system(size: spacious ? 14 : 13, weight: .semibold))
                            .foregroundStyle(primaryText)
                        pill("Recommended for Meetings", fill: stepAccent.opacity(0.18), text: stepAccent)
                        pill(sortformerInfo.formattedSize, fill: cardFill, text: secondaryText)
                    }
                    Text("Required for automatic speaker separation (Person 1, Person 2, Person 3) in Meetings, Audio Transcriptions, and Interviews — 100% local.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)
                }

                Spacer(minLength: 8)

                if let dl = sortformerDL {
                    HStack(spacing: 6) {
                        ProgressView(value: dl.fractionCompleted)
                            .frame(width: 82)
                            .tint(stepAccent)
                        Button("Cancel") {
                            modelManager.cancelDownload(id: sortformerInfo.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else if modelManager.isDiarizerInstalled {
                    Label("Installed", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.16, green: 0.76, blue: 0.44))
                } else {
                    Button {
                        modelManager.downloadDiarizer()
                    } label: {
                        Label("Download", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(stepAccent)
                    .foregroundStyle(accentForeground)
                    .controlSize(.small)
                }
            }
            .padding(spacious ? 14 : 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(modelManager.isDiarizerInstalled ? stepAccent.opacity(isDark ? 0.14 : 0.08) : cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(modelManager.isDiarizerInstalled ? stepAccent.opacity(0.60) : cardBorder, lineWidth: modelManager.isDiarizerInstalled ? 1.4 : 1)
                    )
            )

            // Quick meeting capture settings right inside the step
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-Detect Meeting Apps")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("Prompt automatically when Zoom, Google Meet, Microsoft Teams, or Discord activates (manage Blacklist in Meetings).")
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                    }
                    Spacer()
                    Toggle("", isOn: $settingsStore.settings.meetingAutoDetectCalls)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                Divider().opacity(0.25)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("System & App Audio Capture")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("Needed by Meeting Recorder and Audio Transcriber to hear other participants or YouTube/lecture audio.")
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                    }
                    Spacer()
                    if localState.hasScreenAudioPermission {
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(red: 0.16, green: 0.76, blue: 0.44))
                    } else {
                        Button("Grant Audio Access") {
                            _ = SystemAudioRecorder.requestScreenAudioPermission()
                            localState.hasScreenAudioPermission = SystemAudioRecorder.hasScreenAudioPermission()
                            if !localState.hasScreenAudioPermission,
                               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(stepAccent)
                        .foregroundStyle(accentForeground)
                        .controlSize(.small)
                    }
                }
            }
            .padding(13)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
            )

            MonochromeFeatureGrid(
                items: FeatureCardItem.meetingCapabilities,
                isDark: isDark,
                columnsCount: 2,
                accent: stepAccent
            )
        }
    }

    // MARK: - Step 5: Notetaker & Workspace Organization (Optional)

    private func step5NotetakerOptionalView(spacious: Bool) -> some View {
        let validation = notesFolderValidation

        return VStack(alignment: .leading, spacing: spacious ? 14 : 11) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Notetaker, Folders & Vault Setup (Optional)")
                        .font(.system(size: spacious ? 16.5 : 14.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("Capture voice notes directly to Markdown (.md) files, preview headings Obsidian-style, and keep everything organized in Folders.")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryText)
                }
                Spacer(minLength: 10)
                Button("Skip for now") {
                    localState.notetakerFolderNotice = nil
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        localState.step = 6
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
                    subtitle: "Launches Markdown note capture from anywhere without touching your clipboard.",
                    isDark: isDark,
                    monochrome: false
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
                    size: 34,
                    accentColor: stepAccent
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
                    Text("Tells WhiteDictate where to save your reviewed .md notes (Obsidian vaults, iCloud, or local folders).")
                        .font(.system(size: 11))
                        .foregroundStyle(secondaryText)
                    Text(validation.message)
                        .font(.system(size: 11, weight: validation.valid ? .medium : .regular))
                        .foregroundStyle(validation.valid ? primaryText.opacity(0.84) : secondaryText)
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
                .tint(stepAccent)
                .foregroundStyle(accentForeground)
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
                columnsCount: 2,
                accent: stepAccent
            )
        }
    }

    // MARK: - Step 6: Permissions & Live Test

    private func step6PermissionsView(spacious: Bool) -> some View {
        let normalKey = ShortcutDisplay.format(keyCode: settingsStore.settings.hotkeyKeyCode, modifiers: settingsStore.settings.hotkeyModifiers)
        let aiKey = ShortcutDisplay.format(keyCode: settingsStore.settings.aiHotkeyKeyCode, modifiers: settingsStore.settings.aiHotkeyModifiers)
        let noteKey = ShortcutDisplay.format(keyCode: settingsStore.settings.notetakerHotkeyKeyCode, modifiers: settingsStore.settings.notetakerHotkeyModifiers)

        return VStack(alignment: .leading, spacing: spacious ? 15 : 12) {
            Text("Enable macOS Permissions")
                .font(.system(size: spacious ? 16.5 : 14.5, weight: .semibold))
                .foregroundStyle(primaryText)

            permissionCard(
                icon: "mic.fill",
                title: "Microphone Access",
                subtitle: "Captures your voice locally for Dictation, Meetings, and Notetaker.",
                granted: localState.hasMicPermission,
                actionTitle: "Grant Access",
                badgeColor: Color(red: 0.22, green: 0.56, blue: 1.00),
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
                badgeColor: Color(red: 0.66, green: 0.34, blue: 0.96),
                spacious: spacious
            ) {
                hotkeyManager.promptForAccessibility()
            }

            permissionCard(
                icon: "video.fill",
                title: "Meeting System Audio (Optional)",
                subtitle: "Screen & System Audio Recording lets WhiteDictate record Zoom, Google Meet, Teams, Discord, and Audio Transcriber sources.",
                granted: localState.hasScreenAudioPermission,
                actionTitle: "Grant Access",
                badgeColor: Color(red: 0.09, green: 0.72, blue: 0.48),
                spacious: spacious
            ) {
                _ = SystemAudioRecorder.requestScreenAudioPermission()
                localState.hasScreenAudioPermission = SystemAudioRecorder.hasScreenAudioPermission()
                if !localState.hasScreenAudioPermission,
                   let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }

            if !isStep6Complete {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(stepAccent)
                    Text("Enable both Microphone and Accessibility permissions to finish setup.")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryText)
                }
                .padding(.top, 4)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Test Your Shortcut Live", systemImage: "waveform.and.mic")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(stepAccent)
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
                            .fill(isDark ? Color.black.opacity(0.30) : Color.white.opacity(0.82))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(stepAccent.opacity(0.35), lineWidth: 1))
                    )
                }
                .padding(spacious ? 16 : 13)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(stepAccent.opacity(isDark ? 0.12 : 0.06))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(stepAccent.opacity(0.35), lineWidth: 1))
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
        badgeColor: Color,
        spacious: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            if granted {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(red: 0.16, green: 0.76, blue: 0.44))
                    .frame(width: 38, height: 38)
                    .background(
                        Circle()
                            .fill(Color.green.opacity(0.16))
                    )
            } else {
                MonochromeBadgeShape(
                    shape: icon == "mic.fill" ? .circle : (icon == "keyboard" ? .capsule : .hexagon),
                    icon: icon,
                    isDark: isDark,
                    size: 36,
                    accentColor: badgeColor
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
                    .foregroundStyle(Color(red: 0.16, green: 0.76, blue: 0.44))
            } else {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(badgeColor)
                    .foregroundStyle(Color.white)
                    .controlSize(spacious ? .regular : .small)
            }
        }
        .padding(spacious ? 16 : 13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(granted ? Color.green.opacity(isDark ? 0.08 : 0.05) : cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(granted ? Color.green.opacity(0.38) : cardBorder, lineWidth: 1)
                )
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
        guard provider.requiresAPIKey else {
            localState.aiValidation = .idle
            return
        }
        guard !trimmed.isEmpty else {
            localState.aiValidation = .idle
            return
        }

        localState.aiValidation = .checking
        localState.aiValidationTask = Task {
            try? await Task.sleep(nanoseconds: 550_000_000)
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
                .tint(stepAccent)
                .foregroundStyle(accentForeground)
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
                .tint(stepAccent)
                .foregroundStyle(accentForeground)
                .disabled(!canAdvanceCurrentStep)
            }
        }
    }

    private func miniPercentBar(label: String, percent: Int, barColor: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(secondaryText)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(secondaryText.opacity(0.22))
                    .frame(width: 52, height: 5)
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(barColor)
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
