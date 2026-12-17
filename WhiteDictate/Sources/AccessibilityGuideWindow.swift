import AppKit
import Combine
import SwiftUI

@MainActor
private final class AccessibilityGuideLocalState: ObservableObject {
    @Published var didAutoCloseScheduled = false
    @Published var hasMic: Bool = AudioRecorder.hasPermission()
    @Published var hasScreenAudio: Bool = SystemAudioRecorder.hasScreenAudioPermission()
}

@MainActor
final class AccessibilityGuideWindowController {
    private var window: NSWindow?
    private let settingsStore: SettingsStore
    private let hotkeyManager: HotkeyManager

    init(settingsStore: SettingsStore, hotkeyManager: HotkeyManager) {
        self.settingsStore = settingsStore
        self.hotkeyManager = hotkeyManager
    }

    func show() {
        if let existing = window {
            existing.appearance = settingsStore.settings.theme.nsAppearance
            positionTopLeft(existing)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let localState = AccessibilityGuideLocalState()
        let rootView = AccessibilityGuideView(
            settingsStore: settingsStore,
            hotkeyManager: hotkeyManager,
            localState: localState,
            onClose: { [weak self] in
                self?.close()
            }
        )

        let hosting = NSHostingView(rootView: rootView)
        let visualEffect = NSVisualEffectView()
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.translatesAutoresizingMaskIntoConstraints = false

        hosting.translatesAutoresizingMaskIntoConstraints = false
        visualEffect.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: visualEffect.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor),
        ])

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 510, height: 610),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "WhiteDictate Permissions"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.isOpaque = false
        win.backgroundColor = .clear
        win.level = .floating
        win.isReleasedWhenClosed = false
        win.appearance = settingsStore.settings.theme.nsAppearance
        win.contentView = visualEffect
        positionTopLeft(win)

        window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func positionTopLeft(_ win: NSWindow) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            win.center()
            return
        }
        let visible = screen.visibleFrame
        let size = win.frame.size
        let x = visible.minX + 24
        let y = visible.maxY - size.height - 24
        win.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func close() {
        window?.orderOut(nil)
    }
}

private struct AccessibilityGuideView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var hotkeyManager: HotkeyManager
    @ObservedObject var localState: AccessibilityGuideLocalState
    let onClose: () -> Void

    @Environment(\.colorScheme) private var systemColorScheme

    private var isDark: Bool {
        ThemePalette.resolveIsDark(theme: settingsStore.settings.theme, systemColorScheme: systemColorScheme)
    }

    private var primaryText: Color {
        isDark ? Color.white.opacity(0.95) : Color(white: 0.08)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.62) : Color(white: 0.36)
    }

    private var cardFill: Color {
        isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)
    }

    private var cardBorder: Color {
        isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.10)
    }

    private var windowTint: Color {
        isDark ? Color(white: 0.05).opacity(0.55) : Color.white.opacity(0.35)
    }

    private var isAccessibilityGranted: Bool {
        hotkeyManager.isAccessibilityTrusted
    }

    private var isSystemAudioDone: Bool {
        localState.hasScreenAudio || settingsStore.settings.skippedSystemAudioPrompt
    }

    private var allRequiredDone: Bool {
        localState.hasMic && isAccessibilityGranted && isSystemAudioDone
    }

    private var completedCount: Int {
        (localState.hasMic ? 1 : 0) + (isAccessibilityGranted ? 1 : 0) + (isSystemAudioDone ? 1 : 0)
    }

    var body: some View {
        ZStack {
            windowTint.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(allRequiredDone ? Color.green.opacity(0.18) : (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)))
                            .frame(width: 42, height: 42)
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(allRequiredDone ? Color.green.opacity(0.5) : cardBorder, lineWidth: 1)
                            )
                        Image(systemName: allRequiredDone ? "checkmark.shield.fill" : "checklist.checked")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(allRequiredDone ? .green : primaryText)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Permissions Checklist")
                            .font(.system(size: 16.5, weight: .bold))
                            .foregroundStyle(primaryText)
                        Text("Enable each permission below so hotkeys, dictation & Live Notes work cleanly.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryText)
                    }

                    Spacer()
                }
                .padding(.top, 10)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        // 1. Microphone Permission
                permissionChecklistCard(
                    stepNumber: "1",
                    title: "Microphone Access",
                    subtitle: "Required for Dictation, Notetaker (⌥N), and Mic + System Live Notes.",
                    icon: "mic.fill",
                    isGranted: localState.hasMic,
                    isSkipped: false,
                    actionLabel: "Grant Mic",
                    onAction: {
                        AudioRecorder.requestPermission { granted in
                            DispatchQueue.main.async {
                                localState.hasMic = granted
                                if !granted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        }
                    },
                    onSkip: nil
                )

                // 2. Accessibility Permission (+ Visual Guide when still needed)
                VStack(alignment: .leading, spacing: 8) {
                    permissionChecklistCard(
                        stepNumber: "2",
                        title: "Accessibility (Global Hotkeys & Auto-Paste)",
                        subtitle: isAccessibilityGranted
                            ? "Global shortcuts and auto-paste into apps are active."
                            : "Required for global hotkeys & pasting text (re-enable once after updates).",
                        icon: "accessibility",
                        isGranted: isAccessibilityGranted,
                        isSkipped: false,
                        actionLabel: "Open Settings",
                        onAction: {
                            hotkeyManager.openSystemAccessibilitySettings()
                        },
                        onSkip: nil
                    )

                    if !isAccessibilityGranted {
                        systemSettingsVisualCard(sectionPath: "Privacy & Security  ›  Accessibility")
                            .transition(.opacity)
                    }
                }

                // 3. System & App Audio Permission (+ Visual Guide, Skippable)
                VStack(alignment: .leading, spacing: 8) {
                    permissionChecklistCard(
                        stepNumber: "3",
                        title: "System & App Audio (Live Notes)",
                        subtitle: localState.hasScreenAudio
                            ? "Screen & System Audio Recording enabled."
                            : "Open Settings → click − if stale, + to add WhiteDictate, or toggle ON.",
                        icon: "waveform.and.mic",
                        isGranted: localState.hasScreenAudio,
                        isSkipped: !localState.hasScreenAudio && settingsStore.settings.skippedSystemAudioPrompt,
                        actionLabel: "Open Settings",
                        onAction: {
                            settingsStore.settings.skippedSystemAudioPrompt = false
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        },
                        onSkip: {
                            withAnimation(.easeOut(duration: 0.16)) {
                                settingsStore.settings.skippedSystemAudioPrompt = true
                                checkAllCompleteAndAutoClose()
                            }
                        }
                    )

                    if !localState.hasScreenAudio && !settingsStore.settings.skippedSystemAudioPrompt {
                        systemSettingsVisualCard(sectionPath: "Privacy & Security  ›  Screen & System Audio Recording")
                            .transition(.opacity)
                    }
                }
                    }
                }

                // Live completion bar
                HStack(spacing: 8) {
                    Circle()
                        .fill(allRequiredDone ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(allRequiredDone
                         ? "All permissions complete! Closing…"
                         : "\(completedCount) of 3 ready — updates live automatically as you enable each toggle.")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(allRequiredDone ? .green : primaryText)
                    Spacer()

                    Button(allRequiredDone ? "Done" : "Dismiss") {
                        onClose()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill((allRequiredDone ? Color.green : Color.orange).opacity(isDark ? 0.14 : 0.10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder((allRequiredDone ? Color.green : Color.orange).opacity(0.32), lineWidth: 1)
                        )
                )
            }
            .padding(20)
        }
        .frame(width: 510)
        .preferredColorScheme(isDark ? .dark : .light)
        .onAppear {
            refreshAllStatuses()
            checkAllCompleteAndAutoClose()
        }
        .onChange(of: hotkeyManager.isAccessibilityTrusted) { _, _ in
            checkAllCompleteAndAutoClose()
        }
        .onReceive(Timer.publish(every: 0.6, on: .main, in: .common).autoconnect()) { _ in
            refreshAllStatuses()
            checkAllCompleteAndAutoClose()
        }
    }

    private func permissionChecklistCard(
        stepNumber: String,
        title: String,
        subtitle: String,
        icon: String,
        isGranted: Bool,
        isSkipped: Bool,
        actionLabel: String,
        onAction: @escaping () -> Void,
        onSkip: (() -> Void)?
    ) -> some View {
        let done = isGranted || isSkipped
        return HStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill(isGranted ? Color.green.opacity(0.20) : (isSkipped ? Color.gray.opacity(0.20) : Color.orange.opacity(0.18)))
                    .frame(width: 30, height: 30)
                if isGranted {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.green)
                } else if isSkipped {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(secondaryText)
                } else {
                    Text(stepNumber)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.orange)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(primaryText)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if isGranted {
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.green)
            } else {
                HStack(spacing: 6) {
                    if let onSkip, !isSkipped {
                        Button("Skip") {
                            onSkip()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else if isSkipped {
                        Text("Skipped")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(secondaryText)
                    }

                    Button {
                        onAction()
                    } label: {
                        HStack(spacing: 4) {
                            Text(actionLabel)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.orange)
                    .controlSize(.small)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isGranted ? Color.green.opacity(isDark ? 0.12 : 0.08) : cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(isGranted ? Color.green.opacity(0.45) : (done ? cardBorder : Color.orange.opacity(0.35)), lineWidth: 1)
                )
        )
    }

    private func systemSettingsVisualCard(sectionPath: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Mock macOS System Settings window header
            HStack(spacing: 6) {
                Circle().fill(Color.white.opacity(isDark ? 0.20 : 0.25)).frame(width: 7, height: 7)
                Circle().fill(Color.white.opacity(isDark ? 0.20 : 0.25)).frame(width: 7, height: 7)
                Circle().fill(Color.white.opacity(isDark ? 0.20 : 0.25)).frame(width: 7, height: 7)
                Spacer()
                Text(sectionPath)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(secondaryText)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.05))

            Divider().opacity(0.35)

            // Mock app list rows
            VStack(spacing: 0) {
                // Row 1: Stuck old entry
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.orange.opacity(0.22))
                        .frame(width: 22, height: 22)
                        .overlay(
                            Image(systemName: "waveform")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.orange)
                        )
                    VStack(alignment: .leading, spacing: 1) {
                        Text("WhiteDictate  (stale pre-update entry)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(primaryText)
                        Text("Select and click − below if stuck ON")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    stepBadge("1")
                    mockToggle(isOn: true, tint: .orange.opacity(0.75))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(isDark ? 0.12 : 0.08))

                Divider().opacity(0.25)

                // Row 2: Clean WhiteDictate entry
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                        .frame(width: 22, height: 22)
                        .overlay(
                            Image(systemName: "waveform")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(primaryText)
                        )
                    VStack(alignment: .leading, spacing: 1) {
                        Text("WhiteDictate")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("Add via + or toggle ON")
                            .font(.system(size: 10.5))
                            .foregroundStyle(secondaryText)
                    }
                    Spacer()
                    stepBadge("2")
                    mockToggle(isOn: true, tint: .green)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }

            Divider().opacity(0.35)

            // Bottom + / - bar
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .bold))
                        stepBadge("2")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)

                    Divider().frame(height: 16).opacity(0.35)

                    HStack(spacing: 3) {
                        Image(systemName: "minus")
                            .font(.system(size: 10.5, weight: .bold))
                        stepBadge("1")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(isDark ? 0.18 : 0.14))
                }
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
                )

                Spacer()

                Text("Click − to remove old, then + to add")
                    .font(.system(size: 10.5))
                    .foregroundStyle(secondaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(isDark ? Color.white.opacity(0.03) : Color.black.opacity(0.03))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 1)
        )
    }

    private func mockToggle(isOn: Bool, tint: Color) -> some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule(style: .continuous)
                .fill(isOn ? tint : Color.gray.opacity(0.35))
                .frame(width: 28, height: 16)
            Circle()
                .fill(Color.white)
                .frame(width: 12, height: 12)
                .padding(2)
        }
    }

    private func stepBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold, design: .rounded))
            .foregroundStyle(isDark ? Color.black : Color.white)
            .frame(width: 15, height: 15)
            .background(Circle().fill(isDark ? Color.white : Color(white: 0.12)))
    }

    private func instructionRow(step: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            stepBadge(step)
                .padding(.top, 2)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(primaryText.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func refreshAllStatuses() {
        hotkeyManager.refreshTrustStatus()
        let mic = AudioRecorder.hasPermission()
        if mic != localState.hasMic {
            localState.hasMic = mic
        }
        let sys = SystemAudioRecorder.hasScreenAudioPermission()
        if sys != localState.hasScreenAudio {
            localState.hasScreenAudio = sys
        }
    }

    private func checkAllCompleteAndAutoClose() {
        guard allRequiredDone, !localState.didAutoCloseScheduled else { return }
        localState.didAutoCloseScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            onClose()
        }
    }
}
