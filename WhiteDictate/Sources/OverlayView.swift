import AppKit
import SwiftUI

@MainActor
final class OverlayViewModel: ObservableObject {
    @Published var isVisible = false
    @Published var sessionKind: RecordingSessionKind = .dictation
    @Published var isLoadingModel = false
    @Published var isFinalizing = false
    @Published var isPolishingAI = false
    @Published var elapsedSeconds: Int = 0
    @Published var savedBadgeText: String?
    @Published var waveformBars: [CGFloat] = Array(repeating: 0.14, count: 9)
    @Published var committedText = ""
    @Published var tentativeText = ""
    @Published var errorMessage: String?
    @Published var pulseDot = false
    @Published var isHoveringCancel = false
    @Published var isHoveringDone = false

    var hasTranscriptText: Bool {
        !committedText.isEmpty || !tentativeText.isEmpty
    }
}

struct OverlayView: View {
    @ObservedObject var viewModel: OverlayViewModel
    @ObservedObject var settingsStore: SettingsStore
    @Environment(\.colorScheme) private var systemColorScheme

    let onCancel: () -> Void
    let onStop: () -> Void
    let onSizeChanged: (CGSize) -> Void

    private let accentCyan = Color(red: 0.18, green: 0.88, blue: 0.98)
    private let accentBlue = Color(red: 0.22, green: 0.56, blue: 1.0)
    private let noteAmber = Color(red: 1.0, green: 0.68, blue: 0.24)

    private var isDark: Bool {
        ThemePalette.resolveIsDark(theme: settingsStore.settings.theme, systemColorScheme: systemColorScheme)
    }

    private var palette: ThemePalette {
        ThemePalette(isDark: isDark)
    }

    private var showTranscriptDrawer: Bool {
        (viewModel.hasTranscriptText || viewModel.errorMessage != nil) && viewModel.savedBadgeText == nil
    }

    private var dictateMono: Color {
        isDark ? Color.white : Color(white: 0.10)
    }

    private var activeAccent: Color {
        if viewModel.savedBadgeText != nil {
            return Color(red: 0.22, green: 0.86, blue: 0.52)
        }
        return viewModel.sessionKind == .notetaker ? noteAmber : dictateMono
    }

    private var dockWidth: CGFloat {
        if viewModel.savedBadgeText != nil { return 316 }
        return showTranscriptDrawer ? 440 : 316
    }

    var body: some View {
        VStack(spacing: 8) {
            if showTranscriptDrawer {
                transcriptDrawer
                    .frame(width: dockWidth)
                    .background(
                        ZStack {
                            ModernGlassBackground(isDark: isDark, cornerRadius: 16)
                            palette.surfaceTint
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(dockBorderGradient, lineWidth: 1)
                    )
                    .shadow(color: palette.shadowColor, radius: 16, x: 0, y: 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            dockBar
                .frame(width: dockWidth)
                .background(
                    ZStack {
                        ModernGlassBackground(isDark: isDark, cornerRadius: 16)
                        palette.surfaceTint
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(dockBorderGradient, lineWidth: 1.15)
                )
                .shadow(color: activeAccent.opacity(isDark ? 0.22 : 0.16), radius: 14, x: 0, y: 5)
                .shadow(color: palette.shadowColor, radius: 12, x: 0, y: 6)
        }
        .padding(20)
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
        .animation(.spring(response: 0.24, dampingFraction: 0.85), value: showTranscriptDrawer)
        .animation(.spring(response: 0.24, dampingFraction: 0.85), value: dockWidth)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                viewModel.pulseDot = true
            }
        }
    }

    private var dockBorderGradient: LinearGradient {
        if viewModel.sessionKind == .dictation && viewModel.savedBadgeText == nil {
            return LinearGradient(
                colors: isDark
                    ? [Color.white.opacity(0.45), Color.white.opacity(0.12), Color.white.opacity(0.28)]
                    : [Color.black.opacity(0.28), Color.white.opacity(0.85), Color.black.opacity(0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [
                activeAccent.opacity(isDark ? 0.62 : 0.55),
                isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.85),
                activeAccent.opacity(isDark ? 0.42 : 0.35),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    @ViewBuilder
    private var transcriptDrawer: some View {
        if let error = viewModel.errorMessage {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isDark ? Color(red: 1.0, green: 0.48, blue: 0.48) : Color(red: 0.72, green: 0.14, blue: 0.14))
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(Text(viewModel.committedText).foregroundStyle(palette.primaryText))\(Text(viewModel.tentativeText).foregroundStyle(palette.secondaryText))")
                            .font(.system(size: 13.5, weight: .medium))
                            .lineSpacing(3.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.disabled)

                        Color.clear
                            .frame(height: 1)
                            .id("bottom-anchor")
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                }
                .frame(maxHeight: 102)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: viewModel.committedText) { _, _ in
                    withAnimation(.easeOut(duration: 0.14)) {
                        proxy.scrollTo("bottom-anchor", anchor: .bottom)
                    }
                }
                .onChange(of: viewModel.tentativeText) { _, _ in
                    withAnimation(.easeOut(duration: 0.14)) {
                        proxy.scrollTo("bottom-anchor", anchor: .bottom)
                    }
                }
            }
        }
    }

    private var dockBar: some View {
        HStack(spacing: 10) {
            emblemIndicator

            if let saved = viewModel.savedBadgeText {
                Text(saved)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
            } else {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(modeHeaderText)
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(activeAccent)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(statusSubtitleText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Spacer(minLength: 4)

                if viewModel.isPolishingAI || viewModel.isFinalizing || viewModel.isLoadingModel {
                    ProgressView()
                        .controlSize(.small)
                        .colorScheme(isDark ? .dark : .light)
                } else {
                    spectrumView
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    Button(action: onStop) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(doneIconColor)
                            .frame(width: 24, height: 24)
                            .background(
                                Circle()
                                    .fill(doneButtonFill)
                                    .opacity(viewModel.isHoveringDone ? 1.0 : 0.90)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in viewModel.isHoveringDone = hovering }
                    .help(viewModel.sessionKind == .notetaker ? "Finish & Save Note" : "Finish & Paste")
                    .disabled(viewModel.isFinalizing)

                    Button(action: onCancel) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.cancelIcon)
                            .frame(width: 24, height: 24)
                            .background(
                                Circle()
                                    .fill(viewModel.isHoveringCancel ? palette.cancelHoverFill : palette.cancelFill)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in viewModel.isHoveringCancel = hovering }
                    .help("Cancel (Esc)")
                }
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 48)
    }

    private var emblemIndicator: some View {
        let iconColor: Color = (viewModel.sessionKind == .dictation && viewModel.savedBadgeText == nil)
            ? Color.white
            : activeAccent
        return ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.black.opacity(isDark ? 0.85 : 0.92))
                .frame(width: 28, height: 28)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(iconColor.opacity(viewModel.pulseDot ? 0.65 : 0.28), lineWidth: 1.1)
                )
                .shadow(color: iconColor.opacity(viewModel.pulseDot ? 0.25 : 0.08), radius: 5)

            Image(systemName: emblemSymbol)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(iconColor)
        }
    }

    private var doneIconColor: Color {
        if viewModel.sessionKind == .notetaker { return Color.white }
        return isDark ? Color.black : Color.white
    }

    private var doneButtonFill: LinearGradient {
        if viewModel.sessionKind == .notetaker {
            return LinearGradient(
                colors: [noteAmber, Color(red: 0.90, green: 0.48, blue: 0.14)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: isDark
                ? [Color.white, Color(white: 0.88)]
                : [Color(white: 0.12), Color.black],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var emblemSymbol: String {
        if let badge = viewModel.savedBadgeText {
            return badge.hasPrefix("Copied") ? "doc.on.clipboard" : "checkmark"
        }
        return viewModel.sessionKind == .notetaker ? "note.text" : "waveform"
    }

    private var modeHeaderText: String {
        return viewModel.sessionKind == .notetaker ? "NOTETAKER" : "DICTATE"
    }

    private var statusSubtitleText: String {
        if viewModel.isLoadingModel { return "Loading…" }
        if viewModel.isPolishingAI { return "Cleaning text…" }
        if viewModel.isFinalizing { return "Finalizing…" }
        let m = viewModel.elapsedSeconds / 60
        let s = viewModel.elapsedSeconds % 60
        return String(format: "%d:%02d", m, s)
    }

    private var spectrumView: some View {
        let barGradient: [Color] = {
            if viewModel.sessionKind == .notetaker {
                return [noteAmber, isDark ? Color.white.opacity(0.92) : noteAmber.opacity(0.8)]
            }
            return isDark
                ? [Color.white, Color(white: 0.72)]
                : [Color(white: 0.10), Color(white: 0.35)]
        }()
        return HStack(spacing: 3) {
            ForEach(0..<viewModel.waveformBars.count, id: \.self) { idx in
                let level = viewModel.waveformBars[idx]
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: barGradient,
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 3, height: max(4, level * 22))
                    .animation(.easeOut(duration: 0.08), value: level)
            }
        }
        .frame(height: 24)
    }
}
