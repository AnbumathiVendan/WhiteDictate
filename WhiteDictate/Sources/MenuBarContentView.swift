import AppKit
import SwiftUI

@MainActor
final class MenuBarLocalState: ObservableObject {
    @Published var copiedEntryID: Int64?
    @Published var hoveredEntryID: Int64?
    @Published var showMicPicker: Bool = false
    @Published var showModelPicker: Bool = false
    @Published var showAIPicker: Bool = false
    @Published var showLanguagePicker: Bool = false
    @Published var showTranslatePicker: Bool = false
    @Published var inputDevices: [AudioInputDevice] = AudioDeviceHelper.listInputDevices()
}

struct MenuBarContentView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var historyStore: HistoryStore
    @ObservedObject var hotkeyManager: HotkeyManager
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var coordinator: DictationCoordinator
    @ObservedObject var meetingCoordinator: MeetingCoordinator
    @ObservedObject var updateManager: UpdateManager
    @ObservedObject private var localState = MenuBarLocalState()
    @Environment(\.colorScheme) private var systemColorScheme

    let onDictate: () -> Void
    let onAIDictate: () -> Void
    let onNotetaker: () -> Void
    let onRecordMeeting: () -> Void
    let onShowLiveMeetingPanel: () -> Void
    let onOpenSettings: (Int) -> Void
    let onQuit: () -> Void
    let onSizeChanged: (CGSize) -> Void

    private var isDark: Bool {
        ThemePalette.resolveIsDark(theme: settingsStore.settings.theme, systemColorScheme: systemColorScheme)
    }

    private var palette: ThemePalette {
        ThemePalette(isDark: isDark)
    }

    private var userAccent: Color {
        ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private var userAccentFg: Color {
        ThemePalette.accentForeground(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerSection

            quickLaunchRow

            aiStatusStrip

            quickAppearanceStrip

            if localState.showModelPicker {
                modelPickerDrawer
            }

            if localState.showAIPicker {
                aiPickerDrawer
            }

            if localState.showLanguagePicker {
                languagePickerDrawer
            }

            if localState.showTranslatePicker {
                translatePickerDrawer
            }

            if localState.showMicPicker {
                micPickerDrawer
            }

            if !AudioRecorder.hasPermission() || !hotkeyManager.isAccessibilityTrusted {
                permissionsBanner
            }

            Rectangle()
                .fill(palette.divider)
                .frame(height: 1)

            recentSection

            Rectangle()
                .fill(palette.divider)
                .frame(height: 1)

            footerActions
        }
        .padding(14)
        .frame(width: 436)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        localState.inputDevices = AudioDeviceHelper.listInputDevices()
                        onSizeChanged(geo.size)
                    }
                    .onChange(of: geo.size) { _, newSize in
                        onSizeChanged(newSize)
                    }
            }
        )
        .preferredColorScheme(isDark ? .dark : .light)
        .onDisappear {
            localState.showMicPicker = false
            localState.showModelPicker = false
            localState.showAIPicker = false
            localState.showLanguagePicker = false
            localState.showTranslatePicker = false
        }
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.cardBackground)
                    .frame(width: 34, height: 34)
                Image(systemName: coordinator.state == .recording ? "mic.fill" : "waveform")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("WhiteDictate")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                Text(statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if case .available(let info) = updateManager.status {
                Button {
                    updateManager.installAvailableUpdate()
                } label: {
                    Text("Update v\(info.version)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(userAccentFg)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule(style: .continuous).fill(userAccent))
                }
                .buttonStyle(.plain)
                .help("Download & install v\(info.version)")
            } else if case .downloading = updateManager.status {
                Text("Updating…")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(userAccent)
            } else if case .installing = updateManager.status {
                Text("Restarting…")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(userAccent)
            } else {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        localState.showModelPicker.toggle()
                        if localState.showModelPicker {
                            localState.showMicPicker = false
                            localState.showAIPicker = false
                            localState.showLanguagePicker = false
                            localState.showTranslatePicker = false
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(modelManager.activeModelDisplayName == "No model installed" ? Color.orange : userAccent)
                            .frame(width: 6, height: 6)
                        Text(modelManager.activeModelDisplayName)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Image(systemName: localState.showModelPicker ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(palette.secondaryText)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .frame(maxWidth: 184)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(localState.showModelPicker ? palette.cardHoverBackground : palette.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(palette.divider, lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("Switch active model (\(modelManager.activeModelDisplayName))")
            }
        }
    }

    private var quickLaunchRow: some View {
        let normalShortcut = ShortcutDisplay.format(
            keyCode: settingsStore.settings.hotkeyKeyCode,
            modifiers: settingsStore.settings.hotkeyModifiers
        )
        let aiShortcut = ShortcutDisplay.format(
            keyCode: settingsStore.settings.aiHotkeyKeyCode,
            modifiers: settingsStore.settings.aiHotkeyModifiers
        )
        let noteShortcut = ShortcutDisplay.format(
            keyCode: settingsStore.settings.notetakerHotkeyKeyCode,
            modifiers: settingsStore.settings.notetakerHotkeyModifiers
        )
        let recNormal = (coordinator.state == .recording && coordinator.sessionKind == .dictation)
        let recAI = (coordinator.state == .recording && coordinator.sessionKind == .aiDictation)
        let recNote = (coordinator.state == .recording && coordinator.sessionKind == .notetaker)

        return HStack(spacing: 7) {
            Button(action: onDictate) {
                HStack(spacing: 5) {
                    Image(systemName: recNormal ? "stop.fill" : "waveform")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(recNormal ? "Stop" : "Dictate")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(normalShortcut)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .opacity(0.68)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(isDark ? Color.black : Color.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isDark ? Color.white : Color(white: 0.12))
                )
            }
            .buttonStyle(.plain)
            .disabled(coordinator.state == .finalizing || coordinator.state == .noteReview || (coordinator.state == .recording && !recNormal))
            .help("Normal Dictation without AI (\(normalShortcut))")

            Button(action: onAIDictate) {
                HStack(spacing: 5) {
                    Image(systemName: recAI ? "stop.fill" : "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(recAI ? "Stop" : "AI")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(aiShortcut)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(palette.primaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(recAI ? userAccent.opacity(0.25) : palette.cardBackground)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                )
            }
            .buttonStyle(.plain)
            .disabled(coordinator.state == .finalizing || coordinator.state == .noteReview || (coordinator.state == .recording && !recAI))
            .help("AI-Enhanced Dictation (\(aiShortcut))")

            Button(action: onNotetaker) {
                HStack(spacing: 5) {
                    Image(systemName: recNote ? "stop.fill" : "note.text")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(recNote ? Color.white : Color(red: 1.0, green: 0.68, blue: 0.24))
                    Text(recNote ? "Stop" : "Note")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(noteShortcut)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .opacity(recNote ? 0.85 : 0.65)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(recNote ? Color.white : palette.primaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(recNote ? Color(red: 1.0, green: 0.60, blue: 0.18) : palette.cardBackground)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                )
            }
            .buttonStyle(.plain)
            .disabled(coordinator.state == .finalizing || coordinator.state == .noteReview || (coordinator.state == .recording && !recNote))
            .help("Voice Notetaker (.md) (\(noteShortcut))")
        }
    }

    private var activeMicDisplayName: String {
        if let uid = settingsStore.settings.selectedInputDeviceUID,
           let dev = localState.inputDevices.first(where: { $0.uid == uid }) {
            let trimmed = dev.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count > 20 {
                return String(trimmed.prefix(19)) + "…"
            }
            return trimmed
        }
        return "Default Mic"
    }

    private var aiStatusStrip: some View {
        let p = settingsStore.settings.aiProvider
        return HStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    localState.showAIPicker.toggle()
                    if localState.showAIPicker {
                        localState.showMicPicker = false
                        localState.showModelPicker = false
                        localState.showLanguagePicker = false
                        localState.showTranslatePicker = false
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p == .off ? palette.secondaryText : userAccent)
                    Text(p == .off ? "AI: Off" : "AI: \(p.shortName)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Image(systemName: localState.showAIPicker ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(localState.showAIPicker ? userAccent.opacity(isDark ? 0.22 : 0.14) : palette.cardBackground)
                        .overlay(Capsule(style: .continuous).strokeBorder(localState.showAIPicker ? userAccent.opacity(0.45) : Color.clear, lineWidth: 1))
                )
            }
            .buttonStyle(.plain)
            .help("Switch AI Post-Processing Provider")

            Button {
                localState.inputDevices = AudioDeviceHelper.listInputDevices()
                withAnimation(.easeOut(duration: 0.16)) {
                    localState.showMicPicker.toggle()
                    if localState.showMicPicker {
                        localState.showAIPicker = false
                        localState.showModelPicker = false
                        localState.showLanguagePicker = false
                        localState.showTranslatePicker = false
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(localState.showMicPicker ? userAccent : palette.secondaryText)
                    Text(activeMicDisplayName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: localState.showMicPicker ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .fixedSize(horizontal: true, vertical: false)
                .background(
                    Capsule(style: .continuous)
                        .fill(localState.showMicPicker ? userAccent.opacity(isDark ? 0.22 : 0.14) : palette.cardBackground)
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(localState.showMicPicker ? userAccent.opacity(0.45) : Color.clear, lineWidth: 1)
                        )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Click to select active microphone")

            Spacer(minLength: 4)

            if meetingCoordinator.state != .idle {
                Button {
                    onShowLiveMeetingPanel()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "macwindow")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(userAccentFg)
                        Text("Live Window")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(userAccentFg)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(userAccent))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Bring back the Live Meeting / Audio Transcriber mini window")

                if meetingCoordinator.state == .recording {
                    Button {
                        onRecordMeeting()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "stop.circle.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.red)
                            Text("Stop")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(palette.primaryText)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule(style: .continuous).fill(Color.red.opacity(0.18)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Stop active Meeting / Audio recording")
                }
            } else {
                Button {
                    onRecordMeeting()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "video.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(userAccent)
                        Text("Meeting")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(palette.cardBackground))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Record Meeting Notes (Mic + System Audio)")
            }

            Button {
                onOpenSettings(5)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.68, blue: 0.24))
                    Text("Notes")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule(style: .continuous).fill(palette.cardBackground))
            }
            .buttonStyle(.plain)
            .help("Open Notetaker")
        }
    }

    private var activeLanguageName: String {
        DictationLanguageOption.presets.first(where: { $0.code == settingsStore.settings.dictationLanguageCode })?.name ?? "Auto-Detect"
    }

    private var activeTranslationLabel: String {
        let code = settingsStore.settings.translationTargetLanguageCode
        if code == "same" || code.isEmpty { return "Translate: Off" }
        let name = DictationLanguageOption.translationTargets.first(where: { $0.code == code })?.name ?? code.uppercased()
        return "→ \(name)"
    }

    private var quickAppearanceStrip: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(OverlayPopupStyle.allCases) { style in
                    let selected = settingsStore.settings.overlayPopupStyle == style
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            settingsStore.settings.overlayPopupStyle = style
                        }
                    } label: {
                        Text(style.shortName)
                            .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? userAccentFg : palette.secondaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selected ? userAccent : Color.clear)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .fixedSize(horizontal: true, vertical: false)
            .background(Capsule(style: .continuous).fill(palette.cardBackground))
            .help("Switch Dictation Popup Style")

            if modelManager.isActiveModelMultilingual {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        localState.showLanguagePicker.toggle()
                        if localState.showLanguagePicker {
                            localState.showAIPicker = false
                            localState.showMicPicker = false
                            localState.showModelPicker = false
                            localState.showTranslatePicker = false
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "globe")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(localState.showLanguagePicker ? userAccent : palette.secondaryText)
                        Text(activeLanguageName)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: localState.showLanguagePicker ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(palette.secondaryText)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .fixedSize(horizontal: true, vertical: false)
                    .background(
                        Capsule(style: .continuous)
                            .fill(localState.showLanguagePicker ? userAccent.opacity(isDark ? 0.22 : 0.14) : palette.cardBackground)
                            .overlay(Capsule(style: .continuous).strokeBorder(localState.showLanguagePicker ? userAccent.opacity(0.45) : Color.clear, lineWidth: 1))
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Switch Spoken Language")
            }

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    localState.showTranslatePicker.toggle()
                    if localState.showTranslatePicker {
                        localState.showAIPicker = false
                        localState.showMicPicker = false
                        localState.showModelPicker = false
                        localState.showLanguagePicker = false
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "character.bubble")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(settingsStore.settings.translationTargetLanguageCode != "same" ? userAccent : palette.secondaryText)
                    Text(activeTranslationLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: localState.showTranslatePicker ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .fixedSize(horizontal: true, vertical: false)
                .background(
                    Capsule(style: .continuous)
                        .fill(localState.showTranslatePicker ? userAccent.opacity(isDark ? 0.22 : 0.14) : palette.cardBackground)
                        .overlay(Capsule(style: .continuous).strokeBorder(localState.showTranslatePicker ? userAccent.opacity(0.45) : Color.clear, lineWidth: 1))
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Translate Output Language")

            Spacer(minLength: 0)
        }
    }

    private var aiPickerDrawer: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("SELECT AI PROVIDER")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(palette.secondaryText)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)

            ForEach(AIProviderKind.allCases) { provider in
                let disabled = (provider == .appleIntelligence && !TextCleanup.isAppleIntelligenceAvailable)
                if !disabled {
                    micOptionRow(title: provider.displayName, isSelected: settingsStore.settings.aiProvider == provider) {
                        settingsStore.settings.aiProvider = provider
                        settingsStore.settings.appleIntelligenceCleanup = (provider == .appleIntelligence)
                        withAnimation(.easeOut(duration: 0.14)) {
                            localState.showAIPicker = false
                        }
                    }
                }
            }

            Divider().opacity(0.35).padding(.vertical, 2)

            Button {
                localState.showAIPicker = false
                onOpenSettings(2)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11))
                    Text("Configure AI & Keys…")
                        .font(.system(size: 11.5, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(userAccent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var languagePickerDrawer: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 2)
        return VStack(alignment: .leading, spacing: 4) {
            Text("SPOKEN LANGUAGE")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(palette.secondaryText)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)

            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(DictationLanguageOption.presets) { lang in
                    micOptionRow(title: lang.name, isSelected: settingsStore.settings.dictationLanguageCode == lang.code, compact: true) {
                        settingsStore.settings.dictationLanguageCode = lang.code
                        withAnimation(.easeOut(duration: 0.14)) {
                            localState.showLanguagePicker = false
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var translatePickerDrawer: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 2)
        return VStack(alignment: .leading, spacing: 4) {
            Text("TRANSLATE OUTPUT TO")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(palette.secondaryText)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)

            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(DictationLanguageOption.translationTargets) { lang in
                    let label = lang.code == "same" ? "Off (Same Language)" : lang.name
                    micOptionRow(title: label, isSelected: settingsStore.settings.translationTargetLanguageCode == lang.code, compact: true) {
                        settingsStore.settings.translationTargetLanguageCode = lang.code
                        withAnimation(.easeOut(duration: 0.14)) {
                            localState.showTranslatePicker = false
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var modelPickerDrawer: some View {
        let installed = modelManager.installedCatalogModels
        let customs = modelManager.installedCustomModels

        return VStack(alignment: .leading, spacing: 3) {
            Text("SELECT DICTATION MODEL")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(palette.secondaryText)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)

            ForEach(installed) { model in
                micOptionRow(title: model.name, isSelected: modelManager.isActive(model)) {
                    modelManager.activateModel(model)
                    withAnimation(.easeOut(duration: 0.14)) {
                        localState.showModelPicker = false
                    }
                }
            }

            micOptionRow(title: "Apple Built-in Speech (macOS)", isSelected: modelManager.isAppleSpeechActive) {
                modelManager.activateAppleSpeech()
                withAnimation(.easeOut(duration: 0.14)) {
                    localState.showModelPicker = false
                }
            }

            ForEach(customs) { custom in
                micOptionRow(title: custom.name, isSelected: settingsStore.settings.modelPath == custom.url.path) {
                    modelManager.activateCustomFile(custom.url)
                    withAnimation(.easeOut(duration: 0.14)) {
                        localState.showModelPicker = false
                    }
                }
            }

            Divider().opacity(0.35).padding(.vertical, 2)

            Button {
                localState.showModelPicker = false
                onOpenSettings(1)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "cpu")
                        .font(.system(size: 11))
                    Text("Manage Models…")
                        .font(.system(size: 11.5, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(userAccent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var micPickerDrawer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("MICROPHONE INPUT")
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(palette.secondaryText)
                .padding(.horizontal, 4)
                .padding(.bottom, 2)

            micOptionRow(title: "System Default", isSelected: settingsStore.settings.selectedInputDeviceUID == nil) {
                settingsStore.settings.selectedInputDeviceUID = nil
                withAnimation(.easeOut(duration: 0.14)) {
                    localState.showMicPicker = false
                }
            }

            ForEach(localState.inputDevices) { dev in
                micOptionRow(title: dev.name, isSelected: settingsStore.settings.selectedInputDeviceUID == dev.uid) {
                    settingsStore.settings.selectedInputDeviceUID = dev.uid
                    withAnimation(.easeOut(duration: 0.14)) {
                        localState.showMicPicker = false
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func micOptionRow(title: String, isSelected: Bool, compact: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: compact ? 6 : 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: compact ? 11 : 12))
                    .foregroundStyle(isSelected ? userAccent : palette.secondaryText)
                Text(title)
                    .font(.system(size: compact ? 11 : 11.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, compact ? 6 : 8)
            .padding(.vertical, compact ? 4 : 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? palette.cardHoverBackground : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var statusText: String {
        switch coordinator.state {
        case .idle:
            let sc = ShortcutDisplay.format(
                keyCode: settingsStore.settings.hotkeyKeyCode,
                modifiers: settingsStore.settings.hotkeyModifiers
            )
            return "Ready • \(sc)"
        case .recording:
            switch coordinator.sessionKind {
            case .dictation: return "Dictating… (Esc to cancel)"
            case .aiDictation: return "AI Dictating… (Esc to cancel)"
            case .notetaker: return "Notetaker… (Esc to cancel)"
            }
        case .finalizing:
            return "Finalizing transcript…"
        case .noteReview:
            return "Reviewing note preview…"
        case .transformingText:
            return "Formatting selected text…"
        }
    }

    private var permissionsBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !AudioRecorder.hasPermission() {
                HStack {
                    Image(systemName: "mic.slash")
                        .foregroundStyle(.orange)
                    Text("Microphone access needed")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                    Spacer()
                    Button("Grant") {
                        AudioRecorder.requestPermission { granted in
                            if !granted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    .controlSize(.small)
                }
            }

            if !hotkeyManager.isAccessibilityTrusted {
                HStack {
                    Image(systemName: "keyboard")
                        .foregroundStyle(.orange)
                    Text("Accessibility needed for hotkey & paste")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                    Spacer()
                    Button("Enable") {
                        hotkeyManager.promptForAccessibility()
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(isDark ? 0.18 : 0.12))
        )
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent Dictations")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                if !historyStore.dictationEntries.isEmpty {
                    Button("View All") {
                        onOpenSettings(10)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.primaryText.opacity(0.75))
                }
            }

            if historyStore.dictationEntries.isEmpty {
                Text("Press \(ShortcutDisplay.format(keyCode: settingsStore.settings.hotkeyKeyCode, modifiers: settingsStore.settings.hotkeyModifiers)) and speak to create your first dictation.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.vertical, 10)
            } else {
                VStack(spacing: 6) {
                    ForEach(historyStore.dictationEntries.prefix(2)) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.finalText)
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.primaryText)
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(entry.timestamp.formatted(date: .omitted, time: .shortened) + " • " + String(format: "%.1fs", Double(entry.durationMs) / 1000.0))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(palette.secondaryText)
                            }

                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(entry.finalText, forType: .string)
                                localState.copiedEntryID = entry.id
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                    if localState.copiedEntryID == entry.id { localState.copiedEntryID = nil }
                                }
                            } label: {
                                Image(systemName: localState.copiedEntryID == entry.id ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.secondaryText)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                            .help("Copy text")
                        }
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(localState.hoveredEntryID == entry.id ? palette.cardHoverBackground : palette.cardBackground)
                        )
                        .onHover { hovering in
                            localState.hoveredEntryID = hovering ? entry.id : nil
                        }
                    }
                }
            }
        }
    }

    private var footerActions: some View {
        HStack(spacing: 8) {
            Button {
                onOpenSettings(8)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "house")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("Open App")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(palette.primaryText.opacity(0.90))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(palette.cardBackground)
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help("Open WhiteDictate Window (⌘,)")

            Spacer()

            footerIconButton(icon: "power", color: palette.secondaryText, help: "Quit WhiteDictate (⌘Q)") {
                onQuit()
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private func footerIconButton(icon: String, color: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(palette.cardBackground)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
