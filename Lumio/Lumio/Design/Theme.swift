import SwiftUI
import UIKit

// Lumio-Design: „Schreibtisch am Abend“ – ruhig, genau, ein bisschen warm.
// Oberflächen bleiben neutral (warmes Grafit), ein Akzent in Textmarker-Gelb,
// Farbe gibt es nur in den Lerngrafiken und im Fortschrittschart.

enum Theme {
    // Akzent: Textmarker-Gelb. Als Fläche/Strich. Für Schrift auf hellem Grund `accentInk` nehmen.
    static let accent = Color(hex: "#F2C94C")
    /// Akzent als Schriftfarbe – im Light Mode dunkler, damit der Kontrast reicht.
    static let accentInk = Color.dynamic(light: "#7A5C0E", dark: "#F2C94C")

    // Neutrale Rampe (warmes Grafit / Papier)
    static let background = Color.dynamic(light: "#F5F4F1", dark: "#121211")
    static let surface = Color.dynamic(light: "#FFFFFF", dark: "#1A1A19")
    static let raised = Color.dynamic(light: "#EFEDE8", dark: "#232321")
    static let hairline = Color.primary.opacity(0.08)

    /// Hauptbutton: Off-White auf Dunkel, Tinte auf Hell.
    static let ink = Color.dynamic(light: "#1D1C1A", dark: "#ECEAE5")
    static let onInk = Color.dynamic(light: "#F5F4F1", dark: "#121211")

    // Semantische Farben, gedämpft
    static let success = Color.dynamic(light: "#2F7A4B", dark: "#6FBF8E")
    static let danger = Color.dynamic(light: "#B23A30", dark: "#E07A6F")
    static let warning = Color.dynamic(light: "#8C6510", dark: "#D9A441")

    // Nur für Lerngrafiken (die „Momente“ der App): warmes Lampenlicht.
    static let pink = Color(hex: "#E07A5F")
    static let violet = Color(hex: "#8FA3BF")
    static let gradient = LinearGradient(colors: [Color(hex: "#F2C94C"), Color(hex: "#E08A3C")],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)
    static let softGradient = LinearGradient(colors: [Color(hex: "#F2C94C").opacity(0.22), Color(hex: "#F2C94C").opacity(0.02)],
                                             startPoint: .top, endPoint: .bottom)

    // Radien (verschachtelt: innen = außen − Abstand)
    static let radiusCard: CGFloat = 16
    static let radiusControl: CGFloat = 10

    // Eine Kurve für alle Bewegungen
    static let ease = Animation.easeOut(duration: 0.2)
    static let easeEnter = Animation.easeOut(duration: 0.32)
}

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r, g, b: Double
        if s.count == 6 {
            r = Double((v >> 16) & 0xFF) / 255; g = Double((v >> 8) & 0xFF) / 255; b = Double(v & 0xFF) / 255
        } else { r = 0.5; g = 0.5; b = 0.5 }
        self.init(red: r, green: g, blue: b)
    }

    static func dynamic(light: String, dark: String) -> Color {
        let l = UIColor(Color(hex: light)), d = UIColor(Color(hex: dark))
        return Color(UIColor { $0.userInterfaceStyle == .dark ? d : l })
    }
}

/// Ruhiger Hintergrund ohne Farbschein.
struct AppBackground: View {
    var body: some View {
        Theme.background.ignoresSafeArea()
    }
}

struct CardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var padding: CGFloat = 20
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
            .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.04), radius: 4, y: 1)
    }
}

extension View {
    func card(padding: CGFloat = 20) -> some View { modifier(CardModifier(padding: padding)) }

    func screenBackground() -> some View {
        self.scrollContentBackground(.hidden).background(AppBackground())
    }

    /// Erkennungsdetail: Textmarker-Strich unter dem einen Begriff, der zählt.
    func highlighter(_ on: Bool = true) -> some View {
        self.background(alignment: .bottomLeading) {
            if on {
                Rectangle()
                    .fill(Theme.accent.opacity(0.45))
                    .frame(height: 8)
                    .offset(y: -1)
                    .padding(.horizontal, -2)
            }
        }
    }
}

/// Hauptbutton: Off-White/Tinte, keine Verläufe, kein Glow.
struct PrimaryButtonStyle: ButtonStyle {
    var fullWidth = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(Theme.onInk)
            .padding(.vertical, 14)
            .padding(.horizontal, 20)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(Theme.ease, value: configuration.isPressed)
    }
}

/// Zweitbutton: Fläche aus der Rampe.
struct SecondaryButtonStyle: ButtonStyle {
    var fullWidth = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous).strokeBorder(Theme.hairline))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(Theme.ease, value: configuration.isPressed)
    }
}

struct Chip: View {
    let text: String
    var systemImage: String?
    var selected = false
    var tint: Color = Theme.accent
    var dot: Color?

    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            if let systemImage { Image(systemName: systemImage).font(.caption).foregroundStyle(.secondary) }
            Text(text).font(.footnote.weight(.medium)).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(selected ? Theme.ink : Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .foregroundStyle(selected ? Theme.onInk : .primary)
    }
}

struct ProgressRing: View {
    var progress: Double
    var lineWidth: CGFloat = 6
    var label: String?

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Theme.easeEnter, value: progress)
            Text(label ?? "\(Int(progress * 100))%")
                .font(.subheadline.weight(.medium).monospacedDigit())
        }
    }
}

struct ProgressBar: View {
    var value: Double
    var tint: Color = Theme.ink
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.08))
                RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: max(4, geo.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 4)
        .animation(Theme.easeEnter, value: value)
    }
}

/// Quelle als kleine Papierlasche, z. B. „Bio_Klassenarbeit.pdf · S. 5“.
struct SourceChip: View {
    let source: SourceRef
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: source.kind == .document ? "doc.text" : "globe")
                .foregroundStyle(.secondary)
            Text(source.label).lineLimit(1)
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.primary)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(alignment: .leading) {
            if source.kind == .document {
                Rectangle().fill(Theme.accent).frame(width: 2).padding(.vertical, 4)
            }
        }
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .regular))
                .foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.medium))
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

/// Abschnittslabel in Satzschreibung, gedämpft.
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
    }
}

/// Einfaches Markdown-Rendering (fett, kursiv, Listen) über AttributedString.
struct MarkdownText: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    Spacer().frame(height: 2)
                } else {
                    let display = line.hasPrefix("### ") || line.hasPrefix("## ") || line.hasPrefix("# ")
                        ? "**" + line.trimmingCharacters(in: CharacterSet(charactersIn: "# ")) + "**"
                        : (line.hasPrefix("- ") || line.hasPrefix("* ") ? "• " + line.dropFirst(2) : line)
                    Text((try? AttributedString(markdown: display, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                         ?? AttributedString(display))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Fach als kleiner Farbpunkt (statt Emoji).
struct SubjectDot: View {
    let color: Color
    var size: CGFloat = 8
    var body: some View { Circle().fill(color).frame(width: size, height: size) }
}

extension Subject {
    /// Fachfarbe, gedämpft Richtung Grau, damit sie in der ruhigen Oberfläche sitzt.
    var color: Color {
        let s = colorHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        guard s.count == 6 else { return .secondary }
        let mix = 0.35, grey = 0.55
        let r = Double((v >> 16) & 0xFF) / 255 * (1 - mix) + grey * mix
        let g = Double((v >> 8) & 0xFF) / 255 * (1 - mix) + grey * mix
        let b = Double(v & 0xFF) / 255 * (1 - mix) + grey * mix
        return Color(red: r, green: g, blue: b)
    }

    /// SF-Symbol passend zum Fach.
    var symbol: String {
        switch name.lowercased() {
        case let n where n.contains("bio"): return "leaf"
        case let n where n.contains("chem"): return "flask"
        case let n where n.contains("phys"): return "bolt"
        case let n where n.contains("mathe"): return "function"
        case let n where n.contains("gesch"): return "building.columns"
        case let n where n.contains("geo"): return "globe.europe.africa"
        case let n where n.contains("deutsch"): return "text.book.closed"
        case let n where n.contains("engl") || n.contains("franz") || n.contains("latein") || n.contains("spanisch"): return "character.book.closed"
        case let n where n.contains("politik"): return "scale.3d"
        case let n where n.contains("wirtschaft"): return "chart.line.uptrend.xyaxis"
        default: return "book.closed"
        }
    }
}
