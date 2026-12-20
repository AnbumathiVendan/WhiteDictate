import AppKit
import Carbon.HIToolbox
import Foundation

@MainActor
final class HotkeyManager: ObservableObject {
    private enum ActiveHotkeyMode {
        case dictation
        case aiDictation
        case notetaker
    }

    @Published private(set) var isAccessibilityTrusted: Bool = AXIsProcessTrusted()
    @Published var captureTarget: ShortcutCaptureTarget? {
        didSet {
            if captureTarget != nil {
                settingsStore.clearShortcutConflict()
                installLocalCaptureMonitor()
            } else {
                removeLocalCaptureMonitor()
            }
        }
    }

    var isCapturingShortcut: Bool {
        get { captureTarget == .dictation }
        set { captureTarget = newValue ? .dictation : nil }
    }

    var isCapturingAIShortcut: Bool {
        get { captureTarget == .aiDictation }
        set { captureTarget = newValue ? .aiDictation : nil }
    }

    var isCapturingNotetakerShortcut: Bool {
        get { captureTarget == .notetaker }
        set { captureTarget = newValue ? .notetaker : nil }
    }

    var isCapturingAnyShortcut: Bool {
        captureTarget != nil
    }

    var onStartRecording: (() -> Void)?
    var onStartAIDictation: (() -> Void)?
    var onStopRecording: (() -> Void)?
    var onStartNotetaker: (() -> Void)?
    var onStopNotetaker: (() -> Void)?
    var onCancelRecording: (() -> Void)?
    var onTransformClean: (() -> Void)?
    var onTransformPrompt: (() -> Void)?
    var onTransformCustom: (() -> Void)?
    var onPasteLastTranscript: (() -> Void)?
    var onCapturedShortcut: ((ShortcutCaptureTarget, UInt16, UInt64) -> Void)?
    var onRequestAccessibilityGuide: (() -> Void)?
    var isSessionBusyProvider: (() -> Bool)?

    private let settingsStore: SettingsStore
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permissionTimer: Timer?
    private var localCaptureMonitor: Any?

    // State machine
    private var activeMode: ActiveHotkeyMode?
    private var isHoldCandidate = false
    private var pressStartTime = Date.distantPast
    private var suppressedTriggerKeys: [UInt16: Date] = [:]

    private static let relevantMask: CGEventFlags = [
        .maskControl, .maskAlternate, .maskShift, .maskCommand
    ]

    init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
        startPermissionMonitoring()
        installEventTapIfTrusted()
    }

    deinit {
        permissionTimer?.invalidate()
        if let m = localCaptureMonitor {
            NSEvent.removeMonitor(m)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
    }

    private func installLocalCaptureMonitor() {
        removeLocalCaptureMonitor()
        localCaptureMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleCapturedNSEvent(event) ? nil : event
        }
    }

    @discardableResult
    func handleCapturedNSEvent(_ event: NSEvent) -> Bool {
        guard captureTarget != nil else { return false }
        guard event.type == .keyDown else { return false }
        if event.isARepeat { return true }

        let keyCode = event.keyCode
        var cgFlags: CGEventFlags = []
        if let rawCGFlags = event.cgEvent?.flags {
            cgFlags.formUnion(CGEventFlags(rawValue: rawCGFlags.rawValue & Self.relevantMask.rawValue))
        }
        if event.modifierFlags.contains(.control) { cgFlags.insert(.maskControl) }
        if event.modifierFlags.contains(.option) { cgFlags.insert(.maskAlternate) }
        if event.modifierFlags.contains(.shift) { cgFlags.insert(.maskShift) }
        if event.modifierFlags.contains(.command) { cgFlags.insert(.maskCommand) }

        if keyCode == UInt16(kVK_Escape) && cgFlags.isEmpty {
            captureTarget = nil
            return true
        }
        if !cgFlags.isEmpty || keyCode == UInt16(kVK_Space) || (keyCode >= 96 && keyCode <= 122) {
            finishShortcutCapture(keyCode: keyCode, modifiers: cgFlags.rawValue)
            return true
        }
        return true
    }

    private func finishShortcutCapture(keyCode: UInt16, modifiers: UInt64) {
        guard let target = captureTarget else { return }
        captureTarget = nil
        onCapturedShortcut?(target, keyCode, modifiers)
    }

    private func removeLocalCaptureMonitor() {
        if let m = localCaptureMonitor {
            NSEvent.removeMonitor(m)
            localCaptureMonitor = nil
        }
    }

    func resetToIdle() {
        activeMode = nil
        isHoldCandidate = false
    }

    func promptForAccessibility() {
        if let onRequestAccessibilityGuide {
            onRequestAccessibilityGuide()
        } else {
            openSystemAccessibilitySettings()
        }
        refreshTrustStatus()
    }

    static func openPrivacyPane(_ anchor: String) {
        let modernURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)")
        let legacyURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
        if let modernURL, NSWorkspace.shared.open(modernURL) {
            return
        }
        if let legacyURL {
            NSWorkspace.shared.open(legacyURL)
        }
    }

    func openSystemAccessibilitySettings() {
        let trusted = AXIsProcessTrusted()
        if !trusted {
            // Register WhiteDictate in macOS Privacy & Security -> Accessibility automatically
            // (needed on macOS versions where manual '+' is unavailable).
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            Self.openPrivacyPane("Privacy_Accessibility")
        }
        refreshTrustStatus()
    }

    func refreshTrustStatus() {
        let trusted = AXIsProcessTrusted()
        if trusted != isAccessibilityTrusted {
            isAccessibilityTrusted = trusted
        }
        if trusted && eventTap == nil {
            installEventTapIfTrusted()
        }
    }

    private func startPermissionMonitoring() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshTrustStatus()
            }
        }
    }

    private func installEventTapIfTrusted() {
        guard eventTap == nil else { return }

        let eventsMask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(eventsMask),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
                return manager.handleEvent(type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.eventTap = tap
        self.runLoopSource = source
        self.isAccessibilityTrusted = true
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = CGEventFlags(rawValue: event.flags.rawValue & Self.relevantMask.rawValue)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        if captureTarget != nil {
            if type == .keyDown && !isRepeat {
                if keyCode == UInt16(kVK_Escape) && flags.isEmpty {
                    captureTarget = nil
                    return nil
                }
                // Require at least one modifier or a function/space key
                if !flags.isEmpty || keyCode == UInt16(kVK_Space) || (keyCode >= 96 && keyCode <= 122) {
                    finishShortcutCapture(keyCode: keyCode, modifiers: flags.rawValue)
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }

        let settings = settingsStore.settings
        let dictKey = settings.hotkeyKeyCode
        let dictMods = CGEventFlags(rawValue: settings.hotkeyModifiers & Self.relevantMask.rawValue)
        let aiKey = settings.aiHotkeyKeyCode
        let aiMods = CGEventFlags(rawValue: settings.aiHotkeyModifiers & Self.relevantMask.rawValue)
        let noteKey = settings.notetakerHotkeyKeyCode
        let noteMods = CGEventFlags(rawValue: settings.notetakerHotkeyModifiers & Self.relevantMask.rawValue)
        let cleanKey = settings.transformCleanHotkeyKeyCode
        let cleanMods = CGEventFlags(rawValue: settings.transformCleanHotkeyModifiers & Self.relevantMask.rawValue)
        let promptKey = settings.transformPromptHotkeyKeyCode
        let promptMods = CGEventFlags(rawValue: settings.transformPromptHotkeyModifiers & Self.relevantMask.rawValue)
        let customKey = settings.transformCustomHotkeyKeyCode
        let customMods = CGEventFlags(rawValue: settings.transformCustomHotkeyModifiers & Self.relevantMask.rawValue)
        let pasteLastKey = settings.pasteLastHotkeyKeyCode
        let pasteLastMods = CGEventFlags(rawValue: settings.pasteLastHotkeyModifiers & Self.relevantMask.rawValue)

        let now = Date()
        if !suppressedTriggerKeys.isEmpty {
            suppressedTriggerKeys = suppressedTriggerKeys.filter { now.timeIntervalSince($0.value) < 12.0 }
        }

        // Escape cancels active recording (normal dictation, AI dictation, or notetaker)
        if activeMode != nil && type == .keyDown && !isRepeat && keyCode == UInt16(kVK_Escape) {
            activeMode = nil
            isHoldCandidate = false
            suppressedTriggerKeys[keyCode] = now
            onCancelRecording?()
            return nil
        }

        let matchesDictation = (keyCode == dictKey && flags == dictMods)
        let matchesAIDictation = (keyCode == aiKey && flags == aiMods)
        let matchesNotetaker = (keyCode == noteKey && flags == noteMods)
        let matchesTransformClean = (keyCode == cleanKey && flags == cleanMods)
        let matchesTransformPrompt = (keyCode == promptKey && flags == promptMods)
        let matchesTransformCustom = (keyCode == customKey && flags == customMods)
        let matchesPasteLast = (keyCode == pasteLastKey && flags == pasteLastMods)

        guard let currentMode = activeMode else {
            if suppressedTriggerKeys[keyCode] != nil {
                if type == .keyDown {
                    return nil
                }
                if type == .keyUp {
                    suppressedTriggerKeys.removeValue(forKey: keyCode)
                    return nil
                }
            }

            if type == .keyDown && !isRepeat {
                if matchesDictation || matchesAIDictation || matchesNotetaker {
                    if isSessionBusyProvider?() == true {
                        return Unmanaged.passUnretained(event)
                    }
                    pressStartTime = now
                    suppressedTriggerKeys[keyCode] = now
                    if matchesDictation {
                        activeMode = .dictation
                        isHoldCandidate = (settings.activationMode != .toggleOnly)
                        onStartRecording?()
                        return nil
                    }
                    if matchesAIDictation {
                        activeMode = .aiDictation
                        isHoldCandidate = (settings.activationMode != .toggleOnly)
                        onStartAIDictation?()
                        return nil
                    }
                    if matchesNotetaker {
                        activeMode = .notetaker
                        isHoldCandidate = (settings.notetakerActivationMode != .toggleOnly)
                        onStartNotetaker?()
                        return nil
                    }
                }

                if matchesTransformClean || matchesTransformPrompt || matchesTransformCustom || matchesPasteLast {
                    if isSessionBusyProvider?() == true {
                        return Unmanaged.passUnretained(event)
                    }
                    suppressedTriggerKeys[keyCode] = now
                    if matchesPasteLast {
                        onPasteLastTranscript?()
                        return nil
                    }
                    if matchesTransformClean {
                        onTransformClean?()
                        return nil
                    }
                    if matchesTransformPrompt {
                        onTransformPrompt?()
                        return nil
                    }
                    if matchesTransformCustom {
                        onTransformCustom?()
                        return nil
                    }
                }
            }
            return Unmanaged.passUnretained(event)
        }

        switch currentMode {
        case .dictation:
            return handleActiveModeEvent(
                type: type,
                keyCode: keyCode,
                flags: flags,
                isRepeat: isRepeat,
                expectedKey: dictKey,
                expectedMods: dictMods,
                matchesHotkey: matchesDictation,
                activationMode: settings.activationMode,
                holdThresholdMs: settings.holdThresholdMs,
                originalEvent: event,
                onStop: { onStopRecording?() }
            )
        case .aiDictation:
            return handleActiveModeEvent(
                type: type,
                keyCode: keyCode,
                flags: flags,
                isRepeat: isRepeat,
                expectedKey: aiKey,
                expectedMods: aiMods,
                matchesHotkey: matchesAIDictation,
                activationMode: settings.activationMode,
                holdThresholdMs: settings.holdThresholdMs,
                originalEvent: event,
                onStop: { onStopRecording?() }
            )
        case .notetaker:
            return handleActiveModeEvent(
                type: type,
                keyCode: keyCode,
                flags: flags,
                isRepeat: isRepeat,
                expectedKey: noteKey,
                expectedMods: noteMods,
                matchesHotkey: matchesNotetaker,
                activationMode: settings.notetakerActivationMode,
                holdThresholdMs: settings.notetakerHoldThresholdMs,
                originalEvent: event,
                onStop: { onStopNotetaker?() }
            )
        }
    }

    private func handleActiveModeEvent(
        type: CGEventType,
        keyCode: UInt16,
        flags: CGEventFlags,
        isRepeat: Bool,
        expectedKey: UInt16,
        expectedMods: CGEventFlags,
        matchesHotkey: Bool,
        activationMode: ActivationMode,
        holdThresholdMs: Int,
        originalEvent: CGEvent,
        onStop: () -> Void
    ) -> Unmanaged<CGEvent>? {
        if isHoldCandidate {
            let releasedKey = (type == .keyUp && keyCode == expectedKey)
            let releasedModifier = (type == .flagsChanged && !expectedMods.isEmpty && !flags.contains(expectedMods))

            if releasedKey || releasedModifier {
                isHoldCandidate = false
                let elapsedMs = Date().timeIntervalSince(pressStartTime) * 1000.0
                if activationMode == .holdOnly || elapsedMs >= Double(holdThresholdMs) {
                    activeMode = nil
                    onStop()
                }
                // Otherwise < threshold in holdOrToggle -> stay active in latched toggle mode
            }
            if suppressedTriggerKeys[keyCode] != nil {
                if type == .keyDown {
                    return nil
                }
                if type == .keyUp {
                    suppressedTriggerKeys.removeValue(forKey: keyCode)
                    return nil
                }
            }
            if type == .keyDown && matchesHotkey {
                return nil
            }
            return Unmanaged.passUnretained(originalEvent)
        } else {
            if suppressedTriggerKeys[keyCode] != nil {
                if type == .keyDown && isRepeat {
                    return nil
                }
                if type == .keyUp {
                    suppressedTriggerKeys.removeValue(forKey: keyCode)
                    return nil
                }
            }
            if type == .keyDown && !isRepeat && matchesHotkey {
                suppressedTriggerKeys[keyCode] = Date()
                activeMode = nil
                onStop()
                return nil
            }
            return Unmanaged.passUnretained(originalEvent)
        }
    }
}
