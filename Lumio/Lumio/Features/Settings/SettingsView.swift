import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @State private var settings = AppSettings.shared
    @State private var sync = SyncService.shared
    @State private var keyDraft = AppSettings.shared.groqAPIKey
    @State private var models: [String] = []
    @State private var testState: String?
    @State private var testOK = false
    @State private var testing = false
    @State private var email = ""
    @State private var password = ""
    @State private var authError: String?
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Profil") {
                    TextField("Dein Vorname", text: $settings.userName)
                    Stepper("Klassenstufe: \(settings.gradeLevel)", value: $settings.gradeLevel, in: 3...13)
                    Stepper("Tagesziel: \(settings.dailyGoalMinutes) Min", value: $settings.dailyGoalMinutes, in: 5...180, step: 5)
                    Picker("Darstellung", selection: $settings.appearance) {
                        Text("System").tag("system")
                        Text("Dunkel").tag("dark")
                        Text("Hell").tag("light")
                    }
                }

                Section {
                    SecureField("gsk_…", text: $keyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { settings.groqAPIKey = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
                    HStack {
                        Button("Speichern und testen") { Task { await testKey() } }
                            .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty || testing)
                        Spacer()
                        if testing { ProgressView() }
                    }
                    if let testState {
                        Label(testState, systemImage: testOK ? "checkmark" : "xmark")
                            .font(.footnote).foregroundStyle(testOK ? Theme.success : Theme.danger)
                    }
                    Link("Kostenlosen Schlüssel holen auf console.groq.com", destination: URL(string: "https://console.groq.com/keys")!)
                        .font(.footnote)
                } header: {
                    Text("Groq-API")
                } footer: {
                    Text("Der Schlüssel liegt verschlüsselt im Schlüsselbund dieses iPhones, nie im Code oder auf GitHub.")
                }

                Section {
                    modelPicker("Hauptmodell (Analyse, Tutor, Quiz)", selection: $settings.groqModel)
                    modelPicker("Schnelles Modell (Bewertung)", selection: $settings.groqFastModel)
                    TextField("Vision-Modell (optional, für Bildanalyse)", text: $settings.visionModel)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Verfügbare Modelle laden") { Task { await loadModels() } }
                    Button("Standard wiederherstellen") {
                        settings.groqModel = AppSettings.defaultModel
                        settings.groqFastModel = AppSettings.defaultFastModel
                    }
                    Toggle("Ergänzende Internetrecherche", isOn: $settings.webResearchEnabled)
                } header: {
                    Text("Modelle und Recherche")
                } footer: {
                    Text("Standard ist \(AppSettings.defaultModel). Groq ändert sein Angebot regelmäßig. Lade die Liste neu, falls ein Modell verschwindet. Die Internetrecherche nutzt Wikipedia und DuckDuckGo.")
                }

                Section {
                    TextField("Supabase-URL (https://xyz.supabase.co)", text: $settings.supabaseURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    TextField("Supabase anon key", text: $settings.supabaseAnonKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if sync.isLoggedIn {
                        LabeledContent("Angemeldet", value: sync.email ?? "")
                        Button {
                            Task { await sync.sync(ctx: ctx) }
                        } label: {
                            HStack {
                                Text("Jetzt synchronisieren")
                                Spacer()
                                if sync.isSyncing { ProgressView() }
                            }
                        }
                        if let last = sync.lastSync {
                            Text("Zuletzt: \(last.formatted(.relative(presentation: .named)))").font(.footnote).foregroundStyle(.secondary)
                        }
                        if let e = sync.lastError { Text(e).font(.footnote).foregroundStyle(Theme.danger) }
                        Button("Abmelden", role: .destructive) { sync.signOut() }
                    } else if sync.isConfigured {
                        TextField("E-Mail", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                        SecureField("Passwort", text: $password)
                        HStack {
                            Button("Anmelden") { Task { await auth(signUp: false) } }
                            Spacer()
                            Button("Registrieren") { Task { await auth(signUp: true) } }
                        }
                        .buttonStyle(.borderless)
                        if let authError { Text(authError).font(.footnote).foregroundStyle(Theme.danger) }
                    }
                } header: {
                    Text("Konto und Synchronisierung")
                } footer: {
                    Text("Optional. Gleicht Dokumente, Themen und Lernfortschritt über dein eigenes kostenloses Supabase-Projekt zwischen deinen Geräten ab. Die Anleitung steht im README.")
                }

                Section("Daten") {
                    Button("Alle Lerndaten zurücksetzen", role: .destructive) { confirmReset = true }
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fertig") { commitKey(); dismiss() } }
            .confirmationDialog("Alle Lerndaten löschen", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Alles löschen", role: .destructive) { resetAll() }
            } message: { Text("Dokumente, Themen, Quizfragen und Statistiken werden auf diesem Gerät gelöscht.") }
        }
    }

    @ViewBuilder private func modelPicker(_ title: String, selection: Binding<String>) -> some View {
        if models.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                TextField("Modell-ID", text: selection).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        } else {
            Picker(title, selection: selection) {
                ForEach(Array(Set(models + [selection.wrappedValue])).sorted(), id: \.self) { Text($0).tag($0) }
            }
        }
    }

    private func commitKey() {
        let k = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if k != settings.groqAPIKey { settings.groqAPIKey = k }
    }

    private func testKey() async {
        commitKey()
        testing = true
        defer { testing = false }
        do {
            let reply = try await GroqClient().complete([.user("Antworte nur mit: OK")], maxTokens: 50)
            _ = reply
            testOK = true
            testState = "Verbunden mit \(settings.groqModel)"
            await loadModels()
        } catch {
            testOK = false
            testState = error.localizedDescription
        }
    }

    private func loadModels() async {
        commitKey()
        if let list = try? await GroqClient().listModels(), !list.isEmpty { models = list }
    }

    private func auth(signUp: Bool) async {
        authError = nil
        do {
            if signUp { try await sync.signUp(email: email, password: password) }
            else { try await sync.signIn(email: email, password: password) }
            password = ""
            await sync.sync(ctx: ctx)
        } catch { authError = error.localizedDescription }
    }

    private func resetAll() {
        if let docs = try? ctx.fetch(FetchDescriptor<StudyDocument>()) { docs.forEach { FileStore.delete($0.fileName) } }
        try? ctx.delete(model: DocChunk.self)
        try? ctx.delete(model: QuizQuestion.self)
        try? ctx.delete(model: AnswerLog.self)
        try? ctx.delete(model: QuizResult.self)
        try? ctx.delete(model: ChatMessage.self)
        try? ctx.delete(model: StudyDay.self)
        try? ctx.delete(model: Topic.self)
        try? ctx.delete(model: StudyDocument.self)
        try? ctx.delete(model: Subject.self)
        try? ctx.save()
    }
}

// MARK: - Onboarding

struct OnboardingView: View {
    @State private var settings = AppSettings.shared
    @State private var page = 0
    @State private var name = ""
    @State private var key = ""

    var body: some View {
        ZStack {
            AppBackground()
            VStack(spacing: 24) {
                TabView(selection: $page) {
                    intro(mark: 1, title: "Lernen aus deinen eigenen Unterlagen",
                          text: "Lade Arbeitsblätter, Hefteinträge und PDFs hoch. Lumio erklärt sie dir, fragt dich ab und plant die Wiederholung.").tag(0)
                    intro(mark: 3, title: "Jede Antwort mit Seite",
                          text: "PDFs, Fotos und Scans werden gelesen, auch per Texterkennung. Themen werden erkannt und mit der Seite verknüpft, auf der sie stehen.").tag(1)
                    intro(mark: 5, title: "Wiederholen, bevor es weg ist",
                          text: "Quiz, Prüfungssimulation und Spaced Repetition. Was du sicher kannst, kommt später wieder, der Rest schon bald.").tag(2)
                    setup.tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))

                Button(page < 3 ? "Weiter" : "Fertig einrichten") {
                    if page < 3 { withAnimation(Theme.easeEnter) { page += 1 } } else { finish() }
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
        }
    }

    private func intro(mark: Int, title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            PaperSheet(highlightedLine: mark)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 16)
            Text(title).font(.title.weight(.semibold))
            Text(text).font(.body).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24)
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Kurz einrichten").font(.title.weight(.semibold))
            TextField("Dein Vorname", text: $name)
                .padding(14).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
            VStack(alignment: .leading, spacing: 6) {
                SecureField("Groq-API-Schlüssel (gsk_…)", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(14).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
                Text("Kostenlos auf console.groq.com. Ohne Schlüssel arbeitet die App mit einer einfacheren Offline-Analyse. Du kannst ihn später in den Einstellungen eintragen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Stepper("Klassenstufe: \(settings.gradeLevel)", value: $settings.gradeLevel, in: 3...13)
                .padding(14).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
        }
        .padding(24)
    }

    private func finish() {
        settings.userName = name.trimmingCharacters(in: .whitespaces)
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty { settings.groqAPIKey = k }
        settings.hasOnboarded = true
    }
}

/// Ein Blatt Schulpapier mit Linien und einem Textmarker-Strich – das Bild der Lumio-Welt.
struct PaperSheet: View {
    var highlightedLine = 2
    private let widths: [CGFloat] = [0.55, 0.92, 0.84, 0.95, 0.7, 0.88, 0.6]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: "#2A2925")).frame(width: 120, height: 8)
                .padding(.bottom, 6)
            ForEach(0..<widths.count, id: \.self) { i in
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        if i == highlightedLine {
                            Rectangle().fill(Theme.accent.opacity(0.7))
                                .frame(width: geo.size.width * widths[i] + 8, height: 12)
                                .offset(x: -4)
                        }
                        RoundedRectangle(cornerRadius: 1).fill(Color(hex: "#8A867C").opacity(0.55))
                            .frame(width: geo.size.width * widths[i], height: 4)
                    }
                }
                .frame(height: 12)
            }
        }
        .padding(24)
        .frame(width: 240, height: 280, alignment: .topLeading)
        .background(Color(hex: "#FBF8F1"))
        .overlay(alignment: .leading) {
            Rectangle().fill(Color(hex: "#D98C7A").opacity(0.45)).frame(width: 1).padding(.leading, 14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
        .rotationEffect(.degrees(-3))
        .accessibilityHidden(true)
    }
}
