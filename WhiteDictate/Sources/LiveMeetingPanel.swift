import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class LiveMeetingPanelLocalState: ObservableObject {
    @Published var questionText: String = ""
    @Published var editingSpeakerID: Int32?
    @Published var editingSpeakerDraft: String = ""
    @Published var isEditingSummary: Bool = false
    @Published var confirmDiscard: Bool = false
    @Published var showQASection: Bool = true
}

@MainActor
final class LiveMeetingPanelController {
    private var panel: NSPanel?
    private let meetingCoordinator: MeetingCoordinator
    private let settingsStore: SettingsStore
    private let modelManager: ModelManager
    private let onDismissMonitor: () -> Void
    private let onBlacklistApp: (String) -> Void
    private var cancellables: Set<AnyCancellable> = []

    init(
        meetingCoordinator: MeetingCoordinator,
        settingsStore: SettingsStore,
        modelManager: ModelManager,
        onDismissMonitor: @escaping () -> Void,
        onBlacklistApp: @escaping (String) -> Void
    ) {
        self.meetingCoordinator = meetingCoordinator
        self.settingsStore = settingsStore
        self.modelManager = modelManager
        self.onDismissMonitor = onDismissMonitor
        self.onBlacklistApp = onBlacklistApp

        Publishers.CombineLatest3(
            meetingCoordinator.$state,
            meetingCoordinator.$isCollapsedToPill,
            meetingCoordinator.$detectedPromptApp
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] state, collapsed, promptApp in
            self?.syncWindowSize(state: state, collapsed: collapsed, hasPrompt: promptApp != nil)
        }
        .store(in: &cancellables)

        settingsStore.$settings
            .map(\.meetingHideFromScreenShare)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hide in
                self?.panel?.sharingType = hide ? .none : .readOnly
            }
            .store(in: &cancellables)
    }

    func show() {
        if panel == nil {
            createPanel()
        }
        panel?.title = meetingCoordinator.sessionMode == .audioTranscriber ? "Live Notes — Audio" : "WhiteDictate Live Notes"
        syncWindowSize(
            state: meetingCoordinator.state,
            collapsed: meetingCoordinator.isCollapsedToPill,
            hasPrompt: meetingCoordinator.detectedPromptApp != nil
        )
        panel?.sharingType = settingsStore.settings.meetingHideFromScreenShare ? .none : .readOnly
        panel?.orderFrontRegardless()
        panel?.makeKey()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func syncWindowSize(state: MeetingSessionState, collapsed: Bool, hasPrompt: Bool) {
        guard let p = panel else { return }
        let targetSize: NSSize
        let minSize: NSSize
        if state == .recording && collapsed {
            targetSize = NSSize(width: 380, height: 74)
            minSize = NSSize(width: 340, height: 68)
        } else if state == .idle && hasPrompt {
            targetSize = NSSize(width: 440, height: 162)
            minSize = NSSize(width: 380, height: 150)
        } else {
            targetSize = NSSize(width: 470, height: 520)
            minSize = NSSize(width: 400, height: 420)
        }
        p.minSize = minSize
        var frame = p.frame
        let topY = frame.maxY
        let rightX = frame.maxX
        frame.size = targetSize
        frame.origin.y = topY - targetSize.height
        frame.origin.x = rightX - targetSize.width
        p.setFrame(frame, display: true, animate: true)
    }

    private func createPanel() {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 520),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.title = meetingCoordinator.sessionMode == .audioTranscriber ? "Live Notes — Audio" : "WhiteDictate Live Notes"
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true
        p.level = .floating
        p.sharingType = settingsStore.settings.meetingHideFromScreenShare ? .none : .readOnly
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.minSize = NSSize(width: 340, height: 68)

        let root = LiveMeetingPanelView(
            meetingCoordinator: meetingCoordinator,
            settingsStore: settingsStore,
            modelManager: modelManager,
            onDismissPrompt: { [weak self] in
                self?.onDismissMonitor()
                self?.meetingCoordinator.dismissCallDetectedPrompt()
            },
            onBlacklistApp: { [weak self] appName in
                self?.onBlacklistApp(appName)
                self?.meetingCoordinator.dismissCallDetectedPrompt()
            }
        )
        let controller = NSHostingController(rootView: root)
        controller.safeAreaRegions = []
        p.contentViewController = controller

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let x = vf.maxX - 494
            let y = vf.maxY - 548
            p.setFrameOrigin(NSPoint(x: max(vf.minX + 16, x), y: max(vf.minY + 16, y)))
        }
        self.panel = p
    }
}

struct LiveMeetingPanelView: View {
    @ObservedObject var meetingCoordinator: MeetingCoordinator
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var modelManager: ModelManager
    @ObservedObject private var localState = LiveMeetingPanelLocalState()
    @Environment(\.colorScheme) private var systemColorScheme
    let onDismissPrompt: () -> Void
    let onBlacklistApp: (String) -> Void

    private var isDark: Bool {
        ThemePalette.resolveIsDark(theme: settingsStore.settings.theme, systemColorScheme: systemColorScheme)
    }

    private var palette: ThemePalette {
        ThemePalette(isDark: isDark)
    }

    private var accent: Color {
        ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private var accentFg: Color {
        ThemePalette.accentForeground(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    var body: some View {
        Group {
            if meetingCoordinator.state == .idle, let appName = meetingCoordinator.detectedPromptApp {
                callDetectedCard(appName: appName)
            } else if meetingCoordinator.state == .recording && meetingCoordinator.isCollapsedToPill {
                collapsedPillView
            } else {
                mainMeetingCard
            }
        }
        .preferredColorScheme(isDark ? .dark : .light)
    }

    private func callDetectedCard(appName: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "video.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accent.opacity(0.15)))

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(appName) Call Detected")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("Capture mic + system audio with live AI Q&A and Markdown summary.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                Button("Not Now") {
                    onDismissPrompt()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Don't Ask for \(appName)") {
                    onBlacklistApp(appName)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button {
                    meetingCoordinator.startMeeting(appName: appName)
                } label: {
                    Label("Record", systemImage: "record.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accentFg)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .padding(.top, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            ZStack {
                WindowFrostedGlassBackground(isDark: isDark)
                isDark ? Color(white: 0.06).opacity(0.62) : Color.white.opacity(0.38)
            }
            .ignoresSafeArea()
        )
    }

    private var liveBadge: some View {
        Text("LIVE")
            .font(.system(size: 9, weight: .heavy))
            .tracking(0.6)
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule(style: .continuous).fill(Color.red))
    }

    private var collapsedPillView: some View {
        HStack(spacing: 10) {
            liveBadge
            Text(meetingCoordinator.activeAppName)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
            Text(formatDuration(meetingCoordinator.elapsedSeconds))
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.secondaryText)

            Spacer()

            Button("Expand") {
                meetingCoordinator.isCollapsedToPill = false
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                meetingCoordinator.stopAndSummarize()
            } label: {
                Text("Stop")
                    .foregroundStyle(accentFg)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .controlSize(.small)
        }
        .padding(.leading, 34)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                WindowFrostedGlassBackground(isDark: isDark)
                isDark ? Color(white: 0.06).opacity(0.62) : Color.white.opacity(0.38)
            }
            .ignoresSafeArea()
        )
    }

    private var mainMeetingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if let warn = meetingCoordinator.systemAudioWarning {
                HStack(spacing: 6) {
                    Image(systemName: "speaker.slash.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text(warn)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.12)))
            }

            if meetingCoordinator.state == .recording {
                if !modelManager.isDiarizerInstalled && settingsStore.settings.meetingEnableDiarization {
                    diarizerHintBanner
                }
                speakerChipsBar
                transcriptScrollArea
                if localState.showQASection {
                    liveQASection
                }
            } else if meetingCoordinator.state == .summarizing {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                    Text(meetingCoordinator.statusBanner ?? "Generating meeting summary & speaker attribution…")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if meetingCoordinator.state == .reviewing {
                reviewMarkdownArea
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            ZStack {
                WindowFrostedGlassBackground(isDark: isDark)
                isDark ? Color(white: 0.06).opacity(0.62) : Color.white.opacity(0.38)
            }
            .ignoresSafeArea()
        )
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            if meetingCoordinator.state == .recording {
                liveBadge
            } else {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(meetingCoordinator.sessionMode == .audioTranscriber ? "Live Note — \(meetingCoordinator.activeAppName)" : "\(meetingCoordinator.activeAppName) Live Note")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                HStack(spacing: 6) {
                    Text(formatDuration(meetingCoordinator.elapsedSeconds))
                        .font(.system(size: 11, design: .monospaced))
                    Text("•")
                    Text(meetingCoordinator.sessionMode == .audioTranscriber
                        ? "System Audio Only"
                        : (meetingCoordinator.isSystemAudioActive ? "Mic + System Audio" : "Mic Audio"))
                        .font(.system(size: 11))
                }
                .foregroundStyle(palette.secondaryText)
            }

            Spacer()

            if meetingCoordinator.state == .recording {
                Button {
                    localState.showQASection.toggle()
                } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Toggle Live Ask AI Panel")

                Button {
                    meetingCoordinator.isCollapsedToPill = true
                } label: {
                    Image(systemName: "rectangle.compress.vertical")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Collapse to compact bar")

                Button {
                    meetingCoordinator.stopAndSummarize()
                } label: {
                    Text("Stop")
                        .foregroundStyle(accentFg)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .controlSize(.small)
            } else if meetingCoordinator.state == .idle {
                Button("Close") {
                    meetingCoordinator.dismissCallDetectedPrompt()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.leading, 22)
    }

    private var diarizerHintBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.2.wave.2")
                .font(.system(size: 12))
                .foregroundStyle(accent)
            Text("Install Sortformer (139 MB) to auto-detect Person 1 / Person 2 voices.")
                .font(.system(size: 11))
                .foregroundStyle(palette.secondaryText)
            Spacer()
            if let prog = modelManager.activeDownloads[DiarizationModelInfo.sortformer.id] {
                Text("\(Int(prog.fractionCompleted * 100))%")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(accent)
            } else {
                Button("Download") {
                    modelManager.downloadDiarizer()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.cardBackground))
    }

    private var speakerChipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(meetingCoordinator.distinctSpeakerIDs, id: \.self) { spkID in
                    if localState.editingSpeakerID == spkID {
                        HStack(spacing: 4) {
                            TextField("Name", text: $localState.editingSpeakerDraft)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 96)
                                .font(.system(size: 11))
                                .onSubmit {
                                    meetingCoordinator.renameSpeaker(id: spkID, to: localState.editingSpeakerDraft)
                                    localState.editingSpeakerID = nil
                                }
                            Button("OK") {
                                meetingCoordinator.renameSpeaker(id: spkID, to: localState.editingSpeakerDraft)
                                localState.editingSpeakerID = nil
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                        }
                    } else {
                        Button {
                            localState.editingSpeakerDraft = meetingCoordinator.speakerNames[spkID] ?? ""
                            localState.editingSpeakerID = spkID
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "person.fill")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(accent)
                                Text(meetingCoordinator.speakerDisplayName(for: spkID))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(palette.primaryText)
                                Image(systemName: "pencil")
                                    .font(.system(size: 9))
                                    .foregroundStyle(palette.secondaryText)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule(style: .continuous).fill(palette.cardBackground))
                            .overlay(Capsule(style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("Click to rename speaker")
                    }
                }
            }
        }
    }

    private var transcriptScrollArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if meetingCoordinator.segments.isEmpty {
                        Text("Listening… timestamped transcript will stream here every few seconds.")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .padding(.vertical, 12)
                    } else {
                        ForEach(meetingCoordinator.segments) { seg in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    if settingsStore.settings.meetingIncludeTimestamps {
                                        Text(TranscriptFormatter.formatBracketTimestamp(seg.t0Ms))
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(palette.secondaryText)
                                    }
                                    let spkName = seg.speakerID > 0
                                        ? meetingCoordinator.speakerDisplayName(for: seg.speakerID)
                                        : "Speaker"
                                    Text(spkName)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(accent)
                                }
                                Text(seg.text)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(palette.primaryText)
                                    .textSelection(.enabled)
                            }
                            .id(seg.id)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .onAppear {
                if let lastID = meetingCoordinator.segments.last?.id {
                    proxy.scrollTo(lastID, anchor: .bottom)
                }
            }
            .onChange(of: meetingCoordinator.segments.count) { _, _ in
                if let lastID = meetingCoordinator.segments.last?.id {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
        )
    }

    private var liveQASection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !meetingCoordinator.qaItems.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(meetingCoordinator.qaItems) { qa in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Q: \(qa.question)")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(accent)
                                if qa.isPending {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.mini)
                                        Text("Thinking…")
                                            .font(.system(size: 11))
                                            .foregroundStyle(palette.secondaryText)
                                    }
                                } else if let err = qa.errorMessage {
                                    Text(err)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.red)
                                } else {
                                    Text(qa.answer)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(palette.primaryText)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.cardBackground))
                        }
                    }
                }
                .frame(maxHeight: 115)
            }

            HStack(spacing: 6) {
                TextField("Ask AI about this live session…", text: $localState.questionText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .onSubmit {
                        submitQuestion()
                    }
                Button {
                    submitQuestion()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(localState.questionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var reviewMarkdownArea: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Live Note Summary Ready")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Button {
                    localState.isEditingSummary.toggle()
                } label: {
                    Label(localState.isEditingSummary ? "Preview" : "Edit", systemImage: localState.isEditingSummary ? "eye" : "pencil")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if localState.isEditingSummary {
                TextEditor(text: $meetingCoordinator.reviewMarkdown)
                    .font(.system(size: 12.5, design: .monospaced))
                    .frame(maxHeight: .infinity)
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(palette.cardBackground)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                    )
            } else {
                ScrollView {
                    MarkdownDocumentView(markdown: meetingCoordinator.reviewMarkdown, isDark: isDark)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.cardBackground)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                )
            }

            HStack(spacing: 8) {
                if localState.confirmDiscard {
                    Text("Delete permanently?")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.red)
                    Button("Confirm Delete", role: .destructive) {
                        localState.confirmDiscard = false
                        meetingCoordinator.discardMeeting()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button("Cancel") {
                        localState.confirmDiscard = false
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button("Discard / Delete", role: .destructive) {
                        localState.confirmDiscard = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()

                Menu("Export ▾") {
                    ForEach(TranscriptExportFormat.allCases) { fmt in
                        Button(fmt.descriptionName) {
                            exportMeeting(format: fmt)
                        }
                    }
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .disabled(meetingCoordinator.segments.isEmpty && meetingCoordinator.reviewMarkdown.isEmpty)

                Button {
                    _ = meetingCoordinator.saveReviewedNote()
                } label: {
                    Label("Save to Live Notes", systemImage: "checkmark")
                        .foregroundStyle(accentFg)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .controlSize(.small)
            }
        }
    }

    private func submitQuestion() {
        let q = localState.questionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        localState.questionText = ""
        meetingCoordinator.askQuestion(q)
    }

    private func exportMeeting(format: TranscriptExportFormat) {
        let title = meetingCoordinator.reviewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let doc = TranscriptDocument(
            title: title.isEmpty ? "\(meetingCoordinator.activeAppName) Meeting Notes" : title,
            category: .meeting,
            appOrSourceName: meetingCoordinator.activeAppName,
            durationMs: max(1000, meetingCoordinator.elapsedSeconds * 1000),
            languageCode: settingsStore.settings.dictationLanguageCode,
            segments: meetingCoordinator.segments,
            speakerNames: meetingCoordinator.speakerNames,
            summaryMarkdown: meetingCoordinator.reviewMarkdown,
            qaHistory: meetingCoordinator.qaItems.map {
                DocumentQAEntry(
                    id: $0.id,
                    askedAt: $0.askedAt,
                    elapsedSeconds: $0.elapsedSeconds,
                    question: $0.question,
                    answer: $0.answer
                )
            }
        )
        TranscriptExporter.saveInteractive(
            document: doc,
            format: format,
            includeTimestamps: settingsStore.settings.meetingIncludeTimestamps
        )
    }

    private func glassBackground(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(isDark ? Color(white: 0.11).opacity(0.94) : Color(white: 0.97).opacity(0.96))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(palette.divider, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(isDark ? 0.45 : 0.16), radius: 18, y: 6)
    }

    private func formatDuration(_ secs: Int) -> String {
        let h = secs / 3600
        let m = (secs % 3600) / 60
        let s = secs % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
