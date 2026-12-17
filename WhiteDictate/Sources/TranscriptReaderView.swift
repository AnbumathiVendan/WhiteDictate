import AVFoundation
import AVKit
import AppKit
import Combine
import SwiftUI

enum ReaderMainSection: String, CaseIterable, Identifiable {
    case transcript
    case summary
    case chat

    var id: String { rawValue }
    var title: String {
        switch self {
        case .transcript: return "Transcript"
        case .summary: return "Summary"
        case .chat: return "Chat"
        }
    }
}

enum ReaderInspectorTab: Int, CaseIterable, Identifiable {
    case display = 0
    case translate = 1
    case info = 2

    var id: Int { rawValue }
    var systemImage: String {
        switch self {
        case .display: return "list.bullet.indent"
        case .translate: return "character.bubble"
        case .info: return "info.circle"
        }
    }

    var label: String {
        switch self {
        case .display: return "Display"
        case .translate: return "Translate"
        case .info: return "Info"
        }
    }
}

@MainActor
final class ReaderMediaPlayerController: ObservableObject {
    @Published var isPlaying: Bool = false
    @Published var currentTimeSeconds: Double = 0
    @Published var durationSeconds: Double = 0
    @Published var playbackRate: Float = 1.0
    @Published var hasPlayableMedia: Bool = false

    let player = AVPlayer()
    private var timeObserver: Any?
    private var statusCancellable: AnyCancellable?
    private var endCancellable: AnyCancellable?
    private var loadedPath: String?
    private var resolvedAudioDurationOverride: Double?
    private var seekGeneration: Int = 0
    private var isSeeking: Bool = false
    var isScrubbing: Bool = false

    func load(filePath: String?, fallbackDurationMs: Int) {
        let fallbackSecs = Double(max(0, fallbackDurationMs)) / 1000.0
        guard let path = filePath, FileManager.default.fileExists(atPath: path) else {
            if loadedPath != nil { stop() }
            loadedPath = nil
            resolvedAudioDurationOverride = nil
            hasPlayableMedia = false
            durationSeconds = fallbackSecs
            return
        }
        guard loadedPath != path else { return }
        stop()
        loadedPath = path
        resolvedAudioDurationOverride = nil
        let url = URL(fileURLWithPath: path)
        let preciseAsset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let item = AVPlayerItem(asset: preciseAsset)
        player.replaceCurrentItem(with: item)
        player.defaultRate = playbackRate
        hasPlayableMedia = true
        durationSeconds = fallbackSecs

        Task { [weak self] in
            let asset = AVURLAsset(url: url)
            let assetDur = (try? await asset.load(.duration))?.seconds
            let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []

            var packetAudioSecs: Double?
            if videoTracks.isEmpty,
               let af = try? AVAudioFile(forReading: url),
               af.fileFormat.sampleRate > 0,
               af.length > 0 {
                let secs = Double(af.length) / af.fileFormat.sampleRate
                if secs.isFinite && secs > 0 {
                    packetAudioSecs = secs
                }
            }

            await MainActor.run {
                guard let self, self.loadedPath == path else { return }
                if let audioSecs = packetAudioSecs,
                   (assetDur == nil || !(assetDur?.isFinite ?? false) || (assetDur ?? 0) > audioSecs + 1.5) {
                    self.resolvedAudioDurationOverride = audioSecs
                    self.durationSeconds = audioSecs
                } else if let assetDur, assetDur.isFinite && assetDur > 0 {
                    self.resolvedAudioDurationOverride = nil
                    self.durationSeconds = assetDur
                }
            }
        }

        statusCancellable = player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                let nowPlaying = (status == .playing)
                self.isPlaying = nowPlaying
                if nowPlaying && self.player.rate != self.playbackRate {
                    self.player.rate = self.playbackRate
                }
            }

        endCancellable = NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.isPlaying = false
            }

        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, !self.isScrubbing, !self.isSeeking else { return }
                let secs = time.seconds
                if let cap = self.resolvedAudioDurationOverride {
                    self.durationSeconds = cap
                    if secs.isFinite && secs >= 0 {
                        if secs >= cap - 0.05 && (self.isPlaying || self.player.timeControlStatus == .playing) {
                            self.player.pause()
                            self.isPlaying = false
                            self.currentTimeSeconds = cap
                            return
                        }
                        self.currentTimeSeconds = min(secs, cap)
                    }
                } else {
                    if secs.isFinite && secs >= 0 {
                        self.currentTimeSeconds = secs
                    }
                    if let itemDur = self.player.currentItem?.duration.seconds, itemDur.isFinite && itemDur > 0 {
                        self.durationSeconds = itemDur
                    }
                }
            }
        }
    }

    func togglePlayPause() {
        guard hasPlayableMedia else { return }
        if isPlaying || player.timeControlStatus == .playing {
            player.pause()
            isPlaying = false
        } else {
            if durationSeconds > 0 && currentTimeSeconds >= durationSeconds - 0.15 {
                seek(to: 0)
            }
            player.defaultRate = playbackRate
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
        }
    }

    func seek(to seconds: Double) {
        let upper = resolvedAudioDurationOverride ?? max(durationSeconds, player.currentItem?.duration.seconds ?? 0)
        let clamped = max(0, min(seconds, max(0, upper)))
        currentTimeSeconds = clamped
        seekGeneration &+= 1
        let expectedGen = seekGeneration
        isSeeking = true
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.seekGeneration == expectedGen else { return }
                self.isSeeking = false
            }
        }
    }

    func seek(toMs ms: Int64) {
        // Nudge by +2ms to prevent IEEE-754 truncation from landing 1ms before the clicked word's t0Ms.
        seek(to: (Double(max(0, ms)) + 2.0) / 1000.0)
    }

    func setPlaybackRate(_ newRate: Float) {
        let clamped = max(0.25, min(3.0, newRate))
        playbackRate = clamped
        player.defaultRate = clamped
        if isPlaying || player.timeControlStatus == .playing {
            player.rate = clamped
        }
    }

    func stop() {
        player.pause()
        if let obs = timeObserver {
            player.removeTimeObserver(obs)
            timeObserver = nil
        }
        statusCancellable?.cancel()
        statusCancellable = nil
        endCancellable?.cancel()
        endCancellable = nil
        loadedPath = nil
        resolvedAudioDurationOverride = nil
        seekGeneration &+= 1
        isSeeking = false
        isPlaying = false
        isScrubbing = false
        currentTimeSeconds = 0
    }

    deinit {
        if let obs = timeObserver {
            player.removeTimeObserver(obs)
        }
    }
}

struct InlineVideoPreviewRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .minimal
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

@MainActor
final class TranscriptReaderLocalState: ObservableObject {
    @Published var activeSection: ReaderMainSection = .transcript
    @Published var inspectorTab: ReaderInspectorTab = .display
    @Published var showInspector: Bool = true
    @Published var displayMode: TranscriptDisplayMode = .transcript
    @Published var speakerGrouping: Bool = true
    @Published var showSideBySideTranslation: Bool = false
    @Published var searchQuery: String = ""
    @Published var selectedTranslateTargetCode: String = "ja"

    // Summary options (Image 4)
    @Published var summaryIncludeTimestamps: Bool = true
    @Published var summaryIncludeSpeakers: Bool = true
    @Published var summaryUseSections: Bool = true
    @Published var summaryUseBullets: Bool = true
    @Published var isGeneratingSummary: Bool = false
    @Published var isTranslating: Bool = false

    // Speaker controls
    @Published var editingSpeakerID: Int32?
    @Published var editingSpeakerDraft: String = ""
    @Published var newSpeakerDraft: String = ""

    // Chat Q&A
    @Published var chatQuestion: String = ""
    @Published var isAskingChat: Bool = false
    @Published var statusError: String?
    @Published var copyFeedback: String?
    @Published var showCustomSpeedPopover: Bool = false

    let playerController = ReaderMediaPlayerController()

    func configureDefaults(for doc: TranscriptDocument) {
        activeSection = .transcript
        displayMode = doc.category.defaultDisplayMode
        speakerGrouping = doc.category.defaultSpeakerGrouping
        showSideBySideTranslation = (inspectorTab == .translate && !doc.translatedSegments.isEmpty)
        playerController.load(filePath: doc.mediaFilePath, fallbackDurationMs: doc.durationMs)
    }
}

struct TranscriptReaderView: View {
    let initialDocument: TranscriptDocument
    @ObservedObject var documentStore: TranscriptDocumentStore
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var secretsStore: AISecretsStore
    @ObservedObject var localState: TranscriptReaderLocalState
    @ObservedObject var playerController: ReaderMediaPlayerController
    let onBack: () -> Void

    @Environment(\.colorScheme) private var systemColorScheme

    private var document: TranscriptDocument {
        documentStore.document(forID: initialDocument.id) ?? initialDocument
    }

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

    private var filteredSegments: [TranscriptSegmentItem] {
        let q = localState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return document.segments }
        return document.segments.filter { seg in
            if seg.text.lowercased().contains(q) { return true }
            let spk = TranscriptFormatter.speakerLabel(for: seg.speakerID, customNames: document.speakerNames).lowercased()
            return spk.contains(q)
        }
    }

    private var speakerCounts: [Int32: Int] {
        var map: [Int32: Int] = [:]
        for seg in document.segments where seg.speakerID > 0 {
            map[seg.speakerID, default: 0] += 1
        }
        return map
    }

    var body: some View {
        VStack(spacing: 0) {
            readerTopToolbar
            Divider().opacity(0.4)

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    if let err = localState.statusError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(err)
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.primaryText)
                            Spacer()
                            Button("Dismiss") { localState.statusError = nil }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(accent)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.orange.opacity(0.10))
                    }

                    mainReaderCanvas
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if playerController.hasPlayableMedia || document.durationMs > 0 {
                        Divider().opacity(0.4)
                        bottomPlaybackBar
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if localState.showInspector {
                    Divider().opacity(0.45)
                    inspectorSidebar
                        .frame(width: 266)
                }
            }
        }
        .onAppear {
            localState.configureDefaults(for: document)
        }
        .onChange(of: initialDocument.id) { _, _ in
            localState.configureDefaults(for: document)
        }
        .onChange(of: localState.inspectorTab) { _, newTab in
            if newTab != .translate {
                localState.showSideBySideTranslation = false
            } else if !document.translatedSegments.isEmpty {
                localState.showSideBySideTranslation = true
            }
        }
        .onChange(of: localState.activeSection) { _, newSec in
            if newSec != .transcript {
                localState.showSideBySideTranslation = false
            }
        }
        .onDisappear {
            playerController.stop()
        }
    }

    // MARK: - Top Toolbar (Images 3-7)

    private var readerTopToolbar: some View {
        HStack(spacing: 10) {
            Button {
                onBack()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Back")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(palette.primaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.cardBackground))
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Image(systemName: document.category.systemImage)
                    .font(.system(size: 12))
                    .foregroundStyle(accent)
                Text(document.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(minWidth: 60, maxWidth: 180, alignment: .leading)

            Spacer(minLength: 4)

            // Center Transcript / Summary / Chat pill bar (fixed no-wrap)
            HStack(spacing: 3) {
                ForEach(ReaderMainSection.allCases) { sec in
                    let active = localState.activeSection == sec
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            localState.activeSection = sec
                        }
                    } label: {
                        Text(sec.title)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? palette.primaryText : palette.secondaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(active ? accent.opacity(isDark ? 0.24 : 0.14) : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.cardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
            )

            Spacer(minLength: 4)

            if localState.showSideBySideTranslation && !document.translatedSegments.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        localState.showSideBySideTranslation = false
                    }
                } label: {
                    Label("Exit Split View", systemImage: "rectangle.split.2x1.slash")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Menu {
                Button("Unfiled (No Folder)") {
                    documentStore.moveDocuments(ids: [document.id], toFolderID: nil)
                }
                if !documentStore.folders.isEmpty {
                    Divider()
                    ForEach(documentStore.folders) { folder in
                        Button {
                            documentStore.moveDocuments(ids: [document.id], toFolderID: folder.id)
                        } label: {
                            HStack {
                                Text(folder.name)
                                if document.folderID == folder.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            } label: {
                let currentFolder = documentStore.folders.first(where: { $0.id == document.folderID })?.name
                Label(currentFolder ?? "Folder", systemImage: "folder")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)

            Button {
                let text = renderedCopyText()
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                localState.copyFeedback = "Copied"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    localState.copyFeedback = nil
                }
            } label: {
                Text(localState.copyFeedback ?? "Copy")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Menu("Export") {
                ForEach(TranscriptExportFormat.allCases) { fmt in
                    Button(fmt.descriptionName) {
                        TranscriptExporter.saveInteractive(document: document, format: fmt)
                    }
                }
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .frame(width: 78)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText)
                TextField("Search…", text: $localState.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !localState.searchQuery.isEmpty {
                    Button { localState.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .frame(width: 138)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(palette.cardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
            )

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    localState.showInspector.toggle()
                }
            } label: {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(localState.showInspector ? accent : palette.secondaryText)
                    .frame(width: 28, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.cardBackground))
            }
            .buttonStyle(.plain)
            .help("Toggle Inspector")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Main Canvas

    @ViewBuilder
    private var mainReaderCanvas: some View {
        switch localState.activeSection {
        case .transcript:
            if localState.showSideBySideTranslation && !document.translatedSegments.isEmpty {
                sideBySideTranslationView
            } else if localState.displayMode == .segments {
                segmentsTimelineView
            } else {
                transcriptProseView
            }
        case .summary:
            summaryCanvasView
        case .chat:
            chatCanvasView
        }
    }

    private var currentPlayheadMs: Int64? {
        guard playerController.hasPlayableMedia,
              playerController.isPlaying || playerController.currentTimeSeconds > 0 else {
            return nil
        }
        return Int64(playerController.currentTimeSeconds * 1000.0)
    }

    private var transcriptProseView: some View {
        let blocks = TranscriptFormatter.groupSegments(
            filteredSegments,
            speakerGrouping: localState.speakerGrouping,
            translatedSegments: document.translatedSegments
        )
        let playMs = currentPlayheadMs
        let activeBlockID = playMs.flatMap { ms in
            blocks.first(where: { ms >= $0.t0Ms && ms <= $0.t1Ms })?.id
        }

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if blocks.isEmpty {
                        emptyTranscriptPlaceholder
                    } else {
                        ForEach(blocks) { block in
                            let spkName = TranscriptFormatter.speakerLabel(
                                for: block.speakerID,
                                customNames: document.speakerNames
                            )
                            let spkColor = block.speakerID > 0 ? TranscriptFormatter.speakerColor(for: block.speakerID) : accent
                            let blockPlayMs: Int64? = {
                                guard let ms = playMs, ms >= block.t0Ms, ms <= block.t1Ms else { return nil }
                                return ms
                            }()
                            let isBlockActive = (blockPlayMs != nil)

                            HStack(alignment: .top, spacing: 12) {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(spkColor.opacity(isBlockActive ? 1.0 : 0.85))
                                    .frame(width: 3)

                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 8) {
                                        if !spkName.isEmpty {
                                            Button {
                                                localState.editingSpeakerID = block.speakerID
                                                localState.editingSpeakerDraft = spkName
                                            } label: {
                                                Text(spkName)
                                                    .font(.system(size: 12.5, weight: .semibold))
                                                    .foregroundStyle(spkColor)
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 2.5)
                                                    .background(Capsule().fill(spkColor.opacity(isDark ? 0.16 : 0.11)))
                                            }
                                            .buttonStyle(.plain)
                                        }

                                        Button {
                                            localState.playerController.seek(toMs: block.t0Ms)
                                        } label: {
                                            Text(TranscriptFormatter.formatRangeTimestamp(t0Ms: block.t0Ms, t1Ms: block.t1Ms))
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(palette.secondaryText)
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    InteractiveWordTranscriptView(
                                        segments: block.segments,
                                        fontSize: 14,
                                        lineSpacing: 4,
                                        playheadMs: blockPlayMs,
                                        isDark: isDark,
                                        accent: accent
                                    ) { seekMs in
                                        localState.playerController.seek(toMs: seekMs)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(14)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(palette.cardBackground.opacity(isBlockActive ? 0.92 : 0.65))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(isBlockActive ? accent.opacity(0.55) : palette.divider.opacity(0.7), lineWidth: isBlockActive ? 1.3 : 1)
                                    )
                            )
                            .id(block.id)
                        }
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 22)
            }
            .onChange(of: activeBlockID) { _, newID in
                if let newID, playerController.isPlaying {
                    withAnimation(.easeOut(duration: 0.22)) {
                        proxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
        }
    }

    private var segmentsTimelineView: some View {
        let segs = filteredSegments
        let playMs = currentPlayheadMs
        let activeSegID = playMs.flatMap { ms in
            segs.first(where: { ms >= $0.t0Ms && ms <= $0.t1Ms })?.id
        }

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if segs.isEmpty {
                        emptyTranscriptPlaceholder
                            .padding(24)
                    } else {
                        ForEach(segs) { seg in
                            let spkName = TranscriptFormatter.speakerLabel(
                                for: seg.speakerID,
                                customNames: document.speakerNames
                            )
                            let spkColor = seg.speakerID > 0 ? TranscriptFormatter.speakerColor(for: seg.speakerID) : accent
                            let segPlayMs: Int64? = {
                                guard let ms = playMs, ms >= seg.t0Ms, ms <= seg.t1Ms else { return nil }
                                return ms
                            }()
                            let isSegActive = (segPlayMs != nil)

                            HStack(alignment: .top, spacing: 0) {
                                VStack(alignment: .center, spacing: 4) {
                                    if !spkName.isEmpty {
                                        Button {
                                            localState.editingSpeakerID = seg.speakerID
                                            localState.editingSpeakerDraft = spkName
                                        } label: {
                                            Text(spkName)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(spkColor)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(Capsule().fill(spkColor.opacity(isDark ? 0.16 : 0.12)))
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        Text("Cue")
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(palette.secondaryText)
                                    }
                                }
                                .frame(width: 118, alignment: .center)
                                .padding(.vertical, 14)

                                Rectangle()
                                    .fill(spkColor.opacity(isSegActive ? 0.95 : 0.45))
                                    .frame(width: isSegActive ? 3 : 2)

                                VStack(alignment: .leading, spacing: 5) {
                                    InteractiveWordTranscriptView(
                                        segments: [seg],
                                        fontSize: 14,
                                        lineSpacing: 3,
                                        playheadMs: segPlayMs,
                                        isDark: isDark,
                                        accent: accent
                                    ) { seekMs in
                                        localState.playerController.seek(toMs: seekMs)
                                    }

                                    Button {
                                        localState.playerController.seek(toMs: seg.t0Ms)
                                    } label: {
                                        Text(TranscriptFormatter.formatRangeTimestamp(t0Ms: seg.t0Ms, t1Ms: seg.t1Ms))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(palette.secondaryText)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            }
                            .background(spkColor.opacity(isSegActive ? (isDark ? 0.11 : 0.09) : (isDark ? 0.045 : 0.04)))
                            .id(seg.id)

                            Divider().opacity(0.25)
                        }
                    }
                }
            }
            .onChange(of: activeSegID) { _, newID in
                if let newID, playerController.isPlaying {
                    withAnimation(.easeOut(duration: 0.22)) {
                        proxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
        }
    }

    private var sideBySideTranslationView: some View {
        let blocks = TranscriptFormatter.groupSegments(
            filteredSegments,
            speakerGrouping: localState.speakerGrouping,
            translatedSegments: document.translatedSegments
        )
        let targetName = DictationLanguageOption.translationTargets.first(where: {
            $0.code == (document.translatedLanguageCode ?? localState.selectedTranslateTargetCode)
        })?.name ?? "Translated"

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack {
                    Text("Original")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Button("Copy Original") {
                        let txt = TranscriptFormatter.renderPlainText(
                            segments: document.segments,
                            includeTimestamps: true,
                            speakerNames: document.speakerNames
                        )
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(txt, forType: .string)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)

                Divider()
                    .frame(height: 18)
                    .opacity(0.45)

                HStack {
                    Text(targetName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Button("Copy Translation") {
                        let txt = TranscriptFormatter.renderPlainText(
                            segments: document.translatedSegments,
                            includeTimestamps: true,
                            speakerNames: document.speakerNames
                        )
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(txt, forType: .string)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
            .background(palette.cardBackground.opacity(0.6))

            Divider().opacity(0.4)

            ScrollView {
                LazyVStack(spacing: 18) {
                    ForEach(blocks) { block in
                        let spkName = TranscriptFormatter.speakerLabel(
                            for: block.speakerID,
                            customNames: document.speakerNames
                        )
                        let spkColor = block.speakerID > 0 ? TranscriptFormatter.speakerColor(for: block.speakerID) : accent
                        HStack(alignment: .top, spacing: 20) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    if !spkName.isEmpty {
                                        Text(spkName)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(spkColor)
                                    }
                                    Text(TranscriptFormatter.formatCompactTimestamp(block.t0Ms))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(palette.secondaryText)
                                }
                                InteractiveWordTranscriptView(
                                    segments: block.segments,
                                    fontSize: 13.5,
                                    lineSpacing: 3.5,
                                    playheadMs: {
                                        guard let ms = currentPlayheadMs, ms >= block.t0Ms, ms <= block.t1Ms else { return nil }
                                        return ms
                                    }(),
                                    isDark: isDark,
                                    accent: accent
                                ) { seekMs in
                                    localState.playerController.seek(to: Double(seekMs) / 1000.0)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    if !spkName.isEmpty {
                                        Text(spkName)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(spkColor)
                                    }
                                    Text(TranscriptFormatter.formatCompactTimestamp(block.t0Ms))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(palette.secondaryText)
                                }
                                Text(block.combinedTranslation.isEmpty ? block.combinedText : block.combinedTranslation)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(palette.primaryText)
                                    .lineSpacing(3.5)
                                    .textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }
        }
    }

    private var summaryCanvasView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("AI Summary")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(palette.primaryText)

                Spacer()

                Menu("Options") {
                    Toggle("Include Timestamps", isOn: $localState.summaryIncludeTimestamps)
                    Toggle("Include Speakers", isOn: $localState.summaryIncludeSpeakers)
                    Toggle("Sections", isOn: $localState.summaryUseSections)
                    Toggle("Bullet Points", isOn: $localState.summaryUseBullets)
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)

                if let md = document.summaryMarkdown, !md.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(md, forType: .string)
                    } label: {
                        Label("Copy Summary", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if localState.isGeneratingSummary {
                    ProgressView().controlSize(.small)
                }
                Button {
                    generateSummary()
                } label: {
                    Text(document.summaryMarkdown == nil ? "Generate Summary" : "Summarize Again")
                        .foregroundStyle(accentFg)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .controlSize(.small)
                .disabled(localState.isGeneratingSummary)
            }

            if let md = document.summaryMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines), !md.isEmpty {
                ScrollView {
                    MarkdownDocumentView(markdown: md, isDark: isDark)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.cardBackground)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                )
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 26))
                        .foregroundStyle(accent)
                    Text("No summary generated yet")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("Click Generate Summary to create structured key points, decisions, and action items using your configured AI provider.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(22)
    }

    private var chatCanvasView: some View {
        VStack(spacing: 12) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if document.qaHistory.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "bubble.left.and.text.bubble.right.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(accent)
                            Text("Ask AI Anything About This Transcript")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.primaryText)
                            HStack(spacing: 8) {
                                quickChatPrompt("Summarize key takeaways")
                                quickChatPrompt("List all action items")
                                quickChatPrompt("What decisions were made?")
                            }
                            .padding(.top, 4)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    } else {
                        ForEach(document.qaHistory) { qa in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(qa.question)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(accent)
                                MarkdownDocumentView(markdown: qa.answer, isDark: isDark)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(palette.cardBackground)
                                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.divider, lineWidth: 1))
                            )
                        }
                    }
                }
                .padding(20)
            }

            VStack(spacing: 8) {
                if !document.qaHistory.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            quickChatPrompt("Summarize key takeaways")
                            quickChatPrompt("List action items")
                            quickChatPrompt("What decisions were made?")
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Ask anything about this transcript…", text: $localState.chatQuestion)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .onSubmit {
                            if !localState.isAskingChat,
                               !localState.chatQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                submitChatQuestion()
                            }
                        }

                    if localState.isAskingChat {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            submitChatQuestion()
                        } label: {
                            HStack(spacing: 4) {
                                Text("Send")
                                Image(systemName: "arrow.up.circle.fill")
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(accentFg)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(accent))
                        }
                        .buttonStyle(.plain)
                        .disabled(localState.chatQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(palette.divider, lineWidth: 1)
                        )
                )
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
    }

    private func quickChatPrompt(_ text: String) -> some View {
        Button(text) {
            localState.chatQuestion = text
            submitChatQuestion()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private var emptyTranscriptPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "text.alignleft")
                .font(.system(size: 24))
                .foregroundStyle(palette.secondaryText)
            Text(localState.searchQuery.isEmpty ? "No transcript segments available." : "No segments matched \"\(localState.searchQuery)\".")
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - Bottom Playback Bar (Images 3-7)

    private var bottomPlaybackBar: some View {
        let effectiveMax = max(1.0, playerController.durationSeconds)
        return HStack(spacing: 12) {
            Button {
                playerController.togglePlayPause()
            } label: {
                Image(systemName: playerController.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(playerController.hasPlayableMedia ? accentFg : palette.secondaryText)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(playerController.hasPlayableMedia ? accent : palette.cardBackground))
            }
            .buttonStyle(.plain)
            .disabled(!playerController.hasPlayableMedia)

            Slider(
                value: Binding(
                    get: { min(playerController.currentTimeSeconds, effectiveMax) },
                    set: { newVal in
                        playerController.seek(to: newVal)
                    }
                ),
                in: 0...effectiveMax,
                onEditingChanged: { editing in
                    playerController.isScrubbing = editing
                    if !editing {
                        playerController.seek(to: playerController.currentTimeSeconds)
                    }
                }
            )
            .tint(accent)
            .disabled(!playerController.hasPlayableMedia)

            HStack(spacing: 10) {
                Text("\(formatSec(playerController.currentTimeSeconds)) / \(formatSec(playerController.durationSeconds))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.primaryText)

                Menu {
                    ForEach([Float(0.5), 1.0, 1.5, 2.0], id: \.self) { preset in
                        Button {
                            playerController.setPlaybackRate(preset)
                        } label: {
                            HStack {
                                Text(preset == floor(preset) ? String(format: "%.1f×", preset) : String(format: "%.2g×", preset))
                                if abs(playerController.playbackRate - preset) < 0.01 {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Custom Speed…") {
                        localState.showCustomSpeedPopover = true
                    }
                } label: {
                    let rateStr = playerController.playbackRate == floor(playerController.playbackRate)
                        ? String(format: "%.1f×", playerController.playbackRate)
                        : String(format: "%.2g×", playerController.playbackRate)
                    Text(rateStr)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.cardBackground))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!playerController.hasPlayableMedia)
                .popover(isPresented: $localState.showCustomSpeedPopover, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Playback Speed")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Text(String(format: "%.2f×", playerController.playbackRate))
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(accent)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(playerController.playbackRate) },
                                set: { playerController.setPlaybackRate(Float($0)) }
                            ),
                            in: 0.25...3.0,
                            step: 0.05
                        )
                        .frame(width: 190)
                        HStack(spacing: 6) {
                            ForEach([Float(0.5), 1.0, 1.5, 2.0], id: \.self) { p in
                                Button(String(format: "%.1f×", p)) {
                                    playerController.setPlaybackRate(p)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                    .padding(12)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(palette.cardBackground.opacity(0.45))
    }

    // MARK: - Right Inspector Sidebar (Images 3-7)

    private var inspectorSidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(ReaderInspectorTab.allCases) { tab in
                    let active = localState.inspectorTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            localState.inspectorTab = tab
                        }
                    } label: {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(active ? accent : palette.secondaryText)
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(active ? accent.opacity(isDark ? 0.20 : 0.12) : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(tab.label)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider().opacity(0.35)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch localState.inspectorTab {
                    case .display:
                        inspectorDisplayTab
                    case .translate:
                        inspectorTranslateTab
                    case .info:
                        inspectorInfoTab
                    }
                }
                .padding(14)
            }

            if document.isVideoMedia && playerController.hasPlayableMedia {
                Divider().opacity(0.35)
                InlineVideoPreviewRepresentable(player: playerController.player)
                    .frame(height: 150)
                    .background(Color.black)
            }
        }
        .background(palette.cardBackground.opacity(0.28))
    }

    private var inspectorDisplayTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("DISPLAY MODE")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)

                HStack(spacing: 8) {
                    displayModeCard(mode: .transcript, title: "Transcript", linesIcon: "text.alignleft")
                    displayModeCard(mode: .segments, title: "Segments", linesIcon: "list.bullet.rectangle")
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("CONTEXT CATEGORY")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)

                Picker("", selection: Binding(
                    get: { document.category.canonicalCategory },
                    set: { newCat in
                        let canonical = newCat.canonicalCategory
                        documentStore.updateCategory(inDocumentID: document.id, category: canonical)
                        localState.displayMode = canonical.defaultDisplayMode
                        localState.speakerGrouping = canonical.defaultSpeakerGrouping
                    }
                )) {
                    ForEach(TranscriptCategory.selectableCases) { cat in
                        Label(cat.displayName, systemImage: cat.systemImage).tag(cat)
                    }
                }
                .labelsHidden()
            }

            HStack {
                Text("Speaker Grouping")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.primaryText)
                Spacer()
                Toggle("", isOn: $localState.speakerGrouping)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 8) {
                Text("SPEAKERS")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)

                if document.distinctSpeakerIDs.isEmpty {
                    Text("No speaker labels yet.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText)
                } else {
                    ForEach(document.distinctSpeakerIDs, id: \.self) { spkID in
                        let name = TranscriptFormatter.speakerLabel(for: spkID, customNames: document.speakerNames)
                        let color = TranscriptFormatter.speakerColor(for: spkID)
                        let count = speakerCounts[spkID] ?? 0

                        if localState.editingSpeakerID == spkID {
                            HStack(spacing: 5) {
                                TextField("Name", text: $localState.editingSpeakerDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12))
                                    .onSubmit { commitSpeakerRename(spkID) }
                                Button {
                                    commitSpeakerRename(spkID)
                                } label: {
                                    Text("Save")
                                        .foregroundStyle(accentFg)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(accent)
                                .controlSize(.mini)
                            }
                        } else {
                            Button {
                                localState.editingSpeakerID = spkID
                                localState.editingSpeakerDraft = name
                            } label: {
                                HStack {
                                    Text(name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(color)
                                    Spacer()
                                    Text("\(count)")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(color)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.16)))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(color.opacity(isDark ? 0.14 : 0.10))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack(spacing: 6) {
                    TextField("Add a speaker…", text: $localState.newSpeakerDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .onSubmit { addCustomSpeaker() }
                    Button("+") { addCustomSpeaker() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(localState.newSpeakerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func displayModeCard(mode: TranscriptDisplayMode, title: String, linesIcon: String) -> some View {
        let active = localState.displayMode == mode
        return Button {
            withAnimation(.easeInOut(duration: 0.14)) {
                localState.displayMode = mode
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: linesIcon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(active ? accent : palette.secondaryText)
                Text(title)
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? palette.primaryText : palette.secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.cardBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(active ? accent : palette.divider, lineWidth: active ? 1.5 : 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var inspectorSummaryTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AI SUMMARY OPTIONS")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.secondaryText)

            Button {
                localState.activeSection = .summary
                generateSummary()
            } label: {
                Label(document.summaryMarkdown == nil ? "Generate Summary" : "Summarize Again", systemImage: "arrow.clockwise")
                    .foregroundStyle(accentFg)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .controlSize(.small)
            .disabled(localState.isGeneratingSummary)

            if let md = document.summaryMarkdown, !md.isEmpty {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(md, forType: .string)
                } label: {
                    Label("Copy Summary", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Divider().opacity(0.35)

            Toggle("Include Timestamps", isOn: $localState.summaryIncludeTimestamps)
                .font(.system(size: 12))
            Toggle("Include Speakers", isOn: $localState.summaryIncludeSpeakers)
                .font(.system(size: 12))
            Toggle("Sections", isOn: $localState.summaryUseSections)
                .font(.system(size: 12))
            Toggle("Bullet Points", isOn: $localState.summaryUseBullets)
                .font(.system(size: 12))
        }
    }

    private var inspectorTranslateTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SIDE-BY-SIDE TRANSLATION")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.secondaryText)

            Picker("Translate To", selection: $localState.selectedTranslateTargetCode) {
                ForEach(DictationLanguageOption.translationTargets.filter { $0.code != "same" }) { lang in
                    Text(lang.name).tag(lang.code)
                }
            }
            .font(.system(size: 12))

            Button {
                translateSegments()
            } label: {
                if localState.isTranslating {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Translate Transcript", systemImage: "globe")
                        .foregroundStyle(accentFg)
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .controlSize(.small)
            .disabled(localState.isTranslating || document.segments.isEmpty)

            if !document.translatedSegments.isEmpty {
                Toggle("Show Side-by-Side", isOn: $localState.showSideBySideTranslation)
                    .font(.system(size: 12))
            }
        }
    }

    private var inspectorInfoTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("DETAILS")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.secondaryText)

            detailRow("Recorded", document.createdAt.formatted(date: .abbreviated, time: .shortened))
            detailRow("Duration", document.formattedDuration)
            detailRow("Category", document.category.displayName)
            detailRow("Segments", "\(document.segments.count)")
            detailRow("Words", "\(document.previewSnippet.split(whereSeparator: { $0.isWhitespace }).count)")

            Divider().opacity(0.35)

            Text("EXPORT FORMATS")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.secondaryText)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(TranscriptExportFormat.allCases) { fmt in
                    Button(fmt.badgeTitle) {
                        TranscriptExporter.saveInteractive(document: document, format: fmt)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.secondaryText)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.primaryText)
        }
    }

    // MARK: - Actions

    private func commitSpeakerRename(_ spkID: Int32) {
        let name = localState.editingSpeakerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        documentStore.renameSpeaker(inDocumentID: document.id, speakerID: spkID, to: name)
        localState.editingSpeakerID = nil
    }

    private func addCustomSpeaker() {
        let name = localState.newSpeakerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        _ = documentStore.addCustomSpeaker(inDocumentID: document.id, name: name)
        localState.newSpeakerDraft = ""
    }

    private func renderedCopyText() -> String {
        switch localState.activeSection {
        case .transcript:
            return TranscriptFormatter.renderPlainText(
                segments: document.segments,
                includeTimestamps: true,
                speakerNames: document.speakerNames
            )
        case .summary:
            return document.summaryMarkdown ?? ""
        case .chat:
            return document.qaHistory.map { "Q: \($0.question)\n\nA: \($0.answer)" }.joined(separator: "\n\n---\n\n")
        }
    }

    private func resolveActiveAI() -> (provider: AIProviderKind, model: String, key: String)? {
        let settings = settingsStore.settings
        let candidates = AIPostProcessor.fallbackCandidates(
            fromPrimary: settings.aiProvider == .off ? .google : settings.aiProvider,
            primaryKeyIndex: nil,
            settings: settings,
            secrets: secretsStore
        )
        if settings.aiProvider != .off {
            if settings.aiProvider.requiresAPIKey {
                let keys = secretsStore.apiKeys(for: settings.aiProvider)
                let idx = secretsStore.bestAvailableKeyIndex(for: settings.aiProvider)
                let key = (keys.indices.contains(idx) ? keys[idx] : keys.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty {
                    return (settings.aiProvider, settings.selectedModel(for: settings.aiProvider), key)
                }
            } else {
                return (settings.aiProvider, settings.selectedModel(for: settings.aiProvider), "")
            }
        }
        if let first = candidates.first {
            return (first.provider, first.model, first.apiKey)
        }
        return nil
    }

    private func generateSummary() {
        guard let ai = resolveActiveAI() else {
            localState.statusError = "Configure an AI provider & API key in the AI tab first."
            return
        }
        localState.isGeneratingSummary = true
        localState.statusError = nil
        let docSnapshot = document
        let settings = settingsStore.settings
        let incTS = localState.summaryIncludeTimestamps
        let incSpk = localState.summaryIncludeSpeakers
        let sections = localState.summaryUseSections
        let bullets = localState.summaryUseBullets

        Task {
            do {
                let md = try await AIPostProcessor.summarizeDocument(
                    docSnapshot,
                    includeTimestamps: incTS,
                    includeSpeakers: incSpk,
                    useSections: sections,
                    useBullets: bullets,
                    settings: settings,
                    apiKey: ai.key,
                    providerOverride: ai.provider,
                    modelOverride: ai.model
                )
                await MainActor.run {
                    var updated = document
                    updated.summaryMarkdown = md
                    documentStore.updateDocument(updated)
                    localState.isGeneratingSummary = false
                }
            } catch {
                await MainActor.run {
                    localState.isGeneratingSummary = false
                    localState.statusError = error.localizedDescription
                }
            }
        }
    }

    private func translateSegments() {
        guard let ai = resolveActiveAI() else {
            localState.statusError = "Configure an AI provider & API key in the AI tab to translate."
            return
        }
        let targetCode = localState.selectedTranslateTargetCode
        let targetName = DictationLanguageOption.translationTargets.first(where: { $0.code == targetCode })?.name ?? targetCode
        localState.isTranslating = true
        localState.statusError = nil
        let docSnapshot = document
        let settings = settingsStore.settings

        Task {
            do {
                let translated = try await AIPostProcessor.translateSegments(
                    docSnapshot.segments,
                    targetLanguageName: targetName,
                    settings: settings,
                    apiKey: ai.key,
                    providerOverride: ai.provider,
                    modelOverride: ai.model
                )
                await MainActor.run {
                    var updated = document
                    updated.translatedLanguageCode = targetCode
                    updated.translatedSegments = translated
                    documentStore.updateDocument(updated)
                    localState.showSideBySideTranslation = true
                    localState.activeSection = .transcript
                    localState.isTranslating = false
                }
            } catch {
                await MainActor.run {
                    localState.isTranslating = false
                    localState.statusError = error.localizedDescription
                }
            }
        }
    }

    private func submitChatQuestion() {
        let q = localState.chatQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        guard let ai = resolveActiveAI() else {
            localState.statusError = "Configure an AI provider & API key in the AI tab first."
            return
        }
        localState.chatQuestion = ""
        localState.isAskingChat = true
        localState.statusError = nil
        let docSnapshot = document
        let settings = settingsStore.settings
        let body = TranscriptFormatter.renderPlainText(
            segments: docSnapshot.segments,
            includeTimestamps: true,
            speakerNames: docSnapshot.speakerNames
        )

        Task {
            do {
                let ans = try await AIPostProcessor.askMeetingQuestion(
                    q,
                    transcriptWithSpeakers: body,
                    settings: settings,
                    apiKey: ai.key,
                    providerOverride: ai.provider,
                    modelOverride: ai.model
                )
                await MainActor.run {
                    var updated = document
                    updated.qaHistory.append(DocumentQAEntry(question: q, answer: ans))
                    documentStore.updateDocument(updated)
                    localState.isAskingChat = false
                }
            } catch {
                await MainActor.run {
                    localState.isAskingChat = false
                    localState.statusError = error.localizedDescription
                }
            }
        }
    }

    private func formatSec(_ secs: Double) -> String {
        let total = max(0, Int(secs))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }
}

private struct InteractiveWordSpan: Equatable {
    let range: NSRange
    let t0Ms: Int64
    let t1Ms: Int64
}

private final class WordSyncTextView: NSTextView {
    var wordSpans: [InteractiveWordSpan] = []
    var renderedText: String = ""
    var lastActiveWordIdx: Int? = -999
    var onSeekMs: ((Int64) -> Void)?

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        guard !wordSpans.isEmpty else { return }
        let sel = selectedRange()
        let idx: Int
        if sel.length > 0 && sel.location != NSNotFound {
            idx = sel.location
        } else {
            let pt = convert(event.locationInWindow, from: nil)
            let charIdx = characterIndexForInsertion(at: pt)
            if charIdx != NSNotFound {
                idx = charIdx
            } else if sel.location != NSNotFound {
                idx = sel.location
            } else {
                return
            }
        }
        if let exact = wordSpans.first(where: { idx >= $0.range.location && idx <= NSMaxRange($0.range) }) {
            onSeekMs?(exact.t0Ms)
        } else if let nearest = wordSpans.min(by: {
            min(abs(idx - $0.range.location), abs(idx - NSMaxRange($0.range)))
                < min(abs(idx - $1.range.location), abs(idx - NSMaxRange($1.range)))
        }) {
            onSeekMs?(nearest.t0Ms)
        }
    }
}

private struct InteractiveWordTranscriptView: NSViewRepresentable {
    let segments: [TranscriptSegmentItem]
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let playheadMs: Int64?
    let isDark: Bool
    let accent: Color
    let onSeekMs: (Int64) -> Void

    func makeNSView(context: Context) -> WordSyncTextView {
        let tv = WordSyncTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.backgroundColor = .clear
        tv.isRichText = true
        tv.importsGraphics = false
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        return tv
    }

    func updateNSView(_ tv: WordSyncTextView, context: Context) {
        tv.onSeekMs = onSeekMs
        let (fullText, spans) = Self.buildTextAndSpans(from: segments)

        let activeIdx: Int? = {
            guard let ms = playheadMs else { return nil }
            if let exact = spans.firstIndex(where: { ms >= $0.t0Ms && ms < $0.t1Ms }) {
                return exact
            }
            return spans.lastIndex(where: { ms >= $0.t0Ms })
        }()

        let textChanged = (tv.renderedText != fullText) || (tv.wordSpans != spans)
        let highlightChanged = (tv.lastActiveWordIdx != activeIdx)
        guard textChanged || highlightChanged else { return }

        let baseColor = isDark
            ? NSColor.white.withAlphaComponent(0.95)
            : NSColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1.0)
        let spokenColor = isDark
            ? NSColor.white
            : NSColor.black
        let highlightBg = NSColor(accent).withAlphaComponent(isDark ? 0.32 : 0.20)
        let regularFont = NSFont.systemFont(ofSize: fontSize)
        let activeFont = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let paraStyle = NSMutableParagraphStyle()
        paraStyle.lineSpacing = lineSpacing

        let attr = NSMutableAttributedString(
            string: fullText,
            attributes: [
                .font: regularFont,
                .foregroundColor: baseColor,
                .paragraphStyle: paraStyle
            ]
        )

        if let activeIdx, spans.indices.contains(activeIdx), let tvLen = Optional((fullText as NSString).length) {
            let activeSpan = spans[activeIdx]
            if NSMaxRange(activeSpan.range) <= tvLen {
                attr.addAttributes([
                    .backgroundColor: highlightBg,
                    .foregroundColor: spokenColor,
                    .font: activeFont
                ], range: activeSpan.range)
            }
        }

        let prevSelection = tv.selectedRange()
        tv.textStorage?.setAttributedString(attr)
        let totalLen = (fullText as NSString).length
        if prevSelection.location + prevSelection.length <= totalLen {
            tv.setSelectedRange(prevSelection)
        }

        tv.renderedText = fullText
        tv.wordSpans = spans
        tv.lastActiveWordIdx = activeIdx
        if textChanged {
            tv.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WordSyncTextView, context: Context) -> CGSize? {
        let width = max(60, proposal.width ?? nsView.bounds.width)
        guard let tc = nsView.textContainer, let lm = nsView.layoutManager else { return nil }
        if abs(tc.containerSize.width - width) > 0.5 || tc.containerSize.height != .greatestFiniteMagnitude {
            tc.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        return CGSize(width: width, height: max(fontSize + 4, ceil(used.height + 2)))
    }

    private static func normalizeWordKey(_ s: String) -> String {
        String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func buildTextAndSpans(from segments: [TranscriptSegmentItem]) -> (String, [InteractiveWordSpan]) {
        var combined = ""
        var spans: [InteractiveWordSpan] = []

        for (segIdx, seg) in segments.enumerated() {
            if segIdx > 0 && !combined.isEmpty {
                combined += " "
            }
            let baseOffset = (combined as NSString).length
            let segText = seg.text
            let nsSeg = segText as NSString
            let segLen = max(1, nsSeg.length)
            let segDur = max(Int64(100), seg.t1Ms - seg.t0Ms)

            var rawRanges: [NSRange] = []
            var scanIdx = 0
            while scanIdx < nsSeg.length {
                let ch = nsSeg.character(at: scanIdx)
                let scalar = UnicodeScalar(ch)
                let isWS = scalar.map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false
                if isWS {
                    scanIdx += 1
                    continue
                }
                let wordStart = scanIdx
                while scanIdx < nsSeg.length {
                    let c = nsSeg.character(at: scanIdx)
                    let sc = UnicodeScalar(c)
                    let ws = sc.map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false
                    if ws { break }
                    scanIdx += 1
                }
                let wordLen = scanIdx - wordStart
                if wordLen > 0 {
                    rawRanges.append(NSRange(location: wordStart, length: wordLen))
                }
            }

            if let nativeWords = seg.words, !nativeWords.isEmpty, !rawRanges.isEmpty {
                if rawRanges.count == nativeWords.count {
                    for (r, nw) in zip(rawRanges, nativeWords) {
                        let wT0 = nw.t0Ms
                        let wT1 = max(wT0 + 60, nw.t1Ms)
                        spans.append(
                            InteractiveWordSpan(
                                range: NSRange(location: baseOffset + r.location, length: r.length),
                                t0Ms: wT0,
                                t1Ms: wT1
                            )
                        )
                    }
                } else {
                    var nwCursor = 0
                    let rCount = rawRanges.count
                    for (idx, r) in rawRanges.enumerated() {
                        let tokenStr = nsSeg.substring(with: r)
                        let key = normalizeWordKey(tokenStr)
                        var chosenNW: TranscriptWordTiming?
                        if !key.isEmpty {
                            let limit = min(nativeWords.count, nwCursor + 4)
                            for k in nwCursor..<limit {
                                if normalizeWordKey(nativeWords[k].text) == key {
                                    chosenNW = nativeWords[k]
                                    nwCursor = k + 1
                                    break
                                }
                            }
                        }
                        if let nw = chosenNW {
                            let wT0 = nw.t0Ms
                            let wT1 = max(wT0 + 60, nw.t1Ms)
                            spans.append(
                                InteractiveWordSpan(
                                    range: NSRange(location: baseOffset + r.location, length: r.length),
                                    t0Ms: wT0,
                                    t1Ms: wT1
                                )
                            )
                        } else {
                            let propIdx = min(
                                nativeWords.count - 1,
                                max(0, Int((Double(idx) / Double(max(1, rCount))) * Double(nativeWords.count)))
                            )
                            let nw = nativeWords[propIdx]
                            let wT0 = nw.t0Ms
                            let wT1 = max(wT0 + 60, nw.t1Ms)
                            spans.append(
                                InteractiveWordSpan(
                                    range: NSRange(location: baseOffset + r.location, length: r.length),
                                    t0Ms: wT0,
                                    t1Ms: wT1
                                )
                            )
                        }
                    }
                }
            } else {
                for r in rawRanges {
                    let frac0 = Double(r.location) / Double(segLen)
                    let frac1 = Double(NSMaxRange(r)) / Double(segLen)
                    let wT0 = seg.t0Ms + Int64(frac0 * Double(segDur))
                    let wT1 = max(wT0 + 60, seg.t0Ms + Int64(frac1 * Double(segDur)))
                    spans.append(
                        InteractiveWordSpan(
                            range: NSRange(location: baseOffset + r.location, length: r.length),
                            t0Ms: wT0,
                            t1Ms: wT1
                        )
                    )
                }
            }
            combined += segText
        }

        return (combined, spans)
    }
}
