import ActionModels
import Combine
import Foundation
import StardiveProtocol

@MainActor
final class OnDeviceModelManager: ObservableObject {
    static let shared = OnDeviceModelManager()

    static let modelFileName = "SmolVLM-500M-Instruct-Q8_0.gguf"
    static let mmprojFileName = "mmproj-SmolVLM-500M-Instruct-Q8_0.gguf"
    static let modelURL = URL(string: "https://huggingface.co/ggml-org/SmolVLM-500M-Instruct-GGUF/resolve/main/SmolVLM-500M-Instruct-Q8_0.gguf")!
    static let mmprojURL = URL(string: "https://huggingface.co/ggml-org/SmolVLM-500M-Instruct-GGUF/resolve/main/mmproj-SmolVLM-500M-Instruct-Q8_0.gguf")!

    @Published private(set) var isDownloading = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var status = ""
    @Published private(set) var downloadedBytes: Int64 = 0
    private var downloadTask: Task<Void, Never>?

    var modelsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("OnDeviceModels", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var modelPath: URL { modelsDirectory.appendingPathComponent(Self.modelFileName) }
    var mmprojPath: URL { modelsDirectory.appendingPathComponent(Self.mmprojFileName) }

    var isDownloaded: Bool {
        let fm = FileManager.default
        let mSize = (try? fm.attributesOfItem(atPath: modelPath.path)[.size] as? Int64) ?? 0
        let pSize = (try? fm.attributesOfItem(atPath: mmprojPath.path)[.size] as? Int64) ?? 0
        return mSize > 100_000_000 && pSize > 50_000_000
    }

    func refreshSize() {
        let fm = FileManager.default
        let mSize = (try? fm.attributesOfItem(atPath: modelPath.path)[.size] as? Int64) ?? 0
        let pSize = (try? fm.attributesOfItem(atPath: mmprojPath.path)[.size] as? Int64) ?? 0
        downloadedBytes = mSize + pSize
    }

    func download() {
        guard !isDownloading else { return }
        isDownloading = true
        progress = 0
        status = "Téléchargement de SmolVLM 500M (1/2)…"
        downloadTask = Task {
            do {
                try await fetchFile(from: Self.modelURL, to: modelPath, weightStart: 0.0, weightSpan: 0.80, label: "SmolVLM 500M (1/2)")
                status = "Téléchargement du projecteur vision (2/2)…"
                try await fetchFile(from: Self.mmprojURL, to: mmprojPath, weightStart: 0.80, weightSpan: 0.20, label: "Vision mmproj (2/2)")
                refreshSize()
                progress = 1.0
                status = "Prêt hors ligne (~546 Mo)"
            } catch is CancellationError {
                status = "Téléchargement annulé"
            } catch {
                status = "Erreur : \(error.localizedDescription)"
            }
            isDownloading = false
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
    }

    func deleteModels() {
        cancelDownload()
        LlamaVisionEngine.shared.unload()
        try? FileManager.default.removeItem(at: modelPath)
        try? FileManager.default.removeItem(at: mmprojPath)
        refreshSize()
        progress = 0
        status = "Modèle supprimé"
    }

    private func fetchFile(from url: URL, to dest: URL, weightStart: Double, weightSpan: Double, label: String) async throws {
        let (asyncBytes, response) = try await URLSession.shared.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let expected = max(response.expectedContentLength, 1)
        let tmp = dest.appendingPathExtension("part")
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tmp)
        defer { try? handle.close() }
        var received: Int64 = 0
        var buffer = Data()
        buffer.reserveCapacity(128 * 1024)
        for try await byte in asyncBytes {
            try Task.checkCancellation()
            buffer.append(byte)
            received += 1
            if buffer.count >= 64 * 1024 {
                handle.write(buffer)
                buffer.removeAll(keepingCapacity: true)
                let frac = min(Double(received) / Double(expected), 1.0)
                progress = weightStart + weightSpan * frac
                status = "\(label) · \(Int(frac * 100))%"
            }
        }
        if !buffer.isEmpty { handle.write(buffer) }
        try handle.close()
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
    }
}

struct OnDeviceActionModel: ActionModel {
    let modelPath: String
    let mmprojPath: String
    var name: String { "on-device:smolvlm-500m" }

    func actions(for request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        let modelPath = modelPath
        let mmprojPath = mmprojPath
        let jpeg = request.observation.jpeg
        let userText = ActionPrompt.userText(for: request, coordinates: .points)
        let prompt = """
        <|im_start|>User:<image>
        You control an iOS device (iPhone or iPad). Reply with action lines ONLY:
        tap <n> | tap_xy <x> <y> | double_tap <x> <y> | long_press <x> <y> | drag <x1> <y1> <x2> <y2> | type "<text>" | enter | swipe <up|down|left|right> | home | open "<app>" | say "<short reply>" | done "<words>"
        Prefer tap <n>. End with done when complete.
        \(userText)<end_of_utterance>
        Assistant:
        """
        return AsyncThrowingStream { continuation in
            let cancelled = ManagedFlag()
            let worker = Task.detached(priority: .userInitiated) {
                let start = ContinuousClock.now
                var parser = ActionLineParser()
                var firstTokenMs: Double?
                var firstActionMs: Double?
                var actionCount = 0
                do {
                    if !LlamaVisionEngine.shared.isLoaded {
                        try LlamaVisionEngine.shared.loadModel(atPath: modelPath, mmprojPath: mmprojPath)
                    }
                    try LlamaVisionEngine.shared.generate(
                        withPrompt: prompt,
                        imageJPEG: jpeg,
                        maxTokens: 128,
                        onToken: { piece in
                            let elapsed = Self.ms(from: start)
                            if firstTokenMs == nil { firstTokenMs = elapsed }
                            for action in parser.feed(piece) {
                                if firstActionMs == nil { firstActionMs = elapsed }
                                actionCount += 1
                                continuation.yield(.action(action))
                            }
                        },
                        shouldCancel: { cancelled.value }
                    )
                    for action in parser.finish() {
                        if firstActionMs == nil { firstActionMs = Self.ms(from: start) }
                        actionCount += 1
                        continuation.yield(.action(action))
                    }
                    if actionCount == 0 {
                        continuation.yield(.action(.say(text: "Aucune action trouvée en mode embarqué.")))
                        continuation.yield(.action(.done(summary: "No action")))
                    }
                    let totalMs = Self.ms(from: start)
                    continuation.yield(.finished(ModelTiming(
                        firstTokenMs: firstTokenMs ?? totalMs,
                        firstActionMs: firstActionMs ?? totalMs,
                        totalMs: totalMs
                    )))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                cancelled.set()
                worker.cancel()
            }
        }
    }

    private static func ms(from start: ContinuousClock.Instant) -> Double {
        let d = ContinuousClock.now - start
        return Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
    }
}

private final class ManagedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool {
        lock.lock(); defer { lock.unlock() }
        return flag
    }
    func set() {
        lock.lock(); defer { lock.unlock() }
        flag = true
    }
}
