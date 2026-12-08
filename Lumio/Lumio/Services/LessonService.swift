import Foundation
import SwiftData

// MARK: - Lektion (Thema Schritt für Schritt)

struct LessonCheck: Codable, Hashable {
    var question: String
    var options: [String]
    var answer: String
    var explanation: String

    enum CodingKeys: String, CodingKey { case question, options, answer, explanation }
    init(question: String, options: [String], answer: String, explanation: String) {
        self.question = question; self.options = options; self.answer = answer; self.explanation = explanation
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        question = (try? c.decode(String.self, forKey: .question)) ?? ""
        options = (try? c.decode([String].self, forKey: .options)) ?? []
        answer = (try? c.decode(String.self, forKey: .answer)) ?? ""
        explanation = (try? c.decode(String.self, forKey: .explanation)) ?? ""
    }
    var isValid: Bool { !question.isEmpty && options.count >= 2 && options.contains(answer) }
}

struct LessonStep: Codable, Hashable {
    var title: String
    var explanation: String
    var example: String?
    var rule: String?
    var check: LessonCheck?

    enum CodingKeys: String, CodingKey { case title, explanation, example, rule, check }
    init(title: String, explanation: String, example: String? = nil, rule: String? = nil, check: LessonCheck? = nil) {
        self.title = title; self.explanation = explanation; self.example = example; self.rule = rule; self.check = check
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? "Schritt"
        explanation = (try? c.decode(String.self, forKey: .explanation)) ?? ""
        example = try? c.decodeIfPresent(String.self, forKey: .example)
        rule = try? c.decodeIfPresent(String.self, forKey: .rule)
        let ch = try? c.decodeIfPresent(LessonCheck.self, forKey: .check)
        check = (ch?.isValid ?? false) ? ch : nil
    }
}

struct Lesson: Codable, Hashable {
    var intro: String
    var steps: [LessonStep]
    var recap: String
    var madeWithAI: Bool = false

    enum CodingKeys: String, CodingKey { case intro, steps, recap, madeWithAI }
    init(intro: String, steps: [LessonStep], recap: String, madeWithAI: Bool) {
        self.intro = intro; self.steps = steps; self.recap = recap; self.madeWithAI = madeWithAI
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        intro = (try? c.decode(String.self, forKey: .intro)) ?? ""
        steps = ((try? c.decode([LessonStep].self, forKey: .steps)) ?? []).filter { !$0.explanation.isEmpty }
        recap = (try? c.decode(String.self, forKey: .recap)) ?? ""
        madeWithAI = (try? c.decode(Bool.self, forKey: .madeWithAI)) ?? true
    }
}

/// Speichert Lektionen als Dateien (keine Datenbank-Migration nötig) und merkt sich, welche Themen schon durchgearbeitet wurden.
enum LessonStore {
    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Lessons", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }
    private static func url(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

    static func load(_ topicID: UUID) -> Lesson? {
        guard let data = try? Data(contentsOf: url(topicID)) else { return nil }
        return try? JSONDecoder().decode(Lesson.self, from: data)
    }
    static func save(_ lesson: Lesson, for topicID: UUID) {
        if let data = try? JSONEncoder().encode(lesson) { try? data.write(to: url(topicID), options: .atomic) }
    }
    static func delete(_ topicID: UUID) { try? FileManager.default.removeItem(at: url(topicID)) }

    private static let completedKey = "completedLessons"
    static func isCompleted(_ topicID: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: completedKey) ?? []).contains(topicID.uuidString)
    }
    static func markCompleted(_ topicID: UUID) {
        var all = UserDefaults.standard.stringArray(forKey: completedKey) ?? []
        if !all.contains(topicID.uuidString) { all.append(topicID.uuidString) }
        UserDefaults.standard.set(all, forKey: completedKey)
    }
}

enum LessonBuilder {
    /// Holt eine Lektion: gespeichert → KI → offline aus den Unterlagen.
    @MainActor
    static func lesson(for topic: Topic, ctx: ModelContext, forceNew: Bool = false) async -> Lesson {
        if !forceNew, let saved = LessonStore.load(topic.id) { return saved }
        let context = QuizSession.context(for: topic, ctx: ctx, limit: 8, random: forceNew)
        if AppSettings.shared.hasAIKey,
           let ai = try? await StudyAI.generateLesson(topic: topic.title, summary: topic.summary, context: context),
           !ai.steps.isEmpty {
            var l = ai
            l.madeWithAI = true
            LessonStore.save(l, for: topic.id)
            return l
        }
        let offline = offlineLesson(for: topic, ctx: ctx)
        LessonStore.save(offline, for: topic.id)
        return offline
    }

    /// Ohne KI: Lektion aus Definitionen und Originalsätzen, jeder Schritt mit kleiner Verständnisfrage.
    @MainActor
    static func offlineLesson(for topic: Topic, ctx: ModelContext) -> Lesson {
        let sentences = LocalQuestionFactory.sentences(for: topic, ctx: ctx)
        var defs = topic.definitions
        if defs.isEmpty {
            defs = LocalAnalyzer.definitions(in: sentences.map { $0.text }, terms: topic.keyTerms)
        }
        let allTerms = Array(Set(topic.keyTerms + defs.map(\.term)))
        var steps: [LessonStep] = []
        for d in defs.prefix(6) {
            let more = sentences.map { $0.text }.filter { $0.contains(d.term) && $0 != d.definition }.prefix(2)
            let distractors = allTerms.filter { $0 != d.term }.shuffled().prefix(3)
            var check: LessonCheck?
            if distractors.count >= 2 {
                let blank = d.definition.replacingOccurrences(of: d.term, with: "____")
                let question = blank == d.definition ? "Welcher Begriff wird hier beschrieben?\n„\(d.definition)“" : "Welcher Begriff gehört in die Lücke?\n„\(blank)“"
                check = LessonCheck(question: question, options: ([d.term] + distractors).shuffled(), answer: d.term,
                                    explanation: "Richtig ist „\(d.term)“.")
            }
            steps.append(LessonStep(title: d.term, explanation: d.definition,
                                    example: more.isEmpty ? nil : "Aus deinen Unterlagen: " + more.joined(separator: " "),
                                    rule: nil, check: check))
        }
        if steps.isEmpty {
            steps = [LessonStep(title: topic.title, explanation: topic.summary.isEmpty ? "Zu diesem Thema wurde noch kein Text erkannt." : topic.summary)]
        }
        let recap = allTerms.prefix(6).map { "• \($0)" }.joined(separator: "\n")
        return Lesson(intro: topic.summary.isEmpty ? "In dieser Einheit gehst du die wichtigsten Begriffe zu \(topic.title) Schritt für Schritt durch." : String(topic.summary.prefix(400)),
                      steps: steps, recap: recap, madeWithAI: false)
    }
}
