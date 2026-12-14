import AppKit
import SwiftUI

@MainActor
final class OverlayViewModel: ObservableObject {
    @Published var isVisible = false
    @Published var sessionKind: RecordingSessionKind = .dictation
    @Published var customHeaderText: String?
    @Published var isLoadingModel = false
    @Published var isFinalizing = false
    @Published var isPolishingAI = false
    @Published var isNoteReviewing = false
    @Published var isEditingNotePreview = false
    @Published var noteReviewContent = ""
    @Published var noteReviewError: String?
    @Published var showDeleteConfirmation = false
    @Published var elapsedSeconds: Int = 0
    @Published var savedBadgeText: String?
    @Published var waveformBars: [CGFloat] = Array(repeating: 0.14, count: 9)
    @Published var committedText = ""
    @Published var tentativeText = ""
    @Published var errorMessage: String?
    @Published var suggestedCustomWord: String?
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
    let onSaveNote: () -> Void
    let onDeleteNote: () -> Void
    let onAcceptSuggestedWord: (String) -> Void
    let onDismissSuggestedWord: () -> Void
    let onSizeChanged: (CGSize) -> Void

    private let noteAmber = Color(red: 1.0, green: 0.68, blue: 0.24)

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

    private var popupStyle: OverlayPopupStyle {
        settingsStore.settings.overlayPopupStyle
    }

    private var showTranscriptDrawer: Bool {
        !viewModel.isNoteReviewing && (viewModel.hasTranscriptText || viewModel.errorMessage != nil) && viewModel.savedBadgeText == nil
    }

    private var activeAccent: Color {
        if viewModel.savedBadgeText != nil {
            return Color(red: 0.22, green: 0.86, blue: 0.52)
        }
        return viewModel.sessionKind == .notetaker ? noteAmber : userAccent
    }

    private var dockWidth: CGFloat {
        if viewModel.isNoteReviewing { return 540 }
        if viewModel.suggestedCustomWord != nil { return 388 }
        if viewModel.savedBadgeText != nil { return 324 }
        switch popupStyle {
        case .classicCard:
            return showTranscriptDrawer ? 440 : 324
        case .compactPill:
            return showTranscriptDrawer ? 420 : 258
        case .siriSphere:
            return showTranscriptDrawer ? 400 : 120
        }
    }

    private var drawerCornerRadius: CGFloat {
        popupStyle == .classicCard ? 16 : 18
    }

    var body: some View {
        VStack(spacing: 8) {
            if viewModel.isNoteReviewing {
                noteReviewCard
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
                            .strokeBorder(dockHairlineBorder, lineWidth: 1)
                    )
                    .shadow(color: palette.shadowColor, radius: 14, x: 0, y: 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if showTranscriptDrawer {
                transcriptDrawer
                    .frame(width: dockWidth)
                    .background(
                        ZStack {
                            ModernGlassBackground(isDark: isDark, cornerRadius: drawerCornerRadius)
                            palette.surfaceTint
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: drawerCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: drawerCornerRadius, style: .continuous)
                            .strokeBorder(dockHairlineBorder, lineWidth: 1)
                    )
                    .shadow(color: palette.shadowColor, radius: 12, x: 0, y: 5)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if !viewModel.isNoteReviewing {
                if let suggested = viewModel.suggestedCustomWord {
                    suggestedWordBar(word: suggested)
                        .frame(width: 388)
                        .background(
                            ZStack {
                                ModernGlassBackground(isDark: isDark, cornerRadius: 16)
                                palette.surfaceTint
                            }
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(dockHairlineBorder, lineWidth: 1)
                        )
                        .shadow(color: palette.shadowColor, radius: 12, x: 0, y: 5)
                } else if viewModel.savedBadgeText != nil || popupStyle == .classicCard {
                    dockBar
                        .frame(width: popupStyle == .classicCard ? dockWidth : 324)
                        .background(
                            ZStack {
                                ModernGlassBackground(isDark: isDark, cornerRadius: 16)
                                palette.surfaceTint
                            }
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(dockHairlineBorder, lineWidth: 1)
                        )
                        .shadow(color: palette.shadowColor, radius: 12, x: 0, y: 5)
                } else if popupStyle == .compactPill {
                    compactPillBar
                        .frame(width: showTranscriptDrawer ? 284 : 258)
                        .background(
                            ZStack {
                                ModernGlassBackground(isDark: isDark, cornerRadius: 21)
                                palette.surfaceTint
                            }
                        )
                        .clipShape(Capsule(style: .continuous))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(dockHairlineBorder, lineWidth: 1)
                        )
                        .shadow(color: palette.shadowColor, radius: 12, x: 0, y: 5)
                } else {
                    siriSphereOrb
                }
            }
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
        .animation(.spring(response: 0.24, dampingFraction: 0.85), value: viewModel.isNoteReviewing)
        .animation(.spring(response: 0.24, dampingFraction: 0.85), value: viewModel.showDeleteConfirmation)
        .animation(.spring(response: 0.24, dampingFraction: 0.85), value: dockWidth)
        .onAppear {
            if viewModel.isVisible {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    viewModel.pulseDot = true
                }
            }
        }
        .onChange(of: viewModel.isNoteReviewing) { _, reviewing in
            if !reviewing {
                viewModel.isEditingNotePreview = false
            }
        }
        .onChange(of: viewModel.isVisible) { _, visible in
            if visible {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    viewModel.pulseDot = true
                }
            } else {
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    viewModel.pulseDot = false
                }
            }
        }
    }

    private var dockHairlineBorder: Color {
        isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.11)
    }

    private var noteReviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                emblemIndicator

                VStack(alignment: .leading, spacing: 1) {
                    Text("NOTETAKER PREVIEW")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(noteAmber)
                    Text("Review and edit Markdown before saving")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaryText)
                }

                Spacer()

                Text("\(viewModel.noteReviewContent.split { $0.isWhitespace }.count) words")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule(style: .continuous).fill(palette.cardBackground))

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        viewModel.isEditingNotePreview.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: viewModel.isEditingNotePreview ? "eye" : "pencil")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(viewModel.isEditingNotePreview ? "Preview" : "Edit")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(palette.cardBackground)
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
                .help(viewModel.isEditingNotePreview ? "Preview formatted Markdown" : "Edit raw Markdown")
            }

            if let noteErr = viewModel.noteReviewError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text(noteErr)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.primaryText)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.orange.opacity(isDark ? 0.16 : 0.12))
                )
            }

            if viewModel.isEditingNotePreview {
                TextEditor(text: $viewModel.noteReviewContent)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(palette.primaryText)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(minHeight: 200, maxHeight: 300)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isDark ? Color.black.opacity(0.32) : Color.white.opacity(0.68))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 1)
                            )
                    )
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    MarkdownDocumentView(
                        markdown: viewModel.noteReviewContent,
                        isDark: isDark,
                        compact: true
                    )
                    .textSelection(.enabled)
                    .padding(12)
                }
                .frame(minHeight: 200, maxHeight: 300)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.62))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 1)
                        )
                )
            }

            if viewModel.showDeleteConfirmation {
                HStack(spacing: 8) {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color(red: 0.96, green: 0.36, blue: 0.36))
                    Text("Discard this note permanently?")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                    Spacer()
                    Button("Keep Editing") {
                        viewModel.showDeleteConfirmation = false
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .keyboardShortcut(.escape, modifiers: [])

                    Button("Discard") {
                        onDeleteNote()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.90, green: 0.28, blue: 0.28))
                    .controlSize(.small)
                    .keyboardShortcut(.return, modifiers: .command)
                }
                .padding(9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.red.opacity(isDark ? 0.14 : 0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.red.opacity(0.35), lineWidth: 1)
                        )
                )
            } else {
                HStack(spacing: 8) {
                    Button {
                        viewModel.showDeleteConfirmation = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "trash")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Delete")
                                .font(.system(size: 12, weight: .semibold))
                            Text("⌘⌫")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .opacity(0.65)
                        }
                        .foregroundStyle(isDark ? Color(red: 1.0, green: 0.50, blue: 0.50) : Color(red: 0.78, green: 0.16, blue: 0.16))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                        )
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.delete, modifiers: .command)

                    Spacer()

                    Button(action: onSaveNote) {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                            Text("Save Note")
                                .font(.system(size: 12, weight: .semibold))
                            Text("⌘⏎")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .opacity(0.65)
                        }
                        .foregroundStyle(isDark ? Color.black : Color.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isDark ? Color.white : Color(white: 0.12))
                        )
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .padding(14)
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

    private func suggestedWordBar(word: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "book.closed.fill")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(userAccent)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(userAccent.opacity(isDark ? 0.18 : 0.12))
                )

            VStack(alignment: .leading, spacing: 1) {
                Text("Add to Dictionary?")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
                Text("\"\(word)\"")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            Button {
                onAcceptSuggestedWord(word)
            } label: {
                Text("Add")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isDark ? Color.black : Color.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isDark ? Color.white : Color(white: 0.12))
                    )
            }
            .buttonStyle(.plain)

            Button(action: onDismissSuggestedWord) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(palette.cardBackground))
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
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
                    .disabled(viewModel.isFinalizing || viewModel.isPolishingAI)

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

    private var compactPillBar: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(activeAccent)
                .frame(width: 8, height: 8)
                .scaleEffect(viewModel.pulseDot ? 1.15 : 0.85)

            if viewModel.isPolishingAI || viewModel.isFinalizing || viewModel.isLoadingModel {
                ProgressView()
                    .controlSize(.small)
                    .colorScheme(isDark ? .dark : .light)
                Text(statusSubtitleText)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
            } else {
                compactSpectrumView
                Text(statusSubtitleText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .monospacedDigit()
                    .fixedSize(horizontal: true, vertical: false)
            }

            Spacer(minLength: 2)

            HStack(spacing: 5) {
                Button(action: onStop) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(doneIconColor)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(doneButtonColor))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isFinalizing || viewModel.isPolishingAI)

                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.cancelIcon)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(palette.cancelFill))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private var siriSphereOrb: some View {
        let levels = viewModel.waveformBars
        let avgLevel = levels.isEmpty ? 0.15 : (levels.reduce(0, +) / CGFloat(levels.count))
        let busy = viewModel.isPolishingAI || viewModel.isFinalizing || viewModel.isLoadingModel

        return HStack(spacing: 10) {
            Button(action: onStop) {
                ZStack {
                    Circle()
                        .fill(ModernGlassBackgroundNSWrapperColor.orbFill(isDark: isDark))
                        .frame(width: 68, height: 68)
                        .background(
                            ZStack {
                                ModernGlassBackground(isDark: isDark, cornerRadius: 34)
                                palette.surfaceTint
                            }
                            .clipShape(Circle())
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(dockHairlineBorder, lineWidth: 1.1)
                        )
                        .shadow(color: palette.shadowColor, radius: 12, x: 0, y: 5)

                    // Subtle speech-reactive inner ring (monochrome/accent, no neon glow)
                    Circle()
                        .strokeBorder(activeAccent.opacity(0.45), lineWidth: 1.5)
                        .frame(width: 44 + avgLevel * 18, height: 44 + avgLevel * 18)
                        .animation(.easeOut(duration: 0.08), value: avgLevel)

                    Circle()
                        .fill(activeAccent.opacity(isDark ? 0.16 : 0.12))
                        .frame(width: 34 + avgLevel * 12, height: 34 + avgLevel * 12)
                        .animation(.easeOut(duration: 0.08), value: avgLevel)

                    if busy {
                        ProgressView()
                            .controlSize(.small)
                            .colorScheme(isDark ? .dark : .light)
                    } else {
                        VStack(spacing: 2) {
                            Image(systemName: emblemSymbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(activeAccent)
                            Text(statusSubtitleText)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(palette.secondaryText)
                                .monospacedDigit()
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isFinalizing || viewModel.isPolishingAI)
            .help(viewModel.sessionKind == .notetaker ? "Click to Finish & Save Note" : "Click to Finish & Paste")

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.cancelIcon)
                    .frame(width: 24, height: 24)
                    .background(
                        ZStack {
                            ModernGlassBackground(isDark: isDark, cornerRadius: 12)
                            palette.surfaceTint
                        }
                        .clipShape(Circle())
                    )
                    .overlay(Circle().strokeBorder(dockHairlineBorder, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .help("Cancel (Esc)")
        }
    }

    private var emblemIndicator: some View {
        let iconColor: Color = activeAccent
        return ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                .frame(width: 28, height: 28)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(dockHairlineBorder, lineWidth: 1)
                )

            Image(systemName: emblemSymbol)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(iconColor)
        }
    }

    private var doneIconColor: Color {
        if viewModel.sessionKind == .notetaker { return Color.white }
        return userAccentFg
    }

    private var doneButtonColor: Color {
        viewModel.sessionKind == .notetaker ? noteAmber : userAccent
    }

    private var doneButtonFill: LinearGradient {
        if viewModel.sessionKind == .notetaker {
            return LinearGradient(
                colors: [noteAmber, noteAmber],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [userAccent, userAccent],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var emblemSymbol: String {
        if let badge = viewModel.savedBadgeText {
            return badge.hasPrefix("Copied") ? "doc.on.clipboard" : "checkmark"
        }
        if viewModel.customHeaderText != nil {
            return "wand.and.stars"
        }
        switch viewModel.sessionKind {
        case .dictation: return "waveform"
        case .aiDictation: return "sparkles"
        case .notetaker: return "note.text"
        }
    }

    private var modeHeaderText: String {
        if let custom = viewModel.customHeaderText, !custom.isEmpty {
            return custom
        }
        switch viewModel.sessionKind {
        case .dictation: return "DICTATE"
        case .aiDictation: return "AI DICTATE"
        case .notetaker: return "NOTETAKER"
        }
    }

    private var statusSubtitleText: String {
        if viewModel.isLoadingModel { return "Loading…" }
        if viewModel.isPolishingAI { return "Cleaning text…" }
        if viewModel.isFinalizing { return "Finalizing…" }
        let m = viewModel.elapsedSeconds / 60
        let s = viewModel.elapsedSeconds % 60
        return String(format: "%d:%02d", m, s)
    }

    private var compactSpectrumView: some View {
        let barColor = viewModel.sessionKind == .notetaker ? noteAmber : userAccent
        return HStack(spacing: 2.5) {
            ForEach(0..<min(7, viewModel.waveformBars.count), id: \.self) { idx in
                let level = viewModel.waveformBars[idx]
                Capsule(style: .continuous)
                    .fill(barColor.opacity(0.9))
                    .frame(width: 2.5, height: max(4, level * 18))
                    .animation(.easeOut(duration: 0.08), value: level)
            }
        }
        .frame(height: 20)
    }

    private var spectrumView: some View {
        let barColor = viewModel.sessionKind == .notetaker ? noteAmber : userAccent
        return HStack(spacing: 3) {
            ForEach(0..<viewModel.waveformBars.count, id: \.self) { idx in
                let level = viewModel.waveformBars[idx]
                Capsule(style: .continuous)
                    .fill(barColor.opacity(0.92))
                    .frame(width: 3, height: max(4, level * 22))
                    .animation(.easeOut(duration: 0.08), value: level)
            }
        }
        .frame(height: 24)
    }
}

private enum ModernGlassBackgroundNSWrapperColor {
    static func orbFill(isDark: Bool) -> Color {
        isDark ? Color.white.opacity(0.03) : Color.white.opacity(0.25)
    }
}
