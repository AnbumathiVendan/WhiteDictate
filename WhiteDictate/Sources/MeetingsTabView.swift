import AppKit
import Combine
import SwiftUI

@MainActor
final class MeetingsTabLocalState: ObservableObject {
    @Published var newBlacklistApp: String = ""
    @Published var showLiveNotePicker: Bool = false
    @Published var runningApps: [RunningAudioApp] = SystemAudioRecorder.instantRunningApps()
    @Published var isLoadingApps: Bool = false
    let multiSelect = MultiSelectTracker<UUID>()
    private var selectCancellable: AnyCancellable?

    init() {
        selectCancellable = multiSelect.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}

struct MeetingsTabView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var notetakerManager: NotetakerManager
    @ObservedObject var meetingCoordinator: MeetingCoordinator
    @ObservedObject var coordinator: DictationCoordinator
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var documentStore: TranscriptDocumentStore
    @ObservedObject var scrollState: SettingsWindowLocalState
    @ObservedObject private var localState = MeetingsTabLocalState()
    let isDark: Bool
    let onOpenDocument: (TranscriptDocument) -> Void

    private var accentBlue: Color {
        ThemePalette.accentColor(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private var accentFg: Color {
        ThemePalette.accentForeground(hex: settingsStore.settings.accentColorHex, isDark: isDark)
    }

    private var palette: ThemePalette {
        ThemePalette(isDark: isDark)
    }

    private let commonMeetingApps = ["Zoom", "Google Meet", "Microsoft Teams", "Discord", "Cisco Webex", "Slack Huddle", "FaceTime"]

    var body: some View {
        SearchScrollContainer(
            pendingAnchor: $scrollState.pendingScrollAnchor,
            highlightedAnchor: $scrollState.highlightedAnchor
        ) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Live Notes")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(palette.primaryText)
                        Text("Record meetings (Mic + System Audio) or YouTube/lecture audio (System Only), separate speakers locally, and summarize with AI.")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                    }

                    Spacer()

                    if meetingCoordinator.state != .idle {
                        Button {
                            meetingCoordinator.onOpenPanelRequested?()
                        } label: {
                            Label("Show Live Window", systemImage: "macwindow")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                    }

                    Button {
                        if meetingCoordinator.state == .recording {
                            meetingCoordinator.stopAndSummarize()
                        } else if meetingCoordinator.state == .idle {
                            localState.showLiveNotePicker = true
                        } else {
                            meetingCoordinator.onOpenPanelRequested?()
                        }
                    } label: {
                        Label(
                            meetingCoordinator.state == .recording ? "Stop Live Note" : "New Live Note",
                            systemImage: meetingCoordinator.state == .recording ? "stop.circle.fill" : "waveform.and.mic"
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(meetingCoordinator.state == .recording ? .white : accentFg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(meetingCoordinator.state == .recording ? .red : accentBlue)
                    .disabled(coordinator.state != .idle)
                    .popover(isPresented: $localState.showLiveNotePicker, arrowEdge: .bottom) {
                        LiveNoteSourcePopover(
                            accent: accentBlue,
                            accentFg: accentFg,
                            selectedMicUID: settingsStore.settings.selectedInputDeviceUID,
                            onSelectMic: { uid in
                                settingsStore.settings.selectedInputDeviceUID = uid
                            },
                            onStartSession: { includeMic, includeSys, label, bundleID in
                                localState.showLiveNotePicker = false
                                meetingCoordinator.startLiveNote(
                                    includeMicrophone: includeMic,
                                    includeSystemAudio: includeSys,
                                    sourceLabel: label,
                                    targetApplicationBundleID: bundleID
                                )
                            }
                        )
                    }
                }
                .padding(.top, 18)

                meetingCaptureSection
                    .settingAnchor("meeting_recorder", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                autoDetectBlacklistSection
                    .settingAnchor("meeting_blacklist", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                diarizationSection
                    .settingAnchor("speaker_diarization", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 12)

                savedMeetingsSection
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
    }

    private var meetingCaptureSection: some View {
        cardShell(title: "Capture, Privacy & Auto-Detection") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Capture System Audio (Zoom / Meet / Teams / Discord)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                        Text("Records remote speakers alongside your microphone via macOS ScreenCaptureKit.")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                    Toggle("", isOn: $settingsStore.settings.meetingCaptureSystemAudio)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                if settingsStore.settings.meetingCaptureSystemAudio && !SystemAudioRecorder.hasScreenAudioPermission() {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                        Text("Screen & System Audio Recording permission is required to hear other call participants.")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaryText)
                        Spacer()
                        Button("Open Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.12)))
                }

                Divider().opacity(0.35)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hide Meeting Notetaker Window During Screen Sharing")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                        Text("When turned on, other participants won't see the floating meeting panel if you share your screen.")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                    Toggle("", isOn: $settingsStore.settings.meetingHideFromScreenShare)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                Divider().opacity(0.35)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-Detect Active Meetings")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                        Text("Shows a 1-click Record prompt when Google Meet, Zoom, Teams, or Discord starts a call.")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                    Toggle("", isOn: $settingsStore.settings.meetingAutoDetectCalls)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                if settingsStore.settings.meetingAutoDetectCalls {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto-Start Without Asking")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(palette.primaryText)
                            Text("Immediately start meeting recording as soon as a call opens instead of prompting.")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.secondaryText)
                        }
                        Spacer()
                        Toggle("", isOn: $settingsStore.settings.meetingAutoStartWithoutPrompt)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(.leading, 12)
                }

                Divider().opacity(0.35)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Include Timestamps")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                        Text("Prefix each transcribed meeting line with its timestamp.")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                    Toggle("", isOn: $settingsStore.settings.meetingIncludeTimestamps)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
    }

    private var autoDetectBlacklistSection: some View {
        let blacklist = settingsStore.settings.meetingAutoDetectBlacklist
        let availablePresets = commonMeetingApps.filter { app in
            !blacklist.contains(where: { $0.caseInsensitiveCompare(app) == .orderedSame })
        }

        return cardShell(title: "Auto-Detect Blacklist") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Apps listed here will not trigger the automatic meeting popup. You can still start recording manually anytime.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.secondaryText)

                HStack(spacing: 8) {
                    if !availablePresets.isEmpty {
                        Menu("+ Blacklist App") {
                            ForEach(availablePresets, id: \.self) { app in
                                Button(app) { addBlacklistApp(app) }
                            }
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)
                    }

                    TextField("Or type app name (e.g. Discord)…", text: $localState.newBlacklistApp)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit {
                            addBlacklistApp(localState.newBlacklistApp)
                            localState.newBlacklistApp = ""
                        }

                    Button("Add") {
                        addBlacklistApp(localState.newBlacklistApp)
                        localState.newBlacklistApp = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentBlue)
                    .foregroundStyle(accentFg)
                    .controlSize(.small)
                    .disabled(localState.newBlacklistApp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if blacklist.isEmpty {
                    Text("No apps blacklisted.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(blacklist, id: \.self) { appName in
                            HStack(spacing: 6) {
                                Text(appName)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(palette.primaryText)
                                Spacer(minLength: 4)
                                Button {
                                    settingsStore.settings.meetingAutoDetectBlacklist.removeAll {
                                        $0.caseInsensitiveCompare(appName) == .orderedSame
                                    }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(palette.secondaryText)
                                }
                                .buttonStyle(.plain)
                                .help("Remove \(appName) from blacklist")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.cardBackground))
                        }
                    }
                }
            }
        }
    }

    private var diarizationSection: some View {
        let diarizerDownload = modelManager.activeDownloads[DiarizationModelInfo.sortformer.id]
        return cardShell(title: "Speaker Diarization (On-Device)") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Identify Speakers (Person 1 / Person 2 + Names)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                        Text("Runs Sortformer v2.1 (139 MB) locally to separate voices, infer spoken names, and let you rename speakers.")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                    Toggle("", isOn: $settingsStore.settings.meetingEnableDiarization)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Image(systemName: modelManager.isDiarizerInstalled ? "checkmark.circle.fill" : "arrow.down.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(modelManager.isDiarizerInstalled ? Color(red: 0.25, green: 0.85, blue: 0.50) : accentBlue)
                    Text(DiarizationModelInfo.sortformer.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                    Text(DiarizationModelInfo.sortformer.formattedSize)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    if let dl = diarizerDownload {
                        ProgressView(value: dl.fractionCompleted)
                            .frame(width: 90)
                            .tint(accentBlue)
                        Button("Cancel") {
                            modelManager.cancelDownload(id: DiarizationModelInfo.sortformer.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    } else if modelManager.isDiarizerInstalled {
                        Button("Remove") {
                            modelManager.deleteDiarizer()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    } else {
                        Button("Download (139 MB)") {
                            modelManager.downloadDiarizer()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accentBlue)
                        .foregroundStyle(accentFg)
                        .controlSize(.mini)
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.cardBackground))
            }
        }
    }

    private var savedMeetingsSection: some View {
        let meetings = documentStore.liveNoteDocuments
        let orderedIDs = meetings.map(\.id)
        let selectedCount = localState.multiSelect.selectedIDs.count

        return cardShell(title: "Saved Live Notes (\(meetings.count))") {
            VStack(alignment: .leading, spacing: 10) {
                if !meetings.isEmpty {
                    HStack(spacing: 8) {
                        if selectedCount > 0 {
                            Menu("Move to Folder") {
                                Button("Unfiled") {
                                    documentStore.moveDocuments(ids: localState.multiSelect.selectedIDs, toFolderID: nil)
                                    localState.multiSelect.clear()
                                }
                                ForEach(documentStore.folders) { folder in
                                    Button(folder.name) {
                                        documentStore.moveDocuments(ids: localState.multiSelect.selectedIDs, toFolderID: folder.id)
                                        localState.multiSelect.clear()
                                    }
                                }
                            }
                            .menuStyle(.borderedButton)
                            .controlSize(.small)

                            Button("Delete (\(selectedCount))", role: .destructive) {
                                let selectedIDs = localState.multiSelect.selectedIDs
                                let count = selectedIDs.count
                                scrollState.pendingDelete = PendingDeleteConfirmation(
                                    title: "Delete \(count) Live Note\(count == 1 ? "" : "s")?",
                                    message: "The selected Live Note\(count == 1 ? "" : "s"), transcript\(count == 1 ? "" : "s"), History record\(count == 1 ? "" : "s"), and saved audio file\(count == 1 ? "" : "s") will be permanently deleted.",
                                    confirmLabel: "Delete"
                                ) {
                                    documentStore.deleteDocuments(ids: selectedIDs)
                                    localState.multiSelect.clear()
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("Clear") { localState.multiSelect.clear() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.secondaryText)
                        } else {
                            Button("Select All") { localState.multiSelect.selectAll(orderedIDs) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                        Spacer()
                    }
                }

                if meetings.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 22))
                            .foregroundStyle(palette.secondaryText)
                        Text("No Live Notes yet")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                        Text("Click New Live Note above to record Mic + System Audio or System Audio Only, or turn on Auto-Detect for meetings.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(meetings) { doc in
                            let checked = localState.multiSelect.selectedIDs.contains(doc.id)
                            HStack(spacing: 10) {
                                Button {
                                    localState.multiSelect.toggle(id: doc.id, orderedIDs: orderedIDs)
                                } label: {
                                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 15))
                                        .foregroundStyle(checked ? accentBlue : palette.secondaryText)
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Click to select • Shift+Click to select range")

                                Button {
                                    onOpenDocument(doc)
                                } label: {
                                    HStack(spacing: 12) {
                                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                                            .fill(accentBlue)
                                            .frame(width: 3, height: 32)

                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(doc.title)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(palette.primaryText)
                                                    .lineLimit(1)
                                                if let fID = doc.folderID,
                                                   let folder = documentStore.folders.first(where: { $0.id == fID }) {
                                                    Text(folder.name)
                                                        .font(.system(size: 10, weight: .medium))
                                                        .foregroundStyle(palette.secondaryText)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 1.5)
                                                        .background(Capsule().fill(palette.cardBackground))
                                                }
                                            }
                                            HStack(spacing: 6) {
                                                Text(doc.createdAt.formatted(date: .abbreviated, time: .shortened))
                                                Text("•")
                                                Text(doc.formattedDuration)
                                                if !doc.distinctSpeakerIDs.isEmpty {
                                                    Text("•")
                                                    Text("\(doc.distinctSpeakerIDs.count) speaker\(doc.distinctSpeakerIDs.count == 1 ? "" : "s")")
                                                }
                                            }
                                            .font(.system(size: 11))
                                            .foregroundStyle(palette.secondaryText)
                                        }

                                        Spacer()

                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(palette.secondaryText)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(checked ? accentBlue.opacity(isDark ? 0.14 : 0.08) : palette.cardBackground)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(checked ? accentBlue.opacity(0.55) : Color.clear, lineWidth: 1)
                                    )
                            )
                            .settingAnchor("doc_\(doc.id.uuidString)", highlightedID: scrollState.highlightedAnchor, accent: accentBlue, cornerRadius: 10)
                        }
                    }
                }
            }
        }
    }

    private func addBlacklistApp(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !settingsStore.settings.meetingAutoDetectBlacklist.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            settingsStore.settings.meetingAutoDetectBlacklist.append(trimmed)
        }
    }

    private func cardShell<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(palette.secondaryText)
                .padding(.leading, 4)

            content()
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(palette.divider, lineWidth: 1)
                        )
                )
        }
    }
}
