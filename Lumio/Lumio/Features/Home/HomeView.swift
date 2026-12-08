import SwiftUI
import SwiftData
import Charts

struct HomeView: View {
    @Binding var tab: AppTab
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Topic.createdAt) private var topics: [Topic]
    @Query(sort: \StudyDocument.createdAt, order: .reverse) private var documents: [StudyDocument]
    @Query(sort: \StudyDay.day) private var days: [StudyDay]
    @Query private var logs: [AnswerLog]
    @Query(sort: \QuizResult.date, order: .reverse) private var results: [QuizResult]
    @Query private var subjects: [Subject]
    @State private var settings = AppSettings.shared
    @State private var quizItem: IdentifiedConfig?
    @State private var showSettings = false
    @State private var showProfile = false
    @State private var lessonTopic: Topic?
    @State private var pendingQuizTopic: Topic?
    @State private var profile = ProfileStore.shared

    private var todayMinutes: Double {
        days.first { Calendar.current.isDateInToday($0.day) }?.minutes ?? 0
    }
    private var learned: Int { topics.filter(\.isLearned).count }
    private var dueTopics: [Topic] { topics.filter(\.isDue).sorted { $0.mastery < $1.mastery } }
    private var averageScore: Double {
        let recent = results.prefix(10)
        return recent.isEmpty ? 0 : recent.map(\.score).reduce(0, +) / Double(recent.count)
    }
    private var recommendations: [LearningEngine.Recommendation] {
        LearningEngine.recommendations(topics: topics, logs: Array(logs.suffix(500)))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    levelCard
                    if topics.isEmpty {
                        welcomeCard
                    } else {
                        if let rec = recommendations.first { recommendationCard(rec) }
                        statRow
                        progressCard
                        if !dueTopics.isEmpty { dueCard }
                        planCard
                        if recommendations.count > 1 { moreRecommendations }
                    }
                    if !documents.isEmpty { recentDocuments }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .screenBackground()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ProfileBadgeButton { showProfile = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Einstellungen")
                }
            }
            .sheet(isPresented: $showProfile) { ProfileView() }
            .fullScreenCover(item: $lessonTopic, onDismiss: {
                if let t = pendingQuizTopic {
                    pendingQuizTopic = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { startQuiz(t, minutes: 10) }
                }
            }) { t in
                LessonView(topic: t) { pendingQuizTopic = t }
            }
            .navigationDestination(for: Topic.self) { TopicDetailView(topic: $0) }
            .navigationDestination(for: StudyDocument.self) { DocumentDetailView(document: $0) }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .fullScreenCover(item: $quizItem) { item in
                QuizSessionView(config: item.config)
            }
        }
    }

    // MARK: Bausteine

    private func startQuiz(_ t: Topic, minutes: Int) {
        quizItem = IdentifiedConfig(config: QuizConfig(mode: .topic, topicID: t.id, documentID: nil, subjectID: t.subjectID,
                                                       count: minutes >= 10 ? 10 : 6, title: t.title))
    }

    /// Level, Punkte und Tagesserie auf einen Blick.
    private var levelCard: some View {
        let l = profile.level
        return Button { showProfile = true } label: {
            HStack(spacing: 14) {
                Text(l.emoji).font(.system(size: 34))
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Level \(l.number) · \(l.title)").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(profile.data.xp) XP").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    ProgressBar(value: profile.levelProgress, tint: Theme.accent)
                    let streak = LearningEngine.streak(days: days)
                    Text(streak > 0 ? "🔥 \(streak) \(streak == 1 ? "Tag" : "Tage") Lernserie" : "Lerne heute, um eine Serie zu starten")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
        .buttonStyle(.plain)
    }

    /// Titel nennt den Kontext (den Tag), keine Begrüßung.
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Date.now.formatted(.dateTime.weekday(.wide)))
                .font(.subheadline).foregroundStyle(.secondary)
            Text(Date.now.formatted(.dateTime.day().month(.wide)))
                .font(.largeTitle.weight(.semibold))
        }
        .padding(.top, 8)
    }

    private var welcomeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Noch keine Unterlagen").font(.title3.weight(.medium))
            Text("Lade Arbeitsblätter, Hefteinträge oder PDFs hoch. Lumio macht daraus Lernthemen, Zusammenfassungen und Quizfragen.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button { tab = .library } label: {
                Label("Unterlagen hinzufügen", systemImage: "plus")
            }
            .buttonStyle(PrimaryButtonStyle(fullWidth: false))
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func recommendationCard(_ rec: LearningEngine.Recommendation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Heute dran · \(rec.minutes) Min")
            Text(rec.topic.title)
                .font(.title2.weight(.semibold))
                .highlighter()
            Text(rec.message).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button {
                    // Neues Thema → erst die Lektion, bekanntes Thema → direkt üben
                    if LessonStore.isCompleted(rec.topic.id) { startQuiz(rec.topic, minutes: rec.minutes) }
                    else { lessonTopic = rec.topic }
                } label: {
                    Text(LessonStore.isCompleted(rec.topic.id) ? "Jetzt üben" : "Jetzt lernen")
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                NavigationLink(value: rec.topic) {
                    Text("Thema ansehen")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// Drei kompakte Kennzahlen über dem Chart.
    private var statRow: some View {
        let streak = LearningEngine.streak(days: days)
        let goal = Double(max(settings.dailyGoalMinutes, 1))
        return HStack(spacing: 12) {
            statTile("Tagesziel", "\(Int(todayMinutes))", "von \(settings.dailyGoalMinutes) Min") {
                ProgressRing(progress: todayMinutes / goal, lineWidth: 3, label: "")
                    .frame(width: 18, height: 18)
            }
            statTile("Lernserie", "\(streak)", streak == 1 ? "Tag" : "Tage") { EmptyView() }
            statTile("Quiz-Ø", results.isEmpty ? "–" : "\(Int(averageScore * 100)) %", "letzte 10") { EmptyView() }
        }
    }

    private func statTile<Accessory: View>(_ label: String, _ value: String, _ caption: String,
                                           @ViewBuilder accessory: () -> Accessory) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                accessory()
            }
            Text(value).font(.title2.weight(.medium).monospacedDigit())
                .contentTransition(.numericText())
            Text(caption).font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16)
    }

    private var progressCard: some View {
        let last7 = (0..<7).reversed().map { offset -> DayPoint in
            let d = Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: -offset, to: .now)!)
            return DayPoint(day: d, minutes: days.first { $0.day == d }?.minutes ?? 0)
        }
        let total = Int(last7.map(\.minutes).reduce(0, +))
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel("Lernzeit, letzte 7 Tage")
                    Text("\(total) Min").font(.title2.weight(.medium).monospacedDigit())
                }
                Spacer()
                Text("\(learned) von \(topics.count) Themen sicher")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Chart(last7) { point in
                AreaMark(x: .value("Tag", point.day, unit: .day), y: .value("Minuten", point.minutes))
                    .foregroundStyle(Theme.softGradient)
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Tag", point.day, unit: .day), y: .value("Minuten", point.minutes))
                    .foregroundStyle(Theme.accentInk)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel().font(.caption2.monospaced()).foregroundStyle(.tertiary)
                }
            }
            .frame(height: 140)

            if !subjects.isEmpty {
                Divider().overlay(Theme.hairline)
                VStack(spacing: 12) {
                    ForEach(subjects) { s in
                        let st = topics.filter { $0.subjectID == s.id }
                        if !st.isEmpty {
                            let m = st.map(\.mastery).reduce(0, +) / Double(st.count)
                            VStack(spacing: 6) {
                                HStack(spacing: 8) {
                                    SubjectDot(color: s.color)
                                    Text(s.name).font(.subheadline)
                                    Spacer()
                                    Text("\(Int(m * 100)) %").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                ProgressBar(value: m, tint: Color.primary.opacity(0.55))
                            }
                        }
                    }
                }
            }
        }
        .card()
    }

    private var dueCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Fällig zur Wiederholung").font(.headline.weight(.medium))
                Text("\(dueTopics.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button("Alle üben") {
                    quizItem = IdentifiedConfig(config: QuizConfig(mode: .quick, topicID: nil, documentID: nil, subjectID: nil, count: 10, title: "Wiederholung"))
                }.font(.subheadline.weight(.medium))
            }
            FlowLayout(spacing: 8) {
                ForEach(dueTopics.prefix(8)) { t in
                    NavigationLink(value: t) {
                        Chip(text: t.title, dot: subjectColor(t))
                    }.buttonStyle(.plain)
                }
            }
        }
        .card()
    }

    private var planCard: some View {
        let plan = LearningEngine.plan(topics: topics, days: 5)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Lernplan").font(.headline.weight(.medium))
            VStack(spacing: 0) {
                ForEach(plan) { day in
                    let today = Calendar.current.isDateInToday(day.date)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(today ? "Heute" : day.date.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.subheadline.weight(today ? .medium : .regular))
                            .foregroundStyle(today ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                            .frame(width: 48, alignment: .leading)
                        Text(day.topics.isEmpty ? "frei" : day.topics.map(\.title).joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(day.topics.isEmpty ? HierarchicalShapeStyle.tertiary : (today ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary))
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                    if day.id != plan.last?.id { Divider().overlay(Theme.hairline) }
                }
            }
            Text("Passt sich an deine Quiz-Ergebnisse an").font(.caption).foregroundStyle(.tertiary)
        }
        .card()
    }

    private var moreRecommendations: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Weitere Vorschläge").font(.headline.weight(.medium))
            ForEach(recommendations.dropFirst()) { rec in
                NavigationLink(value: rec.topic) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.turn.down.right").font(.subheadline).foregroundStyle(.secondary)
                            .frame(width: 18)
                        Text(rec.message).font(.subheadline).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }

    private var recentDocuments: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Zuletzt hinzugefügt").font(.headline.weight(.medium))
            ForEach(documents.prefix(3)) { doc in
                NavigationLink(value: doc) {
                    DocumentRow(document: doc, subject: subjects.first { $0.id == doc.subjectID })
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }

    private func subjectColor(_ t: Topic) -> Color {
        subjects.first { $0.id == t.subjectID }?.color ?? .secondary
    }
}

/// Hilfstyp, damit QuizConfig mit fullScreenCover(item:) funktioniert.
struct IdentifiedConfig: Identifiable {
    let id = UUID()
    let config: QuizConfig
}

struct DayPoint: Identifiable {
    var id: Date { day }
    let day: Date
    let minutes: Double
}
