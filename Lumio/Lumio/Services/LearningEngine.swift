import Foundation
import SwiftData

/// Spaced Repetition (SM-2), Lernstand, Lernserie, Empfehlungen und Lernplan.
enum LearningEngine {

    // MARK: SM-2

    /// quality: 0 (gar nicht gewusst) … 5 (perfekt)
    static func review(_ topic: Topic, quality: Int) {
        let q = Double(max(0, min(5, quality)))
        if quality < 3 {
            topic.repetitions = 0
            topic.intervalDays = quality == 0 ? 0.25 : 1   // schlecht beherrscht → bald wieder
        } else {
            topic.repetitions += 1
            switch topic.repetitions {
            case 1: topic.intervalDays = 1
            case 2: topic.intervalDays = 3
            default: topic.intervalDays = (topic.intervalDays * topic.easiness).rounded()
            }
        }
        topic.easiness = max(1.3, topic.easiness + (0.1 - (5 - q) * (0.08 + (5 - q) * 0.02)))
        topic.lastReviewed = .now
        topic.dueDate = Date.now.addingTimeInterval(topic.intervalDays * 86_400)
        topic.timesStudied += 1
        // Lernstand als gleitender Mittelwert
        topic.mastery = min(1, max(0, topic.mastery * 0.6 + (q / 5) * 0.4))
    }

    /// Wandelt die Trefferquote einer Quizrunde in eine SM-2-Qualität um.
    static func quality(forCorrectRate rate: Double) -> Int {
        switch rate {
        case 0.95...: return 5
        case 0.8..<0.95: return 4
        case 0.6..<0.8: return 3
        case 0.4..<0.6: return 2
        case 0.2..<0.4: return 1
        default: return 0
        }
    }

    // MARK: Tagesstatistik

    @MainActor
    static func today(_ ctx: ModelContext) -> StudyDay {
        let start = Calendar.current.startOfDay(for: .now)
        var d = FetchDescriptor<StudyDay>(predicate: #Predicate { $0.day == start })
        d.fetchLimit = 1
        if let existing = try? ctx.fetch(d).first { return existing }
        let new = StudyDay(day: start)
        ctx.insert(new)
        return new
    }

    @MainActor
    static func addStudyTime(seconds: Double, ctx: ModelContext) {
        guard seconds > 5 else { return }
        let day = today(ctx)
        day.minutes += min(seconds, 3600) / 60
        try? ctx.save()
    }

    @MainActor
    static func recordAnswer(question: QuizQuestion, correct: Bool, ctx: ModelContext) {
        question.timesAsked += 1
        if !correct { question.timesWrong += 1 }
        question.lastAsked = .now
        ctx.insert(AnswerLog(questionID: question.id, topicID: question.topicID, correct: correct))
        let day = today(ctx)
        day.questionsAnswered += 1
        if correct { day.correctAnswers += 1 }
    }

    static func streak(days: [StudyDay]) -> Int {
        let active = Set(days.filter { $0.minutes >= 1 || $0.questionsAnswered > 0 }.map { Calendar.current.startOfDay(for: $0.day) })
        var count = 0
        var cursor = Calendar.current.startOfDay(for: .now)
        if !active.contains(cursor) { cursor = Calendar.current.date(byAdding: .day, value: -1, to: cursor)! }
        while active.contains(cursor) {
            count += 1
            cursor = Calendar.current.date(byAdding: .day, value: -1, to: cursor)!
        }
        return count
    }

    // MARK: Empfehlungen

    struct Recommendation: Identifiable {
        let id = UUID()
        let topic: Topic
        let message: String
        let minutes: Int
    }

    static func weakness(of topic: Topic, logs: [AnswerLog]) -> Double {
        let own = logs.filter { $0.topicID == topic.id }.suffix(20)
        let errorRate = own.isEmpty ? 0.5 : Double(own.filter { !$0.correct }.count) / Double(own.count)
        return errorRate * 0.6 + (1 - topic.mastery) * 0.4
    }

    static func recommendations(topics: [Topic], logs: [AnswerLog], limit: Int = 3) -> [Recommendation] {
        guard !topics.isEmpty else { return [] }
        let scored = topics.map { t -> (Topic, Double) in
            var s = weakness(of: t, logs: logs)
            if t.isDue { s += 0.25 }
            if t.timesStudied == 0 { s += 0.1 }
            return (t, s)
        }.sorted { $0.1 > $1.1 }

        return scored.prefix(limit).map { t, s in
            let wrongs = logs.filter { $0.topicID == t.id && !$0.correct }.count
            let minutes = s > 0.7 ? 15 : (s > 0.45 ? 10 : 5)
            let msg: String
            if wrongs >= 2 {
                msg = "Du hast bei \(t.title) noch Schwierigkeiten. Möchtest du heute \(minutes) Minuten dafür lernen?"
            } else if t.timesStudied == 0 {
                msg = "\(t.title) ist neu. Starte mit einer kurzen \(minutes)-Minuten-Einheit."
            } else if t.isDue {
                msg = "\(t.title) ist zur Wiederholung fällig – \(minutes) Minuten reichen."
            } else {
                msg = "Festige \(t.title) mit \(minutes) Minuten Quiz."
            }
            return Recommendation(topic: t, message: msg, minutes: minutes)
        }
    }

    // MARK: Lernplan

    struct PlanDay: Identifiable {
        let id = UUID()
        let date: Date
        var topics: [Topic]
    }

    /// Verteilt fällige und offene Themen auf die nächsten Tage (max. 3 pro Tag).
    static func plan(topics: [Topic], days: Int = 7, perDay: Int = 3, examDate: Date? = nil) -> [PlanDay] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: .now)
        var plan = (0..<days).map { PlanDay(date: cal.date(byAdding: .day, value: $0, to: start)!, topics: []) }
        let sorted = topics.sorted { a, b in
            if a.dueDate != b.dueDate { return a.dueDate < b.dueDate }
            return a.mastery < b.mastery
        }
        for t in sorted {
            let dueIndex = max(0, cal.dateComponents([.day], from: start, to: cal.startOfDay(for: t.dueDate)).day ?? 0)
            var i = min(dueIndex, days - 1)
            // Nicht gelernte Themen früher einplanen
            if !t.isLearned && t.timesStudied == 0 { i = 0 }
            while i < days && plan[i].topics.count >= perDay { i += 1 }
            if i < days { plan[i].topics.append(t) }
        }
        return plan
    }

    // MARK: Note

    static func germanGrade(_ score: Double) -> String {
        switch score {
        case 0.92...: return "1"
        case 0.81..<0.92: return "2"
        case 0.67..<0.81: return "3"
        case 0.50..<0.67: return "4"
        case 0.30..<0.50: return "5"
        default: return "6"
        }
    }
}
