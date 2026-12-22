import NucPhysKit
import SwiftUI

// MARK: - Layout

/// Positions of everything in a drawn level scheme: levels to scale, labels moved apart, γ arrows in columns.
/// Vertical positions are in points from the top; horizontal ones are fractions of the level width.
struct LevelSchemeLayout: Equatable {
    struct Line: Equatable, Identifiable {
        let level: Level
        let y: Double
        /// Centre of the label, or nil when there is no room for it.
        var labelY: Double?
        var id: Int { level.index }
    }

    struct Arrow: Equatable, Identifiable {
        let gamma: GammaTransition
        let x: Double
        let y0: Double, y1: Double
        /// Relative intensity within the decay of the initial level, 0…1.
        let weight: Double
        var id: String { gamma.id }
    }

    /// A threshold or a beam energy, with its label in the left column.
    struct Mark: Equatable, Identifiable {
        let title: String
        let energy: Double
        let isBeam: Bool
        var id: String { title }
    }

    struct PlacedMark: Equatable, Identifiable {
        let mark: Mark
        let y: Double
        let labelY: Double
        var id: String { mark.id }
    }

    let range: ClosedRange<Double>
    let height: Double
    let labelHeight: Double
    private(set) var lines: [Line] = []
    private(set) var arrows: [Arrow] = []
    private(set) var marks: [PlacedMark] = []

    static let maximumArrows = 24

    init(scheme: LevelScheme, marks: [Mark], range: ClosedRange<Double>, height: Double, labelHeight: Double,
         selected: Level.ID? = nil) {
        self.range = range
        self.height = height
        self.labelHeight = labelHeight
        let room = labelHeight / 2...(height - labelHeight / 2)

        let levels = scheme.levels.filter { range.contains($0.energy) }.sorted { $0.energy > $1.energy }
        let ys = levels.map { y($0.energy) }
        let keep = Self.thinned(ys, spacing: labelHeight, in: room,
                                keeping: Set(levels.indices.filter { levels[$0].id == selected || levels[$0].energy == 0 }))
        let placed = Self.spread(keep.map { ys[$0] }, spacing: labelHeight, in: room)
        lines = zip(levels, ys).map { Line(level: $0, y: $1, labelY: nil) }
        for (i, y) in zip(keep, placed) { lines[i].labelY = y }

        let shown = marks.filter { range.contains($0.energy) }.sorted { $0.energy > $1.energy }
        let markLabels = Self.spread(shown.map { y($0.energy) }, spacing: labelHeight, in: room)
        self.marks = zip(shown, markLabels).map { PlacedMark(mark: $0, y: y($0.energy), labelY: $1) }

        arrows = placeArrows(scheme.gammas, selected: levels.first { $0.id == selected })
    }

    /// Vertical position of an excitation energy (keV); energies outside the range fall outside the drawing.
    func y(_ energy: Double) -> Double {
        let inner = height - labelHeight
        return labelHeight / 2 + inner * (range.upperBound - energy) / (range.upperBound - range.lowerBound)
    }

    /// γ rays starting in the range, one column each, ordered by initial level. With too many for the width the
    /// strongest branches stay, and those of the selected level always.
    private func placeArrows(_ gammas: [GammaTransition], selected: Level?) -> [Arrow] {
        let inside = gammas.filter { range.contains($0.initialLevel) }
        // LiveChart scales the branches of each level to its strongest one, but not in every data set.
        let strongest = Dictionary(grouping: inside, by: \.initialLevel).mapValues { $0.compactMap(\.relativeIntensity).max() ?? 0 }
        func weight(_ g: GammaTransition) -> Double {
            let top = strongest[g.initialLevel] ?? 0
            return top > 0 ? (g.relativeIntensity ?? 0) / top : 1
        }
        func isSelected(_ g: GammaTransition) -> Bool { selected.map { abs($0.energy - g.initialLevel) < 0.01 } ?? false }
        let kept = inside.sorted {
            if isSelected($0) != isSelected($1) { return isSelected($0) }
            let (a, b) = (weight($0), weight($1))
            return a != b ? a > b : $0.initialLevel < $1.initialLevel
        }.prefix(Self.maximumArrows)
        let ordered = kept.sorted { ($0.initialLevel, $0.finalLevel) < ($1.initialLevel, $1.finalLevel) }
        return ordered.enumerated().map { i, g in
            Arrow(gamma: g, x: (Double(i) + 0.5) / Double(ordered.count), y0: y(g.initialLevel),
                  y1: min(height, y(g.finalLevel)), weight: weight(g))
        }
    }

    /// The level under a tap: the nearest label in the label column, the nearest line elsewhere.
    func level(at y: Double, inLabels: Bool) -> Level? {
        func distance(_ l: Line) -> Double { abs((inLabels ? l.labelY ?? .infinity : l.y) - y) }
        guard let best = lines.min(by: { distance($0) < distance($1) }), distance(best) <= max(22, labelHeight) else { return nil }
        return best.level
    }

    /// Positions as close as possible (least squares) to the ascending `desired` ones, at least `spacing` apart
    /// and inside `room`. Needs (n − 1)·spacing ≤ the room; otherwise the labels are squeezed evenly.
    static func spread(_ desired: [Double], spacing: Double, in room: ClosedRange<Double>) -> [Double] {
        let n = desired.count
        guard n > 0 else { return [] }
        let length = room.upperBound - room.lowerBound
        guard Double(n - 1) * spacing <= length else {
            return (0..<n).map { room.lowerBound + length * Double($0) / Double(n - 1) }
        }
        // With qᵢ = pᵢ − i·spacing the condition is that q does not decrease: isotonic regression, by pooling
        // neighbours that violate the order into blocks at their mean.
        var blocks: [(sum: Double, count: Int)] = []
        for (i, d) in desired.enumerated() {
            blocks.append((d - Double(i) * spacing, 1))
            while blocks.count > 1 {
                let a = blocks[blocks.count - 2], b = blocks[blocks.count - 1]
                guard a.sum / Double(a.count) > b.sum / Double(b.count) else { break }
                blocks.removeLast(2)
                blocks.append((a.sum + b.sum, a.count + b.count))
            }
        }
        let top = room.upperBound - Double(n - 1) * spacing
        return blocks.flatMap { b in repeatElement(b.sum / Double(b.count), count: b.count) }
            .enumerated().map { min(max($1, room.lowerBound), top) + Double($0) * spacing }
    }

    /// Indices of the labels that fit, dropping the most crowded ones first and never those in `keeping`.
    static func thinned(_ ys: [Double], spacing: Double, in room: ClosedRange<Double>, keeping: Set<Int> = []) -> [Int] {
        var kept = Array(ys.indices)
        let capacity = max(1, Int((room.upperBound - room.lowerBound) / spacing) + 1)
        while kept.count > capacity {
            var worst: (position: Int, gap: Double)?
            for i in kept.indices where !keeping.contains(kept[i]) {
                let before = i > 0 ? ys[kept[i]] - ys[kept[i - 1]] : .infinity
                let after = i + 1 < kept.count ? ys[kept[i + 1]] - ys[kept[i]] : .infinity
                // Ends of the list have one neighbour only, counted twice.
                let gap = before.isFinite && after.isFinite ? before + after : 2 * min(before, after)
                if gap < worst?.gap ?? .infinity { worst = (i, gap) }
            }
            guard let worst else { break }
            kept.remove(at: worst.position)
        }
        return kept
    }
}

/// Energies of interest in the scheme of one nuclide of the setup.
struct LevelSchemeMarks: Equatable {
    var marks: [LevelSchemeLayout.Mark] = []
    /// Gamow window in excitation energy, keV.
    var gamow: ClosedRange<Double>?
    /// Excitation energy reached by the beam: the entrance channel, or the highest level the reaction can feed.
    var beam: Double?

    /// Separation energies from AME2020, and for the nuclides of `reaction` what the beam reaches at `energy` (lab, keV).
    static func make(_ n: Nuclide, reaction r: Reaction?, energy: Double, t9: Double, table: MassTable = .ame2020) -> LevelSchemeMarks {
        var out = LevelSchemeMarks()
        for (z, a) in [(0, 1), (1, 1), (1, 2), (1, 3), (2, 3), (2, 4)] {
            guard n.a > a, n.z >= z, let light = table.nuclide(z: z, a: a), let rest = table.nuclide(z: n.z - z, a: n.a - a) else { continue }
            let s = rest.massExcess + light.massExcess - n.massExcess
            guard s > 0 else { continue }
            // Two identical fragments, or the same pair met from the other side (d + ³He), give one threshold.
            guard !out.marks.contains(where: { abs($0.energy - s) < 1e-6 }) else { continue }
            out.marks.append(.init(title: "\(rest.label)+\(light.reactionLabel)", energy: s, isBeam: false))
        }
        guard let r, energy > 0 else { return out }
        if n == r.compoundNucleus(table: table), let ex = r.compoundExcitation(beamEnergy: energy, table: table) {
            out.beam = ex
            out.marks.append(.init(title: "Beam", energy: ex, isBeam: true))
            let c = ChargedChannel.entrance(r)
            if c.isCharged {
                let s = r.target.massExcess + r.projectile.massExcess - n.massExcess
                let w = c.gamowWindow(t9: t9)
                out.gamow = s + w.lower...s + w.upper
            }
        } else if n == r.residual || n == r.target {
            let ecm = TwoBodyKinematics(m1: r.projectile.kinematicMass, m2: r.target.kinematicMass, m3: 0, m4: 0,
                                        beamEnergy: energy).centerOfMassEnergy
            let ex = n == r.residual ? ecm + r.qValue : ecm
            if ex > 0 {
                out.beam = ex
                out.marks.append(.init(title: "Beam limit", energy: ex, isBeam: true))
            }
        }
        return out
    }

    /// From the ground state to just above what the beam and the Gamow window reach, or above the lowest
    /// threshold; the whole scheme when there is neither.
    func defaultRange(_ scheme: LevelScheme) -> ClosedRange<Double> {
        let top = scheme.levels.last?.energy ?? 0
        let reach = [beam, gamow?.upperBound].compactMap { $0 }.max() ?? marks.map(\.energy).min() ?? top
        // At least the first excited state.
        let first = scheme.levels.first { $0.energy > 0 }?.energy ?? 0
        return 0...max(100, (max(reach, min(first, top)) * 1.1 / 100).rounded(.up) * 100)
    }
}

// MARK: - Screen

struct LevelSchemeView: View {
    enum Choice: String { case compound, residual, target, other }
    enum Mode: String, CaseIterable, Identifiable {
        case scheme = "Scheme", list = "List"
        var id: String { rawValue }
    }

    private struct LayoutKey: Equatable {
        let marks: LevelSchemeMarks
        let range: ClosedRange<Double>
        let labelHeight: Double
        let selected: Level.ID?
        let nuclide: Nuclide?
        let retrieved: Date?
    }

    @Environment(Workbench.self) private var workbench
    @AppStorage("levels.choice") private var choice = Choice.compound
    @AppStorage("levels.other") private var other = "28Si"
    @State private var mode = Mode.scheme
    @State private var scheme: LevelScheme?
    @State private var loaded: Nuclide?
    @State private var error: String?
    @State private var loading = false
    /// Range set by the user; nil follows the setup.
    @State private var customRange: ClosedRange<Double>?
    @State private var selected: Level.ID?
    @State private var layout: LevelSchemeLayout?
    @State private var confirmation = 0
    @ScaledMetric(relativeTo: .caption) private var labelHeight = 17.0

    private var compound: Nuclide? { workbench.reaction?.compoundNucleus() }

    private var nuclide: Nuclide? {
        switch choice {
        case .compound: compound
        case .residual: workbench.reaction?.residual
        case .target: workbench.reaction?.target
        case .other: MassTable.ame2020.nuclide(named: other)
        }
    }

    var body: some View {
        let nuclide = nuclide
        let marks = nuclide.map { LevelSchemeMarks.make($0, reaction: workbench.reaction, energy: workbench.reactionEnergy,
                                                        t9: workbench.temperatureT9) } ?? LevelSchemeMarks()
        let current = loaded == nuclide ? scheme : nil
        let range = customRange ?? current.map(marks.defaultRange) ?? 0...1000

        ToolList {
            Section {
                if let nuclide, let current {
                    VStack(alignment: .leading, spacing: 12) { hero(nuclide, current, marks) }.padding(.vertical, 6)
                }
                Picker("Nuclide", selection: $choice) { choices }
                if choice == .other {
                    LabeledContent("Name") {
                        TextField("Name", text: $other, prompt: Text("28Si"))
                            .multilineTextAlignment(.trailing)
                            .notationInput()
                            .rowField()
                    }
                    .fieldRow()
                }
            }

            if nuclide == nil {
                Section {
                    Label(choice == .other ? "“\(other)” is not in AME2020. Write it as 28Si or Si28." : "The setup has no such nucleus.",
                          systemImage: "questionmark.circle").foregroundStyle(.secondary)
                }
            } else if let current, let nuclide {
                Section {
                    Picker("Show as", selection: $mode) { ForEach(Mode.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented)
                    if mode == .scheme {
                        if let layout {
                            LevelSchemeDrawing(layout: layout, gamow: marks.gamow, selected: $selected)
                                .frame(height: layout.height)
                                .padding(.vertical, 6)
                        }
                    } else {
                        list(current, range)
                    }
                    rangeControls(current, marks, range)
                } footer: { Group { Text(footer(current, marks)) }.wrappingFooter() }

                if mode == .scheme, let level = current.levels.first(where: { $0.id == selected }) {
                    detail(level, current, nuclide)
                }
            } else {
                Section {
                    if loading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading from the IAEA…").foregroundStyle(.secondary)
                        }
                    } else {
                        if let error { Label(error, systemImage: "wifi.exclamationmark").foregroundStyle(.secondary) }
                        Button("Load Levels and γ Rays", systemImage: "icloud.and.arrow.down") { Task { await load(nuclide, ask: false) } }
                    }
                }
            }
        }
        .groupedList()
        .navigationTitle("Level Scheme")
        .inlineTitle()
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneButton()
        .sensoryFeedback(.success, trigger: confirmation)
        .task(id: nuclide) {
            selected = nil
            customRange = nil
            await load(nuclide, ask: true)
        }
        .onChange(of: LayoutKey(marks: marks, range: range, labelHeight: labelHeight, selected: selected,
                                nuclide: loaded, retrieved: current?.retrieved), initial: true) {
            layout = current.map { Self.layout($0, marks: marks, range: range, labelHeight: labelHeight, selected: selected) }
        }
        .notebookSnapshot { snapshot(nuclide, current, marks, range) }
    }

    /// Between 440 and 900 points high, enough for the labels in the range where possible.
    static func layout(_ scheme: LevelScheme, marks: LevelSchemeMarks, range: ClosedRange<Double>, labelHeight: Double,
                       selected: Level.ID?) -> LevelSchemeLayout {
        let n = scheme.levels.count { range.contains($0.energy) }
        let height = min(max(440, Double(n + 4) * labelHeight), max(900, 20 * labelHeight))
        return LevelSchemeLayout(scheme: scheme, marks: marks.marks, range: range, height: height, labelHeight: labelHeight, selected: selected)
    }

    @ViewBuilder private var choices: some View {
        if let r = workbench.reaction {
            if let c = compound {
                Text("\(c.label), compound\(c == r.residual ? " and residual" : "")").tag(Choice.compound)
            }
            if r.residual != compound || choice == .residual { Text("\(r.residual.label), residual").tag(Choice.residual) }
            Text("\(r.target.label), target").tag(Choice.target)
        }
        Text("Another nuclide").tag(Choice.other)
    }

    @ViewBuilder
    private func hero(_ n: Nuclide, _ scheme: LevelScheme, _ marks: LevelSchemeMarks) -> some View {
        let unit = workbench.energyUnit
        if let beam = marks.beam {
            HeroNumber(value: Fmt.energy(beam, unit: unit, decimals: unit == .keV ? 1 : 4), unit: unit.label,
                       caption: n == compound ? "Excitation of \(n.label) at the beam energy" : "Highest level of \(n.label) within reach")
        } else {
            HeroNumber(value: "\(scheme.levels.count)", unit: "levels", caption: "\(n.label) in ENSDF")
        }
        if let beam = marks.beam, let near = scheme.levels.min(by: { abs($0.energy - beam) < abs($1.energy - beam) }), n == compound {
            Text("Nearest level: \(Self.title(near)), \(Fmt.significant(abs(near.energy - beam), digits: 3)) keV \(near.energy > beam ? "above" : "below")")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    // MARK: Data

    private func load(_ nuclide: Nuclide?, ask: Bool) async {
        error = nil
        guard let nuclide else { scheme = nil; loaded = nil; return }
        // The cached copy at once; the client then answers from it, or downloads it again when it is old.
        let cached = await LiveChartClient.shared.cached(z: nuclide.z, a: nuclide.a)
        guard !Task.isCancelled else { return }
        if let cached { scheme = cached; loaded = nuclide }
        // `ask`: respect the setting that turns automatic downloads off.
        if ask {
            guard LevelSchemeLoader.isOnlineAllowed else { return }
            // Typing a name passes through other nuclides (2H, 28Si): wait before asking the server.
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        }
        loading = true
        defer { loading = false }
        do {
            let s = try await LiveChartClient.shared.levelScheme(z: nuclide.z, a: nuclide.a)
            guard !Task.isCancelled, self.nuclide == nuclide else { return }
            scheme = s; loaded = nuclide
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    // MARK: Range

    @ViewBuilder
    private func rangeControls(_ scheme: LevelScheme, _ marks: LevelSchemeMarks, _ range: ClosedRange<Double>) -> some View {
        let unit = workbench.energyUnit
        DisclosureGroup {
            EnergyField(title: "From", keV: Binding(get: { range.lowerBound },
                                                    set: { customRange = min($0, range.upperBound - 10)...range.upperBound }), unit: unit)
            EnergyField(title: "To", keV: Binding(get: { range.upperBound },
                                                  set: { customRange = range.lowerBound...max($0, range.lowerBound + 10) }), unit: unit)
            if let beam = marks.beam {
                Button("Within 1 MeV of the beam") { customRange = max(0, beam - 1000)...(beam + 1000) }
            }
            if let g = marks.gamow {
                Button("Gamow window") {
                    let margin = max(200, g.upperBound - g.lowerBound)
                    customRange = max(0, g.lowerBound - margin)...(g.upperBound + margin)
                }
            }
            Button("Whole scheme") { customRange = 0...max(100, (scheme.levels.last?.energy ?? 0) * 1.02) }
            if customRange != nil { Button("Follow the setup") { customRange = nil } }
        } label: {
            LabeledContent("Energy range", value: "\(Fmt.significant(range.lowerBound / unit.scale))–\(Fmt.significant(range.upperBound / unit.scale)) \(unit.label)")
        }
    }

    private func footer(_ scheme: LevelScheme, _ marks: LevelSchemeMarks) -> String {
        var parts: [String] = []
        if mode == .scheme, let layout {
            let hidden = layout.lines.count { $0.labelY == nil }
            if hidden > 0 { parts.append("\(hidden) of \(layout.lines.count) levels have no room for a label; narrow the range or use the list.") }
            parts.append("\(GestureWords.tap) a level for its γ rays. Arrow thickness follows the relative intensity within each level's decay" + (layout.arrows.count == LevelSchemeLayout.maximumArrows ? ", strongest \(layout.arrows.count) shown." : "."))
        }
        if marks.gamow != nil { parts.append("Orange band: Gamow window at T₉ = \(Fmt.significant(workbench.temperatureT9, digits: 3)).") }
        parts.append("Thresholds from AME2020. Levels: \(scheme.reference.isEmpty ? "ENSDF" : "ENSDF, " + scheme.reference), IAEA LiveChart, retrieved \(scheme.retrieved.formatted(date: .abbreviated, time: .omitted)).")
        return parts.joined(separator: " ")
    }

    // MARK: Text

    /// "2313 keV, 2⁺" with the uncertainty deciding the digits.
    static func title(_ l: Level) -> String {
        "\(Fmt.levelEnergy(l.energy, uncertainty: l.energyUncertainty)) keV" + (l.spinParity.isEmpty ? "" : ", " + l.spinParity)
    }

    /// Widths as evaluated ("Γ 31.7 keV"), half-lives in their natural unit.
    static func lifetime(_ l: Level) -> String {
        // ENSDF writes limits as "LT 350 eV".
        let limits = ["LT": "< ", "GT": "> ", "LE": "≤ ", "GE": "≥ ", "AP": "≈ "]
        let words = l.halfLife.split(separator: " ", maxSplits: 1).map(String.init)
        let limit = words.count == 2 ? limits[words[0].uppercased()] : nil
        if l.halfLife.lowercased().hasSuffix("ev") { return "Γ " + (limit ?? "") + (limit == nil ? l.halfLife : words[1]) }
        let text = Fmt.levelHalfLife(l)
        // Seconds are converted without the operator; the evaluator's own text still has it.
        return limit.map { $0 + (text == l.halfLife ? words[1] : text) } ?? text
    }

    static func gammas(of l: Level, in scheme: LevelScheme) -> [GammaTransition] {
        scheme.gammas.filter { abs($0.initialLevel - l.energy) < 0.01 }
    }

    // MARK: List and details

    @ViewBuilder
    private func list(_ scheme: LevelScheme, _ range: ClosedRange<Double>) -> some View {
        let levels = scheme.levels.filter { range.contains($0.energy) }
        if levels.isEmpty { Text("No levels in this range").foregroundStyle(.secondary) }
        ForEach(levels) { l in
            DisclosureGroup {
                gammaRows(l, scheme)
            } label: {
                ViewThatFits(in: .horizontal) {
                    HStack { levelTexts(l, spacer: true) }
                    VStack(alignment: .leading) { levelTexts(l, spacer: false) }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func levelTexts(_ l: Level, spacer: Bool) -> some View {
        Text(Self.title(l)).monospacedDigit()
        if spacer { Spacer(minLength: 12) }
        Text(Self.lifetime(l)).font(.subheadline).foregroundStyle(.secondary)
    }

    @ViewBuilder private func gammaRows(_ l: Level, _ scheme: LevelScheme) -> some View {
        let out = Self.gammas(of: l, in: scheme)
        if out.isEmpty { Text(l.energy == 0 ? "Ground state" : "No γ decay listed").foregroundStyle(.secondary) }
        ForEach(out) { g in
            ValueRow(label: "γ \(Fmt.levelEnergy(g.energy, uncertainty: g.energyUncertainty)) keV",
                     value: g.relativeIntensity.map { Fmt.significant($0, digits: 3) } ?? "—",
                     note: "To \(Fmt.levelEnergy(g.finalLevel, uncertainty: nil)) keV\(g.finalSpinParity.isEmpty ? "" : ", " + g.finalSpinParity)\(g.multipolarity.isEmpty ? "" : " · " + g.multipolarity)")
        }
    }

    @ViewBuilder
    private func detail(_ l: Level, _ scheme: LevelScheme, _ nuclide: Nuclide) -> some View {
        Section {
            ValueRow(label: "Level", value: Fmt.levelEnergy(l.energy, uncertainty: l.energyUncertainty), unit: "keV",
                     note: [l.spinParity, Self.lifetime(l)].filter { !$0.isEmpty }.joined(separator: " · "))
            gammaRows(l, scheme)
            if l.energy > 0, nuclide == workbench.reaction?.residual {
                Button("Use as Final State", systemImage: "scope") {
                    workbench.residualExcitation = l.energy
                    confirmation += 1
                }
            }
            if let r = workbench.reaction, nuclide == r.compoundNucleus(), ChargedChannel.entrance(r).isCharged,
               case let cm = l.energy - (r.target.massExcess + r.projectile.massExcess - nuclide.massExcess), cm > 0 {
                let lab = ChargedChannel.entrance(r).labEnergy(cm: cm)
                ValueRow(label: "Resonance energy", value: Fmt.keV(cm), unit: "keV", note: "c.m.; \(Fmt.keV(lab)) keV lab")
                Button("Use as Resonance in Yield", systemImage: "scope") {
                    YieldEstimateView.useResonance(lab: lab.rounded(toPlaces: 2), in: workbench)
                    confirmation += 1
                }
                NavigationLink(value: Route.tool(.yieldEstimate)) { Label("Yield & Beam Time", systemImage: Tool.yieldEstimate.symbol) }
            }
        } header: {
            Text("Selected level")
        } footer: { Group { Text("γ energies with the intensity relative to the strongest branch (100).") }.wrappingFooter() }
    }

    private func snapshot(_ n: Nuclide?, _ scheme: LevelScheme?, _ marks: LevelSchemeMarks, _ range: ClosedRange<Double>) -> NotebookSnapshot? {
        guard let n, let scheme else { return nil }
        var s = NotebookSnapshot(tool: .levelScheme, title: "\(n.label) levels",
                                 subtitle: "\(Fmt.significant(range.lowerBound))–\(Fmt.significant(range.upperBound)) keV")
        for m in marks.marks { s.add("Thresholds and beam", m.title, Fmt.keV(m.energy, digits: 6), "keV") }
        if let g = marks.gamow { s.add("Thresholds and beam", "Gamow window", "\(Fmt.keV(g.lowerBound))–\(Fmt.keV(g.upperBound))", "keV") }
        if let l = scheme.levels.first(where: { $0.id == selected }) {
            s.add("Selected level", "Energy", Fmt.levelEnergy(l.energy, uncertainty: l.energyUncertainty), "keV")
            if !l.spinParity.isEmpty { s.add("Selected level", "Jπ", l.spinParity) }
            s.add("Selected level", "T½ or Γ", Self.lifetime(l))
            for g in Self.gammas(of: l, in: scheme) {
                s.add("Selected level", "γ to \(Fmt.levelEnergy(g.finalLevel, uncertainty: nil)) keV", Fmt.levelEnergy(g.energy, uncertainty: g.energyUncertainty), "keV")
            }
        }
        s.add("Data", "Source", scheme.reference.isEmpty ? "ENSDF" : "ENSDF, " + scheme.reference)
        return s
    }
}

// MARK: - Drawing

/// Thresholds on the left, levels with their γ rays in the middle, level labels on the right.
struct LevelSchemeDrawing: View {
    let layout: LevelSchemeLayout
    let gamow: ClosedRange<Double>?
    @Binding var selected: Level.ID?
    @State private var width = 0.0
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Widths of the two label columns; larger text needs a larger share.
    private func columns(_ width: Double) -> (left: Double, right: Double) {
        typeSize.isAccessibilitySize ? (0.30 * width, 0.45 * width) : (min(0.24 * width, 130), min(0.44 * width, 230))
    }

    var body: some View {
        Canvas { context, size in
            let c = columns(size.width)
            draw(&context, size, left: c.left, right: size.width - c.right)
        }
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { tap in
            let l = layout.level(at: tap.location.y, inLabels: tap.location.x > width - columns(width).right)
            selected = l?.id == selected ? nil : l?.id
        })
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityLabel("Level scheme with \(layout.lines.count) levels. The List view has the same data as text.")
        .accessibilityChildren {
            ForEach(layout.lines) { line in
                Button("\(LevelSchemeView.title(line.level)), \(LevelSchemeView.lifetime(line.level))") { selected = line.level.id }
            }
        }
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, left: Double, right: Double) {
        let gap = 14.0
        let x0 = left + gap, x1 = right - gap

        if let gamow, gamow.overlaps(layout.range) {
            let top = layout.y(min(gamow.upperBound, layout.range.upperBound)), bottom = layout.y(max(gamow.lowerBound, layout.range.lowerBound))
            context.fill(Path(CGRect(x: x0, y: top, width: x1 - x0, height: max(2, bottom - top))), with: .color(.orange.opacity(0.18)))
        }

        for m in layout.marks {
            let color: Color = m.mark.isBeam ? .red : .blue
            var line = Path()
            line.move(to: CGPoint(x: left, y: m.labelY))
            line.addLine(to: CGPoint(x: x0, y: m.y))
            line.addLine(to: CGPoint(x: x1, y: m.y))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: m.mark.isBeam ? 2 : 1, dash: m.mark.isBeam ? [] : [5, 3]))
            text(context, ["\(m.mark.title) \(Fmt.number(m.mark.energy, decimals: 0))", Fmt.number(m.mark.energy, decimals: 0)],
                 at: CGPoint(x: left - 3, y: m.labelY), anchor: .trailing, width: left - 3, color: color, bold: m.mark.isBeam)
        }

        let chosen = layout.lines.first { $0.level.id == selected }?.level
        for a in layout.arrows {
            let isChosen = chosen.map { abs($0.energy - a.gamma.initialLevel) < 0.01 } ?? false
            let color: Color = isChosen ? .green : .secondary.opacity(chosen == nil ? 0.8 : 0.25)
            // Neighbouring arrows must stay apart in a narrow drawing.
            let pitch = (x1 - x0) / Double(layout.arrows.count)
            let w = (0.5 + 3 * a.weight.squareRoot()) * (isChosen ? 1 : min(1, 0.45 * pitch / 3.5))
            let x = x0 + (x1 - x0) * a.x
            let head = min(2 + 2 * w, max(2, (a.y1 - a.y0) / 2))
            var shaft = Path()
            shaft.move(to: CGPoint(x: x, y: a.y0))
            shaft.addLine(to: CGPoint(x: x, y: a.y1 - head))
            context.stroke(shaft, with: .color(color), lineWidth: w)
            var tip = Path()
            tip.move(to: CGPoint(x: x, y: a.y1))
            tip.addLine(to: CGPoint(x: x - 0.8 - w, y: a.y1 - head))
            tip.addLine(to: CGPoint(x: x + 0.8 + w, y: a.y1 - head))
            tip.closeSubpath()
            context.fill(tip, with: .color(color))
        }

        for l in layout.lines {
            let isChosen = l.level.id == selected
            let color: Color = isChosen ? .green : .primary
            var line = Path()
            line.move(to: CGPoint(x: x0, y: l.y))
            line.addLine(to: CGPoint(x: x1, y: l.y))
            if let labelY = l.labelY { line.addLine(to: CGPoint(x: right, y: labelY)) }
            context.stroke(line, with: .color(color.opacity(l.labelY == nil ? 0.4 : 1)), lineWidth: isChosen ? 2.5 : 1)
            guard let labelY = l.labelY else { continue }
            let energy = Fmt.levelEnergy(l.level.energy, uncertainty: l.level.energyUncertainty)
            let short = [energy, l.level.spinParity].filter { !$0.isEmpty }.joined(separator: "  ")
            let life = LevelSchemeView.lifetime(l.level)
            text(context, [life.isEmpty ? short : short + "  " + life, short, energy],
                 at: CGPoint(x: right + 3, y: labelY), anchor: .leading, width: size.width - right - 3, color: color, bold: isChosen)
        }
    }

    /// Draws the longest of `options` that fits into `width`; the last one is squeezed if none does.
    private func text(_ context: GraphicsContext, _ options: [String], at p: CGPoint, anchor: UnitPoint, width: Double,
                      color: Color, bold: Bool) {
        for (i, s) in options.enumerated() {
            let t = context.resolve(Text(s).font(.caption.weight(bold ? .bold : .regular)).monospacedDigit().foregroundStyle(color))
            let size = t.measure(in: CGSize(width: 10_000, height: 1000))
            if size.width <= width {
                context.draw(t, at: p, anchor: anchor)
                return
            }
            if i == options.count - 1, size.width > 0 {
                var c = context
                let scale = width / size.width
                c.translateBy(x: p.x, y: p.y)
                c.scaleBy(x: scale, y: scale)
                c.draw(t, at: .zero, anchor: anchor)
            }
        }
    }
}
