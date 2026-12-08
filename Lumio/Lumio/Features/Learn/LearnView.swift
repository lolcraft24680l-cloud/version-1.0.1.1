import SwiftUI
import SwiftData

struct LearnView: View {
    @Query(sort: \Subject.name) private var subjects: [Subject]
    @Query(sort: \Topic.title) private var topics: [Topic]
    @Query private var documents: [StudyDocument]
    @State private var search = ""
    @State private var filter: Filter = .all

    enum Filter: String, CaseIterable { case all = "Alle", open = "Offen", learned = "Gelernt", due = "Fällig" }

    private func filtered(_ list: [Topic]) -> [Topic] {
        var l = list
        switch filter {
        case .all: break
        case .open: l = l.filter { !$0.isLearned }
        case .learned: l = l.filter(\.isLearned)
        case .due: l = l.filter(\.isDue)
        }
        if !search.isEmpty {
            l = l.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.keyTerms.contains { $0.localizedCaseInsensitiveContains(search) } }
        }
        return l
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(topics.count) Themen aus \(documents.count) Dokumenten")
                        .font(.subheadline).foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Filter.allCases, id: \.self) { f in
                                Button { withAnimation(Theme.ease) { filter = f } } label: { Chip(text: f.rawValue, selected: filter == f) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }

                    if topics.isEmpty {
                        EmptyStateView(symbol: "books.vertical", title: "Noch keine Lernthemen",
                                       message: "Lade in der Bibliothek Unterlagen hoch. Die KI erkennt die Themen automatisch.")
                            .card()
                    } else if search.isEmpty && filter == .all {
                        subjectsCard
                    }

                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                SubjectDot(color: group.color)
                                Text(group.title).font(.headline.weight(.medium))
                                Text("\(group.topics.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .padding(.bottom, 4)
                            ForEach(group.topics) { t in
                                NavigationLink(value: t) { TopicRow(topic: t) }.buttonStyle(.plain)
                                if t.id != group.topics.last?.id { Divider().overlay(Theme.hairline) }
                            }
                        }
                        .card()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .screenBackground()
            .navigationTitle("Lernen")
            .searchable(text: $search, prompt: "Themen oder Begriffe suchen")
            .navigationDestination(for: Topic.self) { TopicDetailView(topic: $0) }
            .navigationDestination(for: Subject.self) { SubjectDetailView(subject: $0) }
            .navigationDestination(for: StudyDocument.self) { DocumentDetailView(document: $0) }
        }
    }

    struct TopicGroup: Identifiable {
        let title: String
        let color: Color
        let topics: [Topic]
        var id: String { title }
    }

    private var groups: [TopicGroup] {
        var out: [TopicGroup] = []
        for s in subjects {
            let list = filtered(topics.filter { $0.subjectID == s.id })
            if !list.isEmpty { out.append(TopicGroup(title: s.name, color: s.color, topics: list)) }
        }
        let other = filtered(topics.filter { t in t.subjectID == nil || !subjects.contains { $0.id == t.subjectID } })
        if !other.isEmpty { out.append(TopicGroup(title: "Ohne Fach", color: .secondary, topics: other)) }
        return out
    }

    private var subjectsCard: some View {
        VStack(spacing: 0) {
            ForEach(subjects) { s in
                let list = topics.filter { $0.subjectID == s.id }
                NavigationLink(value: s) {
                    HStack(spacing: 12) {
                        Image(systemName: s.symbol)
                            .font(.system(size: 16))
                            .foregroundStyle(s.color)
                            .frame(width: 36, height: 36)
                            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.name).font(.body.weight(.medium))
                            Text("\(list.count) Themen · \(list.filter(\.isLearned).count) gelernt").font(.caption).foregroundStyle(.secondary)
                            ProgressBar(value: list.isEmpty ? 0 : list.map(\.mastery).reduce(0, +) / Double(list.count), tint: s.color)
                                .padding(.top, 2)
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if s.id != subjects.last?.id { Divider().overlay(Theme.hairline) }
            }
        }
        .card(padding: 16)
    }
}

struct TopicRow: View {
    let topic: Topic
    var body: some View {
        HStack(spacing: 12) {
            ProgressRing(progress: topic.mastery, lineWidth: 3, label: "")
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(topic.title).font(.body.weight(.medium))
                Text(topic.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if topic.isDue && topic.timesStudied > 0 {
                Text("fällig").font(.caption).foregroundStyle(Theme.warning)
            }
            if topic.visualJSON != nil {
                Image(systemName: "play.rectangle").font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityLabel("Mit Animation")
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 8)
    }
}

struct SubjectDetailView: View {
    @Bindable var subject: Subject
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Topic.title) private var topics: [Topic]
    @Query(sort: \StudyDocument.createdAt, order: .reverse) private var documents: [StudyDocument]
    @State private var quizItem: IdentifiedConfig?
    @State private var editing = false

    var subjectTopics: [Topic] { topics.filter { $0.subjectID == subject.id } }

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    ProgressRing(progress: subjectTopics.isEmpty ? 0 : subjectTopics.map(\.mastery).reduce(0, +) / Double(subjectTopics.count))
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(subjectTopics.filter(\.isLearned).count) von \(subjectTopics.count) Themen gelernt").font(.headline.weight(.medium))
                        Button { quizItem = IdentifiedConfig(config: QuizConfig(mode: .exam, topicID: nil, documentID: nil, subjectID: subject.id, count: 12, title: "Klassenarbeit \(subject.name)")) } label: {
                            Label("Prüfung simulieren", systemImage: "graduationcap")
                        }
                        .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                        .disabled(subjectTopics.isEmpty)
                    }
                }
                .listRowBackground(Color.clear)
            }
            Section("Themen") {
                ForEach(subjectTopics) { t in NavigationLink(value: t) { TopicRow(topic: t) } }
            }
            Section("Dokumente") {
                ForEach(documents.filter { $0.subjectID == subject.id }) { d in
                    NavigationLink(value: d) { DocumentRow(document: d, subject: subject) }
                }
            }
        }
        .screenBackground()
        .navigationTitle(subject.name)
        .toolbar { Button("Bearbeiten") { editing = true } }
        .sheet(isPresented: $editing) {
            NavigationStack {
                Form {
                    TextField("Name", text: $subject.name)
                    ColorPicker("Farbe", selection: Binding(get: { Color(hex: subject.colorHex) }, set: { subject.colorHex = $0.hexString }))
                    Section {
                        Button("Fach löschen", role: .destructive) {
                            for t in subjectTopics { t.subjectID = nil }
                            for d in documents where d.subjectID == subject.id { d.subjectID = nil }
                            ctx.delete(subject)
                            try? ctx.save()
                            editing = false
                            dismiss()
                        }
                    }
                }
                .navigationTitle("Fach bearbeiten")
                .toolbar { Button("Fertig") { try? ctx.save(); editing = false } }
            }
            .presentationDetents([.medium])
        }
        .fullScreenCover(item: $quizItem) { QuizSessionView(config: $0.config) }
    }
}

extension Color {
    var hexString: String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}
