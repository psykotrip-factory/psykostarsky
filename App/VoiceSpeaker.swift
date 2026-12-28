import AVFoundation
import Foundation
import os

enum TTSBackend: String, CaseIterable, Identifiable {
    case fishFree = "fish-audio/s3-pro:free"
    case elevenFlash = "elevenlabs/eleven-flash-v2.5"
    case elevenV4Turbo = "elevenlabs/eleven-v4-turbo"
    case geminiFlash = "google/gemini-2.5-flash-tts"
    case apple = "apple"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fishFree: "Fish Audio S3 Pro (Gratuit)"
        case .elevenFlash: "ElevenLabs Flash v2.5"
        case .elevenV4Turbo: "ElevenLabs v4 Turbo"
        case .geminiFlash: "Gemini 2.5 Flash TTS"
        case .apple: "Apple (local, offline)"
        }
    }

    var defaultVoice: String? {
        switch self {
        case .fishFree: nil
        case .elevenFlash, .elevenV4Turbo: "adam"
        case .geminiFlash: "Puck"
        case .apple: nil
        }
    }

    var responseFormat: String {
        switch self {
        case .geminiFlash: "wav"
        default: "mp3"
        }
    }

    var availableVoices: [String] {
        switch self {
        case .elevenFlash, .elevenV4Turbo:
            ["adam", "george", "daniel", "brian", "chris", "charlie", "liam", "roger", "will", "eric", "harry", "bill", "callum", "sarah", "alice", "bella", "laura", "lily", "matilda"]
        case .geminiFlash:
            ["Charon", "Fenrir", "Orus", "Puck", "Zephyr", "Kore", "Aoede", "Leda"]
        case .fishFree, .apple:
            []
        }
    }
}

/// Speaks Stardive's replies aloud using natural neural TTS via OpenRouter (`POST /api/v1/audio/speech`)
/// using the existing OpenRouter API key stored in Keychain. Falls back to Apple `AVSpeechSynthesizer`
/// only when offline, when no key is configured, or if the user selects Apple explicitly.
///
/// Includes a thread-safe acoustic echo gate (`isEchoGated`) so the iPad microphone does NOT pick up
/// Stardive's own voice and cut itself off in a feedback loop.
@MainActor
final class VoiceSpeaker: NSObject, ObservableObject {
    static let shared = VoiceSpeaker()

    @Published private(set) var lastStatus = ""
    @Published private(set) var isSpeaking = false

    /// Thread-safe lock read directly from the audio capture thread and SessionController.
    private struct GateState {
        var speaking = false
        var speakingDeadline: Date = .distantPast
        var cooldownUntil: Date = .distantPast
    }
    private let gate = OSAllocatedUnfairLock(initialState: GateState())

    /// Acoustic reverb tail after playback stops before re-opening the mic to speech recognition.
    private static let tailCooldownSeconds: TimeInterval = 0.45

    nonisolated var isEchoGated: Bool {
        let now = Date()
        return gate.withLock { state in
            (state.speaking && now < state.speakingDeadline) || now < state.cooldownUntil
        }
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var currentTask: Task<Void, Never>?
    private var speakingTimeout: DispatchWorkItem?
    private var lastSpokenText = ""
    private var lastSpokenAt = Date.distantPast

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    private func setSpeaking(_ speaking: Bool, maxDuration: TimeInterval = 12) {
        speakingTimeout?.cancel()
        speakingTimeout = nil
        let now = Date()
        let clamped = max(2.0, min(30.0, maxDuration))
        self.isSpeaking = speaking
        gate.withLock { state in
            if state.speaking && !speaking {
                state.cooldownUntil = now.addingTimeInterval(Self.tailCooldownSeconds)
            }
            state.speaking = speaking
            state.speakingDeadline = speaking ? now.addingTimeInterval(clamped) : .distantPast
        }
        if speaking {
            // Failsafe: if AVSpeechSynthesizer / AVAudioPlayer ever drops its finish callback
            // on a route change, release the echo gate so the microphone never stays muted forever.
            let item = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    guard let self, self.isSpeaking else { return }
                    self.setSpeaking(false)
                }
            }
            speakingTimeout = item
            DispatchQueue.main.asyncAfter(deadline: .now() + clamped, execute: item)
        }
    }

    func speak(
        _ text: String,
        backend: TTSBackend = .fishFree,
        voice: String = "",
        languageCode: String = "auto",
        interrupt: Bool = true,
        force: Bool = false
    ) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        let now = Date()
        if !force && cleaned == lastSpokenText && now.timeIntervalSince(lastSpokenAt) < 6.0 {
            return
        }
        lastSpokenText = cleaned
        lastSpokenAt = now

        if interrupt { stop() }

        guard backend != .apple, let apiKey = SecretStore.get(.openrouter), !apiKey.isEmpty else {
            lastStatus = backend == .apple ? "Apple local" : "Clé OpenRouter manquante — repli Apple"
            speakWithApple(cleaned, languageCode: languageCode)
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            self.lastStatus = "Génération audio (\(backend.label))…"
            do {
                let data = try await Self.fetchOpenRouterSpeech(
                    text: cleaned,
                    backend: backend,
                    voice: voice,
                    languageCode: languageCode,
                    apiKey: apiKey
                )
                try Task.checkCancellation()
                try self.playAudioData(data)
                self.lastStatus = "OK • \(backend.label) (\(data.count / 1024) Ko)"
            } catch is CancellationError {
                return
            } catch {
                self.lastStatus = "Erreur \(backend.rawValue): \(error.localizedDescription) — repli Apple"
                self.speakWithApple(cleaned, languageCode: languageCode)
            }
        }
        currentTask = task
    }

    func stop() {
        currentTask?.cancel()
        currentTask = nil
        audioPlayer?.stop()
        audioPlayer = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        setSpeaking(false)
    }

    private func playAudioData(_ data: Data) throws {
        // Keep the existing AVAudioSession untouched so AVAudioEngine never resets its route.
        let player = try AVAudioPlayer(data: data)
        player.volume = 1.0
        player.delegate = self
        player.prepareToPlay()
        setSpeaking(true, maxDuration: max(3.0, player.duration + 1.5))
        guard player.play() else {
            setSpeaking(false)
            throw NSError(domain: "VoiceSpeaker", code: 2, userInfo: [NSLocalizedDescriptionKey: "Impossible de lire le flux audio"])
        }
        self.audioPlayer = player
    }

    private static func fetchOpenRouterSpeech(
        text: String,
        backend: TTSBackend,
        voice: String,
        languageCode: String,
        apiKey: String
    ) async throws -> Data {
        let url = URL(string: "https://openrouter.ai/api/v1/audio/speech")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 6
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("PsykoStarsky", forHTTPHeaderField: "X-Title")

        var body: [String: Any] = [
            "model": backend.rawValue,
            "input": text,
            "response_format": backend.responseFormat,
        ]
        let chosenVoice = voice.isEmpty ? backend.defaultVoice : voice
        if let chosenVoice, !chosenVoice.isEmpty, backend.availableVoices.contains(chosenVoice) {
            body["voice"] = chosenVoice
        }
        if backend == .fishFree || backend == .elevenFlash {
            body["speed"] = 1.05
        }
        if backend == .fishFree || backend == .geminiFlash {
            let lang = (languageCode == "en-US") ? "English" : "French"
            body["instructions"] = "Speak naturally in \(lang) with a warm, deep, calm male voice. Clear and concise."
        }

        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "VoiceSpeaker", code: 0, userInfo: [NSLocalizedDescriptionKey: "Réponse invalide"])
        }
        guard (200...299).contains(http.statusCode), !data.isEmpty else {
            let detail = String(data: data.prefix(240), encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw NSError(domain: "VoiceSpeaker", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(detail)"])
        }
        return data
    }

    private func speakWithApple(_ text: String, languageCode: String) {
        let utterance = AVSpeechUtterance(string: text)
        let lang = resolvedLanguage(for: languageCode)
        utterance.voice = bestAppleVoice(for: lang)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        utterance.volume = 1.0
        let estimated = max(4.0, min(25.0, Double(text.count) * 0.14 + 3.0))
        setSpeaking(true, maxDuration: estimated)
        synthesizer.speak(utterance)
    }

    private func resolvedLanguage(for code: String) -> String {
        switch code {
        case "fr-FR", "en-US": return code
        default:
            return Locale.current.identifier.hasPrefix("en") ? "en-US" : "fr-FR"
        }
    }

    private func bestAppleVoice(for language: String) -> AVSpeechSynthesisVoice? {
        let prefix = String(language.prefix(2))
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(prefix) }
        let malePreferred = candidates.filter {
            let n = $0.name.lowercased()
            return n.contains("thomas") || n.contains("nicolas") || n.contains("jacques") || n.contains("daniel") || n.contains("oliver") || $0.gender == .male
        }
        let pool = malePreferred.isEmpty ? candidates : malePreferred
        if let premium = pool.first(where: { $0.quality == .premium }) { return premium }
        if let enhanced = pool.first(where: { $0.quality == .enhanced }) { return enhanced }
        return pool.first ?? AVSpeechSynthesisVoice(language: language)
    }
}

extension VoiceSpeaker: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            if self.audioPlayer === player {
                self.audioPlayer = nil
                self.setSpeaking(false)
            }
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        Task { @MainActor in
            if self.audioPlayer === player {
                self.audioPlayer = nil
                self.setSpeaking(false)
            }
        }
    }
}

extension VoiceSpeaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.setSpeaking(false)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.setSpeaking(false)
        }
    }
}
