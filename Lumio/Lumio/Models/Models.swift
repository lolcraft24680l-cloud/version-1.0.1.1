import Foundation
import SwiftData

// MARK: - Enums (als Rohwerte gespeichert, damit SwiftData-Migrationen einfach bleiben)

enum DocumentStatus: String, Codable, CaseIterable {
    case queued, extracting, ocr, analyzing, ready, failed

    var label: String {
        switch self {
        case .queued: return "In Warteschlange"
        case .extracting: return "Text wird gelesen"
        case .ocr: return "Texterkennung"
        case .analyzing: return "Wird analysiert"
        case .ready: return "Analysiert"
        case .failed: return "Fehler"
        }
    }
    var isWorking: Bool { ![.ready, .failed].contains(self) }
}

enum DocumentKind: String, Codable {
    case pdf, image, text
}

enum QuestionType: String, Codable, CaseIterable {
    case multipleChoice, trueFalse, freeText, cloze, matching, ordering

    var label: String {
        switch self {
        case .multipleChoice: return "Multiple Choice"
        case .trueFalse: return "Richtig oder falsch"
        case .freeText: return "Freitext"
        case .cloze: return "Lückentext"
        case .matching: return "Zuordnung"
        case .ordering: return "Reihenfolge"
        }
    }
}

enum QuizMode: String, Codable, CaseIterable, Identifiable {
    case topic, document, exam, weaknesses, quick
    var id: String { rawValue }

    var title: String {
        switch self {
        case .topic: return "Themenquiz"
        case .document: return "Dokumentquiz"
        case .exam: return "Prüfungssimulation"
        case .weaknesses: return "Schwächen trainieren"
        case .quick: return "Schnelllernen"
        }
    }
    var subtitle: String {
        switch self {
        case .topic: return "Fragen zu einem gewählten Thema"
        case .document: return "Der gesamte Inhalt eines Dokuments"
        case .exam: return "Gemischte Fragen mit Zeitlimit und Note am Ende"
        case .weaknesses: return "Gezielt, was du oft falsch hast"
        case .quick: return "7 kurze Fragen quer durch alle Themen"
        }
    }
    var symbol: String {
        switch self {
        case .topic: return "square.stack.3d.up"
        case .document: return "doc.text"
        case .exam: return "graduationcap"
        case .weaknesses: return "target"
        case .quick: return "bolt"
        }
    }
}

enum ChatRole: String, Codable { case user, assistant }

// MARK: - Fach

@Model
final class Subject {
    @Attribute(.unique) var id: UUID
    var name: String
    var emoji: String
    var colorHex: String
    var createdAt: Date

    init(id: UUID = UUID(), name: String, emoji: String = "📘", colorHex: String = "#7C6CFF", createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.colorHex = colorHex
        self.createdAt = createdAt
    }
}

// MARK: - Dokument

@Model
final class StudyDocument {
    @Attribute(.unique) var id: UUID
    var title: String
    var fileName: String          // Dateiname im App-Ordner "Unterlagen"
    var kindRaw: String
    var subjectID: UUID?
    var folder: String
    var createdAt: Date
    var pageCount: Int
    var statusRaw: String
    var progress: Double
    var errorMessage: String?
    var summary: String
    var topicCount: Int

    init(id: UUID = UUID(), title: String, fileName: String, kind: DocumentKind, subjectID: UUID? = nil, folder: String = "") {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.kindRaw = kind.rawValue
        self.subjectID = subjectID
        self.folder = folder
        self.createdAt = .now
        self.pageCount = 0
        self.statusRaw = DocumentStatus.queued.rawValue
        self.progress = 0
        self.errorMessage = nil
        self.summary = ""
        self.topicCount = 0
    }

    var status: DocumentStatus {
        get { DocumentStatus(rawValue: statusRaw) ?? .queued }
        set { statusRaw = newValue.rawValue }
    }
    var kind: DocumentKind { DocumentKind(rawValue: kindRaw) ?? .pdf }
    var fileURL: URL { FileStore.url(for: fileName) }
}

// MARK: - Textabschnitt (für RAG)

@Model
final class DocChunk {
    @Attribute(.unique) var id: UUID
    var documentID: UUID
    var page: Int
    var order: Int
    var text: String
    var embeddingData: Data?

    init(id: UUID = UUID(), documentID: UUID, page: Int, order: Int, text: String, embedding: [Double]? = nil) {
        self.id = id
        self.documentID = documentID
        self.page = page
        self.order = order
        self.text = text
        self.embeddingData = embedding.map { VectorCodec.encode($0) }
    }

    var embedding: [Double]? { embeddingData.map { VectorCodec.decode($0) } }
}

// MARK: - Lernthema (mit Spaced-Repetition-Daten)

@Model
final class Topic {
    @Attribute(.unique) var id: UUID
    var title: String
    var subjectID: UUID?
    var documentIDs: [String]
    var summary: String
    var keyTerms: [String]
    var definitionsJSON: String   // [{"term":..,"definition":..}]
    var examQuestions: [String]
    var pages: String             // z. B. "4–7"
    var visualJSON: String?       // VisualSpec als JSON
    var createdAt: Date

    // Lernstand
    var mastery: Double           // 0 … 1
    var easiness: Double          // SM-2 EF
    var intervalDays: Double
    var repetitions: Int
    var dueDate: Date
    var lastReviewed: Date?
    var timesStudied: Int

    init(id: UUID = UUID(), title: String, subjectID: UUID?, documentIDs: [UUID], summary: String,
         keyTerms: [String] = [], definitionsJSON: String = "[]", examQuestions: [String] = [], pages: String = "") {
        self.id = id
        self.title = title
        self.subjectID = subjectID
        self.documentIDs = documentIDs.map(\.uuidString)
        self.summary = summary
        self.keyTerms = keyTerms
        self.definitionsJSON = definitionsJSON
        self.examQuestions = examQuestions
        self.pages = pages
        self.visualJSON = nil
        self.createdAt = .now
        self.mastery = 0
        self.easiness = 2.5
        self.intervalDays = 0
        self.repetitions = 0
        self.dueDate = .now
        self.lastReviewed = nil
        self.timesStudied = 0
    }

    var definitions: [TermDefinition] {
        (try? JSONDecoder().decode([TermDefinition].self, from: Data(definitionsJSON.utf8))) ?? []
    }
    var isLearned: Bool { mastery >= 0.8 }
    var isDue: Bool { dueDate <= .now }
    func belongs(to documentID: UUID) -> Bool { documentIDs.contains(documentID.uuidString) }
}

struct TermDefinition: Codable, Hashable {
    var term: String
    var definition: String
}

// MARK: - Quizfrage

@Model
final class QuizQuestion {
    @Attribute(.unique) var id: UUID
    var topicID: UUID?
    var documentID: UUID?
    var typeRaw: String
    var prompt: String
    /// MC/Richtig-Falsch: Antwortmöglichkeiten · Zuordnung: "links::rechts" · Reihenfolge: richtige Reihenfolge
    var options: [String]
    var answer: String
    var explanation: String
    var sourcePage: Int?
    var difficulty: Int           // 1 leicht · 2 mittel · 3 schwer
    var timesAsked: Int
    var timesWrong: Int
    var lastAsked: Date?
    var createdAt: Date

    init(id: UUID = UUID(), topicID: UUID?, documentID: UUID?, type: QuestionType, prompt: String,
         options: [String], answer: String, explanation: String, sourcePage: Int?, difficulty: Int) {
        self.id = id
        self.topicID = topicID
        self.documentID = documentID
        self.typeRaw = type.rawValue
        self.prompt = prompt
        self.options = options
        self.answer = answer
        self.explanation = explanation
        self.sourcePage = sourcePage
        self.difficulty = max(1, min(3, difficulty))
        self.timesAsked = 0
        self.timesWrong = 0
        self.lastAsked = nil
        self.createdAt = .now
    }

    var type: QuestionType { QuestionType(rawValue: typeRaw) ?? .multipleChoice }
    var errorRate: Double { timesAsked == 0 ? 0 : Double(timesWrong) / Double(timesAsked) }
}

// MARK: - Ergebnisse & Verlauf

@Model
final class QuizResult {
    @Attribute(.unique) var id: UUID
    var modeRaw: String
    var title: String
    var date: Date
    var total: Int
    var correct: Int
    var durationSeconds: Double
    var subjectID: UUID?

    init(id: UUID = UUID(), mode: QuizMode, title: String, total: Int, correct: Int, durationSeconds: Double, subjectID: UUID?) {
        self.id = id
        self.modeRaw = mode.rawValue
        self.title = title
        self.date = .now
        self.total = total
        self.correct = correct
        self.durationSeconds = durationSeconds
        self.subjectID = subjectID
    }

    var score: Double { total == 0 ? 0 : Double(correct) / Double(total) }
    var mode: QuizMode { QuizMode(rawValue: modeRaw) ?? .quick }
}

@Model
final class AnswerLog {
    @Attribute(.unique) var id: UUID
    var questionID: UUID
    var topicID: UUID?
    var correct: Bool
    var date: Date

    init(id: UUID = UUID(), questionID: UUID, topicID: UUID?, correct: Bool) {
        self.id = id
        self.questionID = questionID
        self.topicID = topicID
        self.correct = correct
        self.date = .now
    }
}

@Model
final class ChatMessage {
    @Attribute(.unique) var id: UUID
    var roleRaw: String
    var text: String
    var date: Date
    var sourcesJSON: String
    var visualJSON: String?

    init(id: UUID = UUID(), role: ChatRole, text: String, sources: [SourceRef] = [], visualJSON: String? = nil) {
        self.id = id
        self.roleRaw = role.rawValue
        self.text = text
        self.date = .now
        self.sourcesJSON = (try? String(data: JSONEncoder().encode(sources), encoding: .utf8)) ?? "[]"
        self.visualJSON = visualJSON
    }

    var role: ChatRole { ChatRole(rawValue: roleRaw) ?? .assistant }
    var sources: [SourceRef] {
        (try? JSONDecoder().decode([SourceRef].self, from: Data(sourcesJSON.utf8))) ?? []
    }
}

struct SourceRef: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case document, web }
    var kind: Kind
    var title: String
    var page: Int?
    var url: String?
    var documentID: UUID?
    var id: String { "\(kind.rawValue)|\(title)|\(page ?? 0)|\(url ?? "")" }

    var label: String {
        switch kind {
        case .document: return page.map { "\(title) · S. \($0)" } ?? title
        case .web: return title
        }
    }
}

@Model
final class StudyDay {
    @Attribute(.unique) var day: Date   // Tagesanfang
    var minutes: Double
    var questionsAnswered: Int
    var correctAnswers: Int

    init(day: Date) {
        self.day = Calendar.current.startOfDay(for: day)
        self.minutes = 0
        self.questionsAnswered = 0
        self.correctAnswers = 0
    }
}

// MARK: - Hilfen

enum VectorCodec {
    static func encode(_ v: [Double]) -> Data {
        let floats = v.map { Float($0) }
        return floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }
    static func decode(_ d: Data) -> [Double] {
        let count = d.count / MemoryLayout<Float>.size
        var floats = [Float](repeating: 0, count: count)
        _ = floats.withUnsafeMutableBytes { d.copyBytes(to: $0) }
        return floats.map { Double($0) }
    }
}

enum FileStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Unterlagen", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                     attributes: [.protectionKey: FileProtectionType.complete])
        }
        return dir
    }

    static func url(for fileName: String) -> URL { directory.appendingPathComponent(fileName) }

    /// Kopiert eine Datei in den geschützten App-Speicher und gibt den neuen Dateinamen zurück.
    static func importFile(from source: URL) throws -> String {
        let ext = source.pathExtension.isEmpty ? "dat" : source.pathExtension.lowercased()
        let name = "\(UUID().uuidString).\(ext)"
        let target = url(for: name)
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        try FileManager.default.copyItem(at: source, to: target)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
        return name
    }

    static func save(data: Data, ext: String) throws -> String {
        let name = "\(UUID().uuidString).\(ext)"
        try data.write(to: url(for: name), options: [.atomic, .completeFileProtection])
        return name
    }

    static func delete(_ fileName: String) {
        try? FileManager.default.removeItem(at: url(for: fileName))
    }
}

let allModelTypes: [any PersistentModel.Type] = [
    Subject.self, StudyDocument.self, DocChunk.self, Topic.self, QuizQuestion.self,
    QuizResult.self, AnswerLog.self, ChatMessage.self, StudyDay.self
]
