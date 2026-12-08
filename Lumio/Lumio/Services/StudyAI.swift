import Foundation
import NaturalLanguage

// MARK: - Antwortformate der KI

struct SectionAnalysis: Decodable {
    var subject: String?
    var subjectEmoji: String?
    var documentSummary: String?
    var topics: [TopicDraft]

    enum CodingKeys: String, CodingKey { case subject, subjectEmoji, documentSummary, topics }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subject = try? c.decodeIfPresent(String.self, forKey: .subject)
        subjectEmoji = try? c.decodeIfPresent(String.self, forKey: .subjectEmoji)
        documentSummary = try? c.decodeIfPresent(String.self, forKey: .documentSummary)
        topics = (try? c.decode([TopicDraft].self, forKey: .topics)) ?? []
    }
}

struct TopicDraft: Decodable {
    var title: String
    var summary: String
    var keyTerms: [String]
    var definitions: [TermDefinition]
    var pages: [Int]
    var examQuestions: [String]
    var visual: VisualSpec?

    enum CodingKeys: String, CodingKey { case title, summary, keyTerms, definitions, pages, examQuestions, visual }
    init(title: String, summary: String, keyTerms: [String], definitions: [TermDefinition], pages: [Int],
         examQuestions: [String] = [], visual: VisualSpec? = nil) {
        self.title = title; self.summary = summary; self.keyTerms = keyTerms; self.definitions = definitions
        self.pages = pages; self.examQuestions = examQuestions; self.visual = visual
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? "Thema"
        summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        keyTerms = (try? c.decode([String].self, forKey: .keyTerms)) ?? []
        definitions = (try? c.decode([TermDefinition].self, forKey: .definitions)) ?? []
        if let ints = try? c.decode([Int].self, forKey: .pages) {
            pages = ints
        } else if let strs = try? c.decode([String].self, forKey: .pages) {
            pages = strs.compactMap { Int($0.filter(\.isNumber)) }
        } else { pages = [] }
        examQuestions = (try? c.decode([String].self, forKey: .examQuestions)) ?? []
        visual = try? c.decodeIfPresent(VisualSpec.self, forKey: .visual)
    }
}

struct QuestionDraft: Decodable {
    var type: String
    var prompt: String
    var options: [String]
    var answer: String
    var explanation: String
    var page: Int?
    var difficulty: Int

    enum CodingKeys: String, CodingKey { case type, prompt, options, answer, explanation, page, difficulty }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? "multipleChoice"
        prompt = (try? c.decode(String.self, forKey: .prompt)) ?? ""
        options = (try? c.decode([String].self, forKey: .options)) ?? []
        if let s = try? c.decode(String.self, forKey: .answer) {
            answer = s
        } else if let arr = try? c.decode([String].self, forKey: .answer) {
            answer = arr.joined(separator: " | ")
        } else if let b = try? c.decode(Bool.self, forKey: .answer) {
            answer = b ? "Richtig" : "Falsch"
        } else { answer = "" }
        explanation = (try? c.decode(String.self, forKey: .explanation)) ?? ""
        page = c.lenientInt(.page)
        difficulty = c.lenientInt(.difficulty) ?? 2
    }
}

private struct QuestionList: Decodable {
    var questions: [QuestionDraft]
    enum CodingKeys: String, CodingKey { case questions }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        questions = (try? c.decode([QuestionDraft].self, forKey: .questions)) ?? []
    }
}

struct GradeResult: Decodable {
    var correct: Bool
    var score: Double
    var feedback: String

    enum CodingKeys: String, CodingKey { case correct, score, feedback }
    init(correct: Bool, score: Double, feedback: String) {
        self.correct = correct; self.score = score; self.feedback = feedback
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        correct = (try? c.decode(Bool.self, forKey: .correct)) ?? false
        score = c.lenientDouble(.score) ?? (correct ? 1 : 0)
        feedback = (try? c.decode(String.self, forKey: .feedback)) ?? ""
    }
}

struct MergeResult: Decodable {
    struct Group: Decodable { var title: String; var members: [Int] }
    var groups: [Group]
}

// MARK: - KI-Funktionen rund ums Lernen

enum StudyAI {
    static var client: GroqClient { GroqClient() }
    static var settings: AppSettings { .shared }

    static var audience: String {
        "Zielgruppe: Schüler/in der Klasse \(settings.gradeLevel) in Deutschland. Antworte immer auf Deutsch."
    }

    /// Analysiert einen Dokumentabschnitt (mehrere Seiten) und liefert Themen.
    static func analyzeSection(title: String, pagesText: String, existingSubjects: [String]) async throws -> SectionAnalysis {
        let system = """
        Du bist ein erfahrener Lehrer und Lerncoach. Du analysierst Schulunterlagen gründlich und verstehst Zusammenhänge.
        \(audience)
        Antworte ausschließlich mit gültigem JSON.
        """
        let user = """
        Dokument: "\(title)"
        Bereits vorhandene Fächer: \(existingSubjects.isEmpty ? "keine" : existingSubjects.joined(separator: ", "))

        Analysiere den folgenden Ausschnitt (Seitenmarker [Seite N]). Erkenne alle Schulthemen, Fachbegriffe, Definitionen,
        Zusammenhänge zwischen Seiten sowie Inhalte aus Tabellen/Grafiken (sofern im Text beschrieben).

        Liefere JSON in genau diesem Format:
        {
          "subject": "Schulfach (z. B. Biologie, Chemie, Mathematik, Physik, Geschichte, Geografie, Deutsch, Englisch …) – wenn möglich ein vorhandenes Fach verwenden",
          "subjectEmoji": "ein passendes Emoji",
          "documentSummary": "2–3 Sätze, worum es im Ausschnitt geht",
          "topics": [
            {
              "title": "kurzer Themenname (z. B. Mitose)",
              "summary": "verständliche Lernzusammenfassung, 4–8 Sätze, mit Alltagsbeispiel",
              "keyTerms": ["Fachbegriff", "…"],
              "definitions": [{"term": "…", "definition": "…"}],
              "pages": [1, 2],
              "examQuestions": ["mögliche Prüfungsfrage", "…"],
              "visual": null
            }
          ]
        }
        \(VisualSpec.promptCatalog)

        Regeln: 2–8 Themen, keine Dopplungen, nur Inhalte die wirklich im Text stehen. Seiten exakt aus den Markern übernehmen.
        Pro Thema 8–20 keyTerms (alle wichtigen Fachbegriffe, auch Formeln/Regeln als Begriff) und für JEDEN keyTerm
        eine kurze, verständliche Definition in "definitions". Der Text kann Erkennungsfehler (Buchstabensalat) enthalten –
        ignoriere unlesbare Stellen und erfinde nichts dazu.

        TEXT:
        \(pagesText)
        """
        return try await client.completeJSON(SectionAnalysis.self, messages: [.system(system), .user(user)], maxTokens: 7000)
    }

    /// Fasst gleiche Themen aus verschiedenen Abschnitten zusammen.
    static func mergeTopicTitles(_ titles: [String]) async throws -> MergeResult {
        let list = titles.enumerated().map { "\($0.offset): \($0.element)" }.joined(separator: "\n")
        let user = """
        Hier ist eine nummerierte Liste von Lernthemen. Fasse Themen zusammen, die inhaltlich dasselbe sind.
        Jede Nummer muss genau einmal vorkommen. Antworte als JSON: {"groups":[{"title":"bester Titel","members":[0,3]}]}

        \(list)
        """
        return try await client.completeJSON(MergeResult.self, messages: [.user(user)], model: settings.groqFastModel, maxTokens: 2000)
    }

    /// Erzeugt Quizfragen zu einem Thema auf Basis der Originaltexte.
    static func generateQuestions(topic: String, summary: String, context: String, count: Int,
                                  focus: String? = nil, difficulty: Int? = nil,
                                  avoid: [String] = []) async throws -> [QuestionDraft] {
        let avoidText = avoid.isEmpty ? "" : """
        Diese Fragen wurden schon gestellt – stelle KEINE davon erneut und formuliere auch nicht nur um:
        \(avoid.prefix(40).map { "- \($0.prefix(140))" }.joined(separator: "\n"))
        """
        let user = """
        Erstelle \(count) NEUE, abwechslungsreiche Quizfragen zum Thema "\(topic)" für einen Schüler.
        \(audience)
        \(focus.map { "Schwerpunkt: \($0)" } ?? "")
        \(difficulty.map { "Schwierigkeit überwiegend \($0) (1 leicht, 2 mittel, 3 schwer)." } ?? "Mische Schwierigkeit 1–3.")

        Ziel: Der Schüler soll die REGELN und Zusammenhänge verstehen, nicht Antworten auswendig lernen.
        - Mindestens die Hälfte der Fragen sind Anwendungsfragen mit EIGENEN, neuen Beispielen
          (andere Personen, Situationen und Zahlen als in den Unterlagen), die prüfen, ob die Regel angewendet werden kann.
        - Gibt es Formeln oder Berechnungen im Thema: stelle Rechenaufgaben mit neuen Zahlen. Dann ist answer das
          Ergebnis mit Einheit (z. B. "125 €"), type "freeText" oder "multipleChoice", explanation zeigt den Rechenweg Schritt für Schritt.
        - Inhaltlich strikt an die Regeln und Fakten der Unterlagen halten – nichts erfinden, was dort nicht gilt.
        \(avoidText)

        Fragetypen (mische sie!):
        - "multipleChoice": options = 4 Antworten, answer = exakter Text der richtigen Option
        - "trueFalse": options = ["Richtig","Falsch"], answer = "Richtig" oder "Falsch"
        - "freeText": options = [], answer = Musterlösung (1–3 Sätze)
        - "cloze": prompt enthält genau eine Lücke "____", answer = fehlendes Wort, options = 4 Wörter inkl. Lösung
        - "matching": options = 3–5 Paare im Format "Begriff::Erklärung", answer = ""
        - "ordering": options = 3–6 Schritte in RICHTIGER Reihenfolge, answer = "", prompt fragt nach Reihenfolge

        Jede Frage: {"type":…,"prompt":…,"options":[…],"answer":…,"explanation":"warum richtig, verständlich","page":Seitenzahl oder null,"difficulty":1-3}
        Antworte als JSON: {"questions":[…]}
        Nur Fakten aus den Unterlagen verwenden.

        Zusammenfassung: \(summary)

        Auszüge aus den Unterlagen:
        \(context)
        """
        let result = try await client.completeJSON(QuestionList.self, messages: [
            .system("Du erstellst präzise, faire Prüfungsfragen. Antworte nur mit JSON."), .user(user)
        ], temperature: 0.85, maxTokens: 6000)
        return result.questions.filter { !$0.prompt.isEmpty }
    }

    /// Bewertet eine Freitextantwort.
    static func grade(question: String, modelAnswer: String, userAnswer: String) async throws -> GradeResult {
        let user = """
        Bewerte die Schülerantwort fair (inhaltlich, nicht nach Rechtschreibung). \(audience)
        Frage: \(question)
        Musterlösung: \(modelAnswer)
        Schülerantwort: \(userAnswer)
        JSON: {"correct": true/false (true ab ca. 60 % inhaltlich richtig), "score": 0.0-1.0, "feedback": "kurze, ermutigende Erklärung, was fehlt oder stimmt"}
        """
        return try await client.completeJSON(GradeResult.self, messages: [.user(user)], model: settings.groqFastModel, maxTokens: 800)
    }

    /// Wählt eine passende Visualisierung für ein Thema.
    static func generateVisual(topic: String, summary: String, context: String) async throws -> VisualSpec? {
        struct Wrapper: Decodable {
            var visual: VisualSpec?
            enum CodingKeys: String, CodingKey { case visual }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                visual = try? c.decodeIfPresent(VisualSpec.self, forKey: .visual)
            }
        }
        let user = """
        Erstelle für das Lernthema "\(topic)" die am besten passende Lerngrafik. Die Grafik muss den Inhalt erklären, keine Deko.
        \(VisualSpec.promptCatalog)
        Antworte als JSON: {"visual": {...}} oder {"visual": null}. Texte auf Deutsch, kurz.
        Zusammenfassung: \(summary)
        Auszüge: \(context.prefix(3000))
        """
        return try await client.completeJSON(Wrapper.self, messages: [.user(user)], maxTokens: 2000).visual
    }

    /// Erklärt ein Thema in einem bestimmten Stil neu.
    static func explain(topic: String, summary: String, context: String, style: TutorService.Style) async throws -> String {
        try await client.complete([
            .system("Du bist ein geduldiger Nachhilfelehrer. \(audience) \(style.instruction) Nutze Markdown. Stütze dich auf die Unterlagen."),
            .user("Erkläre mir das Thema \"\(topic)\".\n\nZusammenfassung: \(summary)\n\nAuszüge aus meinen Unterlagen:\n\(context.prefix(5000))")
        ], temperature: 0.5, maxTokens: 2000)
    }

    /// Baut eine Schritt-für-Schritt-Lektion zu einem Thema – mit eigenen Beispielen und Verständnisfragen.
    static func generateLesson(topic: String, summary: String, context: String) async throws -> Lesson {
        let user = """
        Erstelle eine Lerneinheit zum Thema "\(topic)", die ein Schüler von Anfang an durcharbeitet,
        BEVOR er ein Quiz macht. \(audience)
        Stütze dich strikt auf die Unterlagen (Regeln, Fakten, Fachbegriffe). Die Beispiele sind EIGENE, neue Beispiele
        aus dem Alltag des Schülers, die die Regel veranschaulichen. Gibt es Rechnungen, zeige ein durchgerechnetes Beispiel
        mit Rechenweg.

        JSON-Format:
        {
          "intro": "2–3 Sätze: worum geht es und wozu braucht man das",
          "steps": [
            {
              "title": "Teilschritt (kurz)",
              "explanation": "verständliche Erklärung, 3–6 Sätze, Markdown erlaubt",
              "example": "eigenes konkretes Beispiel (bei Rechnungen mit Rechenweg)",
              "rule": "Merksatz oder Formel in einem Satz",
              "check": {"question": "kurze Verständnisfrage", "options": ["A","B","C"], "answer": "exakter Text der richtigen Option", "explanation": "warum"}
            }
          ],
          "recap": "3–5 Stichpunkte als Text mit Zeilenumbrüchen, was man jetzt können sollte"
        }
        3–6 Schritte, vom Einfachen zum Schweren.

        Zusammenfassung: \(summary)

        Auszüge aus den Unterlagen:
        \(context.prefix(7000))
        """
        return try await client.completeJSON(Lesson.self, messages: [
            .system("Du bist ein geduldiger, motivierender Nachhilfelehrer. Antworte nur mit JSON."), .user(user)
        ], temperature: 0.7, maxTokens: 6000)
    }

    /// Zusätzliche Karteikarten (Fachbegriff → Definition) aus den Unterlagen.
    static func generateFlashcards(topic: String, context: String, existing: [String], count: Int = 15) async throws -> [TermDefinition] {
        struct Cards: Decodable {
            var cards: [TermDefinition]
            enum CodingKeys: String, CodingKey { case cards }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                cards = (try? c.decode([TermDefinition].self, forKey: .cards)) ?? []
            }
        }
        let user = """
        Erstelle bis zu \(count) Karteikarten zum Thema "\(topic)" aus den Unterlagen. \(audience)
        Vorderseite: Fachbegriff, Regel oder Formelname. Rückseite: kurze, verständliche Erklärung (1–3 Sätze).
        Nur Begriffe, die in den Unterlagen vorkommen. Diese Karten gibt es schon (nicht wiederholen): \(existing.prefix(60).joined(separator: ", "))
        JSON: {"cards":[{"term":"…","definition":"…"}]}

        Unterlagen:
        \(context.prefix(7000))
        """
        return try await client.completeJSON(Cards.self, messages: [.user(user)], model: settings.groqFastModel, maxTokens: 4000)
            .cards.filter { !$0.term.isEmpty && !$0.definition.isEmpty }
    }

    /// Beschreibt ein Bild (Arbeitsblatt-Foto) mit einem Vision-Modell – optional.
    static func describeImage(base64: String) async throws -> String {
        let model = settings.visionModel.trimmingCharacters(in: .whitespaces)
        guard !model.isEmpty else { return "" }
        return try await client.complete([
            .userWithImage("Beschreibe alle Grafiken, Diagramme und Tabellen auf diesem Schulblatt sachlich auf Deutsch (max. 150 Wörter).",
                           jpegBase64: base64)
        ], model: model, maxTokens: 600)
    }
}

// MARK: - Offline-Analyse (ohne API-Schlüssel)

/// Einfache, aber funktionsfähige Analyse ohne KI-Dienst: erkennt Überschriften und häufige Fachbegriffe,
/// erstellt Zusammenfassungen und Lückentext-/Multiple-Choice-Fragen direkt aus dem Text.
enum LocalAnalyzer {
    struct LocalTopic {
        var title: String
        var summary: String
        var terms: [String]
        var pages: [Int]
        var sentences: [(page: Int, text: String)]
        var definitions: [TermDefinition] = []

        var asDraft: TopicDraft {
            TopicDraft(title: title, summary: summary, keyTerms: terms, definitions: definitions, pages: pages)
        }
    }

    static func analyze(pages: [ExtractedPage]) -> [LocalTopic] {
        var topics: [LocalTopic] = []
        var current: LocalTopic?

        for page in pages {
            let lines = page.text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            for line in lines where !line.isEmpty {
                if isHeading(line) {
                    if let c = current, !c.sentences.isEmpty { topics.append(c) }
                    current = LocalTopic(title: cleanHeading(line), summary: "", terms: [], pages: [page.number], sentences: [])
                } else {
                    if current == nil {
                        current = LocalTopic(title: "Überblick", summary: "", terms: [], pages: [page.number], sentences: [])
                    }
                    for s in sentences(in: line) where s.count > 25 {
                        current?.sentences.append((page.number, s))
                    }
                    if current?.pages.contains(page.number) == false { current?.pages.append(page.number) }
                }
            }
        }
        if let c = current, !c.sentences.isEmpty { topics.append(c) }

        // Zu kleine Themen zusammenlegen
        var merged: [LocalTopic] = []
        for t in topics {
            if t.sentences.count < 3, var last = merged.popLast() {
                last.sentences += t.sentences
                last.pages = Array(Set(last.pages + t.pages)).sorted()
                merged.append(last)
            } else { merged.append(t) }
        }
        if merged.isEmpty { return [] }

        // Lange Dokumente: kleinste Themen an Nachbarn hängen, bis höchstens 14 übrig sind
        while merged.count > 14 {
            let i = merged.indices.dropLast().min { merged[$0].sentences.count + merged[$0 + 1].sentences.count
                < merged[$1].sentences.count + merged[$1 + 1].sentences.count } ?? 0
            let b = merged.remove(at: i + 1)
            merged[i].sentences += b.sentences
            merged[i].pages = Array(Set(merged[i].pages + b.pages)).sorted()
        }

        return merged.map { t in
            var topic = t
            let text = t.sentences.map { $0.text }.joined(separator: " ")
            // Mehr Fachbegriffe: je nach Textmenge 8–25 pro Thema
            let limit = min(25, max(8, t.sentences.count / 3))
            topic.terms = keyTerms(in: text, limit: limit)
            topic.definitions = definitions(in: t.sentences.map { $0.text }, terms: topic.terms)
            topic.summary = summarize(t.sentences.map { $0.text }, terms: topic.terms)
            if topic.title == "Überblick" || TextQuality.score(topic.title) < 0.5, let first = topic.terms.first {
                topic.title = first
            }
            return topic
        }
    }

    /// Findet Definitionssätze („X ist …“, „Unter X versteht man …“, „X bezeichnet …“, „X: …“)
    /// und ergänzt für jeden übrigen Begriff den aussagekräftigsten Satz aus den Unterlagen.
    static func definitions(in sentences: [String], terms: [String]) -> [TermDefinition] {
        var out: [TermDefinition] = []
        let patterns = [" ist ein", " ist eine", " sind ", " ist der", " ist die", " ist das", " bezeichnet",
                        " versteht man", " bedeutet", " nennt man", " heißt ", " beschreibt", ": "]
        for term in terms {
            let candidates = sentences.filter { $0.contains(term) && $0.count < 400 }
            let definitional = candidates.first { s in
                if s.hasPrefix(term) && patterns.contains(where: { s.contains($0) }) { return true }
                if s.contains("Unter \(term)") || s.contains("versteht man \(term)") { return true }
                return patterns.dropLast().contains { s.contains(term + $0) }
            }
            if let d = definitional ?? candidates.min(by: { $0.count < $1.count }), d.count > 20 {
                out.append(TermDefinition(term: term, definition: d))
            }
        }
        return out
    }

    static func isHeading(_ line: String) -> Bool {
        guard line.count >= 3, line.count <= 60 else { return false }
        guard let last = line.last, !".,;:!?".contains(last) else { return false }
        let words = line.split(separator: " ")
        guard words.count <= 7 else { return false }
        let numbered = line.range(of: #"^\d+(\.\d+)*\.?\s+\S"#, options: .regularExpression) != nil
        let firstUpper = line.first?.isUppercase ?? false
        let upperRatio = Double(line.filter(\.isUppercase).count) / Double(max(line.filter(\.isLetter).count, 1))
        return numbered || (firstUpper && words.count <= 5 && upperRatio > 0.12)
    }

    static func cleanHeading(_ line: String) -> String {
        line.replacingOccurrences(of: #"^\d+(\.\d+)*\.?\s+"#, with: "", options: .regularExpression)
    }

    static func sentences(in text: String) -> [String] {
        var out: [String] = []
        let tok = NLTokenizer(unit: .sentence)
        tok.string = text
        tok.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
            out.append(String(text[r]).trimmingCharacters(in: .whitespaces))
            return true
        }
        return out
    }

    static func keyTerms(in text: String, limit: Int) -> [String] {
        var counts: [String: Int] = [:]
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            let word = String(text[range])
            if tag == .noun, word.count > 4, word.first?.isUppercase == true,
               word.allSatisfy({ $0.isLetter || $0 == "-" }),
               !Retriever.stopwords.contains(word.lowercased()) {
                counts[word, default: 0] += 1
            }
            return true
        }
        // OCR-Müll aussortieren: Begriff muss im Wörterbuch stehen oder mehrfach vorkommen
        let valid = counts.filter { $0.value >= 2 || TextQuality.isWord($0.key) }
        return valid.sorted { $0.value == $1.value ? $0.key.count > $1.key.count : $0.value > $1.value }
            .prefix(limit).map { $0.key }
    }

    static func summarize(_ sentences: [String], terms: [String]) -> String {
        let scored = sentences.enumerated().map { (i, s) -> (Int, Double) in
            let hits = terms.filter { s.contains($0) }.count
            return (i, Double(hits) + (i == 0 ? 1.5 : 0) - Double(s.count) / 400)
        }
        let best = scored.sorted { $0.1 > $1.1 }.prefix(4).map { $0.0 }.sorted()
        return best.map { sentences[$0] }.joined(separator: " ")
    }

    /// Lückentext- und Multiple-Choice-Fragen aus Sätzen mit Fachbegriffen.
    static func questions(for topic: LocalTopic, allTerms: [String]) -> [QuestionDraft] {
        var drafts: [QuestionDraft] = []
        var usedSentences = Set<String>()
        for term in topic.terms {
            guard let sentence = topic.sentences.first(where: { $0.text.contains(term) && !usedSentences.contains($0.text) })
            else { continue }
            usedSentences.insert(sentence.text)
            let cloze = sentence.text.replacingOccurrences(of: term, with: "____")
            var distractors = (allTerms + topic.terms).filter { $0 != term }
            distractors = Array(Set(distractors)).shuffled()
            let options = ([term] + distractors.prefix(3)).shuffled()
            let isMC = drafts.count % 2 == 1 && options.count >= 3
            drafts.append(QuestionDraft.make(
                type: isMC ? "multipleChoice" : "cloze",
                prompt: isMC ? "Welcher Begriff passt in die Lücke?\n\(cloze)" : cloze,
                options: options.count >= 2 ? options : [],
                answer: term,
                explanation: "Im Original heißt es: „\(sentence.text)“",
                page: sentence.page, difficulty: 2))
            if drafts.count >= 8 { break }
        }
        // Richtig/Falsch: Begriff gegen anderen tauschen
        if let s = topic.sentences.first(where: { sent in topic.terms.contains { sent.text.contains($0) } }),
           let term = topic.terms.first(where: { s.text.contains($0) }),
           let other = allTerms.first(where: { $0 != term && !s.text.contains($0) }) {
            let wrong = Bool.random()
            drafts.append(QuestionDraft.make(
                type: "trueFalse",
                prompt: wrong ? s.text.replacingOccurrences(of: term, with: other) : s.text,
                options: ["Richtig", "Falsch"], answer: wrong ? "Falsch" : "Richtig",
                explanation: "Laut Unterlagen: „\(s.text)“", page: s.page, difficulty: 1))
        }
        return drafts
    }
}

extension QuestionDraft {
    init(type: String, prompt: String, options: [String], answer: String,
         explanation: String, page: Int?, difficulty: Int) {
        self.type = type
        self.prompt = prompt
        self.options = options
        self.answer = answer
        self.explanation = explanation
        self.page = page
        self.difficulty = difficulty
    }

    static func make(type: String, prompt: String, options: [String], answer: String,
                     explanation: String, page: Int?, difficulty: Int) -> QuestionDraft {
        QuestionDraft(type: type, prompt: prompt, options: options, answer: answer,
                      explanation: explanation, page: page, difficulty: difficulty)
    }
}
