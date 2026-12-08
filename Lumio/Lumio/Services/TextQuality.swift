import Foundation
import NaturalLanguage

/// Bewertet, ob erkannter Text echte Sprache ist – oder OCR-Müll wie „Framhfurt 5 stadt Framlircids“.
/// Prüft Wörter gegen den eingebauten deutschen und englischen Wortschatz von Apple (NaturalLanguage),
/// komplett offline und threadsicher. Zusammengesetzte Wörter („Kontoführung“) werden in Teile zerlegt.
enum TextQuality {
    private static let german = NLEmbedding.wordEmbedding(for: .german)
    private static let english = NLEmbedding.wordEmbedding(for: .english)
    private static var available: Bool { german != nil || english != nil }

    /// Anteil der Wörter (≥ 3 Buchstaben), die als echte Wörter erkannt werden. 0 … 1
    static func score(_ text: String) -> Double {
        guard available else { return 1 }     // ohne Wortschatz nicht beurteilbar → nichts verwerfen
        let words = text.split { !$0.isLetter && $0 != "-" }
            .map(String.init)
            .filter { $0.count >= 3 && $0.count <= 40 }
        guard !words.isEmpty else { return 0 }
        // Bei sehr langen Texten reicht eine Stichprobe
        let step = words.count > 400 ? words.count / 400 + 1 : 1
        let sample = stride(from: 0, to: words.count, by: step).map { words[$0] }
        let known = sample.filter(isWord).count
        return Double(known) / Double(sample.count)
    }

    static func isWord(_ word: String) -> Bool {
        guard available else { return true }
        if word.contains("-") {
            let parts = word.split(separator: "-").map(String.init).filter { $0.count >= 2 }
            return !parts.isEmpty && parts.allSatisfy(isWord)
        }
        let w = word.lowercased()
        if known(w) { return true }
        // Kompositum: Zerlegung in zwei bekannte Teile, ggf. mit Fugen-s („Zinsrechnung“, „Geschäftsfähigkeit“)
        let chars = Array(w)
        guard chars.count >= 7 else { return false }
        for cut in 3...(chars.count - 3) {
            let head = String(chars[..<cut])
            let tail = String(chars[cut...])
            guard known(head) || (head.hasSuffix("s") && known(String(head.dropLast()))) else { continue }
            if known(tail) || (tail.count >= 7 && isWord(tail)) { return true }
        }
        return false
    }

    private static func known(_ w: String) -> Bool {
        (german?.contains(w) ?? false) || (english?.contains(w) ?? false)
    }

    /// Entfernt Zeilen, die überwiegend aus Müll bestehen (z. B. „efEZnE= 马QQ-马4oo-l“), behält Zahlen/Formeln.
    static func clean(_ text: String) -> String {
        guard available else { return text }
        return text.components(separatedBy: .newlines).compactMap { raw -> String? in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return "" }
            // Fremdschrift-Zeichen in deutschem Text sind fast immer OCR-Fehler
            let weird = line.unicodeScalars.filter { $0.value > 0x2FFF && $0.value < 0xFFFF }.count
            if weird > 0 && Double(weird) / Double(line.count) > 0.05 { return nil }
            let letters = line.filter(\.isLetter).count
            // Reine Zahlen-/Formelzeilen behalten (z. B. „Zinsen = K · p · t / 100“)
            if letters < 4 { return line.count <= 80 ? line : nil }
            let words = line.split { !$0.isLetter }.filter { $0.count >= 3 }
            if words.count < 2 { return line }
            return score(line) >= 0.4 ? line : nil
        }
        .joined(separator: "\n")
        .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
    }
}
