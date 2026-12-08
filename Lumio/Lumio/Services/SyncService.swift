import Foundation
import SwiftData
import Observation

/// Benutzerkonto + Synchronisierung zwischen Geräten über Supabase (kostenloser Tarif reicht).
/// Einrichtung: siehe docs/SUPABASE.md. Ohne Konfiguration arbeitet die App rein lokal.
@MainActor
@Observable
final class SyncService {
    static let shared = SyncService()

    private(set) var email: String? = UserDefaults.standard.string(forKey: "sync.email")
    private(set) var isSyncing = false
    private(set) var lastSync: Date? = UserDefaults.standard.object(forKey: "sync.last") as? Date
    var lastError: String?

    private var userID: String? { Keychain.get("sync.userID") }
    private var accessToken: String? { Keychain.get("sync.access") }
    private var refreshToken: String? { Keychain.get("sync.refresh") }
    private var expiresAt: Date { UserDefaults.standard.object(forKey: "sync.expires") as? Date ?? .distantPast }

    var isConfigured: Bool { !AppSettings.shared.supabaseURL.isEmpty && !AppSettings.shared.supabaseAnonKey.isEmpty }
    var isLoggedIn: Bool { userID != nil && refreshToken != nil }

    private var base: String { AppSettings.shared.supabaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }
    private var anon: String { AppSettings.shared.supabaseAnonKey.trimmingCharacters(in: .whitespaces) }

    enum SyncError: LocalizedError {
        case notConfigured, notLoggedIn, server(String)
        var errorDescription: String? {
            switch self {
            case .notConfigured: return "Supabase ist nicht eingerichtet (Einstellungen → Konto & Sync)."
            case .notLoggedIn: return "Bitte zuerst anmelden."
            case .server(let s): return s
            }
        }
    }

    // MARK: Konto

    func signUp(email: String, password: String) async throws {
        _ = try await auth(path: "/auth/v1/signup", body: ["email": email, "password": password])
        try await signIn(email: email, password: password)
    }

    func signIn(email: String, password: String) async throws {
        let json = try await auth(path: "/auth/v1/token?grant_type=password", body: ["email": email, "password": password])
        storeSession(json, email: email)
    }

    func signOut() {
        ["sync.userID", "sync.access", "sync.refresh"].forEach { Keychain.set("", for: $0) }
        UserDefaults.standard.removeObject(forKey: "sync.email")
        email = nil
    }

    private func storeSession(_ json: [String: Any], email: String?) {
        if let t = json["access_token"] as? String { Keychain.set(t, for: "sync.access") }
        if let r = json["refresh_token"] as? String { Keychain.set(r, for: "sync.refresh") }
        if let exp = json["expires_in"] as? Double {
            UserDefaults.standard.set(Date().addingTimeInterval(exp - 60), forKey: "sync.expires")
        }
        if let user = json["user"] as? [String: Any], let id = user["id"] as? String {
            Keychain.set(id, for: "sync.userID")
            let mail = email ?? (user["email"] as? String)
            UserDefaults.standard.set(mail, forKey: "sync.email")
            self.email = mail
        }
    }

    private func auth(path: String, body: [String: String]) async throws -> [String: Any] {
        guard isConfigured, let url = URL(string: base + path) else { throw SyncError.notConfigured }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(anon, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains((resp as? HTTPURLResponse)?.statusCode ?? 0) else {
            let msg = json["msg"] as? String ?? json["error_description"] as? String ?? json["message"] as? String ?? "Anmeldung fehlgeschlagen"
            throw SyncError.server(msg)
        }
        return json
    }

    private func validToken() async throws -> String {
        guard isLoggedIn, let refresh = refreshToken else { throw SyncError.notLoggedIn }
        if let t = accessToken, expiresAt > .now { return t }
        let json = try await auth(path: "/auth/v1/token?grant_type=refresh_token", body: ["refresh_token": refresh])
        storeSession(json, email: email)
        guard let t = accessToken else { throw SyncError.notLoggedIn }
        return t
    }

    // MARK: Synchronisieren

    func sync(ctx: ModelContext) async {
        guard isConfigured, isLoggedIn, !isSyncing else { return }
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }
        do {
            let token = try await validToken()
            guard let uid = userID else { throw SyncError.notLoggedIn }

            // 1) Entfernten Stand holen und zusammenführen
            if let remote = try await fetchSnapshot(uid: uid, token: token) {
                try await merge(remote, uid: uid, token: token, ctx: ctx)
            }
            // 2) Fehlende Dateien hochladen
            let docs = (try? ctx.fetch(FetchDescriptor<StudyDocument>())) ?? []
            let uploaded = Set(UserDefaults.standard.stringArray(forKey: "sync.uploaded") ?? [])
            var nowUploaded = uploaded
            for d in docs where !uploaded.contains(d.fileName) {
                if let data = try? Data(contentsOf: d.fileURL) {
                    try await upload(data: data, path: "\(uid)/\(d.fileName)", token: token)
                    nowUploaded.insert(d.fileName)
                }
            }
            UserDefaults.standard.set(Array(nowUploaded), forKey: "sync.uploaded")
            // 3) Gesamtstand hochladen
            try await pushSnapshot(Snapshot.make(ctx: ctx), uid: uid, token: token)
            lastSync = .now
            UserDefaults.standard.set(lastSync, forKey: "sync.last")
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func request(_ path: String, token: String, method: String = "GET") -> URLRequest? {
        guard let url = URL(string: base + path) else { return nil }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue(anon, forHTTPHeaderField: "apikey")
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return r
    }

    private func check(_ resp: URLResponse, _ data: Data) throws {
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw SyncError.server("Sync-Fehler \(code): \(String(data: data, encoding: .utf8)?.prefix(200) ?? "")")
        }
    }

    private func fetchSnapshot(uid: String, token: String) async throws -> Snapshot? {
        guard let req = request("/rest/v1/lumio_snapshots?user_id=eq.\(uid)&select=data", token: token) else { return nil }
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp, data)
        struct Row: Decodable { let data: Snapshot }
        return try JSONDecoder.sync.decode([Row].self, from: data).first?.data
    }

    private func pushSnapshot(_ snap: Snapshot, uid: String, token: String) async throws {
        guard var req = request("/rest/v1/lumio_snapshots", token: token, method: "POST") else { return }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("resolution=merge-duplicates", forHTTPHeaderField: "Prefer")
        struct Row: Encodable { let user_id: String; let data: Snapshot; let updated_at: Date }
        req.httpBody = try JSONEncoder.sync.encode([Row(user_id: uid, data: snap, updated_at: .now)])
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp, data)
    }

    private func upload(data: Data, path: String, token: String) async throws {
        guard var req = request("/storage/v1/object/documents/\(path)", token: token, method: "POST") else { return }
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue("true", forHTTPHeaderField: "x-upsert")
        req.httpBody = data
        let (d, resp) = try await URLSession.shared.data(for: req)
        try check(resp, d)
    }

    private func download(path: String, token: String) async throws -> Data {
        guard let req = request("/storage/v1/object/authenticated/documents/\(path)", token: token) else { throw SyncError.notConfigured }
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp, data)
        return data
    }

    // MARK: Zusammenführen

    private func merge(_ s: Snapshot, uid: String, token: String, ctx: ModelContext) async throws {
        func ids<T: PersistentModel>(_ t: T.Type, _ key: (T) -> UUID) -> Set<UUID> {
            Set(((try? ctx.fetch(FetchDescriptor<T>())) ?? []).map(key))
        }
        let subjectIDs = ids(Subject.self) { $0.id }
        for x in s.subjects where !subjectIDs.contains(x.id) {
            ctx.insert(Subject(id: x.id, name: x.name, emoji: x.emoji, colorHex: x.colorHex, createdAt: x.createdAt))
        }

        let docIDs = ids(StudyDocument.self) { $0.id }
        var newDocs: [UUID] = []
        for x in s.documents where !docIDs.contains(x.id) {
            if !FileManager.default.fileExists(atPath: FileStore.url(for: x.fileName).path),
               let data = try? await download(path: "\(uid)/\(x.fileName)", token: token) {
                try? data.write(to: FileStore.url(for: x.fileName), options: [.atomic, .completeFileProtection])
            }
            let d = StudyDocument(id: x.id, title: x.title, fileName: x.fileName, kind: DocumentKind(rawValue: x.kind) ?? .pdf,
                                  subjectID: x.subjectID, folder: x.folder)
            d.createdAt = x.createdAt
            d.pageCount = x.pageCount
            d.summary = x.summary
            d.topicCount = x.topicCount
            d.status = .ready
            d.progress = 1
            ctx.insert(d)
            newDocs.append(x.id)
        }
        // Textabschnitte der neuen Dokumente (Embeddings werden lokal neu berechnet)
        for c in s.chunks where newDocs.contains(c.documentID) {
            ctx.insert(DocChunk(id: c.id, documentID: c.documentID, page: c.page, order: c.order, text: c.text,
                                embedding: Retriever.shared.embed(c.text)))
        }

        let localTopics = (try? ctx.fetch(FetchDescriptor<Topic>())) ?? []
        for x in s.topics {
            if let t = localTopics.first(where: { $0.id == x.id }) {
                if (x.lastReviewed ?? .distantPast) > (t.lastReviewed ?? .distantPast) { x.apply(to: t) }
            } else {
                let t = Topic(id: x.id, title: x.title, subjectID: x.subjectID, documentIDs: [], summary: x.summary)
                x.apply(to: t)
                ctx.insert(t)
            }
        }

        let localQs = (try? ctx.fetch(FetchDescriptor<QuizQuestion>())) ?? []
        for x in s.questions {
            if let q = localQs.first(where: { $0.id == x.id }) {
                if x.timesAsked > q.timesAsked { q.timesAsked = x.timesAsked; q.timesWrong = x.timesWrong; q.lastAsked = x.lastAsked }
            } else {
                let q = QuizQuestion(id: x.id, topicID: x.topicID, documentID: x.documentID, type: QuestionType(rawValue: x.type) ?? .multipleChoice,
                                     prompt: x.prompt, options: x.options, answer: x.answer, explanation: x.explanation,
                                     sourcePage: x.sourcePage, difficulty: x.difficulty)
                q.timesAsked = x.timesAsked; q.timesWrong = x.timesWrong; q.lastAsked = x.lastAsked
                ctx.insert(q)
            }
        }

        let resultIDs = ids(QuizResult.self) { $0.id }
        for x in s.results where !resultIDs.contains(x.id) {
            let r = QuizResult(id: x.id, mode: QuizMode(rawValue: x.mode) ?? .quick, title: x.title, total: x.total,
                               correct: x.correct, durationSeconds: x.durationSeconds, subjectID: x.subjectID)
            r.date = x.date
            ctx.insert(r)
        }
        let logIDs = ids(AnswerLog.self) { $0.id }
        for x in s.logs where !logIDs.contains(x.id) {
            let l = AnswerLog(id: x.id, questionID: x.questionID, topicID: x.topicID, correct: x.correct)
            l.date = x.date
            ctx.insert(l)
        }
        let localDays = (try? ctx.fetch(FetchDescriptor<StudyDay>())) ?? []
        for x in s.days {
            let start = Calendar.current.startOfDay(for: x.day)
            if let d = localDays.first(where: { $0.day == start }) {
                d.minutes = max(d.minutes, x.minutes)
                d.questionsAnswered = max(d.questionsAnswered, x.questionsAnswered)
                d.correctAnswers = max(d.correctAnswers, x.correctAnswers)
            } else {
                let d = StudyDay(day: start)
                d.minutes = x.minutes; d.questionsAnswered = x.questionsAnswered; d.correctAnswers = x.correctAnswers
                ctx.insert(d)
            }
        }
        try? ctx.save()
    }
}

// MARK: - Snapshot-Format

struct Snapshot: Codable {
    struct SubjectDTO: Codable { var id: UUID; var name: String; var emoji: String; var colorHex: String; var createdAt: Date }
    struct DocumentDTO: Codable {
        var id: UUID; var title: String; var fileName: String; var kind: String; var subjectID: UUID?; var folder: String
        var createdAt: Date; var pageCount: Int; var summary: String; var topicCount: Int
    }
    struct ChunkDTO: Codable { var id: UUID; var documentID: UUID; var page: Int; var order: Int; var text: String }
    struct TopicDTO: Codable {
        var id: UUID; var title: String; var subjectID: UUID?; var documentIDs: [String]; var summary: String
        var keyTerms: [String]; var definitionsJSON: String; var examQuestions: [String]; var pages: String
        var visualJSON: String?; var mastery: Double; var easiness: Double; var intervalDays: Double
        var repetitions: Int; var dueDate: Date; var lastReviewed: Date?; var timesStudied: Int

        func apply(to t: Topic) {
            t.title = title; t.subjectID = subjectID; t.documentIDs = documentIDs; t.summary = summary
            t.keyTerms = keyTerms; t.definitionsJSON = definitionsJSON; t.examQuestions = examQuestions; t.pages = pages
            t.visualJSON = visualJSON; t.mastery = mastery; t.easiness = easiness; t.intervalDays = intervalDays
            t.repetitions = repetitions; t.dueDate = dueDate; t.lastReviewed = lastReviewed; t.timesStudied = timesStudied
        }
    }
    struct QuestionDTO: Codable {
        var id: UUID; var topicID: UUID?; var documentID: UUID?; var type: String; var prompt: String; var options: [String]
        var answer: String; var explanation: String; var sourcePage: Int?; var difficulty: Int
        var timesAsked: Int; var timesWrong: Int; var lastAsked: Date?
    }
    struct ResultDTO: Codable {
        var id: UUID; var mode: String; var title: String; var date: Date; var total: Int; var correct: Int
        var durationSeconds: Double; var subjectID: UUID?
    }
    struct LogDTO: Codable { var id: UUID; var questionID: UUID; var topicID: UUID?; var correct: Bool; var date: Date }
    struct DayDTO: Codable { var day: Date; var minutes: Double; var questionsAnswered: Int; var correctAnswers: Int }

    var version = 1
    var subjects: [SubjectDTO]
    var documents: [DocumentDTO]
    var chunks: [ChunkDTO]
    var topics: [TopicDTO]
    var questions: [QuestionDTO]
    var results: [ResultDTO]
    var logs: [LogDTO]
    var days: [DayDTO]

    @MainActor
    static func make(ctx: ModelContext) -> Snapshot {
        func all<T: PersistentModel>(_ t: T.Type) -> [T] { (try? ctx.fetch(FetchDescriptor<T>())) ?? [] }
        let readyDocs = all(StudyDocument.self).filter { $0.status == .ready }
        let readyIDs = Set(readyDocs.map(\.id))
        return Snapshot(
            subjects: all(Subject.self).map { .init(id: $0.id, name: $0.name, emoji: $0.emoji, colorHex: $0.colorHex, createdAt: $0.createdAt) },
            documents: readyDocs.map { .init(id: $0.id, title: $0.title, fileName: $0.fileName, kind: $0.kindRaw, subjectID: $0.subjectID,
                                             folder: $0.folder, createdAt: $0.createdAt, pageCount: $0.pageCount, summary: $0.summary,
                                             topicCount: $0.topicCount) },
            chunks: all(DocChunk.self).filter { readyIDs.contains($0.documentID) }
                .map { .init(id: $0.id, documentID: $0.documentID, page: $0.page, order: $0.order, text: $0.text) },
            topics: all(Topic.self).map { .init(id: $0.id, title: $0.title, subjectID: $0.subjectID, documentIDs: $0.documentIDs,
                                                summary: $0.summary, keyTerms: $0.keyTerms, definitionsJSON: $0.definitionsJSON,
                                                examQuestions: $0.examQuestions, pages: $0.pages, visualJSON: $0.visualJSON,
                                                mastery: $0.mastery, easiness: $0.easiness, intervalDays: $0.intervalDays,
                                                repetitions: $0.repetitions, dueDate: $0.dueDate, lastReviewed: $0.lastReviewed,
                                                timesStudied: $0.timesStudied) },
            questions: all(QuizQuestion.self).map { .init(id: $0.id, topicID: $0.topicID, documentID: $0.documentID, type: $0.typeRaw,
                                                          prompt: $0.prompt, options: $0.options, answer: $0.answer,
                                                          explanation: $0.explanation, sourcePage: $0.sourcePage,
                                                          difficulty: $0.difficulty, timesAsked: $0.timesAsked,
                                                          timesWrong: $0.timesWrong, lastAsked: $0.lastAsked) },
            results: all(QuizResult.self).map { .init(id: $0.id, mode: $0.modeRaw, title: $0.title, date: $0.date, total: $0.total,
                                                      correct: $0.correct, durationSeconds: $0.durationSeconds, subjectID: $0.subjectID) },
            logs: all(AnswerLog.self).suffix(3000).map { .init(id: $0.id, questionID: $0.questionID, topicID: $0.topicID,
                                                               correct: $0.correct, date: $0.date) },
            days: all(StudyDay.self).map { .init(day: $0.day, minutes: $0.minutes, questionsAnswered: $0.questionsAnswered,
                                                 correctAnswers: $0.correctAnswers) }
        )
    }
}

extension JSONEncoder {
    static var sync: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
}
extension JSONDecoder {
    static var sync: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = f.date(from: s) { return date }
            f.formatOptions = [.withInternetDateTime]
            if let date = f.date(from: s) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Ungültiges Datum \(s)")
        }
        return d
    }
}
