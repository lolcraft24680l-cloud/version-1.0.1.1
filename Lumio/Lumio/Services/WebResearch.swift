import Foundation

/// Ergänzende Internetrecherche über kostenlose, schlüsselfreie Quellen:
/// Wikipedia (deutsch) und DuckDuckGo Instant Answers.
struct WebSnippet: Hashable {
    let title: String
    let text: String
    let url: String
    let source: String
}

enum WebResearch {
    private static let userAgent = "LumioLernApp/1.0 (iOS; Bildungs-App)"

    static func search(_ query: String, limit: Int = 3) async -> [WebSnippet] {
        async let wiki = wikipedia(query, limit: limit)
        async let ddg = duckDuckGo(query)
        var results = await wiki
        if let d = await ddg, !results.contains(where: { $0.url == d.url }) { results.append(d) }
        return results
    }

    static func wikipedia(_ query: String, limit: Int) async -> [WebSnippet] {
        var comps = URLComponents(string: "https://de.wikipedia.org/w/api.php")!
        comps.queryItems = [
            .init(name: "action", value: "query"),
            .init(name: "list", value: "search"),
            .init(name: "srsearch", value: query),
            .init(name: "srlimit", value: String(limit)),
            .init(name: "format", value: "json"),
            .init(name: "utf8", value: "1")
        ]
        guard let url = comps.url, let json = await getJSON(url),
              let q = json["query"] as? [String: Any],
              let hits = q["search"] as? [[String: Any]] else { return [] }

        let titles = hits.compactMap { $0["title"] as? String }
        var snippets: [WebSnippet] = []
        for title in titles {
            if let s = await wikipediaExtract(title) { snippets.append(s) }
        }
        return snippets
    }

    private static func wikipediaExtract(_ title: String) async -> WebSnippet? {
        var comps = URLComponents(string: "https://de.wikipedia.org/w/api.php")!
        comps.queryItems = [
            .init(name: "action", value: "query"),
            .init(name: "prop", value: "extracts"),
            .init(name: "exintro", value: "1"),
            .init(name: "explaintext", value: "1"),
            .init(name: "redirects", value: "1"),
            .init(name: "titles", value: title),
            .init(name: "format", value: "json")
        ]
        guard let url = comps.url, let json = await getJSON(url),
              let q = json["query"] as? [String: Any],
              let pages = q["pages"] as? [String: Any],
              let first = pages.values.first as? [String: Any],
              let extract = first["extract"] as? String, !extract.isEmpty else { return nil }
        let encoded = title.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
        return WebSnippet(title: "Wikipedia · \(title)", text: String(extract.prefix(1800)),
                          url: "https://de.wikipedia.org/wiki/\(encoded)", source: "Wikipedia")
    }

    static func duckDuckGo(_ query: String) async -> WebSnippet? {
        var comps = URLComponents(string: "https://api.duckduckgo.com/")!
        comps.queryItems = [
            .init(name: "q", value: query),
            .init(name: "format", value: "json"),
            .init(name: "no_html", value: "1"),
            .init(name: "skip_disambig", value: "1"),
            .init(name: "kl", value: "de-de")
        ]
        guard let url = comps.url, let json = await getJSON(url),
              let text = json["AbstractText"] as? String, !text.isEmpty else { return nil }
        let source = (json["AbstractSource"] as? String) ?? "DuckDuckGo"
        let link = (json["AbstractURL"] as? String) ?? "https://duckduckgo.com/?q=\(query)"
        let heading = (json["Heading"] as? String) ?? query
        return WebSnippet(title: "\(source) · \(heading)", text: text, url: link, source: source)
    }

    private static func getJSON(_ url: URL) async -> [String: Any]? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
