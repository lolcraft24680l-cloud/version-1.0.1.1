import Foundation
import NaturalLanguage

/// Retrieval für RAG – läuft vollständig auf dem Gerät.
/// Kombiniert semantische Satz-Embeddings (Apple NaturalLanguage) mit BM25-Stichwortsuche (hybride Suche).
enum TextChunker {
    /// Zerlegt Seiten in überlappende Abschnitte von ca. 900 Zeichen.
    static func chunks(for pages: [ExtractedPage], target: Int = 900, overlap: Int = 150) -> [(page: Int, text: String)] {
        var result: [(Int, String)] = []
        for page in pages {
            let clean = page.text
                .replacingOccurrences(of: "\u{00AD}", with: "")
                .replacingOccurrences(of: "-\n", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            var sentences: [String] = []
            let tokenizer = NLTokenizer(unit: .sentence)
            tokenizer.string = clean
            tokenizer.enumerateTokens(in: clean.startIndex..<clean.endIndex) { range, _ in
                sentences.append(String(clean[range]).trimmingCharacters(in: .whitespacesAndNewlines))
                return true
            }
            var current = ""
            for s in sentences where !s.isEmpty {
                if current.count + s.count > target, !current.isEmpty {
                    result.append((page.number, current))
                    current = String(current.suffix(overlap))
                }
                current += (current.isEmpty ? "" : " ") + s
            }
            if current.count > 20 { result.append((page.number, current)) }
        }
        return result
    }
}

struct RetrievedChunk {
    let chunk: DocChunk
    let score: Double
}

final class Retriever {
    static let shared = Retriever()

    private lazy var embedding: NLEmbedding? = {
        NLEmbedding.sentenceEmbedding(for: .german) ?? NLEmbedding.sentenceEmbedding(for: .english)
    }()

    func embed(_ text: String) -> [Double]? {
        guard let embedding else { return nil }
        return embedding.vector(for: String(text.prefix(1500)))
    }

    /// Sucht die relevantesten Abschnitte.
    func search(_ query: String, in chunks: [DocChunk], limit: Int = 8) -> [RetrievedChunk] {
        guard !chunks.isEmpty else { return [] }
        let queryTerms = Self.terms(query)
        let queryVector = embed(query)

        // BM25-Vorbereitung
        let docs = chunks.map { Self.terms($0.text) }
        let avgLen = Double(docs.map(\.count).reduce(0, +)) / Double(max(docs.count, 1))
        var df: [String: Int] = [:]
        for d in docs { for t in Set(d) { df[t, default: 0] += 1 } }
        let n = Double(docs.count)

        var bm25: [Double] = []
        for d in docs {
            var tf: [String: Int] = [:]
            for t in d { tf[t, default: 0] += 1 }
            var score = 0.0
            for q in Set(queryTerms) {
                guard let f = tf[q] else { continue }
                let idf = log(1 + (n - Double(df[q] ?? 0) + 0.5) / (Double(df[q] ?? 0) + 0.5))
                let k1 = 1.4, b = 0.75
                let ff = Double(f)
                score += idf * (ff * (k1 + 1)) / (ff + k1 * (1 - b + b * Double(d.count) / max(avgLen, 1)))
            }
            bm25.append(score)
        }
        let maxBM = max(bm25.max() ?? 0, 0.0001)

        var results: [RetrievedChunk] = []
        for (i, chunk) in chunks.enumerated() {
            var semantic = 0.0
            if let qv = queryVector, let cv = chunk.embedding, qv.count == cv.count {
                semantic = Self.cosine(qv, cv)
            }
            let keyword = bm25[i] / maxBM
            let score = queryVector == nil ? keyword : 0.55 * keyword + 0.45 * max(0, semantic)
            if score > 0.05 { results.append(RetrievedChunk(chunk: chunk, score: score)) }
        }
        return Array(results.sorted { $0.score > $1.score }.prefix(limit))
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in 0..<min(a.count, b.count) {
            dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i]
        }
        return na == 0 || nb == 0 ? 0 : dot / (sqrt(na) * sqrt(nb))
    }

    static let stopwords: Set<String> = [
        "der", "die", "das", "und", "oder", "ein", "eine", "einer", "eines", "einem", "einen", "ist", "sind", "war",
        "wird", "werden", "wurde", "mit", "von", "zu", "zum", "zur", "im", "in", "an", "am", "auf", "aus", "bei",
        "für", "als", "auch", "es", "sie", "er", "wir", "ich", "du", "ihr", "man", "sich", "nicht", "kein", "keine",
        "den", "dem", "des", "dass", "wie", "was", "wer", "wo", "warum", "welche", "welcher", "welches", "noch",
        "nur", "so", "mir", "mich", "dir", "dich", "mal", "bitte", "erkläre", "erklär", "erklären", "the", "a", "of",
        "and", "to", "is", "are", "über", "unter", "durch", "nach", "vor", "hat", "haben", "kann", "können", "seite"
    ]

    static func terms(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 2 && !stopwords.contains($0) }
            .map { stem($0) }
    }

    /// Sehr einfacher deutscher Stemmer (Endungen kürzen), reicht für die Stichwortsuche.
    static func stem(_ w: String) -> String {
        for suffix in ["ungen", "ung", "en", "er", "es", "e", "n", "s"] where w.count > suffix.count + 3 && w.hasSuffix(suffix) {
            return String(w.dropLast(suffix.count))
        }
        return w
    }
}
