import AppKit
import ApplicationServices
import Carbon.HIToolbox

struct FocusedTextContext {
    let element: AXUIElement
    let beforeCursor: String
    let baselineValue: String?
}

enum PasteOutcome: Equatable {
    case pasted
    case copiedOnlySettingOff
    case copiedOnlyNoTextField
}

enum PasteService {
    private static let browserBundleIDs: Set<String> = [
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.google.Chrome.beta",
        "org.chromium.Chromium",
        "company.thebrowser.Browser",
        "company.thebrowser.dia",
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi",
        "org.mozilla.firefox",
        "app.zen-browser.zen",
        "com.kagi.kagimacOS",
        "com.duckduckgo.macos.browser",
        "ai.perplexity.comet",
        "com.sigmaos.sigmaos.macos",
    ]

    private static let textInputRoles: Set<String> = [
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        kAXComboBoxRole as String,
        "AXSearchField",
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
                let role = copyStringAttribute(element, attribute: kAXRoleAttribute as String) ?? ""
                let subrole = copyStringAttribute(element, attribute: kAXSubroleAttribute as String) ?? ""
                if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
                    return nil
                }
                if let axSelected = copyStringAttribute(element, attribute: kAXSelectedTextAttribute as String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !axSelected.isEmpty {
                    return (axSelected, editable)
                }
            }
        }

        guard !isSecureTextFieldFocused(), AXIsProcessTrusted() else { return nil }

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
        deliveryMode: DictationDeliveryMode,
        completion: (@MainActor (PasteOutcome) -> Void)? = nil
    ) {
        guard !text.isEmpty else {
            if let completion {
                Task { @MainActor in completion(.copiedOnlySettingOff) }
            }
            return
        }

        let pasteboard = NSPasteboard.general
        let savedItems: [[NSPasteboard.PasteboardType: Data]] = (deliveryMode == .pasteOnlyPreserveClipboard)
            ? snapshotPasteboard(pasteboard)
            : []

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let expectedChangeCount = pasteboard.changeCount

        if deliveryMode == .copyOnly {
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
            if deliveryMode == .pasteOnlyPreserveClipboard {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                    if pasteboard.changeCount == expectedChangeCount {
                        restorePasteboard(pasteboard, items: savedItems)
                    }
                }
            }
            Task { @MainActor in completion?(.pasted) }
        }
    }

    private static func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            return dict
        }
    }

    private static func restorePasteboard(_ pasteboard: NSPasteboard, items: [[NSPasteboard.PasteboardType: Data]]) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restored: [NSPasteboardItem] = items.map { dict in
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restored)
    }

    private static func isSecureTextFieldFocused() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let rawElement = focusedRef else {
            return false
        }
        let element = rawElement as! AXUIElement
        let role = copyStringAttribute(element, attribute: kAXRoleAttribute as String) ?? ""
        let subrole = copyStringAttribute(element, attribute: kAXSubroleAttribute as String) ?? ""
        return role == "AXSecureTextField" || subrole == "AXSecureTextField"
    }

    static func isEditableTextFocused() -> Bool {
        guard AXIsProcessTrusted() else { return false }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let bundleID = frontApp?.bundleIdentifier ?? ""
        let isFinder = (bundleID == "com.apple.finder")
        let isTerminal = terminalBundleIDs.contains(bundleID)
        let isBrowser = browserBundleIDs.contains(bundleID)

        if let frontApp, isBrowser {
            let appEl = AXUIElementCreateApplication(frontApp.processIdentifier)
            // Ensure Chromium / WebKit expose live DOM <input> elements (e.g. YouTube Search)
            AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        var status = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef)

        if (status != .success || focusedRef == nil), let frontApp {
            let appEl = AXUIElementCreateApplication(frontApp.processIdentifier)
            status = AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        }

        guard status == .success, let rawElement = focusedRef else {
            // Empty Desktop / Finder without an active rename field often reports no focused element
            return isTerminal
        }
        let element = rawElement as! AXUIElement

        // Walk self + up to 4 ancestors so nested web spans / combobox children are caught safely
        var cursor: AXUIElement? = element
        for depth in 0..<5 {
            guard let node = cursor else { break }
            let role = copyStringAttribute(node, attribute: kAXRoleAttribute as String) ?? ""
            let subrole = copyStringAttribute(node, attribute: kAXSubroleAttribute as String) ?? ""

            if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
                return false
            }

            if textInputRoles.contains(role) || textInputRoles.contains(subrole) {
                return true
            }

            if depth == 0 && nonTextControlRoles.contains(role) {
                return false
            }

            if depth == 0 && isFinder {
                return false
            }

            if isBoolAttributeTrue(node, attribute: "AXEditable")
                || isAttributeSettable(node, attribute: kAXValueAttribute as String)
                || isAttributeSettable(node, attribute: kAXSelectedTextAttribute as String)
                || isAttributeSettable(node, attribute: kAXSelectedTextRangeAttribute as String) {
                return true
            }

            var editableAncestor: CFTypeRef?
            if AXUIElementCopyAttributeValue(node, "AXEditableAncestor" as CFString, &editableAncestor) == .success,
               editableAncestor != nil {
                return true
            }

            var caretLine: CFTypeRef?
            if AXUIElementCopyAttributeValue(node, kAXInsertionPointLineNumberAttribute as CFString, &caretLine) == .success,
               caretLine != nil {
                return true
            }

            if hasAttribute(node, attribute: kAXPlaceholderValueAttribute as String) {
                return true
            }

            if let roleDesc = copyStringAttribute(node, attribute: kAXRoleDescriptionAttribute as String)?.lowercased(),
               role != (kAXButtonRole as String),
               role != "AXLink",
               (roleDesc.contains("text") || roleDesc.contains("search") || roleDesc.contains("combo") || roleDesc.contains("edit")) {
                return true
            }

            var parentRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(node, kAXParentAttribute as CFString, &parentRef) == .success,
               let parent = parentRef {
                cursor = (parent as! AXUIElement)
            } else {
                cursor = nil
            }
        }

        // Custom GPU-rendered terminals (Ghostty, Alacritty, Kitty, etc.) expose AXGroup/AXWindow on canvas
        if isTerminal {
            return true
        }

        // Fallback for Chromium/Electron WebAreas where focus is inside a custom web widget
        if isBrowser {
            let role = copyStringAttribute(element, attribute: kAXRoleAttribute as String) ?? ""
            if role == "AXWebArea" {
                if hasAttribute(element, attribute: "AXSelectedTextMarkerRange")
                    || hasAttribute(element, attribute: kAXSelectedTextRangeAttribute as String) {
                    return true
                }
            }
        }

        return false
    }

    static func captureFocusedTextContext(maxPrecedingChars: Int = 260) -> FocusedTextContext? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let rawElement = focusedRef else {
            return nil
        }
        let element = rawElement as! AXUIElement

        let role = copyStringAttribute(element, attribute: kAXRoleAttribute as String) ?? ""
        let subrole = copyStringAttribute(element, attribute: kAXSubroleAttribute as String) ?? ""
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            return nil
        }

        let value = copyStringAttribute(element, attribute: kAXValueAttribute as String)
        var beforeCursor = ""

        if let value, !value.isEmpty {
            var rangeRef: CFTypeRef?
            var cfRange = CFRange(location: value.utf16.count, length: 0)
            if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
               let axVal = rangeRef,
               CFGetTypeID(axVal) == AXValueGetTypeID() {
                _ = AXValueGetValue(axVal as! AXValue, .cfRange, &cfRange)
            }

            let utf16 = value.utf16
            let loc = max(0, min(cfRange.location, utf16.count))
            let startOffset = max(0, loc - maxPrecedingChars)
            if loc > startOffset,
               let startIdx = utf16.index(utf16.startIndex, offsetBy: startOffset, limitedBy: utf16.endIndex),
               let endIdx = utf16.index(utf16.startIndex, offsetBy: loc, limitedBy: utf16.endIndex),
               let swiftStart = String.Index(startIdx, within: value),
               let swiftEnd = String.Index(endIdx, within: value) {
                var slice = String(value[swiftStart..<swiftEnd])
                // Trim leading partial word if sliced mid-word
                if startOffset > 0, let firstSpace = slice.firstIndex(where: { $0.isWhitespace }) {
                    slice = String(slice[slice.index(after: firstSpace)...])
                }
                beforeCursor = slice.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        return FocusedTextContext(element: element, beforeCursor: beforeCursor, baselineValue: value)
    }

    static func readTextValue(from element: AXUIElement) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let role = copyStringAttribute(element, attribute: kAXRoleAttribute as String) ?? ""
        let subrole = copyStringAttribute(element, attribute: kAXSubroleAttribute as String) ?? ""
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            return nil
        }
        return copyStringAttribute(element, attribute: kAXValueAttribute as String)
    }

    /// Detects if the user manually corrected/introduced a single proper noun, acronym, or custom spelling.
    static func extractCustomWordCandidate(baseline: String, current: String, existingWords: [String]) -> String? {
        guard baseline != current else { return nil }
        let existingLower = Set(existingWords.map { $0.lowercased() })

        func tokenize(_ s: String) -> [String] {
            var result: [String] = []
            var currentWord = ""
            for ch in s {
                if ch.isLetter || ch.isNumber || ch == "'" || ch == "-" {
                    currentWord.append(ch)
                } else if !currentWord.isEmpty {
                    result.append(currentWord)
                    currentWord = ""
                }
            }
            if !currentWord.isEmpty {
                result.append(currentWord)
            }
            return result
        }

        let oldSet = Set(tokenize(baseline))
        let newTokens = tokenize(current)
        let candidates = newTokens.filter { !oldSet.contains($0) }

        // Only suggest when the edit introduced 1-2 new words (avoid bulk paste/typing sessions)
        guard !candidates.isEmpty, candidates.count <= 2 else { return nil }

        for token in candidates {
            let trimmed = token.trimmingCharacters(in: CharacterSet(charactersIn: "'-"))
            guard trimmed.count >= 3, trimmed.count <= 32 else { continue }
            guard !existingLower.contains(trimmed.lowercased()) else { continue }
            guard trimmed.contains(where: \.isLetter) else { continue }

            let firstIsUpper = trimmed.first?.isUppercase == true
            let hasInternalUpper = trimmed.dropFirst().contains(where: \.isUppercase)
            let isAllCaps = trimmed.filter(\.isLetter).allSatisfy(\.isUppercase) && trimmed.filter(\.isLetter).count >= 2
            let hasDigitOrHyphen = trimmed.contains(where: \.isNumber) || trimmed.contains("-")
            let spellMiss = NSSpellChecker.shared.checkSpelling(of: trimmed, startingAt: 0).location != NSNotFound

            if firstIsUpper || hasInternalUpper || isAllCaps || hasDigitOrHyphen || spellMiss {
                return trimmed
            }
        }
        return nil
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

    private static func isBoolAttributeTrue(_ element: AXUIElement, attribute: String) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return false
        }
        return (value as? NSNumber)?.boolValue == true
    }

    private static func hasAttribute(_ element: AXUIElement, attribute: String) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success && value != nil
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
