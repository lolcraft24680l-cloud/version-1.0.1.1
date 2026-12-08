import Foundation
import SwiftData
import Observation
import UIKit

/// Verarbeitet hochgeladene Dokumente nacheinander:
/// Text/OCR → Abschnitte + Embeddings → KI-Analyse (Themen, Zusammenfassungen, Prüfungsfragen) → Quizfragen.
@MainActor
@Observable
final class ProcessingService {
    static let shared = ProcessingService()

    private(set) var currentDocumentID: UUID?
    private var queue: [UUID] = []
    private var isRunning = false
    private var container: ModelContainer?

    func configure(container: ModelContainer) {
        self.container = container
        // Unterbrochene Verarbeitungen fortsetzen
        let ctx = container.mainContext
        if let docs = try? ctx.fetch(FetchDescriptor<StudyDocument>()) {
            for d in docs where d.status.isWorking { enqueue(d.id) }
        }
    }

    func enqueue(_ id: UUID) {
        guard !queue.contains(id), currentDocumentID != id else { return }
        queue.append(id)
        Task { await runQueue() }
    }

    private func runQueue() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false; currentDocumentID = nil }
        while !queue.isEmpty {
            let id = queue.removeFirst()
            currentDocumentID = id
            await process(id)
        }
    }

    // MARK: - Pipeline

    private func process(_ id: UUID) async {
        guard let container else { return }
        let ctx = container.mainContext
        guard let doc = fetchDocument(id, ctx) else { return }

        // Etwas Zeit bekommen, falls die App während der Analyse in den Hintergrund geht
        let bg = BackgroundTaskBox()
        bg.begin()
        defer { bg.end() }

        doc.status = .extracting
        doc.progress = 0.02
        doc.errorMessage = nil
        try? ctx.save()

        do {
            // 1) Text extrahieren (PDF-Parsing bzw. OCR)
            let url = doc.fileURL
            let kind = doc.kind
            let pages = try await DocumentProcessor.extractPages(from: url, kind: kind) { [weak self] p, ocr in
                Task { @MainActor in
                    guard self != nil else { return }
                    doc.status = ocr ? .ocr : .extracting
                    doc.progress = 0.05 + p * 0.35
                }
            }
            let totalText = pages.map(\.text).joined()
            guard totalText.trimmingCharacters(in: .whitespacesAndNewlines).count > 15 else {
                throw DocumentProcessor.ProcessingError.empty
            }
            doc.pageCount = pages.count
            doc.progress = 0.42

            // 2) Abschnitte + Embeddings für die Dokumentensuche
            try ctx.delete(model: DocChunk.self, where: #Predicate { $0.documentID == id })
            let pieces = TextChunker.chunks(for: pages)
            let vectors: [[Double]?] = await Task.detached(priority: .userInitiated) {
                pieces.map { Retriever.shared.embed($0.text) }
            }.value
            for (i, piece) in pieces.enumerated() {
                ctx.insert(DocChunk(documentID: id, page: piece.page, order: i, text: piece.text, embedding: vectors[i]))
            }

            // Optional: Bildbeschreibung über ein Vision-Modell
            if AppSettings.shared.hasAIKey, !AppSettings.shared.visionModel.isEmpty,
               kind == .image || pages.contains(where: \.usedOCR),
               let b64 = DocumentProcessor.jpegBase64(for: url, kind: kind),
               let description = try? await StudyAI.describeImage(base64: b64), !description.isEmpty {
                ctx.insert(DocChunk(documentID: id, page: 1, order: pieces.count,
                                    text: "[Bildbeschreibung] \(description)",
                                    embedding: Retriever.shared.embed(description)))
            }
            try? ctx.save()

            // 3) Analyse
            doc.status = .analyzing
            doc.progress = 0.5
            var usedFallback = false
            if AppSettings.shared.hasAIKey {
                do {
                    try await analyzeWithAI(doc: doc, pages: pages, ctx: ctx)
                } catch {
                    usedFallback = true
                    doc.errorMessage = "KI-Analyse fehlgeschlagen (\(error.localizedDescription)) – Offline-Analyse verwendet."
                    analyzeLocally(doc: doc, pages: pages, ctx: ctx)
                }
            } else {
                usedFallback = true
                analyzeLocally(doc: doc, pages: pages, ctx: ctx)
            }
            if usedFallback && doc.errorMessage == nil {
                doc.errorMessage = "Offline-Analyse – für volle KI-Analyse Groq-Schlüssel eintragen."
            }
            doc.status = .ready
            doc.progress = 1
            try? ctx.save()
        } catch {
            doc.status = .failed
            doc.errorMessage = error.localizedDescription
            try? ctx.save()
        }
    }

    private func fetchDocument(_ id: UUID, _ ctx: ModelContext) -> StudyDocument? {
        var d = FetchDescriptor<StudyDocument>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? ctx.fetch(d).first
    }

    // MARK: KI-Analyse

    private func analyzeWithAI(doc: StudyDocument, pages: [ExtractedPage], ctx: ModelContext) async throws {
        let subjects = (try? ctx.fetch(FetchDescriptor<Subject>())) ?? []

        // Abschnitte à ~9000 Zeichen (passt in die Token-Limits des kostenlosen Groq-Tarifs)
        var sections: [String] = []
        var current = ""
        for p in pages where !p.text.isEmpty {
            let block = "[Seite \(p.number)]\n\(p.text)\n\n"
            if current.count + block.count > 9000, !current.isEmpty {
                sections.append(current)
                current = ""
            }
            current += String(block.prefix(9000))
        }
        if !current.isEmpty { sections.append(current) }

        var drafts: [TopicDraft] = []
        var subjectName: String?
        var subjectEmoji: String?
        var summaries: [String] = []

        // Jeder Abschnitt einzeln: fällt einer aus (Funkloch, Limit), gehen die anderen trotzdem durch.
        var failedSections: [Int] = []
        var lastError: Error?
        for (i, section) in sections.enumerated() {
            do {
                let result = try await StudyAI.analyzeSection(title: doc.title, pagesText: section,
                                                              existingSubjects: subjects.map(\.name))
                if subjectName == nil, let s = result.subject, !s.isEmpty { subjectName = s; subjectEmoji = result.subjectEmoji }
                if let s = result.documentSummary { summaries.append(s) }
                drafts.append(contentsOf: result.topics)
            } catch {
                failedSections.append(i)
                lastError = error
            }
            doc.progress = 0.5 + 0.25 * Double(i + 1) / Double(sections.count)
        }
        if drafts.isEmpty, let lastError { throw lastError }
        if !failedSections.isEmpty {
            // Fehlende Abschnitte offline ergänzen statt sie zu verlieren
            let failedPages = Set(failedSections.flatMap { idx in
                sections[idx].components(separatedBy: "[Seite ").dropFirst().compactMap { Int($0.prefix { $0.isNumber }) }
            })
            let local = LocalAnalyzer.analyze(pages: pages.filter { failedPages.contains($0.number) })
            drafts.append(contentsOf: local.map(\.asDraft))
            doc.errorMessage = "\(failedSections.count) von \(sections.count) Abschnitten konnten wegen Verbindungsproblemen nur offline analysiert werden. Tippe auf „Erneut analysieren“, um es noch einmal mit KI zu versuchen."
        }

        // Doppelte Themen zusammenführen
        drafts = mergeByTitle(drafts)
        if sections.count > 1, drafts.count > 3,
           let merge = try? await StudyAI.mergeTopicTitles(drafts.map(\.title)) {
            drafts = applyMerge(merge, to: drafts)
        }

        // Fach zuordnen
        if doc.subjectID == nil, let name = subjectName {
            doc.subjectID = SubjectCatalog.resolve(name: name, emoji: subjectEmoji, in: ctx).id
        }
        doc.summary = summaries.joined(separator: " ")

        // Themen speichern
        var created: [Topic] = []
        for d in drafts {
            let topic = upsertTopic(title: d.title, subjectID: doc.subjectID, documentID: doc.id, ctx: ctx)
            topic.summary = d.summary.isEmpty ? topic.summary : d.summary
            topic.keyTerms = Array(Set(topic.keyTerms + d.keyTerms)).sorted()
            let defs = (topic.definitions + d.definitions).reduce(into: [TermDefinition]()) { acc, def in
                if !acc.contains(where: { $0.term.lowercased() == def.term.lowercased() }) { acc.append(def) }
            }
            topic.definitionsJSON = (try? String(data: JSONEncoder().encode(defs), encoding: .utf8)) ?? "[]"
            topic.examQuestions = Array(Set(topic.examQuestions + d.examQuestions))
            topic.pages = PageFormatter.format(d.pages)
            if let v = d.visual { topic.visualJSON = v.json }
            created.append(topic)
        }
        doc.topicCount = created.count
        try? ctx.save()

        // Quizfragen je Thema
        let chunks = docChunks(doc.id, ctx)
        for (i, topic) in created.enumerated() {
            let context = Retriever.shared.search(topic.title + " " + topic.keyTerms.joined(separator: " "), in: chunks, limit: 5)
                .map { "[Seite \($0.chunk.page)] \($0.chunk.text)" }.joined(separator: "\n\n")
            if let qs = try? await StudyAI.generateQuestions(topic: topic.title, summary: topic.summary,
                                                             context: String(context.prefix(6000)), count: 8) {
                insert(qs, topicID: topic.id, documentID: doc.id, ctx: ctx)
            }
            doc.progress = 0.75 + 0.25 * Double(i + 1) / Double(max(created.count, 1))
            try? ctx.save()
        }
    }

    // MARK: Offline-Analyse

    private func analyzeLocally(doc: StudyDocument, pages: [ExtractedPage], ctx: ModelContext) {
        let topics = LocalAnalyzer.analyze(pages: pages)
        if doc.subjectID == nil {
            doc.subjectID = SubjectCatalog.guess(from: pages.map(\.text).joined(separator: " "), in: ctx)?.id
        }
        let allTerms = topics.flatMap(\.terms)
        var count = 0
        for t in topics {
            let topic = upsertTopic(title: t.title, subjectID: doc.subjectID, documentID: doc.id, ctx: ctx)
            topic.summary = t.summary
            topic.keyTerms = t.terms
            if !t.definitions.isEmpty {
                topic.definitionsJSON = (try? String(data: JSONEncoder().encode(t.definitions), encoding: .utf8)) ?? "[]"
            }
            topic.pages = PageFormatter.format(t.pages)
            if topic.visualJSON == nil { topic.visualJSON = VisualGuesser.guess(title: t.title, text: t.summary)?.json }
            insert(LocalAnalyzer.questions(for: t, allTerms: allTerms), topicID: topic.id, documentID: doc.id, ctx: ctx)
            count += 1
        }
        doc.summary = topics.first?.summary ?? ""
        doc.topicCount = count
    }

    // MARK: Hilfen

    private func upsertTopic(title: String, subjectID: UUID?, documentID: UUID, ctx: ModelContext) -> Topic {
        let all = (try? ctx.fetch(FetchDescriptor<Topic>())) ?? []
        let key = title.lowercased().trimmingCharacters(in: .whitespaces)
        if let existing = all.first(where: { $0.title.lowercased() == key && $0.subjectID == subjectID }) {
            if !existing.belongs(to: documentID) { existing.documentIDs.append(documentID.uuidString) }
            return existing
        }
        let t = Topic(title: title, subjectID: subjectID, documentIDs: [documentID], summary: "")
        ctx.insert(t)
        return t
    }

    func insert(_ drafts: [QuestionDraft], topicID: UUID?, documentID: UUID?, ctx: ModelContext) {
        for d in drafts {
            guard let type = QuestionNormalizer.type(from: d.type) else { continue }
            guard let q = QuestionNormalizer.normalize(d, type: type) else { continue }
            ctx.insert(QuizQuestion(topicID: topicID, documentID: documentID, type: type, prompt: q.prompt,
                                    options: q.options, answer: q.answer, explanation: d.explanation,
                                    sourcePage: d.page, difficulty: d.difficulty))
        }
    }

    private func docChunks(_ id: UUID, _ ctx: ModelContext) -> [DocChunk] {
        (try? ctx.fetch(FetchDescriptor<DocChunk>(predicate: #Predicate { $0.documentID == id }))) ?? []
    }

    private func mergeByTitle(_ drafts: [TopicDraft]) -> [TopicDraft] {
        var out: [TopicDraft] = []
        for d in drafts {
            if let i = out.firstIndex(where: { $0.title.lowercased() == d.title.lowercased() }) {
                out[i].summary += out[i].summary.isEmpty ? d.summary : " " + d.summary
                out[i].keyTerms = Array(Set(out[i].keyTerms + d.keyTerms))
                out[i].definitions += d.definitions
                out[i].pages = Array(Set(out[i].pages + d.pages)).sorted()
                out[i].examQuestions += d.examQuestions
                if out[i].visual == nil { out[i].visual = d.visual }
            } else { out.append(d) }
        }
        return out
    }

    private func applyMerge(_ merge: MergeResult, to drafts: [TopicDraft]) -> [TopicDraft] {
        var used = Set<Int>()
        var out: [TopicDraft] = []
        for g in merge.groups {
            let members = g.members.filter { $0 >= 0 && $0 < drafts.count && !used.contains($0) }
            guard var base = members.first.map({ drafts[$0] }) else { continue }
            members.forEach { used.insert($0) }
            for m in members.dropFirst() {
                let d = drafts[m]
                base.summary += " " + d.summary
                base.keyTerms = Array(Set(base.keyTerms + d.keyTerms))
                base.definitions += d.definitions
                base.pages = Array(Set(base.pages + d.pages)).sorted()
                base.examQuestions += d.examQuestions
                if base.visual == nil { base.visual = d.visual }
            }
            base.title = g.title.isEmpty ? base.title : g.title
            out.append(base)
        }
        // Nicht zugeordnete behalten
        for (i, d) in drafts.enumerated() where !used.contains(i) { out.append(d) }
        return out
    }

    /// Dokument löschen inkl. Datei, Abschnitten, Fragen und verwaister Themen.
    func delete(_ doc: StudyDocument, ctx: ModelContext) {
        let id = doc.id
        let optionalID: UUID? = id
        queue.removeAll { $0 == id }
        FileStore.delete(doc.fileName)
        try? ctx.delete(model: DocChunk.self, where: #Predicate { $0.documentID == id })
        let qs = (try? ctx.fetch(FetchDescriptor<QuizQuestion>(predicate: #Predicate { $0.documentID == optionalID }))) ?? []
        qs.forEach { ctx.delete($0) }
        let topics = (try? ctx.fetch(FetchDescriptor<Topic>())) ?? []
        for t in topics where t.belongs(to: id) {
            t.documentIDs.removeAll { $0 == id.uuidString }
            if t.documentIDs.isEmpty { ctx.delete(t) }
        }
        ctx.delete(doc)
        try? ctx.save()
    }

    /// Erneut analysieren.
    func reanalyze(_ doc: StudyDocument, ctx: ModelContext) {
        let id = doc.id
        let optionalID: UUID? = id
        let qs = (try? ctx.fetch(FetchDescriptor<QuizQuestion>(predicate: #Predicate { $0.documentID == optionalID }))) ?? []
        qs.forEach { ctx.delete($0) }
        // Alte (evtl. aus kaputtem Text entstandene) Themen dieses Dokuments entfernen – sie werden neu erkannt
        let topics = (try? ctx.fetch(FetchDescriptor<Topic>())) ?? []
        for t in topics where t.belongs(to: id) {
            t.documentIDs.removeAll { $0 == id.uuidString }
            if t.documentIDs.isEmpty { LessonStore.delete(t.id); ctx.delete(t) }
        }
        doc.summary = ""
        doc.topicCount = 0
        doc.errorMessage = nil
        doc.status = .queued
        doc.progress = 0
        try? ctx.save()
        enqueue(id)
    }
}

/// Hält eine iOS-Hintergrundaufgabe, damit eine laufende Analyse nicht sofort abbricht.
@MainActor
final class BackgroundTaskBox {
    private var id: UIBackgroundTaskIdentifier = .invalid
    func begin() {
        id = UIApplication.shared.beginBackgroundTask(withName: "Lumio-Analyse") { [weak self] in
            Task { @MainActor in self?.end() }
        }
    }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

// MARK: - Fragen normalisieren

enum QuestionNormalizer {
    static func type(from raw: String) -> QuestionType? {
        let r = raw.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
        switch r {
        case "multiplechoice", "mc", "single", "singlechoice": return .multipleChoice
        case "truefalse", "richtigfalsch", "tf", "boolean": return .trueFalse
        case "freetext", "freitext", "open", "text": return .freeText
        case "cloze", "lückentext", "lueckentext", "fillintheblank", "gap": return .cloze
        case "matching", "zuordnung", "match": return .matching
        case "ordering", "reihenfolge", "order", "sequence": return .ordering
        default: return nil
        }
    }

    static func normalize(_ d: QuestionDraft, type: QuestionType) -> (prompt: String, options: [String], answer: String)? {
        let prompt = d.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return nil }
        var options = d.options.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var answer = d.answer.trimmingCharacters(in: .whitespaces)

        switch type {
        case .multipleChoice:
            guard options.count >= 2 else { return nil }
            // Antwort kann als Buchstabe ("B") kommen
            if !options.contains(answer), answer.count == 1, let idx = "abcdef".firstIndex(of: Character(answer.lowercased())) {
                let i = "abcdef".distance(from: "abcdef".startIndex, to: idx)
                if i < options.count { answer = options[i] }
            }
            if !options.contains(answer) {
                guard let match = options.first(where: { $0.lowercased().contains(answer.lowercased()) && !answer.isEmpty }) else { return nil }
                answer = match
            }
        case .trueFalse:
            options = ["Richtig", "Falsch"]
            let a = answer.lowercased()
            answer = ["richtig", "wahr", "true", "ja", "stimmt"].contains(a) ? "Richtig" : "Falsch"
        case .freeText:
            guard !answer.isEmpty else { return nil }
            options = []
        case .cloze:
            guard !answer.isEmpty else { return nil }
            var p = prompt
            if !p.contains("____") {
                if p.range(of: answer, options: .caseInsensitive) != nil {
                    p = p.replacingOccurrences(of: answer, with: "____", options: .caseInsensitive)
                } else { p += " ____" }
            }
            if !options.isEmpty && !options.contains(answer) { options.append(answer); options.shuffle() }
            return (p, options, answer)
        case .matching:
            let pairs = options.filter { $0.contains("::") }
            guard pairs.count >= 2 else { return nil }
            options = pairs
            answer = ""
        case .ordering:
            guard options.count >= 3 else { return nil }
            answer = ""
        }
        return (prompt, options, answer)
    }
}

enum PageFormatter {
    static func format(_ pages: [Int]) -> String {
        let p = Array(Set(pages)).sorted()
        guard let first = p.first, let last = p.last else { return "" }
        if first == last { return "\(first)" }
        if last - first == p.count - 1 { return "\(first)–\(last)" }
        return p.map { String($0) }.joined(separator: ", ")
    }
}

// MARK: - Fächer

enum SubjectCatalog {
    static let known: [(name: String, emoji: String, color: String, keywords: [String])] = [
        ("Biologie", "🧬", "#34C759", ["zelle", "mitose", "dna", "enzym", "organ", "photosynthese", "genetik", "evolution", "chromosom"]),
        ("Chemie", "⚗️", "#FF9F0A", ["atom", "molekül", "reaktion", "säure", "base", "element", "bindung", "redox", "ion"]),
        ("Physik", "🧲", "#64D2FF", ["kraft", "energie", "geschwindigkeit", "strom", "spannung", "welle", "masse", "beschleunigung"]),
        ("Mathematik", "📐", "#0A84FF", ["funktion", "gleichung", "dreieck", "winkel", "wahrscheinlichkeit", "ableitung", "term", "pythagoras"]),
        ("Geschichte", "🏛", "#BF5AF2", ["krieg", "republik", "jahrhundert", "kaiser", "revolution", "reich", "epoche"]),
        ("Geografie", "🌍", "#30D158", ["klima", "kontinent", "plattentektonik", "vegetation", "stadt", "bevölkerung"]),
        ("Deutsch", "📖", "#FF375F", ["gedicht", "roman", "erörterung", "grammatik", "epik", "lyrik", "drama"]),
        ("Englisch", "🇬🇧", "#5E5CE6", ["the", "tense", "present", "past", "vocabulary"]),
        ("Politik", "⚖️", "#FFD60A", ["demokratie", "wahl", "bundestag", "grundgesetz", "partei"]),
        ("Wirtschaft", "💶", "#AC8E68", ["markt", "unternehmen", "preis", "angebot", "nachfrage", "bank"])
    ]

    static func resolve(name: String, emoji: String?, in ctx: ModelContext) -> Subject {
        let all = (try? ctx.fetch(FetchDescriptor<Subject>())) ?? []
        let clean = name.trimmingCharacters(in: .whitespaces)
        if let existing = all.first(where: { $0.name.lowercased() == clean.lowercased() }) { return existing }
        let k = known.first { $0.name.lowercased() == clean.lowercased() }
        let palette = ["#7C6CFF", "#FF7A9C", "#34C759", "#0A84FF", "#FF9F0A", "#BF5AF2"]
        let s = Subject(name: clean, emoji: k?.emoji ?? emoji ?? "📘", colorHex: k?.color ?? palette[all.count % palette.count])
        ctx.insert(s)
        return s
    }

    static func guess(from text: String, in ctx: ModelContext) -> Subject? {
        let lower = text.lowercased()
        let scored = known.map { k in (k, k.keywords.reduce(0) { $0 + lower.components(separatedBy: $1).count - 1 }) }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 >= 3 else { return nil }
        return resolve(name: best.0.name, emoji: best.0.emoji, in: ctx)
    }
}

/// Wählt ohne KI eine passende Grafik anhand von Schlagwörtern.
enum VisualGuesser {
    static func guess(title: String, text: String) -> VisualSpec? {
        let t = (title + " " + text).lowercased()
        if t.contains("mitose") || t.contains("zellteilung") { return VisualSpec(kind: .mitosis, title: "Mitose") }
        if t.contains("zellaufbau") || t.contains("zellkern") || t.contains("organell") {
            var v = VisualSpec(kind: .cell, title: "Zellaufbau")
            v.variant = t.contains("pflanz") ? "pflanze" : "tier"
            return v
        }
        if t.contains("klimazone") { return VisualSpec(kind: .climateZones, title: "Klimazonen") }
        if t.contains("wasserkreislauf") {
            return VisualSpec(kind: .cycle, title: "Wasserkreislauf", steps: [
                .init(title: "Verdunstung"), .init(title: "Kondensation"), .init(title: "Niederschlag"), .init(title: "Abfluss")
            ])
        }
        if t.contains("wurf") { var v = VisualSpec(kind: .motion, title: "Wurfbewegung"); v.velocity = 15; v.angle = 45; return v }
        if t.contains("parabel") || t.contains("quadratische funktion") {
            var v = VisualSpec(kind: .functionPlot, title: "Normalparabel"); v.expression = "x^2"; v.xMin = -4; v.xMax = 4; return v
        }
        return nil
    }
}
