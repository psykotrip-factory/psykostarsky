import ActionModels
import AgentLoop
import AVFoundation
import Combine
import Foundation
import RunnerClient
import SonioxSpeech
import StardiveProtocol

struct ChatMessage: Identifiable, Equatable {
    enum Role: Equatable { case user, agent }
    let id = UUID()
    let role: Role
    let text: String
    let timestamp = Date()
}

/// One voice or chat session: microphone and/or typed input in, actions on the device, Dynamic Island out.
@MainActor
final class SessionController: ObservableObject {
    typealias Phase = StardiveActivityAttributes.Phase

    enum Failure: Error, CustomStringConvertible {
        case microphoneDenied
        case noModelKey
        case missingKey(String)

        var description: String {
            switch self {
            case .microphoneDenied: "Microphone access was denied."
            case .noModelKey: "Add an OpenRouter API key in Settings to start."
            case .missingKey(let provider): "Missing \(provider) API key. Add it in Settings or choose another model."
            }
        }
    }

    static let shared = SessionController()

    let actionCatalog = ActionCatalog()
    @Published var actionChoice = ActionChoice(rawValue: UserDefaults.standard.string(forKey: "actionModel") ?? "") ?? .automatic {
        didSet { UserDefaults.standard.set(actionChoice.rawValue, forKey: "actionModel") }
    }
    @Published var voiceChoice = VoiceChoice(rawValue: UserDefaults.standard.string(forKey: "voiceModel") ?? "") ?? .automatic {
        didSet { UserDefaults.standard.set(voiceChoice.rawValue, forKey: "voiceModel") }
    }
    @Published var skipActionCountdowns = UserDefaults.standard.bool(forKey: "skipActionCountdowns") {
        didSet { UserDefaults.standard.set(skipActionCountdowns, forKey: "skipActionCountdowns") }
    }
    @Published var predictiveMode = UserDefaults.standard.object(forKey: "predictiveMode") == nil
        ? true
        : UserDefaults.standard.bool(forKey: "predictiveMode") {
        didSet { UserDefaults.standard.set(predictiveMode, forKey: "predictiveMode") }
    }
    @Published var fastSettling = UserDefaults.standard.object(forKey: "fastSettling") == nil
        ? false
        : UserDefaults.standard.bool(forKey: "fastSettling") {
        didSet { UserDefaults.standard.set(fastSettling, forKey: "fastSettling") }
    }
    @Published var speakResponses = UserDefaults.standard.object(forKey: "speakResponses") == nil
        ? true
        : UserDefaults.standard.bool(forKey: "speakResponses") {
        didSet {
            UserDefaults.standard.set(speakResponses, forKey: "speakResponses")
            if !speakResponses { VoiceSpeaker.shared.stop() }
        }
    }
    @Published var speechLanguage = UserDefaults.standard.string(forKey: "speechLanguage") ?? "auto" {
        didSet { UserDefaults.standard.set(speechLanguage, forKey: "speechLanguage") }
    }
    @Published var ttsBackend = TTSBackend(rawValue: UserDefaults.standard.string(forKey: "ttsBackendV2") ?? "") ?? .elevenFlash {
        didSet {
            UserDefaults.standard.set(ttsBackend.rawValue, forKey: "ttsBackendV2")
            if let def = ttsBackend.defaultVoice, !ttsBackend.availableVoices.contains(ttsVoice) {
                ttsVoice = def
            }
        }
    }
    @Published var ttsVoice = UserDefaults.standard.string(forKey: "ttsVoiceV2") ?? "adam" {
        didSet { UserDefaults.standard.set(ttsVoice, forKey: "ttsVoiceV2") }
    }
    @Published var audioOutputMode = AudioOutputMode.currentSaved {
        didSet {
            UserDefaults.standard.set(audioOutputMode.rawValue, forKey: "audioOutputMode")
            if isRunning || micActive {
                try? audioOutputMode.applyToSession()
            }
            AudioRouteMonitor.shared.refresh()
        }
    }
    @Published private(set) var isStarting = false
    @Published private(set) var isStopping = false
    @Published private(set) var isRunning = false
    var canConfigure: Bool { !isRunning && !isStarting && !isStopping }
    @Published private(set) var phase: Phase = .listening
    @Published private(set) var label = "Idle"
    @Published private(set) var heard = ""
    @Published private(set) var utterances: [String] = []
    @Published private(set) var agentReplies: [String] = []
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var isChatOnly = false
    @Published private(set) var lastLatencyText = ""
    @Published private(set) var problem = ""
    @Published private(set) var level: Float = 0

    private let mic = MicCapture()
    private var micActive = false
    private var appleSpeech: SpeechPipeline?
    private var inputMonitor: AudioInputMonitor?
    private var speechTask: Task<Void, Never>?
    private var speechName = "off"
    private let island = IslandController()
    private var recognizer: (any SpeechRecognizing)?
    private var loop: AgentLoop?
    private var phone: RunnerClient?
    private var work: [Task<Void, Never>] = []
    private var meter: Timer?
    private var idleTimer: Timer?
    private var lastActivityAt: Date = .now
    static let inactivityTimeout: TimeInterval = 300
    private var startup: Task<Void, Error>?
    private var startedAt: Date?
    private var modelName = ""
    private var lastTask: TaskMetrics?
    private var log = SessionLog()

    private init() {
        // One-time fix: clear stuck DeepSeek `effort: max` + broken `ultrafast` tier that stalled real-time actions.
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "migratedDeepSeekEffortV1") {
            defaults.set(true, forKey: "migratedDeepSeekEffortV1")
            if actionCatalog.routing == .ultrafast {
                defaults.set(OpenRouterRouting.recommended.rawValue, forKey: "actionRouting")
                actionCatalog.routing = .recommended
            }
            actionCatalog.clearSavedEffort(for: "deepseek/deepseek-v4.1-flash-1214")
            if actionChoice == .model("deepseek/deepseek-v4.1-flash-1214") {
                actionChoice = .automatic
            }
        }
        // One-time fix: clear `automatic: high` reasoning effort and switch away from Soniox if needed
        // so French voice recognition works reliably out of the box via Apple Speech (fr-FR).
        if !defaults.bool(forKey: "migratedVoiceAndEffortV2") {
            defaults.set(true, forKey: "migratedVoiceAndEffortV2")
            actionCatalog.clearAllEfforts()
            actionCatalog.routing = .recommended
            actionChoice = .automatic
            voiceChoice = .apple
            speechLanguage = "fr-FR"
        }
        // One-time fix: clear stale pinned provider tags (e.g. renamed `particle/fast`) that caused HTTP 404 routing errors.
        if !defaults.bool(forKey: "migratedProvidersV3") {
            defaults.set(true, forKey: "migratedProvidersV3")
            actionCatalog.clearAllProviders()
            actionCatalog.routing = .recommended
        }
        // One-time stability fix: force-clear persisted `fastSettling = true` and slow DeepSeek `effort: low`
        // that caused premature reads mid-animation and slower/flakier replies on iPhone & iPad.
        if !defaults.bool(forKey: "migratedStabilityV4") {
            defaults.set(true, forKey: "migratedStabilityV4")
            fastSettling = false
            defaults.set(false, forKey: "fastSettling")
            actionCatalog.clearSavedEffort(for: "deepseek/deepseek-v4.1-flash-1214")
        }
        // One-time fix: clear `automatic: low` reasoning effort so automatic routing uses fast `effort: none`.
        if !defaults.bool(forKey: "migratedAutomaticEffortV5") {
            defaults.set(true, forKey: "migratedAutomaticEffortV5")
            actionCatalog.clearSavedEffort(for: "automatic")
            actionCatalog.clearSavedEffort(for: "deepseek/deepseek-v4.1-flash-1214")
        }
        NotificationCenter.default.addObserver(forName: .stardiveStopRequested, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.stop() }
        }
        NotificationCenter.default.addObserver(forName: .stardiveCancelRequested, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.loop?.cancelPendingConfirmation() }
        }
    }

    // MARK: - Lifecycle

    func settingsDidChange() {
        if canConfigure { problem = "" }
    }

    /// `listening: false` starts a session without speech recognition.
    /// When `requireMic` is false (interactive text chat), microphone permission and capture are skipped.
    func start(listening: Bool = true, requireMic: Bool = true, clearHistory: Bool = true) async {
        guard canConfigure else { return }
        isStarting = true
        defer {
            startup = nil
            isStarting = false
        }
        problem = ""
        if clearHistory {
            utterances = []
            agentReplies = []
            messages = []
        }
        isChatOnly = !listening && !requireMic
        lastLatencyText = ""
        lastTask = nil
        log.add(isChatOnly ? "chat session started" : "session started")
        phase = .thinking
        label = "Starting"
        heard = ""
        let startup = Task {
            let startClock = Date()
            let model = try makeModel()
            if listening { try prepareSpeech() }
            if requireMic {
                guard await AVAudioApplication.requestRecordPermission() else { throw Failure.microphoneDenied }
                try Task.checkCancellation()
            }
            async let islandReady: Void = island.start(.init(phase: .thinking, label: "Starting", heard: ""))
            let phone = try await connectRunner()
            await islandReady
            try Task.checkCancellation()
            log.add("startup: runner \(Int(Date().timeIntervalSince(startClock) * 1000)) ms")
            self.phone = phone
            var config = AgentLoopConfig()
            if skipActionCountdowns { config.confirmationSeconds = 0 }
            let allowsEarlyStart = listening && actionChoice != .freeOnly && actionChoice != .local && actionChoice != .onDevice
            config.startsWhileSpeaking = predictiveMode && allowsEarlyStart
            if fastSettling { config.settling = FastSettling(delay: 0.45) }
            let loop = AgentLoop(phone: LoggedPhone(phone: phone, log: log), model: model, config: config)
            self.loop = loop
            modelName = model.name
            if listening {
                let micClock = Date()
                try await startListening(loop: loop)
                micActive = true
                log.add("startup: mic+speech \(Int(Date().timeIntervalSince(micClock) * 1000)) ms (onDevice=\(appleSpeech?.onDevice ?? false))")
            } else if requireMic {
                try mic.start()
                micActive = true
                log.add("test session: speech is not recognised")
            } else {
                micActive = false
                speechName = "chat"
                log.add("chat session ready (no microphone)")
            }
            follow(loop)
        }
        self.startup = startup
        do {
            try await startup.value
            if startup.isCancelled { throw CancellationError() }
        } catch {
            if !startup.isCancelled { problem = describe(error) }
            await teardown()
            await island.end()
            isChatOnly = false
            label = "Idle"
            return
        }

        isRunning = true
        touchActivity()
        startInactivityWatchdog()
        if !listening && !requireMic {
            show(.listening, "Chat prêt", heard: "")
        }
        if micActive {
            monitorInput(listening: listening)
            meter = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isRunning else { return }
                    let stats = self.mic.stats
                    self.inputMonitor?.check(buffers: stats.buffers)
                    if self.inputMonitor?.paused == false, self.level != stats.level {
                        self.level = stats.level
                    }
                }
            }
        }
        startedAt = .now
        if !island.lastError.isEmpty { problem = island.lastError }
    }

    func stop() async {
        if let startup {
            startup.cancel()
            await recognizer?.stop()
            return
        }
        guard isRunning else { return }
        isStopping = true
        defer { isStopping = false }
        isRunning = false
        isChatOnly = false
        await teardown()
        level = 0
        label = "Idle"
        await island.end()
    }

    private func teardown() async {
        VoiceSpeaker.shared.stop()
        idleTimer?.invalidate()
        idleTimer = nil
        meter?.invalidate()
        meter = nil
        inputMonitor?.stop()
        inputMonitor = nil
        work.forEach { $0.cancel() }
        work = []
        let recognizer = detachInput()
        micActive = false
        speechName = "off"
        let previous = loop
        loop = nil
        phone = nil
        await previous?.stop()
        await recognizer?.stop()
    }

    private func detachInput() -> (any SpeechRecognizing)? {
        speechTask?.cancel()
        speechTask = nil
        mic.stop()
        appleSpeech?.stop()
        appleSpeech = nil
        let previous = recognizer
        recognizer = nil
        return previous
    }

    private func monitorInput(listening: Bool) {
        inputMonitor = AudioInputMonitor(engine: { [weak self] in self?.mic.engine }, pause: { [weak self] in
            guard let self, let loop = self.loop else { return }
            // Never join the start of a command from the old route to speech after the gap.
            let previous = self.detachInput()
            self.level = 0
            self.show(.thinking, "Mic paused", heard: "Waiting for microphone input.")
            Task {
                await loop.stop()
                await previous?.stop()
            }
        }, resume: { [weak self] in
            guard let self, self.isRunning, let loop = self.loop else { throw CancellationError() }
            if listening {
                try self.prepareSpeech()
                try await self.startListening(loop: loop)
            } else {
                try self.mic.start()
            }
            self.show(.listening, "Listening", heard: "")
        }, fail: { [weak self] message in
            guard let self, let loop = self.loop else { return }
            self.problem = message
            Task { [weak self] in
                guard self?.loop === loop else { return }
                await self?.stop()
            }
        })
    }

    // MARK: - Parts

    /// Only Automatic may send a request to a different model after a failure.
    private func makeModel() throws -> any ActionModel {
        let log = log
        func logged(_ model: ChatCompletionsActionModel) -> LoggedActionModel {
            LoggedActionModel(model: model, log: log)
        }
        let primary: (any ActionModel)?
        let secondary: (any ActionModel)?
        if actionChoice == .local {
            return RetryingActionModel(logged(actionCatalog.localActionModel()))
        }
        if actionChoice == .onDevice {
            let manager = OnDeviceModelManager.shared
            guard manager.isDownloaded else {
                throw Failure.missingKey("Télécharge SmolVLM 500M dans Actions → On-Device")
            }
            return OnDeviceActionModel(modelPath: manager.modelPath.path, mmprojPath: manager.mmprojPath.path)
        }
        if let openRouter = SecretStore.get(.openrouter) {
            let models = actionCatalog.actionModels(for: actionChoice, apiKey: openRouter)
            primary = RetryingActionModel(logged(models.primary))
            secondary = models.fallback.map(logged)
        } else {
            guard actionChoice == .automatic else { throw Failure.missingKey("OpenRouter") }
            primary = SecretStore.get(.cerebras).map { RetryingActionModel(logged(.inkling(apiKey: $0))) }
            secondary = SecretStore.get(.gmi).map { logged(.terra(apiKey: $0)) }
        }
        switch (primary, secondary) {
        case let (primary?, secondary?): return FallbackActionModel(primary: primary, secondary: secondary)
        case let (model?, nil), let (nil, model?): return model
        case (nil, nil): throw Failure.noModelKey
        }
    }

    /// Uses the stored pairing with the on-phone runner, or asks the user to approve a new one.
    private func connectRunner() async throws -> RunnerClient {
        if let stored = SecretStore.get(.runner),
           let credentials = try? JSONDecoder().decode(RunnerCredentials.self, from: Data(stored.utf8)) {
            let client = RunnerClient(credentials: credentials)
            do {
                _ = try await client.call("device_info", timeout: 6)
                return client
            } catch RunnerError.unauthorized {
                // The runner no longer knows this key; pair again below.
                SecretStore.remove(.runner)
            } catch RunnerError.timeout {
                _ = try? await client.call("reset", timeout: 5)
                do {
                    _ = try await client.call("device_info", timeout: 6)
                    return client
                } catch {
                    throw RunnerError.invalidResponse("iCTRL ne répond pas (timeout). Relance iCTRLUITests-Runner sur cet appareil.")
                }
            } catch let RunnerError.rpc(_, message) where message.contains("UI automation is unresponsive") {
                _ = try? await client.call("reset", timeout: 5)
                do {
                    _ = try await client.call("device_info", timeout: 6)
                    return client
                } catch {
                    throw RunnerError.invalidResponse("iCTRL est bloqué (UI unresponsive). Relance iCTRLUITests-Runner sur cet appareil.")
                }
            } catch let RunnerError.rpc(_, message) where message.contains("Not authorized for performing UI testing actions") {
                throw RunnerError.invalidResponse("iCTRL a perdu l'autorisation XCUITest sur cet appareil : relance iCTRLUITests-Runner.")
            }
        }
        show(.confirming, "Pairing", heard: "Allow the pairing request notification from the runner.")
        let client = RunnerClient(credentials: nil)
        let credentials = try await client.pair(clientName: "PsykoStarsky")
        SecretStore.set(String(decoding: try JSONEncoder().encode(credentials), as: UTF8.self), for: .runner)
        show(.thinking, "Starting", heard: "")
        return client
    }

    private func prepareSpeech() throws {
        switch voiceChoice {
        case .automatic, .soniox:
            if let key = SecretStore.get(.soniox) {
                recognizer = SonioxSpeechRecognizer(apiKey: key)
                speechName = "soniox"
            } else if voiceChoice == .soniox {
                throw Failure.missingKey("Soniox")
            } else {
                speechName = "apple"
            }
        case .apple:
            speechName = "apple"
        case .openRouter(let model):
            guard let key = SecretStore.get(.openrouter) else { throw Failure.missingKey("OpenRouter") }
            recognizer = OpenRouterSpeechRecognizer(apiKey: key, model: model)
            speechName = model.rawValue
        }
    }

    private func startListening(loop: AgentLoop) async throws {
        guard let recognizer else {
            try await SpeechPipeline.requestPermissions()
            try Task.checkCancellation()
            let appleSpeech = SpeechPipeline(languageCode: speechLanguage)
            self.appleSpeech = appleSpeech
            appleSpeech.onPartial = { [weak self, weak appleSpeech] text in
                Task { @MainActor in
                    guard let appleSpeech, self?.appleSpeech === appleSpeech else { return }
                    await self?.receive(.partial(text), from: loop)
                }
            }
            appleSpeech.onUtterance = { [weak self, weak appleSpeech] text in
                Task { @MainActor in
                    guard let appleSpeech, self?.appleSpeech === appleSpeech else { return }
                    await self?.receive(.utterance(text), from: loop)
                }
            }
            appleSpeech.onError = { [weak self, weak appleSpeech] message in
                Task { @MainActor in
                    guard let appleSpeech, self?.appleSpeech === appleSpeech else { return }
                    self?.log.add("speech warn: \(message)")
                    self?.problem = message
                }
            }
            try appleSpeech.start()
            try mic.start(.native { buffer in
                guard !VoiceSpeaker.shared.isEchoGated else { return }
                appleSpeech.append(buffer)
            })
            return
        }
        try await recognizer.start(sampleRate: MicCapture.outputSampleRate)
        try Task.checkCancellation()
        speechTask = Task { [weak self] in
            for await event in recognizer.events {
                guard !Task.isCancelled else { break }
                await self?.receive(event, from: loop)
            }
        }
        try mic.start(.pcm16 { audio in
            guard !VoiceSpeaker.shared.isEchoGated else { return }
            recognizer.append(pcm16: audio)
        })
    }

    private func follow(_ loop: AgentLoop) {
        work.append(Task { [weak self] in
            for await status in loop.statuses {
                guard !Task.isCancelled else { break }
                self?.apply(status)
            }
        })
        work.append(Task { [weak self] in
            for await metrics in loop.metrics {
                guard !Task.isCancelled else { break }
                self?.lastTask = metrics
                let firstMs = metrics.modelTimings.first.map { Int($0.firstActionMs.rounded()) }
                let firstPart = firstMs.map { " • 1re action \($0) ms" } ?? ""
                self?.lastLatencyText = String(format: "%.2f s total%@", metrics.totalTime, firstPart)
                let early = metrics.startedEarlyBy > 0
                    ? String(format: ", started %.2f s before the sentence ended (%d early calls)", metrics.startedEarlyBy, metrics.earlyModelCalls)
                    : ""
                self?.log.add("task \(metrics.outcome): \(metrics.actions) actions, \(metrics.modelCalls) model calls, \(String(format: "%.2f", metrics.totalTime)) s after the sentence\(early)")
            }
        })
    }

    // MARK: - Events

    private func touchActivity() {
        lastActivityAt = .now
    }

    private func startInactivityWatchdog() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning, !self.isStarting, !self.isStopping else { return }
                guard self.phase != .acting, !VoiceSpeaker.shared.isSpeaking else {
                    self.touchActivity()
                    return
                }
                if Date().timeIntervalSince(self.lastActivityAt) >= Self.inactivityTimeout {
                    self.log.add("auto-stop: 5 min d'inactivité")
                    await self.stop()
                    self.problem = "Coupé automatiquement après 5 min d'inactivité."
                }
            }
        }
    }

    private func receive(_ event: SpeechEvent, from loop: AgentLoop) async {
        guard self.loop === loop else { return }
        switch event {
        case .partial(let text):
            guard !VoiceSpeaker.shared.isEchoGated else { return }
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { touchActivity() }
            if phase == .listening { show(.listening, "Listening", heard: text) }
            await loop.handle(partial: text)
        case .utterance(let text):
            guard !VoiceSpeaker.shared.isEchoGated else { return }
            touchActivity()
            if let cmd = ObsidianCommand.parse(text) {
                appendUserMessage(text)
                log.add("obsidian: \(text)")
                let reply = await ObsidianClient.run(cmd)
                appendAgentReply(reply)
                if speakResponses { VoiceSpeaker.shared.speak(reply.components(separatedBy: "\n").first ?? reply, backend: ttsBackend, voice: ttsVoice, languageCode: speechLanguage) }
                return
            }
            appendUserMessage(text)
            log.add("heard: \(text)")
            await loop.handle(utterance: text)
        case .failed(let reason):
            log.add("speech failed: \(reason)")
            problem = reason
            await stop()
        }
    }

    /// Sends a typed chat message to the agent. If no session is running yet, starts a chat-only
    /// session (no microphone required) using the currently selected action model.
    func sendChat(_ rawText: String) async {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isStopping else { return }
        problem = ""
        touchActivity()
        if let cmd = ObsidianCommand.parse(text) {
            appendUserMessage(text)
            log.add("obsidian: \(text)")
            let reply = await ObsidianClient.run(cmd)
            appendAgentReply(reply)
            if speakResponses { VoiceSpeaker.shared.speak(reply.components(separatedBy: "\n").first ?? reply, backend: ttsBackend, voice: ttsVoice, languageCode: speechLanguage) }
            return
        }
        if !isRunning {
            guard !isStarting else { return }
            await start(listening: false, requireMic: false, clearHistory: false)
        }
        guard let loop else { return }
        appendUserMessage(text)
        log.add("chat: \(text)")
        await loop.handle(utterance: text)
    }

    func clearChat() {
        utterances = []
        agentReplies = []
        messages = []
        heard = ""
        problem = ""
        lastLatencyText = ""
    }

    /// Sends text through the loop as if it had been spoken. For tests.
    func inject(utterance text: String) async {
        guard let loop, !text.isEmpty else { return }
        appendUserMessage(text)
        log.add("injected: \(text)")
        await loop.handle(utterance: text)
    }

    /// Sends an unfinished transcript through the loop as if the user were still speaking. For tests.
    func inject(partial text: String) async {
        guard let loop, !text.isEmpty else { return }
        if phase == .listening { show(.listening, "Listening", heard: text) }
        await loop.handle(partial: text)
    }

    /// What the session sees on the phone right now: the numbered element list the model would
    /// get, and how long the read took. For tests.
    func look() async -> [String: Any] {
        guard let phone else { return ["error": "no session is running"] }
        return await Self.inspect(with: phone)
    }

    func inspectScreen() async -> [String: Any] {
        do {
            let client = if let phone { phone } else { try await connectRunner() }
            return await Self.inspect(with: client)
        } catch {
            return ["error": describe(error)]
        }
    }

    private static func inspect(with client: RunnerClient) async -> [String: Any] {
        let began = Date()
        do {
            let seen = try await client.observe(includeImage: true)
            let orient = seen.width > seen.height ? "Paysage" : "Portrait"
            return [
                "took_ms": Int(Date().timeIntervalSince(began) * 1000),
                "app": seen.appBundleID,
                "size": [seen.width, seen.height],
                "orientation": orient,
                "image_bytes": seen.jpeg?.count ?? 0,
                "elements": seen.elements.map { "\($0.index) \($0.kind) \"\($0.label)\" at \(Int($0.centerX)),\(Int($0.centerY))" },
            ]
        } catch {
            return ["error": String(describing: error)]
        }
    }

    func cancelConfirmation() async {
        await loop?.cancelPendingConfirmation()
    }

    private func apply(_ status: AgentStatus) {
        guard inputMonitor?.paused != true else { return }
        let phase = Phase(rawValue: status.phase.rawValue) ?? .listening
        let detail = status.detail.isEmpty ? (utterances.last ?? "") : status.detail
        if status.label == "Answering", !status.detail.isEmpty {
            touchActivity()
            appendAgentReply(status.detail)
            if speakResponses { VoiceSpeaker.shared.speak(status.detail, backend: ttsBackend, voice: ttsVoice, languageCode: speechLanguage) }
        } else if status.phase == .done, !status.detail.isEmpty {
            touchActivity()
            appendAgentReply(status.detail)
            if speakResponses { VoiceSpeaker.shared.speak(status.detail, backend: ttsBackend, voice: ttsVoice, languageCode: speechLanguage) }
        } else if status.phase == .confirming, (status.countdown ?? 0) >= 3, !status.detail.isEmpty {
            touchActivity()
            if speakResponses { VoiceSpeaker.shared.speak("Attention : \(status.detail)", backend: ttsBackend, voice: ttsVoice, languageCode: speechLanguage) }
        } else if status.phase == .acting {
            touchActivity()
        } else if status.phase == .error, !status.detail.isEmpty {
            appendAgentReply("⚠️ \(status.detail)")
            if speakResponses { VoiceSpeaker.shared.speak(status.detail, backend: ttsBackend, voice: ttsVoice, languageCode: speechLanguage) }
        }
        show(phase, status.label, heard: detail, countdown: status.countdown.map { Int($0.rounded(.up)) })
    }

    private func appendUserMessage(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        utterances.append(cleaned)
        messages.append(ChatMessage(role: .user, text: cleaned))
    }

    private func appendAgentReply(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, agentReplies.last != cleaned else { return }
        agentReplies.append(cleaned)
        messages.append(ChatMessage(role: .agent, text: cleaned))
    }

    private func show(_ phase: Phase, _ label: String, heard: String, countdown: Int? = nil) {
        self.phase = phase
        self.label = label
        self.heard = heard
        island.set(.init(phase: phase, label: label, heard: heard, countdown: countdown))
    }

    private func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }

    // MARK: - Status

    var recentTaps: [String] { log.recentTaps }
    var recentLogs: [String] { log.recent }

    func clearTaps() { log.clearTaps() }

    /// A snapshot for the debug server and for tests.
    func status() -> [String: Any] {
        let audio = mic.stats
        var result: [String: Any] = [
            "running": isRunning,
            "phase": phase.rawValue,
            "label": label,
            "heard": heard,
            "utterances": utterances,
            "problem": problem,
            "audio_buffers": audio.buffers,
            "audio_level": audio.level,
            "model": modelName,
            "speech": speechName,
            "island_showing": island.isShowing,
            "island_updates": island.updatesSent,
            "island_error": island.lastError,
            "uptime_s": startedAt.map { Date.now.timeIntervalSince($0) } ?? 0,
            "app_state": AppState.current,
            "secrets": SecretStore.present,
            "log": log.recent,
        ]
        if let task = lastTask {
            result["last_task"] = [
                "instruction": task.instruction,
                "outcome": "\(task.outcome)",
                "first_action_emitted_s": task.firstActionEmittedAfter ?? -1,
                "first_action_performed_s": task.firstActionPerformedAfter ?? -1,
                "model_calls": task.modelCalls,
                "early_model_calls": task.earlyModelCalls,
                "started_early_by_s": task.startedEarlyBy,
                "actions": task.actions,
                "total_s": task.totalTime,
                "model_first_action_ms": task.modelTimings.map(\.firstActionMs),
                "model_first_token_ms": task.modelTimings.map(\.firstTokenMs),
            ] as [String: Any]
        }
        return result
    }
}
