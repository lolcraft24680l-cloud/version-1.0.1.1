import Foundation
import SwiftData

/// KI-Tutor mit RAG:
/// 1. Eigene Unterlagen durchsuchen (hybride Suche auf dem Gerät)
/// 2. Groq beantwortet nur auf Basis dieser Auszüge und meldet, ob sie ausreichen
/// 3. Falls nicht: Webrecherche (Wikipedia/DuckDuckGo) und klar gekennzeichnete Ergänzung
enum TutorService {

    enum Style: String, CaseIterable, Identifiable {
        case normal, simple, detailed, exam
        var id: String { rawValue }
        var label: String {
            switch self {
            case .normal: return "Normal"
            case .simple: return "Einfach erklärt"
            case .detailed: return "Ausführlich"
            case .exam: return "Prüfungsmodus"
            }
        }
        var instruction: String {
            switch self {
            case .normal: return "Erkläre klar und verständlich, mit einem Beispiel aus dem Alltag."
            case .simple: return "Erkläre so einfach, als wäre ich 10 Jahre alt. Kurze Sätze, anschauliche Vergleiche, Emojis sparsam."
            case .detailed: return "Erkläre ausführlich und fachlich genau, mit Fachbegriffen, Zusammenhängen und Beispielen."
            case .exam: return "Hilf beim Prüfungslernen: Kernaussagen, typische Prüfungsfragen, häufige Fehler. Stelle am Ende eine Kontrollfrage."
            }
        }
    }

    struct Reply {
        var answer: String
        var sources: [SourceRef]
        var visual: VisualSpec?
        var webAnswer: String?
        var webSources: [SourceRef]
    }

    private struct DocAnswer: Decodable {
        var answer: String
        var coverage: String
        var webQuery: String?
        var usedExcerpts: [Int]
        var visual: VisualSpec?

        enum CodingKeys: String, CodingKey { case answer, coverage, webQuery, usedExcerpts, visual }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            answer = (try? c.decode(String.self, forKey: .answer)) ?? ""
            coverage = (try? c.decode(String.self, forKey: .coverage)) ?? "partial"
            webQuery = try? c.decodeIfPresent(String.self, forKey: .webQuery)
            usedExcerpts = (try? c.decode([Int].self, forKey: .usedExcerpts)) ?? []
            visual = try? c.decodeIfPresent(VisualSpec.self, forKey: .visual)
        }
    }

    @MainActor
    static func answer(question: String, history: [ChatMessage], style: Style, scopeDocumentID: UUID?,
                       ctx: ModelContext) async throws -> Reply {
        let settings = AppSettings.shared
        let docs = (try? ctx.fetch(FetchDescriptor<StudyDocument>())) ?? []
        let docTitles = Dictionary(uniqueKeysWithValues: docs.map { ($0.id, $0.title) })
        var chunks = (try? ctx.fetch(FetchDescriptor<DocChunk>())) ?? []
        if let scope = scopeDocumentID { chunks = chunks.filter { $0.documentID == scope } }

        // "Erkläre mir Seite 12" → ganze Seite einbeziehen
        var retrieved: [DocChunk] = []
        if let page = pageNumber(in: question) {
            let targetDoc = scopeDocumentID ?? mentionedDocument(in: question, docs: docs)?.id
                ?? docs.sorted { $0.createdAt > $1.createdAt }.first?.id
            retrieved = chunks.filter { $0.page == page && $0.documentID == targetDoc }.sorted { $0.order < $1.order }
        }
        let searchQuery = ([question] + history.suffix(2).filter { $0.role == .user }.map(\.text)).joined(separator: " ")
        for hit in Retriever.shared.search(searchQuery, in: chunks, limit: 8) where !retrieved.contains(where: { $0.id == hit.chunk.id }) {
            retrieved.append(hit.chunk)
        }
        retrieved = Array(retrieved.prefix(10))

        let excerpts = retrieved.enumerated().map { i, c in
            "[\(i + 1)] (\(docTitles[c.documentID] ?? "Dokument"), Seite \(c.page))\n\(c.text)"
        }.joined(separator: "\n\n")

        func sources(for indices: [Int]) -> [SourceRef] {
            let picked = indices.isEmpty ? Array(retrieved.prefix(3)) : indices.compactMap { $0 >= 1 && $0 <= retrieved.count ? retrieved[$0 - 1] : nil }
            var seen = Set<String>()
            return picked.compactMap { c in
                let ref = SourceRef(kind: .document, title: docTitles[c.documentID] ?? "Dokument", page: c.page, url: nil, documentID: c.documentID)
                return seen.insert(ref.id).inserted ? ref : nil
            }
        }

        // Ohne API-Schlüssel: Auszüge + Wikipedia direkt anzeigen
        guard settings.hasAIKey else {
            return await offlineReply(question: question, retrieved: retrieved, docTitles: docTitles, sources: sources(for: []))
        }

        let system = """
        Du bist "Lumio", ein geduldiger, motivierender KI-Nachhilfelehrer. \(StudyAI.audience)
        \(style.instruction)
        WICHTIG – Prioritäten:
        1. Beantworte die Frage zuerst NUR mit den Auszügen aus den Unterlagen des Schülers.
        2. Erfinde nichts. Wenn die Auszüge nicht reichen, sag das ehrlich und gib eine passende Suchanfrage für eine Webrecherche an.
        3. Wenn der Schüler etwas nicht versteht, stelle eine kurze Rückfrage oder biete eine einfachere Erklärung an.
        Formatiere die Antwort mit Markdown (**fett**, Aufzählungen). Antworte ausschließlich mit JSON.
        """
        var messages: [GroqClient.Message] = [.system(system)]
        for m in history.suffix(8) {
            messages.append(m.role == .user ? .user(m.text) : .assistant(m.text))
        }
        messages.append(.user("""
        AUSZÜGE AUS MEINEN UNTERLAGEN:
        \(excerpts.isEmpty ? "(keine passenden Auszüge gefunden)" : excerpts)

        FRAGE: \(question)

        Antworte als JSON:
        {"answer":"deine Antwort (Markdown)","coverage":"full|partial|none","webQuery":"kurze Suchanfrage falls nicht full, sonst null",
         "usedExcerpts":[Nummern der genutzten Auszüge],"visual":null oder eine passende Grafik}
        \(VisualSpec.promptCatalog)
        Füge "visual" nur hinzu, wenn eine Grafik das Verständnis wirklich verbessert.
        """))

        let docAnswer = try await StudyAI.client.completeJSON(DocAnswer.self, messages: messages, temperature: 0.4, maxTokens: 3000)
        var reply = Reply(answer: docAnswer.answer, sources: sources(for: docAnswer.usedExcerpts),
                          visual: docAnswer.visual, webAnswer: nil, webSources: [])
        if docAnswer.coverage == "none" { reply.sources = [] }

        // Webrecherche, wenn die Unterlagen nicht ausreichen
        if settings.webResearchEnabled, docAnswer.coverage != "full" {
            let query = (docAnswer.webQuery?.isEmpty == false ? docAnswer.webQuery! : question)
            let snippets = await WebResearch.search(query)
            if !snippets.isEmpty {
                let web = snippets.enumerated().map { "[\($0.offset + 1)] \($0.element.title)\n\($0.element.text)" }.joined(separator: "\n\n")
                let addition = try? await StudyAI.client.complete([
                    .system("Du ergänzt eine Nachhilfe-Antwort mit Informationen aus dem Internet. \(StudyAI.audience) \(style.instruction) Nutze nur die Webquellen. Keine Wiederholung der bisherigen Antwort. Max. 120 Wörter, Markdown."),
                    .user("Frage: \(question)\n\nBisherige Antwort aus den Unterlagen:\n\(docAnswer.answer)\n\nWEBQUELLEN:\n\(web)")
                ], temperature: 0.3, maxTokens: 1200)
                if let addition, !addition.isEmpty {
                    reply.webAnswer = addition
                    reply.webSources = snippets.map { SourceRef(kind: .web, title: $0.title, page: nil, url: $0.url, documentID: nil) }
                }
            }
        }
        return reply
    }

    private static func offlineReply(question: String, retrieved: [DocChunk], docTitles: [UUID: String],
                                     sources: [SourceRef]) async -> Reply {
        var text = ""
        if retrieved.isEmpty {
            text = "In deinen Unterlagen habe ich dazu nichts gefunden."
        } else {
            text = "**Das steht in deinen Unterlagen:**\n\n" + retrieved.prefix(3).map { c in
                "• \(c.text.prefix(450))…"
            }.joined(separator: "\n\n")
        }
        text += "\n\n_Hinweis: Für echte KI-Erklärungen trage in den Einstellungen deinen Groq-API-Schlüssel ein._"
        var reply = Reply(answer: text, sources: sources, visual: nil, webAnswer: nil, webSources: [])
        if AppSettings.shared.webResearchEnabled, let snippet = await WebResearch.search(question, limit: 1).first {
            reply.webAnswer = String(snippet.text.prefix(600))
            reply.webSources = [SourceRef(kind: .web, title: snippet.title, page: nil, url: snippet.url, documentID: nil)]
        }
        return reply
    }

    static func pageNumber(in text: String) -> Int? {
        guard let r = text.range(of: #"(?i)seite\s+(\d+)"#, options: .regularExpression) else { return nil }
        return Int(text[r].filter(\.isNumber))
    }

    static func mentionedDocument(in text: String, docs: [StudyDocument]) -> StudyDocument? {
        let lower = text.lowercased()
        return docs.first { lower.contains($0.title.lowercased().replacingOccurrences(of: ".pdf", with: "")) }
    }
}
