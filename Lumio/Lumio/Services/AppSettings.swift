import Foundation
import Security
import Observation

/// Einstellungen der App. Der Groq-API-Schlüssel liegt ausschließlich in der iOS-Keychain –
/// er steht nie im Quellcode oder im Repository.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    var userName: String { didSet { defaults.set(userName, forKey: "userName") } }
    var groqModel: String { didSet { defaults.set(groqModel, forKey: "groqModel") } }
    var groqFastModel: String { didSet { defaults.set(groqFastModel, forKey: "groqFastModel") } }
    var visionModel: String { didSet { defaults.set(visionModel, forKey: "visionModel") } }
    var groqBaseURL: String { didSet { defaults.set(groqBaseURL, forKey: "groqBaseURL") } }
    var webResearchEnabled: Bool { didSet { defaults.set(webResearchEnabled, forKey: "webResearch") } }
    var dailyGoalMinutes: Int { didSet { defaults.set(dailyGoalMinutes, forKey: "dailyGoal") } }
    var gradeLevel: Int { didSet { defaults.set(gradeLevel, forKey: "gradeLevel") } }
    var explainStyle: String { didSet { defaults.set(explainStyle, forKey: "explainStyle") } }
    var appearance: String { didSet { defaults.set(appearance, forKey: "appearance") } }
    var hasOnboarded: Bool { didSet { defaults.set(hasOnboarded, forKey: "hasOnboarded") } }

    // Optionale Synchronisierung (Supabase)
    var supabaseURL: String { didSet { defaults.set(supabaseURL, forKey: "supabaseURL") } }
    var supabaseAnonKey: String { didSet { defaults.set(supabaseAnonKey, forKey: "supabaseAnonKey") } }

    var groqAPIKey: String {
        didSet { Keychain.set(groqAPIKey, for: "groqAPIKey") }
    }

    var hasAIKey: Bool { !groqAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    static let defaultModel = "openai/gpt-oss-120b"
    static let defaultFastModel = "openai/gpt-oss-20b"

    private init() {
        userName = defaults.string(forKey: "userName") ?? ""
        groqModel = defaults.string(forKey: "groqModel") ?? AppSettings.defaultModel
        groqFastModel = defaults.string(forKey: "groqFastModel") ?? AppSettings.defaultFastModel
        visionModel = defaults.string(forKey: "visionModel") ?? ""
        groqBaseURL = defaults.string(forKey: "groqBaseURL") ?? "https://api.groq.com/openai/v1"
        webResearchEnabled = defaults.object(forKey: "webResearch") as? Bool ?? true
        dailyGoalMinutes = defaults.object(forKey: "dailyGoal") as? Int ?? 20
        gradeLevel = defaults.object(forKey: "gradeLevel") as? Int ?? 9
        explainStyle = defaults.string(forKey: "explainStyle") ?? "normal"
        appearance = defaults.string(forKey: "appearance") ?? "system"
        hasOnboarded = defaults.bool(forKey: "hasOnboarded")
        supabaseURL = defaults.string(forKey: "supabaseURL") ?? ""
        supabaseAnonKey = defaults.string(forKey: "supabaseAnonKey") ?? ""
        groqAPIKey = Keychain.get("groqAPIKey") ?? ""
    }
}

enum Keychain {
    private static let service = "de.julian.lumio"

    static func set(_ value: String, for key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
