import Foundation

/// Natural FR/EN commands routed straight to the user's Obsidian vault bridge on their Mac
/// (zero cloud tokens, works over LAN or Tailscale).
enum ObsidianCommand: Equatable {
    case status
    case search(String)
    case read(String)
    case note(String)

    static func parse(_ raw: String) -> ObsidianCommand? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        if lower == "obsidian status" || lower == "obsidian statut" || lower == "statut obsidian" {
            return .status
        }
        let searchPrefixes = [
            "obsidian cherche ", "obsidian recherche ", "obsidian search ",
            "cherche dans obsidian ", "recherche dans obsidian ", "trouve dans obsidian ",
        ]
        for p in searchPrefixes where lower.hasPrefix(p) {
            let q = String(trimmed.dropFirst(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return q.isEmpty ? nil : .search(q)
        }
        let readPrefixes = [
            "obsidian lis ", "obsidian lire ", "obsidian read ", "lis dans obsidian ",
        ]
        for p in readPrefixes where lower.hasPrefix(p) {
            let path = String(trimmed.dropFirst(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return path.isEmpty ? nil : .read(path)
        }
        let notePrefixes = [
            "obsidian note ", "obsidian ajoute ", "note dans obsidian ", "ajoute dans obsidian ",
            "ajoute à obsidian ", "ajoute a obsidian ", "sauvegarde dans obsidian ", "écris dans obsidian ",
            "ecris dans obsidian ",
        ]
        for p in notePrefixes where lower.hasPrefix(p) {
            let body = String(trimmed.dropFirst(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return body.isEmpty ? nil : .note(body)
        }
        return nil
    }
}

/// Client for the token-authenticated Obsidian Vault HTTP bridge running on the user's Mac.
enum ObsidianClient {
    static let defaultURL = "http://YOUR_MAC_IP:11440"
    private static let urlKey = "obsidianBridgeURL"

    static var baseURLString: String {
        get {
            let saved = UserDefaults.standard.string(forKey: urlKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return saved.isEmpty ? defaultURL : saved
        }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: urlKey)
        }
    }

    static var token: String? { SecretStore.get(.obsidian) }
    static var isConfigured: Bool {
        guard let t = token, !t.isEmpty else { return false }
        return endpointURL(path: "/obsidian/health") != nil
    }

    static func run(_ command: ObsidianCommand) async -> String {
        switch command {
        case .status:
            do {
                let info = try await health()
                return "Obsidian connecté · \(info.vault) (\(info.notes) notes)"
            } catch {
                return "⚠️ Obsidian : \(error.localizedDescription)"
            }
        case .search(let query):
            do {
                let hits = try await search(query: query, limit: 5)
                if hits.isEmpty { return "Aucune note Obsidian trouvée pour « \(query) »." }
                let lines = hits.map { "• \($0.path)\n  \($0.snippet)" }.joined(separator: "\n")
                return "Notes Obsidian pour « \(query) » :\n\(lines)"
            } catch {
                return "⚠️ Obsidian : \(error.localizedDescription)"
            }
        case .read(let path):
            do {
                let note = try await read(path: path)
                let preview = String(note.content.prefix(1200))
                let suffix = note.content.count > 1200 || note.truncated ? "\n…(suite tronquée)" : ""
                return "📄 \(note.path)\n\n\(preview)\(suffix)"
            } catch {
                return "⚠️ Obsidian : \(error.localizedDescription)"
            }
        case .note(let text):
            do {
                let savedPath = try await appendDailyNote(text)
                return "Noté dans Obsidian (\(savedPath)) !"
            } catch {
                return "⚠️ Obsidian : \(error.localizedDescription)"
            }
        }
    }

    static func health() async throws -> (vault: String, notes: Int) {
        let json = try await request(path: "/obsidian/health")
        guard json["ok"] as? Bool == true else { throw ObsidianError.message("réponse invalide") }
        return (json["vault"] as? String ?? "Vault", json["notes"] as? Int ?? 0)
    }

    static func search(query: String, limit: Int = 5) async throws -> [(path: String, snippet: String)] {
        let json = try await request(path: "/obsidian/search", queryItems: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
        let rows = (json["results"] as? [[String: Any]]) ?? []
        return rows.compactMap { row in
            guard let path = row["path"] as? String else { return nil }
            return (path, row["snippet"] as? String ?? "")
        }
    }

    static func read(path: String) async throws -> (path: String, content: String, truncated: Bool) {
        let json = try await request(path: "/obsidian/read", queryItems: [
            URLQueryItem(name: "path", value: path),
        ])
        return (
            json["path"] as? String ?? path,
            json["content"] as? String ?? "",
            json["truncated"] as? Bool ?? false
        )
    }

    static func appendDailyNote(_ text: String, notePath: String? = nil) async throws -> String {
        var payload: [String: String] = ["text": text]
        if let notePath, !notePath.isEmpty { payload["path"] = notePath }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let json = try await request(path: "/obsidian/append", method: "POST", body: body)
        return json["path"] as? String ?? "memory/daily.md"
    }

    /// Builds an endpoint URL without ever concatenating raw user input into the query string.
    /// URLComponents escapes ampersands, equals signs, plus signs and hashes inside query values.
    static func endpointURL(path: String, queryItems: [URLQueryItem] = []) -> URL? {
        let base = baseURLString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: base),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty, !host.uppercased().contains("YOUR_"),
              path.hasPrefix("/") else { return nil }
        components.path += path
        if !queryItems.isEmpty { components.queryItems = queryItems }
        return components.url
    }

    private static func request(path: String, queryItems: [URLQueryItem] = [], method: String = "GET", body: Data? = nil) async throws -> [String: Any] {
        guard let token = token, !token.isEmpty else {
            throw ObsidianError.message("ajoute le token Obsidian dans Settings → Obsidian Vault (Mac).")
        }
        guard let url = endpointURL(path: path, queryItems: queryItems) else {
            throw ObsidianError.message("URL invalide : \(baseURLString)")
        }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200...299).contains(status) else {
            throw ObsidianError.message(obj["error"] as? String ?? "HTTP \(status)")
        }
        return obj
    }

    private enum ObsidianError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self { case .message(let m): m }
        }
    }
}
