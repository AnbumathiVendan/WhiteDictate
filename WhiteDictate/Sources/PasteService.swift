import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum PasteOutcome: Equatable {
    case pasted
    case copiedOnlySettingOff
    case copiedOnlyNoTextField
}

enum PasteService {
    private static let textInputRoles: Set<String> = [
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        kAXComboBoxRole as String,
        "AXSearchField",
        "AXSecureTextField",
    ]

    private static let nonTextControlRoles: Set<String> = [
        kAXButtonRole as String,
        kAXCheckBoxRole as String,
        kAXRadioButtonRole as String,
        kAXPopUpButtonRole as String,
        kAXSliderRole as String,
        kAXMenuItemRole as String,
        kAXMenuRole as String,
        kAXMenuBarItemRole as String,
        kAXTabGroupRole as String,
        kAXToolbarRole as String,
    ]

    private static let terminalBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "org.alacritty",
        "net.kovidgoyal.kitty",
        "dev.warp.Warp-Stable",
        "co.zeit.hyper",
        "com.github.wez.wezterm",
    ]

    static func captureSelectedText() async -> (text: String, isEditable: Bool)? {
        let editable = isEditableTextFocused()

        if AXIsProcessTrusted() {
            let systemWide = AXUIElementCreateSystemWide()
            var focusedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
               let rawElement = focusedRef {
                let element = rawElement as! AXUIElement
                if let axSelected = copyStringAttribute(element, attribute: kAXSelectedTextAttribute as String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !axSelected.isEmpty {
                    return (axSelected, editable)
                }
            }
        }

        guard AXIsProcessTrusted() else { return nil }

        let pasteboard = NSPasteboard.general
        let prevCount = pasteboard.changeCount
        simulateCommandKey(UInt16(kVK_ANSI_C))

        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 22_000_000)
            if pasteboard.changeCount != prevCount {
                if let copied = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !copied.isEmpty {
                    return (copied, editable)
                }
                return nil
            }
        }
        return nil
    }

    static func copyAndOptionallyPaste(
        _ text: String,
        autoPaste: Bool,
        completion: (@MainActor (PasteOutcome) -> Void)? = nil
    ) {
        guard !text.isEmpty else {
            if let completion {
                Task { @MainActor in completion(.copiedOnlySettingOff) }
            }
            return
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard autoPaste else {
            if let completion {
                Task { @MainActor in completion(.copiedOnlySettingOff) }
            }
            return
        }

        // Brief delay ensures pasteboard and target app focus settle after overlay state updates
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            guard isEditableTextFocused() else {
                Task { @MainActor in completion?(.copiedOnlyNoTextField) }
                return
            }
            simulateCmdV()
            Task { @MainActor in completion?(.pasted) }
        }
    }

    static func isEditableTextFocused() -> Bool {
        guard AXIsProcessTrusted() else { return false }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let bundleID = frontApp?.bundleIdentifier ?? ""
        let isFinder = (bundleID == "com.apple.finder")
        let isTerminal = terminalBundleIDs.contains(bundleID)

        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef)

        guard status == .success, let rawElement = focusedRef else {
            // Empty Desktop / Finder without an active rename field often reports no focused element
            return isTerminal
        }
        let element = rawElement as! AXUIElement

        let role = copyStringAttribute(element, attribute: kAXRoleAttribute as String) ?? ""
        let subrole = copyStringAttribute(element, attribute: kAXSubroleAttribute as String) ?? ""

        if textInputRoles.contains(role) || textInputRoles.contains(subrole) {
            return true
        }

        // In Finder/Desktop, only paste when a text field (e.g. file rename, Search, Go To) is focused
        if isFinder {
            return false
        }

        if nonTextControlRoles.contains(role) {
            return false
        }

        // Electron / Chromium / WebKit editable areas & rich editors
        if isAttributeSettable(element, attribute: kAXValueAttribute as String)
            || isAttributeSettable(element, attribute: kAXSelectedTextAttribute as String) {
            return true
        }

        var editableAncestor: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXEditableAncestor" as CFString, &editableAncestor) == .success,
           editableAncestor != nil {
            return true
        }

        var caretLine: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXInsertionPointLineNumberAttribute as CFString, &caretLine) == .success,
           caretLine != nil {
            return true
        }

        // Custom GPU-rendered terminals (Ghostty, Alacritty, Kitty, etc.) expose AXGroup/AXWindow on canvas
        if isTerminal {
            return true
        }

        return false
    }

    private static func copyStringAttribute(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private static func isAttributeSettable(_ element: AXUIElement, attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success else {
            return false
        }
        return settable.boolValue
    }

    private static func simulateCmdV() {
        simulateCommandKey(UInt16(kVK_ANSI_V))
    }

    private static func simulateCommandKey(_ keyCode: UInt16) {
        // Use `.privateState` so lingering physical modifier releases (e.g. Option/Hyper) do not alter synthetic Cmd+C / Cmd+V.
        guard let src = CGEventSource(stateID: .privateState) ?? CGEventSource(stateID: .hidSystemState) else { return }
        let cgKey = CGKeyCode(keyCode)

        guard let keyDown = CGEvent(keyboardEventSource: src, virtualKey: cgKey, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: src, virtualKey: cgKey, keyDown: false) else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
