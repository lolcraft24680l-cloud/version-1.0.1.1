import SwiftUI
import UIKit

/// Taschenrechner für Rechenaufgaben im Quiz und in Lektionen.
/// Rechnet mit eigenem Parser (Punkt vor Strich, Klammern, %, Potenz, Wurzel) – kein Absturz bei Tippfehlern.
struct CalculatorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var expression = ""
    @State private var history: [String] = []
    @State private var justEvaluated = false

    private let rows: [[String]] = [
        ["C", "(", ")", "÷"],
        ["7", "8", "9", "×"],
        ["4", "5", "6", "−"],
        ["1", "2", "3", "+"],
        ["%", "0", ",", "="],
    ]

    private var preview: String {
        guard let v = Calc.evaluate(expression), !expression.isEmpty else { return "" }
        return Calc.format(v)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                VStack(alignment: .trailing, spacing: 6) {
                    ForEach(history.suffix(2), id: \.self) { h in
                        Text(h).font(.footnote.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(expression.isEmpty ? "0" : expression)
                        .font(.system(size: 34, weight: .medium).monospacedDigit())
                        .lineLimit(2).minimumScaleFactor(0.5)
                        .textSelection(.enabled)
                    Text(preview.isEmpty ? " " : "= \(preview)")
                        .font(.title3.monospacedDigit()).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(16)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                HStack(spacing: 8) {
                    small("√") { append("√(") }
                    small("x²") { append("^2") }
                    small("xʸ") { append("^") }
                    small("π") { append("π") }
                    small("⌫") { if !expression.isEmpty { expression.removeLast() } }
                }
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: 8) {
                        ForEach(row, id: \.self) { key in
                            Button { press(key) } label: {
                                Text(key)
                                    .font(.title2.weight(.medium))
                                    .frame(maxWidth: .infinity, minHeight: 56)
                                    .background(background(for: key), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .foregroundStyle(key == "=" ? Theme.onInk : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
            .background(AppBackground())
            .navigationTitle("Taschenrechner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !preview.isEmpty {
                        Button("Kopieren") { UIPasteboard.general.string = preview }
                    }
                }
                ToolbarItem(placement: .topBarLeading) { Button("Fertig") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func background(for key: String) -> Color {
        if key == "=" { return Theme.ink }
        if ["÷", "×", "−", "+", "C", "(", ")", "%"].contains(key) { return Theme.raised }
        return Theme.surface
    }

    private func small(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.body.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func append(_ s: String) {
        if justEvaluated && s.first.map({ $0.isNumber || $0 == "√" || $0 == "π" }) == true { expression = "" }
        justEvaluated = false
        expression += s
    }

    private func press(_ key: String) {
        switch key {
        case "C": expression = ""; justEvaluated = false
        case "=":
            if let v = Calc.evaluate(expression) {
                history.append("\(expression) = \(Calc.format(v))")
                expression = Calc.format(v)
                justEvaluated = true
            }
        default: append(key)
        }
    }
}

/// Kleiner Formel-Parser (rekursiver Abstieg). Deutsches Komma wird unterstützt.
enum Calc {
    static func evaluate(_ input: String) -> Double? {
        var p = Parser(Array(input.replacingOccurrences(of: " ", with: "")))
        guard let v = p.expression(), p.atEnd, v.isFinite else { return nil }
        return v
    }

    static func format(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 8
        f.usesGroupingSeparator = false
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    private struct Parser {
        let c: [Character]
        var i = 0
        init(_ c: [Character]) { self.c = c }
        var atEnd: Bool { i >= c.count }
        mutating func peek() -> Character? { i < c.count ? c[i] : nil }

        mutating func expression() -> Double? {
            guard var v = term() else { return nil }
            while let ch = peek(), "+-−".contains(ch) {
                i += 1
                guard let r = term() else { return nil }
                v = ch == "+" ? v + r : v - r
            }
            return v
        }
        mutating func term() -> Double? {
            guard var v = power() else { return nil }
            while let ch = peek(), "*/×÷:".contains(ch) {
                i += 1
                guard let r = power() else { return nil }
                if "/÷:".contains(ch) { guard r != 0 else { return nil }; v /= r } else { v *= r }
            }
            return v
        }
        mutating func power() -> Double? {
            guard let base = unary() else { return nil }
            if peek() == "^" {
                i += 1
                guard let e = power() else { return nil }
                return pow(base, e)
            }
            return base
        }
        mutating func unary() -> Double? {
            if let ch = peek(), "-−".contains(ch) { i += 1; return unary().map { -$0 } }
            if peek() == "+" { i += 1; return unary() }
            return postfix()
        }
        mutating func postfix() -> Double? {
            guard var v = primary() else { return nil }
            while peek() == "%" { i += 1; v /= 100 }
            // Implizite Multiplikation: 2(3+4), 2π
            if let ch = peek(), ch == "(" || ch == "π" || ch == "√" {
                guard let r = postfix() else { return nil }
                v *= r
            }
            return v
        }
        mutating func primary() -> Double? {
            guard let ch = peek() else { return nil }
            if ch == "(" {
                i += 1
                let v = expression()
                if peek() == ")" { i += 1 }
                return v
            }
            if ch == "√" {
                i += 1
                guard let v = postfix(), v >= 0 else { return nil }
                return sqrt(v)
            }
            if ch == "π" { i += 1; return Double.pi }
            var s = ""
            while let d = peek(), d.isNumber || d == "," || d == "." {
                s.append(d == "," ? "." : d)
                i += 1
            }
            return Double(s)
        }
    }
}
