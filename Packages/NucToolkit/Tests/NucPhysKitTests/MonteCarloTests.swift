import Foundation
import Testing
@testable import NucPhysKit

@Suite("Monte Carlo")
struct MonteCarloTests {
    static let carbon = StoppingTarget.element(6)

    static func input(_ notation: String = "12C(p,g)13N", energy: Double = 400, target: StoppingTarget = carbon,
                      thickness: Double = 1000, sigma: MonteCarlo.CrossSection = .constant(1),
                      angle: Double = 90, distance: Double = 50, radius: Double = 50, fwhm: Double = 0,
                      events: Int = 100_000) throws -> MonteCarlo.Input {
        var i = MonteCarlo.Input(reaction: try Reaction(notation: notation), beamEnergy: energy,
                                 target: StackLayer(target: target, thickness: thickness), crossSection: sigma,
                                 detector: .init(angle: angle, distance: distance, radius: radius, resolution: .fixed(fwhm)))
        i.events = events
        return i
    }

    /// Emission almost at rest: ¹²C(p,γ) at 1 keV has β_cm = 1.1·10⁻⁴, so Ω/4π of the disc is the efficiency.
    @Test func discEfficiencyIsTheSolidAngle() throws {
        for (angle, radius) in [(0.0, 50.0), (90, 50), (180, 20), (55, 10)] {
            let i = try Self.input(energy: 1, thickness: 1, angle: angle, radius: radius, events: 200_000)
            let o = try MonteCarlo.run(i)
            let exact = (1 - 50 / (2500 + radius * radius).squareRoot()) / 2
            print("disc \(angle)° r=\(radius): \(o.geometricEfficiency) ± \(o.efficiencyError), exact \(exact)")
            #expect(abs(o.geometricEfficiency - exact) < 4 * o.efficiencyError)
            #expect(abs(i.detector.solidAngleFraction - exact) < 1e-12)
        }
    }

    /// 1 + a₂P₂ + a₄P₄ integrated over an on-axis cone.
    @Test func angularDistributionOverTheDisc() throws {
        var i = try Self.input(energy: 1, thickness: 1, angle: 0, events: 200_000)
        i.a2 = 0.5; i.a4 = -0.3
        let o = try MonteCarlo.run(i)
        let c = 0.5.squareRoot()
        // ∫P₂ = (x³ − x)/2, ∫P₄ = (7x⁵ − 10x³ + 3x)/8, both zero at x = 1.
        let exact = (1 - c - 0.5 * (c * c * c - c) / 2 + 0.3 * (7 * pow(c, 5) - 10 * pow(c, 3) + 3 * c) / 8) / 2
        print("W(θ): \(o.geometricEfficiency) ± \(o.efficiencyError), exact \(exact)")
        #expect(abs(o.geometricEfficiency - exact) < 4 * o.efficiencyError)
        i.a2 = -2
        #expect(throws: MonteCarlo.Failure.negativeAngularDistribution) { try MonteCarlo.run(i) }
    }

    /// With a constant cross section the mean energy at the reaction is the path average of StoppingCalculator.
    @Test func meanEnergyFollowsTheStopping() throws {
        for angle in [0.0, 45] {
            var i = try Self.input(thickness: 5000)
            i.targetAngle = angle
            let o = try MonteCarlo.run(i)
            let loss = try StoppingCalculator(ion: StoppingIon(nuclide: i.reaction.projectile), target: Self.carbon)
                .energyLoss(energy: 400, thickness: 5000, angle: angle)
            print("energy loss at \(angle)°: \(400 - o.meanLabEnergy) keV, StoppingCalculator \(400 - loss.meanEnergy)")
            // The energies fill the loss evenly, plus straggling.
            let error = ((pow(loss.energyLoss, 2) / 12 + loss.sigma * loss.sigma) / Double(i.events)).squareRoot()
            #expect(abs(o.meanLabEnergy - loss.meanEnergy) < 4 * error)
        }
    }

    /// χ² of the depth histogram against a uniform one: 49 degrees of freedom, 99.9 % limit 85.4.
    @Test func constantCrossSectionGivesUniformDepth() throws {
        for seed in 1...3 as ClosedRange<UInt64> {
            var i = try Self.input(thickness: 5000)
            i.seed = seed
            let h = try MonteCarlo.run(i).depth
            #expect(h.counts.count == 50 && h.counts.reduce(0, +) == i.events)
            let expected = Double(i.events) / 50
            let chi2 = h.counts.reduce(0) { $0 + pow(Double($1) - expected, 2) / expected }
            print("depth seed \(seed): χ² = \(chi2) / 49")
            #expect(chi2 < 85.4)
        }
    }

    @Test func energiesFollowTwoBodyKinematics() throws {
        // Thin target, narrow detector, no resolution: particle, γ ray, and an excited residual.
        for (notation, energy, ex, angle) in [("7Li(p,a)4He", 1000.0, 0.0, 150.0), ("12C(p,g)13N", 1000, 0, 30),
                                              ("27Al(p,a)24Mg", 3000, 1368.7, 90)] {
            var i = try Self.input(notation, energy: energy, target: .element(notation.hasPrefix("7Li") ? 3 : notation.hasPrefix("12C") ? 6 : 13),
                                   thickness: 1, angle: angle, distance: 100, radius: 5, events: 400_000)
            i.residualExcitation = ex
            // At 90° some particles leave along the untilted layer, where even 1 Å costs energy.
            i.ejectileLoss = false
            let o = try MonteCarlo.run(i)
            let k = TwoBodyKinematics(reaction: i.reaction, beamEnergy: energy, residualExcitation: ex)
            let s = try #require(k.solutions(labAngle: angle.radians).first)
            // Energies across the face: half-opening 2.86°, one standard deviation half of it.
            let spread = abs(s.energySlope) * atan(0.05)
            let mean = try #require(o.meanEnergy)
            print("\(notation) at \(angle)°: \(mean) keV, kinematics \(s.ejectileEnergy), \(o.detected) detected, face spread ±\(spread)")
            #expect(abs(mean - s.ejectileEnergy) < 4 * spread / 2 / Double(o.detected).squareRoot() + 0.1 + 1e-3 * spread)
            #expect(o.energy.lower > s.ejectileEnergy - spread * 1.05 - 1)
        }
    }

    /// Lab efficiency of a moving source: the integral of the lab distribution over the cone, from the Jacobian.
    @Test func forwardFocusingMatchesTheJacobian() throws {
        let i = try Self.input("7Li(p,a)4He", energy: 3000, target: .element(3), thickness: 1, angle: 0, events: 200_000)
        let o = try MonteCarlo.run(i)
        let k = TwoBodyKinematics(reaction: i.reaction, beamEnergy: 3000)
        let edge = try #require(k.solutions(labAngle: .pi / 4).first).thetaCM
        let exact = (1 - cos(edge)) / 2
        print("forward focusing: \(o.geometricEfficiency) ± \(o.efficiencyError), exact \(exact), Ω/4π \(i.detector.solidAngleFraction)")
        #expect(abs(o.geometricEfficiency - exact) < 4 * o.efficiencyError)
    }

    @Test func sameSeedSameResult() throws {
        var i = try Self.input(sigma: .sFactor(SFactorModel(s0: 1.4), resonances: [NarrowResonance(energy: 360, strength: 1e-3)], screening: 0), fwhm: 3, events: 20_000)
        i.beamSpread = 2
        let a = try MonteCarlo.run(i), b = try MonteCarlo.run(i)
        #expect(a.energy == b.energy && a.depth == b.depth && a.hits == b.hits && a.csv == b.csv)
        i.seed = 2
        #expect(try MonteCarlo.run(i).energy != a.energy)
    }

    /// Yield and effective energy against the integrals of the yield tool.
    @Test func yieldMatchesTheYieldTool() throws {
        let model = SFactorModel(s0: 1.4, s1: 2e-3)
        let i = try Self.input(energy: 200, thickness: 3000, sigma: .sFactor(model, resonances: [], screening: 0))
        let o = try MonteCarlo.run(i)
        let calc = StoppingCalculator(ion: StoppingIon(nuclide: i.reaction.projectile), target: Self.carbon)
        let loss = try calc.energyLoss(energy: 200, thickness: 3000)
        let channel = ChargedChannel.entrance(i.reaction)
        let eps: (Double) -> Double = { ((try? calc.stopping(at: $0).total) ?? 0) * 1e-15 }
        let y = channel.targetYield(sFactor: model, entranceEnergy: 200, exitEnergy: loss.energyOut, stopping: eps)
        let e = try #require(channel.effectiveEnergy(sFactor: model, entranceEnergy: 200, exitEnergy: loss.energyOut, stopping: eps))
        print("yield \(o.yieldPerIon) vs \(y); E_eff \(o.meanEffectiveEnergy) vs \(e)")
        // Straggling, which the integral leaves out, raises the yield slightly.
        #expect(abs(o.yieldPerIon / y - 1) < 0.01)
        #expect(abs(o.meanEffectiveEnergy - e) < 0.3)
    }

    /// A resonance inside a thick target: the plateau yield, at the depth where the beam has slowed to E_R.
    @Test func resonanceYieldAndDepth() throws {
        let channel = ChargedChannel.entrance(try Reaction(notation: "12C(p,g)13N"))
        let res = NarrowResonance(energy: channel.cmEnergy(lab: 380), strength: 1e-3)
        let only = MonteCarlo.CrossSection.sFactor(SFactorModel(s0: 0), resonances: [res], screening: 0)
        var i = try Self.input(thickness: 8000, sigma: only)
        for spread in [0.0, 2] {
            i.beamSpread = spread
            let o = try MonteCarlo.run(i)
            let calc = StoppingCalculator(ion: StoppingIon(nuclide: i.reaction.projectile), target: Self.carbon)
            let y = channel.thickTargetYield(resonanceEnergy: res.energy, strength: 1e-3,
                                             effectiveStopping: try calc.stopping(at: 380).total * 1e-15)
            let p = try calc.energyLoss(energy: 400, thickness: 8000).profile
            let depth = try #require(p.last { $0.energy >= 380 }).depth
            print("resonance spread \(spread): yield ratio \(o.yieldPerIon / y), depth \(o.meanDepth) vs \(depth) Å, E \(o.meanLabEnergy)")
            #expect(abs(o.yieldPerIon / y - 1) < 0.01)
            #expect(abs(o.meanDepth - depth) < 60)
            #expect(abs(o.meanLabEnergy - 380) < 1e-6)
        }
    }

    /// The outgoing α loses in the layer what StoppingCalculator gives for the same path.
    @Test func ejectileLossInTheTarget() throws {
        let alpha = StoppingIon(nuclide: try #require(MassTable.ame2020.nuclide(named: "4He")))
        let al = StoppingTarget.element(13)
        let table = try MonteCarlo.RangeTable(ion: alpha, target: al, maximumEnergy: 9000)
        for (e, x) in [(8000.0, 50_000.0), (3000, 20_000), (1000, 10_000), (500, 3000)] {
            let direct = try StoppingCalculator(ion: alpha, target: al).energyLoss(energy: e, thickness: x).energyOut
            let left = try #require(table.energy(e, after: x))
            print("α \(e) keV, \(x) Å Al: \(left) vs \(direct)")
            #expect(abs(left - direct) < 1e-3 * (e - direct) + 0.05)
        }
        #expect(table.energy(500, after: 100_000) == nil)
    }

    @Test func resolutionAndWidth() throws {
        let i = try Self.input(energy: 1, thickness: 1, fwhm: 10, events: 200_000)
        let o = try MonteCarlo.run(i)
        let fwhm = try #require(o.energy.fwhm), rms = try #require(o.rms)
        print("resolution 10 keV: FWHM \(fwhm), 2.355 rms \(2.3548 * rms)")
        // The Doppler spread at 1 keV beam energy is 0.2 keV.
        #expect(abs(2.3548 * rms - 10) < 0.15)
        #expect(abs(fwhm - 10) < 0.6)
    }

    /// γ ray of the residual: centre E₀, spread E₀β/√3 from the isotropic recoil at the c.m. velocity, 90°.
    @Test func residualGammaDoppler() throws {
        var i = try Self.input("27Al(p,p')27Al", energy: 3000, target: .element(13), thickness: 1, radius: 5, events: 400_000)
        i.residualExcitation = 1014.6
        i.detected = .residualGamma(inFlight: 1)
        let k = TwoBodyKinematics(reaction: i.reaction, beamEnergy: 3000, residualExcitation: 1014.6)
        let o = try MonteCarlo.run(i)
        let expected = 1014.6 * k.pStar / k.e4Star / 3.0.squareRoot()
        let rms = try #require(o.rms), mean = try #require(o.meanEnergy)
        print("residual γ: \(mean) keV, rms \(rms) vs \(expected)")
        #expect(abs(mean - 1014.6) < 0.1)
        #expect(abs(rms / expected - 1) < 0.1)
        i.detected = .residualGamma(inFlight: 0)
        #expect(try #require(try MonteCarlo.run(i).rms) < 1e-6)
    }

    @Test func stoppingBeamAndFailures() throws {
        // 100 keV protons stop within 1 µm of a 1 mm layer: the depths must still be resolved.
        let thick = try MonteCarlo.run(try Self.input(energy: 100, thickness: 1e7, events: 10_000))
        print("stopped beam: mean depth \(thick.meanDepth) Å, bins used \(thick.depth.counts.filter { $0 > 0 }.count)")
        #expect(thick.depth.counts.allSatisfy { $0 > 0 })
        #expect(thick.depth.width * 50 < 20_000)
        var i = try Self.input(events: 1000)
        i.layersBefore = [StackLayer(target: Self.carbon, thickness: 1e7)]
        #expect(throws: MonteCarlo.Failure.beamStops) { try MonteCarlo.run(i) }
        #expect(throws: MonteCarlo.Failure.noReactions) { try MonteCarlo.run(try Self.input("7Li(p,n)7Be", energy: 1000, target: .element(3))) }
    }

    @Test func cancellationStopsTheRun() async throws {
        let i = try Self.input(events: 50_000_000)
        let task = Task.detached { try MonteCarlo.run(i) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func speed() throws {
        let i = try Self.input(thickness: 5000, sigma: .sFactor(SFactorModel(s0: 1.4), resonances: [], screening: 0), fwhm: 3)
        let clock = ContinuousClock()
        let t = try clock.measure { _ = try MonteCarlo.run(i) }
        print("10⁵ events: \(t)")
    }
}
