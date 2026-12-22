import Charts
import NucPhysKit
import SwiftUI

/// Monte Carlo of the current setup: where the reaction happens in the target, and what a detector sees of it.
struct SimulationView: View {
    enum Plot: String, CaseIterable, Identifiable {
        case energy = "Energy", scatter = "Angle", depth = "Depth", effective = "E c.m."
        var id: String { rawValue }
    }
    enum Radiation: String { case ejectile, residualGamma }

    /// Everything a run depends on; a change cancels the running one and starts again.
    private struct RunKey: Hashable {
        let input: MonteCarlo.Input?
        let paused: Bool
    }

    @Environment(Workbench.self) private var workbench
    @State private var plot = Plot.energy

    @AppStorage("sim.distance") private var distance = 100.0         // mm
    @AppStorage("sim.radius") private var radius = 25.0              // mm
    @AppStorage("sim.spread") private var beamSpread = 1.0           // keV FWHM
    @AppStorage("sim.radiation") private var radiation = Radiation.ejectile
    @AppStorage("sim.constantSigma") private var constantSigma = false
    @AppStorage("sim.a2") private var a2 = 0.0
    @AppStorage("sim.a4") private var a4 = 0.0
    @AppStorage("sim.ejectileLoss") private var ejectileLoss = true
    @AppStorage("sim.events") private var events = 100_000
    @AppStorage("sim.seed") private var seed = 1

    @State private var output: MonteCarlo.Output?
    /// The input that gave `output`.
    @State private var outputInput: MonteCarlo.Input?
    @State private var error: String?
    @State private var running = false
    @State private var progress = 0.0
    @State private var paused = false
    /// Half-life of the residual level, s, from ENSDF.
    @State private var levelHalfLife: Double?

    var body: some View {
        Group {
            if let r = workbench.reaction, workbench.stoppingIon != nil {
                content(r, input(r))
            } else {
                NoChargedChannelView(symbol: "dice.fill")
            }
        }
        .navigationTitle("Quick Simulation")
        .inlineTitle()
    }

    // MARK: Input

    /// Not for capture, whose γ ray is the ejectile: the choice may be left over from another reaction.
    private var seesResidualGamma: Bool {
        radiation == .residualGamma && workbench.residualExcitation > 0 && !(workbench.reaction?.ejectile.isPhoton ?? false)
    }

    private func seesGamma(_ r: Reaction) -> Bool { seesResidualGamma || r.ejectile.isPhoton }

    /// The detector angle belongs to the γ or to the particle detector of the setup.
    private func angle(_ r: Reaction) -> Binding<Double> {
        @Bindable var workbench = workbench
        return seesGamma(r) ? $workbench.spectrumSetup.geometry.angle : $workbench.particleDetector.angle
    }

    private var fractionInFlight: Double {
        workbench.spectrumSetup.geometry.fractionInFlight(meanLife: levelHalfLife.map { $0 / log(2) })
    }

    private func input(_ r: Reaction) -> MonteCarlo.Input? {
        guard let target = workbench.targetLayer else { return nil }
        let gamma = seesGamma(r)
        var i = MonteCarlo.Input(
            reaction: r, beamEnergy: workbench.beamEnergy, target: target,
            crossSection: constantSigma || workbench.entranceChannel == nil ? .constant(1)
                : .sFactor(workbench.sFactorModel, resonances: workbench.resonances, screening: workbench.screeningPotential),
            detector: .init(angle: angle(r).wrappedValue, distance: distance, radius: radius,
                            resolution: gamma ? .model(workbench.resolutionModel) : .fixed(workbench.particleDetector.resolution)))
        i.beamSpread = beamSpread
        i.residualExcitation = workbench.residualExcitation
        i.layersBefore = workbench.layersBefore
        i.targetAngle = workbench.layerAngle
        i.activeFraction = workbench.activeAtomFraction ?? 0
        i.a2 = a2; i.a4 = a4
        i.detected = seesResidualGamma ? .residualGamma(inFlight: fractionInFlight) : .ejectile
        i.ejectileLoss = ejectileLoss
        i.events = events
        i.seed = UInt64(max(0, seed))
        return i
    }

    private func run(_ input: MonteCarlo.Input?) async {
        running = false
        guard let input, !paused else { return }
        // Wait for the end of typing or of a slider movement.
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        running = true; progress = 0
        let calculation = Task.detached(priority: .userInitiated) {
            Result { try MonteCarlo.run(input) { f in Task { @MainActor in progress = f } } }
        }
        let result = await withTaskCancellationHandler { await calculation.value } onCancel: { calculation.cancel() }
        guard !Task.isCancelled else { return }
        running = false
        switch result {
        case .success(let o): output = o; outputInput = input; error = nil
        case .failure(let f): output = nil; outputInput = nil; error = f.localizedDescription
        }
    }

    // MARK: Screen

    private func radiationName(_ r: Reaction) -> String {
        if seesResidualGamma { return "γ ray" }
        return switch r.ejectile {
        case .photon: "γ ray"
        case .nuclide(let n): ParticleSpectrum.particleLabel(n)
        }
    }

    @ViewBuilder
    private func content(_ r: Reaction, _ input: MonteCarlo.Input?) -> some View {
        @Bindable var workbench = workbench
        let unit = workbench.energyUnit

        ToolList {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    HeroNumber(value: output?.meanEnergy.map { Fmt.energy($0, unit: unit, decimals: unit == .keV ? 1 : 4) } ?? "—",
                               unit: unit.label, caption: "Mean detected \(radiationName(r)) energy")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { badges }
                        VStack(alignment: .leading, spacing: 8) { badges }
                    }
                }
                .padding(.vertical, 6)
                status
            }

            if let output {
                Section {
                    Picker("Plot", selection: $plot) {
                        ForEach(Plot.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    ExpandablePlot(title: "Quick Simulation") { chart(output) }
                        .padding(.vertical, 6)
                } footer: { Group { Text(plotNote(r)) }.wrappingFooter() }

                results(output, r)
            }

            Section {
                if workbench.residualExcitation > 0, !r.ejectile.isPhoton {
                    Picker("Detect", selection: $radiation) {
                        Text(r.ejectile.nuclide.map(ParticleSpectrum.particleLabel) ?? "γ").tag(Radiation.ejectile)
                        Text("γ of \(r.residual.label)").tag(Radiation.residualGamma)
                    }
                }
                NumberField(title: "Angle", value: angle(r), unit: "°", range: 0...180)
                NumberField(title: "Distance", value: $distance, unit: "mm", range: 0.1...1e5)
                NumberField(title: "Radius", value: $radius, unit: "mm", range: 0.1...1e4)
                if seesGamma(r) {
                    if let e = output?.meanEnergy {
                        ValueRow(label: "Resolution (FWHM)", value: Fmt.significant(workbench.resolutionModel.fwhm(at: e), digits: 3),
                                 unit: "keV", note: "From Detector Response")
                    }
                } else {
                    NumberField(title: "Resolution (FWHM)", value: $workbench.particleDetector.resolution, unit: "keV", range: 0...1e4)
                }
            } header: {
                Text("Detector")
            }
            .sideColumn()

            Section {
                ResidualLevelField(residual: r.residual, keV: $workbench.residualExcitation, unit: unit,
                                   maximum: max(0, (workbench.entranceChannel?.cmEnergy(lab: workbench.beamEnergy) ?? 0) + r.qValue))
                if let t = workbench.stoppingTarget {
                    ThicknessField(angstrom: $workbench.layerThickness, target: t, unit: $workbench.thicknessUnit)
                }
                DisclosureGroup("Beam, cross section and statistics") {
                    NumberField(title: "Beam spread (FWHM)", value: $beamSpread, unit: "keV", range: 0...1e4)
                    NumberField(title: "Target tilt", value: $workbench.layerAngle, unit: "°", range: 0...85)
                    if workbench.entranceChannel != nil {
                        Toggle("Constant cross section", isOn: $constantSigma)
                    }
                    if !seesResidualGamma, r.ejectile.nuclide?.z ?? 0 > 0 {
                        Toggle("Energy loss leaving the target", isOn: $ejectileLoss)
                    }
                    coefficient("Angular a₂", $a2)
                    coefficient("Angular a₄", $a4)
                    Picker("Events", selection: $events) {
                        Text("10⁴").tag(10_000)
                        Text("10⁵").tag(100_000)
                        Text("10⁶").tag(1_000_000)
                    }
                    LabeledContent("Seed") {
                        HStack(spacing: 12) {
                            Text(String(seed)).monospacedDigit().foregroundStyle(.secondary)
                            Button("New Seed", systemImage: "dice") { seed = Int.random(in: 1...999_999) }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.bordered)
                        }
                    }
                }
            } header: {
                Text("Beam and target")
            } footer: { Group { Text(footer) }.wrappingFooter() }
            .sideColumn()
        }
        .groupedList()
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneButton()
        .onChange(of: input) { paused = false }
        .task(id: RunKey(input: input, paused: paused)) { await run(input) }
        .task(id: LevelKey(residual: r.residual, energy: workbench.residualExcitation)) { await loadHalfLife(r.residual) }
        .toolbar {
            if let output, let outputInput {
                ToolbarItem(placement: .trailingBar) {
                    ShareLink(item: CSVFile(name: "simulation_\(r.plainLabelForFile)_\(Int(workbench.beamEnergy))keV",
                                            text: Self.header(outputInput, output) + output.csv),
                              preview: SharePreview("Quick simulation of \(r.label)", image: Image(systemName: "tablecells"))) {
                        Label("Export CSV", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .notebookSnapshot { snapshot(r) }
    }

    private struct LevelKey: Hashable { let residual: Nuclide; let energy: Double }

    private func loadHalfLife(_ residual: Nuclide) async {
        let ex = workbench.residualExcitation
        levelHalfLife = nil
        guard ex > 0, let scheme = await LevelSchemeLoader.load(residual), !Task.isCancelled else { return }
        levelHalfLife = scheme.levels.first { abs($0.energy - ex) < 0.5 }?.halfLifeSeconds
    }

    @ViewBuilder private var badges: some View {
        if let output {
            StatusBadge(text: "ε \(Fmt.significant(100 * output.geometricEfficiency, digits: 3)) %", symbol: "scope", tint: .green)
            if let w = output.energy.fwhm {
                StatusBadge(text: "FWHM \(Fmt.significant(w, digits: 3)) keV", symbol: "arrow.left.and.right", tint: .indigo)
            }
        }
    }

    @ViewBuilder private var status: some View {
        if running {
            HStack(spacing: 12) {
                ProgressView(value: progress).accessibilityLabel("Simulation progress")
                Button("Cancel") { paused = true }.buttonStyle(.bordered).controlSize(.small)
            }
        } else if paused {
            Button("Run Simulation", systemImage: "play.fill") { paused = false }
        }
        if let error {
            Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
        } else if let output, output.detected < 100 {
            Label("Only \(output.detected) events detected. Use more events or a larger solid angle.",
                  systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
        }
        if let i = outputInput, seesLayerEdge(i) {
            Label("The detector looks along the target layer, where particles lose much energy. Tilt the target.",
                  systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
        }
        if !constantSigma, workbench.sFactorIsPlaceholder, workbench.entranceChannel != nil {
            Label("No S(E) is set for this reaction. S = 1 keV b is a placeholder: the shapes follow the Coulomb barrier, the yield means nothing.",
                  systemImage: "info.circle").foregroundStyle(.secondary).font(.callout)
        }
    }

    /// A charged ejectile can reach the detector while moving in the plane of the target layer.
    private func seesLayerEdge(_ i: MonteCarlo.Input) -> Bool {
        guard i.detected == .ejectile, i.ejectileLoss, i.reaction.ejectile.nuclide?.z ?? 0 > 0 else { return false }
        // The normal is turned towards the detector: this is the angle between the detector axis and the plane.
        let toBeam = i.detector.angle < 90 ? i.detector.angle : 180 - i.detector.angle
        return 90 - abs(toBeam - i.targetAngle) < atan2(i.detector.radius, i.detector.distance).degrees
    }

    /// a₂ and a₄ may be negative.
    private func coefficient(_ title: String, _ value: Binding<Double>) -> some View {
        LabeledContent(title) { ScientificTextField(title: title, value: value, allowsNegative: true) }.fieldRow()
    }

    @ViewBuilder
    private func results(_ o: MonteCarlo.Output, _ r: Reaction) -> some View {
        Section {
            ValueRow(label: "Geometric efficiency", value: Fmt.significant(100 * o.geometricEfficiency, digits: 4),
                     uncertainty: Fmt.significant(100 * o.efficiencyError, digits: 2), unit: "%",
                     note: "Ω/4π = \(Fmt.significant(100 * (outputInput?.detector.solidAngleFraction ?? 0), digits: 4)) %")
            ValueRow(label: "Detected events", value: "\(o.detected)", note: "Of \(o.events) reactions"
                     + (o.stoppedInTarget > 0 ? "; \(o.stoppedInTarget) more stop in the target" : ""))
            if let s = o.rms {
                ValueRow(label: "Standard deviation", value: Fmt.significant(s, digits: 3), unit: "keV")
            }
            ValueRow(label: "Mean effective energy (c.m.)", value: Fmt.keV(o.meanEffectiveEnergy), unit: "keV")
            if let t = workbench.stoppingTarget {
                ValueRow(label: "Mean depth", value: Fmt.significant(workbench.thicknessUnit.fromAngstrom(o.meanDepth, target: t), digits: 3),
                         unit: workbench.thicknessUnit.rawValue)
            }
            if !constantSigma, !workbench.sFactorIsPlaceholder {
                ValueRow(label: "Yield", value: Fmt.significant(o.yieldPerIon), unit: "per ion")
                // ⁷Li(p,α)α: either α particle can reach the detector.
                let identical = !seesResidualGamma && workbench.residualExcitation == 0 && r.ejectile.nuclide == r.residual
                let rate = (identical ? 2 : 1) * o.yieldPerIon * workbench.particlesPerSecond * Double(o.detected) / Double(o.events) * 3600
                ValueRow(label: "Rate in the detector", value: Fmt.significant(rate, digits: 3), unit: "per h",
                         note: "At \(Fmt.significant(workbench.beamCurrent, digits: 3)) µA, before the intrinsic efficiency\(identical ? "; both \(r.residual.label) counted" : "")")
            }
        } header: {
            Text("Results")
        }
    }

    // MARK: Plots

    @ViewBuilder
    private func chart(_ o: MonteCarlo.Output) -> some View {
        switch plot {
        case .energy: HistogramChart(histogram: o.energy, scale: 1, axis: "Detected energy (keV)", tint: .green)
        case .effective: HistogramChart(histogram: o.effectiveEnergy, scale: 1, axis: "Reaction energy, c.m. (keV)", tint: .orange)
        case .depth:
            let unit = workbench.thicknessUnit
            HistogramChart(histogram: o.depth, scale: workbench.stoppingTarget.map { unit.fromAngstrom(1, target: $0) } ?? 1,
                           axis: "Reaction depth (\(unit.rawValue))", tint: .brown)
        case .scatter: ScatterChart(output: o)
        }
    }

    private func plotNote(_ r: Reaction) -> String {
        switch plot {
        case .energy: "Energy seen by the detector, with its resolution. The FWHM is taken between the outermost half-maximum points."
        case .scatter: "Emission energy against laboratory angle for up to 2000 events: grey anywhere, green towards the detector."
        case .depth: "Depth of the reaction below the target surface, measured along the normal."
        case .effective: "Energies at which the reactions happen, weighted by the cross section."
        }
    }

    private var footer: String {
        "The reaction depth follows the cross section along the slowing beam, including the beam spread and straggling. "
        + (constantSigma ? "The cross section is constant. " : "The cross section comes from the S factor, screening and resonances of Reaction Rate. ")
        + "Limits: the beam spot is a point; multiple scattering, straggling of the outgoing particle and dead layers or foils in front of the detector are left out; a tilted target is turned towards the detector; residual γ rays go straight to the ground state; every γ ray that reaches the detector gives its full energy, without Compton continuum. The Detector Spectrum tool covers foils and Compton scattering."
    }

    // MARK: Export

    private static func header(_ i: MonteCarlo.Input, _ o: MonteCarlo.Output) -> String {
        "# \(i.reaction.plainLabel), Ebeam = \(i.beamEnergy) keV, spread = \(i.beamSpread) keV FWHM, Ex = \(i.residualExcitation) keV\n"
        + "# target \(i.target.target.name.replacingOccurrences(of: "\n", with: " ")), \(i.target.thickness) A, tilt \(i.targetAngle) deg\n"
        + "# detector at \(i.detector.angle) deg, distance \(i.detector.distance) mm, radius \(i.detector.radius) mm; a2 = \(i.a2), a4 = \(i.a4)\n"
        + "# events = \(o.events), seed = \(i.seed), geometric efficiency = \(o.geometricEfficiency) +- \(o.efficiencyError)\n"
    }

    private func snapshot(_ r: Reaction) -> NotebookSnapshot? {
        guard let o = output, let i = outputInput else { return nil }
        var s = NotebookSnapshot(tool: .simulation, title: r.label, subtitle: "\(radiationName(r)) at \(Fmt.significant(i.detector.angle, digits: 4))°, \(o.events) events")
        s.add("Setup", "Beam energy", Fmt.keV(i.beamEnergy), "keV")
        s.add("Setup", "Beam spread (FWHM)", Fmt.significant(i.beamSpread, digits: 3), "keV")
        s.add("Setup", "Target", i.target.target.name)
        s.add("Setup", "Thickness", Fmt.significant(workbench.thicknessUnit.fromAngstrom(i.target.thickness, target: i.target.target)), workbench.thicknessUnit.rawValue)
        s.add("Setup", "Residual Eₓ", Fmt.keV(i.residualExcitation), "keV")
        s.add("Detector", "Distance", Fmt.significant(i.detector.distance), "mm")
        s.add("Detector", "Radius", Fmt.significant(i.detector.radius), "mm")
        s.add("Result", "Geometric efficiency", Fmt.significant(100 * o.geometricEfficiency), "%")
        s.add("Result", "Statistical error", Fmt.significant(100 * o.efficiencyError, digits: 2), "%")
        if let m = o.meanEnergy { s.add("Result", "Mean energy", Fmt.keV(m, digits: 6), "keV") }
        if let w = o.energy.fwhm { s.add("Result", "FWHM", Fmt.significant(w, digits: 3), "keV") }
        s.add("Result", "Effective energy (c.m.)", Fmt.keV(o.meanEffectiveEnergy), "keV")
        s.add("Run", "Events", "\(o.events)")
        s.add("Run", "Seed", "\(i.seed)")
        return s
    }
}

private struct HistogramChart: View {
    let histogram: MonteCarlo.Histogram
    /// Displayed units per stored unit.
    let scale: Double
    let axis: String
    let tint: Color

    var body: some View {
        let h = histogram
        // Bin edges drawn as steps, closed at zero on both sides.
        Chart {
            ForEach(0...h.counts.count, id: \.self) { i in
                let x = (h.lower + Double(i) * h.width) * scale
                let y = i < h.counts.count ? h.counts[i] : 0
                AreaMark(x: .value(axis, x), y: .value("Counts", y))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(tint.opacity(0.18))
                LineMark(x: .value(axis, x), y: .value("Counts", y))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
        }
        .chartXScale(domain: h.lower * scale...(h.lower + Double(max(1, h.counts.count)) * h.width) * scale)
        .chartXAxisLabel(axis, alignment: .leading)
        .chartYAxisLabel("Counts per bin")
        .accessibilityLabel("Histogram, \(axis)")
        .accessibilityValue("From \(Fmt.significant(h.lower * scale)) to \(Fmt.significant((h.lower + Double(h.counts.count) * h.width) * scale))")
    }
}

private struct ScatterChart: View {
    let output: MonteCarlo.Output

    var body: some View {
        Chart {
            ForEach(Array(output.emitted.enumerated()), id: \.offset) { _, s in
                PointMark(x: .value("Angle", s.angle.degrees), y: .value("Energy", s.energy))
                    .foregroundStyle(.gray.opacity(0.5))
                    .symbolSize(8)
            }
            ForEach(Array(output.accepted.enumerated()), id: \.offset) { _, s in
                PointMark(x: .value("Angle", s.angle.degrees), y: .value("Energy", s.energy))
                    .foregroundStyle(.green)
                    .symbolSize(12)
            }
        }
        .chartXScale(domain: 0...180)
        .chartXAxis { AxisMarks(values: .stride(by: 30)) }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxisLabel("Laboratory angle (°)", alignment: .leading)
        .chartYAxisLabel("Energy (keV)")
        .accessibilityLabel("Emission energy against laboratory angle")
    }
}
