import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settingsStore: SettingsStore!
    private var historyStore: HistoryStore!
    private var hotkeyManager: HotkeyManager!
    private var coordinator: DictationCoordinator!
    private var modelManager: ModelManager!
    private var secretsStore: AISecretsStore!
    private var notetakerManager: NotetakerManager!
    private var updateManager: UpdateManager!
    private var fileTranscriber = FileTranscriber()
    private var navigation: AppWindowNavigation!

    private var statusItem: NSStatusItem!
    private var menuBarPanel: MenuBarPanelController!
    private var mainWindow: NSWindow?
    private var accessibilityGuideController: AccessibilityGuideWindowController?
    private var cancellables: Set<AnyCancellable> = []
    private static let mainWindowFrameKey = "WhiteDictateMainWindowFrame"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        _ = wd_init_backends()

        let settings = SettingsStore()
        let history = HistoryStore()
        let hotkeys = HotkeyManager(settingsStore: settings)
        let models = ModelManager(settingsStore: settings)
        let secrets = AISecretsStore()
        let notetaker = NotetakerManager(settingsStore: settings)
        let dictCoordinator = DictationCoordinator(
            settingsStore: settings,
            historyStore: history,
            hotkeyManager: hotkeys,
            secretsStore: secrets,
            notetakerManager: notetaker
        )
        let updater = UpdateManager(settingsStore: settings) { [weak dictCoordinator] in
            dictCoordinator?.state == .idle
        }
        let nav = AppWindowNavigation(
            showWelcome: !settings.settings.hasCompletedOnboarding,
            selectedTab: 0
        )

        self.settingsStore = settings
        self.historyStore = history
        self.hotkeyManager = hotkeys
        self.modelManager = models
        self.secretsStore = secrets
        self.notetakerManager = notetaker
        self.coordinator = dictCoordinator
        self.updateManager = updater
        self.navigation = nav

        hotkeys.onStartRecording = { [weak dictCoordinator] in
            Task { @MainActor in dictCoordinator?.startDictation() }
        }
        hotkeys.onStartAIDictation = { [weak dictCoordinator] in
            Task { @MainActor in dictCoordinator?.startAIDictation() }
        }
        hotkeys.onStopRecording = { [weak dictCoordinator] in
            Task { @MainActor in dictCoordinator?.stopDictation() }
        }
        hotkeys.onStartNotetaker = { [weak dictCoordinator] in
            Task { @MainActor in dictCoordinator?.startNotetaker() }
        }
        hotkeys.onStopNotetaker = { [weak dictCoordinator] in
            Task { @MainActor in dictCoordinator?.stopDictation() }
        }
        hotkeys.onCancelRecording = { [weak dictCoordinator] in
            Task { @MainActor in dictCoordinator?.cancelDictation() }
        }
        hotkeys.onTransformClean = { [weak dictCoordinator] in
            Task { @MainActor in dictCoordinator?.performTextTransform(.transformClean) }
        }
        hotkeys.onTransformPrompt = { [weak dictCoordinator] in
            Task { @MainActor in dictCoordinator?.performTextTransform(.transformPrompt) }
        }
        hotkeys.onTransformCustom = { [weak dictCoordinator] in
            Task { @MainActor in dictCoordinator?.performTextTransform(.transformCustom) }
        }
        hotkeys.onPasteLastTranscript = { [weak dictCoordinator] in
            Task { @MainActor in dictCoordinator?.pasteLastTranscript() }
        }
        hotkeys.isSessionBusyProvider = { [weak dictCoordinator] in
            dictCoordinator?.state != .idle
        }
        hotkeys.onCapturedShortcut = { [weak settings] target, keyCode, mods in
            settings?.assignShortcut(target: target, keyCode: keyCode, modifiers: mods)
        }
        hotkeys.onRequestAccessibilityGuide = { [weak self] in
            self?.openAccessibilityGuide()
        }

        setupMainMenu()
        setupStatusItem()
        setupMenuBarPanel()

        settings.$settings
            .map(\.theme)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] theme in
                self?.menuBarPanel?.updateAppearance()
                self?.mainWindow?.appearance = theme.nsAppearance
            }
            .store(in: &cancellables)

        let justUpdated = updater.consumeDidJustUpdateFlag()

        if !settings.settings.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.openMainWindow(tab: 0, forceWelcome: true)
            }
        } else {
            if !AudioRecorder.hasPermission() {
                AudioRecorder.requestPermission { _ in }
            }
            // Surface What's New after an update (user can click Enable to open the visual Accessibility guide).
            if justUpdated {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.openMainWindow(tab: 0)
                }
            }
        }

        if settings.settings.autoUpdateEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak updater] in
                updater?.checkForUpdates(userInitiated: false)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.restoreAudioIfNeeded()
        coordinator?.unloadCachedModelNow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !settingsStore.settings.hasCompletedOnboarding {
            openMainWindow(tab: 0, forceWelcome: true)
        } else {
            openMainWindow(tab: navigation.selectedTab)
        }
        return true
    }

    // MARK: - macOS Application Menu Bar

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 1. WhiteDictate (App Menu)
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "WhiteDictate")
        appMenu.addItem(withTitle: "About WhiteDictate", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let checkUpdatesItem = appMenu.addItem(withTitle: "Check for Updates…", action: #selector(menuCheckForUpdates), keyEquivalent: "")
        checkUpdatesItem.target = self
        let welcomeItem = appMenu.addItem(withTitle: "Show Welcome Guide", action: #selector(menuShowWelcome), keyEquivalent: "")
        welcomeItem.target = self
        appMenu.addItem(.separator())

        // Keep standard Cut/Copy/Paste/SelectAll shortcuts active for text fields without a generic Edit top menu
        let editingItem = NSMenuItem(title: "Editing", action: nil, keyEquivalent: "")
        let editingMenu = NSMenu(title: "Editing")
        editingMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editingMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editingMenu.addItem(.separator())
        editingMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editingMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editingMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editingMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editingItem.submenu = editingMenu
        appMenu.addItem(editingItem)

        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide WhiteDictate", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit WhiteDictate", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        // 2. Dictate Menu
        let dictateMenuItem = NSMenuItem()
        mainMenu.addItem(dictateMenuItem)
        let dictateMenu = NSMenu(title: "Dictate")
        let startStopItem = dictateMenu.addItem(withTitle: "Start / Stop Normal Dictation", action: #selector(menuToggleDictation), keyEquivalent: "")
        startStopItem.target = self
        let startAIItem = dictateMenu.addItem(withTitle: "Start / Stop AI Dictation", action: #selector(menuToggleAIDictation), keyEquivalent: "")
        startAIItem.target = self
        let startNoteItem = dictateMenu.addItem(withTitle: "Start / Stop Notetaker", action: #selector(menuToggleNotetaker), keyEquivalent: "")
        startNoteItem.target = self
        let pasteLastItem = dictateMenu.addItem(withTitle: "Paste Last Transcript", action: #selector(menuPasteLastTranscript), keyEquivalent: "")
        pasteLastItem.target = self
        let cancelItem = dictateMenu.addItem(withTitle: "Cancel Recording", action: #selector(menuCancelDictation), keyEquivalent: "")
        cancelItem.target = self
        dictateMenu.addItem(.separator())
        let toggleSidebarItem = dictateMenu.addItem(withTitle: "Toggle Sidebar", action: #selector(menuToggleSidebar), keyEquivalent: "s")
        toggleSidebarItem.keyEquivalentModifierMask = [.command, .control]
        toggleSidebarItem.target = self
        let fsItem = dictateMenu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fsItem.keyEquivalentModifierMask = [.command, .control]
        dictateMenuItem.submenu = dictateMenu

        // 3. Models Menu
        let modelsMenuItem = NSMenuItem()
        mainMenu.addItem(modelsMenuItem)
        let modelsMenu = NSMenu(title: "Models")
        let openModelsItem = modelsMenu.addItem(withTitle: "Manage Models…", action: #selector(menuOpenModels), keyEquivalent: "m")
        openModelsItem.target = self
        let revealModelItem = modelsMenu.addItem(withTitle: "Reveal Active Model in Finder", action: #selector(menuRevealActiveModel), keyEquivalent: "")
        revealModelItem.target = self
        modelsMenuItem.submenu = modelsMenu

        // 4. AI Menu
        let aiMenuItem = NSMenuItem()
        mainMenu.addItem(aiMenuItem)
        let aiMenu = NSMenu(title: "AI")
        let openAIItem = aiMenu.addItem(withTitle: "AI Post-Processing…", action: #selector(menuOpenAI), keyEquivalent: "3")
        openAIItem.target = self
        let openStylesItem = aiMenu.addItem(withTitle: "Custom Styles…", action: #selector(menuOpenCustomStyles), keyEquivalent: "4")
        openStylesItem.target = self
        let openDictItem = aiMenu.addItem(withTitle: "Dictionary & Snippets…", action: #selector(menuOpenDictionary), keyEquivalent: "5")
        openDictItem.target = self
        aiMenu.addItem(.separator())
        for provider in AIProviderKind.allCases {
            let pItem = aiMenu.addItem(withTitle: "Use \(provider.displayName)", action: #selector(menuSelectAIProvider(_:)), keyEquivalent: "")
            pItem.target = self
            pItem.representedObject = provider.rawValue
        }
        aiMenuItem.submenu = aiMenu

        // 5. Notetaker Menu
        let notetakerMenuItem = NSMenuItem()
        mainMenu.addItem(notetakerMenuItem)
        let notetakerMenu = NSMenu(title: "Notetaker")
        let openNotesTabItem = notetakerMenu.addItem(withTitle: "Open Notetaker…", action: #selector(menuOpenNotetaker), keyEquivalent: "2")
        openNotesTabItem.target = self
        let toggleNoteMenuItem = notetakerMenu.addItem(withTitle: "Use / Toggle Notetaker", action: #selector(menuToggleNotetaker), keyEquivalent: "")
        toggleNoteMenuItem.target = self
        let chooseFolderItem = notetakerMenu.addItem(withTitle: "Choose Notes Storage Folder…", action: #selector(menuChooseNotesFolder), keyEquivalent: "")
        chooseFolderItem.target = self
        let revealNotesItem = notetakerMenu.addItem(withTitle: "Reveal Notes Folder", action: #selector(menuRevealNotesFolder), keyEquivalent: "")
        revealNotesItem.target = self
        notetakerMenuItem.submenu = notetakerMenu

        // 6. Transcribe Menu
        let transcribeMenuItem = NSMenuItem()
        mainMenu.addItem(transcribeMenuItem)
        let transcribeMenu = NSMenu(title: "Transcribe")
        let fileTabItem = transcribeMenu.addItem(withTitle: "Transcribe Audio File…", action: #selector(menuOpenTranscribeFile), keyEquivalent: "6")
        fileTabItem.target = self
        transcribeMenuItem.submenu = transcribeMenu

        // 7. History Menu
        let historyMenuItem = NSMenuItem()
        mainMenu.addItem(historyMenuItem)
        let historyMenu = NSMenu(title: "History")
        let historyTabItem = historyMenu.addItem(withTitle: "Open History", action: #selector(menuOpenHistory), keyEquivalent: "7")
        historyTabItem.target = self
        let revealRecsItem = historyMenu.addItem(withTitle: "Reveal Recordings Folder", action: #selector(menuRevealRecordings), keyEquivalent: "")
        revealRecsItem.target = self
        historyMenuItem.submenu = historyMenu

        // 8. Settings Menu
        let settingsMenuItem = NSMenuItem()
        mainMenu.addItem(settingsMenuItem)
        let settingsMenu = NSMenu(title: "Settings")
        let generalItem = settingsMenu.addItem(withTitle: "General…", action: #selector(menuOpenSettings), keyEquivalent: "1")
        generalItem.target = self
        let openSettingsItem = settingsMenu.addItem(withTitle: "Open Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        openSettingsItem.target = self
        let searchSettingsItem = settingsMenu.addItem(withTitle: "Search Settings…", action: #selector(menuFocusSettingsSearch), keyEquivalent: "f")
        searchSettingsItem.target = self
        let themeSubItem = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
        let themeMenu = NSMenu(title: "Theme")
        for theme in AppTheme.allCases {
            let item = themeMenu.addItem(withTitle: theme.displayName, action: #selector(menuSelectTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = theme.rawValue
        }
        themeSubItem.submenu = themeMenu
        settingsMenu.addItem(themeSubItem)
        settingsMenu.addItem(.separator())
        settingsMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        settingsMenuItem.submenu = settingsMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func menuOpenSettings() { openMainWindow(tab: 0) }
    @objc private func menuOpenModels() { openMainWindow(tab: 1) }
    @objc private func menuOpenAI() { openMainWindow(tab: 2) }
    @objc private func menuOpenTranscribeFile() { openMainWindow(tab: 3) }
    @objc private func menuOpenHistory() { openMainWindow(tab: 4) }
    @objc private func menuOpenNotetaker() { openMainWindow(tab: 5) }
    @objc private func menuOpenCustomStyles() { openMainWindow(tab: 6) }
    @objc private func menuOpenDictionary() { openMainWindow(tab: 7) }
    @objc private func menuFocusSettingsSearch() {
        openMainWindow(tab: navigation.selectedTab)
        NotificationCenter.default.post(name: Notification.Name("WhiteDictateFocusSettingsSearch"), object: nil)
    }
    @objc private func menuPasteLastTranscript() {
        coordinator.pasteLastTranscript()
    }

    @objc private func menuToggleDictation() {
        coordinator.toggleOrStartManual()
    }

    @objc private func menuToggleAIDictation() {
        coordinator.toggleOrStartAIDictation()
    }

    @objc private func menuToggleNotetaker() {
        coordinator.toggleOrStartNotetaker()
    }

    @objc private func menuChooseNotesFolder() {
        _ = notetakerManager.ensureFolderSelected(forcePrompt: true)
    }

    @objc private func menuRevealNotesFolder() {
        if notetakerManager.hasConfiguredFolder {
            notetakerManager.revealNotesFolder()
        } else {
            _ = notetakerManager.ensureFolderSelected(forcePrompt: true)
        }
    }

    @objc private func menuSelectAIProvider(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let provider = AIProviderKind(rawValue: raw) {
            settingsStore.settings.aiProvider = provider
            settingsStore.settings.appleIntelligenceCleanup = (provider == .appleIntelligence)
            if provider != .off && !AIPostProcessor.isProviderReady(settings: settingsStore.settings, secrets: secretsStore) {
                openMainWindow(tab: 2)
            }
        }
    }

    @objc private func menuCancelDictation() {
        coordinator.cancelDictation()
    }

    @objc private func menuRevealActiveModel() {
        NSWorkspace.shared.activateFileViewerSelecting([modelManager.activeModelRevealTarget])
    }

    @objc private func menuRevealRecordings() {
        NSWorkspace.shared.activateFileViewerSelecting([historyStore.recordingsDir])
    }

    @objc private func menuSelectTheme(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let theme = AppTheme(rawValue: raw) {
            settingsStore.settings.theme = theme
        }
    }

    @objc private func menuToggleSidebar() {
        settingsStore.settings.sidebarCollapsed.toggle()
    }

    @objc private func menuShowWelcome() {
        navigation.welcomeState.step = 0
        openMainWindow(tab: 0, forceWelcome: true)
    }

    @objc private func menuCheckForUpdates() {
        openMainWindow(tab: 0)
        updateManager.checkForUpdates(userInitiated: true)
    }

    // MARK: - Status Bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "waveform", accessibilityDescription: "WhiteDictate")
            img?.isTemplate = true
            button.image = img
        }
    }

    private func setupMenuBarPanel() {
        menuBarPanel = MenuBarPanelController(
            settingsStore: settingsStore,
            historyStore: historyStore,
            hotkeyManager: hotkeyManager,
            modelManager: modelManager,
            coordinator: coordinator,
            updateManager: updateManager,
            onOpenSettings: { [weak self] tab in
                self?.openMainWindow(tab: tab)
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        menuBarPanel.attach(to: statusItem)
    }

    // MARK: - Main Window

    private func openMainWindow(tab: Int, forceWelcome: Bool? = nil) {
        if let forceWelcome {
            navigation.showWelcome = forceWelcome
        } else if !settingsStore.settings.hasCompletedOnboarding {
            navigation.showWelcome = true
        } else {
            navigation.showWelcome = false
            navigation.selectedTab = tab
        }

        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }

        let win: NSWindow
        if let existing = mainWindow {
            win = existing
        } else {
            let controller = NSHostingController(
                rootView: MainAppWindowView(
                    settingsStore: settingsStore,
                    historyStore: historyStore,
                    hotkeyManager: hotkeyManager,
                    modelManager: modelManager,
                    fileTranscriber: fileTranscriber,
                    secretsStore: secretsStore,
                    notetakerManager: notetakerManager,
                    coordinator: coordinator,
                    updateManager: updateManager,
                    navigation: navigation
                )
            )
            controller.safeAreaRegions = []

            let initialFrame = resolveInitialWindowFrame()
            let created = makeFrostedWindow(size: initialFrame.size, title: "WhiteDictate")
            created.contentViewController = controller
            created.setFrame(initialFrame, display: true)
            installWindowPersistence(for: created)
            self.mainWindow = created
            win = created
        }

        win.appearance = settingsStore.settings.theme.nsAppearance
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeFrostedWindow(size: NSSize, title: String) -> NSWindow {
        let win = CaptureAwareWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.onInterceptKeyDown = { [weak self] event in
            self?.hotkeyManager.handleCapturedNSEvent(event) ?? false
        }
        win.title = title
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isOpaque = false
        win.backgroundColor = .clear
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.fullScreenPrimary]
        win.minSize = NSSize(width: 680, height: 500)
        return win
    }

    private func resolveInitialWindowFrame() -> NSRect {
        if let savedStr = UserDefaults.standard.string(forKey: Self.mainWindowFrameKey) {
            let saved = NSRectFromString(savedStr)
            if saved.width >= 680, saved.height >= 500,
               NSScreen.screens.contains(where: { $0.visibleFrame.intersects(saved) }) {
                return saved
            }
        }

        let mouse = NSEvent.mouseLocation
        let screen = statusItem.button?.window?.screen
            ?? NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            return NSRect(x: 120, y: 120, width: 1020, height: 660)
        }
        let width = min(visible.width - 40, max(860, min(1160, round(visible.width * 0.86))))
        let height = min(visible.height - 40, max(560, min(760, round(visible.height * 0.86))))
        let x = round(visible.midX - width / 2.0)
        let y = round(visible.midY - height / 2.0)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func installWindowPersistence(for win: NSWindow) {
        let key = Self.mainWindowFrameKey
        let saveBlock: @Sendable (Notification) -> Void = { [weak win] _ in
            Task { @MainActor in
                guard let win, !win.styleMask.contains(.fullScreen) else { return }
                UserDefaults.standard.set(NSStringFromRect(win.frame), forKey: key)
            }
        }
        let closeBlock: @Sendable (Notification) -> Void = { _ in
            Task { @MainActor in
                // Return to silent menu-bar-only mode once the window is closed
                if NSApp.activationPolicy() != .accessory {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: win, queue: .main, using: saveBlock)
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: win, queue: .main, using: saveBlock)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main, using: closeBlock)
    }

    private func openAccessibilityGuide() {
        menuBarPanel?.close()
        if accessibilityGuideController == nil {
            accessibilityGuideController = AccessibilityGuideWindowController(
                settingsStore: settingsStore,
                hotkeyManager: hotkeyManager
            )
        }
        accessibilityGuideController?.show()
    }
}

private final class CaptureAwareWindow: NSWindow {
    var onInterceptKeyDown: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, onInterceptKeyDown?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onInterceptKeyDown?(event) == true {
            return
        }
        super.sendEvent(event)
    }
}
