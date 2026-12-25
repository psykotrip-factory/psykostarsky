import ActionModels
import Foundation
import SonioxSpeech

extension ActionPreset {
    var title: String {
        switch self {
        case .deepSeek: "DeepSeek V4.1 Flash"
        case .hyFlash: "Tencent HY4.1 Flash"
        case .haiku: "Claude Haiku 5.5"
        case .geminiLite: "Gemini 3.5 Flash-Lite"
        case .terra: "GPT-6.1 Terra"
        case .gemini: "Gemini 3.5 Flash"
        case .opus: "Claude Opus 5.5"
        }
    }
}

extension OpenRouterRouting {
    var title: String {
        switch self {
        case .recommended: "Recommended"
        case .ultrafast: "Ultra Fast"
        case .latency: "Fastest response"
        case .throughput: "Fastest generation"
        case .price: "Cheapest"
        }
    }
}

enum ActionChoice: Equatable, RawRepresentable {
    case automatic
    case freeOnly
    case local
    case onDevice
    case model(String)

    static let freeRouterID = "openrouter/free"
    static let freeFallbackID = "google/gemma-4-26b-a4b-it:free"

    var primaryID: String {
        switch self {
        case .automatic: ActionPreset.deepSeek.rawValue
        case .freeOnly: Self.freeRouterID
        case .local: "local"
        case .onDevice: "onDevice"
        case .model(let id): id
        }
    }

    init?(rawValue: String) {
        switch rawValue {
        case "automatic": self = .automatic
        case "freeOnly", "openrouter/free": self = .freeOnly
        case "local": self = .local
        case "onDevice": self = .onDevice
        case "deepSeek": self = .model(ActionPreset.deepSeek.rawValue)
        case "hyFlash": self = .model(ActionPreset.hyFlash.rawValue)
        case "haiku": self = .model(ActionPreset.haiku.rawValue)
        case "terra": self = .model(ActionPreset.terra.rawValue)
        case "gemini": self = .model(ActionPreset.gemini.rawValue)
        case "opus": self = .model(ActionPreset.opus.rawValue)
        default:
            guard rawValue.contains("/") else { return nil }
            self = .model(rawValue)
        }
    }

    var rawValue: String {
        switch self {
        case .automatic: "automatic"
        case .freeOnly: "freeOnly"
        case .local: "local"
        case .onDevice: "onDevice"
        case .model(let id): id
        }
    }
}

enum VoiceChoice: Hashable, RawRepresentable {
    case automatic, soniox, apple
    case openRouter(OpenRouterSpeechRecognizer.Model)

    init?(rawValue: String) {
        switch rawValue {
        case "automatic": self = .automatic
        case "soniox": self = .soniox
        case "apple": self = .apple
        default:
            guard let model = OpenRouterSpeechRecognizer.Model(rawValue: rawValue) else { return nil }
            self = .openRouter(model)
        }
    }

    var rawValue: String {
        switch self {
        case .automatic: "automatic"
        case .soniox: "soniox"
        case .apple: "apple"
        case .openRouter(let model): model.rawValue
        }
    }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .soniox: "Soniox Realtime"
        case .apple: "Apple Speech"
        case .openRouter(.scribeLive): "Scribe v3 Live"
        case .openRouter(.scribeRealtime): "Scribe v2 Realtime"
        case .openRouter(.whisperTurbo): "Whisper v3 Turbo"
        case .openRouter(.transcribeMini): "GPT-4o Mini Transcribe"
        case .openRouter(.nova): "Nova-3"
        case .openRouter(.scribe): "Scribe v2"
        }
    }
}
