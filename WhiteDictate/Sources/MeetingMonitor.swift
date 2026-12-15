import AppKit
import CoreAudio
import CoreGraphics
import Foundation

/// Detects active calls in Zoom, Microsoft Teams, Discord, Webex, Slack Huddles, FaceTime,
/// or Google Meet / Zoom web tabs when another app actively uses the microphone.
@MainActor
final class MeetingMonitor: ObservableObject {
    @Published private(set) var detectedAppName: String?

    private let settingsStore: SettingsStore
    private let isBusy: () -> Bool
    private let onDetected: (String, Bool) -> Void
    private var timer: Timer?
    private var snoozedUntilByApp: [String: Date] = [:]
    private var wasCallActiveLastTick = false

    private static let meetingBundleNames: [(bundlePrefix: String, label: String)] = [
        ("us.zoom.xos", "Zoom"),
        ("com.microsoft.teams", "Microsoft Teams"),
        ("com.hnc.discord", "Discord"),
        ("com.cisco.webex", "Cisco Webex"),
        ("com.tinyspeck.slackmacgap", "Slack Huddle"),
        ("com.apple.facetime", "FaceTime")
    ]

    private static let browserBundleIDs: Set<String> = [
        "com.google.chrome",
        "com.apple.safari",
        "company.thebrowser.browser", // Arc
        "com.brave.browser",
        "org.mozilla.firefox",
        "com.microsoft.edgemac"
    ]

    init(
        settingsStore: SettingsStore,
        isBusy: @escaping () -> Bool,
        onDetected: @escaping (_ appName: String, _ autoStart: Bool) -> Void
    ) {
        self.settingsStore = settingsStore
        self.isBusy = isBusy
        self.onDetected = onDetected
        startMonitoring()
    }

    deinit {
        timer?.invalidate()
    }

    func startMonitoring() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.poll()
            }
        }
    }

    func dismissDetection(snoozeMinutes: TimeInterval = 12) {
        if let name = detectedAppName {
            snoozedUntilByApp[name] = Date().addingTimeInterval(snoozeMinutes * 60)
        }
        detectedAppName = nil
    }

    func blacklistAndDismiss(appName: String) {
        let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && !settingsStore.settings.meetingAutoDetectBlacklist.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            settingsStore.settings.meetingAutoDetectBlacklist.append(trimmed)
        }
        detectedAppName = nil
    }

    private func poll() {
        let s = settingsStore.settings
        guard s.meetingAutoDetectCalls, s.hasCompletedOnboarding else {
            if detectedAppName != nil { detectedAppName = nil }
            return
        }
        guard !isBusy() else {
            wasCallActiveLastTick = false
            return
        }

        // Only consider a call active when a process on macOS actually holds the microphone open
        guard Self.isAnyInputDeviceRunningSomewhere() else {
            wasCallActiveLastTick = false
            return
        }

        guard let meetingApp = Self.detectActiveMeetingApp() else {
            wasCallActiveLastTick = false
            return
        }

        if s.meetingAutoDetectBlacklist.contains(where: { $0.caseInsensitiveCompare(meetingApp) == .orderedSame }) {
            return
        }

        if let snoozed = snoozedUntilByApp[meetingApp], Date() < snoozed {
            return
        }

        guard !wasCallActiveLastTick else { return }
        wasCallActiveLastTick = true
        detectedAppName = meetingApp
        onDetected(meetingApp, s.meetingAutoStartWithoutPrompt)
    }

    private static func isAnyInputDeviceRunningSomewhere() -> Bool {
        let devices = AudioDeviceHelper.listInputDevices()
        for dev in devices {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(dev.id, &addr, 0, nil, &size, &running) == noErr, running != 0 {
                return true
            }
        }
        return false
    }

    private static func detectActiveMeetingApp() -> String? {
        let running = NSWorkspace.shared.runningApplications
        var runningBrowserPIDs: Set<pid_t> = []
        var detectedNative: String?

        for app in running {
            guard let bid = app.bundleIdentifier?.lowercased() else { continue }
            if browserBundleIDs.contains(bid) {
                runningBrowserPIDs.insert(app.processIdentifier)
            }
            // Prefer frontmost or active meeting native app
            for entry in meetingBundleNames where bid.hasPrefix(entry.bundlePrefix) {
                if app.isActive {
                    return entry.label
                }
                if detectedNative == nil {
                    detectedNative = entry.label
                }
            }
        }

        if !runningBrowserPIDs.isEmpty,
           let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            for info in windowList {
                guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                      runningBrowserPIDs.contains(pid),
                      let title = info[kCGWindowName as String] as? String else {
                    continue
                }
                let lower = title.lowercased()
                if lower.contains("meet - ") || lower.contains("google meet") {
                    return "Google Meet"
                }
                if lower.contains("zoom meeting") || lower.contains("app.zoom.us") {
                    return "Zoom"
                }
                if lower.contains("microsoft teams") {
                    return "Microsoft Teams"
                }
                if lower.contains("discord") {
                    return "Discord"
                }
            }
        }

        return detectedNative
    }
}
