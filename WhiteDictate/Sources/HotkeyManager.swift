import AppKit
import Carbon.HIToolbox
import Foundation

enum ShortcutCaptureTarget {
    case dictation
    case notetaker
}

@MainActor
final class HotkeyManager: ObservableObject {
    private enum ActiveHotkeyMode {
        case dictation
        case notetaker
    }

    @Published private(set) var isAccessibilityTrusted: Bool = AXIsProcessTrusted()
    @Published var captureTarget: ShortcutCaptureTarget? {
        didSet {
            if captureTarget != nil {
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

    var isCapturingNotetakerShortcut: Bool {
        get { captureTarget == .notetaker }
        set { captureTarget = newValue ? .notetaker : nil }
    }

    var isCapturingAnyShortcut: Bool {
        captureTarget != nil
    }

    var onStartRecording: (() -> Void)?
    var onStopRecording: (() -> Void)?
    var onStartNotetaker: (() -> Void)?
    var onStopNotetaker: (() -> Void)?
    var onCancelRecording: (() -> Void)?
    var onCapturedShortcut: ((ShortcutCaptureTarget, UInt16, UInt64) -> Void)?

    private let settingsStore: SettingsStore
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permissionTimer: Timer?
    private var localCaptureMonitor: Any?

    // State machine
    private var activeMode: ActiveHotkeyMode?
    private var isHoldCandidate = false
    private var pressStartTime = Date.distantPast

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
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        if !trusted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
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
        let noteKey = settings.notetakerHotkeyKeyCode
        let noteMods = CGEventFlags(rawValue: settings.notetakerHotkeyModifiers & Self.relevantMask.rawValue)

        // Escape cancels active recording (dictation or notetaker)
        if activeMode != nil && type == .keyDown && !isRepeat && keyCode == UInt16(kVK_Escape) {
            activeMode = nil
            isHoldCandidate = false
            onCancelRecording?()
            return nil
        }

        let matchesDictation = (keyCode == dictKey && flags == dictMods)
        let matchesNotetaker = (keyCode == noteKey && flags == noteMods)

        guard let currentMode = activeMode else {
            if type == .keyDown && !isRepeat {
                if matchesDictation {
                    activeMode = .dictation
                    isHoldCandidate = (settings.activationMode != .toggleOnly)
                    pressStartTime = Date()
                    onStartRecording?()
                    return nil
                }
                if matchesNotetaker {
                    activeMode = .notetaker
                    isHoldCandidate = false
                    pressStartTime = Date()
                    onStartNotetaker?()
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }

        switch currentMode {
        case .dictation:
            if isHoldCandidate {
                let releasedKey = (type == .keyUp && keyCode == dictKey)
                let releasedModifier = (type == .flagsChanged && !flags.contains(dictMods))

                if releasedKey || releasedModifier {
                    isHoldCandidate = false
                    let elapsedMs = Date().timeIntervalSince(pressStartTime) * 1000.0
                    if settings.activationMode == .holdOnly || elapsedMs >= Double(settings.holdThresholdMs) {
                        activeMode = nil
                        onStopRecording?()
                    }
                    // Otherwise < threshold in holdOrToggle -> stay active in latched toggle mode
                }
                if type == .keyDown && matchesDictation {
                    return nil
                }
                return Unmanaged.passUnretained(event)
            } else {
                // Latched toggle mode (or toggleOnly): pressing dictation hotkey again stops recording
                if type == .keyDown && !isRepeat && matchesDictation {
                    activeMode = nil
                    onStopRecording?()
                    return nil
                }
                return Unmanaged.passUnretained(event)
            }

        case .notetaker:
            // Notetaker uses toggle press-to-start / press-to-stop
            if type == .keyDown && !isRepeat && matchesNotetaker {
                activeMode = nil
                onStopNotetaker?()
                return nil
            }
            return Unmanaged.passUnretained(event)
        }
    }
}
