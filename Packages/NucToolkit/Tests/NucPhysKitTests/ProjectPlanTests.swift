import Foundation
import Testing
@testable import NucPhysKit

@Suite("Project plan")
struct ProjectPlanTests {
    /// ¹²C(p,γ)¹³N on 20 µg/cm² natural carbon with S = 1.4 keV b, a fixed efficiency and a known background.
    private func carbon(_ energies: [Double] = [350, 400]) throws -> ProjectPlan {
        var p = ProjectPlan(reaction: try Reaction(notation: "12C(p,g)13N"), beamEnergy: 400)
        p.thickness = ThicknessUnit.microgramCm2.toAngstrom(20, target: try #require(p.target))
        p.abundance = 98.94
        p.sFactor = SFactorModel(s0: 1.4); p.sFactorIsPlaceholder = false
        p.run = RunPlan(points: energies.map { PlannedPoint(energy: $0) },
                        detection: DetectionPlan(usesCurve: false, efficiencyPercent: 1, backgroundPerHour: 10, goalPercent: 5),
                        powerLimit: 100)
        return p
    }
    private func check(_ e: ProjectEvaluation, _ id: String) -> ProjectCheck? { e.checks.first { $0.id == id } }

    @Test func overviewMatchesTheReactionTools() throws {
        let p = try carbon()
        let o = p.evaluate().overview
        // AME2020: Q(¹²C(p,γ)¹³N) = 1943.5 keV.
        #expect(abs(o.qValue - 1943.5) < 0.5 && o.threshold == 0)
        #expect(o.compound?.plainLabel == "13N")
        let ex = try #require(o.compoundExcitation)
        #expect(abs(ex.upperBound - (o.cmEnergies.upperBound + o.qValue)) < 0.1)
        #expect(abs(o.cmEnergies.upperBound - 369) < 0.5)             // 400 × 12/13.007
        let w = try #require(o.gamowWindow)
        #expect(w == ChargedChannel.entrance(p.reaction).gamowWindow(t9: 0.1))
        #expect(abs((o.naturalAbundance ?? 0) - 98.94) < 1e-9)
    }

    @Test func ratesAgreeWithTheThinTargetFormula() throws {
        var p = try carbon([400])
        let s = try #require(p.evaluate().points.first)
        let channel = ChargedChannel.entrance(p.reaction)
        let target = try #require(p.target)
        // Independent route: σ at the effective energy times the nuclei per cm².
        let e = try #require(s.effectiveEnergy)
        let n = try #require(target.activeArealDensity(z: 6, a: 12, abundance: 0.9894, thickness: p.thickness, angle: 0))
        let thin = channel.crossSection(sFactor: 1.4, energy: e) * 1e-24 * n
        #expect(abs((s.yieldPerIon ?? 0) / thin - 1) < 0.01)
        let pps = 100e-6 / 1.602176634e-19
        #expect(abs(s.signalPerHour / (thin * pps * 0.01 * 3600) - 1) < 0.01)
        #expect(abs(s.beamPower - 40) < 1e-9)                         // 100 µA × 400 kV

        // The same cross section entered by hand gives the same yield.
        p.run.points[0].source = .crossSection(barn: channel.crossSection(sFactor: 1.4, energy: e))
        let c = try #require(p.evaluate().points.first)
        #expect(abs((c.yieldPerIon ?? 0) / thin - 1) < 1e-9)
    }

    @Test func timeReachesTheGoalAndSumsToShifts() throws {
        var p = try carbon()
        var r = p.evaluate()
        for e in r.points {
            #expect(e.hours == e.hoursForGoal && abs(e.uncertainty - 0.05) < 1e-9)
            #expect(abs(((e.counts + 2 * e.backgroundCounts).squareRoot() / e.counts) - 0.05) < 1e-9)
        }
        p.run.points[0].hours = 10; p.run.points[1].hours = 3; p.run.overheadHours = 4
        r = p.evaluate()
        #expect(abs(r.totalHours - 17) < 1e-12 && r.shifts == 3)
        #expect(abs(r.points[0].charge - 100e-6 * 36000) < 1e-12)
        #expect(ProjectEvaluation.shifts(hours: 16) == 2 && ProjectEvaluation.shifts(hours: 0) == 0)
    }

    @Test func soundPlanPassesAndMistakesWarn() throws {
        var p = try carbon()
        #expect(p.evaluate().warnings.isEmpty, "\(p.evaluate().warnings)")

        p.sFactorIsPlaceholder = true
        #expect(check(p.evaluate(), "sfactor")?.status == .warn)
        p.sFactorIsPlaceholder = false

        p.run.powerLimit = 20
        #expect(check(p.evaluate(), "power")?.status == .warn)
        p.run.powerLimit = nil
        #expect(check(p.evaluate(), "power")?.status == .warn)

        p.target = .element(73)
        let tantalum = p.evaluate()
        #expect(check(tantalum, "target")?.reason == "Tantalum contains no C.")
        #expect(tantalum.points.allSatisfy { $0.counts == 0 && !$0.hours.isFinite } && tantalum.pointsWithoutTime == 2)

        // Enriched ¹³C holds the element but not the isotope.
        p.target = .formula(try ChemicalFormula("[13C]"), density: 2)
        #expect(check(p.evaluate(), "target")?.reason.contains("no ¹²C") == true)
    }

    @Test func thicknessIsComparedWithTheStep() throws {
        var p = try carbon([400, 350])                                // order does not matter
        #expect(check(p.evaluate(), "step")?.status == .pass)
        p.run.points = PlannedPoint.scan(from: 390, to: 400, step: 2)
        #expect(p.run.points.map(\.energy) == [390, 392, 394, 396, 398, 400])
        let loss = try #require(p.evaluate().points.last?.energyLoss)
        #expect(loss > 2)
        #expect(check(p.evaluate(), "step")?.status == .warn)
        // The same energy twice is a repetition, not a zero step.
        p.run.points = [350, 400, 400].map { PlannedPoint(energy: $0) }
        #expect(check(p.evaluate(), "step")?.status == .pass)
        #expect(PlannedPoint.scan(from: 1, to: 1e9, step: 1e-6).count == 200)
        #expect(PlannedPoint.scan(from: 1, to: 5, step: 0).isEmpty)
    }

    @Test func layersThatStopTheBeam() throws {
        var p = try carbon([400])
        p.layersBefore = [StackLayer(target: .element(13), thickness: 1e6)]     // 100 µm Al
        let r = p.evaluate()
        #expect(check(r, "reaches")?.status == .warn)
        #expect(r.points[0].energyIn == nil && r.points[0].note == "The beam stops before the target.")
        p.layersBefore = []
        p.thickness = 1e7                                                        // 1 mm C
        #expect(check(p.evaluate(), "thin")?.status == .warn)
    }

    @Test func nothingIsProducedBelowThreshold() throws {
        // ⁷Li(p,n)⁷Be: threshold 1880.4 keV.
        var p = ProjectPlan(reaction: try Reaction(notation: "7Li(p,n)7Be"), beamEnergy: 1800)
        p.abundance = 92.4
        p.run = RunPlan(points: [PlannedPoint(energy: 1800), PlannedPoint(energy: 2000)],
                        detection: DetectionPlan(usesCurve: false, efficiencyPercent: 1))
        let r = p.evaluate()
        #expect(abs(r.overview.threshold - 1880.4) < 0.5)
        #expect(check(r, "threshold")?.status == .warn)
        #expect(r.points[0].yieldPerIon == 0 && (r.points[1].yieldPerIon ?? 0) > 0)
        // A thick target counts only the energies above threshold.
        p.run.points = [PlannedPoint(energy: 1890, thickness: 1e6)]
        let thick = p.evaluate()
        #expect((thick.points[0].energyOut ?? 0) < r.overview.threshold)
        #expect((thick.points[0].effectiveEnergy ?? 0) > ChargedChannel.entrance(p.reaction).cmEnergy(lab: r.overview.threshold))
    }

    @Test func resonanceOutsideTheTargetHasNoYield() throws {
        var p = ProjectPlan(reaction: try Reaction(notation: "14N(p,g)15O"), beamEnergy: 280)
        p.target = .formula(try ChemicalFormula("TiN"), density: 5.4)
        p.abundance = 99.62
        p.run.detection = DetectionPlan(usesCurve: false, efficiencyPercent: 1, backgroundPerHour: 1)
        p.run.points = [PlannedPoint(energy: 285, source: .resonance(labEnergy: 278, strength: 0.0128)),
                        PlannedPoint(energy: 270, source: .resonance(labEnergy: 278, strength: 0.0128))]
        let r = p.evaluate()
        #expect((r.points[0].yieldPerIon ?? 0) > 0 && r.points[1].yieldPerIon == nil)
        // A resonance inside the target is missing from an S-factor rate, and the check says so.
        p.resonances = [NarrowResonance(energy: ChargedChannel.entrance(p.reaction).cmEnergy(lab: 278), strength: 0.0128)]
        p.run.points = [PlannedPoint(energy: 285)]
        #expect(check(p.evaluate(), "resonance")?.status == .warn)
    }

    @Test func badInputsDoNotTrap() throws {
        var p = try carbon([0, -5, .nan, .infinity])
        p.run.points.append(PlannedPoint(energy: 400, thickness: 0))
        p.run.points.append(PlannedPoint(energy: 400, target: StoppingTarget(name: "empty", components: [], density: 1)))
        p.angle = 90; p.temperatureT9 = 0
        let r = p.evaluate()
        #expect(r.points.count == 6 && r.points.allSatisfy { $0.yieldPerIon == nil })
        let neutron = ProjectPlan(reaction: try Reaction(notation: "10B(n,a)7Li"), beamEnergy: 100).evaluate()
        #expect(neutron.overview.gamowWindow == nil && neutron.overview.qValue > 0)
    }

    @Test func facilityIsComparedWithTheBeam() throws {
        var p = try carbon()                                          // 350–400 keV protons
        p.facilityID = "luna-400"
        let fits = check(p.evaluate(), "facility")
        #expect(fits?.status == .pass, "\(fits?.reason ?? "missing")")
        p.run.points.append(PlannedPoint(energy: 900))
        #expect(check(p.evaluate(), "facility")?.status == .warn)
        let draft = ProposalDraft(text: { var t = ProposalText(); t.facility = "luna-400"; return t }(), plan: p, evaluation: p.evaluate())
        #expect(draft.markdown.contains("Facility: LUNA 400 kV, INFN"))
        p.facilityID = "My own accelerator"
        #expect(check(p.evaluate(), "facility") == nil)
    }

    @Test func draftPrintsTodoForEmptySections() throws {
        var p = try carbon()
        var text = ProposalText()
        let empty = ProposalDraft(text: text, plan: p, evaluation: p.evaluate()).markdown
        for part in ["facility", "beam request", "team", "scientific motivation", "objectives", "experimental method", "risks", "references"] {
            #expect(empty.contains("**TODO: \(part)"), "\(part)")
        }
        #expect(!empty.contains("placeholder"))

        text.title = "Carbon | test"; text.objectives = "First\n\nSecond"; text.motivation = "Why."
        p.sFactorIsPlaceholder = true
        p.run.points[0].comment = "with | pipe"
        let r = p.evaluate()
        let md = ProposalDraft(text: text, plan: p, evaluation: r).markdown
        #expect(md.hasPrefix("# Carbon | test\n"))
        #expect(md.contains("- First\n- Second") && md.contains("## Scientific motivation\n\nWhy."))
        #expect(md.contains("**TODO: S factor: the rates below use the placeholder S = 1.4 keV b"))
        // Inputs are stated next to the numbers they give.
        for s in ["98.94 %", "20 µg/cm²", "100 µA", "10 counts/h", "1 %", "SRIM-2013", "AME2020", "Total beam time: "] {
            #expect(md.contains(s), "\(s)")
        }
        let table = md.split(separator: "\n").filter { $0.hasPrefix("| 350 ") || $0.hasPrefix("| 400 ") }
        #expect(table.count == 2 && table.allSatisfy { $0.count { $0 == "|" } == 14 })
    }

    @Test func numbersPrintWithoutFalseDigits() {
        #expect(PlanFormat.significant(1943.49) == "1943")
        #expect(PlanFormat.measured(7296.77, 0.49) == "7296.77 ± 0.49")
        #expect(PlanFormat.significant(0.05) == "0.05")
        #expect(PlanFormat.significant(-12.5) == "\u{2212}12.5")
        #expect(PlanFormat.significant(1.234e-7) == "1.234×10⁻⁷")
        #expect(PlanFormat.significant(9.99996e7) == "1×10⁸")
        #expect(PlanFormat.significant(.infinity) == "—")
        #expect(PlanFormat.list([1, 2, 3, 4, 5, 6]) == "1, 2, 3, 4 and 2 more")
    }

    @Test func runPlanSurvivesJSON() throws {
        var run = RunPlan(points: [PlannedPoint(energy: 300, target: .element(6), current: 5, hours: 2, source: .crossSection(barn: 1e-9), comment: "x"),
                                   PlannedPoint(energy: 310, source: .resonance(labEnergy: 278, strength: 0.0128))])
        run.powerLimit = 50
        #expect(try JSONDecoder().decode(RunPlan.self, from: JSONEncoder().encode(run)) == run)
    }
}
