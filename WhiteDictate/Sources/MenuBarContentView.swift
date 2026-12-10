import AppKit
import SwiftUI

@MainActor
final class MenuBarLocalState: ObservableObject {
    @Published var copiedEntryID: Int64?
    @Published var hoveredEntryID: Int64?
}

struct MenuBarContentView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var historyStore: HistoryStore
    @ObservedObject var hotkeyManager: HotkeyManager
    @ObservedObject var coordinator: DictationCoordinator
    @ObservedObject var updateManager: UpdateManager
    @ObservedObject private var localState = MenuBarLocalState()
    @Environment(\.colorScheme) private var systemColorScheme

    let onDictate: () -> Void
    let onNotetaker: () -> Void
    let onOpenSettings: (Int) -> Void
    let onQuit: () -> Void
    let onSizeChanged: (CGSize) -> Void

    private var isDark: Bool {
        ThemePalette.resolveIsDark(theme: settingsStore.settings.theme, systemColorScheme: systemColorScheme)
    }

    private var palette: ThemePalette {
        ThemePalette(isDark: isDark)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            aiStatusStrip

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
        .frame(width: 376)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { onSizeChanged(geo.size) }
                    .onChange(of: geo.size) { _, newSize in
                        onSizeChanged(newSize)
                    }
            }
        )
        .preferredColorScheme(isDark ? .dark : .light)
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
                Text(statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText)
            }

            Spacer()

            HStack(spacing: 6) {
                Button(action: onNotetaker) {
                    HStack(spacing: 4) {
                        Image(systemName: (coordinator.state == .recording && coordinator.sessionKind == .notetaker) ? "stop.fill" : "note.text")
                            .font(.system(size: 10, weight: .semibold))
                        Text((coordinator.state == .recording && coordinator.sessionKind == .notetaker) ? "Stop" : "Note")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill((coordinator.state == .recording && coordinator.sessionKind == .notetaker)
                                ? Color(red: 1.0, green: 0.60, blue: 0.18)
                                : Color(red: 0.22, green: 0.56, blue: 1.0))
                    )
                }
                .buttonStyle(.plain)
                .disabled(coordinator.state == .finalizing || (coordinator.state == .recording && coordinator.sessionKind == .dictation))
                .help("Toggle Notetaker (.md)")

                Button(action: onDictate) {
                    Text((coordinator.state == .recording && coordinator.sessionKind == .dictation) ? "Stop" : "Dictate")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isDark ? Color.black : Color.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isDark ? Color.white : Color(white: 0.12))
                        )
                }
                .buttonStyle(.plain)
                .disabled(coordinator.state == .finalizing || (coordinator.state == .recording && coordinator.sessionKind == .notetaker))
            }
        }
    }

    private var aiStatusStrip: some View {
        let p = settingsStore.settings.aiProvider
        let noteShortcut = ShortcutDisplay.format(
            keyCode: settingsStore.settings.notetakerHotkeyKeyCode,
            modifiers: settingsStore.settings.notetakerHotkeyModifiers
        )
        return HStack(spacing: 8) {
            Button {
                onOpenSettings(2)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p == .off ? palette.secondaryText : Color(red: 0.22, green: 0.56, blue: 1.0))
                    Text(p == .off ? "AI: Off" : "AI: \(p.shortName)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule(style: .continuous).fill(palette.cardBackground))
            }
            .buttonStyle(.plain)
            .help("Configure AI Post-Processing")

            Button {
                onOpenSettings(5)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "note.text")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.68, blue: 0.24))
                    Text("Note • \(noteShortcut)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule(style: .continuous).fill(palette.cardBackground))
            }
            .buttonStyle(.plain)
            .help("Open Notetaker")

            Spacer()

            if case .available(let info) = updateManager.status {
                Button {
                    updateManager.installAvailableUpdate()
                } label: {
                    Text("Update v\(info.version)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule(style: .continuous).fill(Color(red: 0.22, green: 0.56, blue: 1.0)))
                }
                .buttonStyle(.plain)
                .help("Download & install v\(info.version)")
            } else if case .downloading = updateManager.status {
                Text("Updating…")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.22, green: 0.56, blue: 1.0))
            } else if case .installing = updateManager.status {
                Text("Restarting…")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.22, green: 0.56, blue: 1.0))
            }
        }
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
            return "Listening… (Esc to cancel)"
        case .finalizing:
            return "Finalizing transcript…"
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
                Text("Recent Transcriptions")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                if !historyStore.entries.isEmpty {
                    Button("View All") {
                        onOpenSettings(4)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.primaryText.opacity(0.75))
                }
            }

            if historyStore.entries.isEmpty {
                Text("Press \(ShortcutDisplay.format(keyCode: settingsStore.settings.hotkeyKeyCode, modifiers: settingsStore.settings.hotkeyModifiers)) and speak to create your first transcription.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.vertical, 10)
            } else {
                VStack(spacing: 6) {
                    ForEach(historyStore.entries.prefix(2)) { entry in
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
            footerIconButton(icon: "gearshape", color: palette.primaryText.opacity(0.85), help: "General…") {
                onOpenSettings(0)
            }

            footerIconButton(icon: "cpu", color: Color(red: 0.22, green: 0.56, blue: 1.0), help: "Models…") {
                onOpenSettings(1)
            }

            footerIconButton(icon: "sparkles", color: Color(red: 0.22, green: 0.56, blue: 1.0), help: "AI Post-Processing…") {
                onOpenSettings(2)
            }

            footerIconButton(icon: "note.text", color: Color(red: 1.0, green: 0.68, blue: 0.24), help: "Notetaker…") {
                onOpenSettings(5)
            }

            footerIconButton(icon: "doc.badge.plus", color: Color(red: 0.22, green: 0.56, blue: 1.0), help: "Transcribe Audio File…") {
                onOpenSettings(3)
            }

            footerIconButton(icon: "clock.arrow.circlepath", color: palette.primaryText.opacity(0.85), help: "History…") {
                onOpenSettings(4)
            }

            Spacer()

            footerIconButton(icon: "power", color: palette.secondaryText, help: "Quit WhiteDictate") {
                onQuit()
            }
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
