import Foundation
import SwiftData
import Observation

/// Antwort eines Nutzers – je nach Fragetyp.
enum UserAnswer {
    case choice(String)
    case text(String)
    case matching([String: String])   // Begriff → Erklärung
    case ordering([String])
}

struct AnswerFeedback {
    let correct: Bool
    let correctAnswer: String
    let explanation: String
    let sourceLabel: String?
}

struct QuizConfig {
    var mode: QuizMode
    var topicID: UUID?
    var documentID: UUID?
    var subjectID: UUID?
    var count: Int
    var title: String
}

/// Steuert eine Quizrunde mit adaptiver Schwierigkeit.
@MainActor
@Observable
final class QuizSession {
    let config: QuizConfig
    private(set) var pool: [QuizQuestion] = []
    private(set) var asked: [QuizQuestion] = []
    private(set) var current: QuizQuestion?
    private(set) var feedback: AnswerFeedback?
    private(set) var correctCount = 0
    private(set) var isFinished = false
    private(set) var isGrading = false
    private(set) var isPreparing = false
    private(set) var prepareMessage = ""
    private(set) var targetDifficulty = 2
    /// XP der letzten Antwort (für die kleine „+10 XP“-Einblendung)
    private(set) var lastReward: ProfileStore.Reward?
    private(set) var finishReward: ProfileStore.Reward?
    private var streak = 0
    let startedAt = Date()
    let timeLimit: TimeInterval?
    private var topicResults: [UUID: (correct: Int, total: Int)] = [:]

    nonisolated init(config: QuizConfig) {
        self.config = config
        self.timeLimit = config.mode == .exam ? Double(config.count) * 120 : nil
    }

    var total: Int { min(config.count, asked.count + pool.count + (current == nil ? 0 : 1)) }
    var progress: Double { Double(asked.count) / Double(max(config.count, 1)) }
    var questionNumber: Int { asked.count + (feedback == nil ? 1 : 0) }

    // MARK: Vorbereitung

    /// Stellt jede Runde NEU zusammen:
    /// - mit KI-Schlüssel: frische Fragen aus zufällig gewählten Abschnitten der Unterlagen, mit eigenen Beispielen
    ///   und Rechenaufgaben; bereits gestellte Fragen werden der KI als „nicht wiederholen“ mitgegeben,
    /// - ohne KI: neue, zufällig gemischte Fragen direkt aus den Unterlagen,
    /// - dazu höchstens ein paar früher falsch beantwortete Fragen zur Wiederholung.
    func prepare(ctx: ModelContext) async {
        isPreparing = true
        defer { isPreparing = false }
        let all = (try? ctx.fetch(FetchDescriptor<QuizQuestion>())) ?? []
        let topics = (try? ctx.fetch(FetchDescriptor<Topic>())) ?? []
        let allTerms = Array(Set(topics.flatMap(\.keyTerms)))

        // Welche Themen gehören zu dieser Runde?
        var scope: [Topic]
        switch config.mode {
        case .topic:
            scope = topics.filter { $0.id == config.topicID }
        case .document:
            scope = topics.filter { t in config.documentID.map { t.belongs(to: $0) } ?? false }
        case .exam:
            if let d = config.documentID { scope = topics.filter { $0.belongs(to: d) } }
            else if let s = config.subjectID { scope = topics.filter { $0.subjectID == s } }
            else { scope = topics }
        case .weaknesses:
            scope = topics.filter { t in t.mastery < 0.6 && all.contains { $0.topicID == t.id && $0.timesWrong > 0 } }
                .sorted { $0.mastery < $1.mastery }
            if scope.isEmpty { scope = topics.sorted { $0.mastery < $1.mastery } }
        case .quick:
            scope = topics.sorted { a, b in a.isDue != b.isDue ? a.isDue : a.mastery < b.mastery }
        }
        let scopeIDs = Set(scope.map(\.id))
        let inScope = all.filter { q in (q.topicID.map { scopeIDs.contains($0) } ?? false) ||
            (config.mode == .document && q.documentID == config.documentID) }

        // Wiederholung: früher falsch beantwortete Fragen (nicht aus der letzten Stunde)
        let recentCutoff = Date().addingTimeInterval(-3600)
        let repeats = inScope.filter { $0.timesWrong > 0 && ($0.lastAsked ?? .distantPast) < recentCutoff }
            .sorted { $0.errorRate > $1.errorRate }
        let repeatCount = config.mode == .weaknesses ? config.count / 2 : min(2, config.count / 4)
        var picked: [QuizQuestion] = Array(repeats.prefix(repeatCount))
        let freshNeeded = config.count - picked.count

        // Frische Fragen erzeugen – auf mehrere Themen verteilt
        let topicsForFresh = Array((config.mode == .topic ? scope : scope.shuffled()).prefix(config.mode == .exam ? 4 : 3))
        var fresh: [QuizQuestion] = []
        if !topicsForFresh.isEmpty && freshNeeded > 0 {
            let per = Int((Double(freshNeeded) / Double(topicsForFresh.count)).rounded(.up))
            for t in topicsForFresh where fresh.count < freshNeeded {
                let before = Set(((try? ctx.fetch(FetchDescriptor<QuizQuestion>())) ?? []).map(\.id))
                var drafts: [QuestionDraft] = []
                if AppSettings.shared.hasAIKey {
                    prepareMessage = "Erstelle neue Fragen zu \(t.title) …"
                    let avoid = all.filter { $0.topicID == t.id }.sorted { ($0.lastAsked ?? $0.createdAt) > ($1.lastAsked ?? $1.createdAt) }.map(\.prompt)
                    let focus: String? = config.mode == .weaknesses
                        ? "Übe gezielt die Wissenslücken hinter diesen falsch beantworteten Fragen: " + repeats.filter { $0.topicID == t.id }.prefix(4).map(\.prompt).joined(separator: " | ")
                        : nil
                    drafts = (try? await StudyAI.generateQuestions(
                        topic: t.title, summary: t.summary,
                        context: Self.context(for: t, ctx: ctx, limit: 6, random: true),
                        count: per + 1, focus: focus,
                        difficulty: config.mode == .weaknesses ? 1 : nil, avoid: Array(avoid.prefix(40)))) ?? []
                }
                if drafts.isEmpty {
                    prepareMessage = "Stelle neue Fragen zusammen …"
                    drafts = LocalQuestionFactory.questions(for: t, ctx: ctx, count: per + 1, allTerms: allTerms)
                }
                let docID = t.documentIDs.first.flatMap(UUID.init(uuidString:))
                ProcessingService.shared.insert(drafts, topicID: t.id, documentID: docID, ctx: ctx)
                try? ctx.save()
                let created = ((try? ctx.fetch(FetchDescriptor<QuizQuestion>())) ?? []).filter { !before.contains($0.id) }
                fresh.append(contentsOf: created.shuffled().prefix(per))
            }
        }
        picked += fresh

        // Reicht es noch nicht (z. B. kaum Text)? → gespeicherte Fragen, die am längsten nicht dran waren
        if picked.count < config.count {
            let have = Set(picked.map(\.id))
            let rest = inScope.filter { !have.contains($0.id) }
                .sorted { ($0.lastAsked ?? .distantPast) < ($1.lastAsked ?? .distantPast) }
            picked += rest.prefix(config.count - picked.count)
        }
        if config.mode == .quick { picked = picked.filter { $0.type != .freeText || AppSettings.shared.hasAIKey } }

        var seen = Set<UUID>()
        var seenPrompts = Set<String>()
        pool = picked.filter { seen.insert($0.id).inserted && seenPrompts.insert(Self.normalized($0.prompt)).inserted }
        pool.shuffle()
        prepareMessage = ""
        next()
    }

    /// Auszüge aus den Unterlagen zu einem Thema. Mit `random` wird jedes Mal ein anderer Teil gewählt,
    /// damit neue Fragen auch andere Inhalte abdecken.
    static func context(for topic: Topic, ctx: ModelContext, limit: Int = 5, random: Bool = false) -> String {
        let ids = Set(topic.documentIDs.compactMap(UUID.init(uuidString:)))
        let chunks = ((try? ctx.fetch(FetchDescriptor<DocChunk>())) ?? []).filter { ids.contains($0.documentID) }
        var hits = Retriever.shared.search(topic.title + " " + topic.keyTerms.joined(separator: " "), in: chunks,
                                           limit: random ? limit * 3 : limit)
        if random { hits = Array(hits.shuffled().prefix(limit)).sorted { $0.chunk.page < $1.chunk.page } }
        return hits.map { "[Seite \($0.chunk.page)] \($0.chunk.text)" }.joined(separator: "\n\n")
            .prefix(7000).description
    }

    // MARK: Ablauf

    /// Wählt die nächste Frage passend zur aktuellen Ziel-Schwierigkeit (adaptiv).
    func next() {
        feedback = nil
        guard asked.count < config.count, !pool.isEmpty else {
            current = nil
            isFinished = true
            return
        }
        if config.mode == .exam {
            current = pool.removeFirst()
            return
        }
        let index = pool.indices.min { a, b in
            abs(pool[a].difficulty - targetDifficulty) < abs(pool[b].difficulty - targetDifficulty)
        } ?? 0
        current = pool.remove(at: index)
    }

    func submit(_ answer: UserAnswer, ctx: ModelContext) async {
        guard let q = current, feedback == nil else { return }
        isGrading = true
        defer { isGrading = false }

        var correct = false
        var explanation = q.explanation
        let correctText: String

        switch (q.type, answer) {
        case (.multipleChoice, .choice(let c)), (.trueFalse, .choice(let c)):
            correct = Self.normalized(c) == Self.normalized(q.answer)
            correctText = q.answer
        case (.cloze, .choice(let c)), (.cloze, .text(let c)):
            correct = Self.fuzzyEqual(c, q.answer)
            correctText = q.answer
        case (.freeText, .text(let t)):
            correctText = q.answer
            if AppSettings.shared.hasAIKey, let grade = try? await StudyAI.grade(question: q.prompt, modelAnswer: q.answer, userAnswer: t) {
                correct = grade.correct
                if !grade.feedback.isEmpty { explanation = grade.feedback + (q.explanation.isEmpty ? "" : "\n\n" + q.explanation) }
            } else if let ref = Self.number(in: q.answer), let given = Self.number(in: t) {
                // Rechenaufgabe: Ergebnis zählt (kleine Rundungsabweichung erlaubt)
                correct = Self.numbersMatch(given, ref)
            } else {
                correct = Self.keywordOverlap(t, q.answer) >= 0.5
            }
        case (.matching, .matching(let map)):
            let pairs = q.options.map { $0.components(separatedBy: "::") }.filter { $0.count == 2 }
            correct = pairs.allSatisfy { map[$0[0]] == $0[1] }
            correctText = pairs.map { "\($0[0]) → \($0[1])" }.joined(separator: "\n")
        case (.ordering, .ordering(let order)):
            correct = order == q.options
            correctText = q.options.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        default:
            correctText = q.answer
        }

        if correct { correctCount += 1; streak += 1 } else { streak = 0 }
        lastReward = ProfileStore.shared.recordAnswer(correct: correct, difficulty: q.difficulty, streak: streak)
        // Adaptive Schwierigkeit
        if streak >= 2 { targetDifficulty = min(3, targetDifficulty + 1); streak = 0 }
        if !correct { targetDifficulty = max(1, targetDifficulty - 1) }

        if let tid = q.topicID {
            var r = topicResults[tid] ?? (0, 0)
            r.total += 1
            if correct { r.correct += 1 }
            topicResults[tid] = r
        }
        LearningEngine.recordAnswer(question: q, correct: correct, ctx: ctx)
        asked.append(q)

        var source: String?
        if let page = q.sourcePage, let docID = q.documentID {
            var d = FetchDescriptor<StudyDocument>(predicate: #Predicate { $0.id == docID })
            d.fetchLimit = 1
            if let doc = try? ctx.fetch(d).first { source = "\(doc.title) · S. \(page)" }
        }
        feedback = AnswerFeedback(correct: correct, correctAnswer: correctText, explanation: explanation, sourceLabel: source)
        try? ctx.save()
    }

    func finish(ctx: ModelContext) {
        guard !asked.isEmpty else { return }
        // Spaced Repetition je Thema aktualisieren
        let topics = (try? ctx.fetch(FetchDescriptor<Topic>())) ?? []
        for (tid, r) in topicResults {
            if let t = topics.first(where: { $0.id == tid }) {
                LearningEngine.review(t, quality: LearningEngine.quality(forCorrectRate: Double(r.correct) / Double(max(r.total, 1))))
            }
        }
        let duration = Date().timeIntervalSince(startedAt)
        ctx.insert(QuizResult(mode: config.mode, title: config.title, total: asked.count, correct: correctCount,
                              durationSeconds: duration, subjectID: config.subjectID))
        LearningEngine.addStudyTime(seconds: duration, ctx: ctx)
        try? ctx.save()
        finishReward = ProfileStore.shared.recordQuiz(correct: correctCount, total: asked.count, exam: config.mode == .exam)
        isFinished = true
    }

    var score: Double { asked.isEmpty ? 0 : Double(correctCount) / Double(asked.count) }

    // MARK: Vergleich

    static func normalized(_ s: String) -> String {
        s.lowercased().folding(options: [.diacriticInsensitive], locale: Locale(identifier: "de_DE"))
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    /// Liest eine Zahl aus einer Antwort – auch deutsch geschrieben („1.234,50 €“, „12,5 %“).
    static func number(in text: String) -> Double? {
        guard let r = text.range(of: #"-?\d[\d.\s]*(,\d+)?|-?\d+\.\d+"#, options: .regularExpression) else { return nil }
        var raw = String(text[r]).replacingOccurrences(of: " ", with: "")
        if raw.contains(",") {
            raw = raw.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        } else if raw.filter({ $0 == "." }).count > 1 || raw.range(of: #"\.\d{3}$"#, options: .regularExpression) != nil {
            raw = raw.replacingOccurrences(of: ".", with: "")   // Tausenderpunkte
        }
        return Double(raw)
    }

    static func numbersMatch(_ a: Double, _ b: Double) -> Bool {
        abs(a - b) <= max(0.011, abs(b) * 0.005)
    }

    static func fuzzyEqual(_ a: String, _ b: String) -> Bool {
        let x = normalized(a), y = normalized(b)
        if x == y { return true }
        if let na = number(in: a), let nb = number(in: b), numbersMatch(na, nb) { return true }
        let allowed = y.count <= 4 ? 0 : (y.count <= 8 ? 1 : 2)
        return levenshtein(x, y) <= allowed
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }

    static func keywordOverlap(_ answer: String, _ reference: String) -> Double {
        let ref = Set(Retriever.terms(reference))
        guard !ref.isEmpty else { return 0 }
        let given = Set(Retriever.terms(answer))
        return Double(ref.intersection(given).count) / Double(ref.count)
    }
}
