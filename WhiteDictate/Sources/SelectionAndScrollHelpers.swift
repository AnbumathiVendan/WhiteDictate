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

/// Shared popover for starting System / App-Specific Audio Transcription cleanly on first click.
struct AudioTranscriberSourcePopover: View {
    let runningApps: [RunningAudioApp]
    let isLoading: Bool
    let accent: Color
    let onSelectSystemAudio: () -> Void
    let onSelectApp: (RunningAudioApp) -> Void
    let onRefresh: () -> Void

    var body: some View {
        let listHeight: CGFloat = runningApps.isEmpty
            ? 56
            : min(210, max(72, CGFloat(runningApps.count) * 34))

        VStack(alignment: .leading, spacing: 10) {
            Text("Audio Transcriber (System Audio Only)")
                .font(.system(size: 13, weight: .bold))
            Text("Records computer audio only (no microphone) — ideal for YouTube lectures, podcasts, and videos.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: onSelectSystemAudio) {
                HStack {
                    Image(systemName: "speaker.wave.3.fill")
                        .foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Entire System Audio")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("Captures all audio playing on your Mac")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "play.fill")
                        .font(.system(size: 11))
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider()

            HStack {
                Text("OR CAPTURE A SPECIFIC APP")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Button(action: onRefresh) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Refresh open apps")
                }
            }

            if runningApps.isEmpty {
                Text(isLoading ? "Loading open apps…" : "No other open app windows detected yet.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(runningApps) { app in
                            Button {
                                onSelectApp(app)
                            } label: {
                                HStack {
                                    Image(systemName: "app.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(accent)
                                    Text(app.name)
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "record.circle")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.04)))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: listHeight)
            }
        }
        .padding(14)
        .frame(width: 310)
    }
}
