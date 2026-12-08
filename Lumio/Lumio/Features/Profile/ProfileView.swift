import SwiftUI
import SwiftData
import UIKit

/// Profil: Avatar, Name, Level mit Punkten, Statistik und Abzeichen.
struct ProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \StudyDay.day) private var days: [StudyDay]
    @Query private var topics: [Topic]
    @State private var settings = AppSettings.shared
    @State private var profile = ProfileStore.shared
    @State private var pickingAvatar = false
    @State private var showSettings = false

    static let avatars = ["🦊", "🐼", "🦁", "🐯", "🐨", "🐸", "🐙", "🦉", "🐧", "🦄", "🐲", "🐻",
                          "🐱", "🐶", "🐵", "🦖", "🐝", "🐬", "🚀", "⚽️", "🎧", "🎮", "📚", "🌟"]

    private var streak: Int { LearningEngine.streak(days: days) }
    private var minutesTotal: Int { Int(days.reduce(0) { $0 + $1.minutes }) }
    private var learnedTopics: Int { topics.filter(\.isLearned).count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    levelCard
                    statsGrid
                    badgesCard
                    personalCard
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .screenBackground()
            .navigationTitle("Profil")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Einstellungen")
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { dismiss() } }
            }
            .sheet(isPresented: $pickingAvatar) { avatarPicker }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .onAppear { profile.updateStreak(streak) }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Button { pickingAvatar = true } label: {
                Text(profile.data.avatar)
                    .font(.system(size: 64))
                    .frame(width: 112, height: 112)
                    .background(Theme.raised, in: Circle())
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "pencil")
                            .font(.caption.weight(.semibold))
                            .frame(width: 30, height: 30)
                            .background(Theme.ink, in: Circle())
                            .foregroundStyle(Theme.onInk)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Avatar ändern")
            Text(settings.userName.isEmpty ? "Dein Name" : settings.userName)
                .font(.title2.weight(.semibold))
            Text("Klasse \(settings.gradeLevel) · dabei seit \(profile.data.createdAt.formatted(.dateTime.month(.wide).year()))")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.top, 12)
    }

    private var levelCard: some View {
        let l = profile.level
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                Text(l.emoji).font(.system(size: 40))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Level \(l.number)").font(.footnote).foregroundStyle(.secondary)
                    Text(l.title).font(.title3.weight(.semibold))
                }
                Spacer()
                Text("\(profile.data.xp) XP").font(.headline.monospacedDigit())
            }
            ProgressBar(value: profile.levelProgress, tint: Theme.accent)
            if let next = l.nextXP {
                let nextLevel = ProfileStore.level(for: next)
                Text("Noch \(next - profile.data.xp) XP bis \(nextLevel.emoji) \(nextLevel.title)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text("XP gibt es für richtige Antworten (mehr bei schweren Fragen), Serien, abgeschlossene Lektionen, Quizze und Karteikarten.")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .card()
    }

    private var statsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            stat("🔥", "\(streak)", "Tage Serie")
            stat("✅", "\(Int(profile.accuracy * 100)) %", "Trefferquote")
            stat("❓", "\(profile.data.answers)", "Antworten")
            stat("🎯", "\(profile.data.quizzes)", "Quizze")
            stat("🎓", "\(profile.data.lessons)", "Lektionen")
            stat("⏱️", "\(minutesTotal)", "Minuten")
            stat("🗂️", "\(profile.data.cards)", "Karteikarten")
            stat("⭐️", "\(profile.data.perfectQuizzes)", "Fehlerfrei")
            stat("📘", "\(learnedTopics)", "Themen sicher")
        }
    }

    private func stat(_ emoji: String, _ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(emoji).font(.title3)
            Text(value).font(.headline.monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var badgesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Abzeichen").font(.headline.weight(.medium))
                Spacer()
                Text("\(profile.data.badges.count) / \(ProfileStore.Badge.allCases.count)")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 12) {
                ForEach(ProfileStore.Badge.allCases) { b in
                    let has = profile.data.badges.contains(b)
                    VStack(spacing: 4) {
                        Text(b.emoji).font(.system(size: 30))
                            .grayscale(has ? 0 : 1).opacity(has ? 1 : 0.35)
                        Text(b.title).font(.caption2.weight(.medium)).multilineTextAlignment(.center).lineLimit(2)
                        if !has { Text(b.hint).font(.system(size: 9)).foregroundStyle(.tertiary).multilineTextAlignment(.center).lineLimit(3) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 92, alignment: .top)
                }
            }
        }
        .card()
    }

    private var personalCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Persönliches").font(.headline.weight(.medium))
            TextField("Name", text: $settings.userName)
                .padding(12)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Stepper("Klassenstufe: \(settings.gradeLevel)", value: $settings.gradeLevel, in: 3...13)
            Stepper("Tagesziel: \(settings.dailyGoalMinutes) Min", value: $settings.dailyGoalMinutes, in: 5...180, step: 5)
        }
        .card()
    }

    private var avatarPicker: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 14) {
                    ForEach(Self.avatars, id: \.self) { a in
                        Button {
                            profile.setAvatar(a)
                            pickingAvatar = false
                        } label: {
                            Text(a).font(.system(size: 36))
                                .frame(width: 52, height: 52)
                                .background(a == profile.data.avatar ? Theme.accent.opacity(0.3) : Theme.raised, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            .navigationTitle("Avatar wählen")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}

/// Kleine Profilzeile für den Home-Bildschirm.
struct ProfileBadgeButton: View {
    @State private var profile = ProfileStore.shared
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(profile.data.avatar).font(.title3)
                Text("Lv. \(profile.level.number)").font(.caption.weight(.semibold).monospacedDigit())
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Theme.raised, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profil, Level \(profile.level.number)")
    }
}

/// Einblendung bei neuem Level oder Abzeichen.
struct CelebrationView: View {
    let reward: ProfileStore.Reward
    let onClose: () -> Void
    @State private var appear = false

    var body: some View {
        ZStack {
            Color.black.opacity(appear ? 0.55 : 0).ignoresSafeArea().onTapGesture(perform: onClose)
            VStack(spacing: 14) {
                if let l = reward.levelUp {
                    Text(l.emoji).font(.system(size: 84)).scaleEffect(appear ? 1 : 0.3)
                    Text("Level \(l.number)!").font(.title.weight(.bold))
                    Text("Du bist jetzt „\(l.title)“").font(.headline).foregroundStyle(.secondary)
                }
                if !reward.badges.isEmpty {
                    if reward.levelUp != nil { Divider().padding(.horizontal, 30) }
                    Text(reward.badges.count == 1 ? "Neues Abzeichen" : "Neue Abzeichen").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 18) {
                        ForEach(reward.badges) { b in
                            VStack(spacing: 4) {
                                Text(b.emoji).font(.system(size: 44)).scaleEffect(appear ? 1 : 0.3)
                                Text(b.title).font(.caption.weight(.medium))
                            }
                        }
                    }
                }
                Button("Weiter", action: onClose).buttonStyle(PrimaryButtonStyle()).padding(.top, 6)
            }
            .padding(28)
            .frame(maxWidth: 340)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 24, y: 10)
            .scaleEffect(appear ? 1 : 0.85)
            .opacity(appear ? 1 : 0)
        }
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.65)) { appear = true }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }
}
