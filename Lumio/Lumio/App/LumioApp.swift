import SwiftUI
import SwiftData

@main
struct LumioApp: App {
    let container: ModelContainer

    init() {
        let schema = Schema(allModelTypes)
        let config = ModelConfiguration("Lumio", schema: schema)
        do {
            container = try ModelContainer(for: schema, configurations: [config])
        } catch {
            // Fallback: falls die Datenbank beschädigt ist, mit frischem Speicher starten
            let url = config.url
            try? FileManager.default.removeItem(at: url)
            container = try! ModelContainer(for: schema, configurations: [config])
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .onAppear { ProcessingService.shared.configure(container: container) }
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = AppSettings.shared
    @State private var tab: AppTab = .home
    @State private var sessionStart = Date()
    @State private var showSplash = true
    @State private var profile = ProfileStore.shared

    var body: some View {
        ZStack {
            tabs
            if let reward = profile.celebration, !showSplash {
                CelebrationView(reward: reward) { withAnimation(Theme.ease) { profile.celebration = nil } }
                    .transition(.opacity)
                    .zIndex(2)
            }
            if showSplash {
                SplashView()
                    .transition(.opacity)
                    .zIndex(3)
            }
        }
        .task {
            // Logo beim Start 2,5 Sekunden zeigen
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation(.easeOut(duration: 0.45)) { showSplash = false }
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            HomeView(tab: $tab)
                .tabItem { Label("Home", systemImage: "house.fill") }.tag(AppTab.home)
            LearnView()
                .tabItem { Label("Lernen", systemImage: "books.vertical.fill") }.tag(AppTab.learn)
            TutorView()
                .tabItem { Label("KI-Tutor", systemImage: "text.bubble.fill") }.tag(AppTab.tutor)
            QuizHomeView()
                .tabItem { Label("Quiz", systemImage: "checkmark.circle.fill") }.tag(AppTab.quiz)
            LibraryView()
                .tabItem { Label("Bibliothek", systemImage: "folder.fill") }.tag(AppTab.library)
        }
        .tint(Theme.ink)
        .preferredColorScheme(settings.appearance == "dark" ? .dark : (settings.appearance == "light" ? .light : nil))
        .fullScreenCover(isPresented: Binding(get: { !settings.hasOnboarded && !showSplash }, set: { _ in })) {
            OnboardingView()
        }
        .task { await SyncService.shared.sync(ctx: ctx) }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                sessionStart = Date()
            case .background:
                Task { await SyncService.shared.sync(ctx: ctx) }
            default: break
            }
        }
    }
}

enum AppTab: Hashable { case home, learn, tutor, quiz, library }

/// Startbildschirm: Lumio-Logo auf Schwarz, weich eingeblendet mit leichtem Leuchten.
struct SplashView: View {
    @State private var appear = false
    @State private var glow = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Image("LumioLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 260, height: 260)
                .shadow(color: .white.opacity(glow ? 0.35 : 0.05), radius: glow ? 28 : 8)
                .scaleEffect(appear ? 1 : 0.92)   // startet in der Größe des System-Startbilds → kein Flackern
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.2)) { appear = true }
            withAnimation(.easeInOut(duration: 1.1).delay(0.5).repeatForever(autoreverses: true)) { glow = true }
        }
        .accessibilityLabel("Lumio – die smarte Lern-App")
    }
}
