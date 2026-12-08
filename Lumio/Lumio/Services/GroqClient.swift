import Foundation

/// Schlanker Client für die Groq-API (OpenAI-kompatibler Endpunkt /chat/completions).
/// Doku: https://console.groq.com/docs/api-reference
struct GroqClient {
    struct Message: Encodable {
        let role: String
        let content: Content

        enum Content: Encodable {
            case text(String)
            case parts([Part])
            func encode(to encoder: Encoder) throws {
                var c = encoder.singleValueContainer()
                switch self {
                case .text(let s): try c.encode(s)
                case .parts(let p): try c.encode(p)
                }
            }
        }
        struct Part: Encodable {
            let type: String
            let text: String?
            let image_url: ImageURL?
            struct ImageURL: Encodable { let url: String }
        }

        static func system(_ s: String) -> Message { Message(role: "system", content: .text(s)) }
        static func user(_ s: String) -> Message { Message(role: "user", content: .text(s)) }
        static func assistant(_ s: String) -> Message { Message(role: "assistant", content: .text(s)) }
        static func userWithImage(_ s: String, jpegBase64: String) -> Message {
            Message(role: "user", content: .parts([
                Part(type: "text", text: s, image_url: nil),
                Part(type: "image_url", text: nil, image_url: .init(url: "data:image/jpeg;base64,\(jpegBase64)"))
            ]))
        }
    }

    enum GroqError: LocalizedError {
        case missingKey
        case http(Int, String)
        case emptyResponse
        case invalidJSON(String)

        var errorDescription: String? {
            switch self {
            case .missingKey: return "Kein Groq-API-Schlüssel hinterlegt. Trage ihn unter Einstellungen ein."
            case .http(let code, let body):
                if code == 401 { return "Der Groq-API-Schlüssel ist ungültig (401)." }
                if code == 429 { return "Groq-Limit erreicht (429). Bitte kurz warten und erneut versuchen." }
                if code == 404 || body.contains("model_not_found") || body.contains("decommissioned") {
                    return "Das gewählte Groq-Modell ist nicht verfügbar. Wähle in den Einstellungen ein anderes Modell."
                }
                return "Groq-Fehler \(code): \(body.prefix(300))"
            case .emptyResponse: return "Die KI hat keine Antwort geliefert."
            case .invalidJSON(let s): return "Die KI-Antwort war kein gültiges JSON: \(s.prefix(200))"
            }
        }
    }

    var settings: AppSettings = .shared

    private var baseURL: URL {
        URL(string: settings.groqBaseURL.trimmingCharacters(in: .whitespaces)) ?? URL(string: "https://api.groq.com/openai/v1")!
    }

    // MARK: Text

    func complete(_ messages: [Message], model: String? = nil, temperature: Double = 0.4,
                  maxTokens: Int = 4096, json: Bool = false) async throws -> String {
        let key = settings.groqAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw GroqError.missingKey }
        let modelID = (model ?? settings.groqModel).trimmingCharacters(in: .whitespaces)

        do {
            return try await send(messages, model: modelID, key: key, temperature: temperature, maxTokens: maxTokens, json: json)
        } catch GroqError.http(let code, _) where code == 400 {
            // Manche Modelle unterstützen response_format / reasoning-Parameter nicht → schlicht erneut versuchen
            return try await send(messages, model: modelID, key: key, temperature: temperature, maxTokens: maxTokens,
                                  json: false, minimal: true)
        }
    }

    private func send(_ messages: [Message], model: String, key: String, temperature: Double,
                      maxTokens: Int, json: Bool, minimal: Bool = false) async throws -> String {
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var encodedMessages: [Any] = []
        for m in messages {
            let data = try JSONEncoder().encode(m)
            encodedMessages.append(try JSONSerialization.jsonObject(with: data))
        }
        var body: [String: Any] = [
            "model": model,
            "temperature": temperature,
            "max_completion_tokens": maxTokens,
            "messages": encodedMessages
        ]
        if json { body["response_format"] = ["type": "json_object"] }
        if !minimal && model.hasPrefix("openai/gpt-oss") {
            body["reasoning_effort"] = "low"
            body["include_reasoning"] = false
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        // Bei Rate-Limit (429) automatisch warten und bis zu 4× erneut senden – wichtig im kostenlosen Groq-Tarif
        var attempt = 0
        var data = Data()
        var status = 0
        var netAttempt = 0
        while true {
            let d: Data
            let response: URLResponse
            do {
                let result = try await URLSession.shared.data(for: request)
                d = result.0
                response = result.1
            } catch let error as URLError where Self.isTransient(error) && netAttempt < 3 {
                // Kurzer Funkloch / Verbindung unterbrochen → warten und erneut senden
                netAttempt += 1
                try await Task.sleep(nanoseconds: UInt64(Double(netAttempt) * 2.5 * 1_000_000_000))
                continue
            }
            data = d
            let http = response as? HTTPURLResponse
            status = http?.statusCode ?? 0
            if status == 429 && attempt < 4 {
                attempt += 1
                let header = http?.value(forHTTPHeaderField: "retry-after").flatMap { Double($0) }
                let wait = min(max(header ?? Self.retryHint(in: String(data: d, encoding: .utf8) ?? "") ?? Double(attempt * 6), 1), 60)
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }
            break
        }
        guard (200..<300).contains(status) else {
            throw GroqError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = obj["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String,
            !content.isEmpty
        else { throw GroqError.emptyResponse }
        return Self.stripThinking(content)
    }

    /// Fordert eine JSON-Antwort an und dekodiert sie in den gewünschten Typ.
    func completeJSON<T: Decodable>(_ type: T.Type, messages: [Message], model: String? = nil,
                                    temperature: Double = 0.3, maxTokens: Int = 6000) async throws -> T {
        let raw = try await complete(messages, model: model, temperature: temperature, maxTokens: maxTokens, json: true)
        let cleaned = Self.extractJSON(raw)
        do {
            return try JSONDecoder().decode(T.self, from: Data(cleaned.utf8))
        } catch {
            throw GroqError.invalidJSON(cleaned)
        }
    }

    // MARK: Modelle auflisten

    func listModels() async throws -> [String] {
        let key = settings.groqAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw GroqError.missingKey }
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw GroqError.http(status, String(data: data, encoding: .utf8) ?? "") }
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let list = obj?["data"] as? [[String: Any]] ?? []
        return list.compactMap { $0["id"] as? String }
            .filter { !$0.contains("whisper") && !$0.contains("guard") && !$0.contains("orpheus") && !$0.contains("tts") }
            .sorted()
    }

    // MARK: Hilfsfunktionen

    static func isTransient(_ e: URLError) -> Bool {
        [.networkConnectionLost, .timedOut, .notConnectedToInternet, .cannotConnectToHost,
         .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed, .dataNotAllowed,
         .internationalRoamingOff, .callIsActive].contains(e.code)
    }

    /// Liest "Please try again in 7.5s" aus der Fehlermeldung.
    static func retryHint(in body: String) -> Double? {
        guard let r = body.range(of: "try again in ") else { return nil }
        let rest = body[r.upperBound...]
        let number = rest.prefix { "0123456789.".contains($0) }
        guard let value = Double(number) else { return nil }
        let unit = rest.dropFirst(number.count).prefix(2)
        return unit.hasPrefix("ms") ? value / 1000 : (unit.hasPrefix("m") ? value * 60 : value) + 0.5
    }

    static func stripThinking(_ s: String) -> String {
        var text = s
        while let start = text.range(of: "<think>"), let end = text.range(of: "</think>", range: start.upperBound..<text.endIndex) {
            text.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func extractJSON(_ s: String) -> String {
        var text = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        }
        if let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}"), first < last {
            return String(text[first...last])
        }
        return text
    }
}
