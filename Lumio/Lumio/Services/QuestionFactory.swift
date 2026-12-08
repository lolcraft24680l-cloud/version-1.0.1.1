import Foundation
import SwiftData
import NaturalLanguage

/// Erzeugt ohne KI bei JEDEM Quizstart neue, zufällig gemischte Fragen direkt aus den Unterlagen
/// (andere Sätze, andere Begriffe, andere Fragetypen) – damit man nicht immer dieselben Antworten auswendig lernt.
enum LocalQuestionFactory {

    /// Alle brauchbaren Sätze eines Themas (aus den Dokumentabschnitten, passend zu Titel und Fachbegriffen).
    @MainActor
    static func sentences(for topic: Topic, ctx: ModelContext) -> [(page: Int, text: String)] {
        let ids = Set(topic.documentIDs.compactMap(UUID.init(uuidString:)))
        let chunks = ((try? ctx.fetch(FetchDescriptor<DocChunk>())) ?? []).filter { ids.contains($0.documentID) }
        let query = topic.title + " " + topic.keyTerms.joined(separator: " ")
        let hits = Retriever.shared.search(query, in: chunks, limit: 14).map(\.chunk)
        var out: [(Int, String)] = []
        var seen = Set<String>()
        for c in hits {
            for s in LocalAnalyzer.sentences(in: c.text.replacingOccurrences(of: "\n", with: " "))
            where s.count >= 30 && s.count <= 320 && TextQuality.score(s) >= 0.6 && seen.insert(s).inserted {
                out.append((c.page, s))
            }
        }
        return out.map { (page: $0.0, text: $0.1) }
    }

    @MainActor
    static func questions(for topic: Topic, ctx: ModelContext, count: Int, allTerms: [String]) -> [QuestionDraft] {
        let sents = sentences(for: topic, ctx: ctx).shuffled()
        var defs = topic.definitions
        if defs.count < 3 { defs += LocalAnalyzer.definitions(in: sents.map { $0.text }, terms: topic.keyTerms) }
        let terms = Array(Set(topic.keyTerms + defs.map(\.term)))
        let pool = Array(Set(terms + allTerms))
        var drafts: [QuestionDraft] = []
        var usedSentences = Set<String>()

        func distractors(for term: String, _ n: Int = 3) -> [String] {
            Array(pool.filter { $0.caseInsensitiveCompare(term) != .orderedSame && !$0.contains(term) && !term.contains($0) }.shuffled().prefix(n))
        }

        // 1) Begriff zur Beschreibung erkennen (prüft Verständnis statt Wortlaut)
        for d in defs.shuffled().prefix(max(2, count / 3)) {
            let ds = distractors(for: d.term)
            guard ds.count >= 2 else { continue }
            let desc = d.definition.replacingOccurrences(of: d.term, with: "____")
            drafts.append(.make(type: "multipleChoice",
                                prompt: "Welcher Fachbegriff wird beschrieben?\n„\(desc)“",
                                options: ([d.term] + ds).shuffled(), answer: d.term,
                                explanation: "„\(d.term)“: \(d.definition)", page: nil, difficulty: 2))
        }
        // 2) Lückentext / Multiple Choice aus zufälligen Sätzen
        for s in sents where drafts.count < count {
            guard !usedSentences.contains(s.text),
                  let term = terms.shuffled().first(where: { s.text.contains($0) }) else { continue }
            usedSentences.insert(s.text)
            let ds = distractors(for: term)
            let cloze = s.text.replacingOccurrences(of: term, with: "____")
            let style = Int.random(in: 0..<3)
            if style == 0 || ds.count < 2 {
                drafts.append(.make(type: "cloze", prompt: cloze, options: ds.count >= 2 ? ([term] + ds).shuffled() : [],
                                    answer: term, explanation: "Laut Unterlagen: „\(s.text)“", page: s.page, difficulty: 2))
            } else if style == 1 {
                drafts.append(.make(type: "multipleChoice", prompt: "Welcher Begriff passt?\n\(cloze)",
                                    options: ([term] + ds).shuffled(), answer: term,
                                    explanation: "Laut Unterlagen: „\(s.text)“", page: s.page, difficulty: 2))
            } else {
                // Richtig/Falsch: Begriff vertauschen oder Satz unverändert lassen
                let wrong = Bool.random()
                let swapped = ds.first.map { s.text.replacingOccurrences(of: term, with: $0) } ?? s.text
                drafts.append(.make(type: "trueFalse", prompt: "Stimmt diese Aussage?\n„\(wrong ? swapped : s.text)“",
                                    options: ["Richtig", "Falsch"], answer: wrong ? "Falsch" : "Richtig",
                                    explanation: wrong ? "Falsch – richtig heißt es: „\(s.text)“" : "Richtig, so steht es in den Unterlagen.",
                                    page: s.page, difficulty: 1))
            }
        }
        // 3) Zuordnung, wenn genug Definitionen da sind
        let pairs = defs.shuffled().prefix(4).filter { $0.definition.count < 140 }
        if pairs.count >= 3, drafts.count < count + 1 {
            drafts.append(.make(type: "matching", prompt: "Ordne die Begriffe ihrer Bedeutung zu.",
                                options: pairs.map { "\($0.term)::\($0.definition)" }, answer: "",
                                explanation: "", page: nil, difficulty: 3))
        }
        return Array(drafts.shuffled().prefix(count))
    }
}
