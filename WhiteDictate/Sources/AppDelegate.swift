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
    private var documentStore: TranscriptDocumentStore!
    private var updateManager: UpdateManager!
    private var fileTranscriber = FileTranscriber()
    private var meetingCoordinator: MeetingCoordinator!
    private var meetingPanelController: LiveMeetingPanelController!
    private var meetingMonitor: MeetingMonitor!
    private var watchFolderService: WatchFolderService!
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
        let docs = TranscriptDocumentStore()
        notetaker.documentStore = docs
        fileTranscriber.documentStore = docs

        // Bidirectional cascade delete across History <-> Dictations / Live Notes / Transcriptions / Notetaker
        history.onCascadeDeleteDocumentIDs = { [weak docs] docIDs in
            docs?.deleteDocuments(ids: docIDs, cascadeHistory: false)
        }
        history.onCascadeDeleteNotetakerEntries = { [weak notetaker] entries in
            notetaker?.deleteNotesMatching(entries: entries)
        }
        history.onCascadeClearAllDocumentsAndNotes = { [weak docs, weak notetaker] in
            docs?.clearAllDocumentsWithoutCascade()
            notetaker?.deleteAllNotesWithoutCascade()
        }
        docs.onCascadeDeleteHistoryForDocuments = { [weak history] docIDs in
            history?.deleteEntriesForDocuments(documentIDs: docIDs)
        }
        notetaker.onCascadeDeleteHistoryForNote = { [weak history] note in
            history?.deleteEntryForNote(
                filename: note.filename,
                markdown: note.markdownContent,
                modifiedAt: note.modifiedAt
            )
        }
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
        let meetingCoord = MeetingCoordinator(
            settingsStore: settings,
            secretsStore: secrets,
            modelManager: models,
            historyStore: history,
            notetakerManager: notetaker
        )
        meetingCoord.documentStore = docs
        let monitor = MeetingMonitor(
            settingsStore: settings,
            isBusy: { [weak dictCoordinator, weak meetingCoord] in
                (dictCoordinator?.state != .idle) || (meetingCoord?.state != .idle)
            },
            onDetected: { [weak meetingCoord] appName, autoStart in
                meetingCoord?.presentCallDetectedPrompt(appName: appName, autoStart: autoStart)
            }
        )
        let panelCtrl = LiveMeetingPanelController(
            meetingCoordinator: meetingCoord,
            settingsStore: settings,
            modelManager: models,
            onDismissMonitor: { [weak monitor] in
                monitor?.dismissDetection()
            },
            onBlacklistApp: { [weak monitor] appName in
                monitor?.blacklistAndDismiss(appName: appName)
            }
        )
        meetingCoord.onOpenPanelRequested = { [weak panelCtrl] in
            panelCtrl?.show()
        }
        meetingCoord.onClosePanelRequested = { [weak panelCtrl] in
            panelCtrl?.hide()
        }
        meetingCoord.onOpenCompletedDocumentRequested = { [weak self] doc in
            self?.openMainWindowWithDocument(doc, onTab: 9)
        }
        let watcher = WatchFolderService(
            settingsStore: settings,
            secretsStore: secrets,
            modelManager: models,
            historyStore: history,
            fileTranscriber: fileTranscriber
        )
        let nav = AppWindowNavigation(
            showWelcome: !settings.settings.hasCompletedOnboarding,
            selectedTab: 8
        )

        self.settingsStore = settings
        self.historyStore = history
        self.hotkeyManager = hotkeys
        self.modelManager = models
        self.secretsStore = secrets
        self.notetakerManager = notetaker
        self.documentStore = docs
        self.coordinator = dictCoordinator
        self.updateManager = updater
        self.meetingCoordinator = meetingCoord
        self.meetingPanelController = panelCtrl
        self.meetingMonitor = monitor
        self.watchFolderService = watcher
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
            let launchTab = justUpdated ? 0 : 8
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) { [weak self] in
                self?.openMainWindow(tab: launchTab)
            }
            if justUpdated || shouldPromptPermissionsChecklist() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                    guard let self, self.shouldPromptPermissionsChecklist() else { return }
                    self.openAccessibilityGuide()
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
        let prefsItem = appMenu.addItem(withTitle: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        prefsItem.target = self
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

        // 2. Navigate Menu
        let navMenuItem = NSMenuItem()
        mainMenu.addItem(navMenuItem)
        let navMenu = NSMenu(title: "Navigate")
        let backItem = navMenu.addItem(withTitle: "Back", action: #selector(menuNavigateBack), keyEquivalent: "[")
        backItem.target = self
        let forwardItem = navMenu.addItem(withTitle: "Forward", action: #selector(menuNavigateForward), keyEquivalent: "]")
        forwardItem.target = self
        navMenu.addItem(.separator())
        let homeItem = navMenu.addItem(withTitle: "Home", action: #selector(menuOpenHome), keyEquivalent: "1")
        homeItem.target = self
        let transItem = navMenu.addItem(withTitle: "Transcriptions", action: #selector(menuOpenTranscribeFile), keyEquivalent: "2")
        transItem.target = self
        let meetingsNavItem = navMenu.addItem(withTitle: "Live Notes", action: #selector(menuOpenMeetings), keyEquivalent: "3")
        meetingsNavItem.target = self
        let dictationsNavItem = navMenu.addItem(withTitle: "Dictations", action: #selector(menuOpenDictations), keyEquivalent: "4")
        dictationsNavItem.target = self
        let notetakerNavItem = navMenu.addItem(withTitle: "Notetaker", action: #selector(menuOpenNotetaker), keyEquivalent: "5")
        notetakerNavItem.target = self
        let historyNavItem = navMenu.addItem(withTitle: "History", action: #selector(menuOpenHistory), keyEquivalent: "6")
        historyNavItem.target = self
        navMenu.addItem(.separator())
        let toggleSidebarItem = navMenu.addItem(withTitle: "Toggle Sidebar", action: #selector(menuToggleSidebar), keyEquivalent: "s")
        toggleSidebarItem.keyEquivalentModifierMask = [.command, .control]
        toggleSidebarItem.target = self
        let fsItem = navMenu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fsItem.keyEquivalentModifierMask = [.command, .control]
        navMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        navMenuItem.submenu = navMenu

        // 3. Dictate Menu
        let dictateMenuItem = NSMenuItem()
        mainMenu.addItem(dictateMenuItem)
        let dictateMenu = NSMenu(title: "Dictate")
        let startStopItem = dictateMenu.addItem(withTitle: "Start / Stop Normal Dictation", action: #selector(menuToggleDictation), keyEquivalent: "")
        startStopItem.target = self
        let startAIItem = dictateMenu.addItem(withTitle: "Start / Stop AI Dictation", action: #selector(menuToggleAIDictation), keyEquivalent: "")
        startAIItem.target = self
        let pasteLastItem = dictateMenu.addItem(withTitle: "Paste Last Transcript", action: #selector(menuPasteLastTranscript), keyEquivalent: "")
        pasteLastItem.target = self
        let cancelItem = dictateMenu.addItem(withTitle: "Cancel Recording", action: #selector(menuCancelDictation), keyEquivalent: "")
        cancelItem.target = self
        dictateMenu.addItem(.separator())
        let openDictationsItem = dictateMenu.addItem(withTitle: "Open Dictations Archive", action: #selector(menuOpenDictations), keyEquivalent: "")
        openDictationsItem.target = self
        let revealRecsItem = dictateMenu.addItem(withTitle: "Reveal Recordings Folder", action: #selector(menuRevealRecordings), keyEquivalent: "")
        revealRecsItem.target = self
        dictateMenuItem.submenu = dictateMenu

        // 4. Live Notes & Audio Menu
        let captureMenuItem = NSMenuItem()
        mainMenu.addItem(captureMenuItem)
        let captureMenu = NSMenu(title: "Live Notes")
        let recordMeetingItem = captureMenu.addItem(withTitle: "Start / Stop Live Note (Mic + System)", action: #selector(menuToggleMeeting), keyEquivalent: "")
        recordMeetingItem.target = self
        let audioTransItem = captureMenu.addItem(withTitle: "Start / Stop Live Note (System Audio Only)", action: #selector(menuToggleAudioTranscriber), keyEquivalent: "")
        audioTransItem.target = self
        let startNoteItem = captureMenu.addItem(withTitle: "Start / Stop Voice Notetaker", action: #selector(menuToggleNotetaker), keyEquivalent: "")
        startNoteItem.target = self
        let showLiveWinItem = captureMenu.addItem(withTitle: "Show Live Note Window", action: #selector(menuShowLiveMeetingPanel), keyEquivalent: "")
        showLiveWinItem.target = self
        captureMenu.addItem(.separator())
        let openMeetingsItem = captureMenu.addItem(withTitle: "Live Notes & Auto-Detect Blacklist…", action: #selector(menuOpenMeetings), keyEquivalent: "")
        openMeetingsItem.target = self
        let fileTabItem = captureMenu.addItem(withTitle: "Transcribe Audio / Video Files…", action: #selector(menuOpenTranscribeFile), keyEquivalent: "")
        fileTabItem.target = self
        captureMenu.addItem(.separator())
        let chooseFolderItem = captureMenu.addItem(withTitle: "Choose Notes Storage Folder…", action: #selector(menuChooseNotesFolder), keyEquivalent: "")
        chooseFolderItem.target = self
        let revealNotesItem = captureMenu.addItem(withTitle: "Reveal Notes Folder", action: #selector(menuRevealNotesFolder), keyEquivalent: "")
        revealNotesItem.target = self
        captureMenuItem.submenu = captureMenu

        // 5. AI & Models Menu
        let aiModelsMenuItem = NSMenuItem()
        mainMenu.addItem(aiModelsMenuItem)
        let aiModelsMenu = NSMenu(title: "AI & Models")
        let openModelsItem = aiModelsMenu.addItem(withTitle: "Speech & Speaker Models…", action: #selector(menuOpenModels), keyEquivalent: "m")
        openModelsItem.target = self
        let revealModelItem = aiModelsMenu.addItem(withTitle: "Reveal Active Model in Finder", action: #selector(menuRevealActiveModel), keyEquivalent: "")
        revealModelItem.target = self
        aiModelsMenu.addItem(.separator())
        let openAIItem = aiModelsMenu.addItem(withTitle: "AI Post-Processing…", action: #selector(menuOpenAI), keyEquivalent: "")
        openAIItem.target = self
        let openStylesItem = aiModelsMenu.addItem(withTitle: "Custom Styles & App Profiles…", action: #selector(menuOpenCustomStyles), keyEquivalent: "")
        openStylesItem.target = self
        let openDictItem = aiModelsMenu.addItem(withTitle: "Dictionary & Voice Snippets…", action: #selector(menuOpenDictionary), keyEquivalent: "")
        openDictItem.target = self
        let providerSubItem = NSMenuItem(title: "Active AI Provider", action: nil, keyEquivalent: "")
        let providerMenu = NSMenu(title: "Active AI Provider")
        for provider in AIProviderKind.allCases {
            let pItem = providerMenu.addItem(withTitle: provider.displayName, action: #selector(menuSelectAIProvider(_:)), keyEquivalent: "")
            pItem.target = self
            pItem.representedObject = provider.rawValue
        }
        providerSubItem.submenu = providerMenu
        aiModelsMenu.addItem(providerSubItem)
        aiModelsMenuItem.submenu = aiModelsMenu

        // 6. Settings Menu
        let settingsMenuItem = NSMenuItem()
        mainMenu.addItem(settingsMenuItem)
        let settingsMenu = NSMenu(title: "Settings")
        let generalItem = settingsMenu.addItem(withTitle: "General Settings…", action: #selector(menuOpenSettings), keyEquivalent: "0")
        generalItem.target = self
        let searchSettingsItem = settingsMenu.addItem(withTitle: "Search Settings…", action: #selector(menuFocusSettingsSearch), keyEquivalent: "f")
        searchSettingsItem.target = self
        let backupItem = settingsMenu.addItem(withTitle: "Backup & Restore…", action: #selector(menuOpenBackupSettings), keyEquivalent: "")
        backupItem.target = self
        settingsMenu.addItem(.separator())
        let themeSubItem = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
        let themeMenu = NSMenu(title: "Theme")
        for theme in AppTheme.allCases {
            let item = themeMenu.addItem(withTitle: theme.displayName, action: #selector(menuSelectTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = theme.rawValue
        }
        themeSubItem.submenu = themeMenu
        settingsMenu.addItem(themeSubItem)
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
    @objc private func menuOpenHome() { openMainWindow(tab: 8) }
    @objc private func menuOpenMeetings() { openMainWindow(tab: 9) }
    @objc private func menuOpenDictations() { openMainWindow(tab: 10) }
    @objc private func menuNavigateBack() {
        navigation.stepBack(documentStore: documentStore)
    }
    @objc private func menuNavigateForward() {
        navigation.stepForward(documentStore: documentStore)
    }
    @objc private func menuOpenBackupSettings() {
        openMainWindow(tab: 0)
        navigation.settingsLocalState.pendingScrollAnchor = "backup_restore"
    }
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

    @objc private func menuToggleMeeting() {
        if meetingCoordinator.state == .recording {
            meetingCoordinator.stopAndSummarize()
        } else if meetingCoordinator.state == .idle {
            meetingCoordinator.startMeeting(appName: meetingMonitor.detectedAppName ?? "Meeting")
        } else {
            meetingPanelController.show()
        }
    }

    @objc private func menuToggleAudioTranscriber() {
        if meetingCoordinator.state == .recording {
            meetingCoordinator.stopAndSummarize()
        } else if meetingCoordinator.state == .idle {
            meetingCoordinator.startAudioTranscriber(sourceLabel: "System Audio", targetApplicationBundleID: nil)
        } else {
            meetingPanelController.show()
        }
    }

    @objc private func menuShowLiveMeetingPanel() {
        if meetingCoordinator.state != .idle {
            meetingPanelController.show()
        } else {
            openMainWindow(tab: 9)
        }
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
            meetingCoordinator: meetingCoordinator,
            updateManager: updateManager,
            onRecordMeeting: { [weak self] in
                self?.menuToggleMeeting()
            },
            onShowLiveMeetingPanel: { [weak self] in
                self?.meetingPanelController.show()
            },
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

    private func openMainWindowWithDocument(_ doc: TranscriptDocument, onTab tab: Int) {
        navigation.isNavigatingHistory = true
        openMainWindow(tab: tab, forceWelcome: false)
        navigation.settingsLocalState.activeFolder = nil
        navigation.settingsLocalState.activeReaderDocument = doc
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.navigation.isNavigatingHistory = false
            self.navigation.recordLocation(
                AppWindowNavigation.NavLocation(tab: tab, folderID: nil, readerDocumentID: doc.id)
            )
        }
    }

    private func openMainWindow(tab: Int, forceWelcome: Bool? = nil) {
        if let forceWelcome {
            navigation.showWelcome = forceWelcome
        } else if !settingsStore.settings.hasCompletedOnboarding {
            navigation.showWelcome = true
        } else {
            navigation.showWelcome = false
            navigation.selectedTab = tab
            navigation.seedHistoryIfNeeded()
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
                    documentStore: documentStore,
                    coordinator: coordinator,
                    meetingCoordinator: meetingCoordinator,
                    watchFolderService: watchFolderService,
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
        let closeBlock: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                self?.navigation.resetHistoryOnClose()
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

    private func shouldPromptPermissionsChecklist() -> Bool {
        let missingMic = !AudioRecorder.hasPermission()
        let missingAx = !hotkeyManager.isAccessibilityTrusted
        let missingSys = !SystemAudioRecorder.hasScreenAudioPermission() && !settingsStore.settings.skippedSystemAudioPrompt
        return missingMic || missingAx || missingSys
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
