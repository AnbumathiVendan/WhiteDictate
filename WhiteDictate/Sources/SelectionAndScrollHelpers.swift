import AppKit
import SwiftUI

/// Tracks checkbox multi-selection with Shift-click contiguous range selection across ordered rows.
@MainActor
final class MultiSelectTracker<ID: Hashable>: ObservableObject {
    @Published var selectedIDs: Set<ID> = []
    private var anchorID: ID?

    func toggle(id: ID, orderedIDs: [ID], isShiftPressed: Bool = NSEvent.modifierFlags.contains(.shift)) {
        if isShiftPressed,
           let anchor = anchorID,
           let startIdx = orderedIDs.firstIndex(of: anchor),
           let endIdx = orderedIDs.firstIndex(of: id) {
            let low = min(startIdx, endIdx)
            let high = max(startIdx, endIdx)
            let rangeIDs = orderedIDs[low...high]
            selectedIDs.formUnion(rangeIDs)
        } else if selectedIDs.contains(id) {
            selectedIDs.remove(id)
            anchorID = id
        } else {
            selectedIDs.insert(id)
            anchorID = id
        }
    }

    func selectAll(_ orderedIDs: [ID]) {
        selectedIDs = Set(orderedIDs)
        anchorID = orderedIDs.first
    }

    func clear() {
        selectedIDs.removeAll()
        anchorID = nil
    }
}

/// Wraps horizontal SwiftUI content inside an AppKit NSScrollView that supports left-click drag-to-scroll
/// cleanly while still passing normal clicks (< 5pt movement) through to buttons & cards.
struct HorizontalDragScrollView<Content: View>: NSViewRepresentable {
    let height: CGFloat
    let content: Content

    init(height: CGFloat, @ViewBuilder content: () -> Content) {
        self.height = height
        self.content = content()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> DragPanNSScrollView {
        let scrollView = DragPanNSScrollView()
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none

        let hosting = NSHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = hosting

        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            hosting.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),
            hosting.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
        ])

        context.coordinator.hostingView = hosting
        scrollView.installDragMonitor()
        return scrollView
    }

    func updateNSView(_ nsView: DragPanNSScrollView, context: Context) {
        context.coordinator.hostingView?.rootView = content
    }

    @MainActor
    final class Coordinator {
        var hostingView: NSHostingView<Content>?
    }
}

final class DragPanNSScrollView: NSScrollView {
    private var monitor: Any?
    private var isTrackingDrag = false
    private var didPan = false
    private var downScreenPoint: NSPoint = .zero
    private var initialOriginX: CGFloat = 0

    func installDragMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            return self.handleMouseEvent(event)
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func handleMouseEvent(_ event: NSEvent) -> NSEvent? {
        guard let window = self.window, event.window === window else {
            return event
        }

        switch event.type {
        case .leftMouseDown:
            let ptInView = self.convert(event.locationInWindow, from: nil)
            guard self.bounds.contains(ptInView) else {
                isTrackingDrag = false
                didPan = false
                return event
            }
            isTrackingDrag = true
            didPan = false
            downScreenPoint = event.locationInWindow
            initialOriginX = self.contentView.bounds.origin.x
            return event

        case .leftMouseDragged:
            guard isTrackingDrag else { return event }
            let dx = event.locationInWindow.x - downScreenPoint.x
            let dy = event.locationInWindow.y - downScreenPoint.y
            if !didPan {
                if abs(dx) > 5 && abs(dx) >= abs(dy) {
                    didPan = true
                } else {
                    return event
                }
            }
            let docWidth = self.documentView?.frame.width ?? 0
            let clipWidth = self.contentView.bounds.width
            let maxX = max(0, docWidth - clipWidth)
            let targetX = max(0, min(maxX, initialOriginX - dx))
            self.contentView.scroll(to: NSPoint(x: targetX, y: self.contentView.bounds.origin.y))
            self.reflectScrolledClipView(self.contentView)
            return nil

        case .leftMouseUp:
            let wasPanning = didPan
            isTrackingDrag = false
            didPan = false
            return wasPanning ? nil : event

        default:
            return event
        }
    }
}

/// Shared payload & modifier for destructive delete confirmations across History, Dictations, Meetings, Transcriptions, Notetaker, General, and Folders.
struct PendingDeleteConfirmation: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let confirmLabel: String
    let onConfirm: () -> Void
}

extension View {
    func deleteConfirmationAlert(_ item: Binding<PendingDeleteConfirmation?>) -> some View {
        alert(
            item.wrappedValue?.title ?? "Confirm Delete",
            isPresented: Binding(
                get: { item.wrappedValue != nil },
                set: { if !$0 { item.wrappedValue = nil } }
            ),
            presenting: item.wrappedValue
        ) { payload in
            Button(payload.confirmLabel, role: .destructive) {
                payload.onConfirm()
                item.wrappedValue = nil
            }
            Button("Cancel", role: .cancel) {
                item.wrappedValue = nil
            }
        } message: { payload in
            Text(payload.message)
        }
    }
}

/// Full-pane translucent drop target overlay (ChatGPT / Gemini style).
struct FullWindowFileDropOverlay: View {
    let title: String
    let subtitle: String
    let accent: Color
    let isDark: Bool

    var body: some View {
        ZStack {
            (isDark ? Color.black.opacity(0.60) : Color.white.opacity(0.76))
                .background(.ultraThinMaterial)

            VStack(spacing: 12) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(isDark ? Color.white : Color(white: 0.08))
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(isDark ? Color.white.opacity(0.65) : Color.black.opacity(0.60))
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 28)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isDark ? Color(white: 0.12).opacity(0.92) : Color.white.opacity(0.92))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(accent, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                    )
            )
            .shadow(color: Color.black.opacity(0.28), radius: 22, y: 10)
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

@MainActor
final class LiveNotePopoverLocalState: ObservableObject {
    @Published var includeMicrophone: Bool = true
    @Published var includeSystemAudio: Bool = true
    @Published var showMicList: Bool = false
    @Published var showSourceOptions: Bool = false
    @Published var captureSpecificApp: Bool = false
    @Published var selectedApp: RunningAudioApp?
    @Published var confirmingStart: Bool = false
    @Published var runningApps: [RunningAudioApp] = SystemAudioRecorder.instantRunningApps()
    @Published var inputDevices: [AudioInputDevice] = AudioDeviceHelper.listInputDevices()

    func refreshDevicesAndApps() {
        inputDevices = AudioDeviceHelper.listInputDevices()
        runningApps = SystemAudioRecorder.instantRunningApps()
    }
}

/// Renders an app's real macOS icon cleanly without blank/white fallback squares.
struct RunningAppIconView: View {
    let app: RunningAudioApp
    var size: CGFloat = 18

    var body: some View {
        if let nsIcon = app.resolveAppIcon() {
            Image(nsImage: nsIcon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: max(3, size * 0.22), style: .continuous))
        } else {
            Image(systemName: "macwindow")
                .font(.system(size: size * 0.65, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}

/// Shared popover for starting a Live Note with independent Microphone & System Audio checkboxes,
/// mic device selector, conditional Specific App picker with real app icons, and explicit start confirmation.
struct LiveNoteSourcePopover: View {
    let accent: Color
    let accentFg: Color
    let selectedMicUID: String?
    let onSelectMic: (String?) -> Void
    let onStartSession: (_ includeMicrophone: Bool, _ includeSystemAudio: Bool, _ sourceLabel: String, _ targetBundleID: String?) -> Void
    @StateObject private var local = LiveNotePopoverLocalState()

    private var selectedMicLabel: String {
        if let uid = selectedMicUID,
           let dev = local.inputDevices.first(where: { $0.uid == uid }) {
            return dev.name
        }
        return "System Default Mic"
    }

    private var resolvedSourceLabel: String {
        if local.includeSystemAudio {
            if local.captureSpecificApp, let app = local.selectedApp {
                return app.name
            }
            return local.includeMicrophone ? "Live Note" : "System Audio"
        }
        return "Mic Live Note"
    }

    private var confirmationSummary: String {
        var parts: [String] = []
        if local.includeMicrophone {
            parts.append("Microphone (\(selectedMicLabel))")
        }
        if local.includeSystemAudio {
            if local.captureSpecificApp, let app = local.selectedApp {
                parts.append("\(app.name) audio only")
            } else {
                parts.append("Entire System Audio")
            }
        }
        return parts.joined(separator: " + ")
    }

    var body: some View {
        let listHeight: CGFloat = local.runningApps.isEmpty
            ? 46
            : min(190, max(64, CGFloat(local.runningApps.count) * 34))

        VStack(alignment: .leading, spacing: 11) {
            if local.confirmingStart {
                confirmationView
            } else {
                Text("Start Live Note")
                    .font(.system(size: 13.5, weight: .bold))

                // 1. Microphone Checkbox + Device Selector
                VStack(alignment: .leading, spacing: 7) {
                    checkboxRow(
                        title: "Microphone",
                        subtitle: "Record your voice alongside audio",
                        icon: "mic.fill",
                        isOn: local.includeMicrophone
                    ) {
                        local.includeMicrophone.toggle()
                    }

                    if local.includeMicrophone {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text("Mic Input")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    local.inputDevices = AudioDeviceHelper.listInputDevices()
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        local.showMicList.toggle()
                                        if local.showMicList { local.showSourceOptions = false }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(selectedMicLabel)
                                            .font(.system(size: 11, weight: .medium))
                                            .lineLimit(1)
                                        Image(systemName: local.showMicList ? "chevron.up" : "chevron.down")
                                            .font(.system(size: 9))
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.08)))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }

                            if local.showMicList {
                                VStack(spacing: 3) {
                                    inlinePickRow(title: "System Default Mic", isSelected: selectedMicUID == nil) {
                                        onSelectMic(nil)
                                        DispatchQueue.main.async { local.showMicList = false }
                                    }
                                    ForEach(local.inputDevices) { dev in
                                        inlinePickRow(title: dev.name, isSelected: selectedMicUID == dev.uid) {
                                            onSelectMic(dev.uid)
                                            DispatchQueue.main.async { local.showMicList = false }
                                        }
                                    }
                                }
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
                            }
                        }
                        .padding(.leading, 26)
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.045)))

                // 2. System Audio Checkbox + Inline Target Source Selector
                VStack(alignment: .leading, spacing: 8) {
                    checkboxRow(
                        title: "System Audio",
                        subtitle: "Record Mac audio (calls, YouTube, lectures)",
                        icon: "speaker.wave.2.fill",
                        isOn: local.includeSystemAudio
                    ) {
                        local.includeSystemAudio.toggle()
                        if !local.includeSystemAudio {
                            local.captureSpecificApp = false
                            local.showSourceOptions = false
                            local.selectedApp = nil
                        }
                    }

                    if local.includeSystemAudio {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("Source")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        local.showSourceOptions.toggle()
                                        if local.showSourceOptions { local.showMicList = false }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(local.captureSpecificApp
                                             ? (local.selectedApp?.name ?? "Specific App Audio…")
                                             : "Entire System Audio")
                                            .font(.system(size: 11, weight: .medium))
                                            .lineLimit(1)
                                        Image(systemName: local.showSourceOptions ? "chevron.up" : "chevron.down")
                                            .font(.system(size: 9))
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.08)))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }

                            if local.showSourceOptions {
                                VStack(spacing: 3) {
                                    inlinePickRow(title: "Entire System Audio", isSelected: !local.captureSpecificApp) {
                                        DispatchQueue.main.async {
                                            local.captureSpecificApp = false
                                            local.selectedApp = nil
                                            local.showSourceOptions = false
                                        }
                                    }
                                    inlinePickRow(title: "Record Specific App Audio…", isSelected: local.captureSpecificApp) {
                                        DispatchQueue.main.async {
                                            local.refreshDevicesAndApps()
                                            local.captureSpecificApp = true
                                            local.showSourceOptions = false
                                        }
                                    }
                                }
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
                            }
                        }
                        .padding(.leading, 26)

                        if local.captureSpecificApp {
                            Divider()

                            HStack {
                                Text("SELECT RUNNING APP")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    local.refreshDevicesAndApps()
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Refresh running apps")
                            }

                            if local.runningApps.isEmpty {
                                Text("No other foreground apps open.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, minHeight: 38, alignment: .center)
                            } else {
                                ScrollView {
                                    VStack(spacing: 4) {
                                        ForEach(local.runningApps) { app in
                                            let isChosen = (local.selectedApp?.bundleIdentifier == app.bundleIdentifier)
                                            Button {
                                                local.selectedApp = app
                                                withAnimation(.easeOut(duration: 0.14)) {
                                                    local.confirmingStart = true
                                                }
                                            } label: {
                                                HStack(spacing: 8) {
                                                    RunningAppIconView(app: app, size: 18)
                                                    Text(app.name)
                                                        .font(.system(size: 12, weight: isChosen ? .semibold : .regular))
                                                        .lineLimit(1)
                                                    Spacer()
                                                    Image(systemName: isChosen ? "checkmark.circle.fill" : "chevron.right")
                                                        .font(.system(size: 10.5))
                                                        .foregroundStyle(isChosen ? accent : .secondary)
                                                }
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 5)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        .fill(isChosen ? accent.opacity(0.14) : Color.primary.opacity(0.04))
                                                )
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .frame(height: listHeight)
                            }
                        }
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.045)))

                if !local.includeMicrophone && !local.includeSystemAudio {
                    Text("Select Microphone, System Audio, or both to start.")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }

                // Start CTA
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        local.confirmingStart = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "record.circle")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Start Live Note")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(accentFg)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7.5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accent)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled((!local.includeMicrophone && !local.includeSystemAudio) || (local.includeSystemAudio && local.captureSpecificApp && local.selectedApp == nil))
                .opacity(((!local.includeMicrophone && !local.includeSystemAudio) || (local.includeSystemAudio && local.captureSpecificApp && local.selectedApp == nil)) ? 0.45 : 1)
            }
        }
        .padding(14)
        .frame(width: 344)
        .onAppear {
            local.refreshDevicesAndApps()
            local.confirmingStart = false
            local.showMicList = false
            local.showSourceOptions = false
        }
    }

    private func inlinePickRow(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? accent : .secondary)
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(isSelected ? accent.opacity(0.14) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var confirmationView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Start Live Note?")
                    .font(.system(size: 14, weight: .bold))
            }

            Text("Are you sure you want to start recording with:")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                if local.includeSystemAudio, local.captureSpecificApp, let app = local.selectedApp {
                    RunningAppIconView(app: app, size: 20)
                } else {
                    Image(systemName: local.includeMicrophone ? "mic.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(accent)
                }
                Text(confirmationSummary)
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))

            HStack(spacing: 8) {
                Button("Back") {
                    withAnimation(.easeOut(duration: 0.14)) {
                        local.confirmingStart = false
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button {
                    let incMic = local.includeMicrophone
                    let incSys = local.includeSystemAudio
                    let label = resolvedSourceLabel
                    let bundleID = (incSys && local.captureSpecificApp) ? local.selectedApp?.bundleIdentifier : nil
                    local.confirmingStart = false
                    onStartSession(incMic, incSys, label, bundleID)
                } label: {
                    Text("Confirm & Start")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accentFg)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5.5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func checkboxRow(title: String, subtitle: String, icon: String, isOn: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 9) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isOn ? accent : .secondary)
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isOn ? accent : .secondary)
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
