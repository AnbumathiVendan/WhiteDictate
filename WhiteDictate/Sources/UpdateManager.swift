import AppKit
import CommonCrypto
import Foundation

struct WhatsNewInfo: Equatable, Identifiable {
    var id: String { version }
    let version: String
    var notes: String
    let htmlURL: URL
}

struct ReleaseUpdateInfo: Equatable {
    let tagName: String
    let version: String
    let releaseNotes: String
    let htmlURL: URL
    let zipDownloadURL: URL
    let sha256DownloadURL: URL?
}

enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate
    case available(ReleaseUpdateInfo)
    case downloading(Double, ReleaseUpdateInfo)
    case installing(ReleaseUpdateInfo)
    case error(String)
}

@MainActor
final class UpdateManager: NSObject, ObservableObject {
    static let githubOwner = "AnbumathiVendan"
    static let githubRepo = "WhiteDictate"
    private static let lastVersionDefaultsKey = "WhiteDictateLastLaunchedVersion"
    private static let pendingWhatsNewVersionKey = "WhiteDictatePendingWhatsNewVersion"
    private static let pendingWhatsNewNotesKey = "WhiteDictatePendingWhatsNewNotes"
    private static let pendingWhatsNewURLKey = "WhiteDictatePendingWhatsNewURL"

    private static let builtInChangelog: [String: String] = [
        "2.5.0": """
        • Voice Isolation (General): added real-time speech enhancement with high/low-pass filtering, spectral noise suppression, pause gating, vocal presence boost, and adaptive gain to cut constant fan/AC background noise while keeping your voice clear
        • macOS 27.3+ Accessibility & Privacy Settings Fix: automatically registers WhiteDictate in Accessibility via AXIsProcessTrustedWithOptions (no manual '+' button needed) and uses Apple's native Privacy & Security Settings extension URLs with legacy fallback
        • Untouched System Volume: removed the automatic system mute/volume feature so dictating with built-in mics or Bluetooth headsets never alters or locks your Mac's audio volume
        """,
        "2.2.0": """
        • Unified Live Notes Tab: merged Meetings & System Audio Transcriber into Live Notes with independent Mic/System toggles, running-app picker with real app icons, background transcription, auto-open Transcript Reader on Stop, and clean red LIVE pill
        • Separated Workspaces & Clean History: dedicated Dictations, Transcriptions, Notetaker, and Live Notes tabs with synchronized bidirectional History deletion and multi-select delete in Notetaker
        • Word-Level Audio Sync & Seeking: native Parakeet word timestamps + sentence/pause segmentation with AVPlayer precision timing so word highlights track accurately on long files and clicking any word jumps straight to when it was spoken
        • Reliable Audio, Adaptive Waveforms & Browser Paste: AVCaptureSession audio capture, room-noise-aware waveforms, fixed paste in YouTube/browser search fields, top-left Onboarding Permissions Checklist with live guidance, dark mode contrast fix, and monochrome Welcome redesign with colored badges and buttons
        """,
        "2.1.1": """
        • Home 3×2 Quick Actions: added Start Dictation and Start Audio Transcript (System Audio) right on Home in a 3-per-row layout
        • Instant Audio Transcriber App Picker: fixed the first-click empty app list so all open Mac apps appear immediately
        • Restore Live Meeting / Audio Window: added Show Live Window / Live Window buttons across Menu Bar, Home, Meetings, Transcriptions, and the macOS Menu Bar whenever the mini window is closed mid-session
        • Plus v2.1.0 Studio Features: Meetings & Sortformer v2.1 speaker separation, Folders & Named People, Batch Queue & Watch Folder, Multi-Format Exports (.srt/.vtt/.docx/.pdf), M4A duration fix, Delete warnings, Back/Forward titlebar history, and 7-step Welcome Guide
        """,
        "2.1.0": """
        • Studio Workspace Home: quick-launch Voice Memos, Meetings, File Transcriptions, Models, spacious Folders & People cards, drag-scroll carousels, and global file drop across any tab
        • Meeting Recorder & Audio Transcriber: auto-detect Zoom, Google Meet, Microsoft Teams, and Discord (with per-app Blacklist and screen-share hide), record app-specific audio, ask AI live mid-meeting, and separate speakers locally with Sortformer v2.1
        • Rich Transcript Viewer & Multi-Format Exports: synced playback bar (0.25x–3.0x speed, M4A packet-duration fix), Side-by-Side translation, Summary, Enter-to-send Chat AI, and .srt / .vtt / .docx / .pdf / .md / .html / .json exports
        • Batch File Queue & Watch Folder: drag & drop multiple audio/video files sequentially or auto-transcribe dropped recordings with sidecar .md output
        • Dictations, Notetaker, History & Safety: dedicated Dictations archive, History click-to-highlight navigation, multi-select Shift+Click actions, delete confirmations everywhere, Back/Forward titlebar arrows, and collapsible sidebar sections
        • Colorful 7-Step Welcome Guide & Main Window Launch: direct Sortformer setup in Meetings step, full-setup .json backup/restore, refreshed macOS Menu Bar, and automatic Home launch on app start
        """,
        "2.0.0": """
        • Smart App Profiles: automatically switch Normal Dictation, AI Dictation, or Custom Styles per Mac app
        • Voice Translation Mode: dictate in one language and output in another (on-device Whisper for English or AI for any target language)
        • New Floating Popup Styles & Accent Colors: choose Classic Card, Compact Pill, or Siri Sphere plus custom accent palette
        • Multi-Provider AI & Backup Keys: added Groq, OpenRouter, Mistral, and DeepSeek with multi-key failover & 5-minute 429 cooldowns
        • Apple Built-in Speech & Multilingual Presets: zero-download macOS Speech option + spoken language selector in Menu Bar & Settings
        • Dictionary, Snippets & Paragraph Context: auto-learn manual word fixes, expand Voice Snippets, and pass preceding text context to AI
        • Editable Markdown Notetaker, Backup Export/Import (.json), WPM & Time Saved stats, Global Search, and 6-step Welcome Guide with Privacy Policy & Shortcut Test Box
        """,
        "1.1.2": """
        • Post-update What's New dialog showing changes right after updating
        • Direct GitHub repository link button in the title bar
        • Gemini Flash-Lite (gemini-flash-lite-latest) set as the default Gemini model
        • Curated 3-model Gemini selector with expandable list for remaining current models
        """,
        "1.1.1": """
        • Fixed ~14% background idle CPU usage by pausing hidden overlay and welcome animations
        • Improved reliability of versioned DMG downloads from the website
        """
    ]

    @Published private(set) var status: UpdateStatus = .idle
    @Published private(set) var lastCheckedDate: Date?
    @Published var pendingWhatsNew: WhatsNewInfo?

    private let settingsStore: SettingsStore
    private let canApplyUpdateNow: () -> Bool
    private var activeTask: Task<Void, Never>?
    private var periodicTimer: Timer?

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    init(settingsStore: SettingsStore, canApplyUpdateNow: @escaping () -> Bool) {
        self.settingsStore = settingsStore
        self.canApplyUpdateNow = canApplyUpdateNow
        super.init()
        startPeriodicChecks()
    }

    deinit {
        periodicTimer?.invalidate()
    }

    private func startPeriodicChecks() {
        // Check every 6 hours while running when automatic update checks are enabled
        periodicTimer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.settingsStore.settings.autoUpdateEnabled else { return }
                self.checkForUpdates(userInitiated: false)
            }
        }
    }

    /// Returns true once after the running app version increased compared to the previous launch.
    /// Also populates `pendingWhatsNew` so existing users see what changed after updating.
    func consumeDidJustUpdateFlag() -> Bool {
        let prev = UserDefaults.standard.string(forKey: Self.lastVersionDefaultsKey)
        let current = currentVersion
        UserDefaults.standard.set(current, forKey: Self.lastVersionDefaultsKey)
        guard let prev, !prev.isEmpty else { return false }
        let upgraded = Self.compareVersions(current, prev) == .orderedDescending
        if upgraded {
            preparePostUpdateWhatsNew(for: current)
        }
        return upgraded
    }

    func dismissWhatsNew() {
        pendingWhatsNew = nil
    }

    private func preparePostUpdateWhatsNew(for version: String) {
        let defaults = UserDefaults.standard
        let savedVer = defaults.string(forKey: Self.pendingWhatsNewVersionKey)
        let savedNotes = defaults.string(forKey: Self.pendingWhatsNewNotesKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let savedURLStr = defaults.string(forKey: Self.pendingWhatsNewURLKey)
        defaults.removeObject(forKey: Self.pendingWhatsNewVersionKey)
        defaults.removeObject(forKey: Self.pendingWhatsNewNotesKey)
        defaults.removeObject(forKey: Self.pendingWhatsNewURLKey)

        let norm = Self.normalizeVersion(version)
        let builtIn = Self.builtInChangelog[norm]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let defaultTagURL = URL(string: "https://github.com/\(Self.githubOwner)/\(Self.githubRepo)/releases/tag/v\(norm)")!
        let resolvedURL = savedURLStr.flatMap(URL.init(string:)) ?? defaultTagURL

        let resolvedNotes: String
        let needsRemoteFetch: Bool
        if !builtIn.isEmpty {
            resolvedNotes = builtIn
            needsRemoteFetch = false
        } else if savedVer == version, !savedNotes.isEmpty {
            resolvedNotes = savedNotes
            needsRemoteFetch = false
        } else {
            resolvedNotes = "Updated to WhiteDictate v\(norm) with improvements and bug fixes."
            needsRemoteFetch = true
        }

        pendingWhatsNew = WhatsNewInfo(version: norm, notes: resolvedNotes, htmlURL: resolvedURL)

        if needsRemoteFetch {
            Task { [weak self] in
                await self?.hydrateReleaseNotesForTag("v\(norm)", version: norm)
            }
        }
    }

    private func hydrateReleaseNotesForTag(_ tag: String, version: String) async {
        guard let url = URL(string: "https://api.github.com/repos/\(Self.githubOwner)/\(Self.githubRepo)/releases/tags/\(tag)") else {
            return
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("WhiteDictate/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return
        }
        struct TagRelease: Decodable {
            let body: String?
            let html_url: String?
        }
        if let decoded = try? JSONDecoder().decode(TagRelease.self, from: data),
           let body = decoded.body?.trimmingCharacters(in: .whitespacesAndNewlines),
           !body.isEmpty,
           var current = pendingWhatsNew,
           current.version == version {
            current.notes = body
            pendingWhatsNew = WhatsNewInfo(
                version: version,
                notes: body,
                htmlURL: decoded.html_url.flatMap(URL.init(string:)) ?? current.htmlURL
            )
        }
    }

    func checkForUpdates(userInitiated: Bool) {
        if case .checking = status { return }
        if case .downloading = status { return }
        if case .installing = status { return }

        status = .checking
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let latest = try await self.fetchLatestRelease()
                self.lastCheckedDate = Date()

                if Self.compareVersions(latest.version, self.currentVersion) == .orderedDescending {
                    self.status = .available(latest)
                } else {
                    self.status = .upToDate
                }
            } catch {
                if userInitiated {
                    self.status = .error(error.localizedDescription)
                } else {
                    // Do not disturb users on silent background launch checks (e.g. offline or pre-first-release 404)
                    self.status = .idle
                }
            }
        }
    }

    func installAvailableUpdate() {
        guard case .available(let info) = status else { return }
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            await self?.downloadAndInstall(info, userInitiated: true)
        }
    }

    // MARK: - GitHub Releases API

    private func fetchLatestRelease() async throws -> ReleaseUpdateInfo {
        let apiURLString = "https://api.github.com/repos/\(Self.githubOwner)/\(Self.githubRepo)/releases/latest"
        guard let url = URL(string: apiURLString) else {
            throw NSError(domain: "WhiteDictate.Updater", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid GitHub release URL."])
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("WhiteDictate/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse {
            if http.statusCode == 403 || http.statusCode == 429 {
                return try await fetchLatestReleaseFallback()
            }
            if http.statusCode == 404 {
                throw NSError(domain: "WhiteDictate.Updater", code: 404, userInfo: [
                    NSLocalizedDescriptionKey: "No published GitHub Releases found yet for \(Self.githubOwner)/\(Self.githubRepo)."
                ])
            }
            guard (200...299).contains(http.statusCode) else {
                throw NSError(domain: "WhiteDictate.Updater", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "GitHub API returned HTTP \(http.statusCode)."
                ])
            }
        }

        struct GHRelease: Decodable {
            struct GHAsset: Decodable {
                let name: String
                let browser_download_url: String
            }
            let tag_name: String
            let body: String?
            let html_url: String
            let assets: [GHAsset]
        }

        let rel = try JSONDecoder().decode(GHRelease.self, from: data)
        let normalizedVer = Self.normalizeVersion(rel.tag_name)
        let zipAssets = rel.assets.filter { $0.name.lowercased().hasSuffix(".zip") }
        guard let zipAsset = zipAssets.first(where: { $0.name.contains(normalizedVer) }) ?? zipAssets.first,
              let zipURL = URL(string: zipAsset.browser_download_url),
              let htmlURL = URL(string: rel.html_url) else {
            throw NSError(domain: "WhiteDictate.Updater", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Release \(rel.tag_name) does not contain a .zip app archive."
            ])
        }

        let exactShaName = "\(zipAsset.name.lowercased()).sha256"
        let shaAsset = rel.assets.first(where: { $0.name.lowercased() == exactShaName })
            ?? rel.assets.first(where: { $0.name.lowercased().hasSuffix(".zip.sha256") })
        let shaURL = shaAsset.flatMap { URL(string: $0.browser_download_url) }

        return ReleaseUpdateInfo(
            tagName: rel.tag_name,
            version: normalizedVer,
            releaseNotes: (rel.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            htmlURL: htmlURL,
            zipDownloadURL: zipURL,
            sha256DownloadURL: shaURL
        )
    }

    /// Fallback when api.github.com hits the unauthenticated 60 req/hr IP rate limit (HTTP 403/429).
    private func fetchLatestReleaseFallback() async throws -> ReleaseUpdateInfo {
        let latestWebURL = URL(string: "https://github.com/\(Self.githubOwner)/\(Self.githubRepo)/releases/latest")!
        var req = URLRequest(url: latestWebURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("WhiteDictate/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let finalURL = resp.url,
              finalURL.path.contains("/releases/tag/"),
              let tag = finalURL.pathComponents.last,
              !tag.isEmpty else {
            throw NSError(domain: "WhiteDictate.Updater", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "No published GitHub Releases found yet."
            ])
        }

        let ver = Self.normalizeVersion(tag)
        let base = "https://github.com/\(Self.githubOwner)/\(Self.githubRepo)/releases/download/\(tag)"
        guard let zipURL = URL(string: "\(base)/WhiteDictate-\(ver)-macOS-arm64.zip") else {
            throw NSError(domain: "WhiteDictate.Updater", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Invalid release download URL."
            ])
        }
        let shaURL = URL(string: "\(base)/WhiteDictate-\(ver)-macOS-arm64.zip.sha256")

        return ReleaseUpdateInfo(
            tagName: tag,
            version: ver,
            releaseNotes: "",
            htmlURL: finalURL,
            zipDownloadURL: zipURL,
            sha256DownloadURL: shaURL
        )
    }

    // MARK: - Download, Verify & Atomic Replace

    private func downloadAndInstall(_ info: ReleaseUpdateInfo, userInitiated: Bool) async {
        do {
            status = .downloading(0.08, info)

            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("WhiteDictateUpdate-\(info.version)-\(UUID().uuidString.prefix(6))", isDirectory: true)
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: workDir.path)

            guard Self.isTrustedGitHubURL(info.zipDownloadURL) else {
                try? FileManager.default.removeItem(at: workDir)
                throw NSError(domain: "WhiteDictate.Updater", code: 5, userInfo: [
                    NSLocalizedDescriptionKey: "Refusing untrusted or non-HTTPS update URL."
                ])
            }

            let zipFile = workDir.appendingPathComponent("WhiteDictate.zip")
            var resolvedShaURL = info.sha256DownloadURL
            let zipReq = URLRequest(url: info.zipDownloadURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
            var (tmpZip, zipResp) = try await URLSession.shared.download(for: zipReq)
            if let http = zipResp as? HTTPURLResponse, http.statusCode == 404,
               info.zipDownloadURL.lastPathComponent != "WhiteDictate-macOS-arm64.zip" {
                let legacyZipURL = info.zipDownloadURL.deletingLastPathComponent().appendingPathComponent("WhiteDictate-macOS-arm64.zip")
                let legacyReq = URLRequest(url: legacyZipURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
                (tmpZip, zipResp) = try await URLSession.shared.download(for: legacyReq)
                resolvedShaURL = info.zipDownloadURL.deletingLastPathComponent().appendingPathComponent("WhiteDictate-macOS-arm64.zip.sha256")
            }
            if let http = zipResp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw NSError(domain: "WhiteDictate.Updater", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to download update (HTTP \(http.statusCode))."
                ])
            }
            try FileManager.default.moveItem(at: tmpZip, to: zipFile)
            status = .downloading(0.62, info)

            // Strictly enforce SHA-256 checksum verification before extracting or installing
            guard let shaURL = resolvedShaURL, Self.isTrustedGitHubURL(shaURL) else {
                try? FileManager.default.removeItem(at: workDir)
                throw NSError(domain: "WhiteDictate.Updater", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "Release checksum (.sha256) is missing or untrusted. Update aborted for safety."
                ])
            }
            let shaReq = URLRequest(url: shaURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            let (shaData, shaResp) = try await URLSession.shared.data(for: shaReq)
            guard let shaHTTP = shaResp as? HTTPURLResponse,
                  (200...299).contains(shaHTTP.statusCode),
                  let expected = String(data: shaData, encoding: .utf8)?
                    .split(whereSeparator: { $0.isWhitespace })
                    .first
                    .map({ String($0).lowercased() }),
                  expected.count == 64 else {
                try? FileManager.default.removeItem(at: workDir)
                throw NSError(domain: "WhiteDictate.Updater", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "Could not verify release SHA-256 checksum. Update aborted for safety."
                ])
            }
            let actual = try Self.sha256Hex(of: zipFile)
            guard actual == expected else {
                try? FileManager.default.removeItem(at: workDir)
                throw NSError(domain: "WhiteDictate.Updater", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "Checksum verification failed for downloaded update."
                ])
            }
            status = .downloading(0.80, info)

            let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try Self.runProcess(executable: "/usr/bin/ditto", arguments: ["-xk", zipFile.path, extractDir.path])

            guard let newAppURL = Self.locateAppBundle(inside: extractDir),
                  FileManager.default.isExecutableFile(atPath: newAppURL.appendingPathComponent("Contents/MacOS/WhiteDictate").path),
                  Self.verifyBundleIdentifier(of: newAppURL, expected: "com.anbu.whitedictate") else {
                try? FileManager.default.removeItem(at: workDir)
                throw NSError(domain: "WhiteDictate.Updater", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: "Downloaded archive did not contain a valid WhiteDictate.app bundle."
                ])
            }

            // Wait cleanly if user is actively dictating or recording a note
            while !canApplyUpdateNow() {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }

            status = .installing(info)

            let targetBundleURL: URL = {
                let current = Bundle.main.bundleURL
                if current.pathExtension.lowercased() == "app" {
                    return current
                }
                return URL(fileURLWithPath: "/Applications/WhiteDictate.app")
            }()

            UserDefaults.standard.set(info.version, forKey: Self.pendingWhatsNewVersionKey)
            UserDefaults.standard.set(info.releaseNotes, forKey: Self.pendingWhatsNewNotesKey)
            UserDefaults.standard.set(info.htmlURL.absoluteString, forKey: Self.pendingWhatsNewURLKey)

            try launchSelfReplaceScript(stagedApp: newAppURL, targetApp: targetBundleURL, workDir: workDir)
            NSApp.terminate(nil)
        } catch {
            if userInitiated {
                status = .error(error.localizedDescription)
            } else {
                status = .available(info)
            }
        }
    }

    private func launchSelfReplaceScript(stagedApp: URL, targetApp: URL, workDir: URL) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let scriptURL = workDir.appendingPathComponent("apply_update.sh")
        let script = """
        #!/bin/sh
        set -eu
        PID=\(pid)
        TARGET="\(Self.shellEscape(targetApp.path))"
        STAGED="\(Self.shellEscape(stagedApp.path))"
        WORKDIR="\(Self.shellEscape(workDir.path))"

        i=0
        while kill -0 "$PID" 2>/dev/null; do
          i=$((i + 1))
          if [ "$i" -gt 60 ]; then
            break
          fi
          sleep 0.25
        done

        BACKUP="${TARGET}.bak.$$"
        rm -rf "$BACKUP"
        if [ -e "$TARGET" ]; then
          mv "$TARGET" "$BACKUP"
        fi

        if /usr/bin/ditto "$STAGED" "$TARGET"; then
          rm -rf "$BACKUP"
        else
          if [ -e "$BACKUP" ]; then
            mv "$BACKUP" "$TARGET"
          fi
          exit 1
        fi

        /usr/bin/xattr -cr "$TARGET" 2>/dev/null || true
        /usr/bin/open -n "$TARGET"
        rm -rf "$WORKDIR"
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [scriptURL.path]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    // MARK: - Helpers

    private nonisolated static func isTrustedGitHubURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return host == "github.com"
            || host == "api.github.com"
            || host.hasSuffix(".github.com")
            || host.hasSuffix(".githubusercontent.com")
    }

    private nonisolated static func verifyBundleIdentifier(of appURL: URL, expected: String) -> Bool {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plistURL),
              let bundleID = dict["CFBundleIdentifier"] as? String else {
            return false
        }
        return bundleID == expected
    }

    private nonisolated static func shellEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "`", with: "\\`")
    }

    private nonisolated static func runProcess(executable: String, arguments: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(domain: "WhiteDictate.Updater", code: Int(proc.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "Helper command \(executable) failed (\(proc.terminationStatus))."
            ])
        }
    }

    private nonisolated static func locateAppBundle(inside dir: URL) -> URL? {
        let direct = dir.appendingPathComponent("WhiteDictate.app")
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return nil
        }
        return items.first(where: { $0.pathExtension.lowercased() == "app" })
    }

    private nonisolated static func sha256Hex(of fileURL: URL) throws -> String {
        let data = try Data(contentsOf: fileURL)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { buf in
            _ = CC_SHA256(buf.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func normalizeVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("v") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    static func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
        let pa = normalizeVersion(a).split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let pb = normalizeVersion(b).split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let count = max(pa.count, pb.count)
        for i in 0..<count {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va < vb { return .orderedAscending }
            if va > vb { return .orderedDescending }
        }
        return .orderedSame
    }
}
