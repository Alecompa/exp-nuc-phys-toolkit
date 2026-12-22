import Foundation
import Testing
@testable import NucPhysKit

@Suite("Exit channels and overlaps")
struct WorkflowTests {
    private func n(_ s: String) throws -> Nuclide { try #require(MassTable.ame2020.nuclide(named: s)) }

    @Test func exitChannels() throws {
        // Protons on ¹⁹F: (p,α) and (p,γ) are exothermic, (p,n) opens at 4.2356 MeV (AME2020).
        let f = ExitChannel.all(target: try n("19F"), projectile: try n("1H"))
        #expect(f.first { $0.reaction.ejectile.isPhoton }?.threshold == 0)
        #expect(f.first { $0.reaction.ejectile.a == 4 }?.isOpen(at: 100) == true)
        let pn = try #require(f.first { $0.emitsNeutron })
        #expect(abs(pn.threshold - 4235.6) < 0.5 && !pn.isOpen(at: 4235) && pn.isOpen(at: 4236.5))
        // No elastic channel, in either notation.
        #expect(!f.contains { $0.reaction.ejectile.nuclide == $0.reaction.projectile || $0.reaction.residual == $0.reaction.projectile })
        // d + t: n + α once.
        let dt = ExitChannel.all(target: try n("3H"), projectile: try n("2H"))
        #expect(dt.count { Set([$0.reaction.ejectile.label, $0.reaction.residual.label]) == ["n", "⁴He"] } == 1)
        for c in f + dt { #expect(abs(c.qValue - c.reaction.qValue) < 1e-9 && (c.qValue >= 0) == (c.threshold == 0)) }
    }

    @Test func nucleiOfASetup() throws {
        let boron = StoppingTarget.formula(try ChemicalFormula("BN"), density: 2.1)
        let all = ExitChannel.nuclei(target: try n("13C"), materials: [boron, .formula(try ChemicalFormula("Ta2[17O]5"), density: 8)])
        let inside = all.filter(\.inSetup).map(\.nuclide.plainLabel)
        #expect(inside.first == "13C" && Set(["10B", "11B", "14N", "15N", "17O", "181Ta"]).isSubset(of: Set(inside)))
        #expect(!inside.contains("16O"))                               // the oxygen is given as ¹⁷O
        #expect(all.contains { $0.nuclide.plainLabel == "19F" && !$0.inSetup })
        #expect(Set(all.map(\.nuclide)).count == all.count)
    }

    /// The primary of ¹²C(p,γ) at 400 keV reaches down by the 8.5 keV (c.m.) lost in the target, onto the 2312.6 keV
    /// line of ¹³C(p,γ), 2.7 keV below it: seen only when the target thickness counts.
    @Test func primaryIsBroadenedByTheTarget() throws {
        let r = try Reaction(notation: "12C(p,g)13N")
        var g = GammaGeometry(); g.angle = 55
        let own = InBeamGamma.lines(r, beamEnergy: 400, excitation: 0, scheme: nil, geometry: g)
        let line = own[0].meanEnergy - 2.8
        let b = BeamBackground(id: "x", reaction: "13C(p,g)14N", projectile: "p", contaminant: "13C", source: "",
                               gammas: [.init(energyKeV: line, note: "second transition")], neutronsAboveKeV: nil, resonancesLabKeV: [],
                               mitigation: "", reference: "", doi: "")
        var l = BeamBackgroundLibrary(); l.backgrounds = [b]
        var q = BackgroundQuery(reaction: r, energy: 400, exitEnergy: 400, geometry: g, gammas: own)
        q.resolution = ResolutionModel.presets[0].model
        try #require(q.resolution.fwhm(at: own[0].meanEnergy) < 2.8)
        func hit(_ q: BackgroundQuery) -> Bool { l.assess(q)[0].conflicts.contains { abs($0.background - line) < 0.01 } }
        #expect(!hit(q))
        q.exitEnergy = 390.8
        #expect(hit(q))
        // Not a line above the primary.
        l.backgrounds = []
        #expect(BeamBackgroundLibrary.roomConflicts(q).isEmpty)
    }

    @Test func roomLines() throws {
        // A γ ray at the ⁴⁰K energy.
        let k = InBeamLine(label: "x", restEnergy: 1461, shiftedEnergy: 1461, halfWidth: 0, fractionInFlight: 0, intensity: 1)
        let q = BackgroundQuery(reaction: try Reaction(notation: "27Al(p,a)24Mg"), energy: 1000, gammas: [k])
        #expect(BeamBackgroundLibrary.roomConflicts(q).map(\.name) == ["⁴⁰K"])
    }

    /// Listed lines that the spectrum library lacks are added next to its own.
    @Test func spectrumGetsEveryListedLine() throws {
        let b = try #require(BeamBackgroundLibrary.shared.backgrounds.first { $0.id == "p-13c" })
        var s = SpectrumSetup()
        s.add(b, beamEnergy: 400)
        let known = try #require(b.spectrumSource).lines(beamEnergy: 400, geometry: s.geometry).map(\.restEnergy)
        let present = known + s.lines.map(\.energy)
        for g in b.openGammas(beamEnergy: 400) { #expect(present.contains { abs($0 - g.energyKeV) < 5 }, "\(g.energyKeV)") }
        s.remove(b)
        #expect(s.lines.isEmpty && s.backgrounds.isEmpty)
    }

    @Test func availableBeamTime() throws {
        var p = ProjectPlan(reaction: try Reaction(notation: "12C(p,g)13N"), beamEnergy: 400)
        p.run.points = [PlannedPoint(energy: 400, hours: 100)]
        p.run.overheadHours = 20
        func status() -> ProjectCheck.Status? { p.evaluate().checks.first { $0.id == "time" }?.status }
        #expect(status() == nil)
        p.run.availableHours = 168; #expect(status() == .pass)
        p.run.availableHours = 110; #expect(status() == .warn)
        // Plans saved before the field existed.
        let encoded = try JSONEncoder().encode(p.run)
        let object = try JSONSerialization.jsonObject(with: encoded)
        var json = try #require(object as? [String: Any])
        json["availableHours"] = nil
        let old = try JSONSerialization.data(withJSONObject: json)
        #expect(try JSONDecoder().decode(RunPlan.self, from: old).availableHours == nil)
    }

    @Test func latex() throws {
        #expect(ProposalDraft.latexText("¹²C(p,γ)¹³N at 5 % & E_R") == #"$^{12}$C(p,$\gamma$)$^{13}$N at 5 \% \& $\mathrm{E}_\mathrm{R}$"#)
        #expect(ProposalDraft.latexText("file_name") == #"file\_name"#)
        #expect(ProposalDraft.latexText("T₉ 10⁻³") == "T$_{9}$ 10$^{-3}$")
        var p = ProjectPlan(reaction: try Reaction(notation: "14N(p,g)15O"), beamEnergy: 300)
        p.run.points = [PlannedPoint(energy: 300), PlannedPoint(energy: 280, source: .resonance(labEnergy: 278, strength: 0.0128))]
        var t = ProposalText(); t.title = "Test of 100% {braces} \\ and ^"
        let tex = ProposalDraft(text: t, plan: p, evaluation: p.evaluate()).latex
        // Everything left is ASCII or Latin text that inputenc knows.
        #expect(tex.unicodeScalars.filter { $0.value > 0x17F }.isEmpty, "\(Set(tex.filter { $0.unicodeScalars.first!.value > 0x17F }))")
        #expect(tex.components(separatedBy: "\\begin{").count == tex.components(separatedBy: "\\end{").count)
        if let path = ProcessInfo.processInfo.environment["GAMOW_LATEX_OUT"] { try tex.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    @Test func laboratories() throws {
        let all = FacilityLibrary.shared.facilities
        func get(_ id: String) throws -> Facility { try #require(all.first { $0.id == id }, "\(id)") }
        for id in ["felsenkeller", "hzdr-ibc", "bochum-rubion", "dalton-cumbria", "ribf", "anu-hiaf", "frena", "iuac", "barc-tifr", "vecc", "lbnl-88inch"] { _ = try get(id) }
        let p = try n("1H"), a = try n("4He")
        // Without a lowest energy the answer is "check", never "fits".
        guard case .check(let why) = try get("lbnl-88inch").match(projectile: p, energy: 100) else { Issue.record("a cyclotron must not fit 100 keV protons"); return }
        #expect(why.contains("lowest energy"))
        #expect(try get("vecc").match(projectile: a, energy: 30_000) == .fits(machines: ["K130 cyclotron (alpha)"]))
        #expect(try !get("oslo-ocl").match(projectile: p, energy: 400).isPossible)
        // A neutron or photon source offers no protons.
        #expect(try !get("newsubaru").match(projectile: p, energy: 10_000).isPossible)
        // In storage: never offered as fitting.
        guard case .check = try get("caspar").match(projectile: p, energy: 400) else { Issue.record("CASPAR is dismantled"); return }
        #expect(try get("caspar").hasStatusWarning && get("frena").hasStatusWarning)
        for f in all { #expect(!f.sources.isEmpty && f.url.hasPrefix("http"), "\(f.id)") }
        for m in all.flatMap(\.machines) { if let lo = m.energyMinKeV, let hi = m.energyMaxKeV { #expect(lo <= hi, "\(m.name)") } }
    }
}

/// Cases measured against independent integrations and REACLIB in the soundness check of 2026-12-22.
@Suite("Rates and damaged files")
struct SoundnessTests {
    /// ⁷Li(p,n) with S = 4000 keV b: the rate integral starts at the c.m. threshold.
    @Test func rateStartsAtTheThreshold() throws {
        let r = try Reaction(notation: "7Li(p,n)7Be"), c = ChargedChannel.entrance(r)
        let m = SFactorModel(kind: .table, table: [.init(energy: 1650, s: 4000), .init(energy: 2500, s: 4000)])
        for (t9, expected) in [(0.5, 6.0e-8), (1, 8.50), (2, 8.8e4), (5, 1.93e7)] {
            let rate = c.rate(sFactor: m, t9: t9, threshold: -r.qValue)
            #expect(abs(rate / expected - 1) < 0.01, "T9 = \(t9): \(rate)")
        }
        // Exothermic: unchanged by the new argument.
        #expect(c.rate(sFactor: m, t9: 1) == c.rate(sFactor: m, t9: 1, threshold: 0))
    }

    /// A resonance 0.1 keV wide in a table: a uniform grid of 2000 points was 41 % low.
    @Test func rateResolvesTabulatedResonances() throws {
        let c = ChargedChannel.entrance(try Reaction(notation: "14N(p,g)15O"))
        for width in [1.0, 0.1] {
            let nodes = (0...400).map { i in 259.4 + width * 40 * pow(Double(i - 200) / 200, 3) }
            let m = SFactorModel(kind: .table, table: nodes.map { .init(energy: $0, s: 1 / (pow($0 - 259.4, 2) + width * width / 4)) })
            for t9 in [0.3, 1] {
                let a = c.rate(sFactor: m, t9: t9), fine = c.rate(sFactor: m, t9: t9, points: 400_000)
                #expect(abs(a / fine - 1) < 1e-4, "\(width) keV, T9 = \(t9): \(a) \(fine)")
            }
        }
    }

    @Test func negativeAndNonFiniteS() throws {
        #expect(throws: (any Error).self) { try SFactorModel.parseTable("100 1\n200 nan") }
        #expect(throws: (any Error).self) { try SFactorModel.parseTable("100 1\ninf 2") }
        let m = SFactorModel(kind: .table, table: [.init(energy: 100, s: -5), .init(energy: 200, s: 5)])
        #expect(m.s(at: 50) == 0 && m.s(at: 120) == 0 && m.s(at: 175) == 2.5)
    }

    private func read(_ s: String, _ name: String = "a.txt") throws -> MeasuredSpectrum { try MeasuredSpectrum.read(Data(s.utf8), name: name) }

    @Test(.timeLimit(.minutes(1))) func damagedSpectra() throws {
        for bad in ["1e300 5\n", "3000000000 5\n", "0 1\n1 nan\n", "$DATA:\n0 99999999999\n1\n", "$DATA:\n-9223372036854775808 9223372036854775807\n1\n",
                    "$DATA:\n0 3\n1\n2\n3\n", "$DATA:\n0 3\n1\nx\n3\n4\n"] {
            #expect(throws: (any Error).self, "\(bad)") { try read(bad) }
        }
        #expect(try read("$DATA:\n2 4\n7\n8\n9\n").counts == [0, 0, 7, 8, 9])
        var chn = [UInt8](repeating: 0, count: 32); chn[0] = 255; chn[1] = 255; chn[28] = 2; chn[30] = 1; chn += [5, 0, 0, 0]
        #expect(try MeasuredSpectrum.read(Data(chn), name: "a.chn").counts == [0, 0, 5])
    }

    @Test func impossibleInputs() throws {
        #expect(throws: (any Error).self) { try ChemicalFormula("[99999999999999999999C]") }
        let r = try Reaction(notation: "12C(p,g)13N")
        #expect(InBeamGamma.primary(r, beamEnergy: -5) == nil && InBeamGamma.primary(r, beamEnergy: 1e200) == nil)
        #expect(StoppingTarget.Component(z: 6, stoichiometry: 1, mass: 1e300).isotopeMassNumber == nil)
        #expect(EndfFile.number("nan") == nil && EndfFile.number("1.5+3") == 1500)
    }
}
