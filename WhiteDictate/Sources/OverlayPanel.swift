import AppKit
import SwiftUI

private final class OverlayNSPanel: NSPanel {
    var allowKeyWindow: Bool = false

    override var canBecomeKey: Bool { allowKeyWindow }
    override var canBecomeMain: Bool { allowKeyWindow }
}

@MainActor
final class OverlayPanelController {
    private var panel: OverlayNSPanel?
    private let viewModel: OverlayViewModel
    private let settingsStore: SettingsStore
    private var currentContentSize = CGSize(width: 356, height: 88)
    private var onCancel: () -> Void
    private var onStop: () -> Void
    private var onSaveNote: () -> Void
    private var onDeleteNote: () -> Void
    private var onAcceptSuggestedWord: (String) -> Void
    private var onDismissSuggestedWord: () -> Void

    init(
        viewModel: OverlayViewModel,
        settingsStore: SettingsStore,
        onCancel: @escaping () -> Void,
        onStop: @escaping () -> Void,
        onSaveNote: @escaping () -> Void,
        onDeleteNote: @escaping () -> Void,
        onAcceptSuggestedWord: @escaping (String) -> Void,
        onDismissSuggestedWord: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.settingsStore = settingsStore
        self.onCancel = onCancel
        self.onStop = onStop
        self.onSaveNote = onSaveNote
        self.onDeleteNote = onDeleteNote
        self.onAcceptSuggestedWord = onAcceptSuggestedWord
        self.onDismissSuggestedWord = onDismissSuggestedWord
    }

    func show() {
        ensurePanel()
        panel?.appearance = settingsStore.settings.theme.nsAppearance
        viewModel.isVisible = true
        repositionPanel(for: currentContentSize)
        panel?.alphaValue = 0
        panel?.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            panel?.animator().alphaValue = 1
        }
    }

    func setKeyWindowEnabled(_ enabled: Bool) {
        ensurePanel()
        guard let panel else { return }
        panel.allowKeyWindow = enabled
        if enabled {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func hide() {
        viewModel.isVisible = false
        panel?.allowKeyWindow = false
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                if self?.viewModel.isVisible == false {
                    panel.orderOut(nil)
                }
            }
        })
    }

    private func ensurePanel() {
        guard panel == nil else { return }

        let p = OverlayNSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 356, height: 88),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false // SwiftUI draws our custom diffused shadow
        p.hidesOnDeactivate = false
        p.ignoresMouseEvents = false

        let rootView = OverlayView(
            viewModel: viewModel,
            settingsStore: settingsStore,
            onCancel: { [weak self] in self?.onCancel() },
            onStop: { [weak self] in self?.onStop() },
            onSaveNote: { [weak self] in self?.onSaveNote() },
            onDeleteNote: { [weak self] in self?.onDeleteNote() },
            onAcceptSuggestedWord: { [weak self] word in self?.onAcceptSuggestedWord(word) },
            onDismissSuggestedWord: { [weak self] in self?.onDismissSuggestedWord() },
            onSizeChanged: { [weak self] size in
                self?.handleSizeChanged(size)
            }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentView = hosting
        self.panel = p
    }

    private func handleSizeChanged(_ newSize: CGSize) {
        guard newSize.width > 10, newSize.height > 10 else { return }
        currentContentSize = newSize
        if viewModel.isVisible {
            repositionPanel(for: newSize)
        }
    }

    private func repositionPanel(for size: CGSize) {
        guard let panel else { return }
        let screen = activeScreen() ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }

        // Keep bottom edge anchored at visible.minY + 14 (20px outer shadow padding puts visual pill at +34pt)
        let x = round(visible.midX - size.width / 2.0)
        let y = round(visible.minY + 14.0)
        let targetFrame = NSRect(x: x, y: y, width: size.width, height: size.height)
        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: true, animate: false)
        }
    }

    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
    }
}
