import Carbon.HIToolbox
import SwiftUI

enum MonochromeLogoShape {
    case circle
    case diamond
    case capsule
    case hexagon
}

struct FeatureCardItem: Identifiable {
    let id: String
    let icon: String
    let shape: MonochromeLogoShape
    let title: String
    let description: String
    let example: String?

    static let aiCapabilities: [FeatureCardItem] = [
        FeatureCardItem(
            id: "grammar_clarity",
            icon: "textformat.abc",
            shape: .circle,
            title: "Grammar & Clarity",
            description: "Fixes capitalization, punctuation, fillers, and self-corrections cleanly while preserving your exact meaning.",
            example: "\"meet at 3 actually 4\" → \"Meet at 4.\""
        ),
        FeatureCardItem(
            id: "emails_lists",
            icon: "envelope.fill",
            shape: .diamond,
            title: "Emails & Smart Lists",
            description: "Detects spoken emails and enumerations, formatting greetings, paragraphs, emojis, and numbered lists.",
            example: "\"First A, second B\" → 1. A  2. B"
        ),
        FeatureCardItem(
            id: "prompt",
            icon: "terminal.fill",
            shape: .capsule,
            title: "Prompt Engineering",
            description: "Say \"prompt it\" at the end to reshape rough spoken ideas into a clear, copy-ready prompt for any AI.",
            example: "\"...make it a prompt\" → Goal + Rules"
        ),
        FeatureCardItem(
            id: "context_styles",
            icon: "wand.and.stars",
            shape: .hexagon,
            title: "App-Aware & Styles",
            description: "Adapts tone automatically for Mail, Slack, or Code Editors, plus ⌥1/2/3 shortcuts for custom formatting.",
            example: "Mail • Slack • VS Code • Notes"
        )
    ]

    static let notetakerCapabilities: [FeatureCardItem] = [
        FeatureCardItem(
            id: "capture_md",
            icon: "mic.fill",
            shape: .circle,
            title: "Instant Voice-to-Markdown",
            description: "Capture notes from anywhere with your Notetaker hotkey and structure them with AI headings and bullets.",
            example: "Default shortcut: ⌥N"
        ),
        FeatureCardItem(
            id: "modes",
            icon: "hand.tap.fill",
            shape: .diamond,
            title: "Hold, Tap & Smart Toggle",
            description: "Hold for quick thoughts, tap to toggle longer recordings, or let Smart Toggle adapt automatically.",
            example: "Configurable trigger timing"
        ),
        FeatureCardItem(
            id: "preview_edit",
            icon: "square.and.pencil",
            shape: .capsule,
            title: "Markdown Preview & Edit",
            description: "Review rendered Obsidian-style headings right inside the popup, edit inline, save .md, or discard safely.",
            example: "Live ### heading preview + Edit"
        ),
        FeatureCardItem(
            id: "local_folder",
            icon: "folder.fill",
            shape: .hexagon,
            title: "Your Local Notes Vault",
            description: "Save directly into your Obsidian vault, iCloud folder, or any local directory—100% under your control.",
            example: "Plain .md files on disk"
        )
    ]
}

struct MonochromeBadgeShape: View {
    let shape: MonochromeLogoShape
    let icon: String
    let isDark: Bool
    var size: CGFloat = 32

    private var badgeFill: Color {
        isDark ? Color.white : Color(white: 0.10)
    }

    private var iconColor: Color {
        isDark ? Color.black : Color.white
    }

    var body: some View {
        ZStack {
            switch shape {
            case .circle:
                Circle()
                    .fill(badgeFill)
                    .frame(width: size, height: size)
            case .diamond:
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(badgeFill)
                    .frame(width: size * 0.84, height: size * 0.84)
                    .rotationEffect(.degrees(45))
            case .capsule:
                Capsule(style: .continuous)
                    .fill(badgeFill)
                    .frame(width: size * 1.12, height: size * 0.84)
            case .hexagon:
                HexagonPolygon()
                    .fill(badgeFill)
                    .frame(width: size, height: size)
            }

            Image(systemName: icon)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(iconColor)
        }
        .frame(width: max(size, size * 1.12), height: size)
    }
}

private struct HexagonPolygon: Shape {
    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let r = min(rect.width, rect.height) / 2.0
        var path = Path()
        for i in 0..<6 {
            let angle = CGFloat(i) * (.pi / 3.0) - (.pi / 6.0)
            let pt = CGPoint(x: cx + r * cos(angle), y: cy + r * sin(angle))
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        path.closeSubpath()
        return path
    }
}

struct MonochromeFeatureGrid: View {
    let items: [FeatureCardItem]
    let isDark: Bool
    var columnsCount: Int = 2

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, columnsCount))
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                MonochromeBadgeShape(shape: item.shape, icon: item.icon, isDark: isDark, size: 32)

                Text(item.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(item.description)
                .font(.system(size: 12))
                .foregroundStyle(secondaryText)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)

            if let example = item.example, !example.isEmpty {
                Text(example)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(isDark ? Color.white.opacity(0.78) : Color(white: 0.16))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))
                    )
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(15)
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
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
                    .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(isCapturing ? activeTint : primaryText)
                    .frame(minWidth: 112, minHeight: 24)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(isCapturing ? activeTint.opacity(isDark ? 0.18 : 0.12) : cardFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(isCapturing ? activeTint : cardBorder, lineWidth: isCapturing ? 1.4 : 1.1)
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
                .controlSize(.regular)
            }
            .padding(.vertical, 2)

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
