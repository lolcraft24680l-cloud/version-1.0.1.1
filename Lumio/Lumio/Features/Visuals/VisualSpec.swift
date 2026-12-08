import Foundation

/// Beschreibung einer Lernvisualisierung. Die KI wählt einen passenden Typ aus dem Katalog
/// und füllt nur die Daten – gezeichnet und animiert wird nativ in SwiftUI.
struct VisualSpec: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case mitosis, cell, atom, molecule, reaction, forces, motion, functionPlot, mathSteps,
             timeline, process, cycle, climateZones, barChart, conceptMap
    }

    var kind: Kind
    var title: String?
    var steps: [VisualStep]?
    var items: [VisualItem]?
    var links: [VisualLink]?
    var expression: String?
    var xMin: Double?
    var xMax: Double?
    var element: String?
    var formula: String?
    var equation: String?
    var variant: String?
    var velocity: Double?
    var angle: Double?

    init(kind: Kind, title: String? = nil, steps: [VisualStep]? = nil, items: [VisualItem]? = nil) {
        self.kind = kind
        self.title = title
        self.steps = steps
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case kind, title, steps, items, links, expression, xMin, xMax, element, formula, equation, variant, velocity, angle
    }

    // Tolerantes Dekodieren: fehlerhafte Felder der KI werden ignoriert statt die ganze Grafik zu verwerfen.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = (try? c.decode(String.self, forKey: .kind)) ?? ""
        guard let k = Kind(rawValue: rawKind) ?? Kind.allCases.first(where: { $0.rawValue.lowercased() == rawKind.lowercased() }) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Unbekannter Visualisierungstyp \(rawKind)")
        }
        kind = k
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        steps = try? c.decodeIfPresent([VisualStep].self, forKey: .steps)
        items = try? c.decodeIfPresent([VisualItem].self, forKey: .items)
        links = try? c.decodeIfPresent([VisualLink].self, forKey: .links)
        expression = try? c.decodeIfPresent(String.self, forKey: .expression)
        xMin = c.lenientDouble(.xMin)
        xMax = c.lenientDouble(.xMax)
        element = try? c.decodeIfPresent(String.self, forKey: .element)
        formula = try? c.decodeIfPresent(String.self, forKey: .formula)
        equation = try? c.decodeIfPresent(String.self, forKey: .equation)
        variant = try? c.decodeIfPresent(String.self, forKey: .variant)
        velocity = c.lenientDouble(.velocity)
        angle = c.lenientDouble(.angle)
    }

    var json: String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func from(json: String?) -> VisualSpec? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(VisualSpec.self, from: data)
    }

    var displayName: String {
        switch kind {
        case .mitosis: return "Zellteilung (Mitose)"
        case .cell: return "Zellaufbau"
        case .atom: return "Atommodell"
        case .molecule: return "Molekül"
        case .reaction: return "Reaktionsgleichung"
        case .forces: return "Kräfte"
        case .motion: return "Bewegung"
        case .functionPlot: return "Funktionsgraph"
        case .mathSteps: return "Rechenweg"
        case .timeline: return "Zeitstrahl"
        case .process: return "Ablauf"
        case .cycle: return "Kreislauf"
        case .climateZones: return "Klimazonen"
        case .barChart: return "Diagramm"
        case .conceptMap: return "Begriffsnetz"
        }
    }

    /// Katalog-Beschreibung für den KI-Prompt.
    static let promptCatalog = """
    Wähle für "visual" GENAU EINEN passenden Typ (oder null, wenn keiner wirklich passt – keine Deko!):
    - {"kind":"mitosis"} Zellteilung/Mitose (animiert, Phasen fest eingebaut)
    - {"kind":"cell","variant":"tier"|"pflanze"} Aufbau einer Zelle
    - {"kind":"atom","element":"Na"} Bohrsches Atommodell eines Elements
    - {"kind":"molecule","formula":"H2O"} Molekülstruktur (H2O, CO2, CH4, NH3, O2, N2, NaCl, HCl, C2H6, Glucose …)
    - {"kind":"reaction","equation":"2 H2 + O2 -> 2 H2O"} chemische Reaktion
    - {"kind":"forces","items":[{"label":"Gewichtskraft","value":10,"angle":270}]} Kräftepfeile (angle in Grad, 0 = rechts, 90 = oben)
    - {"kind":"motion","velocity":15,"angle":45} schiefer/waagerechter Wurf, Bewegung
    - {"kind":"functionPlot","expression":"x^2-4","xMin":-5,"xMax":5} Funktionsgraph (Operatoren + - * / ^, sin cos tan sqrt abs ln exp, pi)
    - {"kind":"mathSteps","steps":[{"title":"2x + 4 = 10","detail":"−4 auf beiden Seiten"}]} schrittweiser Rechenweg
    - {"kind":"timeline","steps":[{"title":"1919","detail":"Weimarer Verfassung"}]} Zeitstrahl
    - {"kind":"process","steps":[{"title":"Schritt","detail":"…"}]} Ablauf in Schritten
    - {"kind":"cycle","steps":[{"title":"Verdunstung","detail":"…"}]} Kreislauf (Wasser-, Kohlenstoff-, Zitronensäurezyklus …)
    - {"kind":"climateZones"} Klimazonen der Erde
    - {"kind":"barChart","items":[{"label":"…","value":12}]} Vergleich von Zahlenwerten
    - {"kind":"conceptMap","items":[{"label":"…"}],"links":[{"from":0,"to":1,"label":"…"}]} Begriffsnetz/Zusammenhänge
    """
}

struct VisualStep: Codable, Hashable {
    var title: String
    var detail: String?
}

struct VisualItem: Codable, Hashable {
    var label: String
    var value: Double?
    var angle: Double?
    var detail: String?

    enum CodingKeys: String, CodingKey { case label, value, angle, detail }

    init(label: String, value: Double? = nil, angle: Double? = nil, detail: String? = nil) {
        self.label = label; self.value = value; self.angle = angle; self.detail = detail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = (try? c.decode(String.self, forKey: .label)) ?? "?"
        value = c.lenientDouble(.value)
        angle = c.lenientDouble(.angle)
        detail = try? c.decodeIfPresent(String.self, forKey: .detail)
    }
}

struct VisualLink: Codable, Hashable {
    var from: Int
    var to: Int
    var label: String?
}

extension KeyedDecodingContainer {
    func lenientDouble(_ key: Key) -> Double? {
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return d }
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            return Double(s.replacingOccurrences(of: ",", with: "."))
        }
        return nil
    }
    func lenientInt(_ key: Key) -> Int? {
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return Int(d) }
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            return Int(s.filter(\.isNumber))
        }
        return nil
    }
}

// MARK: - Mathe-Parser für Funktionsgraphen

/// Kleiner rekursiver Parser: unterstützt + − * / ^, Klammern, implizite Multiplikation (2x),
/// Funktionen sin, cos, tan, sqrt, abs, ln, log, exp sowie pi und e.
struct MathExpression {
    private indirect enum Node {
        case num(Double), x
        case unary(String, Node)
        case binary(Character, Node, Node)
    }
    private let root: Node

    init?(_ source: String) {
        var parser = Parser(Array(source.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "·", with: "*")
            .replacingOccurrences(of: "²", with: "^2")
            .replacingOccurrences(of: "³", with: "^3")
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "f(x)=", with: "")
            .replacingOccurrences(of: "y=", with: "")))
        guard let node = parser.parseExpression(), parser.atEnd else { return nil }
        root = node
    }

    func evaluate(_ x: Double) -> Double { Self.eval(root, x) }

    private static func eval(_ n: Node, _ x: Double) -> Double {
        switch n {
        case .num(let v): return v
        case .x: return x
        case .unary(let f, let a):
            let v = eval(a, x)
            switch f {
            case "-": return -v
            case "sin": return sin(v)
            case "cos": return cos(v)
            case "tan": return tan(v)
            case "sqrt": return sqrt(v)
            case "abs": return abs(v)
            case "ln": return log(v)
            case "log": return log10(v)
            case "exp": return exp(v)
            default: return .nan
            }
        case .binary(let op, let a, let b):
            let l = eval(a, x), r = eval(b, x)
            switch op {
            case "+": return l + r
            case "-": return l - r
            case "*": return l * r
            case "/": return l / r
            case "^": return pow(l, r)
            default: return .nan
            }
        }
    }

    private struct Parser {
        let chars: [Character]
        var i = 0
        init(_ c: [Character]) { chars = c }
        var atEnd: Bool { i >= chars.count }
        var peek: Character? { i < chars.count ? chars[i] : nil }

        mutating func parseExpression() -> Node? {
            guard var left = parseTerm() else { return nil }
            while let c = peek, c == "+" || c == "-" {
                i += 1
                guard let right = parseTerm() else { return nil }
                left = .binary(c, left, right)
            }
            return left
        }

        mutating func parseTerm() -> Node? {
            guard var left = parseFactor() else { return nil }
            while let c = peek {
                if c == "*" || c == "/" {
                    i += 1
                    guard let right = parseFactor() else { return nil }
                    left = .binary(c, left, right)
                } else if c == "(" || c == "x" || c.isLetter || c.isNumber {
                    // implizite Multiplikation: 2x, 3(x+1), x sin(x)
                    guard let right = parseFactor() else { return nil }
                    left = .binary("*", left, right)
                } else { break }
            }
            return left
        }

        mutating func parseFactor() -> Node? {
            guard let base = parseUnary() else { return nil }
            if peek == "^" {
                i += 1
                guard let exponent = parseFactor() else { return nil }
                return .binary("^", base, exponent)
            }
            return base
        }

        mutating func parseUnary() -> Node? {
            if peek == "-" { i += 1; return parseUnary().map { .unary("-", $0) } }
            if peek == "+" { i += 1; return parseUnary() }
            return parsePrimary()
        }

        mutating func parsePrimary() -> Node? {
            guard let c = peek else { return nil }
            if c == "(" {
                i += 1
                let inner = parseExpression()
                guard peek == ")" else { return nil }
                i += 1
                return inner
            }
            if c.isNumber || c == "." {
                var s = ""
                while let d = peek, d.isNumber || d == "." { s.append(d); i += 1 }
                return Double(s).map { .num($0) }
            }
            if c.isLetter {
                var name = ""
                while let d = peek, d.isLetter { name.append(d); i += 1 }
                if name == "x" { return .x }
                if name == "pi" { return .num(.pi) }
                if name == "e" { return .num(M_E) }
                // "xx" oder "2xsin" etc. → in Einzelteile zerlegen
                for fn in ["sqrt", "sin", "cos", "tan", "abs", "ln", "log", "exp"] where name == fn {
                    guard let arg = parseFactor() else { return nil }
                    return .unary(fn, arg)
                }
                if name.allSatisfy({ $0 == "x" }) {
                    var node: Node = .x
                    for _ in 1..<name.count { node = .binary("*", node, .x) }
                    return node
                }
                return nil
            }
            return nil
        }
    }
}
