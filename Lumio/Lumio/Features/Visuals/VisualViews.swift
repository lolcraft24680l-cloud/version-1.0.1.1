import SwiftUI
import Charts

/// Rendert eine VisualSpec als animierte, beschriftete Lerngrafik.
struct VisualView: View {
    let spec: VisualSpec

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(spec.title ?? spec.displayName).font(.headline.weight(.medium))
                Spacer()
                Text(spec.displayName).font(.caption).foregroundStyle(.secondary)
            }
            content
        }
    }

    @ViewBuilder private var content: some View {
        switch spec.kind {
        case .mitosis: MitosisView()
        case .cell: CellView(plant: (spec.variant ?? "").lowercased().contains("pflanz") || (spec.variant ?? "").lowercased().contains("plant"))
        case .atom: AtomView(symbol: spec.element ?? "C")
        case .molecule: MoleculeView(formula: spec.formula ?? "H2O")
        case .reaction: ReactionView(equation: spec.equation ?? "2 H2 + O2 -> 2 H2O")
        case .forces: ForcesView(items: spec.items ?? [])
        case .motion: MotionView(v0: spec.velocity ?? 15, angleDeg: spec.angle ?? 45)
        case .functionPlot: FunctionPlotView(expression: spec.expression ?? "x^2", xMin: spec.xMin ?? -5, xMax: spec.xMax ?? 5)
        case .mathSteps: StepsView(steps: spec.steps ?? [], numbered: true, math: true)
        case .timeline: TimelineVisual(steps: spec.steps ?? [])
        case .process: StepsView(steps: spec.steps ?? [], numbered: true, math: false)
        case .cycle: CycleView(steps: spec.steps ?? [])
        case .climateZones: ClimateZonesView()
        case .barChart: BarChartVisual(items: spec.items ?? [])
        case .conceptMap: ConceptMapView(items: spec.items ?? [], links: spec.links ?? [])
        }
    }
}

// MARK: - Steuerleiste für schrittweise Animationen

struct PhaseControls: View {
    @Binding var phase: Int
    let count: Int
    @Binding var playing: Bool

    var body: some View {
        HStack(spacing: 14) {
            Button { withAnimation(Theme.easeEnter) { phase = max(0, phase - 1) } } label: {
                Image(systemName: "backward.fill")
            }
            Button { playing.toggle() } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .frame(width: 38, height: 38)
                    .background(Theme.accent, in: Circle())
                    .foregroundStyle(Color(hex: "#1D1C1A"))
            }
            .accessibilityLabel(playing ? "Pause" : "Abspielen")
            Button { withAnimation(Theme.easeEnter) { phase = min(count - 1, phase + 1) } } label: {
                Image(systemName: "forward.fill")
            }
            Spacer()
            HStack(spacing: 5) {
                ForEach(0..<count, id: \.self) { i in
                    Capsule().fill(i == phase ? Theme.accent : Color.primary.opacity(0.15))
                        .frame(width: i == phase ? 18 : 7, height: 7)
                }
            }
        }
        .buttonStyle(.plain)
        .font(.body.weight(.semibold))
    }
}

/// Spielt Phasen automatisch ab.
struct AutoPlay: ViewModifier {
    @Binding var phase: Int
    let count: Int
    @Binding var playing: Bool
    var interval: Double = 2.4

    func body(content: Content) -> some View {
        content.task(id: playing) {
            while playing && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard playing else { break }
                withAnimation(Theme.easeEnter) { phase = (phase + 1) % count }
            }
        }
    }
}

// MARK: - Mitose

struct MitosisView: View {
    @State private var phase = 0
    @State private var playing = true

    private let phases: [(String, String)] = [
        ("Interphase", "Die DNA wird verdoppelt. Sie liegt noch locker im Zellkern."),
        ("Prophase", "Chromosomen verdichten sich (2 Chromatiden), die Kernhülle löst sich auf."),
        ("Metaphase", "Die Chromosomen ordnen sich in der Äquatorialebene an, Spindelfasern setzen an."),
        ("Anaphase", "Die Spindelfasern ziehen die Schwesterchromatiden zu den Zellpolen."),
        ("Telophase", "Zwei neue Zellkerne entstehen, die Zelle schnürt sich ein (Cytokinese).")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 18)
                .fill(Color.primary.opacity(0.03))
                .frame(height: 210)
                .modifier(MitosisAnimator(phase: Double(phase)))

            Text(phases[phase].0).font(.title3.weight(.semibold)).foregroundStyle(Theme.accentInk)
                .contentTransition(.opacity)
            Text(phases[phase].1).font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            PhaseControls(phase: $phase, count: phases.count, playing: $playing)
        }
        .modifier(AutoPlay(phase: $phase, count: phases.count, playing: $playing, interval: 2.8))
    }
}

/// Animierbare Zeichnung der Mitose – interpoliert flüssig zwischen den Phasen.
struct MitosisAnimator: ViewModifier, Animatable {
    var phase: Double
    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    func body(content: Content) -> some View {
        content.overlay(
            Canvas { ctx, size in
                MitosisRenderer.draw(ctx: ctx, size: size, phase: phase)
            }
        )
    }
}

enum MitosisRenderer {
    static let chromosomeColors: [Color] = [Theme.pink, Color(hex: "#64D2FF"), Theme.warning, Theme.success]

    static func draw(ctx: GraphicsContext, size: CGSize, phase p: Double) {
        let cx: Double = Double(size.width) / 2
        let cy: Double = Double(size.height) / 2
        let split: Double = max(0, min(1, p - 3))          // 0…1 während Telophase
        let stretch: Double = max(0, min(1, p - 2.2))      // Zelle streckt sich ab Anaphase
        let w: Double = 150 + 70 * stretch
        let h: Double = 150 - 20 * stretch
        let membrane = Color(hex: "#8B7BFF")

        // Zellmembran (bei Teilung zwei Zellen)
        if split < 0.05 {
            let rect = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
            ctx.fill(Path(ellipseIn: rect), with: .color(membrane.opacity(0.12)))
            ctx.stroke(Path(ellipseIn: rect), with: .color(membrane), lineWidth: 2.5)
        } else {
            let r: Double = h / 2 + 4
            let offset: Double = w / 4 + 18 * split
            let squeeze: Double = 1.1 - 0.1 * split
            for dx in [-offset, offset] {
                let rect = CGRect(x: cx + dx - r * squeeze, y: cy - r, width: 2 * r * squeeze, height: 2 * r)
                ctx.fill(Path(ellipseIn: rect), with: .color(membrane.opacity(0.12)))
                ctx.stroke(Path(ellipseIn: rect), with: .color(membrane), lineWidth: 2.5)
            }
        }

        // Kernhülle (Interphase sichtbar, in Prophase verschwindend, Telophase neu)
        let nucleusOpacity: Double = max(0, 1 - p) + max(0, split - 0.4) * 1.6
        if nucleusOpacity > 0.02 {
            let shift: Double = w / 4 + 18 * split
            let centers: [Double] = split > 0.4 ? [-shift, shift] : [0]
            for dx in centers {
                let rect = CGRect(x: cx + dx - 34, y: cy - 34, width: 68, height: 68)
                ctx.stroke(Path(ellipseIn: rect), with: .color(Color.primary.opacity(0.5 * min(1, nucleusOpacity))),
                           style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }

        // Spindelfasern (Metaphase/Anaphase)
        let spindle: Double = max(0, min(1, p - 1.4)) * (1 - split)
        if spindle > 0.02 {
            let poleL = CGPoint(x: cx - w / 2 + 10, y: cy)
            let poleR = CGPoint(x: cx + w / 2 - 10, y: cy)
            for i in 0..<4 {
                let y: Double = cy - 36 + Double(i) * 24
                var path = Path()
                path.move(to: poleL); path.addLine(to: CGPoint(x: cx, y: y))
                path.move(to: poleR); path.addLine(to: CGPoint(x: cx, y: y))
                ctx.stroke(path, with: .color(Color.primary.opacity(0.25 * spindle)), lineWidth: 1)
            }
            for pole in [poleL, poleR] {
                ctx.fill(Path(ellipseIn: CGRect(x: pole.x - 4, y: pole.y - 4, width: 8, height: 8)),
                         with: .color(Theme.warning.opacity(spindle)))
            }
        }

        // Chromosomen
        let condensed: Double = max(0, min(1, p))             // 0 = locker, 1 = kompakt
        let align: Double = max(0, min(1, p - 1))             // Anordnung in der Mitte
        let separate: Double = max(0, min(1, p - 2))          // Trennung der Chromatiden
        let seedsX: [Double] = [-18, 14, -6, 20]
        let seedsY: [Double] = [-14, -20, 16, 10]
        for i in 0..<4 {
            let color = chromosomeColors[i]
            let targetY: Double = -36 + Double(i) * 24
            let baseX: Double = seedsX[i] * (1 - align)
            let baseY: Double = seedsY[i] + (targetY - seedsY[i]) * align
            let length: Double = 10 + 10 * condensed
            let travel: Double = (w / 2 - 26) * separate + 18 * split

            for side in [-1.0, 1.0] {
                let x: Double = cx + baseX + side * (3 * condensed + travel)
                let y: Double = cy + baseY
                let tilt: Double = (1 - condensed) * Double(i * 40 + 20) + (side > 0 ? 8 : -8) * (1 - align)
                var path = Path()
                path.addRoundedRect(in: CGRect(x: -3, y: -length / 2, width: 6, height: length), cornerSize: CGSize(width: 3, height: 3))
                let transform = CGAffineTransform(translationX: CGFloat(x), y: CGFloat(y)).rotated(by: CGFloat(tilt * Double.pi / 180))
                ctx.fill(path.applying(transform), with: .color(color.opacity(0.55 + 0.45 * condensed)))
            }
            if condensed > 0.5 && separate < 0.15 {
                let center = CGRect(x: cx + baseX - 3, y: cy + baseY - 3, width: 6, height: 6)
                ctx.fill(Path(ellipseIn: center), with: .color(.white.opacity(0.9)))
            }
        }

        // Beschriftungen
        var label: String?
        var labelPoint = CGPoint(x: cx, y: cy + 52)
        if p < 0.5 {
            label = "Zellkern"
        } else if p > 1.5 && p < 2.5 {
            label = "Äquatorialebene"
            labelPoint = CGPoint(x: cx, y: cy + h / 2 + 12)
        } else if p > 3.5 {
            label = "2 Tochterzellen"
            labelPoint = CGPoint(x: cx, y: Double(size.height) - 14)
        }
        if let label {
            ctx.draw(Text(label).font(.caption2.weight(.semibold)).foregroundColor(.secondary), at: labelPoint)
        }
    }
}

// MARK: - Zelle

struct CellView: View {
    let plant: Bool
    @State private var selected: Int?

    private var organelles: [(name: String, info: String, pos: CGPoint, color: Color)] {
        var list: [(String, String, CGPoint, Color)] = [
            ("Zellkern", "Enthält die DNA und steuert die Zelle.", CGPoint(x: 0.5, y: 0.48), Color(hex: "#8B7BFF")),
            ("Mitochondrium", "Kraftwerk der Zelle – Zellatmung, Energie (ATP).", CGPoint(x: 0.25, y: 0.68), Theme.pink),
            ("Endoplasmatisches Retikulum", "Transport- und Membransystem; raues ER mit Ribosomen.", CGPoint(x: 0.7, y: 0.32), Theme.warning),
            ("Golgi-Apparat", "Verpackt und verschickt Stoffe in Vesikeln.", CGPoint(x: 0.74, y: 0.66), Color(hex: "#64D2FF")),
            ("Zellmembran", "Grenzt die Zelle ab, regelt den Stoffaustausch.", CGPoint(x: 0.08, y: 0.4), Color.primary)
        ]
        if plant {
            list.append(("Zellwand", "Feste Hülle aus Cellulose – gibt Form und Stabilität.", CGPoint(x: 0.5, y: 0.04), Theme.success))
            list.append(("Chloroplast", "Ort der Fotosynthese (Chlorophyll).", CGPoint(x: 0.3, y: 0.3), Theme.success))
            list.append(("Vakuole", "Großer Speicher für Wasser und Stoffe, Zellsaft.", CGPoint(x: 0.55, y: 0.78), Color.blue))
        }
        return list.map { (name: $0.0, info: $0.1, pos: $0.2, color: $0.3) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                let s = geo.size
                ZStack {
                    if plant {
                        RoundedRectangle(cornerRadius: 26).stroke(Theme.success, lineWidth: 6)
                            .padding(4)
                        RoundedRectangle(cornerRadius: 22).fill(Theme.success.opacity(0.06)).padding(12)
                    } else {
                        Ellipse().fill(Theme.accent.opacity(0.08)).padding(8)
                        Ellipse().stroke(Color.primary.opacity(0.5), lineWidth: 2).padding(8)
                    }
                    if plant {
                        RoundedRectangle(cornerRadius: 30).fill(Color.blue.opacity(0.15))
                            .frame(width: s.width * 0.5, height: s.height * 0.28)
                            .position(x: s.width * 0.55, y: s.height * 0.76)
                        ForEach(0..<4, id: \.self) { i in
                            Capsule().fill(Theme.success.opacity(0.7))
                                .frame(width: 30, height: 14)
                                .rotationEffect(.degrees(Double(i) * 35))
                                .position(x: s.width * CGFloat(0.22 + 0.06 * Double(i)), y: s.height * CGFloat(0.26 + 0.05 * Double(i % 2)))
                        }
                    }
                    Circle().fill(Color(hex: "#8B7BFF").opacity(0.35)).frame(width: 62, height: 62)
                        .overlay(Circle().fill(Color(hex: "#8B7BFF")).frame(width: 18, height: 18))
                        .position(x: s.width * 0.5, y: s.height * 0.48)
                    Capsule().fill(Theme.pink.opacity(0.8)).frame(width: 44, height: 20)
                        .overlay(Capsule().stroke(.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3])).padding(4))
                        .position(x: s.width * 0.25, y: s.height * 0.68)
                    ForEach(0..<3, id: \.self) { i in
                        Capsule().stroke(Theme.warning, lineWidth: 3).frame(width: 60 - CGFloat(i) * 10, height: 10)
                            .position(x: s.width * 0.7, y: s.height * 0.27 + CGFloat(i) * 11)
                    }
                    ForEach(0..<3, id: \.self) { i in
                        Capsule().fill(Color(hex: "#64D2FF").opacity(0.7)).frame(width: 46 - CGFloat(i) * 8, height: 7)
                            .position(x: s.width * 0.74, y: s.height * 0.62 + CGFloat(i) * 9)
                    }
                    ForEach(Array(organelles.enumerated()), id: \.offset) { i, o in
                        Circle().fill(selected == i ? Theme.accent : Color.primary.opacity(0.75))
                            .frame(width: 22, height: 22)
                            .overlay(Text("\(i + 1)").font(.caption2.weight(.semibold)).foregroundStyle(selected == i ? .white : Color(.systemBackground)))
                            .position(x: s.width * o.pos.x, y: s.height * o.pos.y)
                            .onTapGesture { withAnimation(Theme.easeEnter) { selected = i } }
                    }
                }
            }
            .frame(height: 220)

            if let i = selected, i < organelles.count {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(i + 1). \(organelles[i].name)").font(.headline)
                    Text(organelles[i].info).font(.subheadline).foregroundStyle(.secondary)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                Text("Tippe auf eine Nummer, um das Zellorganell zu erklären.").font(.footnote).foregroundStyle(.secondary)
            }
            FlowLayout(spacing: 6) {
                ForEach(Array(organelles.enumerated()), id: \.offset) { i, o in
                    Button { withAnimation(Theme.easeEnter) { selected = i } } label: {
                        Chip(text: "\(i + 1) \(o.name)", selected: selected == i)
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Atom (Bohrsches Modell)

struct AtomView: View {
    let symbol: String
    private static let elements: [String: (Int, String)] = [
        "H": (1, "Wasserstoff"), "He": (2, "Helium"), "Li": (3, "Lithium"), "Be": (4, "Beryllium"), "B": (5, "Bor"),
        "C": (6, "Kohlenstoff"), "N": (7, "Stickstoff"), "O": (8, "Sauerstoff"), "F": (9, "Fluor"), "Ne": (10, "Neon"),
        "Na": (11, "Natrium"), "Mg": (12, "Magnesium"), "Al": (13, "Aluminium"), "Si": (14, "Silicium"), "P": (15, "Phosphor"),
        "S": (16, "Schwefel"), "Cl": (17, "Chlor"), "Ar": (18, "Argon"), "K": (19, "Kalium"), "Ca": (20, "Calcium")
    ]

    var info: (Int, String) { Self.elements[symbol] ?? Self.elements[symbol.capitalized] ?? (6, symbol) }

    var shells: [Int] {
        var left = info.0
        var out: [Int] = []
        for cap in [2, 8, 8, 18] where left > 0 {
            out.append(min(cap, left)); left -= min(cap, left)
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TimelineView(.animation) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 20, y: c.y - 20, width: 40, height: 40)), with: .color(Theme.pink))
                    ctx.draw(Text(symbol).font(.headline.weight(.semibold)).foregroundColor(.white), at: c)
                    for (i, n) in shells.enumerated() {
                        let r = 40 + CGFloat(i) * 26
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                                   with: .color(Color.primary.opacity(0.2)), lineWidth: 1)
                        for e in 0..<n {
                            let a = Double(e) / Double(n) * 2 * .pi + t * (0.9 / Double(i + 1))
                            let p = CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
                            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(Color(hex: "#64D2FF")))
                        }
                    }
                }
            }
            .frame(height: 220)
            Text("\(info.1) (\(symbol)) · Ordnungszahl \(info.0)").font(.headline)
            Text("Elektronen je Schale: \(shells.map { String($0) }.joined(separator: " – ")) · Außenelektronen: \(shells.last ?? 0)")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Molekül

struct MoleculeView: View {
    let formula: String
    @State private var appear = false

    struct Atom { let symbol: String; let pos: CGPoint }
    struct Bond { let a: Int; let b: Int; let order: Int }

    private var model: (atoms: [Atom], bonds: [Bond], name: String) {
        switch formula.replacingOccurrences(of: " ", with: "").lowercased() {
        case "h2o":
            return ([Atom(symbol: "O", pos: .init(x: 0.5, y: 0.45)), Atom(symbol: "H", pos: .init(x: 0.28, y: 0.7)), Atom(symbol: "H", pos: .init(x: 0.72, y: 0.7))],
                    [Bond(a: 0, b: 1, order: 1), Bond(a: 0, b: 2, order: 1)], "Wasser – gewinkelt (104,5°)")
        case "co2":
            return ([Atom(symbol: "O", pos: .init(x: 0.2, y: 0.5)), Atom(symbol: "C", pos: .init(x: 0.5, y: 0.5)), Atom(symbol: "O", pos: .init(x: 0.8, y: 0.5))],
                    [Bond(a: 0, b: 1, order: 2), Bond(a: 1, b: 2, order: 2)], "Kohlenstoffdioxid – linear, Doppelbindungen")
        case "ch4":
            return ([Atom(symbol: "C", pos: .init(x: 0.5, y: 0.5)), Atom(symbol: "H", pos: .init(x: 0.5, y: 0.15)), Atom(symbol: "H", pos: .init(x: 0.2, y: 0.65)),
                     Atom(symbol: "H", pos: .init(x: 0.8, y: 0.65)), Atom(symbol: "H", pos: .init(x: 0.5, y: 0.88))],
                    [Bond(a: 0, b: 1, order: 1), Bond(a: 0, b: 2, order: 1), Bond(a: 0, b: 3, order: 1), Bond(a: 0, b: 4, order: 1)], "Methan – tetraedrisch")
        case "nh3":
            return ([Atom(symbol: "N", pos: .init(x: 0.5, y: 0.4)), Atom(symbol: "H", pos: .init(x: 0.25, y: 0.72)), Atom(symbol: "H", pos: .init(x: 0.5, y: 0.8)),
                     Atom(symbol: "H", pos: .init(x: 0.75, y: 0.72))],
                    [Bond(a: 0, b: 1, order: 1), Bond(a: 0, b: 2, order: 1), Bond(a: 0, b: 3, order: 1)], "Ammoniak – pyramidal")
        case "o2":
            return ([Atom(symbol: "O", pos: .init(x: 0.35, y: 0.5)), Atom(symbol: "O", pos: .init(x: 0.65, y: 0.5))], [Bond(a: 0, b: 1, order: 2)], "Sauerstoff – Doppelbindung")
        case "n2":
            return ([Atom(symbol: "N", pos: .init(x: 0.35, y: 0.5)), Atom(symbol: "N", pos: .init(x: 0.65, y: 0.5))], [Bond(a: 0, b: 1, order: 3)], "Stickstoff – Dreifachbindung")
        case "h2":
            return ([Atom(symbol: "H", pos: .init(x: 0.38, y: 0.5)), Atom(symbol: "H", pos: .init(x: 0.62, y: 0.5))], [Bond(a: 0, b: 1, order: 1)], "Wasserstoff – Einfachbindung")
        case "hcl":
            return ([Atom(symbol: "H", pos: .init(x: 0.35, y: 0.5)), Atom(symbol: "Cl", pos: .init(x: 0.65, y: 0.5))], [Bond(a: 0, b: 1, order: 1)], "Chlorwasserstoff – polare Bindung")
        case "nacl":
            return ([Atom(symbol: "Na⁺", pos: .init(x: 0.35, y: 0.5)), Atom(symbol: "Cl⁻", pos: .init(x: 0.65, y: 0.5))], [Bond(a: 0, b: 1, order: 0)], "Natriumchlorid – Ionenbindung")
        case "c2h6":
            return ([Atom(symbol: "C", pos: .init(x: 0.38, y: 0.5)), Atom(symbol: "C", pos: .init(x: 0.62, y: 0.5)),
                     Atom(symbol: "H", pos: .init(x: 0.2, y: 0.25)), Atom(symbol: "H", pos: .init(x: 0.15, y: 0.6)), Atom(symbol: "H", pos: .init(x: 0.32, y: 0.82)),
                     Atom(symbol: "H", pos: .init(x: 0.8, y: 0.25)), Atom(symbol: "H", pos: .init(x: 0.85, y: 0.6)), Atom(symbol: "H", pos: .init(x: 0.68, y: 0.82))],
                    [Bond(a: 0, b: 1, order: 1), Bond(a: 0, b: 2, order: 1), Bond(a: 0, b: 3, order: 1), Bond(a: 0, b: 4, order: 1),
                     Bond(a: 1, b: 5, order: 1), Bond(a: 1, b: 6, order: 1), Bond(a: 1, b: 7, order: 1)], "Ethan")
        default:
            // Allgemein: Atome aus der Summenformel im Kreis anordnen
            let atoms = Self.parse(formula)
            let n = max(atoms.count, 1)
            let list = atoms.enumerated().map { i, s -> Atom in
                if i == 0 { return Atom(symbol: s, pos: .init(x: 0.5, y: 0.5)) }
                let a = Double(i - 1) / Double(max(n - 1, 1)) * 2 * .pi
                return Atom(symbol: s, pos: .init(x: 0.5 + 0.32 * cos(a), y: 0.5 + 0.36 * sin(a)))
            }
            let bonds = list.indices.dropFirst().map { Bond(a: 0, b: $0, order: 1) }
            return (list, bonds, "Summenformel \(formula) (vereinfachte Darstellung)")
        }
    }

    static func parse(_ f: String) -> [String] {
        var out: [String] = []
        let chars = Array(f.filter { !$0.isWhitespace })
        var i = 0
        while i < chars.count {
            guard chars[i].isUppercase else { i += 1; continue }
            var sym = String(chars[i]); i += 1
            while i < chars.count, chars[i].isLowercase { sym.append(chars[i]); i += 1 }
            var num = ""
            while i < chars.count, chars[i].isNumber { num.append(chars[i]); i += 1 }
            out += Array(repeating: sym, count: min(Int(num) ?? 1, 8))
        }
        return Array(out.prefix(12))
    }

    static func color(for symbol: String) -> Color {
        switch symbol.prefix(2).trimmingCharacters(in: CharacterSet(charactersIn: "⁺⁻")) {
        case "O": return Theme.danger
        case "H": return Color(white: 0.85)
        case "C": return Color(white: 0.3)
        case "N": return Color.blue
        case "Cl": return Theme.success
        case "Na": return Color.purple
        case "S": return Theme.warning
        default: return Theme.accent
        }
    }

    var body: some View {
        let m = model
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let s = geo.size
                ZStack {
                    ForEach(Array(m.bonds.enumerated()), id: \.offset) { _, b in
                        let p1 = CGPoint(x: m.atoms[b.a].pos.x * s.width, y: m.atoms[b.a].pos.y * s.height)
                        let p2 = CGPoint(x: m.atoms[b.b].pos.x * s.width, y: m.atoms[b.b].pos.y * s.height)
                        BondShape(from: p1, to: p2, order: b.order)
                            .trim(from: 0, to: appear ? 1 : 0)
                            .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: b.order == 0 ? [4, 5] : []))
                    }
                    ForEach(Array(m.atoms.enumerated()), id: \.offset) { i, a in
                        Circle().fill(Self.color(for: a.symbol).gradient)
                            .frame(width: a.symbol.hasPrefix("H") && a.symbol.count == 1 ? 34 : 48)
                            .overlay(Text(a.symbol).font(.headline.weight(.semibold)).foregroundStyle(a.symbol == "H" ? .black : .white))
                            .shadow(radius: 4, y: 2)
                            .scaleEffect(appear ? 1 : 0.2)
                            .opacity(appear ? 1 : 0)
                            .animation(Theme.easeEnter.delay(Double(i) * 0.08), value: appear)
                            .position(x: a.pos.x * s.width, y: a.pos.y * s.height)
                    }
                }
            }
            .frame(height: 200)
            .animation(.easeInOut(duration: 0.9), value: appear)
            Text(m.name).font(.subheadline.weight(.semibold))
            Button("Neu aufbauen") { appear = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { appear = true } }
                .font(.footnote)
        }
        .onAppear { appear = true }
    }
}

struct BondShape: Shape {
    let from: CGPoint
    let to: CGPoint
    let order: Int
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let dx = to.x - from.x, dy = to.y - from.y
        let len = max(sqrt(dx * dx + dy * dy), 1)
        let nx = -dy / len * 5, ny = dx / len * 5
        let count = max(order, 1)
        for k in 0..<count {
            let o = CGFloat(k) - CGFloat(count - 1) / 2
            p.move(to: CGPoint(x: from.x + nx * o, y: from.y + ny * o))
            p.addLine(to: CGPoint(x: to.x + nx * o, y: to.y + ny * o))
        }
        return p
    }
}

// MARK: - Reaktion

struct ReactionView: View {
    let equation: String
    @State private var reacted = false

    var sides: ([String], [String]) {
        let normalized = equation.replacingOccurrences(of: "→", with: "->").replacingOccurrences(of: "⟶", with: "->")
        let parts = normalized.components(separatedBy: "->")
        func terms(_ s: String) -> [String] { s.components(separatedBy: " + ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        return (terms(parts.first ?? ""), terms(parts.count > 1 ? parts[1] : ""))
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(Array(sides.0.enumerated()), id: \.offset) { i, t in
                    if i > 0 { Text("+").foregroundStyle(.secondary) }
                    term(t).scaleEffect(reacted ? 0.85 : 1).opacity(reacted ? 0.45 : 1)
                }
                Image(systemName: "arrow.right")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(Theme.accentInk)
                    .scaleEffect(reacted ? 1.25 : 1)
                ForEach(Array(sides.1.enumerated()), id: \.offset) { i, t in
                    if i > 0 { Text("+").foregroundStyle(.secondary) }
                    term(t).scaleEffect(reacted ? 1.1 : 0.7).opacity(reacted ? 1 : 0.25)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .background(Theme.softGradient, in: RoundedRectangle(cornerRadius: 18))
            .animation(Theme.easeEnter, value: reacted)
            Button(reacted ? "Zurücksetzen" : "Reaktion starten") { reacted.toggle() }
                .buttonStyle(PrimaryButtonStyle(fullWidth: false))
            Text("Edukte (links) reagieren zu Produkten (rechts). Die Anzahl der Atome bleibt gleich.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    private func term(_ t: String) -> some View {
        Text(Self.subscripted(t)).font(.title3.weight(.bold)).minimumScaleFactor(0.5).lineLimit(1)
    }

    /// H2O → H₂O
    static func subscripted(_ s: String) -> String {
        let subs: [Character: Character] = ["0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉"]
        var out = ""
        var previousIsLetterOrParen = false
        for c in s {
            if c.isNumber, previousIsLetterOrParen, let sub = subs[c] { out.append(sub) }
            else { out.append(c); previousIsLetterOrParen = c.isLetter || c == ")" }
            if c.isNumber && !previousIsLetterOrParen { previousIsLetterOrParen = false }
        }
        return out
    }
}

// MARK: - Kräfte

struct ForcesView: View {
    let items: [VisualItem]
    @State private var grow = false

    var forces: [VisualItem] {
        items.isEmpty ? [VisualItem(label: "Gewichtskraft", value: 10, angle: 270), VisualItem(label: "Normalkraft", value: 10, angle: 90)] : items
    }

    var resultant: (Double, Double) {
        forces.reduce((0.0, 0.0)) { acc, f in
            let a = (f.angle ?? 0) * .pi / 180
            return (acc.0 + (f.value ?? 1) * cos(a), acc.1 + (f.value ?? 1) * sin(a))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let maxV = max(forces.map { abs($0.value ?? 1) }.max() ?? 1, 0.001)
                let scale: Double = (Double(min(size.width, size.height)) / 2 - 24) / maxV * (grow ? 1 : 0.05)
                ctx.fill(Path(roundedRect: CGRect(x: c.x - 22, y: c.y - 22, width: 44, height: 44), cornerRadius: 8), with: .color(Theme.accent.opacity(0.6)))
                let colors: [Color] = [Theme.pink, Color(hex: "#64D2FF"), Theme.warning, Theme.success, .purple]
                for (i, f) in forces.enumerated() {
                    let a = (f.angle ?? 0) * .pi / 180
                    let len: Double = (f.value ?? 1) * scale
                    let end = CGPoint(x: Double(c.x) + cos(a) * len, y: Double(c.y) - sin(a) * len)
                    Self.arrow(ctx: ctx, from: c, to: end, color: colors[i % colors.count])
                    ctx.draw(Text(f.label).font(.caption2.weight(.semibold)).foregroundColor(colors[i % colors.count]),
                             at: CGPoint(x: end.x + CGFloat(cos(a)) * 14, y: end.y - CGFloat(sin(a)) * 14))
                }
                let r = resultant
                if abs(r.0) + abs(r.1) > 0.01 {
                    let end = CGPoint(x: c.x + CGFloat(r.0 * scale), y: c.y - CGFloat(r.1 * scale))
                    Self.arrow(ctx: ctx, from: c, to: end, color: .primary, dashed: true)
                }
            }
            .frame(height: 230)
            .animation(Theme.easeEnter, value: grow)
            let r = resultant
            let mag = sqrt(r.0 * r.0 + r.1 * r.1)
            Text(mag < 0.01 ? "Kräftegleichgewicht: Die Kräfte heben sich auf." : String(format: "Resultierende Kraft: %.1f N (gestrichelt)", mag))
                .font(.subheadline.weight(.semibold))
        }
        .onAppear { grow = true }
    }

    static func arrow(ctx: GraphicsContext, from: CGPoint, to: CGPoint, color: Color, dashed: Bool = false) {
        var p = Path()
        p.move(to: from); p.addLine(to: to)
        ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: dashed ? [6, 5] : []))
        let angle = atan2(to.y - from.y, to.x - from.x)
        var head = Path()
        head.move(to: to)
        head.addLine(to: CGPoint(x: to.x - 12 * cos(angle - 0.4), y: to.y - 12 * sin(angle - 0.4)))
        head.addLine(to: CGPoint(x: to.x - 12 * cos(angle + 0.4), y: to.y - 12 * sin(angle + 0.4)))
        head.closeSubpath()
        ctx.fill(head, with: .color(color))
    }
}

// MARK: - Wurfbewegung

struct MotionView: View {
    @State var v0: Double
    @State var angleDeg: Double
    @State private var start = Date()
    private let g = 9.81

    init(v0: Double, angleDeg: Double) {
        _v0 = State(initialValue: max(1, min(40, v0)))
        _angleDeg = State(initialValue: max(0, min(85, angleDeg)))
    }

    var flightTime: Double { max(0.2, 2 * v0 * sin(angleDeg * .pi / 180) / g) }
    var range: Double { v0 * cos(angleDeg * .pi / 180) * flightTime }
    var height: Double { pow(v0 * sin(angleDeg * .pi / 180), 2) / (2 * g) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TimelineView(.animation) { tl in
                let t = min(tl.date.timeIntervalSince(start), flightTime)
                Canvas { ctx, size in
                    let maxX: Double = max(range, 1) * 1.1
                    let maxY: Double = max(height, 1) * 1.3
                    let sx: Double = (Double(size.width) - 20) / maxX
                    let sy: Double = (Double(size.height) - 30) / maxY
                    let bottom: Double = Double(size.height) - 16
                    func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: 10 + x * sx, y: bottom - y * sy) }
                    var ground = Path(); ground.move(to: pt(0, 0)); ground.addLine(to: pt(maxX, 0))
                    ctx.stroke(ground, with: .color(.secondary), lineWidth: 1)
                    var path = Path()
                    let a = angleDeg * .pi / 180
                    for i in 0...60 {
                        let ti = flightTime * Double(i) / 60
                        let p = pt(v0 * cos(a) * ti, max(0, v0 * sin(a) * ti - 0.5 * g * ti * ti))
                        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    }
                    ctx.stroke(path, with: .color(Theme.accent.opacity(0.5)), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    let ball = pt(v0 * cos(a) * t, max(0, v0 * sin(a) * t - 0.5 * g * t * t))
                    ctx.fill(Path(ellipseIn: CGRect(x: ball.x - 8, y: ball.y - 8, width: 16, height: 16)), with: .color(Theme.pink))
                    // Geschwindigkeitsvektoren
                    let vx = v0 * cos(a), vy = v0 * sin(a) - g * t
                    ForcesView.arrow(ctx: ctx, from: ball, to: CGPoint(x: ball.x + CGFloat(vx * 2.2), y: ball.y), color: Color(hex: "#64D2FF"))
                    ForcesView.arrow(ctx: ctx, from: ball, to: CGPoint(x: ball.x, y: ball.y - CGFloat(vy * 2.2)), color: Theme.warning)
                }
            }
            .frame(height: 200)
            HStack {
                Label(String(format: "Weite %.1f m", range), systemImage: "arrow.left.and.right")
                Spacer()
                Label(String(format: "Höhe %.1f m", height), systemImage: "arrow.up")
            }
            .font(.caption.weight(.semibold))
            VStack(alignment: .leading) {
                Text(String(format: "Abwurfgeschwindigkeit v₀ = %.0f m/s", v0)).font(.caption)
                Slider(value: $v0, in: 1...40, step: 1, onEditingChanged: { _ in start = Date() })
                Text(String(format: "Abwurfwinkel α = %.0f°", angleDeg)).font(.caption)
                Slider(value: $angleDeg, in: 0...85, step: 1, onEditingChanged: { _ in start = Date() })
            }
            .tint(Theme.accent)
            Button { start = Date() } label: { Label("Erneut werfen", systemImage: "arrow.clockwise") }.font(.footnote)
            Text("Blau: waagerechte Geschwindigkeit (konstant) · Gelb: senkrechte Geschwindigkeit (ändert sich durch g)")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Funktionsgraph

struct PlotData {
    let samples: [CGPoint]      // x, y in Weltkoordinaten
    let lo: Double
    let hi: Double
    let yLo: Double
    let yHi: Double
    let roots: [Double]

    init?(expression: String, xMin: Double, xMax: Double) {
        guard let expr = MathExpression(expression) else { return nil }
        let lo = min(xMin, xMax - 0.1)
        let hi = max(xMax, xMin + 0.1)
        var pts: [CGPoint] = []
        for i in 0...240 {
            let x = lo + (hi - lo) * Double(i) / 240.0
            let y = expr.evaluate(x)
            if y.isFinite && abs(y) < 1e6 { pts.append(CGPoint(x: x, y: y)) }
        }
        let ys: [Double] = pts.map { Double($0.y) }
        let minY: Double = min(ys.min() ?? -1.0, 0.0)
        let maxY: Double = max(ys.max() ?? 1.0, 0.0)
        let pad: Double = max((maxY - minY) * 0.1, 0.5)
        self.samples = pts
        self.lo = lo
        self.hi = hi
        self.yLo = minY - pad
        self.yHi = maxY + pad
        var r: [Double] = []
        if pts.count > 1 {
            for i in 1..<pts.count {
                let x0 = Double(pts[i - 1].x), y0 = Double(pts[i - 1].y)
                let x1 = Double(pts[i].x), y1 = Double(pts[i].y)
                if y0 == 0 { r.append(x0) } else if y0 * y1 < 0 && abs(y1 - y0) < 1e4 {
                    r.append(x0 - y0 * (x1 - x0) / (y1 - y0))
                }
            }
        }
        self.roots = Array(r.prefix(4))
    }

    func point(_ x: Double, _ y: Double, in size: CGSize) -> CGPoint {
        let px = (x - lo) / (hi - lo) * Double(size.width)
        let py = Double(size.height) - (y - yLo) / (yHi - yLo) * Double(size.height)
        return CGPoint(x: px, y: py)
    }

    static func niceStep(_ range: Double) -> Double {
        let raw = range / 10
        let mag = pow(10, floor(log10(max(raw, 1e-9))))
        let n = raw / mag
        return (n < 2 ? 1 : (n < 5 ? 2 : 5)) * mag
    }
}

struct PlotRenderer: ViewModifier, Animatable {
    let data: PlotData
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.overlay(Canvas { ctx, size in
            draw(ctx: ctx, size: size)
        })
    }

    private func draw(ctx: GraphicsContext, size: CGSize) {
        // Gitter
        var grid = Path()
        let step = PlotData.niceStep(data.hi - data.lo)
        var gx = (data.lo / step).rounded(.up) * step
        while gx <= data.hi {
            grid.move(to: data.point(gx, data.yLo, in: size))
            grid.addLine(to: data.point(gx, data.yHi, in: size))
            gx += step
        }
        ctx.stroke(grid, with: .color(Color.primary.opacity(0.07)), lineWidth: 1)

        // Achsen
        var axes = Path()
        axes.move(to: data.point(data.lo, 0, in: size))
        axes.addLine(to: data.point(data.hi, 0, in: size))
        if data.lo <= 0 && data.hi >= 0 {
            axes.move(to: data.point(0, data.yLo, in: size))
            axes.addLine(to: data.point(0, data.yHi, in: size))
        }
        ctx.stroke(axes, with: .color(Color.primary.opacity(0.45)), lineWidth: 1.2)

        // Graph (schrittweise gezeichnet)
        let count = Int(Double(data.samples.count) * max(0, min(1, progress)))
        var graph = Path()
        var started = false
        var lastY: Double?
        let jump = (data.yHi - data.yLo) * 0.8
        for i in 0..<count {
            let x = Double(data.samples[i].x), y = Double(data.samples[i].y)
            if let ly = lastY, abs(y - ly) > jump { started = false }
            let p = data.point(x, y, in: size)
            if started { graph.addLine(to: p) } else { graph.move(to: p); started = true }
            lastY = y
        }
        ctx.stroke(graph, with: .linearGradient(Gradient(colors: [Color(hex: "#6D5DFC"), Theme.pink]),
                                                startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)),
                   style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))

        // Nullstellen
        if progress > 0.98 {
            for r in data.roots {
                let p = data.point(r, 0, in: size)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(Theme.pink))
            }
        }
    }
}

struct FunctionPlotView: View {
    let expression: String
    let xMin: Double
    let xMax: Double
    @State private var progress: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let data = PlotData(expression: expression, xMin: xMin, xMax: xMax) {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.primary.opacity(0.03))
                    .frame(height: 220)
                    .modifier(PlotRenderer(data: data, progress: progress))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                Text("f(x) = \(expression)").font(.system(.subheadline, design: .monospaced).weight(.semibold))
                if !data.roots.isEmpty {
                    Text("Nullstellen: " + data.roots.map { String(format: "%.2f", $0) }.joined(separator: "; "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Graph neu zeichnen") {
                    progress = 0
                    withAnimation(.easeInOut(duration: 1.6)) { progress = 1 }
                }
                .font(.footnote)
            } else {
                Text("Die Funktion „\(expression)“ konnte nicht gelesen werden.").foregroundStyle(.secondary)
            }
        }
        .onAppear { withAnimation(.easeInOut(duration: 1.6)) { progress = 1 } }
    }
}

// MARK: - Schritte / Rechenweg / Ablauf

struct StepsView: View {
    let steps: [VisualStep]
    let numbered: Bool
    let math: Bool
    @State private var revealed = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.prefix(revealed).enumerated()), id: \.offset) { i, s in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(i + 1)")
                        .font(.caption.weight(.semibold))
                        .frame(width: 26, height: 26)
                        .background(Theme.accent, in: Circle())
                        .foregroundStyle(Color(hex: "#1D1C1A"))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.title).font(math ? .system(.body, design: .monospaced).weight(.semibold) : .body.weight(.semibold))
                        if let d = s.detail, !d.isEmpty { Text(d).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                }
                .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .opacity))
                if i < revealed - 1 && !math {
                    Image(systemName: "arrow.down").font(.caption).foregroundStyle(.secondary).padding(.leading, 7)
                }
            }
            if steps.isEmpty { Text("Keine Schritte vorhanden.").foregroundStyle(.secondary) }
            HStack {
                if revealed < steps.count {
                    Button { withAnimation(Theme.easeEnter) { revealed += 1 } } label: { Label("Nächster Schritt", systemImage: "chevron.down") }
                    Button("Alle zeigen") { withAnimation(Theme.easeEnter) { revealed = steps.count } }.foregroundStyle(.secondary)
                } else if steps.count > 1 {
                    Button { withAnimation(Theme.easeEnter) { revealed = 1 } } label: { Label("Von vorn", systemImage: "arrow.counterclockwise") }
                }
            }
            .font(.footnote.weight(.semibold))
        }
    }
}

// MARK: - Zeitstrahl

struct TimelineVisual: View {
    let steps: [VisualStep]
    @State private var selected = 0
    @State private var appear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                        VStack(spacing: 6) {
                            Text(s.title).font(.caption.weight(i == selected ? .semibold : .regular)).foregroundStyle(i == selected ? Color.primary : Color.secondary)
                            ZStack {
                                Rectangle().fill(Color.primary.opacity(0.2)).frame(height: 2)
                                Circle().fill(i == selected ? Theme.accent : Color.primary.opacity(0.4))
                                    .frame(width: i == selected ? 18 : 11, height: i == selected ? 18 : 11)
                            }
                        }
                        .frame(width: 92)
                        .opacity(appear ? 1 : 0)
                        .offset(y: appear ? 0 : 12)
                        .animation(Theme.easeEnter.delay(Double(i) * 0.08), value: appear)
                        .onTapGesture { withAnimation(Theme.easeEnter) { selected = i } }
                    }
                }
            }
            if steps.indices.contains(selected) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(steps[selected].title).font(.headline)
                    Text(steps[selected].detail ?? "").font(.subheadline).foregroundStyle(.secondary)
                }
                .id(selected)
                .transition(.opacity)
            }
        }
        .onAppear { appear = true }
    }
}

// MARK: - Kreislauf

struct CycleView: View {
    let steps: [VisualStep]
    @State private var active = 0
    @State private var playing = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                let s = geo.size
                let c = CGPoint(x: s.width / 2, y: s.height / 2)
                let r = min(s.width, s.height) / 2 - 36
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
                        .frame(width: 2 * r, height: 2 * r).position(c)
                    Circle().trim(from: 0, to: steps.isEmpty ? 0 : CGFloat(active + 1) / CGFloat(steps.count))
                        .stroke(Theme.gradient, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 2 * r, height: 2 * r).position(c)
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, st in
                        Text(st.title)
                            .font(.caption.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .frame(maxWidth: 104)
                            .background(i == active ? Theme.accent : Color.primary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .foregroundStyle(i == active ? Color(hex: "#1D1C1A") : Color.primary)
                            .scaleEffect(i == active ? 1.08 : 1)
                            .position(Self.position(index: i, count: steps.count, center: c, radius: r))
                            .onTapGesture { withAnimation(Theme.easeEnter) { active = i } }
                    }
                }
            }
            .frame(height: 250)
            if steps.indices.contains(active), let d = steps[active].detail, !d.isEmpty {
                Text(d).font(.subheadline).foregroundStyle(.secondary).id(active).transition(.opacity)
            }
            PhaseControls(phase: $active, count: max(steps.count, 1), playing: $playing)
        }
        .modifier(AutoPlay(phase: $active, count: max(steps.count, 1), playing: $playing, interval: 2.2))
    }

    static func position(index: Int, count: Int, center: CGPoint, radius: CGFloat) -> CGPoint {
        let a: Double = Double(index) / Double(max(count, 1)) * 2 * Double.pi - Double.pi / 2
        return CGPoint(x: Double(center.x) + Double(radius) * cos(a), y: Double(center.y) + Double(radius) * sin(a))
    }
}

// MARK: - Klimazonen

struct ClimateZone {
    let name: String
    let info: String
    let color: Color
    let from: Double
    let to: Double
}

struct ClimateZonesView: View {
    @State private var selected: Int?
    private let zones: [ClimateZone] = [
        ClimateZone(name: "Polare Zone", info: "Sehr kalt, Eis und Tundra, lange Polarnacht.", color: Color(hex: "#BFE3FF"), from: 66.5, to: 90),
        ClimateZone(name: "Gemäßigte Zone", info: "Vier Jahreszeiten, Laub- und Mischwälder (z. B. Deutschland).", color: Color(hex: "#34C759"), from: 40, to: 66.5),
        ClimateZone(name: "Subtropen", info: "Heiße, trockene Sommer; Wüsten und Mittelmeerklima.", color: Color(hex: "#FFCF5C"), from: 23.5, to: 40),
        ClimateZone(name: "Tropen", info: "Ganzjährig warm und feucht, Regenwald und Savanne.", color: Color(hex: "#1E9E5A"), from: 0, to: 23.5)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Canvas { ctx, size in
                drawGlobe(ctx: ctx, size: size)
            }
            .frame(height: 230)
            Text("Äquator (gestrichelt) · Wendekreise bei 23,5° · Polarkreise bei 66,5°").font(.caption2).foregroundStyle(.secondary)
            FlowLayout(spacing: 6) {
                ForEach(0..<zones.count, id: \.self) { i in
                    Button { withAnimation(Theme.easeEnter) { selected = i } } label: {
                        Chip(text: zones[i].name, selected: selected == i, dot: zones[i].color)
                    }
                    .buttonStyle(.plain)
                }
            }
            if let i = selected {
                Text(zones[i].info).font(.subheadline).foregroundStyle(.secondary).transition(.opacity)
            }
        }
    }

    private func drawGlobe(ctx: GraphicsContext, size: CGSize) {
        let r: Double = Double(min(size.width, size.height)) / 2 - 6
        let cx: Double = Double(size.width) / 2
        let cy: Double = Double(size.height) / 2
        let circle = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
        var clipped = ctx
        clipped.clip(to: circle)
        for (i, z) in zones.enumerated() {
            let y1 = r * sin(z.from * .pi / 180)
            let y2 = r * sin(z.to * .pi / 180)
            let opacity: Double = (selected == nil || selected == i) ? 0.85 : 0.25
            for sign in [1.0, -1.0] {
                let top = sign > 0 ? cy - y2 : cy + y1
                let rect = CGRect(x: cx - r, y: top, width: 2 * r, height: y2 - y1)
                clipped.fill(Path(rect), with: .color(z.color.opacity(opacity)))
            }
        }
        ctx.stroke(circle, with: .color(Color.primary.opacity(0.3)), lineWidth: 1)
        var equator = Path()
        equator.move(to: CGPoint(x: cx - r - 10, y: cy))
        equator.addLine(to: CGPoint(x: cx + r + 10, y: cy))
        ctx.stroke(equator, with: .color(Theme.pink), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
    }
}

// MARK: - Balkendiagramm

struct BarChartVisual: View {
    let items: [VisualItem]
    @State private var appear = false

    var body: some View {
        Chart(Array(items.enumerated()), id: \.offset) { _, item in
            BarMark(x: .value("Kategorie", item.label), y: .value("Wert", appear ? (item.value ?? 0) : 0))
                .foregroundStyle(Theme.accent)
                .cornerRadius(4)
                .annotation(position: .top) {
                    Text(item.value.map { $0.formatted() } ?? "").font(.caption2).foregroundStyle(.secondary)
                }
        }
        .frame(height: 220)
        .onAppear { withAnimation(Theme.easeEnter) { appear = true } }
    }
}

// MARK: - Begriffsnetz

struct ConceptMapView: View {
    let items: [VisualItem]
    let links: [VisualLink]
    @State private var selected: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let s = geo.size
                let positions = layout(count: items.count, size: s)
                ZStack {
                    ForEach(Array(links.enumerated()), id: \.offset) { _, l in
                        if positions.indices.contains(l.from), positions.indices.contains(l.to) {
                            let a = positions[l.from], b = positions[l.to]
                            Path { p in p.move(to: a); p.addLine(to: b) }
                                .stroke(Color.primary.opacity(selected == nil || selected == l.from || selected == l.to ? 0.45 : 0.1), lineWidth: 1.5)
                            if let label = l.label {
                                Text(label).font(.caption2).padding(3)
                                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 4))
                                    .position(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                            }
                        }
                    }
                    ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                        Text(it.label)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(i == 0 || selected == i ? Theme.accent : Color.primary.opacity(0.1),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .foregroundStyle(i == 0 || selected == i ? Color(hex: "#1D1C1A") : Color.primary)
                            .position(positions[i])
                            .onTapGesture { withAnimation(Theme.easeEnter) { selected = selected == i ? nil : i } }
                    }
                }
            }
            .frame(height: 260)
            if let i = selected, items.indices.contains(i), let d = items[i].detail {
                Text(d).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func layout(count: Int, size: CGSize) -> [CGPoint] {
        guard count > 0 else { return [] }
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        var pts = [c]
        let r = min(size.width, size.height) / 2 - 30
        for i in 1..<max(count, 1) {
            let a = Double(i - 1) / Double(max(count - 1, 1)) * 2 * .pi - .pi / 2
            let a2: Double = a; pts.append(CGPoint(x: c.x + r * 1.25 * Foundation.cos(a2), y: c.y + r * Foundation.sin(a2)))
        }
        return Array(pts.prefix(count))
    }
}

// MARK: - FlowLayout (Umbruch-Layout für Chips)

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxWidth, x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
            width = max(width, x)
        }
        return CGSize(width: min(width, maxWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
    }
}
