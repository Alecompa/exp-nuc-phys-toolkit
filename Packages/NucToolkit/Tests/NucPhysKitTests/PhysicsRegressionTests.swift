import Foundation
import Testing
@testable import NucPhysKit

/// Regressions of the 2026-12 review. Expected values come from formulas, tables or conservation laws written out
/// here, not from the code under test.
@Suite("Physics regressions")
struct PhysicsRegressionTests {
    private let table = MassTable.ame2020
    private func nuclide(_ name: String) throws -> Nuclide { try #require(table.nuclide(named: name)) }
    private func elastic(_ a: String, _ b: String, _ e: Double) throws -> TwoBodyKinematics {
        RutherfordScattering(projectile: try nuclide(a), target: try nuclide(b), beamEnergy: e).kinematics
    }

    // MARK: Kinematics

    /// Equal masses: the products leave at 90° to each other, so there is one solution below 90° and none above,
    /// with T = T₀ cos²θ (non-relativistic), at every energy.
    @Test func equalMassElasticHasOneSolutionBelow90Degrees() throws {
        for name in ["p", "4He", "12C", "16O"] {
            for e in stride(from: 50.0, through: 5000, by: 50) {
                let k = try elastic(name, name, e)
                let s = k.solutions(labAngle: 45.0.radians)
                #expect(s.count == 1, "\(name) \(e)")
                #expect(abs(s[0].ejectileEnergy / (e / 2) - 1) < 2e-3)
                #expect(k.solutions(labAngle: 120.0.radians).isEmpty, "\(name) \(e)")
                #expect(k.maxEjectileAngle == .pi / 2 && k.maxResidualAngle == .pi / 2)
                // θ_lab = θ*/2; the point at rest (θ* = 180°) has no angle.
                let curve = k.curve(samples: 181)
                #expect(curve.count == 180)
                #expect(curve.allSatisfy { abs($0.ejectileAngle - $0.thetaCM / 2) < 2e-3 })
            }
        }
    }

    /// In any elastic scattering the struck nucleus was at rest: it recoils below 90°.
    @Test func elasticRecoilStaysBelow90Degrees() throws {
        for e in stride(from: 100.0, through: 3000, by: 100) {
            let k = try elastic("p", "27Al", e)
            #expect(k.maxResidualAngle == .pi / 2)
            #expect(k.maxEjectileAngle == nil)
            // Inverse kinematics keeps its two branches: sin θ_max = m₂/m₁.
            let inverse = try elastic("27Al", "p", e)
            #expect(abs(sin(try #require(inverse.maxEjectileAngle)) - inverse.m2 / inverse.m1) < 1e-4)
            #expect(inverse.solutions(labAngle: 1.0.radians).count == 2)
        }
    }

    // MARK: Nuclides

    @Test func everyIsomerIsFoundByItsOwnLabel() {
        for s in Nubase.nubase2020.states {
            #expect(Nubase.nubase2020.state(named: s.plainLabel)?.id == s.id, "\(s.plainLabel)")
        }
        #expect(Nubase.nubase2020.state(named: "55mn")?.plainLabel == "55Mn")
        #expect(Nubase.nubase2020.state(named: "60ni")?.plainLabel == "60Ni")
    }

    @Test func groundStateSpins() throws {
        func spin(_ z: Int, _ a: Int) -> Double? { Nubase.nubase2020.groundState(z: z, a: a)?.spin }
        #expect(spin(1, 1) == 0.5 && spin(1, 2) == 1 && spin(3, 7) == 1.5 && spin(6, 12) == 0)
        #expect(spin(3, 10) == nil)                        // (1-,2-)
    }

    // MARK: Gas targets and stopping

    /// Mean atomic mass × atoms per molecule is the molar mass (g/mol, standard atomic weights).
    @Test func libraryGasesHaveTheirMolecularSize() throws {
        let molar: [(String, Double)] = [
            ("Methane (ICRU-197)", 16.043), ("Carbon Dioxide (ICRU-134)", 44.010), ("Water vapor (ICRU-277)", 18.015),
            ("Propane (ICRU-238)", 44.097), ("Ammonia (ICRU-310)", 17.031), ("Acetylene (ICRU-101)", 26.038),
            ("Ethylene (ICRU-155)", 28.054), ("Ethane (ICRU-424)", 30.070), ("Butane, n-Butane (ICRU-340)", 58.124),
            ("Iso-Butane (ICRU-493)", 58.124), ("Butene (ICRU-342)", 56.108), ("Cyclopropane (ICRU-410)", 42.081),
            ("1-3 Butadiene (ICRU-334)", 54.092), ("Freon-116 (ICRU-441)", 138.01), ("Freon-C-318 (ICRU-455)", 200.03),
            ("Sulfur Hexafluoride (ICRU-614)", 146.05), ("Air, Dry (ICRU-104)", 28.96),
            ("Tissue-Eq. Gas Methane Based (ICRU-263)", 0.644 * 16.043 + 0.324 * 44.010 + 0.032 * 28.013),
            ("Tissue-Eq. Gas Propane Based(ICRU-264)", 0.55 * 44.097 + 0.396 * 44.010 + 0.054 * 28.013),
            ("P-10 Gas", (0.90 * 39.948 + 0.02 * 16.043) / 0.92),      // as listed: atom fractions
        ]
        for (name, m) in molar {
            let c = try #require(SRIMData.shared.compounds.first { $0.gas && $0.name == name }, "\(name)")
            let t = StoppingTarget.compound(c)
            #expect(abs(GasTarget.defaultAtomsPerMolecule(t) * t.meanMass / m - 1) < 2e-3, "\(name)")
        }
        // ρ = pM/(RT): methane at 10 mbar and 293.15 K.
        let ch4 = StoppingTarget.compound(try #require(SRIMData.shared.compounds.first { $0.name == "Methane (ICRU-197)" }))
        let rho = GasTarget.density(of: ch4, pressure: 10, temperature: 293.15, atomsPerMolecule: GasTarget.defaultAtomsPerMolecule(ch4))
        #expect(abs(rho / (1000 * 16.043 / (8.314462618 * 293.15) * 1e-6) - 1) < 1e-3)
    }

    @Test func formulaGasesAndMixtures() throws {
        func size(_ f: String) throws -> Double { GasTarget.defaultAtomsPerMolecule(.formula(try ChemicalFormula(f), density: 1e-3, gas: true)) }
        #expect(try size("C2H4") == 6)
        #expect(try size("C0.2H0.8") == 5)
        #expect(try size("He0.5Ar0.5") == 1)
    }

    @Test func gasStateIsKeptWithTheTarget() throws {
        let n2 = StoppingTarget.element(7)
        #expect(n2.with(gasTemperature: 293.15, atomsPerMolecule: 2) == n2)          // defaults leave the target unchanged
        var cold = n2
        cold.density = GasTarget.density(of: n2, pressure: 1, temperature: 77, atomsPerMolecule: 2)
        let saved = try JSONDecoder().decode(StoppingTarget.self, from: JSONEncoder().encode(cold.with(gasTemperature: 77, atomsPerMolecule: 2)))
        let t = try #require(saved.gasTemperature)
        let size = saved.atomsPerMolecule ?? GasTarget.defaultAtomsPerMolecule(saved)
        #expect(abs(saved.atomDensity / size * 1e6 * 1.380_649e-23 * t / 100 - 1) < 1e-12)      // 1 mbar again
        // A target saved before these fields existed.
        let old = #"{"name":"N","components":[{"z":7,"stoichiometry":1,"mass":14.007}],"density":0.00125,"isGas":true,"compoundCorrection":1}"#
        #expect(try JSONDecoder().decode(StoppingTarget.self, from: Data(old.utf8)).gasTemperature == nil)
    }

    /// SRIM lists no gas density for these three; their solid densities are 3.199, 4.9373 and 10 g/cm³.
    @Test func heavyHalogensAreSolidTargets() {
        for (z, rho) in [(35, 3.199), (53, 4.9373), (85, 10.0)] {
            let t = StoppingTarget.element(z)
            #expect(!t.isGas && abs(t.density - rho) < 1e-9)
            #expect(ThicknessUnit.microgramCm2.toAngstrom(1, target: t).isFinite)
        }
        #expect(StoppingTarget.element(17).isGas)
    }

    /// A stopping layer: the ions lose all but the last percent of their energy whatever the thickness, and the mean
    /// energy is ∫E dE/S / ∫dE/S. LunaSRIM with fine steps: 400 keV p in C lose 396 keV, mean 219 keV.
    @Test func thickLayerLosesTheWholeEnergy() throws {
        let p = StoppingIon(nuclide: try nuclide("p"))
        for (z, energy, thicknesses) in [(6, 400.0, [1e7, 5e7, 1e9]), (73, 400.0, [2.5e6, 2.5e7]), (73, 100.0, [2.5e6])] {
            let calc = StoppingCalculator(ion: p, target: .element(z))
            for t in thicknesses {
                let r = try calc.energyLoss(energy: energy, thickness: t)
                #expect(r.stopped)
                #expect(r.energyLoss > 0.985 * energy && r.energyOut >= 0.01 * energy)
                #expect(abs(r.electronicLoss + r.nuclearLoss - r.energyLoss) < 1e-6 * energy)
                // Midpoint integrals from the energy the transport ends at.
                var path = 0.0, weighted = 0.0
                let n = 4000, dE = r.energyLoss / Double(n)
                for i in 0..<n {
                    let e = r.energyOut + (Double(i) + 0.5) * dE
                    let w = dE / (try calc.stopping(at: e).total)
                    path += w; weighted += w * e
                }
                #expect(abs(r.meanEnergy / (weighted / path) - 1) < 1e-3)
            }
        }
        let c = try StoppingCalculator(ion: p, target: .element(6)).energyLoss(energy: 400, thickness: 5e7)
        #expect(abs(c.energyLoss - 396) < 1 && abs(c.meanEnergy - 219) < 1.5)
    }

    // MARK: Mott scattering

    @Test func identicalNucleiScatterAfterMott() throws {
        func ratio(_ name: String, _ theta: Double) throws -> Double {
            let r = RutherfordScattering(projectile: try nuclide(name), target: try nuclide(name), beamEnergy: 1000)
            let a = pow(Double(r.z1), 2) * 1439.964 / (4 * r.kinematics.centerOfMassEnergy)
            return r.crossSectionCM(thetaCM: theta) / (a * a * 1e-2 / pow(sin(theta / 2), 4))
        }
        // At 90° c.m.: [4 + 4 + (−1)^{2I} 8/(2I+1)] / 4.
        #expect(abs(try ratio("12C", .pi / 2) - 4) < 1e-4)
        #expect(abs(try ratio("4He", .pi / 2) - 4) < 1e-4)
        #expect(abs(try ratio("p", .pi / 2) - 1) < 1e-4)
        #expect(abs(try ratio("d", .pi / 2) - 8.0 / 3) < 1e-4)
        // α + α at 60° c.m., E_cm = 500 keV: η = 4α √(μc²/2E), μc² = 3727.4/2 MeV; sin² = 1/4, cos² = 3/4.
        let eta = 4 / 137.036 * (1_863_700.0 / 1000).squareRoot()
        let expected = (16 + 16.0 / 9 + 2 * cos(eta * log(1.0 / 3)) * 16 / 3) / 16
        #expect(abs(try ratio("4He", .pi / 3) / expected - 1) < 2e-3)
        // The two nuclei cannot be told apart: symmetric about 90°.
        let c = RutherfordScattering(projectile: try nuclide("12C"), target: try nuclide("12C"), beamEnergy: 5000)
        #expect(c.isIdentical && abs(c.crossSectionCM(thetaCM: 1) / c.crossSectionCM(thetaCM: .pi - 1) - 1) < 1e-9)
        #expect(!RutherfordScattering(projectile: try nuclide("12C"), target: try nuclide("13C"), beamEnergy: 5000).isIdentical)
    }

    // MARK: S(E) tables

    private func rows(_ text: String) throws -> [[Double]] { try SFactorModel.parseTable(text).map { [$0.energy, $0.s] } }

    @Test func tableHeaderAfterComment() throws {
        #expect(try rows("# data from X\nE S\n100 1.5\n200 2.0") == [[100, 1.5], [200, 2]])
        #expect(try rows("# EXFOR X\nE_cm_keV,dE_cm_keV,S_keVb,dS_keVb\n100,2,1.5,0.1\n200,,2.5,\n") == [[100, 1.5], [200, 2.5]])
        #expect(try rows("exfor,author,E_cm_keV,dE_cm_keV,S_keVb\nA1,\"Doe, J.\",100,,1.5\nA1,\"Doe, J.\",200,,2.5") == [[100, 1.5], [200, 2.5]])
        #expect(try rows("E (keV) dE (keV) S (keV b) dS\n100 1 1.5 0.1\n200 1 2.5 0.1") == [[100, 1.5], [200, 2.5]])
        for header in ["E_cm_keV,dE_cm_keV,sigma_b,dsigma_b", "E_lab_keV,dE_lab_keV,S_keVb,dS_keVb", "E (lab),S", "T9,nonresonant,resonant,total"] {
            #expect(throws: SFactorModel.ParseError.self, "\(header)") { try SFactorModel.parseTable("# x\n\(header)\n1,2,3,4\n2,3,4,5") }
        }
        #expect(throws: SFactorModel.ParseError.badLine(3)) { try SFactorModel.parseTable("# x\nE S\nfoo bar\n1 2") }
    }

    @Test func tableDecimalCommas() throws {
        #expect(try rows("100;1,5\n200;2,5") == [[100, 1.5], [200, 2.5]])
        #expect(try rows("E;S\n100,5;1,2e-3\n200,5;1,6") == [[100.5, 1.2e-3], [200.5, 1.6]])
        #expect(try rows("100,5\t1,4\n200,5\t1,6") == [[100.5, 1.4], [200.5, 1.6]])
        #expect(try rows("E;dE;S\n100,5;0,5;1,4\n200,5;;1,6") == [[100.5, 1.4], [200.5, 1.6]])
        #expect(try rows("100,\t1.5\n200, 2.5") == [[100, 1.5], [200, 2.5]])
        #expect(throws: SFactorModel.ParseError.badLine(1)) { try SFactorModel.parseTable("100,5 1,2\n200,5 1,3") }
    }

    @Test func upperLimitsAreNoSFactor() throws {
        let text = try fixture("exfor_n14pg_formicola")
        let limits = text.replacingOccurrences(of: "  data(B*EV)", with: "  data_max(B*EV)")
        #expect(try ExforTable.parse(text).isUsableAsSFactor)
        let t = try ExforTable.parse(limits)
        #expect(t.qualifier == .upperLimit && t.points.count > 2 && !t.isUsableAsSFactor)
    }

    private func fixture(_ name: String) throws -> String {
        try String(contentsOf: try #require(Bundle.module.url(forResource: name, withExtension: "txt")), encoding: .utf8)
    }

    // MARK: Spectra

    @Test func quadraticCalibrationWinsOverLinearFit() throws {
        let fit = "$ENER_FIT:\n0.5 0.25\n", mca = "$MCA_CAL:\n3\n0.5 0.25 1E-07 keV\n", data = "$DATA:\n0 1\n4\n5\n"
        for text in [fit + mca + data, mca + fit + data] {
            let s = try MeasuredSpectrum.read(Data(text.utf8), name: "a.spe")
            #expect(abs(try #require(s.fileCalibration).energy(channel: 8000) - 2006.9) < 1e-6)      // 0.5 + 2000 + 6.4
        }
    }

    @Test func spectrumDecimalCommas() throws {
        for separator in [";", "\t"] {
            let text = (0..<5).map { "\(100 + $0 / 2),\($0 % 2 * 5)\(separator)\(23 + $0)" }.joined(separator: "\n")
            let s = try MeasuredSpectrum.read(Data(text.utf8), name: "a.csv")
            #expect(s.counts == [23, 24, 25, 26, 27])
            #expect(s.fileCalibration?.coefficients == [100, 0.5])
        }
    }
}

/// Findings of the independent review of 22 December 2026.
@Suite("Review regressions")
struct ReviewRegressionTests {
    /// S(E) table with a 1 keV wide resonance: the yield must not depend on where a uniform grid happens to fall.
    @Test(arguments: [400.0, 401, 402, 403, 405])
    func narrowStructureInATable(_ beam: Double) throws {
        let c = ChargedChannel.entrance(try Reaction(notation: "14N(p,g)15O"))
        func s(_ e: Double) -> Double { 1.6 + 4e3 * 0.25 / ((e - 259.4) * (e - 259.4) + 0.25) }
        var model = SFactorModel(s0: 0)
        model.kind = .table
        model.table = stride(from: 5.0, through: 400, by: 0.1).map { .init(energy: $0, s: s($0)) }
        let y = c.targetYield(sFactor: model, entranceEnergy: beam, exitEnergy: 0, steps: 120) { _ in 1e-14 }
        // Midpoint sum over 0.01 keV steps of the function itself.
        var sum = 0.0, moment = 0.0
        let h = 0.01
        for i in 0..<Int((beam / h).rounded()) {
            let e = c.cmEnergy(lab: (Double(i) + 0.5) * h), v = c.crossSection(sFactor: s(e), energy: e)
            sum += v; moment += v * e
        }
        #expect(abs(y / (sum * h * 1e3 * 1e-24 / 1e-14) - 1) < 0.003)
        let mean = try #require(c.effectiveEnergy(sFactor: model, entranceEnergy: beam, exitEnergy: 0, steps: 120) { _ in 1e-14 })
        #expect(abs(mean - moment / sum) < 0.1)
    }

    /// (beam,n) opens on the nucleus of an entry about another channel; thresholds from AME2020.
    @Test(arguments: [("p-9be", 2057.5), ("a-19f", 2363.9), ("p-27al-pg", 5804.2)])
    func neutronsOfOtherEntries(_ id: String, _ threshold: Double) throws {
        let b = try #require(BeamBackgroundLibrary.shared.backgrounds.first { $0.id == id })
        #expect(!b.producesNeutrons(beamEnergy: threshold - 1) && b.producesNeutrons(beamEnergy: threshold + 1))
    }

    @Test func enrichedTargetIsNotPure() throws {
        let t = try #require(TargetLibrary.shared.targets.first { $0.id == "17o-ta2o5" }?.stoppingMaterial()?.material)
        #expect(abs(t.activeFraction(z: 8, a: 17, abundance: 1) - 3.3 / 7) < 1e-9)
    }

    /// PTB PIAF: 5 and 10 MeV α beams come from different machines, 7 MeV from none.
    @Test func facilityNeedsOneMachineForAllEnergies() throws {
        func status(_ energies: [Double]) throws -> ProjectCheck.Status? {
            var p = ProjectPlan(reaction: try Reaction(notation: "13C(a,n)16O"), beamEnergy: energies[0])
            p.facilityID = "ptb-piaf"
            p.run.points = energies.map { PlannedPoint(energy: $0) }
            return p.evaluate().checks.first { $0.id == "facility" }?.status
        }
        #expect(try status([5000, 7000, 10000]) == .warn)
        #expect(try status([5000, 10000]) == .warn)
        #expect(try status([5000, 5500]) == .pass)
    }
}
