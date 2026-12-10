import AppKit
import SwiftUI

@MainActor
final class OverlayPanelController {
    private var panel: NSPanel?
    private let viewModel: OverlayViewModel
    private let settingsStore: SettingsStore
    private var currentContentSize = CGSize(width: 356, height: 88)
    private var onCancel: () -> Void
    private var onStop: () -> Void

    init(
        viewModel: OverlayViewModel,
        settingsStore: SettingsStore,
        onCancel: @escaping () -> Void,
        onStop: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.settingsStore = settingsStore
        self.onCancel = onCancel
        self.onStop = onStop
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

    func hide() {
        viewModel.isVisible = false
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

        let p = NSPanel(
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
