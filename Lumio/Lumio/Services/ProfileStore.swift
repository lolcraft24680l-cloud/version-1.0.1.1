import Foundation
import Observation

/// Profil, Punkte (XP), Level und Abzeichen. Liegt als JSON in den UserDefaults –
/// unabhängig von der Datenbank, damit Updates nie Lernstände gefährden.
@Observable
final class ProfileStore {
    static let shared = ProfileStore()

    struct Level: Equatable {
        let number: Int
        let title: String
        let emoji: String
        let minXP: Int
        let nextXP: Int?
    }

    enum Badge: String, CaseIterable, Codable, Identifiable {
        case firstAnswer, firstQuiz, perfectQuiz, combo5, answers100, answers500,
             firstLesson, lessons10, streak3, streak7, examTop, cards50
        var id: String { rawValue }
        var emoji: String {
            switch self {
            case .firstAnswer: return "🐣"
            case .firstQuiz: return "🎯"
            case .perfectQuiz: return "⭐️"
            case .combo5: return "⚡️"
            case .answers100: return "💯"
            case .answers500: return "🧠"
            case .firstLesson: return "🎓"
            case .lessons10: return "📚"
            case .streak3: return "🔥"
            case .streak7: return "🌟"
            case .examTop: return "🏅"
            case .cards50: return "🗂️"
            }
        }
        var title: String {
            switch self {
            case .firstAnswer: return "Erste Antwort"
            case .firstQuiz: return "Erstes Quiz"
            case .perfectQuiz: return "Fehlerfrei"
            case .combo5: return "5er-Serie"
            case .answers100: return "100 Antworten"
            case .answers500: return "500 Antworten"
            case .firstLesson: return "Erste Lektion"
            case .lessons10: return "10 Lektionen"
            case .streak3: return "3 Tage am Stück"
            case .streak7: return "7 Tage am Stück"
            case .examTop: return "Prüfung mit 1 oder 2"
            case .cards50: return "50 Karteikarten"
            }
        }
        var hint: String {
            switch self {
            case .firstAnswer: return "Beantworte deine erste Frage."
            case .firstQuiz: return "Schließe ein Quiz ab."
            case .perfectQuiz: return "Ein Quiz ohne Fehler (mind. 5 Fragen)."
            case .combo5: return "5 richtige Antworten hintereinander."
            case .answers100: return "Beantworte 100 Fragen."
            case .answers500: return "Beantworte 500 Fragen."
            case .firstLesson: return "Arbeite eine Lektion komplett durch."
            case .lessons10: return "Schließe 10 Lektionen ab."
            case .streak3: return "Lerne an 3 Tagen in Folge."
            case .streak7: return "Lerne an 7 Tagen in Folge."
            case .examTop: return "Bestehe eine Prüfungssimulation mit Note 1 oder 2."
            case .cards50: return "Lerne 50 Karteikarten."
            }
        }
    }

    struct Reward: Equatable {
        var xp: Int
        var levelUp: Level?
        var badges: [Badge]
    }

    struct ProfileData: Codable {
        var avatar = "🦊"
        var xp = 0
        var answers = 0
        var correct = 0
        var quizzes = 0
        var perfectQuizzes = 0
        var lessons = 0
        var cards = 0
        var badges: [Badge] = []
        var createdAt = Date()
    }

    private(set) var data: ProfileData
    /// Wird gesetzt, wenn ein neues Level oder Abzeichen erreicht wurde – die App zeigt dann eine Einblendung.
    var celebration: Reward?

    private let key = "profile.v1"

    private init() {
        if let raw = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(ProfileData.self, from: raw) {
            data = decoded
        } else {
            data = ProfileData()
        }
    }

    private func persist() {
        if let raw = try? JSONEncoder().encode(data) { UserDefaults.standard.set(raw, forKey: key) }
    }

    // MARK: Level

    static let table: [(xp: Int, title: String, emoji: String)] = [
        (0, "Neuling", "🌱"), (100, "Einsteiger", "📘"), (250, "Fleißig", "✏️"), (500, "Denker", "🧠"),
        (900, "Kluger Kopf", "💡"), (1400, "Überflieger", "🚀"), (2100, "Profi", "🏅"), (3000, "Champion", "🏆"),
        (4200, "Meister", "💎"), (6000, "Legende", "👑")
    ]

    static func level(for xp: Int) -> Level {
        var idx = 0
        for (i, row) in table.enumerated() where xp >= row.xp { idx = i }
        if idx == table.count - 1 {
            // Nach „Legende“ geht es alle 2000 XP weiter
            let extra = (xp - table[idx].xp) / 2000
            let minXP = table[idx].xp + extra * 2000
            return Level(number: table.count + extra, title: extra == 0 ? "Legende" : "Legende \(extra + 1)",
                         emoji: "👑", minXP: minXP, nextXP: minXP + 2000)
        }
        return Level(number: idx + 1, title: table[idx].title, emoji: table[idx].emoji,
                     minXP: table[idx].xp, nextXP: table[idx + 1].xp)
    }

    var level: Level { Self.level(for: data.xp) }
    var levelProgress: Double {
        let l = level
        guard let next = l.nextXP else { return 1 }
        return Double(data.xp - l.minXP) / Double(max(1, next - l.minXP))
    }
    var accuracy: Double { data.answers == 0 ? 0 : Double(data.correct) / Double(data.answers) }

    // MARK: Profil bearbeiten

    func setAvatar(_ emoji: String) { data.avatar = emoji; persist() }

    // MARK: Punkte vergeben

    @discardableResult
    private func give(_ xp: Int, badges new: [Badge] = []) -> Reward {
        let before = level
        data.xp += xp
        let unlocked = new.filter { !data.badges.contains($0) }
        data.badges += unlocked
        persist()
        let after = level
        let reward = Reward(xp: xp, levelUp: after.number > before.number ? after : nil, badges: unlocked)
        if reward.levelUp != nil || !unlocked.isEmpty { celebration = reward }
        return reward
    }

    func recordAnswer(correct: Bool, difficulty: Int, streak: Int) -> Reward {
        data.answers += 1
        if correct { data.correct += 1 }
        var xp = correct ? 10 + (max(1, difficulty) - 1) * 3 : 2
        if correct && streak > 0 && streak % 5 == 0 { xp += 10 }
        var b: [Badge] = [.firstAnswer]
        if correct && streak >= 5 { b.append(.combo5) }
        if data.answers >= 100 { b.append(.answers100) }
        if data.answers >= 500 { b.append(.answers500) }
        return give(xp, badges: b)
    }

    func recordQuiz(correct: Int, total: Int, exam: Bool) -> Reward {
        guard total > 0 else { return Reward(xp: 0, levelUp: nil, badges: []) }
        data.quizzes += 1
        var xp = 20
        var b: [Badge] = [.firstQuiz]
        if correct == total && total >= 5 { xp += 30; data.perfectQuizzes += 1; b.append(.perfectQuiz) }
        let rate = Double(correct) / Double(total)
        if exam && rate >= 0.81 { xp += 40; b.append(.examTop) }
        return give(xp, badges: b)
    }

    func recordLesson() -> Reward {
        data.lessons += 1
        var b: [Badge] = [.firstLesson]
        if data.lessons >= 10 { b.append(.lessons10) }
        return give(50, badges: b)
    }

    func recordLessonCheck(correct: Bool) { if correct { give(5) } }

    func recordCard() {
        data.cards += 1
        give(1, badges: data.cards >= 50 ? [.cards50] : [])
    }

    func updateStreak(_ days: Int) {
        var b: [Badge] = []
        if days >= 3 { b.append(.streak3) }
        if days >= 7 { b.append(.streak7) }
        let new = b.filter { !data.badges.contains($0) }
        if !new.isEmpty { give(25 * new.count, badges: new) }
    }
}
