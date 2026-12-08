import SwiftUI
import SwiftData

/// Thema von Anfang an durcharbeiten: Einstieg → Schritte (Erklärung, eigenes Beispiel, Merksatz, kurze Frage) → Zusammenfassung → Quiz.
struct LessonView: View {
    let topic: Topic
    var onStartQuiz: (() -> Void)?
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var lesson: Lesson?
    @State private var loading = true
    @State private var page = 0            // 0 = Einstieg, 1…n = Schritte, n+1 = Abschluss
    @State private var answers: [Int: String] = [:]
    @State private var showCalc = false
    @State private var reward: ProfileStore.Reward?
    @State private var appearedAt = Date()

    private var stepCount: Int { lesson?.steps.count ?? 0 }
    private var lastPage: Int { stepCount + 1 }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    VStack(spacing: 14) {
                        ProgressView().controlSize(.large)
                        Text(AppSettings.shared.hasAIKey ? "Lektion wird vorbereitet …" : "Lektion wird aus deinen Unterlagen gebaut …")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let lesson {
                    VStack(spacing: 0) {
                        ProgressBar(value: Double(page) / Double(max(lastPage, 1)), tint: Theme.accent)
                            .padding(.horizontal, 20).padding(.top, 8)
                        ScrollView {
                            Group {
                                if page == 0 { intro(lesson) }
                                else if page <= stepCount { stepView(lesson.steps[page - 1], index: page - 1) }
                                else { finish(lesson) }
                            }
                            .id(page)
                            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 16)), removal: .opacity))
                            .padding(.horizontal, 20).padding(.vertical, 16)
                        }
                        .animation(Theme.easeEnter, value: page)
                        bottomBar
                    }
                }
            }
            .background(AppBackground())
            .navigationTitle(topic.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button { close() } label: { Image(systemName: "xmark") } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showCalc = true } label: { Image(systemName: "plus.forwardslash.minus") }
                        .accessibilityLabel("Taschenrechner")
                }
            }
            .sheet(isPresented: $showCalc) { CalculatorView() }
        }
        .task { await load(forceNew: false) }
    }

    // MARK: Seiten

    private func intro(_ l: Lesson) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionLabel("Lektion · \(stepCount) Schritte")
            Text(topic.title).font(.largeTitle.weight(.semibold)).highlighter()
            MarkdownText(text: l.intro).font(.body)
            if !topic.keyTerms.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Darum geht es").font(.headline.weight(.medium))
                    FlowLayout(spacing: 8) { ForEach(topic.keyTerms.prefix(12), id: \.self) { Chip(text: $0) } }
                }
                .card()
            }
            if !l.madeWithAI {
                Label("Ohne KI-Schlüssel wird die Lektion direkt aus deinen Unterlagen gebaut. Mit Groq-Schlüssel bekommst du eigene Beispiele und Erklärungen.",
                      systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func stepView(_ s: LessonStep, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionLabel("Schritt \(index + 1) von \(stepCount)")
            Text(s.title).font(.title2.weight(.semibold))
            MarkdownText(text: s.explanation).font(.body)

            if let ex = s.example, !ex.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Beispiel", systemImage: "lightbulb").font(.subheadline.weight(.medium))
                    MarkdownText(text: ex).font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }
            if let rule = s.rule, !rule.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Merke").font(.footnote).foregroundStyle(.secondary)
                    Text(rule).font(.body.weight(.medium)).highlighter()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color(hex: "#FBF8F1"), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundStyle(Color(hex: "#1D1C1A"))
            }
            if let check = s.check { checkView(check, index: index) }
        }
    }

    private func checkView(_ c: LessonCheck, index: Int) -> some View {
        let chosen = answers[index]
        return VStack(alignment: .leading, spacing: 10) {
            Label("Kurz geprüft", systemImage: "checkmark.circle").font(.subheadline.weight(.medium))
            Text(c.question).font(.body)
            ForEach(c.options, id: \.self) { o in
                let isRight = o == c.answer
                let marked = chosen != nil && (isRight || chosen == o)
                Button {
                    guard chosen == nil else { return }
                    withAnimation(Theme.ease) { answers[index] = o }
                    ProfileStore.shared.recordLessonCheck(correct: isRight)
                } label: {
                    HStack {
                        Text(o).multilineTextAlignment(.leading)
                        Spacer()
                        if chosen != nil && isRight { Image(systemName: "checkmark").foregroundStyle(Theme.success) }
                        if chosen == o && !isRight { Image(systemName: "xmark").foregroundStyle(Theme.danger) }
                    }
                    .padding(14)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(marked ? (isRight ? Theme.success : Theme.danger) : Theme.hairline, lineWidth: marked ? 1.5 : 1))
                }
                .buttonStyle(.plain)
            }
            if chosen != nil, !c.explanation.isEmpty {
                Text(c.explanation).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private func finish(_ l: Lesson) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("🎓").font(.system(size: 56))
            Text("Lektion geschafft").font(.title.weight(.semibold))
            if let reward, reward.xp > 0 { Text("+\(reward.xp) XP").font(.headline.monospacedDigit()).foregroundStyle(Theme.accentInk) }
            if !l.recap.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Das solltest du jetzt können").font(.headline.weight(.medium))
                    MarkdownText(text: l.recap).font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }
            Text("Im Quiz bekommst du jetzt neue Fragen und eigene Beispiele zu diesem Thema – so prüfst du, ob du die Regeln anwenden kannst.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button { Task { await load(forceNew: true) } } label: {
                Label("Mit neuen Beispielen wiederholen", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SecondaryButtonStyle(fullWidth: true))
        }
    }

    @ViewBuilder private var bottomBar: some View {
        let needsAnswer = page >= 1 && page <= stepCount && lesson?.steps[page - 1].check != nil && answers[page - 1] == nil
        HStack(spacing: 10) {
            if page > 0 && page <= lastPage {
                Button { withAnimation(Theme.easeEnter) { page -= 1 } } label: { Image(systemName: "chevron.left").frame(width: 22) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if page < lastPage {
                Button(needsAnswer ? "Erst die Frage beantworten" : (page == 0 ? "Los geht's" : "Weiter")) {
                    withAnimation(Theme.easeEnter) { page += 1 }
                    if page == lastPage { complete() }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(needsAnswer)
            } else {
                Button("Quiz starten") {
                    let start = onStartQuiz
                    dismiss()
                    start?()
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(Theme.background.opacity(0.94))
    }

    // MARK: Logik

    private func load(forceNew: Bool) async {
        loading = true
        let l = await LessonBuilder.lesson(for: topic, ctx: ctx, forceNew: forceNew)
        lesson = l
        answers = [:]
        page = 0
        loading = false
    }

    private func complete() {
        guard reward == nil else { return }
        let first = !LessonStore.isCompleted(topic.id)
        LessonStore.markCompleted(topic.id)
        reward = first ? ProfileStore.shared.recordLesson() : ProfileStore.Reward(xp: 0, levelUp: nil, badges: [])
        if topic.timesStudied == 0 { LearningEngine.review(topic, quality: 3) }
        try? ctx.save()
    }

    private func close() {
        LearningEngine.addStudyTime(seconds: Date().timeIntervalSince(appearedAt), ctx: ctx)
        dismiss()
    }
}
