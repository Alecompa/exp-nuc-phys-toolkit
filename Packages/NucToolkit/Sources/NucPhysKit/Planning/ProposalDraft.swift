import Foundation

/// The user's own text of a beam-time proposal. Empty parts are printed as TODO.
public struct ProposalText: Hashable, Sendable {
    public var title = ""
    public var facility = ""
    public var beamRequest = ""
    public var team = ""
    public var motivation = ""
    public var objectives = ""
    public var method = ""
    /// One per line.
    public var risks = ""
    /// One per line.
    public var references = ""

    public init() {}
}

/// A beam-time proposal draft: the user's text, and tables computed from the plan with their inputs stated.
public struct ProposalDraft: Hashable, Sendable {
    public enum Block: Hashable, Sendable {
        case title(String)
        case heading(String)
        case paragraph(String)
        case bullets([String])
        case table(header: [String], rows: [[String]])
        /// Something the author still has to supply.
        case todo(String)
    }

    public let blocks: [Block]

    public init(text: ProposalText, plan: ProjectPlan, evaluation: ProjectEvaluation) {
        var b: [Block] = []
        let r = plan.reaction, o = evaluation.overview, d = plan.run.detection
        let f = { (x: Double) in PlanFormat.significant(x) }
        func prose(_ s: String, missing: String) {
            let parts = Self.lines(s)
            b += parts.isEmpty ? [.todo(missing)] : parts.map { .paragraph($0) }
        }
        func list(_ s: String, missing: String) {
            let parts = Self.lines(s)
            b.append(parts.isEmpty ? .todo(missing) : .bullets(parts))
        }
        func range(_ x: ClosedRange<Double>) -> String {
            x.lowerBound == x.upperBound ? f(x.lowerBound) : "\(f(x.lowerBound))–\(f(x.upperBound))"
        }

        let title = text.title.trimmingCharacters(in: .whitespacesAndNewlines)
        b.append(.title(title.isEmpty ? "Measurement of \(r.label)" : title))
        b.append(.paragraph("Draft beam-time proposal for \(r.label)."))
        b.append(.heading("Facility and beam request"))
        let facility = text.facility.trimmingCharacters(in: .whitespacesAndNewlines)
        b.append(facility.isEmpty ? .todo("facility") : .paragraph("Facility: \(plan.facility.map { "\($0.name), \($0.institute), \($0.city), \($0.country)" } ?? facility)"))
        prose(text.beamRequest, missing: "beam request (ion, energies, current, stability, dates)")
        if !evaluation.points.isEmpty {
            b.append(.paragraph(Self.total(evaluation)))
        }
        b.append(.heading("Team"))
        prose(text.team, missing: "team and spokesperson")

        b.append(.heading("Scientific motivation"))
        prose(text.motivation, missing: "scientific motivation")
        b.append(.heading("Objectives"))
        list(text.objectives, missing: "objectives")

        b.append(.heading("Method"))
        prose(text.method, missing: "experimental method")
        b.append(.paragraph("Energetics of the reaction, from AME2020 masses:"))
        var facts: [[String]] = [
            [plan.residualExcitation > 0 ? "Q value to the \(f(plan.residualExcitation)) keV level of \(r.residual.label)" : "Q value",
             "\(PlanFormat.measured(o.qValue, o.qValueUncertainty)) keV"],
            ["Laboratory threshold", o.threshold > 0 ? "\(f(o.threshold)) keV" : "none (exothermic)"],
            ["Beam energy (laboratory)", "\(range(o.beamEnergies)) keV"],
            ["Centre-of-mass energy", "\(range(o.cmEnergies)) keV"],
        ]
        if let c = o.cmInTarget { facts.append(["Centre-of-mass energies inside the target", "\(range(c)) keV"]) }
        if let cn = o.compound, let ex = o.compoundExcitation {
            facts.append(["Excitation of the compound nucleus \(cn.label)", "\(range(ex)) keV"])
        }
        if let w = o.gamowWindow {
            facts.append(["Gamow window at T₉ = \(f(plan.temperatureT9))", "\(f(w.lower))–\(f(w.upper)) keV, peak at \(f(w.peak)) keV (1/e width, constant S)"])
        }
        b.append(.table(header: ["Quantity", "Value"], rows: facts))

        b.append(.heading("Setup"))
        b.append(.table(header: ["Input", "Value"], rows: Self.setupRows(plan, evaluation: evaluation)))

        b.append(.heading("Rate estimate and beam time"))
        if evaluation.points.isEmpty {
            b.append(.todo("run plan: no energies are planned"))
        } else {
            if plan.sFactorIsPlaceholder, plan.run.points.contains(where: { $0.source == .sFactor }) {
                b.append(.todo("S factor: the rates below use the placeholder S = \(f(plan.sFactor.s0)) keV b and must not be quoted"))
            }
            if d.backgroundPerHour == nil { b.append(.todo("background rate: the times below assume no background")) }
            if evaluation.points.contains(where: { $0.efficiency == nil && $0.effectiveEnergy != nil }) { b.append(.todo("detection efficiency")) }
            else if d.usesCurve, plan.efficiencyCurve.hasSameValues(as: .example) {
                b.append(.todo("detection efficiency: the counts below use the app's example detector, not a calibration"))
            }
            b.append(.paragraph(Self.rateMethod(plan)))
            let rows = zip(plan.run.points, evaluation.points).map { p, e in
                [f(e.beamEnergy), e.effectiveEnergy.map(f) ?? "—", e.targetName,
                 Self.arealDensity(p.target ?? plan.target, thickness: e.thickness), f(e.current), Self.source(p.source),
                 f(e.reactionsPerSecond), e.efficiency.map { PlanFormat.significant(100 * $0, digits: 3) } ?? "—",
                 PlanFormat.significant(e.signalPerHour, digits: 3), PlanFormat.significant(e.hours, digits: 3),
                 PlanFormat.significant(e.counts, digits: 3), PlanFormat.significant(e.backgroundCounts, digits: 3),
                 PlanFormat.significant(100 * e.uncertainty, digits: 2)]
            }
            b.append(.table(header: ["E beam (keV)", "E eff c.m. (keV)", "Target", "µg/cm²", "I (µA)", "Cross section", "Reactions/s",
                                     "Eff. (%)", "Counts/h", "Time (h)", "Counts", "Bkg counts", "Stat. (%)"], rows: rows))
            b.append(.paragraph(Self.total(evaluation)))
            if plan.run.overheadHours <= 0 { b.append(.todo("time for beam tuning, calibrations and target changes: none is included")) }
            let remarks = zip(plan.run.points, evaluation.points).flatMap { p, e -> [String] in
                let comment = p.comment.trimmingCharacters(in: .whitespacesAndNewlines)
                return ([comment.isEmpty ? nil : comment, e.note] as [String?]).compactMap { $0 }.map { "\(f(e.beamEnergy)) keV: \($0)" }
            }
            if !remarks.isEmpty { b.append(.bullets(remarks)) }
        }

        b.append(.heading("Open points of the automatic cross-check"))
        let warnings = evaluation.warnings
        b.append(warnings.isEmpty ? .paragraph("None of the \(evaluation.checks.count) checks gave a warning.")
                                  : .bullets(warnings.map { "\($0.title): \($0.reason)" }))
        b.append(.heading("Risks and mitigation"))
        list(text.risks, missing: "risks and mitigation")
        b.append(.heading("References"))
        list(text.references, missing: "references")
        blocks = b
    }

    // MARK: Parts

    static func lines(_ s: String) -> [String] {
        s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func total(_ e: ProjectEvaluation) -> String {
        let f = { (x: Double) in PlanFormat.significant(x, digits: 3) }
        var s = "Total beam time: \(f(e.totalHours)) h, \(f(e.shifts)) shift\(e.shifts == 1 ? "" : "s") of 8 h: \(f(e.measuringHours)) h of data taking at \(e.points.count - e.pointsWithoutTime) energ\(e.points.count - e.pointsWithoutTime == 1 ? "y" : "ies") and \(f(e.overheadHours)) h for tuning, calibrations and changes."
        if e.pointsWithoutTime > 0 { s += " \(e.pointsWithoutTime) planned point\(e.pointsWithoutTime == 1 ? " has" : "s have") no finite time and \(e.pointsWithoutTime == 1 ? "is" : "are") not in the total." }
        return s
    }

    private static func arealDensity(_ t: StoppingTarget?, thickness: Double) -> String {
        t.map { PlanFormat.significant(ThicknessUnit.microgramCm2.fromAngstrom(thickness, target: $0)) } ?? "—"
    }

    private static func source(_ s: PlannedRateSource) -> String {
        let f = { (x: Double) in PlanFormat.significant(x) }
        return switch s {
        case .sFactor: "S(E)"
        case .crossSection(let barn): "σ = \(f(barn)) b"
        case .resonance(let e, let wg): "E_R = \(f(e)) keV (lab), ωγ = \(f(wg)) eV"
        }
    }

    private static func setupRows(_ p: ProjectPlan, evaluation: ProjectEvaluation) -> [[String]] {
        let f = { (x: Double) in PlanFormat.significant(x) }
        let r = p.reaction, d = p.run.detection
        var rows: [[String]] = []
        func add(_ name: String, _ value: String) { rows.append([name, value]) }
        if let t = p.target {
            add("Target", "\(t.name), \(f(t.density)) g/cm³, \(arealDensity(t, thickness: p.thickness)) µg/cm² (\(f(p.thickness / 10)) nm), tilted by \(f(p.angle))°")
        } else { add("Target", "TODO") }
        for l in p.layersBefore where l.thickness > 0 {
            add("Layer before the target", "\(l.target.name), \(arealDensity(l.target, thickness: l.thickness)) µg/cm²")
        }
        add("\(r.target.label) abundance in the target element", "\(f(p.abundance)) %"
            + (evaluation.overview.naturalAbundance.map { $0 > 0 ? " (natural \(f($0)) %, NUBASE2020)" : "" } ?? ""))
        if let loss = evaluation.overview.energyLoss {
            add("Energy loss in the target", loss.lowerBound == loss.upperBound ? "\(f(loss.lowerBound)) keV" : "\(f(loss.lowerBound))–\(f(loss.upperBound)) keV")
        }
        add("Beam", "\(r.projectile.label), \(p.chargeState)+, \(f(p.current)) µA (electrical)")
        if let w = evaluation.points.map(\.beamPower).max() { add("Largest beam power", "\(f(w)) W" + (p.run.powerLimit.map { " (target limit \(f($0)) W)" } ?? "")) }
        let gammas = evaluation.points.compactMap(\.gammaEnergy)
        if d.usesCurve || d.gammaEnergy != nil, let lo = gammas.min(), let hi = gammas.max() {
            add("Detected γ ray", hi - lo < 0.05 ? "\(f(lo)) keV" : "\(f(lo))–\(f(hi)) keV")
        }
        add("Detection efficiency", d.usesCurve ? "fitted curve through \(p.efficiencyCurve.points.count) calibration points" : d.efficiencyPercent.map { "\(f($0)) %" } ?? "TODO")
        add("Branching", "\(f(d.branchingPercent)) %")
        add("Background in the peak region", d.backgroundPerHour.map { "\(f($0)) counts/h" } ?? "TODO")
        add("Statistical goal per energy", "\(f(d.goalPercent)) %")
        return rows
    }

    private static func rateMethod(_ p: ProjectPlan) -> String {
        let f = { (x: Double) in PlanFormat.significant(x) }
        var parts = ["Stopping powers follow SRIM-2013."]
        if p.run.points.contains(where: { $0.source == .sFactor }) {
            let s = p.sFactor
            let model = s.kind == .table
                ? "a table of \(s.table.count) points" + (s.tableRange.map { " between \(f($0.lowerBound)) and \(f($0.upperBound)) keV (c.m.)" } ?? "")
                : "S(E) = S₀ + S₁E + S₂E²/2 with S₀ = \(f(s.s0)) keV b, S₁ = \(f(s.s1)) b, S₂ = \(f(s.s2)) b/keV"
            parts.append("Rates marked S(E) integrate the cross section over the energy loss in the target, Y = ∫ σ(E)/ε(E) dE, with \(model) and a screening potential of \(f(p.screeningPotential)) eV.")
        }
        if p.run.points.contains(where: { if case .crossSection = $0.source { true } else { false } }) {
            parts.append("Rates marked σ use one cross section for the whole target, Y = σ N.")
        }
        if p.run.points.contains(where: { if case .resonance = $0.source { true } else { false } }) {
            parts.append("Rates marked E_R use the thick-target plateau of a narrow resonance.")
        }
        let k = p.run.detection.backgroundFromEqualTime
        parts.append("The statistical uncertainty of the net counts is √(S + \(k ? "2B" : "B"))/S, " + (k
            ? "for a background measured in a run of equal length, whose time is not included below."
            : "for a background known exactly.") + " Dead time and systematic uncertainties are not included.")
        return parts.joined(separator: " ")
    }

    // MARK: Markdown

    public var markdown: String {
        func cell(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
        func row(_ cells: [String]) -> String { "| " + cells.map(cell).joined(separator: " | ") + " |" }
        return blocks.map { block in
            switch block {
            case .title(let s): "# \(s)"
            case .heading(let s): "## \(s)"
            case .paragraph(let s): s
            case .bullets(let items): items.map { "- \($0)" }.joined(separator: "\n")
            case .table(let header, let rows):
                ([row(header), "|" + String(repeating: " --- |", count: header.count)] + rows.map(row)).joined(separator: "\n")
            case .todo(let s): "**TODO: \(s)**"
            }
        }.joined(separator: "\n\n") + "\n"
    }

    /// A LaTeX document that compiles with pdfLaTeX.
    public var latex: String {
        let t = Self.latexText
        let body = blocks.map { block in
            switch block {
            case .title(let s): "\\section*{\(t(s))}"
            case .heading(let s): "\\subsection*{\(t(s))}"
            case .paragraph(let s): t(s)
            case .bullets(let items): "\\begin{itemize}\n" + items.map { "  \\item \(t($0))" }.joined(separator: "\n") + "\n\\end{itemize}"
            case .table(let header, let rows):
                // Two columns wrap; more are scaled to the page width, very wide ones on a landscape page.
                if header.count <= 2 {
                    "\\noindent\\begin{tabular}{p{0.34\\textwidth}p{0.6\\textwidth}}\n\\toprule\n" + Self.latexRows(header, rows) + "\\bottomrule\n\\end{tabular}"
                } else {
                    (header.count > 8 ? "\\begin{landscape}\n" : "")
                        + "\\noindent\\resizebox{\\linewidth}{!}{%\n\\begin{tabular}{\(String(repeating: "l", count: header.count))}\n\\toprule\n"
                        + Self.latexRows(header, rows) + "\\bottomrule\n\\end{tabular}}" + (header.count > 8 ? "\n\\end{landscape}" : "")
                }
            case .todo(let s): "\\textbf{TODO: \(t(s))}"
            }
        }.joined(separator: "\n\n")
        return """
        \\documentclass[11pt,a4paper]{article}
        \\usepackage[utf8]{inputenc}
        \\usepackage[T1]{fontenc}
        \\usepackage[margin=25mm]{geometry}
        \\usepackage{amsmath,textcomp,booktabs,graphicx,pdflscape}
        \\setlength{\\parindent}{0pt}
        \\setlength{\\parskip}{6pt}
        \\begin{document}

        """ + body + "\n\n\\end{document}\n"
    }

    private static func latexRows(_ header: [String], _ rows: [[String]]) -> String {
        func row(_ cells: [String]) -> String { cells.map { latexText($0) }.joined(separator: " & ") + " \\\\\n" }
        return row(header) + "\\midrule\n" + rows.map(row).joined()
    }

    private static let latexSymbols: [Character: String] = [
        "\\": "\\textbackslash{}", "&": "\\&", "%": "\\%", "$": "\\$", "#": "\\#", "_": "\\_", "{": "\\{", "}": "\\}",
        "~": "\\textasciitilde{}", "^": "\\textasciicircum{}", "<": "$<$", ">": "$>$",
        "α": "$\\alpha$", "β": "$\\beta$", "γ": "$\\gamma$", "Γ": "$\\Gamma$", "Δ": "$\\Delta$", "δ": "$\\delta$", "ε": "$\\varepsilon$",
        "η": "$\\eta$", "θ": "$\\theta$", "λ": "$\\lambda$", "µ": "$\\mu$", "μ": "$\\mu$", "ν": "$\\nu$", "π": "$\\pi$", "ρ": "$\\rho$",
        "σ": "$\\sigma$", "τ": "$\\tau$", "φ": "$\\varphi$", "ω": "$\\omega$", "Ω": "$\\Omega$",
        "×": "$\\times$", "·": "$\\cdot$", "−": "$-$", "±": "$\\pm$", "≈": "$\\approx$", "≤": "$\\le$", "≥": "$\\ge$", "→": "$\\to$",
        "∞": "$\\infty$", "√": "$\\surd$", "∫": "$\\int$", "⟨": "$\\langle$", "⟩": "$\\rangle$", "°": "$^\\circ$", "′": "$'$", "²": "$^{2}$",
        "–": "--", "—": "---", "…": "\\ldots{}", "“": "``", "”": "\'\'", "’": "\'", "‘": "`", "\u{202F}": "\\,", "\u{00A0}": "~", "\u{2009}": "\\,",
    ]
    private static let superscripts: [Character: Character] = ["⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9", "⁺": "+", "⁻": "-"]
    private static let subscripts: [Character: Character] = ["₀": "0", "₁": "1", "₂": "2", "₃": "3", "₄": "4", "₅": "5", "₆": "6", "₇": "7", "₈": "8", "₉": "9", "ₐ": "a", "ₓ": "x"]

    static func latexText(_ text: String) -> String {
        var out = "", raised = "", lowered = ""
        func flush() {
            if !raised.isEmpty { out += "$^{\(raised)}$"; raised = "" }
            if !lowered.isEmpty { out += "$_{\(lowered)}$"; lowered = "" }
        }
        // "E_R", "U_e": one letter with a short index.
        if let m = text.firstMatch(of: /(?:^|(?<before>[^A-Za-z]))(?<symbol>[A-Za-z])_(?<index>[A-Za-z]{1,3})(?![A-Za-z_])/) {
            let (head, tail) = (text[..<m.range.lowerBound] + (m.output.before ?? ""), text[m.range.upperBound...])
            return latexText(String(head)) + "$\\mathrm{\(m.output.symbol)}_\\mathrm{\(m.output.index)}$" + latexText(String(tail))
        }
        for c in text {
            if let d = superscripts[c] { if !lowered.isEmpty { flush() }; raised.append(d) }
            else if let d = subscripts[c] { if !raised.isEmpty { flush() }; lowered.append(d) }
            else { flush(); out += latexSymbols[c] ?? String(c) }
        }
        flush()
        return out
    }
}
