import AppKit
import Combine
import SwiftUI

@MainActor
private final class AccessibilityGuideLocalState: ObservableObject {
    @Published var didAutoCloseScheduled = false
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
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 500),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Enable Accessibility"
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

    var body: some View {
        ZStack {
            windowTint.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.07))
                            .frame(width: 42, height: 42)
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(cardBorder, lineWidth: 1)
                            )
                        Image(systemName: hotkeyManager.isAccessibilityTrusted ? "checkmark.shield.fill" : "hand.raised.app.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(hotkeyManager.isAccessibilityTrusted ? .green : primaryText)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable Accessibility Access")
                            .font(.system(size: 16.5, weight: .bold))
                            .foregroundStyle(primaryText)
                        Text("Updated builds need Accessibility re-enabled once in System Settings.")
                            .font(.system(size: 12))
                            .foregroundStyle(secondaryText)
                    }

                    Spacer()
                }
                .padding(.top, 10)

                // Visual macOS System Settings Guide Card
                systemSettingsVisualCard

                // Two concise numbered instructions
                VStack(alignment: .leading, spacing: 7) {
                    instructionRow(
                        step: "1",
                        text: "If an old WhiteDictate toggle looks ON but hotkeys don't work, select it and click \"−\" to remove it."
                    )
                    instructionRow(
                        step: "2",
                        text: "Click \"+\" to add /Applications/WhiteDictate.app, or toggle WhiteDictate ON."
                    )
                }

                // Live status pill
                HStack(spacing: 8) {
                    Circle()
                        .fill(hotkeyManager.isAccessibilityTrusted ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(hotkeyManager.isAccessibilityTrusted
                         ? "Accessibility Enabled! Closing…"
                         : "Waiting for Accessibility permission…")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(hotkeyManager.isAccessibilityTrusted ? .green : primaryText)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill((hotkeyManager.isAccessibilityTrusted ? Color.green : Color.orange).opacity(isDark ? 0.14 : 0.10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder((hotkeyManager.isAccessibilityTrusted ? Color.green : Color.orange).opacity(0.32), lineWidth: 1)
                        )
                )

                // Primary action button only
                HStack {
                    Spacer()

                    Button {
                        hotkeyManager.openSystemAccessibilitySettings()
                    } label: {
                        HStack(spacing: 6) {
                            Text("Open Accessibility Settings")
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isDark ? Color.black : Color.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8.5)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isDark ? Color.white : Color(white: 0.10))
                        )
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)

                    Spacer()
                }
            }
            .padding(20)
        }
        .frame(width: 520)
        .preferredColorScheme(isDark ? .dark : .light)
        .onAppear {
            hotkeyManager.refreshTrustStatus()
            scheduleCloseIfTrusted()
        }
        .onChange(of: hotkeyManager.isAccessibilityTrusted) { _, trusted in
            if trusted {
                scheduleCloseIfTrusted()
            }
        }
        .onReceive(Timer.publish(every: 0.6, on: .main, in: .common).autoconnect()) { _ in
            hotkeyManager.refreshTrustStatus()
        }
    }

    private var systemSettingsVisualCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Mock macOS System Settings window header
            HStack(spacing: 6) {
                Circle().fill(Color.white.opacity(isDark ? 0.20 : 0.25)).frame(width: 7, height: 7)
                Circle().fill(Color.white.opacity(isDark ? 0.20 : 0.25)).frame(width: 7, height: 7)
                Circle().fill(Color.white.opacity(isDark ? 0.20 : 0.25)).frame(width: 7, height: 7)
                Spacer()
                Text("Privacy & Security  ›  Accessibility")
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

    private func scheduleCloseIfTrusted() {
        guard hotkeyManager.isAccessibilityTrusted, !localState.didAutoCloseScheduled else { return }
        localState.didAutoCloseScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            onClose()
        }
    }
}
