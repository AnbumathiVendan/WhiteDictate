import AppKit
import SwiftUI

@MainActor
final class MenuBarPanelController: NSObject, NSMenuDelegate {
    private static let panelWidth: CGFloat = 436

    private let menu = NSMenu()
    private let menuItem = NSMenuItem()
    private var hostingView: NSHostingView<MenuBarContentView>?

    private let settingsStore: SettingsStore
    private let historyStore: HistoryStore
    private let hotkeyManager: HotkeyManager
    private let modelManager: ModelManager
    private let coordinator: DictationCoordinator
    private let meetingCoordinator: MeetingCoordinator
    private let updateManager: UpdateManager
    private let onRecordMeeting: () -> Void
    private let onShowLiveMeetingPanel: () -> Void
    private let onOpenSettings: (Int) -> Void
    private let onQuit: () -> Void

    init(
        settingsStore: SettingsStore,
        historyStore: HistoryStore,
        hotkeyManager: HotkeyManager,
        modelManager: ModelManager,
        coordinator: DictationCoordinator,
        meetingCoordinator: MeetingCoordinator,
        updateManager: UpdateManager,
        onRecordMeeting: @escaping () -> Void,
        onShowLiveMeetingPanel: @escaping () -> Void,
        onOpenSettings: @escaping (Int) -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.settingsStore = settingsStore
        self.historyStore = historyStore
        self.hotkeyManager = hotkeyManager
        self.modelManager = modelManager
        self.coordinator = coordinator
        self.meetingCoordinator = meetingCoordinator
        self.updateManager = updateManager
        self.onRecordMeeting = onRecordMeeting
        self.onShowLiveMeetingPanel = onShowLiveMeetingPanel
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        super.init()

        menu.delegate = self
        menu.autoenablesItems = false
        setupContentView()
        menu.addItem(menuItem)
    }

    func attach(to statusItem: NSStatusItem) {
        statusItem.menu = menu
        updateAppearance()
    }

    func updateAppearance() {
        menu.appearance = settingsStore.settings.theme.nsAppearance
    }

    func close() {
        menu.cancelTracking()
    }

    private func setupContentView() {
        let rootView = MenuBarContentView(
            settingsStore: settingsStore,
            historyStore: historyStore,
            hotkeyManager: hotkeyManager,
            modelManager: modelManager,
            coordinator: coordinator,
            meetingCoordinator: meetingCoordinator,
            updateManager: updateManager,
            onDictate: { [weak self] in
                self?.close()
                self?.coordinator.toggleOrStartManual()
            },
            onAIDictate: { [weak self] in
                self?.close()
                self?.coordinator.toggleOrStartAIDictation()
            },
            onNotetaker: { [weak self] in
                self?.close()
                self?.coordinator.toggleOrStartNotetaker()
            },
            onRecordMeeting: { [weak self] in
                self?.close()
                self?.onRecordMeeting()
            },
            onShowLiveMeetingPanel: { [weak self] in
                self?.close()
                self?.onShowLiveMeetingPanel()
            },
            onOpenSettings: { [weak self] tab in
                self?.close()
                self?.onOpenSettings(tab)
            },
            onQuit: { [weak self] in
                self?.close()
                self?.onQuit()
            },
            onSizeChanged: { [weak self] newSize in
                self?.updateMenuViewSize(newSize)
            }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(x: 0, y: 0, width: Self.panelWidth, height: 280)
        self.hostingView = hosting
        self.menuItem.view = hosting
        self.menuItem.isEnabled = true
    }

    private func updateMenuViewSize(_ size: CGSize) {
        guard size.width > 10, size.height > 10, let hostingView else { return }
        let target = NSSize(width: Self.panelWidth, height: ceil(size.height))
        if hostingView.frame.size != target {
            hostingView.frame = NSRect(origin: .zero, size: target)
            menu.update()
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        hotkeyManager.refreshTrustStatus()
        updateAppearance()
        if let hostingView {
            let fitting = hostingView.fittingSize
            let target = NSSize(width: Self.panelWidth, height: max(180, ceil(fitting.height)))
            hostingView.frame = NSRect(origin: .zero, size: target)
        }
    }
}
