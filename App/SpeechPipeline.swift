import AVFoundation
import Speech

/// Turns microphone buffers into utterances using Apple's reliable `SFSpeechRecognizer`.
///
/// Uses a clean `0.7 s` silence endpoint so French sentences aren't clipped mid-phrase,
/// prefers on-device recognition when available, and automatically falls back once to
/// server recognition if on-device recognition fails with an empty transcript.
final class SpeechPipeline {
    enum Failure: Error, CustomStringConvertible {
        case microphoneDenied, speechDenied, recognizerUnavailable

        var description: String {
            switch self {
            case .microphoneDenied: "Microphone access was denied."
            case .speechDenied: "Speech recognition access was denied."
            case .recognizerUnavailable: "Speech recognition is not available for this language."
            }
        }
    }

    /// Called on the main queue with the transcript so far of the utterance in progress.
    var onPartial: ((String) -> Void)?
    /// Called on the main queue once per finished utterance.
    var onUtterance: ((String) -> Void)?
    /// Called on the main queue if recognition hits a real non-silence error.
    var onError: ((String) -> Void)?

    /// Seconds without a transcript change that end an utterance (0.7 s avoids cutting French phrases).
    var endpointSilence: TimeInterval = 0.7

    private let resolvedLocale: Locale
    private let recognizer: SFSpeechRecognizer?

    init(languageCode: String = "auto") {
        let resolved: String
        switch languageCode {
        case "fr-FR", "en-US": resolved = languageCode
        default:
            let id = Locale.current.identifier
            resolved = id.hasPrefix("en") ? "en-US" : "fr-FR"
        }
        self.resolvedLocale = Locale(identifier: resolved)
        self.recognizer = SFSpeechRecognizer(locale: self.resolvedLocale)
    }

    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    // Main queue only.
    private var task: SFSpeechRecognitionTask?
    private var current = ""
    private var endpoint: DispatchWorkItem?
    private var running = false
    private var triedServerFallback = false
    private var preferServerRecognition = false
    private(set) var onDevice = false
    private(set) var engineName = "apple-speech"
    private(set) var restarts = 0
    private(set) var lastError = ""

    static func requestPermissions() async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw Failure.microphoneDenied }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { throw Failure.speechDenied }
    }

    func start() throws {
        guard !running else { return }
        guard let recognizer, recognizer.isAvailable else { throw Failure.recognizerUnavailable }
        running = true
        engineName = "apple-speech"
        beginRecognition()
    }

    func stop() {
        guard running else { return }
        running = false
        endpoint?.cancel()
        endpoint = nil
        endRecognition()
        current = ""
    }

    // MARK: - Audio thread

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let activeRequest = request
        lock.unlock()
        activeRequest?.append(buffer)
    }

    // MARK: - SFSpeechRecognizer

    private func beginRecognition() {
        guard running, let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        onDevice = !preferServerRecognition && recognizer.supportsOnDeviceRecognition
        request.requiresOnDeviceRecognition = onDevice

        lock.lock()
        self.request = request
        lock.unlock()

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                self?.handle(result: result, error: error, for: request)
            }
        }
    }

    private func endRecognition() {
        lock.lock()
        let old = request
        request = nil
        lock.unlock()
        old?.endAudio()
        task?.cancel()
        task = nil
    }

    private func handle(result: SFSpeechRecognitionResult?, error: Error?, for request: SFSpeechAudioBufferRecognitionRequest) {
        lock.lock()
        let isCurrent = request === self.request
        lock.unlock()
        guard running, isCurrent else { return }

        if let result {
            let text = result.bestTranscription.formattedString
            if text != current {
                current = text
                onPartial?(text)
                scheduleEndpoint()
            }
            if result.isFinal {
                finishUtterance()
                return
            }
        }
        if let error {
            let nsErr = error as NSError
            lastError = nsErr.localizedDescription
            if onDevice, !triedServerFallback, current.isEmpty, nsErr.code != 1110 {
                triedServerFallback = true
                preferServerRecognition = true
                finishUtterance(restartAfter: 0.15)
                return
            }
            if nsErr.code != 1110 && nsErr.code != 216 && nsErr.code != 301 {
                onError?("Dictée Apple : \(nsErr.localizedDescription)")
            }
            finishUtterance(restartAfter: nsErr.code == 1110 ? 0.12 : 0.25)
        }
    }

    private func scheduleEndpoint() {
        endpoint?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.finishUtterance() }
        endpoint = item
        DispatchQueue.main.asyncAfter(deadline: .now() + endpointSilence, execute: item)
    }

    private func finishUtterance(restartAfter delay: TimeInterval = 0) {
        endpoint?.cancel()
        endpoint = nil
        let text = current.trimmingCharacters(in: .whitespacesAndNewlines)
        current = ""
        endRecognition()
        if !text.isEmpty {
            onUtterance?(text)
        }
        restarts += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.running, self.task == nil else { return }
            self.beginRecognition()
        }
    }
}
