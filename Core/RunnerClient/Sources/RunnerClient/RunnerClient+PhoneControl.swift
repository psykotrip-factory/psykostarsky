import Foundation
import StardiveProtocol

extension RunnerClient: PhoneControl {
    /// Reads the screen strictly sequentially (screenshot first, then the visible element tree)
    /// so two UI calls never pile onto iCTRL's serial queue and trip its watchdog. Automatically
    /// resets the runner once if its UI circuit breaker tripped, and falls back to a screenshot-only
    /// observation if the accessibility snapshot fails (e.g. `kAXErrorServerNotFound`) after capture.
    public func observe(includeImage: Bool) async throws -> Observation {
        let sentAt = Date()
        let image = includeImage ? try await screenshot() : nil
        let pageParams: [String: JSONValue] = [
            "visible_only": true,
            "include_scroll": false,
            "probe_keyboard": false,
        ]
        var tree: [String: JSONValue]
        do {
            tree = try await callPageSource(pageParams, allowEmptyFallback: true)
        } catch {
            if error is CancellationError { throw error }
            guard Self.isRecoverableTreeFailure(error) else { throw error }
            // Keep both vision looks and ElementListSettling (includeImage: false) alive while an app finishes launching.
            if let image {
                let screen = try await fallbackScreen(image: image)
                return Observation(
                    jpeg: image.jpeg, width: screen.width, height: screen.height,
                    elements: [], appBundleID: lastAppBundleID, keyboardVisible: false, capturedAt: sentAt)
            }
            let fallback = reportedScreen ?? Frame(x: 0, y: 0, width: 430, height: 932)
            let screen = (try? await screen(root: nil)) ?? fallback
            return Observation(
                jpeg: nil, width: screen.width, height: screen.height,
                elements: [], appBundleID: lastAppBundleID, keyboardVisible: false, capturedAt: sentAt)
        }
        // After a long feed, iCTRL can suppress the whole tree for a minute, even
        // after navigating away. A cap above 200 opts out; bound depth instead.
        if tree["tree_growth"]?.boolValue == true, tree["source"]?.stringValue == "",
           let app = tree["bundle_id"]?.stringValue, !app.isEmpty {
            try Task.checkCancellation()
            let controls = try await callReadOnly(
                "page_source",
                ["visible_only": true, "include_scroll": false, "probe_keyboard": false,
                 "max_children": 201, "max_depth": 18])
            guard controls["bundle_id"]?.stringValue == app else {
                throw RunnerError.invalidResponse("The app changed while reading controls.")
            }
            tree = controls
        }
        guard let source = tree["source"]?.stringValue else {
            throw RunnerError.invalidResponse("page_source returned no tree text")
        }
        let nodes = PageSource.parse(source)
        let root = nodes.first { $0.kind == "Application" }
        let observedAppID = tree["bundle_id"]?.stringValue ?? ""
        if !observedAppID.isEmpty { lastAppBundleID = observedAppID }
        var screen = try await screen(root: root)
        var effectiveImage = image
        var effectiveNodes = nodes
        var effectiveTree = tree
        if let imgWidth = effectiveImage?.width, let imgHeight = effectiveImage?.height,
           imgWidth > 0, imgHeight > 0,
           !Self.dimensionsMatch(imgWidth, imgHeight, screen.width, screen.height) {
            let rootFitsScreen = (root?.frame.x ?? 0) >= -2
                && (root?.frame.y ?? 0) >= -2
                && (root?.frame.maxX ?? screen.width) <= imgWidth + 2
                && (root?.frame.maxY ?? screen.height) <= imgHeight + 2
            let sameOrientation = (imgWidth > imgHeight) == (screen.width > screen.height)
            if sameOrientation || rootFitsScreen {
                // On iPadOS (Notes, Stage Manager, Split View, resized windows), the app's root frame
                // can be smaller than the full screenshot (e.g. 443x834 inside 1194x834) without being rotated.
                // Keep all visible elements in full-screen coordinates instead of dropping them or resetting!
                let fullFrame = Frame(x: 0, y: 0, width: imgWidth, height: imgHeight)
                return Observation(
                    jpeg: effectiveImage?.jpeg, width: imgWidth, height: imgHeight,
                    elements: ElementList.elements(from: effectiveNodes, screen: fullFrame),
                    appBundleID: effectiveTree["bundle_id"]?.stringValue ?? "",
                    keyboardVisible: effectiveTree["keyboard"]?["visible"]?.boolValue ?? effectiveNodes.contains { $0.kind == "Keyboard" },
                    capturedAt: sentAt)
            }
            // Orientation disagrees (90° rotation race): rate-limit reset to once per 30s to avoid spam.
            let shouldReset = await canAutoReset()
            if shouldReset {
                _ = try? await call("reset", timeout: 8)
            }
            if shouldReset, let freshImage = try? await screenshot(),
               let freshW = freshImage.width, let freshH = freshImage.height,
               freshW > 0, freshH > 0 {
                effectiveImage = freshImage
                if let freshTree = try? await callReadOnly("page_source", pageParams),
                   let freshSource = freshTree["source"]?.stringValue {
                    let parsed = PageSource.parse(freshSource)
                    let freshScreen = try await self.screen(root: parsed.first { $0.kind == "Application" })
                    if Self.dimensionsMatch(freshW, freshH, freshScreen.width, freshScreen.height)
                        || (freshW > freshH) == (freshScreen.width > freshScreen.height) {
                        let fullFrame = Frame(x: 0, y: 0, width: freshW, height: freshH)
                        return Observation(
                            jpeg: freshImage.jpeg, width: freshW, height: freshH,
                            elements: ElementList.elements(from: parsed, screen: fullFrame),
                            appBundleID: freshTree["bundle_id"]?.stringValue ?? "",
                            keyboardVisible: freshTree["keyboard"]?["visible"]?.boolValue ?? parsed.contains { $0.kind == "Keyboard" },
                            capturedAt: sentAt)
                    } else {
                        // Still rotated differently: trust the live screenshot geometry without misaligned AX frames.
                        return Observation(
                            jpeg: freshImage.jpeg, width: freshW, height: freshH,
                            elements: [], appBundleID: freshTree["bundle_id"]?.stringValue ?? "",
                            keyboardVisible: freshTree["keyboard"]?["visible"]?.boolValue ?? parsed.contains { $0.kind == "Keyboard" },
                            capturedAt: sentAt)
                    }
                } else {
                    return Observation(
                        jpeg: freshImage.jpeg, width: freshW, height: freshH,
                        elements: [], appBundleID: "", keyboardVisible: false, capturedAt: sentAt)
                }
            } else {
                return Observation(
                    jpeg: effectiveImage?.jpeg, width: imgWidth, height: imgHeight,
                    elements: [], appBundleID: effectiveTree["bundle_id"]?.stringValue ?? "",
                    keyboardVisible: effectiveTree["keyboard"]?["visible"]?.boolValue ?? effectiveNodes.contains { $0.kind == "Keyboard" },
                    capturedAt: sentAt)
            }
        }
        return Observation(
            jpeg: effectiveImage?.jpeg, width: screen.width, height: screen.height,
            elements: ElementList.elements(from: effectiveNodes, screen: screen),
            appBundleID: effectiveTree["bundle_id"]?.stringValue ?? "",
            keyboardVisible: effectiveTree["keyboard"]?["visible"]?.boolValue ?? effectiveNodes.contains { $0.kind == "Keyboard" },
            capturedAt: sentAt)
    }

    private static func dimensionsMatch(_ w1: Double, _ h1: Double, _ w2: Double, _ h2: Double) -> Bool {
        abs(w1 - w2) <= 2 && abs(h1 - h2) <= 2
    }

    private func callPageSource(_ params: [String: JSONValue], allowEmptyFallback: Bool) async throws -> [String: JSONValue] {
        let retryDelaysNs: [UInt64] = [450_000_000, 750_000_000]
        var lastError: Error?
        for attempt in 0...retryDelaysNs.count {
            do {
                return try await callReadOnly("page_source", params, timeout: 8)
            } catch {
                lastError = error
                if error is CancellationError { throw error }
                // NEVER pile another page_source onto a wedged serial UI queue!
                guard allowEmptyFallback, Self.shouldRetryPageSource(error), attempt < retryDelaysNs.count else {
                    throw error
                }
                if Self.isUnhealthyError(error) {
                    _ = try? await call("reset", timeout: 8)
                }
                try? await Task.sleep(nanoseconds: retryDelaysNs[attempt])
                try Task.checkCancellation()
            }
        }
        throw lastError ?? RunnerError.invalidResponse("page_source failed")
    }

    private func callReadOnly(_ method: String, _ params: [String: JSONValue] = [:],
                              timeout: TimeInterval = 30) async throws -> [String: JSONValue] {
        do {
            return try await call(method, params, timeout: timeout)
        } catch {
            guard Self.isUnhealthyError(error) else { throw error }
            // Breaker-rejected calls never executed on the UI queue; reset runs on the non-UI lane.
            _ = try? await call("reset", timeout: 8)
            return try await call(method, params, timeout: timeout)
        }
    }

    private func fallbackScreen(image: (jpeg: Data, width: Double?, height: Double?)) async throws -> Frame {
        if let width = image.width, let height = image.height, width > 0, height > 0 {
            return Frame(x: 0, y: 0, width: width, height: height)
        }
        return try await screen(root: nil)
    }

    private static func isUnhealthyError(_ error: Error) -> Bool {
        guard case let RunnerError.rpc(_, message) = error else { return false }
        return message.contains("UI automation is unresponsive")
    }

    /// True when the runner reported `page_source` is already wedged/holding the serial UI queue.
    private static func isQueueWedgedError(_ error: Error) -> Bool {
        guard case let RunnerError.rpc(_, message) = error else { return false }
        return message.contains("queued behind") || message.contains("exceeded ")
    }

    /// Only retry `page_source` on fast transient launch errors — never pile onto a stuck queue or timeout.
    private static func shouldRetryPageSource(_ error: Error) -> Bool {
        if case RunnerError.timeout = error { return false }
        if isQueueWedgedError(error) { return false }
        return isRecoverableTreeFailure(error)
    }

    private static func isRecoverableTreeFailure(_ error: Error) -> Bool {
        switch error {
        case RunnerError.timeout:
            return true
        case let RunnerError.rpc(_, message):
            return message.contains("Could not snapshot the accessibility tree")
                || message.contains("kAXErrorServerNotFound")
                || message.contains("is not running")
                || message.contains("UI automation is unresponsive")
                || message.contains("exceeded ")
                || message.contains("queued behind")
        default:
            return false
        }
    }

    /// Sends one action and returns as soon as the runner has performed it. Every gesture passes
    /// `settle: false`: the agent loop decides when the screen has settled.
    ///
    /// - `tap(element:)` taps the centre of that element's listed (on-screen) frame in `observation`.
    /// - `enter` sends the focused field's Return, Search or Send key through `type`'s `submit`.
    /// - `swipe` up and down page through content, as the runner advises (`page`, a precise
    ///   screenful with no momentum); up means the finger moves up, so it reveals what is below.
    ///   Left and right swipe across the middle of the screen, over 60% of its width.
    /// - `open(app:)` resolves the name to a bundle id with `resolve_app`, preferring a result
    ///   whose name matches exactly, and launches it; when nothing resolves, the name itself is
    ///   launched as a bundle id. A locked phone opens no app: then this throws `phoneLocked`.
    /// - `wait` sleeps here without calling the runner, for at most a day; NaN or a negative number
    ///   of seconds returns at once.
    ///
    /// - Throws: `RunnerError.unknownElement` for a number `observation` does not list,
    ///   `RunnerError.phoneLocked` for `open` on a locked phone, and `RunnerError.notAPhoneAction`
    ///   for `confirm`, `say` and `done`.
    public func perform(_ action: Action, decidedFrom observation: Observation) async throws {
        switch action {
        case .tap, .tapPoint:
            try await tap([try point(of: action, in: observation)])
        case .doubleTap(let x, let y):
            _ = try await call("double_tap", ["x": .number(x), "y": .number(y)])
        case .longPress(let x, let y, let duration):
            _ = try await call("long_press", ["x": .number(x), "y": .number(y), "duration": .number(duration)])
        case .drag(let fx, let fy, let tx, let ty, let duration):
            _ = try await call("drag", [
                "from_x": .number(fx), "from_y": .number(fy),
                "to_x": .number(tx), "to_y": .number(ty),
                "duration": .number(duration),
            ])
        case .type(let text):
            // The optional append warning needs a full accessibility query that can hang the composer.
            let reply = try await call("type", ["text": .string(text), "check_existing": false, "settle": false])
            if let warning = reply["warning"]?.stringValue, !warning.isEmpty {
                throw RunnerError.rpc(code: -32603, message: warning)
            }
        case .enter:
            _ = try await call("type", ["text": "", "submit": true, "settle": false])
        case .swipe(let direction):
            try await swipe(direction, width: observation.width, height: observation.height)
        case .home:
            _ = try await call("home")
        case .open(let app):
            if app.contains("://") || app.hasPrefix("mailto:") || app.hasPrefix("tel:") || app.hasPrefix("sms:") {
                do {
                    _ = try await call("open_url", ["url": .string(app)])
                } catch let err as RunnerError {
                    guard case .rpc = err, let fallbackBundle = Self.fallbackBundleID(forURL: app) else { throw err }
                    try await launch(fallbackBundle)
                }
            } else {
                // Fast-path known Draw Things aliases so App Store search never opens Pluto TV or Freeform.
                if let direct = Self.knownBundleID(forApp: app), direct == "com.liuliu.draw-things" {
                    try await launch(direct)
                } else {
                    let resolved = try await bundleID(forApp: app) ?? Self.knownBundleID(forApp: app) ?? app
                    try await launch(resolved)
                }
            }
        case .wait(let seconds):
            try await Task.sleep(nanoseconds: Self.nanoseconds(waiting: seconds))
        case .confirm:
            throw RunnerError.notAPhoneAction("confirm")
        case .say:
            throw RunnerError.notAPhoneAction("say")
        case .done:
            throw RunnerError.notAPhoneAction("done")
        }
    }

    /// How long `wait` sleeps for `seconds` a model asked for: nothing for NaN or a negative number,
    /// and at most a day, so any value (`wait inf` included) converts to nanoseconds without trapping.
    static func nanoseconds(waiting seconds: Double) -> UInt64 {
        guard seconds > 0 else { return 0 }
        return UInt64(min(seconds, 86_400) * 1_000_000_000)
    }

    private func screenshot() async throws -> (jpeg: Data, width: Double?, height: Double?) {
        let quality = lastAppBundleID.lowercased().contains("garageband") ? 0.35 : 0.28
        let params: [String: JSONValue] = ["format": "jpeg", "scale": 1, "quality": .number(quality)]
        let shot: [String: JSONValue]
        do {
            shot = try await callReadOnly("screenshot", params, timeout: 14)
        } catch {
            guard Self.isQueueWedgedError(error) else { throw error }
            // Let the in-flight page_source clear instead of failing the turn immediately.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            try Task.checkCancellation()
            shot = try await callReadOnly("screenshot", params, timeout: 14)
        }
        guard let encoded = shot["data"]?.stringValue, let jpeg = Data(base64Encoded: encoded) else {
            throw RunnerError.invalidResponse("screenshot returned no base64 image data")
        }
        if shot["black_frame"]?.boolValue == true {
            throw RunnerError.invalidResponse(
                "iCTRL returned an all-black screenshot: unlock the device or relaunch iCTRLUITests-Runner."
            )
        }
        let width = shot["point_width"]?.doubleValue
        let height = shot["point_height"]?.doubleValue
        let tooSmallDimensions = (width.map { $0 > 0 && $0 <= 16 } == true)
            || (height.map { $0 > 0 && $0 <= 16 } == true)
        if tooSmallDimensions || jpeg.count < 800 {
            throw RunnerError.invalidResponse(
                "iCTRL returned a blind capture (\(jpeg.count) B, \(Int(width ?? 0))×\(Int(height ?? 0))): check if a system prompt or permission alert is covering the runner."
            )
        }
        return (jpeg, width, height)
    }

    /// Sends all the taps in one `tap_points` call, in order.
    ///
    /// - Throws: `RunnerError.unknownElement` for a number `observation` does not list and
    ///   `RunnerError.notAPhoneAction` for anything that is not a tap, before any tap is sent.
    public func perform(taps: [Action], decidedFrom observation: Observation) async throws {
        try await tap(try taps.map { try point(of: $0, in: observation) })
    }

    /// Where a tap lands: the centre of the element's listed (on-screen) frame, or the point given.
    private func point(of action: Action, in observation: Observation) throws -> (x: Double, y: Double) {
        switch action {
        case .tap(let index):
            guard let element = observation.element(index) else {
                throw RunnerError.unknownElement(index, listed: observation.elements.count)
            }
            return (element.centerX, element.centerY)
        case .tapPoint(let x, let y):
            return (x, y)
        default:
            throw RunnerError.notAPhoneAction("\(action) among taps")
        }
    }

    /// Taps the points in order. `tap_points` is Stardive's addition to the runner: bare touches
    /// in one request, with none of the screen reads its `tap` makes around every touch (what is
    /// under the point, system alerts, the app in front), which cost more than the touch. This
    /// client reads the screen itself before and after. A runner without it gets `tap` calls.
    private func tap(_ points: [(x: Double, y: Double)]) async throws {
        guard !points.isEmpty else { return }
        if !lacksTapPoints {
            do {
                _ = try await call("tap_points", ["points": .array(points.map { .array([.number($0.x), .number($0.y)]) })])
                return
            } catch RunnerError.rpc(code: Self.methodNotFound, message: _) {
                lacksTapPoints = true
            }
        }
        for point in points {
            _ = try await call("tap", ["x": .number(point.x), "y": .number(point.y), "settle": false])
        }
    }

    /// JSON-RPC's code for a method the server does not have.
    private static let methodNotFound = -32601

    private func swipe(_ direction: SwipeDirection, width: Double, height: Double) async throws {
        switch direction {
        case .up:
            _ = try await call("page", ["direction": "down", "settle": false])
        case .down:
            _ = try await call("page", ["direction": "up", "settle": false])
        case .left, .right:
            let startX = direction == .left ? width * 0.8 : width * 0.2
            _ = try await call("swipe", ["direction": .string(direction.rawValue), "x": .number(startX),
                                         "y": .number(height / 2), "distance": .number(width * 0.6),
                                         "settle": false])
        }
    }

    /// Opens the app. The runner reports a refused open as a wrong or missing bundle id, which is
    /// also what it says on a locked phone; so after a refusal this asks `is_locked`, and throws
    /// `phoneLocked` when it is. Any other failure, or a failed check, is passed on as it came.
    private func launch(_ bundleID: String) async throws {
        do {
            _ = try await call("launch_app", ["bundle_id": .string(bundleID)])
        } catch let refusal as RunnerError {
            guard case .rpc = refusal else { throw refusal }
            guard (try? await call("is_locked"))?["locked"]?.boolValue == true else { throw refusal }
            throw RunnerError.phoneLocked
        }
    }

    /// Maps URLs/schemes to real iOS bundle IDs when iCTRL's `open_url` fails (-32000).
    static func fallbackBundleID(forURL raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("mailto:") { return "com.apple.mobilemail" }
        if lower.hasPrefix("tel:") { return "com.apple.mobilephone" }
        if lower.hasPrefix("sms:") { return "com.apple.MobileSMS" }
        if lower.hasPrefix("whatsapp://") { return "net.whatsapp.WhatsApp" }
        if lower.hasPrefix("notes://") || lower.hasPrefix("mobilenotes://") { return "com.apple.mobilenotes" }
        if lower.hasPrefix("shortcuts://") { return "com.apple.shortcuts" }
        if lower.hasPrefix("maps://") { return "com.apple.Maps" }
        if lower.hasPrefix("instagram://") { return "com.burbn.instagram" }
        if lower.hasPrefix("youtube://") { return "com.google.ios.youtube" }
        if lower.hasPrefix("garageband://") { return "com.apple.mobilegarageband" }
        if let url = URL(string: raw), let host = url.host?.lowercased() {
            if host.contains("youtube.com") || host.contains("youtu.be") { return "com.google.ios.youtube" }
            if host.contains("instagram.com") { return "com.burbn.instagram" }
            if host.contains("maps.apple.com") { return "com.apple.Maps" }
            if host.contains("twitter.com") || host == "x.com" || host.hasSuffix(".x.com") { return "com.atebits.Tweetie2" }
            if url.scheme?.lowercased() == "http" || url.scheme?.lowercased() == "https" { return "com.apple.mobilesafari" }
        }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return "com.apple.mobilesafari" }
        return nil
    }

    /// Fallback bundle IDs for common FR/EN iOS app names when `resolve_app` misses.
    static func knownBundleID(forApp name: String) -> String? {
        let key = name
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch key {
        case "youtube": return "com.google.ios.youtube"
        case "safari": return "com.apple.mobilesafari"
        case "notes", "apple notes": return "com.apple.mobilenotes"
        case "garageband", "garage band": return "com.apple.mobilegarageband"
        case "whatsapp": return "net.whatsapp.WhatsApp"
        case "instagram", "insta": return "com.burbn.instagram"
        case "settings", "reglages", "parametres": return "com.apple.Preferences"
        case "shortcuts", "raccourcis": return "com.apple.shortcuts"
        case "mail": return "com.apple.mobilemail"
        case "messages": return "com.apple.MobileSMS"
        case "maps", "plans": return "com.apple.Maps"
        case "music", "musique", "apple music": return "com.apple.Music"
        case "photos": return "com.apple.mobileslideshow"
        case "camera", "appareil photo": return "com.apple.camera"
        case "files", "fichiers": return "com.apple.DocumentsApp"
        case "calendar", "calendrier": return "com.apple.mobilecal"
        case "clock", "horloge": return "com.apple.mobiletimer"
        case "weather", "meteo": return "com.apple.weather"
        case "draw things", "drawthings", "draw thing", "drawthing": return "com.liuliu.draw-things"
        case "freeform": return "com.apple.freeform"
        case "x", "twitter": return "com.atebits.Tweetie2"
        default: return nil
        }
    }

    /// The bundle id `resolve_app` finds for an app name, or nil when the lookup finds nothing,
    /// returns unrelated App Store hits, or fails on the phone (e.g. a timed-out lookup).
    private func bundleID(forApp name: String) async throws -> String? {
        let resolved: [String: JSONValue]
        do {
            resolved = try await call("resolve_app", ["text": .string(name)])
        } catch RunnerError.rpc {
            return nil
        }
        let apps = resolved["apps"]?.arrayValue ?? []
        let exact = apps.first { $0["name"]?.stringValue?.caseInsensitiveCompare(name) == .orderedSame }
        let matched = exact ?? apps.first { item in
            guard let candidate = item["name"]?.stringValue else { return false }
            return Self.appNamesMatch(query: name, candidate: candidate)
        }
        guard let bundleID = matched?["bundle_id"]?.stringValue, !bundleID.isEmpty else { return nil }
        return bundleID
    }

    private static func appNamesMatch(query: String, candidate: String) -> Bool {
        func compact(_ text: String) -> String {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
                .filter { $0.isLetter || $0.isNumber }
        }
        let q = compact(query)
        let c = compact(candidate)
        guard q.count >= 2, c.count >= 2 else { return q == c }
        return c.contains(q) || q.contains(c)
    }
}
