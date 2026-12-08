import SwiftUI
import SwiftData

struct QuizHomeView: View {
    @Query(sort: \Topic.title) private var topics: [Topic]
    @Query(sort: \StudyDocument.createdAt, order: .reverse) private var documents: [StudyDocument]
    @Query(sort: \Subject.name) private var subjects: [Subject]
    @Query private var questions: [QuizQuestion]
    @Query(sort: \QuizResult.date, order: .reverse) private var results: [QuizResult]
    @State private var picking: QuizMode?
    @State private var quizItem: IdentifiedConfig?

    private var weakCount: Int { questions.filter { $0.timesWrong > 0 }.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(questions.count) Fragen aus deinen Unterlagen").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    if questions.isEmpty && topics.isEmpty {
                        EmptyStateView(symbol: "checkmark.circle", title: "Noch keine Quizfragen",
                                       message: "Sobald deine Dokumente analysiert sind, entstehen daraus passende Fragen.")
                            .card()
                    }
                    examCard
                    VStack(spacing: 0) {
                        let modes = QuizMode.allCases.filter { $0 != .exam }
                        ForEach(modes) { mode in
                            Button { start(mode) } label: { modeRow(mode) }
                                .buttonStyle(.plain)
                            if mode != modes.last { Divider().overlay(Theme.hairline).padding(.leading, 48) }
                        }
                    }
                    .card(padding: 16)
                    .disabled(questions.isEmpty && topics.isEmpty)
                    if !results.isEmpty { history }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .screenBackground()
            .navigationTitle("Quiz")
            .sheet(item: $picking) { mode in picker(for: mode) }
            .fullScreenCover(item: $quizItem) { QuizSessionView(config: $0.config) }
        }
    }

    /// Prüfungssimulation ist der Hauptmodus und steht allein.
    private var examCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Prüfungssimulation")
            Text("Klassenarbeit unter echten Bedingungen").font(.title3.weight(.medium))
            Text(QuizMode.exam.subtitle).font(.subheadline).foregroundStyle(.secondary)
            if let last = results.first(where: { $0.mode == .exam }) {
                Text("Zuletzt Note \(LearningEngine.germanGrade(last.score)) · \(last.title)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.tertiary).lineLimit(1)
            }
            Button { start(.exam) } label: { Text("Prüfung starten") }
                .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                .padding(.top, 4)
                .disabled(questions.isEmpty && topics.isEmpty)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func modeRow(_ mode: QuizMode) -> some View {
        HStack(spacing: 12) {
            Image(systemName: mode.symbol)
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(mode.title).font(.body.weight(.medium))
                Text(mode == .weaknesses && weakCount > 0 ? "\(weakCount) Fragen mit Fehlern" : mode.subtitle)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private func start(_ mode: QuizMode) {
        switch mode {
        case .topic, .document, .exam: picking = mode
        case .weaknesses:
            quizItem = IdentifiedConfig(config: QuizConfig(mode: .weaknesses, topicID: nil, documentID: nil, subjectID: nil, count: 10, title: "Schwächen trainieren"))
        case .quick:
            quizItem = IdentifiedConfig(config: QuizConfig(mode: .quick, topicID: nil, documentID: nil, subjectID: nil, count: 7, title: "Schnelllernen"))
        }
    }

    @ViewBuilder private func picker(for mode: QuizMode) -> some View {
        NavigationStack {
            List {
                switch mode {
                case .topic:
                    ForEach(topics) { t in
                        Button { launch(QuizConfig(mode: .topic, topicID: t.id, documentID: nil, subjectID: t.subjectID, count: 8, title: t.title)) } label: {
                            TopicRow(topic: t)
                        }
                    }
                case .document:
                    ForEach(documents.filter { $0.status == .ready }) { d in
                        Button { launch(QuizConfig(mode: .document, topicID: nil, documentID: d.id, subjectID: d.subjectID, count: 12, title: d.title)) } label: {
                            DocumentRow(document: d, subject: subjects.first { $0.id == d.subjectID })
                        }
                    }
                case .exam:
                    Section("Nach Fach") {
                        Button { launch(QuizConfig(mode: .exam, topicID: nil, documentID: nil, subjectID: nil, count: 15, title: "Gesamtprüfung")) } label: {
                            Label("Alle Fächer gemischt", systemImage: "square.stack.3d.up")
                        }
                        ForEach(subjects) { s in
                            Button { launch(QuizConfig(mode: .exam, topicID: nil, documentID: nil, subjectID: s.id, count: 12, title: "Klassenarbeit \(s.name)")) } label: {
                                HStack(spacing: 8) { SubjectDot(color: s.color); Text(s.name) }
                            }
                        }
                    }
                    Section("Nach Dokument") {
                        ForEach(documents.filter { $0.status == .ready }) { d in
                            Button { launch(QuizConfig(mode: .exam, topicID: nil, documentID: d.id, subjectID: d.subjectID, count: 12, title: "Prüfung: \(d.title)")) } label: {
                                Text(d.title)
                            }
                        }
                    }
                default:
                    EmptyView()
                }
            }
            .tint(.primary)
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Abbrechen") { picking = nil } }
        }
    }

    private func launch(_ config: QuizConfig) {
        picking = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { quizItem = IdentifiedConfig(config: config) }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Letzte Ergebnisse").font(.headline.weight(.medium))
            ForEach(results.prefix(8)) { r in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.title).font(.subheadline.weight(.medium)).lineLimit(1)
                        Text("\(r.mode.title) · \(r.date.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if r.mode == .exam {
                        Text("Note \(LearningEngine.germanGrade(r.score))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Text("\(r.correct)/\(r.total)").font(.subheadline.monospacedDigit())
                        .foregroundStyle(r.score >= 0.5 ? Color.primary : Theme.danger)
                        .frame(minWidth: 40, alignment: .trailing)
                }
            }
        }
        .card()
    }
}
