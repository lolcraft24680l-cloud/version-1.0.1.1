import SwiftUI
import SwiftData

struct QuizSessionView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var session: QuizSession
    @State private var saved = false
    @State private var showCalc = false

    init(config: QuizConfig) {
        _session = State(initialValue: QuizSession(config: config))
    }

    var body: some View {
        NavigationStack {
            Group {
                if session.isPreparing {
                    VStack(spacing: 14) {
                        ProgressView().controlSize(.large)
                        Text(session.prepareMessage.isEmpty ? "Quiz wird vorbereitet …" : session.prepareMessage)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if session.isFinished && !session.asked.isEmpty {
                    ResultView(session: session) { dismiss() }
                } else if let q = session.current {
                    QuestionScreen(session: session, question: q)
                        .id(q.id)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 12)),
                                                removal: .opacity))
                } else {
                    EmptyStateView(symbol: "questionmark.circle", title: "Keine Fragen gefunden",
                                   message: "Für diese Auswahl gibt es noch keine Fragen. Analysiere Dokumente oder trage einen Groq-Schlüssel ein, damit neue Fragen erzeugt werden.")
                }
            }
            .animation(Theme.easeEnter, value: session.current?.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppBackground())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { finishAndClose() } label: { Image(systemName: "xmark") }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 2) {
                        Text(session.config.title).font(.subheadline.weight(.medium)).lineLimit(1)
                        if !session.isFinished && session.current != nil {
                            Text("Frage \(min(session.questionNumber, session.config.count)) von \(session.total)")
                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if let limit = session.timeLimit, !session.isFinished {
                            ExamTimer(start: session.startedAt, limit: limit) {
                                session.finish(ctx: ctx); saved = true
                            }
                        }
                        if !session.isFinished {
                            Button { showCalc = true } label: { Image(systemName: "plus.forwardslash.minus") }
                                .accessibilityLabel("Taschenrechner")
                        }
                    }
                }
            }
            .sheet(isPresented: $showCalc) { CalculatorView() }
        }
        .task { await session.prepare(ctx: ctx) }
        .onChange(of: session.isFinished) { _, done in
            if done && !saved { session.finish(ctx: ctx); saved = true }
        }
        .interactiveDismissDisabled()
    }

    private func finishAndClose() {
        if !saved { session.finish(ctx: ctx); saved = true }
        dismiss()
    }
}

// MARK: - Frage

struct QuestionScreen: View {
    let session: QuizSession
    let question: QuizQuestion
    @Environment(\.modelContext) private var ctx
    @State private var text = ""
    @State private var chosen: String?
    @State private var matching: [String: String] = [:]
    @State private var order: [String] = []
    @State private var shuffled: [String] = []
    @State private var rights: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ProgressBar(value: session.progress, tint: Theme.accent).padding(.top, 4)
                HStack {
                    Text(question.type.label).font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(0..<3, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 1)
                                .fill(i < question.difficulty ? Color.primary.opacity(0.6) : Color.primary.opacity(0.12))
                                .frame(width: 10, height: 3)
                        }
                    }
                    .accessibilityLabel("Schwierigkeit \(question.difficulty) von 3")
                }
                Text(question.prompt).font(.title3.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)

                answerArea

                if let fb = session.feedback { feedbackCard(fb) }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 88)
        }
        .safeAreaInset(edge: .bottom) { bottomButton.padding(.horizontal, 20).padding(.bottom, 8) }
        .onAppear(perform: setup)
    }

    private func setup() {
        shuffled = question.options.shuffled()
        if question.type == .matching {
            rights = question.options.compactMap { $0.components(separatedBy: "::").last }.shuffled()
        }
        if question.type == .trueFalse { shuffled = ["Richtig", "Falsch"] }
    }

    @ViewBuilder private var answerArea: some View {
        let locked = session.feedback != nil
        switch question.type {
        case .multipleChoice, .trueFalse:
            VStack(spacing: 8) {
                ForEach(shuffled, id: \.self) { option in
                    Button {
                        guard !locked else { return }
                        chosen = option
                        Task { await session.submit(.choice(option), ctx: ctx) }
                    } label: { optionRow(option, locked: locked) }
                    .buttonStyle(.plain)
                }
            }
        case .cloze:
            if shuffled.count >= 2 {
                FlowLayout(spacing: 8) {
                    ForEach(shuffled, id: \.self) { option in
                        Button {
                            guard !locked else { return }
                            chosen = option
                            Task { await session.submit(.choice(option), ctx: ctx) }
                        } label: {
                            let right = QuizSession.normalized(option) == QuizSession.normalized(question.answer)
                            Text(option).font(.body)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(locked && right ? Theme.success : (locked && chosen == option ? Theme.danger : (chosen == option ? Color.primary.opacity(0.5) : Theme.hairline)),
                                                  lineWidth: locked && (right || chosen == option) ? 1.5 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            } else {
                TextField("Fehlendes Wort", text: $text)
                    .padding(12)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
                    .disabled(locked)
                    .onSubmit { Task { await session.submit(.text(text), ctx: ctx) } }
            }
        case .freeText:
            TextEditor(text: $text)
                .frame(minHeight: 140)
                .padding(8)
                .scrollContentBackground(.hidden)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
                .disabled(locked)
            if session.isGrading { ProgressView("Antwort wird bewertet …") }
        case .matching:
            VStack(spacing: 8) {
                ForEach(question.options.compactMap { $0.components(separatedBy: "::").first }, id: \.self) { left in
                    HStack {
                        Text(left).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
                        Menu {
                            ForEach(rights, id: \.self) { r in Button(r) { matching[left] = r } }
                        } label: {
                            Text(matching[left] ?? "Zuordnen")
                                .font(.subheadline)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                                .foregroundStyle(matching[left] == nil ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
                        }
                        .disabled(locked)
                    }
                }
            }
        case .ordering:
            VStack(alignment: .leading, spacing: 8) {
                Text("Tippe die Schritte in der richtigen Reihenfolge an").font(.footnote).foregroundStyle(.secondary)
                ForEach(shuffled, id: \.self) { item in
                    let pos = order.firstIndex(of: item)
                    Button {
                        guard !locked else { return }
                        if let p = pos { order.remove(at: p) } else { order.append(item) }
                    } label: {
                        HStack(spacing: 12) {
                            Text(pos.map { "\($0 + 1)" } ?? "–")
                                .font(.subheadline.weight(.medium).monospacedDigit())
                                .frame(width: 28, height: 28)
                                .background(pos == nil ? Theme.raised : Theme.ink, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .foregroundStyle(pos == nil ? Color.secondary : Theme.onInk)
                            Text(item).font(.subheadline).multilineTextAlignment(.leading)
                            Spacer()
                        }
                        .padding(12)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func optionRow(_ option: String, locked: Bool) -> some View {
        let isCorrect = QuizSession.normalized(option) == QuizSession.normalized(question.answer)
        let isChosen = chosen == option
        let marked = locked ? (isCorrect || isChosen) : isChosen
        let color: Color = !locked ? Color.primary.opacity(0.5) : (isCorrect ? Theme.success : Theme.danger)
        return HStack {
            Text(option).font(.body).multilineTextAlignment(.leading)
            Spacer()
            if locked && isCorrect { Image(systemName: "checkmark").foregroundStyle(Theme.success) }
            if locked && isChosen && !isCorrect { Image(systemName: "xmark").foregroundStyle(Theme.danger) }
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(marked ? color : Theme.hairline, lineWidth: marked ? 1.5 : 1))
        .animation(Theme.ease, value: locked)
        .contentShape(Rectangle())
    }

    private func feedbackCard(_ fb: AnswerFeedback) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(fb.correct ? "Richtig" : "Nicht ganz", systemImage: fb.correct ? "checkmark" : "arrow.uturn.backward")
                    .font(.headline.weight(.medium))
                    .foregroundStyle(fb.correct ? Theme.success : Theme.danger)
                Spacer()
                if let r = session.lastReward, r.xp > 0 {
                    Text("+\(r.xp) XP")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Theme.accent.opacity(0.25), in: Capsule())
                        .transition(.scale.combined(with: .opacity))
                }
            }
            if !fb.correct || question.type == .freeText || question.type == .matching || question.type == .ordering {
                Text("Richtige Lösung").font(.footnote).foregroundStyle(.secondary)
                    .padding(.top, 4)
                Text(fb.correctAnswer).font(.subheadline.weight(.medium)).highlighter()
            }
            if !fb.explanation.isEmpty {
                MarkdownText(text: fb.explanation).font(.subheadline).foregroundStyle(.secondary)
            }
            if let s = fb.sourceLabel {
                SourceChip(source: SourceRef(kind: .document, title: s, page: nil, url: nil, documentID: nil))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
        .overlay(alignment: .leading) {
            Rectangle().fill(fb.correct ? Theme.success : Theme.danger).frame(width: 2).padding(.vertical, 12)
        }
        .transition(.opacity.combined(with: .offset(y: 6)))
    }

    @ViewBuilder private var bottomButton: some View {
        if session.feedback != nil {
            Button(session.asked.count >= session.config.count ? "Ergebnis anzeigen" : "Weiter") {
                withAnimation(Theme.easeEnter) { session.next() }
            }
            .buttonStyle(PrimaryButtonStyle())
        } else {
            switch question.type {
            case .freeText, .cloze where shuffled.count < 2:
                Button("Antwort abgeben") { Task { await session.submit(.text(text), ctx: ctx) } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || session.isGrading)
            case .matching:
                Button("Zuordnung prüfen") { Task { await session.submit(.matching(matching), ctx: ctx) } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(matching.count < question.options.count)
            case .ordering:
                Button("Reihenfolge prüfen") { Task { await session.submit(.ordering(order), ctx: ctx) } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(order.count < question.options.count)
            default:
                EmptyView()
            }
        }
    }
}

// MARK: - Timer

struct ExamTimer: View {
    let start: Date
    let limit: TimeInterval
    let onExpire: () -> Void
    @State private var expired = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tl in
            let left = max(0, limit - tl.date.timeIntervalSince(start))
            Label(String(format: "%d:%02d", Int(left) / 60, Int(left) % 60), systemImage: "timer")
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(left < 60 ? Theme.danger : .secondary)
                .onChange(of: left == 0) { _, isZero in
                    if isZero && !expired { expired = true; onExpire() }
                }
        }
    }
}

// MARK: - Ergebnis

struct ResultView: View {
    let session: QuizSession
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if session.config.mode == .exam {
                    // Die Note wie auf einem korrigierten Blatt
                    VStack(spacing: 8) {
                        Text("Note").font(.footnote).foregroundStyle(Color(hex: "#6B6860"))
                        Text(LearningEngine.germanGrade(session.score))
                            .font(.system(size: 72, weight: .regular, design: .serif))
                            .foregroundStyle(Color(hex: "#1D1C1A"))
                            .highlighter()
                        Text("\(session.correctCount) von \(session.asked.count) richtig")
                            .font(.subheadline.monospacedDigit()).foregroundStyle(Color(hex: "#4A4842"))
                    }
                    .padding(.vertical, 32)
                    .frame(maxWidth: .infinity)
                    .background(Color(hex: "#FBF8F1"), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(0.16), radius: 12, y: 6)
                    .padding(.top, 24)
                } else {
                    ProgressRing(progress: session.score, lineWidth: 8)
                        .frame(width: 120, height: 120)
                        .padding(.top, 32)
                }
                VStack(spacing: 4) {
                    Text(headline).font(.title2.weight(.semibold))
                    Text("\(session.correctCount) von \(session.asked.count) richtig · \(Int(Date().timeIntervalSince(session.startedAt) / 60)) Min")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                xpCard
                VStack(alignment: .leading, spacing: 8) {
                    Text("Lernplan angepasst").font(.headline.weight(.medium))
                    Text("Sichere Themen kommen später wieder, schwierige schon bald. So bleibt der Stoff hängen.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
                Button("Fertig", action: onClose).buttonStyle(PrimaryButtonStyle())
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
    }

    /// Punkte dieser Runde und Fortschritt zum nächsten Level.
    private var xpCard: some View {
        let profile = ProfileStore.shared
        let roundXP = (session.finishReward?.xp ?? 0)
        let level = profile.level
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(level.emoji) Level \(level.number) · \(level.title)").font(.headline.weight(.medium))
                Spacer()
                Text("\(profile.data.xp) XP").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            ProgressBar(value: profile.levelProgress, tint: Theme.accent)
            if roundXP > 0 {
                Text("+\(roundXP) XP Abschlussbonus").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var headline: String {
        switch session.score {
        case 0.9...: return "Fast alles sicher"
        case 0.7..<0.9: return "Gut gelernt"
        case 0.5..<0.7: return "Die Hälfte sitzt"
        default: return "Noch einmal üben"
        }
    }
}
