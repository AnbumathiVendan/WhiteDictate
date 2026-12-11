import Carbon.HIToolbox
import SwiftUI

struct FeatureCardItem: Identifiable {
    let id: String
    let icon: String
    let title: String
    let description: String
    let example: String?

    static let aiCapabilities: [FeatureCardItem] = [
        FeatureCardItem(
            id: "grammar",
            icon: "textformat.abc",
            title: "Grammar & Punctuation",
            description: "Automatically fixes capitalization, punctuation, and speech-to-text typos without altering your meaning.",
            example: "\"check my ape key\" → \"Check my API key.\""
        ),
        FeatureCardItem(
            id: "rewrite",
            icon: "wand.and.stars",
            title: "Clarity & Rewriting",
            description: "Removes filler words, stumbles, and mid-sentence self-corrections for crisp, readable sentences.",
            example: "\"meet at 3 actually 4\" → \"Meet at 4.\""
        ),
        FeatureCardItem(
            id: "emails",
            icon: "envelope.fill",
            title: "Professional Emails",
            description: "Recognizes spoken emails and adds clean greeting spacing, paragraphs, and a structured sign-off.",
            example: "\"Hey Alex... Thanks Anbu\" → Formatted email"
        ),
        FeatureCardItem(
            id: "lists",
            icon: "list.bullet.rectangle.portrait",
            title: "Organized Lists",
            description: "Turns spoken enumerations, steps, or action items into clean numbered lists or bullet points.",
            example: "\"First A, second B\" → 1. A  2. B"
        ),
        FeatureCardItem(
            id: "notes",
            icon: "doc.text.fill",
            title: "Structured Notes",
            description: "Formats longer spoken thoughts and voice notes into clean Markdown sections, bullets, and emojis.",
            example: "\"smiley emoji\" → 😊 + ## Key Points"
        ),
        FeatureCardItem(
            id: "prompt",
            icon: "terminal.fill",
            title: "Prompt Engineering",
            description: "Say \"prompt it\" at the end to reshape rough ideas into a clear, copy-ready prompt for any AI.",
            example: "\"...make it a prompt\" → Goal + Rules"
        )
    ]

    static let notetakerCapabilities: [FeatureCardItem] = [
        FeatureCardItem(
            id: "capture",
            icon: "mic.fill",
            title: "Instant Voice Capture",
            description: "Start a dedicated voice note from any app with your Notetaker hotkey while Parakeet transcribes live.",
            example: "Default shortcut: ⌥N"
        ),
        FeatureCardItem(
            id: "modes",
            icon: "hand.tap.fill",
            title: "Hold, Tap, or Smart Toggle",
            description: "Choose push-to-talk Hold, Tap-to-Toggle, or Smart Toggle that adapts automatically.",
            example: "Configurable in Notetaker settings"
        ),
        FeatureCardItem(
            id: "ai_md",
            icon: "sparkles",
            title: "AI Markdown Formatting",
            description: "Structures rambling thoughts into a crisp Markdown title, summary, and bulleted notes.",
            example: "Saves clean .md files"
        ),
        FeatureCardItem(
            id: "local_folder",
            icon: "folder.fill",
            title: "Your Local Notes Folder",
            description: "Store Markdown notes directly inside your Obsidian vault, iCloud folder, or any local directory.",
            example: "100% local files on disk"
        ),
        FeatureCardItem(
            id: "preview_edit",
            icon: "square.and.pencil",
            title: "Review, Edit & Delete",
            description: "Preview your processed note right inside the popup—edit text, Save to .md, or Delete safely.",
            example: "Confirmation guard before discard"
        )
    ]
}

struct MonochromeFeatureGrid: View {
    let items: [FeatureCardItem]
    let isDark: Bool
    var columnsCount: Int = 2

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: max(1, columnsCount))
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(items) { item in
                MonochromeFeatureCard(item: item, isDark: isDark)
            }
        }
    }
}

struct MonochromeFeatureCard: View {
    let item: FeatureCardItem
    let isDark: Bool

    private var primaryText: Color {
        isDark ? Color.white.opacity(0.95) : Color(white: 0.08)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.62) : Color(white: 0.28)
    }

    private var cardFill: Color {
        isDark ? Color.white.opacity(0.055) : Color.white.opacity(0.62)
    }

    private var cardBorder: Color {
        isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.09)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isDark ? Color.white : Color(white: 0.10))
                        .frame(width: 28, height: 28)
                    Image(systemName: item.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isDark ? Color.black : Color.white)
                }

                Text(item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(item.description)
                .font(.system(size: 11.5))
                .foregroundStyle(secondaryText)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            if let example = item.example, !example.isEmpty {
                Text(example)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(isDark ? Color.white.opacity(0.78) : Color(white: 0.16))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))
                    )
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

struct ShortcutCaptureRow: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var hotkeyManager: HotkeyManager
    let target: ShortcutCaptureTarget
    let title: String
    let subtitle: String
    let isDark: Bool
    var monochrome: Bool = false

    private var primaryText: Color {
        isDark ? Color.white.opacity(0.95) : Color(white: 0.08)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.60) : Color(white: 0.30)
    }

    private var isCapturing: Bool {
        hotkeyManager.captureTarget == target
    }

    private var currentShortcut: (keyCode: UInt16, modifiers: UInt64) {
        settingsStore.settings.shortcut(for: target)
    }

    private var activeTint: Color {
        if monochrome {
            return isDark ? Color.white : Color(white: 0.10)
        }
        return Color(red: 0.22, green: 0.56, blue: 1.0)
    }

    private var cardFill: Color {
        isDark ? Color.white.opacity(0.06) : Color.white.opacity(0.55)
    }

    private var cardBorder: Color {
        isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.10)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button {
                    hotkeyManager.captureTarget = isCapturing ? nil : target
                } label: {
                    Text(
                        isCapturing
                            ? "Press keys… (Esc cancels)"
                            : ShortcutDisplay.format(
                                keyCode: currentShortcut.keyCode,
                                modifiers: currentShortcut.modifiers
                            )
                    )
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isCapturing ? activeTint : primaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isCapturing ? activeTint.opacity(isDark ? 0.18 : 0.12) : cardFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(isCapturing ? activeTint : cardBorder, lineWidth: isCapturing ? 1.2 : 1)
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("Click to change shortcut")

                Button("Reset") {
                    hotkeyManager.captureTarget = nil
                    _ = settingsStore.resetShortcut(for: target)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if settingsStore.shortcutConflictTarget == target,
               let conflictMsg = settingsStore.shortcutConflictMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text(conflictMsg)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isDark ? Color(red: 1.0, green: 0.72, blue: 0.34) : Color(red: 0.70, green: 0.38, blue: 0.0))
                }
                .padding(.top, 2)
            }
        }
    }
}
