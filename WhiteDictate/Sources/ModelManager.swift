import Foundation

struct DictationModelInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let filename: String
    let downloadURL: URL
    let sizeBytes: Int64
    let speedPercent: Int
    let accuracyPercent: Int
    let isRecommended: Bool
    let isMultilingual: Bool
    let languageSummary: String

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    static let catalog: [DictationModelInfo] = [
        DictationModelInfo(
            id: "parakeet-unified-en-0.6b",
            name: "Parakeet Unified EN 0.6B",
            filename: "parakeet-unified-en-0.6b-Q8_0.gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/parakeet-unified-en-0.6b-gguf/resolve/main/parakeet-unified-en-0.6b-Q8_0.gguf?download=true")!,
            sizeBytes: 731_357_568,
            speedPercent: 98,
            accuracyPercent: 96,
            isRecommended: true,
            isMultilingual: false,
            languageSummary: "English"
        ),
        DictationModelInfo(
            id: "nemotron-labs-unified-asr-0.6b",
            name: "Nemotron Labs Unified ASR 0.6B",
            filename: "nemotron-labs-unified-asr-0.6b-Q8_0.gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/nemotron-labs-unified-asr-0.6b-gguf/resolve/main/nemotron-labs-unified-asr-0.6b-Q8_0.gguf?download=true")!,
            sizeBytes: 740_361_088,
            speedPercent: 94,
            accuracyPercent: 95,
            isRecommended: false,
            isMultilingual: false,
            languageSummary: "English"
        ),
        DictationModelInfo(
            id: "parakeet-tdt-0.6b-v3",
            name: "Parakeet TDT 0.6B v3",
            filename: "parakeet-tdt-0.6b-v3-Q8_0.gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/parakeet-tdt-0.6b-v3-gguf/resolve/main/parakeet-tdt-0.6b-v3-Q8_0.gguf?download=true")!,
            sizeBytes: 739_508_576,
            speedPercent: 96,
            accuracyPercent: 95,
            isRecommended: false,
            isMultilingual: true,
            languageSummary: "25 Languages"
        ),
        DictationModelInfo(
            id: "moonshine-streaming-small",
            name: "Moonshine Streaming Small",
            filename: "moonshine-streaming-small-Q8_0.gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/moonshine-streaming-small-gguf/resolve/main/moonshine-streaming-small-Q8_0.gguf?download=true")!,
            sizeBytes: 198_506_848,
            speedPercent: 84,
            accuracyPercent: 91,
            isRecommended: false,
            isMultilingual: false,
            languageSummary: "English"
        ),
        DictationModelInfo(
            id: "moonshine-streaming-medium",
            name: "Moonshine Streaming Medium",
            filename: "moonshine-streaming-medium-Q8_0.gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/moonshine-streaming-medium-gguf/resolve/main/moonshine-streaming-medium-Q8_0.gguf?download=true")!,
            sizeBytes: 295_793_568,
            speedPercent: 78,
            accuracyPercent: 92,
            isRecommended: false,
            isMultilingual: false,
            languageSummary: "English"
        ),
        DictationModelInfo(
            id: "whisper-large-v3-turbo",
            name: "Whisper Large v3 Turbo",
            filename: "whisper-large-v3-turbo-Q8_0.gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/whisper-large-v3-turbo-gguf/resolve/main/whisper-large-v3-turbo-Q8_0.gguf?download=true")!,
            sizeBytes: 886_381_728,
            speedPercent: 76,
            accuracyPercent: 96,
            isRecommended: false,
            isMultilingual: true,
            languageSummary: "99+ Languages"
        ),
        DictationModelInfo(
            id: "cohere-transcribe-2.0-nano",
            name: "Cohere Transcribe 2 Nano",
            filename: "cohere-transcribe-2.0-nano-Q8_0.gguf",
            downloadURL: URL(string: "https://huggingface.co/handy-computer/cohere-transcribe-2.0-nano-gguf/resolve/main/cohere-transcribe-2.0-nano-Q8_0.gguf?download=true")!,
            sizeBytes: 527_797_280,
            speedPercent: 70,
            accuracyPercent: 98,
            isRecommended: false,
            isMultilingual: true,
            languageSummary: "Multilingual"
        ),
    ]
}

struct InstalledCustomModel: Identifiable, Hashable {
    var id: String { url.path }
    let name: String
    let url: URL

    var formattedSize: String {
        let vals = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let bytes = vals?.fileSize, bytes > 0 {
            return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        }
        return "Custom"
    }
}

struct ModelDownloadProgress {
    var fractionCompleted: Double
    var writtenBytes: Int64
    var totalBytes: Int64
}

struct DiarizationModelInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let filename: String
    let downloadURL: URL
    let sizeBytes: Int64
    let summary: String

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    static let sortformer = DiarizationModelInfo(
        id: "sortformer-4spk-v2.1",
        name: "Sortformer v2.1 Speaker Diarizer",
        filename: "diar_streaming_sortformer_4spk-v2.1-Q8_0.gguf",
        downloadURL: URL(string: "https://huggingface.co/handy-computer/diar_streaming_sortformer_4spk-v2.1-gguf/resolve/main/diar_streaming_sortformer_4spk-v2.1-Q8_0.gguf?download=true")!,
        sizeBytes: 145_752_064,
        summary: "Identifies who spoke when (Person 1–4) locally on Apple Metal for meetings and files."
    )
}

@MainActor
final class ModelManager: NSObject, ObservableObject {
    nonisolated static let appleSpeechModelToken = "apple-macos-speech"

    @Published private(set) var activeDownloads: [String: ModelDownloadProgress] = [:]
    @Published var lastError: String?
    @Published private(set) var diskRefreshTick = 0

    static func isModelPathValidOrAppleSpeech(_ path: String) -> Bool {
        if path == appleSpeechModelToken { return true }
        return !path.isEmpty && FileManager.default.fileExists(atPath: path)
    }

    var isAppleSpeechActive: Bool {
        settingsStore.settings.modelPath == Self.appleSpeechModelToken
    }

    func activateAppleSpeech() {
        settingsStore.settings.modelPath = Self.appleSpeechModelToken
        diskRefreshTick += 1
    }

    var isActiveModelMultilingual: Bool {
        if isAppleSpeechActive { return true }
        let activePath = settingsStore.settings.modelPath
        guard !activePath.isEmpty, FileManager.default.fileExists(atPath: activePath) else {
            return false
        }
        let filename = URL(fileURLWithPath: activePath).lastPathComponent
        if let match = DictationModelInfo.catalog.first(where: { $0.filename == filename }) {
            return match.isMultilingual
        }
        return true
    }

    let modelsDir: URL
    private let settingsStore: SettingsStore
    private var urlSession: URLSession!
    private var tasksByID: [String: URLSessionDownloadTask] = [:]
    private var metaByTaskID: [Int: (id: String, filename: String, expectedBytes: Int64, autoSelect: Bool)] = [:]

    init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
        self.modelsDir = SettingsStore.appSupportURL.appendingPathComponent("models", isDirectory: true)
        super.init()
        try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: modelsDir.path)

        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        self.urlSession = URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }

    func localURL(for model: DictationModelInfo) -> URL {
        modelsDir.appendingPathComponent(model.filename)
    }

    func isInstalled(_ model: DictationModelInfo) -> Bool {
        _ = diskRefreshTick
        let standardPath = localURL(for: model).path
        if FileManager.default.fileExists(atPath: standardPath) {
            return true
        }
        let activePath = settingsStore.settings.modelPath
        if !activePath.isEmpty,
           URL(fileURLWithPath: activePath).lastPathComponent == model.filename,
           FileManager.default.fileExists(atPath: activePath) {
            return true
        }
        return false
    }

    func isActive(_ model: DictationModelInfo) -> Bool {
        let activePath = settingsStore.settings.modelPath
        guard !activePath.isEmpty, FileManager.default.fileExists(atPath: activePath) else {
            return false
        }
        return URL(fileURLWithPath: activePath).lastPathComponent == model.filename
    }

    var installedCatalogModels: [DictationModelInfo] {
        DictationModelInfo.catalog.filter { isInstalled($0) }
    }

    var availableCatalogModels: [DictationModelInfo] {
        DictationModelInfo.catalog.filter { !isInstalled($0) }
    }

    var installedCustomModels: [InstalledCustomModel] {
        _ = diskRefreshTick
        let catalogNames = Set(DictationModelInfo.catalog.map(\.filename)).union([DiarizationModelInfo.sortformer.filename])
        var results: [InstalledCustomModel] = []
        if let files = try? FileManager.default.contentsOfDirectory(at: modelsDir, includingPropertiesForKeys: nil) {
            for url in files where url.pathExtension.lowercased() == "gguf" && !catalogNames.contains(url.lastPathComponent) {
                results.append(InstalledCustomModel(name: url.deletingPathExtension().lastPathComponent, url: url))
            }
        }
        let activePath = settingsStore.settings.modelPath
        if !activePath.isEmpty, FileManager.default.fileExists(atPath: activePath) {
            let activeURL = URL(fileURLWithPath: activePath)
            if !catalogNames.contains(activeURL.lastPathComponent)
                && !results.contains(where: { $0.url.path == activeURL.path }) {
                results.append(InstalledCustomModel(name: activeURL.deletingPathExtension().lastPathComponent, url: activeURL))
            }
        }
        return results
    }

    var activeModelDisplayName: String {
        if isAppleSpeechActive {
            return "Apple Built-in Speech"
        }
        let activePath = settingsStore.settings.modelPath
        guard !activePath.isEmpty, FileManager.default.fileExists(atPath: activePath) else {
            return "No model installed"
        }
        let filename = URL(fileURLWithPath: activePath).lastPathComponent
        if let match = DictationModelInfo.catalog.first(where: { $0.filename == filename }) {
            return match.name
        }
        return URL(fileURLWithPath: activePath).deletingPathExtension().lastPathComponent
    }

    var activeModelRevealTarget: URL {
        let activePath = settingsStore.settings.modelPath
        if activePath != Self.appleSpeechModelToken,
           !activePath.isEmpty,
           FileManager.default.fileExists(atPath: activePath) {
            return URL(fileURLWithPath: activePath)
        }
        return modelsDir
    }

    var isCustomModelActive: Bool {
        if isAppleSpeechActive { return false }
        let activePath = settingsStore.settings.modelPath
        guard !activePath.isEmpty, FileManager.default.fileExists(atPath: activePath) else {
            return false
        }
        let filename = URL(fileURLWithPath: activePath).lastPathComponent
        return !DictationModelInfo.catalog.contains(where: { $0.filename == filename })
    }

    func activateModel(_ model: DictationModelInfo) {
        let standard = localURL(for: model)
        if FileManager.default.fileExists(atPath: standard.path) {
            settingsStore.settings.modelPath = standard.path
        } else {
            let current = settingsStore.settings.modelPath
            if URL(fileURLWithPath: current).lastPathComponent == model.filename,
               FileManager.default.fileExists(atPath: current) {
                settingsStore.settings.modelPath = current
            }
        }
    }

    func activateCustomFile(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        settingsStore.settings.modelPath = url.path
        diskRefreshTick += 1
    }

    func downloadModel(_ model: DictationModelInfo) {
        guard activeDownloads[model.id] == nil else { return }
        lastError = nil

        let shouldAutoSelect = settingsStore.settings.modelPath.isEmpty
            || !FileManager.default.fileExists(atPath: settingsStore.settings.modelPath)

        activeDownloads[model.id] = ModelDownloadProgress(
            fractionCompleted: 0,
            writtenBytes: 0,
            totalBytes: model.sizeBytes
        )
        let task = urlSession.downloadTask(with: model.downloadURL)
        tasksByID[model.id] = task
        metaByTaskID[task.taskIdentifier] = (model.id, model.filename, model.sizeBytes, shouldAutoSelect)
        task.resume()
    }

    func downloadCustomURL(_ urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https" else {
            lastError = "Custom model downloads must use HTTPS for security."
            return
        }
        let customID = "custom-url"
        guard activeDownloads[customID] == nil else { return }
        lastError = nil

        var filename = url.lastPathComponent
        if filename.isEmpty || !filename.lowercased().hasSuffix(".gguf") {
            filename = "custom-\(Int(Date().timeIntervalSince1970)).gguf"
        }

        activeDownloads[customID] = ModelDownloadProgress(
            fractionCompleted: 0,
            writtenBytes: 0,
            totalBytes: 0
        )
        let task = urlSession.downloadTask(with: url)
        tasksByID[customID] = task
        metaByTaskID[task.taskIdentifier] = (customID, filename, 0, true)
        task.resume()
    }

    func cancelDownload(id: String) {
        tasksByID[id]?.cancel()
        tasksByID.removeValue(forKey: id)
        activeDownloads.removeValue(forKey: id)
    }

    func deleteModel(_ model: DictationModelInfo) {
        let standard = localURL(for: model)
        if FileManager.default.fileExists(atPath: standard.path) {
            try? FileManager.default.removeItem(at: standard)
        }
        if isActive(model) {
            if let fallback = DictationModelInfo.catalog.first(where: { $0.id != model.id && isInstalled($0) }) {
                settingsStore.settings.modelPath = localURL(for: fallback).path
            } else {
                settingsStore.settings.modelPath = ""
            }
        }
        diskRefreshTick += 1
    }

    func deleteCustomModel(_ custom: InstalledCustomModel) {
        if FileManager.default.fileExists(atPath: custom.url.path) {
            try? FileManager.default.removeItem(at: custom.url)
        }
        if settingsStore.settings.modelPath == custom.url.path {
            if let fallback = installedCatalogModels.first {
                settingsStore.settings.modelPath = localURL(for: fallback).path
            } else {
                settingsStore.settings.modelPath = ""
            }
        }
        diskRefreshTick += 1
    }

    // MARK: - Speaker Diarizer (Sortformer v2.1)

    var diarizerURL: URL {
        modelsDir.appendingPathComponent(DiarizationModelInfo.sortformer.filename)
    }

    var isDiarizerInstalled: Bool {
        _ = diskRefreshTick
        return FileManager.default.fileExists(atPath: diarizerURL.path)
    }

    var diarizerPathIfInstalled: String? {
        isDiarizerInstalled ? diarizerURL.path : nil
    }

    func downloadDiarizer() {
        let m = DiarizationModelInfo.sortformer
        guard activeDownloads[m.id] == nil else { return }
        lastError = nil
        activeDownloads[m.id] = ModelDownloadProgress(
            fractionCompleted: 0,
            writtenBytes: 0,
            totalBytes: m.sizeBytes
        )
        let task = urlSession.downloadTask(with: m.downloadURL)
        tasksByID[m.id] = task
        metaByTaskID[task.taskIdentifier] = (m.id, m.filename, m.sizeBytes, false)
        task.resume()
    }

    func deleteDiarizer() {
        if FileManager.default.fileExists(atPath: diarizerURL.path) {
            try? FileManager.default.removeItem(at: diarizerURL)
        }
        diskRefreshTick += 1
    }
}

extension ModelManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        Task { @MainActor in
            guard let meta = metaByTaskID[downloadTask.taskIdentifier] else { return }
            let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : meta.expectedBytes
            let fraction = total > 0 ? min(1.0, Double(totalBytesWritten) / Double(total)) : 0
            activeDownloads[meta.id] = ModelDownloadProgress(
                fractionCompleted: fraction,
                writtenBytes: totalBytesWritten,
                totalBytes: total
            )
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let tempCopy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gguf")
        let moveOk = (try? FileManager.default.moveItem(at: location, to: tempCopy)) != nil

        Task { @MainActor in
            guard let meta = metaByTaskID.removeValue(forKey: downloadTask.taskIdentifier) else {
                try? FileManager.default.removeItem(at: tempCopy)
                return
            }
            tasksByID.removeValue(forKey: meta.id)
            activeDownloads.removeValue(forKey: meta.id)

            if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                try? FileManager.default.removeItem(at: tempCopy)
                lastError = "Download failed (HTTP \(http.statusCode)) for \(meta.filename)."
                return
            }

            guard moveOk else {
                lastError = "Failed to stage downloaded file."
                return
            }

            let dest = modelsDir.appendingPathComponent(meta.filename)
            do {
                try FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.moveItem(at: tempCopy, to: dest)
                if meta.autoSelect {
                    settingsStore.settings.modelPath = dest.path
                }
                diskRefreshTick += 1
            } catch {
                try? FileManager.default.removeItem(at: tempCopy)
                lastError = "Failed to save \(meta.filename): \(error.localizedDescription)"
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error else { return }
        let nsErr = error as NSError
        Task { @MainActor in
            guard let meta = metaByTaskID.removeValue(forKey: task.taskIdentifier) else { return }
            tasksByID.removeValue(forKey: meta.id)
            activeDownloads.removeValue(forKey: meta.id)
            if nsErr.code != NSURLErrorCancelled {
                lastError = "Download error: \(error.localizedDescription)"
            }
        }
    }
}
