import Foundation
import NucPhysKit
import Testing
@testable import ToolkitUI

/// Logic behind the shared interface components.
@MainActor struct InterfaceLogicTests {
    private let us = Locale(identifier: "en_US"), it = Locale(identifier: "it_IT")

    private func workbench(_ reaction: String, beam: Double) -> Workbench {
        let w = Workbench(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        w.switchReaction(to: reaction)
        w.beamEnergy = beam
        return w
    }

    @Test func numbersInEveryNotation() {
        #expect(NumberEntry.parse("1.5", locale: us) == 1.5)
        #expect(NumberEntry.parse("1,5", locale: it) == 1.5)
        #expect(NumberEntry.parse("1.5", locale: it) == 1.5)
        #expect(NumberEntry.parse("1,234,567", locale: us) == 1_234_567)
        #expect(NumberEntry.parse("−2e-3", locale: us) == -2e-3)
        #expect(NumberEntry.parse("1.5×10⁻³", locale: us).map { abs($0 - 1.5e-3) < 1e-15 } == true)
        for bad in ["", "-", "1e", "nan", "inf", "0x10", "1..2"] { #expect(NumberEntry.parse(bad, locale: us) == nil, "\(bad)") }
    }

    @Test func outOfRangeIsReportedNotClamped() {
        #expect(NumberEntry.evaluate("95", in: 0...89) == .outOfRange)
        #expect(NumberEntry.evaluate("45", in: 0...89) == .value(45))
        #expect(NumberEntry.evaluate("4x", in: 0...89) == .unreadable)
    }

    @Test func beamStepsLandOnTheGrid() {
        #expect(Workbench.steppedEnergy(149, step: 100, up: false) == 100)
        #expect(Workbench.steppedEnergy(149, step: 100, up: true) == 200)
        #expect(Workbench.steppedEnergy(200, step: 100, up: true) == 300)
        #expect(Workbench.steppedEnergy(200, step: 100, up: false) == 100)
        #expect(Workbench.steppedEnergy(5, step: 10, up: false) == 0)
    }

    @Test func thicknessKeepsItsValueInTheChosenUnit() throws {
        let c = try StoppingTarget.formula(ChemicalFormula("C"), density: 2.0), ta = try StoppingTarget.formula(ChemicalFormula("Ta2O5"), density: 8.2)
        for unit in ThicknessUnit.allCases {
            let a = unit.converted(1000, from: c, to: ta)
            #expect(abs(unit.fromAngstrom(a, target: ta) / unit.fromAngstrom(1000, target: c) - 1) < 1e-9)
        }
    }

    @Test func calibrationKeepsTheVisibleChannels() {
        let s = SpectrumSession()
        s.zoom = 100...200; s.selection = 150
        s.calibrate(EnergyCalibration(coefficients: [10, 2]))
        #expect(s.zoom == 210...410)
        #expect(s.selection == 310)
        s.calibrate(nil)
        #expect(s.zoom == 100...200)
        #expect(s.selection == 150)
    }

    @Test func isomersInUsualNotation() {
        func has(_ q: String) -> Bool {
            NuclidePickerSheet.matches(q).contains { (s: NuclearState) -> Bool in s.z == 13 && s.a == 26 && s.state > 0 }
        }
        #expect(has("26mAl")); #expect(has("al26m")); #expect(has("26al"))
        #expect(!NuclidePickerSheet.matches("mo").contains { $0.z == 8 })
    }

    @Test func kinematicTableReachesTheEdgeOfANarrowCone() throws {
        let r = try Reaction(notation: "1H(15N,a)12C")
        let elastic = try Reaction(notation: "1H(84Kr,g)85Rb")
        for (reaction, beam) in [(r, 6400.0), (elastic, 3e5)] {
            let k = TwoBodyKinematics(reaction: reaction, beamEnergy: beam)
            let rows = KinematicsView.csv(reaction, k, excitation: 0).split(separator: "\n").filter { $0.first?.isNumber == true }
            #expect(rows.count > 20, "\(reaction.label): \(rows.count)")
        }
        let k = TwoBodyKinematics(reaction: r, beamEnergy: 6400)
        #expect(KinematicsView.csv(r, k, excitation: 0, meanInTarget: true).contains("E (mean in target) = 6400"))
    }

    @Test func residualThatFollowsStaysAutomatic() {
        #expect(ReactionSetupSheet.fields(of: "14N(p,g)15O").map { [$0.target, $0.projectile, $0.ejectile, $0.residual] } == ["14N", "p", "g", ""])
        #expect(ReactionSetupSheet.fields(of: "14N(p,g)13N")?.residual == "13N")
        #expect(ReactionSetupSheet.fields(of: "14N") == nil)
    }

    @Test func homeSearch() {
        #expect(ToolSearch("14N(p,g)").reaction?.residual == MassTable.ame2020.nuclide(named: "15O"))
        #expect(ToolSearch("13N").nuclide?.plainLabel == "13N")
        #expect(ToolSearch("stopping").tools.first == .stopping)
        #expect(ToolSearch("IBANDL").tools.contains(.angular))
        #expect(ToolSearch("half-life").tools == [.decay])
        #expect(ToolSearch("zzzz").isEmpty)
        #expect(ToolSearch("  ").isEmpty)
    }

    @Test func factsAgreeWithTheTools() throws {
        let w = workbench("14N(p,g)15O", beam: 278)
        let facts = ReactionFact.facts(w)
        func fact(_ t: Tool) -> ReactionFact? { facts.first { $0.tool == t } }
        // AME2020: S_p(15O) = 7296.8 keV; no threshold.
        #expect(fact(.qValue)?.value.hasPrefix("+7") == true)
        #expect(fact(.qValue)?.note == "No threshold")
        #expect(fact(.kinematics)?.note == "Channel open")
        #expect(fact(.gammaDoppler) != nil && fact(.spectrum) == nil)
        #expect(fact(.gamowWindow)?.note.contains("beam") == true)
        #expect(Set(facts.map(\.id)).count == facts.count)
        // A neutron channel below its threshold.
        let n = ReactionFact.facts(workbench("7Li(p,n)7Be", beam: 1000))
        #expect(n.first { $0.tool == .kinematics }?.note == "Channel closed")
        #expect(n.first { $0.tool == .qValue }?.note.hasPrefix("Threshold") == true)
    }

    @Test func everyToolIsInOneCategoryAndHasSetupInformation() {
        let listed = ToolCatalog.sections.flatMap(\.tools)
        #expect(listed.count == Set(listed).count && Set(listed) == Set(Tool.allCases))
        #expect(ToolCatalog.sections.dropLast().allSatisfy { $0.symbol != "books.vertical.fill" })
    }
}
