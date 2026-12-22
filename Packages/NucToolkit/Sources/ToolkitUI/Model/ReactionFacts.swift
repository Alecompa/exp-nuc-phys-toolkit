import Foundation
import NucPhysKit

/// One number about the current setup for the overview, with the tool that explains it.
struct ReactionFact: Identifiable, Equatable {
    let tool: Tool
    let title: String
    let value: String
    var unit = ""
    var note = ""
    var id: Tool { tool }
}

extension ReactionFact {
    /// "What about this reaction?" in at most eight numbers, all from the same calls the tools make.
    @MainActor static func facts(_ w: Workbench) -> [ReactionFact] {
        guard let r = w.reaction else { return [] }
        let unit = w.energyUnit, ex = w.residualExcitation
        func energy(_ keV: Double) -> String { Fmt.energy(keV, unit: unit, decimals: unit == .keV ? 1 : 4) }
        let k = TwoBodyKinematics(reaction: r, beamEnergy: w.reactionEnergy, residualExcitation: ex)
        var out: [ReactionFact] = []

        let threshold = r.threshold(residualExcitation: ex)
        out.append(ReactionFact(tool: .qValue, title: "Q value", value: (r.qValue > 0 ? "+" : "") + energy(r.qValue), unit: unit.label,
                                note: threshold > 0 ? "Threshold \(energy(threshold)) \(unit.label)" : "No threshold"))
        out.append(ReactionFact(tool: .kinematics, title: "E (c.m.)", value: energy(k.centerOfMassEnergy), unit: unit.label,
                                note: k.isOpen ? "Channel open" : "Channel closed"))
        if let cn = r.compoundNucleus(), let e = r.compoundExcitation(beamEnergy: w.reactionEnergy) {
            out.append(ReactionFact(tool: .levelScheme, title: "Compound \(cn.label)", value: energy(e), unit: unit.label, note: "Excitation energy"))
        }
        if r.ejectile.isPhoton {
            if let p = InBeamGamma.primary(r, beamEnergy: w.reactionEnergy, finalLevel: ex) {
                out.append(ReactionFact(tool: .gammaDoppler, title: "Primary γ", value: energy(p.restEnergy), unit: unit.label,
                                        note: ex > 0 ? "To \(energy(ex)) \(unit.label), c.m." : "To the ground state, c.m."))
            }
        } else if k.isOpen {
            // At 90° where the kinematics allow it, else at half the largest angle.
            let angle = min(90, (k.maxEjectileAngle.map { $0 * 180 / .pi / 2 }) ?? 90)
            if let s = k.solutions(labAngle: angle * .pi / 180).first {
                out.append(ReactionFact(tool: .spectrum, title: "\(r.ejectile.label) energy", value: energy(s.ejectileEnergy), unit: unit.label,
                                        note: "At \(Fmt.number(angle, decimals: angle < 10 ? 1 : 0))° lab"))
            }
        }
        if let c = w.entranceChannel {
            let g = c.gamowWindow(t9: w.temperatureT9)
            let ecm = w.reactionEnergyCM ?? 0
            out.append(ReactionFact(tool: .gamowWindow, title: "Gamow window",
                                    value: "\(Fmt.keV(g.lower, digits: 3))–\(Fmt.keV(g.upper, digits: 3))", unit: "keV",
                                    note: "T₉ = \(Fmt.significant(w.temperatureT9, digits: 2)), beam \(ecm < g.lower ? "below" : ecm > g.upper ? "above" : "inside")"))
            let barrier = c.coulombBarrier(radius: c.radius(r0: w.channelRadiusR0))
            out.append(ReactionFact(tool: .penetrability, title: "Coulomb barrier", value: energy(barrier), unit: unit.label,
                                    note: "Beam at \(Fmt.significant(100 * ecm / barrier, digits: 3)) %"))
        }
        if let target = w.stoppingTarget {
            let layer = "\(Fmt.significant(w.thicknessUnit.fromAngstrom(w.layerThickness, target: target), digits: 3)) \(w.thicknessUnit.rawValue) \(target.name)"
            if let t = w.stackOutcome?.target {
                out.append(ReactionFact(tool: .energyLoss, title: "Loss in target", value: t.stopped ? "Stops" : energy(t.energyLoss),
                                        unit: t.stopped ? "" : unit.label, note: layer))
            } else if w.stoppingIon != nil {
                out.append(ReactionFact(tool: .energyLoss, title: "Loss in target", value: "Not reached", note: layer))
            }
        }
        return out
    }

    /// Measured data on the reaction in the bundled EXFOR index.
    static func measured(_ datasets: [ExforDataset]) -> ReactionFact {
        let years = datasets.map(\.year)
        let span = years.min().flatMap { a in years.max().map { a == $0 ? "\(a)" : "\(a)–\($0)" } } ?? "None for this channel"
        return ReactionFact(tool: .exfor, title: "EXFOR tables", value: "\(datasets.count)", note: span)
    }
}

/// What a search on the home screen (or the Mac sidebar) finds: tools, and the reaction or nuclide it spells.
struct ToolSearch: Equatable {
    var tools: [Tool] = []
    var reaction: Reaction?
    var nuclide: Nuclide?
    var isEmpty: Bool { tools.isEmpty && reaction == nil && nuclide == nil }

    init(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        let words = q.split(separator: " ").map(String.init)
        tools = ToolCatalog.sections.flatMap { s in s.tools.map { (s, $0) } }
            .filter { s, t in
                let text = "\(t.title) \(t.subtitle) \(t.keywords) \(s.title)"
                return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
            }
            .map(\.1)
            // A match in the name comes before one in the description.
            .enumerated().sorted { a, b in
                let ha = a.element.title.localizedCaseInsensitiveContains(q), hb = b.element.title.localizedCaseInsensitiveContains(q)
                return ha == hb ? a.offset < b.offset : ha
            }
            .map(\.element)
        if q.contains("(") { reaction = try? Reaction(notation: q) }
        else if q.contains(where: \.isNumber), q.contains(where: \.isLetter) { nuclide = MassTable.ame2020.nuclide(named: q) }
    }
}

extension Tool {
    /// Words people search for that are in neither the title nor the subtitle.
    var keywords: String {
        switch self {
        case .qValue: "mass excess separation AME"
        case .kinematics: "angle recoil Jacobian two-body"
        case .stopping: "dE/dx SRIM range"
        case .energyLoss: "foil window backing dead layer thickness effective energy"
        case .rutherford: "elastic monitor RBS"
        case .gamowWindow: "temperature barrier stellar"
        case .penetrability: "Wigner reduced width ANC Coulomb functions"
        case .sFactor: "astrophysical screening"
        case .resonanceStrength: "omega gamma plateau"
        case .reactionRate: "stellar temperature"
        case .gammaDoppler: "beta velocity"
        case .yieldEstimate: "proposal count rate Currie statistics"
        case .beamCurrent: "charge ampere pps heating"
        case .spectrum: "gamma simulation HPGe silicon escape Compton"
        case .spectrumAnalysis: "calibration peak fit import Spe Chn"
        case .detector: "HPGe FWHM solid angle"
        case .sources: "60Co 137Cs 152Eu certificate"
        case .decay: "half-life activity"
        case .exfor: "data literature"
        case .openChannels: "exit channel threshold neutron contaminant background"
        case .levelScheme: "ENSDF NUBASE spin parity"
        case .angular: "IBANDL R33 dσ/dΩ"
        case .evaluated: "ENDF JEFF JENDL"
        case .talys: "Hauser-Feshbach statistical model"
        case .targets: "backing evaporated implanted gas"
        case .backgrounds: "contaminant fluorine carbon"
        case .simulation: "Monte Carlo geometry"
        case .facilities: "accelerator laboratory proposal"
        case .constants, .units, .formulas: "reference"
        }
    }
}
