import Charts
import NucPhysKit
import SwiftUI

struct YieldEstimateView: View {
    @Environment(Workbench.self) private var workbench
    @State private var editingTarget = false

    enum Source: String, CaseIterable, Identifiable {
        case sFactor = "S factor", crossSection = "σ", resonance = "Resonance"
        var id: String { rawValue }
    }

    @AppStorage("yield.source") private var source = Source.sFactor
    @AppStorage("yield.sigma") private var sigma = 1.0                 // in sigmaUnit
    @AppStorage("yield.sigmaUnit") private var sigmaUnitRaw = CrossSectionUnit.nb.rawValue
    @AppStorage("yield.resonanceLab") private var resonanceLab = 0.0   // keV
    @AppStorage("yield.strength") private var strength = 1e-3          // eV
    @AppStorage("yield.gammaEnergy") private var gammaEnergy = 0.0     // keV
    /// The E_γ last filled in by the app; while `gammaEnergy` still equals it, it follows the beam energy.
    @AppStorage("yield.autoGamma") private var autoGamma = 0.0
    @AppStorage("yield.useCurve") private var useCurve = true
    @AppStorage("yield.efficiency") private var efficiencyPercent = 1.0
    @AppStorage("yield.branching") private var branchingPercent = 100.0
    @AppStorage("yield.background") private var backgroundPerHour = 10.0
    @AppStorage("yield.goal") private var goalPercent = 5.0
    @AppStorage("yield.plannedHours") private var plannedHours = 24.0
    @AppStorage("yield.equalBackground") private var equalBackground = true
    /// Reaction and level the stored E_γ and E_R were set for; they are reset when the setup changes.
    @AppStorage("yield.inputsFor") private var inputsFor = ""

    private var sigmaUnit: CrossSectionUnit { CrossSectionUnit(rawValue: sigmaUnitRaw) ?? .nb }

    struct Estimate {
        var yieldPerIon: Double?
        var effectiveEnergy: Double?
        var note: String?
    }

    var body: some View {
        Group {
            if let r = workbench.reaction, let c = workbench.entranceChannel {
                content(r, c)
            } else {
                NoChargedChannelView(symbol: "clock.badge.checkmark.fill")
            }
        }
        .navigationTitle("Yield & Beam Time")
        .inlineTitle()
        .sheet(isPresented: $editingTarget) {
            if let t = workbench.stoppingTarget { TargetSheet(initial: t) }
        }
        .onAppear(perform: followSetup)
        .onChange(of: workbench.reaction) { _, _ in followSetup() }
        .onChange(of: workbench.residualExcitation) { _, _ in followSetup() }
        .onChange(of: automaticGamma) { _, _ in followSetup() }
    }

    /// E_γ and E_R follow the reaction: a value typed for another reaction would silently give the wrong efficiency.
    private func followSetup() {
        guard let r = workbench.reaction else { return }
        let key = "\(r.plainLabel)@\(workbench.residualExcitation)"
        let changed = key != inputsFor
        if changed { inputsFor = key }
        // In the middle of the target: at the beam energy itself the resonance would sit on the surface.
        if changed || resonanceLab <= 0 {
            resonanceLab = workbench.stackOutcome?.target.map { (($0.energyIn + $0.energyOut) / 2).rounded(toPlaces: 1) } ?? workbench.beamEnergy
        }
        guard changed || gammaEnergy <= 0 || abs(gammaEnergy - autoGamma) < 0.06 || autoGamma <= 0 else { return }
        gammaEnergy = automaticGamma ?? 0
        autoGamma = gammaEnergy
    }

    /// The capture γ ray at the current beam energy, or the residual level's; nil when the reaction emits none.
    private var automaticGamma: Double? {
        guard let r = workbench.reaction else { return nil }
        let ex = workbench.residualExcitation
        if r.ejectile.isPhoton { return workbench.reactionEnergyCM.map { max(1, ($0 + r.qValue(residualExcitation: ex)).rounded(toPlaces: 1)) } }
        return ex > 0 ? ex.rounded(toPlaces: 1) : nil
    }

    /// Everything the S-factor integral depends on; the folded groups, the background and the goal are not in it.
    private struct EstimateKey: Equatable {
        let source: Source, channel: ChargedChannel, model: SFactorModel, layers: [StackLayer], energy: Double, angle: Double
        let screening: Double, abundance: Double, sigma: Double, resonance: Double, strength: Double, threshold: Double
    }
    @State private var estimates = Memo<EstimateKey, Estimate>()

    private func estimate(_ c: ChargedChannel) -> Estimate {
        let key = EstimateKey(source: source, channel: c, model: workbench.sFactorModel, layers: workbench.allLayers,
                              energy: workbench.beamEnergy, angle: workbench.layerAngle, screening: workbench.screeningPotential,
                              abundance: workbench.isotopicAbundance, sigma: sigma * sigmaUnit.scale, resonance: resonanceLab, strength: strength, threshold: threshold)
        return estimates(key) { computeEstimate(c) }
    }

    /// Laboratory threshold of the reaction to the chosen residual level, keV; 0 when exothermic.
    private var threshold: Double {
        workbench.reaction?.threshold(residualExcitation: workbench.residualExcitation) ?? 0
    }

    private func computeEstimate(_ c: ChargedChannel) -> Estimate {
        if let t = workbench.stackOutcome?.target, t.energyIn <= threshold {
            return Estimate(note: "Below the reaction threshold of \(Fmt.keV(threshold, digits: 5)) keV: no yield.")
        }
        switch source {
        case .sFactor:
            guard let t = workbench.stackOutcome?.target else {
                return Estimate(note: "The beam does not reach the target layer.")
            }
            guard workbench.activeAtomFraction != nil else {
                return Estimate(note: "The target material contains no \(workbench.reaction?.target.label ?? "target nuclei").")
            }
            let eps: (Double) -> Double = { workbench.effectiveStopping(at: $0) ?? 0 }
            let exit = max(t.energyOut, threshold)   // only the part of the target above threshold contributes
            let y = c.targetYield(sFactor: workbench.sFactorModel, entranceEnergy: t.energyIn, exitEnergy: exit,
                                  screening: workbench.screeningPotential, steps: 120, stopping: eps)
            let eff = c.effectiveEnergy(sFactor: workbench.sFactorModel, entranceEnergy: t.energyIn, exitEnergy: exit,
                                        screening: workbench.screeningPotential, steps: 120, stopping: eps)
            return Estimate(yieldPerIon: y, effectiveEnergy: eff)
        case .crossSection:
            guard let target = workbench.stackOutcome?.target else {
                return Estimate(note: "The beam does not reach the target layer.")
            }
            guard !target.stopped else {
                return Estimate(note: "The beam stops inside the target. Use the energy-dependent S-factor integration instead of the thin-target approximation.")
            }
            guard let n = workbench.activeArealDensity else {
                return Estimate(note: "The target material contains no \(workbench.reaction?.target.label ?? "target nuclei").")
            }
            return Estimate(yieldPerIon: ChargedChannel.thinTargetYield(crossSection: sigma * sigmaUnit.scale, arealDensity: n),
                            effectiveEnergy: workbench.stackOutcome?.target.map { c.cmEnergy(lab: $0.meanEnergy) })
        case .resonance:
            guard let target = workbench.stackOutcome?.target else {
                return Estimate(note: "The beam does not reach the target layer.")
            }
            guard resonanceLab > target.energyOut, resonanceLab < target.energyIn, resonanceLab > threshold else {
                return Estimate(note: "The resonance must lie inside the target's traversed energy interval, above the reaction threshold, for the thick-target plateau approximation.")
            }
            guard strength > 0 else { return Estimate(note: "Enter the resonance strength ωγ.") }
            guard let eps = workbench.effectiveStopping(at: resonanceLab) else {
                return Estimate(note: "No stopping for the target material at E_R.")
            }
            let ecm = c.cmEnergy(lab: resonanceLab)
            return Estimate(yieldPerIon: c.thickTargetYield(resonanceEnergy: ecm, strength: strength, effectiveStopping: eps),
                            effectiveEnergy: ecm)
        }
    }

    /// Inputs under the beam time that are the app's examples, not the user's.
    private var doubt: String? {
        let parts = [source == .sFactor && workbench.sFactorIsPlaceholder ? "a placeholder S factor" : nil,
                     useCurve && !detectsParticle && workbench.efficiencyCurve.hasSameValues(as: .example) ? "the example detector" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : "Not a prediction yet: uses \(parts.joined(separator: " and "))."
    }

    /// The smallest quantity that gives the detection limit in the planned time; the counts are proportional to it.
    private func smallest(_ factor: Double, _ est: Estimate) -> (label: String, value: String, unit: String)? {
        guard factor.isFinite, factor > 0 else { return nil }
        switch source {
        case .sFactor:
            guard let e = est.effectiveEnergy else { return nil }
            return ("Smallest measurable S", Fmt.significant(workbench.sFactorModel.s(at: e) * factor, digits: 3), "keV b")
        case .crossSection: return ("Smallest measurable σ", Fmt.significant(sigma * factor, digits: 3), sigmaUnit.rawValue)
        case .resonance: return ("Smallest measurable ωγ", Fmt.significant(strength * factor, digits: 3), "eV")
        }
    }

    /// Puts a resonance into this tool, for `workbench`'s reaction, with the beam centring it in the target.
    static func useResonance(lab energy: Double, in workbench: Workbench, defaults: UserDefaults = .standard) {
        guard let r = workbench.reaction else { return }
        workbench.beamEnergy = energy
        centre(resonance: energy, in: workbench)
        let key = "\(r.plainLabel)@\(workbench.residualExcitation)"
        if defaults.string(forKey: "yield.inputsFor") != key { defaults.set(0.0, forKey: "yield.gammaEnergy") }
        // The strength belongs to another resonance.
        if defaults.double(forKey: "yield.resonanceLab") != energy { defaults.set(0.0, forKey: "yield.strength") }
        defaults.set(key, forKey: "yield.inputsFor")
        defaults.set(energy, forKey: "yield.resonanceLab")
        defaults.set(Source.resonance.rawValue, forKey: "yield.source")
    }

    /// Beam energy that puts the resonance in the middle of the target, after the entrance layers.
    static func centre(resonance energy: Double, in workbench: Workbench) {
        // The losses change little with energy: two rounds are enough.
        for _ in 0..<2 {
            guard let t = workbench.stackOutcome?.target, !t.stopped else { return }
            workbench.beamEnergy = (energy + (workbench.beamEnergy - t.energyIn) + (t.energyIn - t.energyOut) / 2).rounded(toPlaces: 1)
        }
    }

    /// The detected radiation is the ejectile itself, charged or a neutron: there is no γ ray in the exit channel.
    private var detectsParticle: Bool {
        guard let r = workbench.reaction, case .nuclide(let e) = r.ejectile else { return false }
        return e.a > 0 && workbench.residualExcitation == 0
    }

    private var efficiency: Double {
        useCurve && !detectsParticle ? (workbench.efficiencyCurve.fit()?.efficiency(at: gammaEnergy) ?? 0) : efficiencyPercent / 100
    }

    /// Flags an efficiency taken outside the calibration points of the fit.
    private var efficiencyNote: String {
        let es = workbench.efficiencyCurve.points.map(\.energy)
        guard let lo = es.min(), let hi = es.max() else { return "Detector Response fit" }
        if gammaEnergy > hi * 1.05 || gammaEnergy < lo * 0.95 {
            return "Extrapolated: calibration points span \(Fmt.keV(lo, digits: 4))–\(Fmt.keV(hi, digits: 4)) keV"
        }
        return "Detector Response fit"
    }

    @ViewBuilder
    private func content(_ r: Reaction, _ c: ChargedChannel) -> some View {
        @Bindable var workbench = workbench
        let est = estimate(c)
        let pps = workbench.particlesPerSecond
        let reactions = (est.yieldPerIon ?? 0) * pps
        let signal = reactions * efficiency * branchingPercent / 100           // counts/s
        let background = backgroundPerHour / 3600
        let time = CountingStatistics.time(signal: signal, background: background, relativeUncertainty: goalPercent / 100,
                                           backgroundFromEqualTime: equalBackground)
        let after = CountingStatistics.relativeUncertainty(signal: signal, background: background, time: plannedHours * 3600,
                                                           backgroundFromEqualTime: equalBackground)

        ToolList {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    let d = Fmt.duration(time)
                    HeroNumber(value: signal > 0 ? d.value : "—", unit: signal > 0 ? d.unit : "",
                               caption: "Beam time for \(Fmt.significant(goalPercent, digits: 3)) % statistics")
                    HStack(spacing: 8) {
                        StatusBadge(text: "\(Fmt.significant(signal * 3600, digits: 3)) counts/h", symbol: "waveform", tint: .green)
                        StatusBadge(text: "S/B \(background > 0 ? Fmt.significant(signal / background, digits: 2) : "∞")",
                                    symbol: "chart.bar.fill", tint: .indigo)
                    }
                    if let doubt {
                        Label(doubt, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                    }
                }
                .padding(.vertical, 6)
            }

            Section {
                Picker("Cross section from", selection: $source.animation(.smooth)) {
                    ForEach(Source.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                switch source {
                case .sFactor:
                    if let t = workbench.stackOutcome?.target {
                        ValueRow(label: "Target layer", value: "\(Fmt.keV(t.energyIn, digits: 5))→\(Fmt.keV(t.energyOut, digits: 5))",
                                 unit: "keV", note: "Lab energies, from Energy Loss")
                    }
                    ValueRow(label: "S at the effective energy", value: est.effectiveEnergy.map { Fmt.significant(workbench.sFactorModel.s(at: $0)) } ?? "—",
                             unit: "keV b", note: "From the Reaction Rate model")
                case .crossSection:
                    LabeledContent("σ") {
                        HStack(spacing: 6) {
                            ScientificTextField(title: "σ", value: $sigma)
                            Picker("Unit", selection: $sigmaUnitRaw) {
                                ForEach(CrossSectionUnit.allCases) { Text($0.rawValue).tag($0.rawValue) }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }
                    if let n = workbench.activeArealDensity {
                        ValueRow(label: "\(r.target.label) areal density", value: Fmt.significant(n / 1e15), unit: "10¹⁵ at/cm²")
                    }
                case .resonance:
                    NumberField(title: "E_R (lab)", value: $resonanceLab, unit: "keV", range: 1e-3...1e6)
                    ScientificField(title: "ωγ", value: $strength, unit: "eV")
                    if let t = workbench.stackOutcome?.target, !(resonanceLab > t.energyOut && resonanceLab < t.energyIn), resonanceLab > threshold {
                        Button("Set the beam to centre it in the target", systemImage: "scope") {
                            withAnimation(.smooth) { workbench.beamEnergy = resonanceLab; Self.centre(resonance: resonanceLab, in: workbench) }
                        }
                    }
                }
                DisclosureGroup {
                    Button {
                        editingTarget = true
                    } label: {
                        LabeledContent {
                            HStack(spacing: 6) {
                                Text(workbench.stoppingTarget?.name ?? "None").foregroundStyle(.secondary)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                        } label: {
                            Text("Material")
                        }
                    }
                    .foregroundStyle(.primary)
                    .rowButton()
                    NumberField(title: "\(r.target.label) abundance", value: $workbench.isotopicAbundance, unit: "%", range: 0...100)
                    Text("Natural abundance by default (NUBASE2020); set your enrichment. Isotopes written explicitly in a formula, such as [17O], ignore this factor.")
                        .font(.caption).foregroundStyle(.secondary)
                } label: {
                    LabeledContent("Target", value: "\(workbench.stoppingTarget?.name ?? "None") · \(Fmt.significant(workbench.isotopicAbundance, digits: 4)) % \(r.target.label)")
                }
                if let note = est.note {
                    Label(note, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                }
                if source == .sFactor, workbench.sFactorIsPlaceholder {
                    Label("No S(E) set for \(r.label): S = 1 keV b is a placeholder. Set it in Reaction Rate or take it from EXFOR.",
                          systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                }
                if source == .sFactor, workbench.sFactorModel.kind == .table, workbench.screeningPotential > 0 {
                    Label("A measured S(E) table already contains laboratory screening; U_e = \(Fmt.significant(workbench.screeningPotential, digits: 3)) eV is applied on top.",
                          systemImage: "info.circle").foregroundStyle(.secondary).font(.callout)
                }
                if source == .sFactor, let t = workbench.stackOutcome?.target {
                    let inside = workbench.resonances.filter { $0.strength > 0 && $0.energy > c.cmEnergy(lab: t.energyOut) && $0.energy < c.cmEnergy(lab: t.energyIn) }
                    if !inside.isEmpty {
                        Label("Not included: the narrow resonance\(inside.count == 1 ? "" : "s") of Reaction Rate at \(inside.map { Fmt.keV($0.energy) }.joined(separator: ", ")) keV (c.m.), inside the target. Use the Resonance source or Quick Simulation.",
                              systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                    }
                }
                if source == .resonance, est.yieldPerIon != nil, let t = workbench.stackOutcome?.target {
                    let loss = t.energyIn - t.energyOut
                    Label("Full plateau, so an upper limit: the beam loses \(Fmt.keV(loss, digits: 3)) keV in the target, and 90 % of the plateau needs a resonance width Γ below \(Fmt.keV(loss / 6.31, digits: 2)) keV (lab), centred in the target.",
                          systemImage: "info.circle").foregroundStyle(.secondary).font(.callout)
                }
                if let y = est.yieldPerIon {
                    ValueRow(label: "Yield", value: Fmt.significant(y), unit: "per ion")
                }
                if let e = est.effectiveEnergy {
                    ValueRow(label: "Effective energy (c.m.)", value: Fmt.keV(e, digits: 5), unit: "keV")
                }
            } header: {
                Text("Reaction yield")
            } footer: { Group {
                Text(footer)
            }.wrappingFooter() }

            Section {
                NumberField(title: "Current", value: $workbench.beamCurrent, unit: "µA", range: 1e-9...1e6)
                Stepper(value: $workbench.chargeState, in: 1...max(1, r.projectile.z)) {
                    LabeledContent("Charge state") { Text("\(workbench.chargeState)+").monospacedDigit() }
                }
                ValueRow(label: "Reactions", value: Fmt.significant(reactions), unit: "per s")
            } header: {
                Text("Beam")
            }
            .sideColumn()

            Section {
                if detectsParticle, case .nuclide(let e) = r.ejectile {
                    LabeledContent("Detected", value: ParticleSpectrum.particleLabel(e))
                    NumberField(title: e.z > 0 ? "Efficiency (Ω/4π)" : "Neutron detection efficiency", value: $efficiencyPercent, unit: "%", range: 0...100)
                } else {
                    NumberField(title: "γ-ray energy", value: $gammaEnergy, unit: "keV", range: 1...1e5)
                    if let e = workbench.reactionEnergyCM, r.ejectile.isPhoton {
                        Button("Capture to ground state, \(Fmt.keV(e + r.qValue, digits: 5)) keV") {
                            gammaEnergy = (e + r.qValue).rounded(toPlaces: 1)
                        }
                        .font(.callout)
                    } else if workbench.residualExcitation > 0 {
                        Button("\(r.residual.label) level → ground state, \(Fmt.keV(workbench.residualExcitation, digits: 5)) keV") {
                            gammaEnergy = workbench.residualExcitation.rounded(toPlaces: 1)
                        }
                        .font(.callout)
                    }
                    Toggle("Efficiency from detector curve", isOn: $useCurve.animation(.smooth))
                    if useCurve {
                        ValueRow(label: "Full-energy efficiency", value: Fmt.significant(100 * efficiency, digits: 3), unit: "%",
                                 note: efficiencyNote)
                    } else {
                        NumberField(title: "Efficiency", value: $efficiencyPercent, unit: "%", range: 0...100)
                    }
                }
                NumberField(title: detectsParticle ? "Branching" : "Branching / γ intensity", value: $branchingPercent, unit: "%", range: 0...100)
                ValueRow(label: "Signal", value: Fmt.significant(signal * 3600), unit: "counts/h")
                ValueRow(label: "Per charge", value: Fmt.significant(signal / (workbench.beamCurrent * 1e-6) ), unit: "counts/C")
            } header: {
                Text("Detection")
            }
            .sideColumn()

            Section {
                NumberField(title: "Background in peak", value: $backgroundPerHour, unit: "counts/h", range: 0...1e12)
                Toggle("Background from equal-time run", isOn: $equalBackground)
                NumberField(title: "Goal", value: $goalPercent, unit: "%", range: 0.01...100)
                let d = Fmt.duration(time)
                ValueRow(label: "Beam time", value: d.value, unit: d.unit)
                ValueRow(label: "Charge needed", value: Fmt.significant(time * workbench.beamCurrent * 1e-6, digits: 3), unit: "C")
                if signal > 0 {
                    UncertaintyChart(signal: signal, background: background, equal: equalBackground, goal: goalPercent / 100)
                        .plotHeight(200)
                        .padding(.vertical, 6)
                }
                DisclosureGroup("With a planned run time") {
                    NumberField(title: "Planned time", value: $plannedHours, unit: "h", range: 1e-3...1e6)
                    ValueRow(label: "Statistical uncertainty", value: Fmt.significant(100 * after, digits: 3), unit: "%",
                             note: "After the planned time")
                    ValueRow(label: "Detection limit (Currie)", value: Fmt.significant(CountingStatistics.detectionLimit(backgroundCounts: background * plannedHours * 3600, backgroundFromEqualTime: equalBackground), digits: 3),
                             unit: "counts", note: "L_D in the planned time")
                    if signal > 0, let s = smallest(CountingStatistics.detectionLimit(backgroundCounts: background * plannedHours * 3600, backgroundFromEqualTime: equalBackground) / (signal * plannedHours * 3600), est) {
                        ValueRow(label: s.label, value: s.value, unit: s.unit, note: "Gives L_D counts in the planned time")
                    }
                }
            } header: {
                Text("Statistics")
            } footer: { Group {
                Text("σ_net/N = √(S + kB)/S, k = 2 when the background comes from a run of equal length, 1 when it is known exactly. Excludes dead time and systematic uncertainties.")
            }.wrappingFooter() }
        }
        .groupedList()
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneButton()
        .notebookSnapshot {
            var s = NotebookSnapshot(tool: .yieldEstimate, title: r.label, subtitle: "Beam time for \(Fmt.significant(goalPercent, digits: 3)) %")
            s.add("Yield", "Source", source.rawValue)
            if let y = est.yieldPerIon { s.add("Yield", "Yield", Fmt.significant(y), "per ion") }
            if let e = est.effectiveEnergy { s.add("Yield", "Effective energy (c.m.)", Fmt.keV(e), "keV") }
            s.add("Beam", "Current", Fmt.significant(workbench.beamCurrent), "µA")
            s.add("Beam", "Reactions", Fmt.significant(reactions), "per s")
            if !detectsParticle { s.add("Detection", "γ energy", Fmt.keV(gammaEnergy), "keV") }
            s.add("Detection", "Efficiency", Fmt.significant(100 * efficiency, digits: 3), "%")
            s.add("Detection", "Signal", Fmt.significant(signal * 3600), "counts/h")
            s.add("Statistics", "Background", Fmt.significant(backgroundPerHour), "counts/h")
            let d = Fmt.duration(time)
            s.add("Statistics", "Beam time", d.value, d.unit)
            return s
        }
    }

    private var footer: String {
        switch source {
        case .sFactor: "Y = ∫ σ(E)/ε_eff(E) dE across the target layer of Energy Loss, σ from the S factor of Reaction Rate including electron screening U_e."
        case .crossSection: "Thin target: Y = σ N_t, with N_t the active nuclei per cm² in the target layer."
        case .resonance: "Infinitely thick target: Y = (λ²/2)(m₁+m₂)/m₂ ωγ/ε_eff (the yield plateau)."
        }
    }
}

private struct UncertaintyChart: View {
    let signal: Double, background: Double, equal: Bool, goal: Double

    var body: some View {
        let t0 = CountingStatistics.time(signal: signal, background: background, relativeUncertainty: goal, backgroundFromEqualTime: equal)
        let lo = max(t0 / 100, 1), hi = max(t0 * 30, lo * 10)
        let pts: [(Double, Double)] = (0...60).map { i in
            let t = lo * pow(hi / lo, Double(i) / 60)
            return (t / 3600, 100 * CountingStatistics.relativeUncertainty(signal: signal, background: background, time: t, backgroundFromEqualTime: equal))
        }
        Chart {
            ForEach(pts, id: \.0) { p in
                LineMark(x: .value("Time", p.0), y: .value("Uncertainty", p.1))
                    .foregroundStyle(.green)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            RuleMark(y: .value("Goal", goal * 100))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(.secondary)
            PointMark(x: .value("Time", t0 / 3600), y: .value("Uncertainty", goal * 100))
                .foregroundStyle(.green)
                .symbolSize(70)
        }
        .chartXScale(type: .log)
        .chartYScale(type: .log)
        .chartXAxisLabel("Beam time (h)", alignment: .leading)
        .chartYAxisLabel("Statistical uncertainty (%)")
        .accessibilityLabel("Statistical uncertainty versus beam time")
    }
}
