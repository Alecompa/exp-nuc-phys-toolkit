import Foundation

/// Where the cross section of a planned energy point comes from (the three choices of Yield & Beam Time).
public enum PlannedRateSource: Hashable, Sendable, Codable {
    /// The project's S(E), integrated over the target.
    case sFactor
    /// A constant cross section in barn, thin target.
    case crossSection(barn: Double)
    /// Thick-target plateau of a narrow resonance: laboratory energy (keV) and ωγ (eV).
    case resonance(labEnergy: Double, strength: Double)
}

/// One energy of the run plan. Values left nil follow the project's setup.
public struct PlannedPoint: Hashable, Sendable, Codable, Identifiable {
    public var id: UUID
    /// Beam energy in the laboratory, keV.
    public var energy: Double
    public var target: StoppingTarget?
    /// Å
    public var thickness: Double?
    /// Electrical current, µA.
    public var current: Double?
    /// Planned beam time, h; nil: the time that reaches the statistics goal.
    public var hours: Double?
    public var source: PlannedRateSource
    public var comment: String

    public init(id: UUID = UUID(), energy: Double, target: StoppingTarget? = nil, thickness: Double? = nil,
                current: Double? = nil, hours: Double? = nil, source: PlannedRateSource = .sFactor, comment: String = "") {
        self.id = id; self.energy = energy; self.target = target; self.thickness = thickness
        self.current = current; self.hours = hours; self.source = source; self.comment = comment
    }

    /// Points from `start` to `stop` (keV) every `step`, both ends included when the step fits; at most `limit`.
    public static func scan(from start: Double, to stop: Double, step: Double, limit: Int = 200) -> [PlannedPoint] {
        guard start.isFinite, stop.isFinite, step.isFinite, start > 0, stop > 0, step > 0 else { return [] }
        let count = min(Double(limit), (abs(stop - start) / step + 1e-9).rounded(.down) + 1)
        let sign: Double = stop >= start ? 1 : -1
        return (0..<Int(count)).map { PlannedPoint(energy: start + sign * Double($0) * step) }
    }
}

/// How the reaction is counted: efficiency, branching, background and the statistics goal.
public struct DetectionPlan: Hashable, Sendable, Codable {
    /// Use the setup's fitted efficiency curve at the γ-ray energy; otherwise `efficiencyPercent`.
    public var usesCurve: Bool
    /// Fixed detection efficiency, %; nil while not known.
    public var efficiencyPercent: Double?
    /// Energy of the detected γ ray, keV; nil: the capture γ ray, or the residual level to the ground state.
    public var gammaEnergy: Double?
    /// Branching or γ intensity per reaction, %.
    public var branchingPercent: Double
    /// Background in the peak region, counts/h; nil while not known (counted as zero).
    public var backgroundPerHour: Double?
    /// Relative statistical uncertainty wanted at each energy, %.
    public var goalPercent: Double
    /// The background is known from a run of equal length (σ² = S + 2B), or exactly (S + B).
    public var backgroundFromEqualTime: Bool

    public init(usesCurve: Bool = true, efficiencyPercent: Double? = nil, gammaEnergy: Double? = nil,
                branchingPercent: Double = 100, backgroundPerHour: Double? = nil, goalPercent: Double = 5,
                backgroundFromEqualTime: Bool = true) {
        self.usesCurve = usesCurve; self.efficiencyPercent = efficiencyPercent; self.gammaEnergy = gammaEnergy
        self.branchingPercent = branchingPercent; self.backgroundPerHour = backgroundPerHour
        self.goalPercent = goalPercent; self.backgroundFromEqualTime = backgroundFromEqualTime
    }
}

/// The part of a project the user plans: energies, detection, and time without data taking.
public struct RunPlan: Hashable, Sendable, Codable {
    public var points: [PlannedPoint]
    public var detection: DetectionPlan
    /// Beam power the target can take, W; nil while not known.
    public var powerLimit: Double?
    /// Beam time for tuning, energy changes, calibrations and target changes, h.
    public var overheadHours: Double
    /// Beam time that can be asked for, h; nil while not known.
    public var availableHours: Double?

    public init(points: [PlannedPoint] = [], detection: DetectionPlan = .init(), powerLimit: Double? = nil, overheadHours: Double = 0) {
        self.points = points; self.detection = detection; self.powerLimit = powerLimit; self.overheadHours = overheadHours
    }
}

/// The complete physics input of a project: the shared setup of the tools and the run plan.
public struct ProjectPlan: Hashable, Sendable {
    public var reaction: Reaction
    /// Laboratory beam energy of the setup, keV; used for the overview while no points are planned.
    public var beamEnergy: Double
    public var residualExcitation = 0.0
    public var target: StoppingTarget?
    /// Å
    public var thickness = 1000.0
    /// Tilt of the layers to the beam, degrees.
    public var angle = 0.0
    public var layersBefore: [StackLayer] = []
    public var temperatureT9 = 0.1
    public var sFactor = SFactorModel(s0: 1)
    public var sFactorIsPlaceholder = true
    /// Centre-of-mass energies and strengths, as in the Reaction Rate tool.
    public var resonances: [NarrowResonance] = []
    /// eV
    public var screeningPotential = 0.0
    /// Abundance of the target isotope in the target element, %.
    public var abundance = 100.0
    /// µA
    public var current = 100.0
    public var chargeState = 1
    public var efficiencyCurve = EfficiencyCurve.example
    public var run = RunPlan()
    /// Identifier in the facility library, or the user's own text.
    public var facilityID = ""
    /// The library entry. The library is read on first use: call this off the main thread.
    public var facility: Facility? { facilityID.isEmpty ? nil : FacilityLibrary.shared.facilities.first { $0.id == facilityID } }

    public init(reaction: Reaction, beamEnergy: Double) {
        self.reaction = reaction
        self.beamEnergy = beamEnergy
        if (1...92).contains(reaction.target.z) { target = .element(reaction.target.z) }
    }
}

// MARK: - Results

/// Rate, counts and time of one planned energy.
public struct PointEstimate: Hashable, Sendable, Identifiable {
    public let id: UUID
    /// Laboratory beam energy, keV.
    public let beamEnergy: Double
    public let targetName: String
    /// Å
    public let thickness: Double
    /// µA
    public let current: Double
    /// Laboratory energies entering and leaving the target layer, keV; nil when the beam does not reach it.
    public var energyIn: Double?
    public var energyOut: Double?
    public var stopsInTarget = false
    /// Yield-weighted centre-of-mass energy, keV.
    public var effectiveEnergy: Double?
    public var yieldPerIon: Double?
    public var reactionsPerSecond = 0.0
    public var gammaEnergy: Double?
    /// Fraction, nil when not known.
    public var efficiency: Double?
    /// counts/h
    public var signalPerHour = 0.0
    public var backgroundPerHour = 0.0
    /// Time that reaches the statistics goal, h (infinite without signal).
    public var hoursForGoal = Double.infinity
    /// Planned time, or the time for the goal, h.
    public var hours = Double.infinity
    /// Expected net counts in `hours`.
    public var counts = 0.0
    public var backgroundCounts = 0.0
    /// Relative statistical uncertainty after `hours` (fraction).
    public var uncertainty = Double.infinity
    /// Beam power, W (particle rate × beam energy).
    public var beamPower = 0.0
    /// Integrated electrical charge in `hours`, C.
    public var charge: Double { current * 1e-6 * hours * 3600 }
    /// Why there is no estimate, or what limits it.
    public var note: String?

    public var energyLoss: Double? { energyIn.flatMap { i in energyOut.map { i - $0 } } }
}

public struct ProjectOverview: Hashable, Sendable {
    /// Q value to the chosen residual level and its uncertainty, keV.
    public let qValue: Double
    public let qValueUncertainty: Double
    /// Laboratory threshold, keV; 0 when exothermic.
    public let threshold: Double
    public let compound: Nuclide?
    /// Lowest and highest laboratory beam energy, keV.
    public let beamEnergies: ClosedRange<Double>
    /// Excitation of the compound nucleus at those energies, keV.
    public let compoundExcitation: ClosedRange<Double>?
    /// Relativistic c.m. energies before any energy loss, keV.
    public let cmEnergies: ClosedRange<Double>
    /// c.m. energies covered inside the targets, keV; nil when no beam reaches a target.
    public let cmInTarget: ClosedRange<Double>?
    public let gamowWindow: ChargedChannel.GamowWindow?
    /// Energy loss in the target layer over the planned energies, keV.
    public let energyLoss: ClosedRange<Double>?
    /// Abundance used and natural abundance (NUBASE2020), %.
    public let abundance: Double
    public let naturalAbundance: Double?
}

public struct ProjectCheck: Hashable, Sendable, Identifiable {
    public enum Status: String, Hashable, Sendable { case pass, warn, info }
    public let id: String
    public let title: String
    public let status: Status
    public let reason: String
}

public struct ProjectEvaluation: Hashable, Sendable {
    public let overview: ProjectOverview
    public let points: [PointEstimate]
    public let checks: [ProjectCheck]
    public let overheadHours: Double

    public var warnings: [ProjectCheck] { checks.filter { $0.status == .warn } }
    /// Beam time of the points with a finite time, h, without the overhead.
    public var measuringHours: Double { points.map(\.hours).filter(\.isFinite).reduce(0, +) }
    public var totalHours: Double { measuringHours + overheadHours }
    /// Points whose time is not finite (no signal): they are missing from the total.
    public var pointsWithoutTime: Int { points.count { !$0.hours.isFinite } }

    /// Whole 8 h shifts that contain a time.
    public static func shifts(hours: Double) -> Double { hours > 0 ? (hours / 8 - 1e-9).rounded(.up) : 0 }
    public var shifts: Double { Self.shifts(hours: totalHours) }
}

// MARK: - Calculation

extension ProjectPlan {
    /// The plan's energies; the setup's beam energy as a single point while none is planned.
    var effectivePoints: [PlannedPoint] { run.points.isEmpty ? [PlannedPoint(energy: beamEnergy)] : run.points }

    public func evaluate() -> ProjectEvaluation {
        let estimates = effectivePoints.map(estimate)
        let overview = overview(estimates)
        return ProjectEvaluation(overview: overview, points: run.points.isEmpty ? [] : estimates,
                                 checks: checks(estimates, overview: overview), overheadHours: max(0, run.overheadHours))
    }

    /// Rate and beam time at one energy. Uses the same yield functions as Yield & Beam Time, and in addition
    /// counts no reactions below the reaction threshold.
    public func estimate(_ point: PlannedPoint) -> PointEstimate {
        let material = point.target ?? target
        let thickness = point.thickness ?? self.thickness
        let current = max(0, point.current ?? self.current)
        let pps = Beam.particlesPerSecond(current: current * 1e-6, chargeState: chargeState)
        var out = PointEstimate(id: point.id, beamEnergy: point.energy, targetName: material?.name ?? "none",
                                thickness: thickness, current: current)
        out.beamPower = Beam.power(particlesPerSecond: pps, energy: point.energy)
        out.backgroundPerHour = max(0, run.detection.backgroundPerHour ?? 0)
        if let h = point.hours { out.hours = max(0, h) }

        let y = yield(point, material: material, thickness: thickness, into: &out)
        out.yieldPerIon = y
        out.reactionsPerSecond = (y ?? 0) * pps

        out.gammaEnergy = gammaEnergy(cmEnergy: out.effectiveEnergy)
        out.efficiency = efficiency(gammaEnergy: out.gammaEnergy)
        let signal = out.reactionsPerSecond * (out.efficiency ?? 0) * run.detection.branchingPercent / 100     // counts/s
        let background = out.backgroundPerHour / 3600
        let equal = run.detection.backgroundFromEqualTime
        out.signalPerHour = signal * 3600
        out.hoursForGoal = CountingStatistics.time(signal: signal, background: background,
                                                   relativeUncertainty: run.detection.goalPercent / 100,
                                                   backgroundFromEqualTime: equal) / 3600
        if point.hours == nil { out.hours = out.hoursForGoal }
        if out.hours.isFinite {
            out.counts = out.signalPerHour * out.hours
            out.backgroundCounts = out.backgroundPerHour * out.hours
            out.uncertainty = CountingStatistics.relativeUncertainty(signal: signal, background: background, time: out.hours * 3600,
                                                                     backgroundFromEqualTime: equal)
        }
        if out.note == nil, out.efficiency == nil { out.note = "No detection efficiency given." }
        return out
    }

    /// Energy of the detected γ ray: the user's, the primary capture γ ray, or the residual level to the ground state.
    public func gammaEnergy(cmEnergy: Double?) -> Double? {
        if let e = run.detection.gammaEnergy, e > 0 { return e }
        if reaction.ejectile.isPhoton {
            guard let e = cmEnergy.map({ $0 + reaction.qValue(residualExcitation: residualExcitation) }), e > 0 else { return nil }
            return e
        }
        return residualExcitation > 0 ? residualExcitation : nil
    }

    private func efficiency(gammaEnergy: Double?) -> Double? {
        if run.detection.usesCurve, let e = gammaEnergy { return efficiencyCurve.fit()?.efficiency(at: e) }
        return run.detection.usesCurve ? nil : run.detection.efficiencyPercent.map { $0 / 100 }
    }

    private static func usable(_ t: StoppingTarget) -> Bool {
        t.density.isFinite && t.density > 0 && !t.components.isEmpty
            && t.components.allSatisfy { (1...92).contains($0.z) && $0.mass > 0 && $0.stoichiometry.isFinite && $0.stoichiometry > 0 }
    }

    /// Reactions per beam particle; also fills in the energies in the target and the note.
    private func yield(_ point: PlannedPoint, material: StoppingTarget?, thickness: Double, into out: inout PointEstimate) -> Double? {
        let channel = ChargedChannel.entrance(reaction)
        guard channel.isCharged, (1...92).contains(reaction.projectile.z) else {
            out.note = "Yields need a charged beam and a charged target."; return nil
        }
        guard let material, Self.usable(material), layersBefore.allSatisfy({ Self.usable($0.target) }) else {
            out.note = "No usable target material."; return nil
        }
        guard point.energy.isFinite, point.energy > 0, thickness.isFinite, thickness > 0, angle.isFinite, abs(angle) < 90 else {
            out.note = "Energy, thickness or tilt is out of range."; return nil
        }
        let ion = StoppingIon(nuclide: reaction.projectile)
        let before = layersBefore.filter { $0.thickness.isFinite && $0.thickness > 0 }
        guard let losses = try? LayerStack.transport(ion: ion, layers: before + [StackLayer(target: material, thickness: thickness)],
                                                     energy: point.energy, angle: angle) else {
            out.note = "No stopping power for this beam and target."; return nil
        }
        guard losses.count == before.count + 1, let layer = losses.last else {
            out.note = "The beam stops before the target."; return nil
        }
        out.energyIn = layer.energyIn; out.energyOut = layer.energyOut; out.stopsInTarget = layer.stopped

        let fraction = material.activeFraction(z: reaction.target.z, a: reaction.target.a, abundance: abundance / 100)
        guard fraction > 0 else {
            out.note = "\(material.name) contains no \(reaction.target.label)."; return nil
        }
        let threshold = reaction.threshold(residualExcitation: residualExcitation)
        guard layer.energyIn > threshold else {
            out.note = "Below the threshold of \(PlanFormat.significant(threshold)) keV."; return 0
        }
        let calculator = StoppingCalculator(ion: ion, target: material)
        let stopping: (Double) -> Double = { ((try? calculator.stopping(at: $0).total) ?? 0) * 1e-15 / fraction }

        switch point.source {
        case .sFactor:
            // Only the part of the target above threshold contributes.
            let exit = max(layer.energyOut, threshold)
            out.effectiveEnergy = channel.effectiveEnergy(sFactor: sFactor, entranceEnergy: layer.energyIn, exitEnergy: exit,
                                                          screening: screeningPotential, steps: 120, stopping: stopping)
            return channel.targetYield(sFactor: sFactor, entranceEnergy: layer.energyIn, exitEnergy: exit,
                                       screening: screeningPotential, steps: 120, stopping: stopping)
        case .crossSection(let barn):
            guard !layer.stopped, let n = material.activeArealDensity(z: reaction.target.z, a: reaction.target.a,
                                                                      abundance: abundance / 100, thickness: thickness, angle: angle) else {
                out.note = "The beam stops in the target: a single cross section needs a thin target."; return nil
            }
            out.effectiveEnergy = channel.cmEnergy(lab: layer.meanEnergy)
            return ChargedChannel.thinTargetYield(crossSection: barn, arealDensity: n)
        case .resonance(let labEnergy, let strength):
            guard labEnergy > layer.energyOut, labEnergy < layer.energyIn, labEnergy > threshold else {
                out.note = "The resonance is not inside the energies covered by the target."; return nil
            }
            let e = channel.cmEnergy(lab: labEnergy), eps = stopping(labEnergy)
            guard eps > 0 else { out.note = "No stopping power at the resonance."; return nil }
            out.effectiveEnergy = e
            return channel.thickTargetYield(resonanceEnergy: e, strength: strength, effectiveStopping: eps)
        }
    }

    private func overview(_ estimates: [PointEstimate]) -> ProjectOverview {
        func range(_ values: [Double]) -> ClosedRange<Double>? {
            let v = values.filter(\.isFinite)
            return v.min().flatMap { lo in v.max().map { lo...$0 } }
        }
        let channel = ChargedChannel.entrance(reaction)
        let beam = range(estimates.map { max(0, $0.beamEnergy) }) ?? 0...0
        let toCM = { (lab: Double) in TwoBodyKinematics(reaction: reaction, beamEnergy: lab).centerOfMassEnergy }
        let cm = [beam.lowerBound, beam.upperBound].map(toCM)
        let t9 = temperatureT9
        return ProjectOverview(
            qValue: reaction.qValue(residualExcitation: residualExcitation), qValueUncertainty: reaction.qValueUncertainty,
            threshold: reaction.threshold(residualExcitation: residualExcitation), compound: reaction.compoundNucleus(),
            beamEnergies: beam,
            compoundExcitation: range([beam.lowerBound, beam.upperBound].compactMap { reaction.compoundExcitation(beamEnergy: $0) }),
            cmEnergies: range(cm) ?? 0...0,
            cmInTarget: range(estimates.flatMap { [$0.energyIn, $0.energyOut].compactMap { $0 }.map(toCM) }),
            gamowWindow: channel.isCharged && t9.isFinite && t9 > 0 ? channel.gamowWindow(t9: t9) : nil,
            energyLoss: range(estimates.compactMap(\.energyLoss)),
            abundance: abundance,
            naturalAbundance: Nubase.nubase2020.groundState(z: reaction.target.z, a: reaction.target.a)?.abundance)
    }

    // MARK: Cross-checks

    private func checks(_ estimates: [PointEstimate], overview o: ProjectOverview) -> [ProjectCheck] {
        var out: [ProjectCheck] = []
        func add(_ id: String, _ title: String, _ status: ProjectCheck.Status, _ reason: String) {
            out.append(ProjectCheck(id: id, title: title, status: status, reason: reason))
        }
        let f = { (x: Double) in PlanFormat.significant(x) }
        func energies(_ p: [PointEstimate]) -> String { PlanFormat.list(p.map(\.beamEnergy)) + " keV" }
        let nucleus = reaction.target
        let points = effectivePoints
        let charged = ChargedChannel.entrance(reaction).isCharged

        if run.points.isEmpty {
            add("points", "Run plan", .warn, "No energies planned; the checks use the setup's beam energy of \(f(beamEnergy)) keV.")
        }

        // Target composition: the element first, then the isotope.
        let materials = Array(Set(points.compactMap { $0.target ?? target }))
        let lacking = materials.filter { $0.activeFraction(z: nucleus.z, a: nucleus.a, abundance: abundance / 100) <= 0 }
        if materials.isEmpty {
            add("target", "Target contains \(nucleus.label)", .warn, "No target material chosen.")
        } else if let bad = lacking.first {
            let hasElement = bad.components.contains { $0.z == nucleus.z }
            add("target", "Target contains \(nucleus.label)", .warn,
                hasElement ? "\(bad.name) contains \(nucleus.symbol), but no \(nucleus.label) with the isotopes and abundance given."
                           : "\(bad.name) contains no \(nucleus.symbol).")
        } else {
            let names = materials.map { t in
                "\(t.name): \(f(100 * t.activeFraction(z: nucleus.z, a: nucleus.a, abundance: abundance / 100))) % of the atoms are \(nucleus.label)"
            }.sorted()
            add("target", "Target contains \(nucleus.label)", .pass, names.joined(separator: "; ") + ".")
        }

        // Abundance only matters for components without an explicit isotope.
        if materials.contains(where: { $0.components.contains { $0.z == nucleus.z && $0.isotopeMassNumber == nil } }) {
            if let natural = o.naturalAbundance, natural > 0 {
                if abundance > natural * 1.001 {
                    add("abundance", "Isotopic abundance", .info, "\(f(abundance)) % \(nucleus.label) needs enriched material; natural is \(f(natural)) %.")
                } else {
                    add("abundance", "Isotopic abundance", .pass, "\(f(abundance)) % \(nucleus.label); natural is \(f(natural)) %.")
                }
            } else {
                add("abundance", "Isotopic abundance", .warn, "\(nucleus.label) has no natural abundance; \(f(abundance)) % is an input to justify.")
            }
        }

        // Threshold.
        if o.threshold > 0 {
            let below = estimates.filter { ($0.energyIn ?? $0.beamEnergy) <= o.threshold }
            let partly = estimates.filter { e in e.energyOut.map { $0 < o.threshold } ?? false }.filter { !below.contains($0) }
            if !below.isEmpty {
                add("threshold", "Beam above threshold", .warn, "At \(energies(below)) the beam on target is below the threshold of \(f(o.threshold)) keV.")
            } else if !partly.isEmpty {
                add("threshold", "Beam above threshold", .warn, "At \(energies(partly)) the beam falls below the threshold of \(f(o.threshold)) keV inside the target; only the part above it is counted.")
            } else {
                add("threshold", "Beam above threshold", .pass, "All energies are above \(f(o.threshold)) keV.")
            }
        } else {
            add("threshold", "Beam above threshold", .pass, "The channel is exothermic, Q = \(f(o.qValue)) keV.")
        }

        // Transport to and through the target.
        if charged, !materials.isEmpty {
            let missing = estimates.filter { $0.energyIn == nil }
            if missing.isEmpty {
                let lost = estimates.compactMap { e in e.energyIn.map { e.beamEnergy - $0 } }.max() ?? 0
                add("reaches", "Beam reaches the target", .pass,
                    lost > 0 ? "Entrance layers take at most \(f(lost)) keV." : "No layers before the target.")
            } else {
                add("reaches", "Beam reaches the target", .warn, "At \(energies(missing)) there is no beam on the target: \(missing[0].note ?? "transport failed")")
            }
            let stopped = estimates.filter(\.stopsInTarget)
            if !stopped.isEmpty {
                add("thin", "Beam crosses the target", .warn, "At \(energies(stopped)) the beam stops in the target: the yield is integrated down to low energy.")
            }
            thicknessCheck(estimates, add: add)
        }

        cutoffChecks(estimates, points: points, overview: o, add: add)

        // Beam.
        if let facility {
            let results = Set(estimates.map(\.beamEnergy) + [o.beamEnergies.upperBound, o.beamEnergies.lowerBound]).sorted(by: >)
                .map { ($0, facility.match(projectile: reaction.projectile, energy: $0)) }
            let title = "Beam available at \(facility.name)"
            if let (e, bad) = results.first(where: { !$0.1.isPossible }), case .no(let why) = bad {
                add("facility", title, .warn, "\(reaction.projectile.reactionLabel) at \(f(e)) keV: \(why).")
            } else if let (e, open) = results.first(where: { if case .check = $0.1 { true } else { false } }), case .check(let why) = open {
                add("facility", title, .warn, "To confirm for \(reaction.projectile.reactionLabel) at \(f(e)) keV: \(why).")
            } else {
                // One machine has to fit every energy.
                let fits = results.compactMap { if case .fits(let m) = $0.1 { m } else { nil } }
                let machines = (fits.first ?? []).filter { m in fits.allSatisfy { $0.contains(m) } }
                if machines.isEmpty {
                    add("facility", title, .warn, "The energies need more than one machine: " + results.compactMap { e, r in
                        if case .fits(let m) = r { "\(f(e)) keV \(m.joined(separator: " or "))" } else { nil }
                    }.joined(separator: "; ") + ".")
                } else { add("facility", title, .pass, "\(machines.joined(separator: ", ")) covers the energies. The beam current is not checked.") }
            }
        }
        if chargeState > reaction.projectile.z, reaction.projectile.z > 0 {
            add("charge", "Charge state", .warn, "\(chargeState)+ is more than the \(reaction.projectile.z) protons of \(reaction.projectile.label).")
        }
        if charged, let hottest = estimates.max(by: { $0.beamPower < $1.beamPower }) {
            let load = "\(f(hottest.beamPower)) W at \(f(hottest.beamEnergy)) keV and \(f(hottest.current)) µA (\(chargeState)+)"
            if let limit = run.powerLimit {
                add("power", "Power on target", hottest.beamPower > limit ? .warn : .pass, "\(load); the target's limit is \(f(limit)) W.")
            } else {
                add("power", "Power on target", .warn, "\(load). Enter the power the target can take to check it.")
            }
        }

        detectionChecks(estimates, add: add)

        if let available = run.availableHours, !run.points.isEmpty {
            let timed = estimates.map(\.hours).filter(\.isFinite)
            let needed = timed.reduce(0, +) + max(0, run.overheadHours)
            if timed.count < estimates.count {
                add("time", "Beam time available", .warn, "\(estimates.count - timed.count) of the energies have no finite time; the others need \(f(needed)) of \(f(available)) h.")
            } else {
                add("time", "Beam time available", needed <= available ? .pass : .warn, "The plan needs \(f(needed)) h with overhead; \(f(available)) h are available.")
            }
        }
        return out
    }

    private typealias Add = (String, String, ProjectCheck.Status, String) -> Void

    /// Energy loss in the target against the spacing of the planned energies.
    private func thicknessCheck(_ estimates: [PointEstimate], add: Add) {
        let f = { (x: Double) in PlanFormat.significant(x) }
        let title = "Target thickness and energy step"
        // Repeated energies (another target, a repetition) are not a step.
        var sorted: [PointEstimate] = []
        for e in estimates.filter({ $0.energyLoss != nil }).sorted(by: { $0.beamEnergy < $1.beamEnergy })
        where sorted.last.map({ e.beamEnergy - $0.beamEnergy > 1e-6 }) ?? true { sorted.append(e) }
        guard sorted.count > 1 else {
            add("step", title, .info, sorted.first?.energyLoss.map { "The target takes \(f($0)) keV; there is no energy step to compare with." }
                ?? "No energy loss to compare.")
            return
        }
        // The upper point's target reaches down towards the lower one.
        let overlaps = zip(sorted, sorted.dropFirst()).filter { ($1.energyLoss ?? 0) > $1.beamEnergy - $0.beamEnergy }
        if let worst = overlaps.max(by: { ($0.1.energyLoss ?? 0) / ($0.1.beamEnergy - $0.0.beamEnergy) < ($1.1.energyLoss ?? 0) / ($1.1.beamEnergy - $1.0.beamEnergy) }) {
            add("step", title, .warn, "At \(f(worst.1.beamEnergy)) keV the target takes \(f(worst.1.energyLoss ?? 0)) keV, more than the \(f(worst.1.beamEnergy - worst.0.beamEnergy)) keV step below it: neighbouring points overlap.")
        } else {
            let step = zip(sorted, sorted.dropFirst()).map { $1.beamEnergy - $0.beamEnergy }.min() ?? 0
            add("step", title, .pass, "The target takes at most \(f(sorted.compactMap(\.energyLoss).max() ?? 0)) keV; the smallest step is \(f(step)) keV.")
        }
    }

    /// The cross section behind the rates, and the energies against the Gamow window.
    private func cutoffChecks(_ estimates: [PointEstimate], points: [PlannedPoint], overview o: ProjectOverview, add: Add) {
        let f = { (x: Double) in PlanFormat.significant(x) }
        let channel = ChargedChannel.entrance(reaction)
        guard channel.isCharged else { return }
        let usesS = points.contains { $0.source == .sFactor }
        if usesS {
            if sFactorIsPlaceholder {
                add("sfactor", "S factor", .warn, "S = \(f(sFactor.s0)) keV b is the app's placeholder, not data: the counts and times mean nothing until it is replaced.")
            } else if let range = sFactor.tableRange,
                      let outside = estimates.compactMap(\.effectiveEnergy).first(where: { !range.contains($0) }) {
                add("sfactor", "S factor", .warn, "The S(E) table covers \(f(range.lowerBound))–\(f(range.upperBound)) keV (c.m.); \(f(outside)) keV is outside, where its end value is used.")
            } else {
                add("sfactor", "S factor", .pass, sFactor.kind == .table ? "Table of \(sFactor.table.count) points covers the energies." : "Polynomial set for this reaction, S(0) = \(f(sFactor.s0)) keV b.")
            }
            if sFactor.kind == .table, screeningPotential > 0 {
                add("screening", "Electron screening", .warn, "U_e = \(f(screeningPotential)) eV is applied on top of a table; measured S(E) data already contain laboratory screening.")
            }
            let covered = resonances.filter { r in
                zip(points, estimates).contains { p, e in
                    guard p.source == .sFactor, let hi = e.energyIn, let lo = e.energyOut else { return false }
                    return (channel.cmEnergy(lab: lo)...channel.cmEnergy(lab: hi)).contains(r.energy)
                }
            }
            if !covered.isEmpty {
                add("resonance", "Resonances in the target", .warn, "The narrow resonance\(covered.count == 1 ? "" : "s") at \(PlanFormat.list(covered.map(\.energy))) keV (c.m.) fall\(covered.count == 1 ? "s" : "") inside the target; the S-factor rate does not include \(covered.count == 1 ? "it" : "them").")
            }
        }
        let onResonance = zip(points, estimates).compactMap { p, e -> Double? in
            guard case .resonance = p.source, e.yieldPerIon ?? 0 > 0, let hi = e.energyIn, let lo = e.energyOut else { return nil }
            return hi - lo
        }
        if let loss = onResonance.min() {
            add("plateau", "Resonance yield", .warn, "The full plateau is used, an upper limit: with \(f(loss)) keV lost in the target, 90 % of it needs a resonance width below \(f(loss / 6.31)) keV (lab), centred in the target.")
        }
        if let w = o.gamowWindow, let cm = o.cmInTarget {
            let window = "\(f(w.lower))–\(f(w.upper)) keV at T₉ = \(f(temperatureT9))"
            if cm.lowerBound > w.upper {
                add("gamow", "Gamow window", .info, "The lowest energy, \(f(cm.lowerBound)) keV (c.m.), is above the window \(window): the rate needs an extrapolation.")
            } else if cm.upperBound < w.lower {
                add("gamow", "Gamow window", .info, "All energies are below the window \(window).")
            } else {
                add("gamow", "Gamow window", .pass, "The energies \(f(cm.lowerBound))–\(f(cm.upperBound)) keV (c.m.) overlap the window \(window).")
            }
        }
    }

    private func detectionChecks(_ estimates: [PointEstimate], add: Add) {
        let f = { (x: Double) in PlanFormat.significant(x) }
        let d = run.detection
        if d.usesCurve {
            let gammas = estimates.compactMap(\.gammaEnergy)
            let calibration = efficiencyCurve.points.map(\.energy)
            if gammas.isEmpty {
                add("efficiency", "Detection efficiency", .warn, "There is no γ ray to look up in the efficiency curve; enter a fixed efficiency.")
            } else if efficiencyCurve.hasSameValues(as: .example) {
                add("efficiency", "Detection efficiency", .warn, "The efficiency curve is the app's example detector. Enter yours in Detector Response.")
            } else if let lo = calibration.min(), let hi = calibration.max(), let e = gammas.first(where: { $0 > hi * 1.05 || $0 < lo * 0.95 }) {
                add("efficiency", "Detection efficiency", .warn, "\(f(e)) keV is outside the calibrated \(f(lo))–\(f(hi)) keV: the efficiency is extrapolated.")
            } else {
                add("efficiency", "Detection efficiency", .pass, "From the calibrated curve at \(f(gammas.min() ?? 0))–\(f(gammas.max() ?? 0)) keV.")
            }
        } else if let e = d.efficiencyPercent {
            add("efficiency", "Detection efficiency", e > 0 ? .pass : .warn, "Fixed at \(f(e)) %.")
        } else {
            add("efficiency", "Detection efficiency", .warn, "No efficiency given, so there are no counts.")
        }
        if let b = d.backgroundPerHour {
            add("background", "Background", .pass, "\(f(b)) counts/h in the peak region.")
        } else {
            add("background", "Background", .warn, "No background rate given; zero is assumed and the beam time is a lower limit.")
        }
        guard !run.points.isEmpty else { return }
        let silent = estimates.filter { $0.signalPerHour <= 0 }
        let short = estimates.filter { $0.signalPerHour > 0 && $0.uncertainty > d.goalPercent / 100 * 1.001 }
        if !silent.isEmpty {
            add("statistics", "Statistics goal", .warn, "No counts are expected at \(PlanFormat.list(silent.map(\.beamEnergy))) keV\(silent[0].note.map { ": \($0)" } ?? ".")")
        } else if !short.isEmpty {
            add("statistics", "Statistics goal", .warn, "The planned time misses \(f(d.goalPercent)) % at \(PlanFormat.list(short.map(\.beamEnergy))) keV.")
        } else {
            add("statistics", "Statistics goal", .pass, "Every point reaches \(f(d.goalPercent)) % statistical uncertainty.")
        }
    }
}

extension EfficiencyCurve {
    /// Same calibration values, whatever the points' identifiers (these change when the example is stored).
    public func hasSameValues(as other: EfficiencyCurve) -> Bool {
        points.map(\.energy) == other.points.map(\.energy) && points.map(\.efficiency) == other.points.map(\.efficiency)
    }
}

/// Numbers in the reasons and the proposal draft, independent of the reader's locale.
enum PlanFormat {
    /// Four significant digits; powers of ten written out outside 10⁻³…10⁶.
    static func significant(_ x: Double, digits: Int = 4) -> String {
        guard x.isFinite else { return "—" }
        if x == 0 { return "0" }
        var e = Int(floor(log10(abs(x))))
        if e < -3 || e >= 6 {
            var m = x / pow(10, Double(e))
            // 9.9996 would print as 10.00.
            if abs(m) >= 10 - 0.5 * pow(10, Double(1 - digits)) { m /= 10; e += 1 }
            return trimmed(String(format: "%.\(digits - 1)f", m)) + "×10" + Superscript.digits(e)
        }
        return trimmed(String(format: "%.\(max(0, digits - 1 - e))f", x))
    }

    /// Value and uncertainty with the same decimals, two digits on the uncertainty.
    static func measured(_ x: Double, _ u: Double) -> String {
        guard u > 0, u.isFinite, x.isFinite else { return significant(x) }
        let decimals = min(6, max(0, 1 - Int(floor(log10(u)))))
        return String(format: "%.\(decimals)f ± %.\(decimals)f", x, u).replacingOccurrences(of: "-", with: "\u{2212}")
    }

    private static func trimmed(_ s: String) -> String {
        guard s.contains(".") else { return s.replacingOccurrences(of: "-", with: "\u{2212}") }
        var t = s
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t.replacingOccurrences(of: "-", with: "\u{2212}")
    }

    /// "300, 320, 340 and 5 more"
    static func list(_ values: [Double], shown: Int = 4) -> String {
        let head = values.prefix(shown).map { significant($0) }.joined(separator: ", ")
        return values.count > shown ? head + " and \(values.count - shown) more" : head
    }
}
