import AppKit
import SwiftUI

struct PrivacyPolicySheetView: View {
    let isDark: Bool
    let acceptedAt: Date?
    let onClose: () -> Void

    private var primaryText: Color {
        isDark ? Color.white.opacity(0.95) : Color(red: 0.08, green: 0.09, blue: 0.12)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.62) : Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.62)
    }

    private var cardFill: Color {
        isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)
    }

    private var cardBorder: Color {
        isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Privacy Policy, Security & Risks")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(primaryText)
                    if let acceptedAt {
                        Text("Consent recorded on \(acceptedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                    } else {
                        Text("Open-source macOS voice dictation • MIT License")
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryText)
                    }
                }
                Spacer()
                Button("Web Policy ↗") {
                    if let url = URL(string: "https://anbumathivendan.github.io/WhiteDictate/privacy.html") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Done", action: onClose)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    policyCard(
                        icon: "lock.shield",
                        title: "1. What Stays Strictly On-Device",
                        bullets: [
                            "No analytics, telemetry, ads, or author-run backend servers.",
                            "Local GGUF speech models process microphone audio solely on your Mac via Apple Metal.",
                            "Transcript history (history.db), optional .wav clips, and Markdown notes stay inside user-only folders (0700 / 0600 permissions).",
                            "Cloud AI API keys are encrypted at rest with AES-GCM (CryptoKit) in secrets.json (0600)."
                        ]
                    )

                    policyCard(
                        icon: "network",
                        title: "2. Optional Network Requests (Opt-In Only)",
                        bullets: [
                            "Cloud AI Providers: If you add an API key and use AI Dictation (⇧⌥Q), Notetaker AI, or Selected-Text Transform (⌥1–⌥3), your text (plus optional custom words, app category, and up to 260 characters before your cursor) is sent over HTTPS directly to your selected provider.",
                            "Apple Built-in Speech: Selecting macOS Built-in Speech uses Apple's Speech framework under Apple's privacy terms.",
                            "Updates & Model Downloads: Model downloads connect to Hugging Face (HTTPS). Updates verify HTTPS GitHub hosts, SHA-256 checksums, and bundle ID before replacing the app."
                        ]
                    )

                    policyCard(
                        icon: "hand.raised.fill",
                        title: "3. OS Permissions & Password Protection",
                        bullets: [
                            "Microphone captures audio only during active recording sessions.",
                            "Accessibility enables global hotkeys, pasting, and optional cursor paragraph context.",
                            "Password inputs (AXSecureTextField) are blocked from context reading, copying, and auto-pasting."
                        ]
                    )

                    policyCard(
                        icon: "exclamationmark.triangle.fill",
                        title: "4. Risks, Accuracy & MIT Warranty Disclaimer",
                        bullets: [
                            "Speech-to-text and AI cleanup can mishear words or alter meaning. Always verify text before sending emails, running commands, or acting on critical information.",
                            "Avoid dictating passwords, secret keys, or confidential legal/medical data while Cloud AI is enabled.",
                            "WhiteDictate is distributed AS-IS under the MIT License without warranty or liability."
                        ]
                    )
                }
                .padding(.vertical, 4)
            }
        }
        .padding(20)
        .frame(width: 560, height: 520)
        .preferredColorScheme(isDark ? .dark : .light)
    }

    private func policyCard(icon: String, title: String, bullets: [String]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(primaryText)
            ForEach(bullets, id: \.self) { bullet in
                HStack(alignment: .top, spacing: 6) {
                    Text("•")
                        .foregroundStyle(secondaryText)
                    Text(bullet)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(cardFill)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
        )
    }
}
