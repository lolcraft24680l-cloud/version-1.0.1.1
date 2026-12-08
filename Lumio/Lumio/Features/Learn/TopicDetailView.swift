import SwiftUI
import SwiftData

struct TopicDetailView: View {
    @Bindable var topic: Topic
    @Environment(\.modelContext) private var ctx
    @Query private var documents: [StudyDocument]
    @Query private var questions: [QuizQuestion]
    @State private var quizItem: IdentifiedConfig?
    @State private var explanation: String?
    @State private var explaining = false
    @State private var generatingVisual = false
    @State private var error: String?
    @State private var appearedAt = Date()
    @State private var showCards = false
    @State private var reviewed = false
    @State private var showLesson = false
    @State private var pendingQuiz = false
    @State private var deck: [TermDefinition] = []
    @State private var makingCards = false
    @State private var lessonDone = false

    private var topicDocs: [StudyDocument] { documents.filter { topic.belongs(to: $0.id) } }
    private var questionCount: Int { questions.filter { $0.topicID == topic.id }.count }
    private var visual: VisualSpec? { VisualSpec.from(json: topic.visualJSON) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

                if let visual {
                    VisualView(spec: visual).card()
                } else if AppSettings.shared.hasAIKey {
                    Button { Task { await makeVisual() } } label: {
                        HStack {
                            if generatingVisual { ProgressView() } else { Image(systemName: "play.rectangle") }
                            Text(generatingVisual ? "Grafik wird erstellt …" : "Visuelle Erklärung erstellen")
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle(fullWidth: true))
                    .disabled(generatingVisual)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Zusammenfassung").font(.headline.weight(.medium))
                    MarkdownText(text: topic.summary.isEmpty ? "Noch keine Zusammenfassung." : topic.summary)
                        .font(.body)
                    HStack(spacing: 8) {
                        explainButton(.simple, "Einfacher erklären")
                        explainButton(.detailed, "Ausführlicher")
                    }
                    if explaining { ProgressView("Wird erklärt …").frame(maxWidth: .infinity) }
                    if let explanation {
                        Divider().overlay(Theme.hairline)
                        MarkdownText(text: explanation).transition(.opacity)
                    }
                }
                .card()

                cardsCard

                if !topic.definitions.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Definitionen").font(.headline.weight(.medium))
                            Spacer()
                            Text("\(topic.definitions.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        ForEach(topic.definitions, id: \.self) { d in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(d.term).font(.subheadline.weight(.medium))
                                Text(d.definition).font(.subheadline).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .card()
                }

                if !topic.keyTerms.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Fachbegriffe").font(.headline.weight(.medium))
                        FlowLayout(spacing: 8) { ForEach(topic.keyTerms, id: \.self) { Chip(text: $0) } }
                    }
                    .card()
                }

                if !topic.examQuestions.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Mögliche Prüfungsfragen").font(.headline.weight(.medium))
                        ForEach(Array(topic.examQuestions.enumerated()), id: \.offset) { i, q in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 16, alignment: .trailing)
                                Text(q).font(.subheadline)
                            }
                        }
                    }
                    .card()
                }

                reviewCard

                if !topicDocs.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Quellen").font(.headline.weight(.medium))
                        ForEach(topicDocs) { d in
                            NavigationLink(value: d) {
                                HStack {
                                    SourceChip(source: SourceRef(kind: .document, title: d.title, page: nil, url: nil, documentID: d.id))
                                    if !topic.pages.isEmpty { Text("S. \(topic.pages)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .card()
                }
                if let error { Text(error).font(.footnote).foregroundStyle(Theme.danger) }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 88)
        }
        .screenBackground()
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            // Erst das Thema durcharbeiten, dann das Quiz – nicht direkt in Fragen geworfen werden.
            VStack(spacing: 8) {
                if lessonDone {
                    Button { startQuiz() } label: { Text("Quiz starten · neue Fragen") }
                        .buttonStyle(PrimaryButtonStyle())
                    Button("Lektion wiederholen") { showLesson = true }
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                } else {
                    Button { showLesson = true } label: { Text("Thema lernen · Schritt für Schritt") }
                        .buttonStyle(PrimaryButtonStyle())
                    Button("Ich kann das schon – direkt zum Quiz") { startQuiz() }
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .background(Theme.background.opacity(0.94))
        }
        .fullScreenCover(item: $quizItem) { QuizSessionView(config: $0.config) }
        .fullScreenCover(isPresented: $showLesson, onDismiss: {
            lessonDone = LessonStore.isCompleted(topic.id)
            if pendingQuiz {
                pendingQuiz = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { startQuiz() }
            }
        }) {
            LessonView(topic: topic) { pendingQuiz = true }
        }
        .sheet(isPresented: $showCards) { FlashcardsView(cards: deck, title: topic.title) }
        .onAppear {
            appearedAt = Date()
            lessonDone = LessonStore.isCompleted(topic.id)
            if deck.isEmpty { deck = makeDeck() }
        }
        .onDisappear { LearningEngine.addStudyTime(seconds: Date().timeIntervalSince(appearedAt), ctx: ctx) }
    }

    private func startQuiz() {
        quizItem = IdentifiedConfig(config: QuizConfig(mode: .topic, topicID: topic.id, documentID: nil,
                                                       subjectID: topic.subjectID, count: 8, title: topic.title))
    }

    /// Karteikarten: alle Definitionen + jeder weitere Fachbegriff mit dem passenden Satz aus den Unterlagen.
    private func makeDeck() -> [TermDefinition] {
        var cards = topic.definitions
        let missing = topic.keyTerms.filter { t in !cards.contains { $0.term.caseInsensitiveCompare(t) == .orderedSame } }
        if !missing.isEmpty {
            let sents = LocalQuestionFactory.sentences(for: topic, ctx: ctx).map { $0.text }
            cards += LocalAnalyzer.definitions(in: sents, terms: missing)
        }
        return cards
    }

    private var cardsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Karteikarten").font(.headline.weight(.medium))
                Spacer()
                Text("\(deck.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(deck.isEmpty ? "Noch keine Fachbegriffe erkannt." : "Fachbegriffe, Regeln und Definitionen aus deinen Unterlagen.")
                .font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button { showCards = true } label: { Label("Lernen", systemImage: "rectangle.on.rectangle.angled") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(deck.isEmpty)
                if AppSettings.shared.hasAIKey {
                    Button { Task { await moreCards() } } label: {
                        HStack(spacing: 6) {
                            if makingCards { ProgressView().controlSize(.small) } else { Image(systemName: "plus") }
                            Text(makingCards ? "Erstelle …" : "Mehr Karten")
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(makingCards)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func moreCards() async {
        makingCards = true
        defer { makingCards = false }
        do {
            let new = try await StudyAI.generateFlashcards(topic: topic.title,
                                                          context: QuizSession.context(for: topic, ctx: ctx, limit: 8, random: true),
                                                          existing: deck.map(\.term))
            var defs = topic.definitions
            for c in new where !defs.contains(where: { $0.term.caseInsensitiveCompare(c.term) == .orderedSame }) { defs.append(c) }
            topic.definitionsJSON = (try? String(data: JSONEncoder().encode(defs), encoding: .utf8)) ?? topic.definitionsJSON
            topic.keyTerms = Array(Set(topic.keyTerms + new.map(\.term))).sorted()
            try? ctx.save()
            withAnimation(Theme.ease) { deck = makeDeck() }
        } catch { self.error = error.localizedDescription }
    }

    private var header: some View {
        HStack(spacing: 16) {
            ProgressRing(progress: topic.mastery).frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(topic.title).font(.title2.weight(.semibold))
                Text(topic.isLearned ? "Gut beherrscht" : (topic.timesStudied == 0 ? "Noch nicht gelernt" : "In Arbeit"))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("Wiederholung \(topic.dueDate.formatted(.relative(presentation: .named)))")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private var reviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Wie gut kannst du das Thema").font(.headline.weight(.medium))
            if reviewed {
                Text("Gespeichert · nächste Wiederholung \(topic.dueDate.formatted(.relative(presentation: .named)))")
                    .font(.subheadline).foregroundStyle(Theme.success)
            } else {
                HStack(spacing: 8) {
                    rateButton("Nochmal", 1)
                    rateButton("Schwer", 3)
                    rateButton("Gut", 4)
                    rateButton("Leicht", 5)
                }
            }
        }
        .card()
    }

    private func rateButton(_ title: String, _ quality: Int) -> some View {
        Button {
            withAnimation(Theme.ease) {
                LearningEngine.review(topic, quality: quality)
                try? ctx.save()
                reviewed = true
            }
        } label: {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(SecondaryButtonStyle(fullWidth: true))
    }

    private func explainButton(_ style: TutorService.Style, _ title: String) -> some View {
        Button(title) { Task { await explain(style) } }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(explaining || !AppSettings.shared.hasAIKey)
    }

    private func explain(_ style: TutorService.Style) async {
        explaining = true
        defer { explaining = false }
        do {
            let text = try await StudyAI.explain(topic: topic.title, summary: topic.summary,
                                                 context: QuizSession.context(for: topic, ctx: ctx), style: style)
            withAnimation(Theme.easeEnter) { explanation = text }
        } catch { self.error = error.localizedDescription }
    }

    private func makeVisual() async {
        generatingVisual = true
        defer { generatingVisual = false }
        do {
            if let v = try await StudyAI.generateVisual(topic: topic.title, summary: topic.summary,
                                                        context: QuizSession.context(for: topic, ctx: ctx)) {
                withAnimation(Theme.easeEnter) { topic.visualJSON = v.json }
                try? ctx.save()
            } else {
                error = "Für dieses Thema passt keine Grafik."
            }
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Karteikarten

struct FlashcardsView: View {
    let cards: [TermDefinition]
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var flipped = false
    @State private var order: [Int] = []
    @State private var seen = Set<Int>()

    private var card: TermDefinition { cards[order.isEmpty ? index : order[index]] }

    var body: some View {
        NavigationStack {
            if cards.isEmpty {
                EmptyStateView(symbol: "rectangle.on.rectangle", title: "Keine Karteikarten",
                               message: "Zu diesem Thema wurden noch keine Fachbegriffe erkannt.")
                    .toolbar { Button("Fertig") { dismiss() } }
            } else {
            VStack(spacing: 24) {
                Text("\(index + 1) von \(cards.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                ZStack {
                    cardFace(text: card.term, label: "Begriff", isTerm: true)
                        .opacity(flipped ? 0 : 1)
                    cardFace(text: card.definition, label: "Erklärung", isTerm: false)
                        .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                        .opacity(flipped ? 1 : 0)
                }
                .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0))
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.4)) { flipped.toggle() }
                    if flipped && seen.insert(index).inserted { ProfileStore.shared.recordCard() }
                }
                .padding(.horizontal, 20)

                HStack(spacing: 40) {
                    Button { move(-1) } label: { Image(systemName: "chevron.left").font(.title3).frame(width: 48, height: 48).background(Theme.raised, in: Circle()) }
                        .disabled(index == 0)
                    Button { move(1) } label: { Image(systemName: "chevron.right").font(.title3).frame(width: 48, height: 48).background(Theme.raised, in: Circle()) }
                        .disabled(index >= cards.count - 1)
                }
                .foregroundStyle(.primary)
                Text("Zum Umdrehen auf die Karte tippen").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppBackground())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { order = Array(cards.indices).shuffled(); index = 0; flipped = false; seen = [] } label: {
                        Image(systemName: "shuffle")
                    }
                    .accessibilityLabel("Mischen")
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { dismiss() } }
            }
            }
        }
    }

    private func move(_ d: Int) {
        flipped = false
        withAnimation(Theme.ease) { index = max(0, min(cards.count - 1, index + d)) }
    }

    /// Karteikarte wie echtes Papier: hell, feine Linie, Begriff mit Textmarker.
    private func cardFace(text: String, label: String, isTerm: Bool) -> some View {
        VStack(spacing: 16) {
            Text(label).font(.footnote).foregroundStyle(Color(hex: "#6B6860"))
            if isTerm {
                Text(text).font(.title.weight(.semibold)).multilineTextAlignment(.center).highlighter()
            } else {
                Text(text).font(.title3).multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(Color(hex: "#1D1C1A"))
        .padding(32)
        .frame(maxWidth: .infinity, minHeight: 300)
        .background(Color(hex: "#FBF8F1"), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .top) {
            Rectangle().fill(Color(hex: "#D98C7A").opacity(0.5)).frame(height: 1).padding(.top, 48)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
    }
}
