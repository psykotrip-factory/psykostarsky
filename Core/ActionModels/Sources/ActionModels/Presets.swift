import Foundation

public enum OpenRouterRouting: String, CaseIterable, Sendable {
    case recommended, ultrafast, latency, throughput, price
}

public enum ActionPreset: String, CaseIterable, Sendable {
    case deepSeek = "deepseek/deepseek-v4.1-flash-1214"
    case hyFlash = "tencent/hy4.1-flash"
    case haiku = "anthropic/claude-haiku-5.5"
    case geminiLite = "google/gemini-3.5-flash-lite"
    case terra = "openai/gpt-6.1-terra"
    case gemini = "google/gemini-3.5-flash"
    case opus = "anthropic/claude-opus-5.5"
}

extension ChatCompletionsActionModel {
    /// How long inkling-2-small reasons before it answers. Reasoning always stays on: with it
    /// off, the model leaked its thinking into the answer.
    public enum InklingReasoning: String, Sendable {
        /// The endpoint's default effort. The most accurate setting measured.
        case standard
        /// `reasoning_effort` "low": about 300 ms faster, but in testing it often answered with
        /// no action or a mis-aimed point tap.
        case low
        /// `reasoning_effort` "minimal": faster still, and less reliable than `low`.
        case minimal
    }

    /// inkling-2-small on Cerebras, the primary when there is no OpenRouter key. `max_tokens` leaves room for about 1,000
    /// reasoning tokens plus the answer.
    public static func inkling(apiKey: String, reasoning: InklingReasoning = .standard) -> ChatCompletionsActionModel {
        var extraBody: [String: JSONValue] = ["max_tokens": 2000, "stream_options": ["include_usage": true]]
        if reasoning != .standard { extraBody["reasoning_effort"] = .string(reasoning.rawValue) }
        return ChatCompletionsActionModel(Configuration(
            endpoint: URL(string: "https://api.cerebras.ai/v1/chat/completions")!,
            apiKey: apiKey,
            model: "inkling-2-small",
            name: reasoning == .standard ? "inkling-2-small" : "inkling-2-small (\(reasoning.rawValue) reasoning)",
            extraBody: extraBody,
            timeout: 10
        ))
    }

    /// The OpenRouter endpoint every OpenRouter preset posts to.
    private static let openRouter = URL(string: "https://openrouter.ai/api/v1/chat/completions")!

    public static func geminiFlash(apiKey: String) -> ChatCompletionsActionModel {
        openRouterModel(id: ActionPreset.gemini.rawValue, apiKey: apiKey)
    }

    public static func opus(apiKey: String) -> ChatCompletionsActionModel {
        openRouterModel(id: ActionPreset.opus.rawValue, apiKey: apiKey)
    }

    /// DeepSeek V4.1 Flash (the December 14 build) through OpenRouter, the fast primary: about
    /// 0.3 to 0.5 s to its first action, with its default reasoning (some 30 tokens a look).
    ///
    /// Only the providers' fast tiers are used, quickest first; all three were equally accurate.
    /// The ordinary tiers of the same model run at a third of the speed, so a request is never
    /// routed to them: when all three fast tiers are down the request fails and the caller's
    /// fallback model answers.
    public static func deepSeekFlash(apiKey: String) -> ChatCompletionsActionModel {
        openRouterModel(id: ActionPreset.deepSeek.rawValue, apiKey: apiKey)
    }

    /// openai/gpt-6.1-terra on OpenAI's priority tier through OpenRouter: accurate, about 1.1 s
    /// to its first action. Falls back to OpenAI's ordinary tier when the priority one is down.
    public static func terraFast(apiKey: String) -> ChatCompletionsActionModel {
        openRouterModel(id: ActionPreset.terra.rawValue, apiKey: apiKey)
    }

    public static func openRouterModel(
        id: String, apiKey: String, routing: OpenRouterRouting? = nil,
        effort: String? = nil, providerTag: String? = nil
    ) -> ChatCompletionsActionModel {
        var config = Configuration(
            endpoint: openRouter, apiKey: apiKey, model: id,
            extraBody: ["max_tokens": 4096, "usage": ["include": true]]
        )
        switch ActionPreset(rawValue: id) {
        case .deepSeek:
            config.name = "deepseek-v4.1-flash"
            config.timeout = 12.0
            config.extraBody["provider"] = [
                "order": ["modal/fast", "fireworks/ultrafast", "particle-ai/us/fast"],
                "allow_fallbacks": false
            ]
        case .hyFlash:
            config.name = "hy4.1-flash"
            config.timeout = 12.0
            config.extraBody["reasoning"] = ["effort": "none"]
            config.extraBody["provider"] = [
                "sort": "latency",
                "allow_fallbacks": true
            ]
        case .haiku:
            config.name = "claude-haiku-5.5"
            config.timeout = 12
            config.extraBody["provider"] = [
                "sort": "latency",
                "allow_fallbacks": true
            ]
        case .geminiLite:
            config.name = "gemini-3.5-flash-lite"
            config.timeout = 12
            config.extraBody["provider"] = [
                "order": ["google-vertex/global/priority", "google-ai-studio/priority", "google-vertex/global"],
                "allow_fallbacks": true
            ]
        case .terra:
            config.name = "gpt-6.1-terra"
            config.timeout = 15
            config.extraBody["provider"] = ["order": ["openai/fast", "openai"], "allow_fallbacks": false]
        case .gemini:
            config.name = "gemini-3.5-flash"
            config.timeout = 15
            config.coordinates = .normalized1000
            config.extraBody["provider"] = [
                "order": ["google-vertex/global/priority", "google-ai-studio/priority", "google-vertex/global"],
                "allow_fallbacks": true
            ]
        case .opus:
            config.name = "claude-opus-5.5"
        case nil:
            if id == "openrouter/free" {
                config.name = "free-router"
                config.timeout = 15
            } else if id.hasSuffix(":free") {
                config.timeout = 12
            }
            if id.hasPrefix("google/gemini-") { config.coordinates = .normalized1000 }
        }
        // OpenRouter's explicit order supersedes sorting, so never send both.
        if let providerTag {
            // Keep fallbacks enabled so a renamed or temporarily down pinned tag never hard-fails with HTTP 404.
            config.extraBody["provider"] = ["order": [.string(providerTag)], "allow_fallbacks": true]
        } else if let routing, routing != .recommended || config.extraBody["provider"] == nil {
            if routing == .ultrafast {
                config.extraBody["service_tier"] = "ultrafast"
            }
            let sort: String
            switch routing {
            case .ultrafast:
                sort = "latency"
            case .recommended, .latency: sort = "latency"
            case .throughput, .price: sort = routing.rawValue
            }
            config.extraBody["provider"] = ["sort": .string(sort), "allow_fallbacks": true]
        }
        if let effort {
            config.extraBody["reasoning"] = ["effort": .string(effort)]
        }
        return ChatCompletionsActionModel(config)
    }

    /// OpenAI-compatible local server (Ollama, LM Studio, llama.cpp server, etc.).
    /// No cloud key is required; pass "local" when the server skips authentication.
    public static func localOpenAI(
        endpoint: URL,
        model: String,
        apiKey: String = "local",
        coordinates: ModelCoordinates = .points,
        timeout: TimeInterval = 45,
        disableThinking: Bool = true
    ) -> ChatCompletionsActionModel {
        var extraBody: [String: JSONValue] = ["max_tokens": 1024]
        if disableThinking {
            extraBody["reasoning_effort"] = "none"
        }
        return ChatCompletionsActionModel(Configuration(
            endpoint: endpoint,
            apiKey: apiKey.isEmpty ? "local" : apiKey,
            model: model,
            name: "local:\(model)",
            extraBody: extraBody,
            timeout: timeout,
            coordinates: coordinates
        ))
    }

    /// openai/gpt-6.1-terra on GMI Cloud: accurate, but takes about 3 to 5 seconds. Used only
    /// when there is no OpenRouter key.
    public static func terra(apiKey: String) -> ChatCompletionsActionModel {
        ChatCompletionsActionModel(Configuration(
            endpoint: URL(string: "https://api.gmi-serving.com/v1/chat/completions")!,
            apiKey: apiKey,
            model: "openai/gpt-6.1-terra",
            name: "gpt-6.1-terra",
            extraBody: ["stream_options": ["include_usage": true]]
        ))
    }

    /// google/gemini-3.5-flash-lite on GMI Cloud. It writes tap points as 0-1000 of the screen
    /// whatever the prompt says, so it is shown and read positions that way.
    public static func flashLite(apiKey: String) -> ChatCompletionsActionModel {
        ChatCompletionsActionModel(Configuration(
            endpoint: URL(string: "https://api.gmi-serving.com/v1/chat/completions")!,
            apiKey: apiKey,
            model: "google/gemini-3.5-flash-lite",
            name: "gemini-3.5-flash-lite",
            extraBody: ["stream_options": ["include_usage": true]],
            coordinates: .normalized1000
        ))
    }
}
