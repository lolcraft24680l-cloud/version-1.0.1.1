import SwiftUI
import SwiftData

struct TutorView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \ChatMessage.date) private var messages: [ChatMessage]
    @Query(sort: \StudyDocument.createdAt, order: .reverse) private var documents: [StudyDocument]
    @State private var input = ""
    @State private var style: TutorService.Style = .normal
    @State private var scope: UUID?
    @State private var thinking = false
    @State private var error: String?
    @State private var openedAt = Date()
    @FocusState private var focused: Bool

    private let suggestions = [
        "Fasse das Thema zusammen",
        "Was kommt in der Klassenarbeit dran",
        "Erkläre mir Seite 1",
        "Erkläre es wie für eine 10-Jährige",
        "Stell mir eine Kontrollfrage"
    ]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if messages.isEmpty { intro }
                        ForEach(messages) { m in
                            MessageBubble(message: m).id(m.id)
                        }
                        if thinking {
                            HStack(spacing: 8) {
                                TypingDots()
                                Text("Durchsuche deine Unterlagen …").font(.footnote).foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .id("thinking")
                        }
                        if let error {
                            Text(error).font(.footnote).foregroundStyle(Theme.danger).padding(.horizontal)
                        }
                        Color.clear.frame(height: 8).id("bottom")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _, _ in withAnimation(Theme.ease) { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: thinking) { _, _ in withAnimation(Theme.ease) { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .screenBackground()
            .navigationTitle("KI-Tutor")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Erklärstil", selection: $style) {
                            ForEach(TutorService.Style.allCases) { Text($0.label).tag($0) }
                        }
                        Picker("Unterlagen", selection: $scope) {
                            Text("Alle Unterlagen").tag(UUID?.none)
                            ForEach(documents.filter { $0.status == .ready }) { d in Text(d.title).tag(Optional(d.id)) }
                        }
                        Divider()
                        Button("Verlauf löschen", role: .destructive) {
                            messages.forEach { ctx.delete($0) }
                            try? ctx.save()
                        }
                    } label: {
                        Chip(text: style.label, systemImage: "slider.horizontal.3")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { inputBar }
            .onAppear { openedAt = Date() }
            .onDisappear { LearningEngine.addStudyTime(seconds: Date().timeIntervalSince(openedAt), ctx: ctx) }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Fragen zu deinen Unterlagen").font(.title3.weight(.medium))
            Text("Antworten kommen zuerst aus deinen eigenen Unterlagen, mit Dokument und Seite. Fehlt dort etwas, ergänzt der Tutor es aus dem Internet und kennzeichnet das.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !AppSettings.shared.hasAIKey {
                Label("Ohne Groq-Schlüssel zeigt der Tutor nur passende Textstellen. Den Schlüssel trägst du unter Home → Einstellungen ein.", systemImage: "key")
                    .font(.footnote).foregroundStyle(Theme.warning)
            }
            FlowLayout(spacing: 8) {
                ForEach(suggestions, id: \.self) { s in
                    Button { send(s) } label: { Chip(text: s) }.buttonStyle(.plain)
                }
            }
        }
        .card()
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Frage zu deinem Schulstoff", text: $input, axis: .vertical)
                .lineLimit(1...5)
                .focused($focused)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline))
                .submitLabel(.send)
                .onSubmit { send(input) }
            Button { send(input) } label: {
                Image(systemName: "arrow.up")
                    .font(.body.weight(.medium))
                    .frame(width: 44, height: 44)
                    .background(Theme.ink, in: Circle())
                    .foregroundStyle(Theme.onInk)
            }
            .accessibilityLabel("Senden")
            .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || thinking)
            .opacity(input.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
            .animation(Theme.ease, value: input.isEmpty)
        }
        .padding(.horizontal, 16)
        .background(Theme.background.opacity(0.94))
        .padding(.vertical, 8)
    }

    private func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !thinking else { return }
        input = ""
        error = nil
        let history = Array(messages.suffix(8))
        ctx.insert(ChatMessage(role: .user, text: question))
        try? ctx.save()
        thinking = true
        Task {
            defer { thinking = false }
            do {
                let reply = try await TutorService.answer(question: question, history: history, style: style,
                                                          scopeDocumentID: scope, ctx: ctx)
                ctx.insert(ChatMessage(role: .assistant, text: reply.answer, sources: reply.sources, visualJSON: reply.visual?.json))
                if let web = reply.webAnswer {
                    ctx.insert(ChatMessage(role: .assistant, text: MessageBubble.webPrefix + web, sources: reply.webSources))
                }
                try? ctx.save()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    @Environment(\.openURL) private var openURL

    static let webPrefix = "**Ergänzung aus dem Internet**\n\n"
    private var isWeb: Bool { message.text.hasPrefix(Self.webPrefix) || message.text.hasPrefix("🌐 " + Self.webPrefix) }
    private var bodyText: String {
        guard isWeb else { return message.text }
        return message.text.replacingOccurrences(of: "🌐 ", with: "").replacingOccurrences(of: Self.webPrefix, with: "")
    }

    var body: some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: 50)
                Text(message.text)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Theme.raised, in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 4, topTrailingRadius: 16))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if isWeb {
                    Label("Ergänzung aus dem Internet", systemImage: "globe")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                MarkdownText(text: bodyText).textSelection(.enabled)
                if let spec = VisualSpec.from(json: message.visualJSON) {
                    VisualView(spec: spec)
                        .padding(12)
                        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                let sources = message.sources
                if !sources.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(sources) { s in
                            if let url = s.url.flatMap({ URL(string: $0) }) {
                                Button { openURL(url) } label: { SourceChip(source: s) }.buttonStyle(.plain)
                            } else {
                                SourceChip(source: s)
                            }
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline))
            .overlay(alignment: .leading) {
                if isWeb {
                    Rectangle().fill(Color.primary.opacity(0.25)).frame(width: 2).padding(.vertical, 16)
                }
            }
            .padding(.trailing, 20)
        }
    }
}

struct TypingDots: View {
    @State private var on = false
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(Color.secondary).frame(width: 6, height: 6)
                    .opacity(on ? 1 : 0.3)
                    .animation(.easeInOut(duration: 0.6).repeatForever().delay(Double(i) * 0.2), value: on)
            }
        }
        .onAppear { on = true }
    }
}
