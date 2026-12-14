import AVFoundation
import Foundation
import Speech

/// Streams 16 kHz mono Float32 PCM audio chunks through Apple's built-in `SFSpeechRecognizer`
/// and supports offline audio file transcription via `SFSpeechURLRecognitionRequest`.
enum AppleSpeechTranscriber {
    private static let pcmFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16000,
        channels: 1,
        interleaved: false
    )!

    private final class RecognitionState: @unchecked Sendable {
        private let lock = NSLock()
        var latestText: String = ""
        var finalError: String?
        var isDone = false
        let doneSemaphore = DispatchSemaphore(value: 0)

        func update(text: String, isFinal: Bool, error: Error?) {
            lock.lock()
            if !text.isEmpty {
                latestText = text
            }
            if let error, finalError == nil {
                let ns = error as NSError
                // Ignore harmless cancellation/no-speech codes when user stops cleanly
                if !(ns.domain == "kLSRErrorDomain" && (ns.code == 301 || ns.code == 1110))
                    && !(ns.domain == "kAFAssistantErrorDomain" && ns.code == 1110) {
                    finalError = error.localizedDescription
                }
            }
            let shouldSignal = (isFinal || error != nil) && !isDone
            if shouldSignal {
                isDone = true
            }
            lock.unlock()
            if shouldSignal {
                doneSemaphore.signal()
            }
        }

        func snapshot() -> (text: String, error: String?) {
            lock.lock()
            let t = latestText
            let e = finalError
            lock.unlock()
            return (t, e)
        }
    }

    static func resolveLocale(for languageCode: String) -> Locale {
        if languageCode.isEmpty || languageCode == "auto" {
            if let preferred = Locale.preferredLanguages.first {
                return Locale(identifier: preferred)
            }
            return Locale(identifier: "en-US")
        }
        if languageCode == "en" {
            return Locale(identifier: "en-US")
        }
        return Locale(identifier: languageCode)
    }

    static func ensureAuthorization() -> String? {
        let current = SFSpeechRecognizer.authorizationStatus()
        switch current {
        case .authorized:
            return nil
        case .denied, .restricted:
            return "Speech Recognition permission is denied. Enable it in System Settings → Privacy & Security → Speech Recognition."
        case .notDetermined:
            let sem = DispatchSemaphore(value: 0)
            var result: SFSpeechRecognizerAuthorizationStatus = .notDetermined
            SFSpeechRecognizer.requestAuthorization { status in
                result = status
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 30)
            if result == .authorized {
                return nil
            }
            return "Speech Recognition permission is required for Apple Built-in Speech."
        @unknown default:
            return "Speech Recognition is unavailable on this Mac."
        }
    }

    static func splitLiveDisplay(text: String) -> (committed: String, tentative: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", "") }
        if let lastSpace = trimmed.lastIndex(of: " ") {
            let prefix = String(trimmed[..<lastSpace])
            let suffix = String(trimmed[lastSpace...])
            return (prefix, suffix)
        }
        return ("", trimmed)
    }

    static func createStreamingSession(
        languageCode: String,
        customWords: [String],
        onReady: @escaping () -> Void,
        onPartial: @escaping (String, String) -> Void,
        onError: @escaping (String) -> Void
    ) -> (request: SFSpeechAudioBufferRecognitionRequest, task: SFSpeechRecognitionTask, finishAndWait: (_ cancelled: Bool) -> (text: String, error: String?))? {
        if let authError = ensureAuthorization() {
            onError(authError)
            return nil
        }

        let locale = resolveLocale(for: languageCode)
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")) else {
            onError("Apple Speech Recognizer is not available for the selected language.")
            return nil
        }
        guard recognizer.isAvailable else {
            onError("Apple Speech Recognizer is temporarily unavailable on this Mac.")
            return nil
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if !customWords.isEmpty {
            request.contextualStrings = customWords.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }

        let state = RecognitionState()
        onReady()

        let task = recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString ?? state.snapshot().text
            if let result, !result.bestTranscription.formattedString.isEmpty {
                let (committed, tentative) = splitLiveDisplay(text: result.bestTranscription.formattedString)
                onPartial(committed, tentative)
            }
            let isFinal = result?.isFinal ?? false
            if isFinal || error != nil {
                state.update(text: text, isFinal: isFinal, error: error)
            } else if !text.isEmpty {
                state.update(text: text, isFinal: false, error: nil)
            }
        }

        let finish: (_ cancelled: Bool) -> (text: String, error: String?) = { cancelled in
            request.endAudio()
            if cancelled {
                task.cancel()
                return ("", nil)
            }
            _ = state.doneSemaphore.wait(timeout: .now() + 2.5)
            task.finish()
            return state.snapshot()
        }

        return (request, task, finish)
    }

    static func appendPCM(_ samples: [Float], to request: SFSpeechAudioBufferRecognitionRequest) {
        guard !samples.isEmpty else { return }
        let frameCount = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount
        if let dst = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { src in
                guard let base = src.baseAddress else { return }
                dst.update(from: base, count: samples.count)
            }
            request.append(buffer)
        }
    }

    static func transcribeAudioFile(
        url: URL,
        languageCode: String,
        customWords: [String],
        isCancelled: @escaping () -> Bool
    ) throws -> String {
        if let authError = ensureAuthorization() {
            throw NSError(domain: "WhiteDictate.AppleSpeech", code: 1, userInfo: [NSLocalizedDescriptionKey: authError])
        }
        let locale = resolveLocale(for: languageCode)
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else {
            throw NSError(domain: "WhiteDictate.AppleSpeech", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Apple Speech Recognizer is currently unavailable."
            ])
        }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        if !customWords.isEmpty {
            request.contextualStrings = customWords.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }

        let state = RecognitionState()
        let task = recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let isFinal = result?.isFinal ?? false
            if isFinal || error != nil {
                state.update(text: text, isFinal: isFinal, error: error)
            }
        }

        while state.doneSemaphore.wait(timeout: .now() + 0.15) == .timedOut {
            if isCancelled() {
                task.cancel()
                throw CancellationError()
            }
        }

        let snap = state.snapshot()
        if let errMsg = snap.error, snap.text.isEmpty {
            throw NSError(domain: "WhiteDictate.AppleSpeech", code: 3, userInfo: [NSLocalizedDescriptionKey: errMsg])
        }
        return snap.text
    }
}
