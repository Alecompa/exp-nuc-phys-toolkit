import Foundation
import Testing
@testable import NucPhysKit

private func nuclide(_ s: String) throws -> Nuclide { try #require(MassTable.ame2020.nuclide(named: s)) }

private func machine(_ name: String, _ beams: String, _ lo: Double?, _ hi: Double?, note: String = "") -> FacilityMachine {
    FacilityMachine(name: name, type: "", beams: beams, energyMinKeV: lo, energyMaxKeV: hi, energyNote: note, currentNote: "")
}

private func isCheck(_ m: FacilityMatch) -> Bool { if case .check = m { true } else { false } }

private func facility(_ machines: [FacilityMachine], _ projectiles: [String]) -> Facility {
    Facility(id: "x", name: "X", institute: "", city: "", country: "", kind: "stable", machines: machines, projectiles: projectiles,
             instruments: ["HPGe"], background: "", strengths: "", access: "", url: "", sources: [], verified: [])
}

private func target(_ isotope: String, _ formula: String, form: String = "solid", density: Double? = nil, backing: String = "",
                    contaminants: [String] = []) -> TargetEntry {
    TargetEntry(id: isotope + formula, isotope: isotope, form: form, material: formula, formula: formula, density: density, backing: backing,
                preparation: "", typicalThickness: "", meltingPointC: nil, stability: "", contaminants: contaminants, enrichment: "",
                usedFor: "", reference: "", doi: "")
}

private func background(_ reaction: String, _ contaminant: String, _ gammas: [Double], neutrons: Double? = nil,
                        resonances: [Double] = [], projectile: String = "p") -> BeamBackground {
    BeamBackground(id: reaction, reaction: reaction, projectile: projectile, contaminant: contaminant, source: "",
                   gammas: gammas.map { .init(energyKeV: $0, note: "") }, neutronsAboveKeV: neutrons, resonancesLabKeV: resonances,
                   mitigation: "", reference: "", doi: "")
}

private func library(_ b: [BeamBackground]) -> BeamBackgroundLibrary {
    var l = BeamBackgroundLibrary(); l.backgrounds = b; return l
}

@Suite("Planning libraries")
struct PlanningLibrariesTests {
    @Test func missingAndBrokenFilesGiveEmptyLibraries() throws {
        let none = PlanningFile.load(url: nil, name: "none", empty: FacilityLibrary()) { $0.loadError = $1 }
        #expect(none.facilities.isEmpty && none.loadError != nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{\"retrieved\":1".utf8).write(to: url)
        let broken = PlanningFile.load(url: url, name: "broken", empty: TargetLibrary()) { $0.loadError = $1 }
        #expect(broken.targets.isEmpty && broken.loadError != nil)
    }

    @Test func schemaDecodes() throws {
        let f = try JSONDecoder().decode(FacilityLibrary.self, from: Data(#"""
        {"retrieved":"2026-12-22","facilities":[{"id":"a","name":"A","institute":"","city":"","country":"IT","kind":"underground",
        "machines":[{"name":"M","type":"","beams":"p, α","energyMinKeV":50,"energyMaxKeV":null,"energyNote":"","currentNote":""}],
        "projectiles":["p"],"instruments":[],"background":"","strengths":"","access":"","url":"","sources":[],"verified":[]}]}
        """#.utf8))
        #expect(f.facilities[0].machines[0].energyMinKeV == 50 && f.facilities[0].machines[0].energyMaxKeV == nil)
    }

    @Test func facilityMatching() throws {
        let p = try nuclide("p"), a = try nuclide("4He"), c = try nuclide("12C")
        let two = facility([machine("400 kV", "protons, alphas", 50, 400), machine("MV", "p, 4He, 12C", 300, 3500)], ["p", "4He", "12C"])
        #expect(two.match(projectile: p, energy: 350) == .fits(machines: ["400 kV", "MV"]))
        #expect(two.match(projectile: p, energy: 100) == .fits(machines: ["400 kV"]))
        #expect(two.match(projectile: a, energy: 1000) == .fits(machines: ["MV"]))
        #expect(!two.match(projectile: p, energy: 5000).isPossible)
        // Species the entry does not name are to be checked.
        #expect(isCheck(two.match(projectile: c, energy: 100)))
        #expect(isCheck(two.match(projectile: try nuclide("3He"), energy: 350)))

        // Per nucleon: times A. Per charge state: 1+ unless the entry lists others.
        let perA = machine("L", "12C", 100, 10_000, note: "keV per nucleon")
        #expect(perA.match(projectile: c, energy: 60_000) == .fits(machines: ["L"]))
        #expect(!perA.match(projectile: c, energy: 1000).isPossible)
        let perQ = machine("S", "H+, 4He+, 12,13C+, 12,13C2+", 300, 3500, note: "keV per charge state")
        #expect(perQ.match(projectile: c, energy: 6000) == .fits(machines: ["S"]))
        #expect(isCheck(perQ.match(projectile: c, energy: 9000)))                  // 3+ is not listed
        #expect(isCheck(perQ.match(projectile: a, energy: 6000)))
        #expect(!perQ.match(projectile: p, energy: 6000).isPossible)
        // Anything else that mentions nucleons or charge states is not converted.
        for note in ["keV; 33 MeV p, heavy ions below 14.5 MeV/u", "keV per nucleon; per charge state below", "keV (He2+ doubles the energy)"] {
            #expect(isCheck(machine("L", "12C", 100, 10_000, note: note).match(projectile: c, energy: 5000)), "\(note)")
        }
        #expect(isCheck(machine("L", "p", nil, 1000).match(projectile: p, energy: 500)))
        #expect(isCheck(facility([machine("A", "", 0, 1000), machine("B", "", 0, 1000)], ["p"]).match(projectile: p, energy: 500)))
    }

    @Test func elementsInText() {
        #expect(PlanningText.elements(in: "Ta backing, 0.3 mm") == [73])
        #expect(PlanningText.elements(in: "tantalum or Cu (OFHC)") == [73, 29])
        #expect(PlanningText.elements(in: "Heated to 300 °C In vacuum at 300 K") == [])
        #expect(PlanningText.elements(in: "Ta2O5 with 19F") == [73, 8, 9])
    }

    @Test func thickness() throws {
        let a = try #require(TypicalThickness("10–50 µg/cm²"))
        #expect(a.unit == .microgramCm2 && a.range == 10...50 && a.middle == 30)
        let b = try #require(TypicalThickness("(1–3) nothing, 2 × 10¹⁷ at/cm²"))
        #expect(b.unit == .atoms1e15 && abs(b.middle - 200) < 1e-9)
        let c = try #require(TypicalThickness("1-3e18 atoms/cm2"))
        #expect(c.unit == .atoms1e15 && c.range.upperBound == 3000)
        #expect(TypicalThickness("100 nm")?.middle == 100)
        #expect(TypicalThickness("10^18 at/cm^2")?.middle == 1000)
        #expect(TypicalThickness("1–5 × 10¹⁸ at/cm²")?.range == 1000...5000)
        #expect(TypicalThickness("10 keV at 278 keV") == nil)
        #expect(TypicalThickness("1-10 mbar") == nil)
    }

    @Test func targetMaterials() throws {
        let tan = try #require(target("14N", "TaN", density: 14.3).stoppingMaterial())
        #expect(tan.material.density == 14.3 && tan.density == .library)
        let c = try #require(target("12C", "C").stoppingMaterial())
        #expect(c.density == .srim && c.material.density > 1.5)
        #expect(try #require(target("22Ne", "Ne", form: "gas").stoppingMaterial()).density == .missing)
        #expect(target("14N", "nitrogen").stoppingMaterial() == nil)
        // An implanted isotope without its host is not a material, whatever its element's density.
        #expect(try #require(target("22Ne", "[22Ne]", form: "implanted", backing: "Ta").stoppingMaterial()).density == .hostMissing)
        #expect(try #require(target("23Na", "[23Na]", form: "implanted").stoppingMaterial()).density == .hostMissing)
        #expect(try #require(target("13C", "[13C]").stoppingMaterial()).density == .srim)

        var l = TargetLibrary()
        l.targets = [target("14N", "TaN"), target("14N", "TiN"), target("15N", "TiN"), target("12C", "C")]
        let n = try nuclide("14N")
        #expect(l.entries(for: n).count == 2)
        #expect(l.entries(for: n, like: .formula(try ChemicalFormula("Ti0.5N0.5"), density: 5)).map(\.formula) == ["TiN"])
        #expect(l.entries(for: n, like: .element(7)).count == 2)
        #expect(TargetLibrary.byElement(l.targets).map(\.z) == [6, 7])
    }

    @Test func channelsAndThresholds() throws {
        let f = background("19F(p,ag)16O", "19F", [6130])
        #expect(f.channel == (try Reaction(notation: "19F(p,a)16O")))
        #expect(f.spectrumSource?.id == "19F(p,ag)")
        #expect(background("27Al(p,p'g)27Al", "27Al", [844]).channel == (try Reaction(notation: "27Al(p,p)27Al")))
        #expect(background("13C(p,γ)14N", "13C", [7550]).channel?.ejectile == .photon)
        #expect(background("7Li(p,n)7Be", "7Li", []).channel?.ejectile.z == 0)
        // An 844 keV level needs 844 × 28/27 keV in the laboratory.
        let al = background("27Al(p,p'g)27Al", "27Al", [844, 1014.5])
        #expect(al.openGammas(beamEnergy: 860).isEmpty)
        #expect(al.openGammas(beamEnergy: 900).map(\.energyKeV) == [844])
        let li = background("7Li(p,n)7Be", "7Li", [], neutrons: 1880.4)
        #expect(!li.producesNeutrons(beamEnergy: 1800) && li.producesNeutrons(beamEnergy: 1900))
    }

    @Test func ranking() throws {
        let r = try Reaction(notation: "14N(p,g)15O")
        let l = library([background("23Na(p,g)24Mg", "23Na", [1369], resonances: [308]),
                         background("19F(p,ag)16O", "19F", [6130], resonances: [340]),
                         background("11B(p,g)12C", "11B", [4439], resonances: [163]),
                         background("15N(p,ag)12C", "15N", [4439], resonances: [335]),
                         background("14N(p,g)15O", "14N", [6172]),
                         background("7Li(p,n)7Be", "7Li", [], neutrons: 1880),
                         background("13C(a,n)16O", "13C", [], projectile: "a")])
        let tin = StoppingTarget.formula(try ChemicalFormula("TiN"), density: 5.2)
        var q = BackgroundQuery(reaction: r, energy: 340, exitEnergy: 330, target: tin,
                                libraryTargets: [target("14N", "TiN", contaminants: ["19F"])])
        let out = l.assess(q)
        // Own reaction, closed neutron channel and α-beam entry are left out.
        #expect(Set(out.map(\.id)) == ["23Na(p,g)24Mg", "19F(p,ag)16O", "11B(p,g)12C", "15N(p,ag)12C"])
        #expect(out[0].id == "15N(p,ag)12C" && out[0].presence == .target && out[0].resonance == 335)
        #expect(out[1].id == "19F(p,ag)16O" && out[1].presence == .typicalContaminant && out[1].resonance == 340)
        #expect(out.first { $0.id == "11B(p,g)12C" }?.resonance == nil)
        #expect(!out.contains { !$0.conflicts.isEmpty })

        // An explicitly isotopic target holds no ¹⁵N; a boron-containing backing is crossed down to rest.
        q.target = .formula(try ChemicalFormula("Ti[14N]"), density: 5.2)
        q.layers = [.formula(try ChemicalFormula("BN"), density: 2.1)]
        let pure = l.assess(q)
        #expect(pure.first { $0.id == "15N(p,ag)12C" }?.presence == .backing)     // from the natural BN layer
        #expect(pure.first { $0.id == "11B(p,g)12C" }?.resonance == 163)
    }

    @Test func gammaConflicts() throws {
        // ¹²C(p,αγ) does not exist at this energy; a line 1 keV from the reaction's own one is a conflict for HPGe,
        // 60 keV away only for NaI.
        let r = try Reaction(notation: "14N(p,g)15O")
        let own = InBeamGamma.lines(r, beamEnergy: 340, excitation: 0, scheme: nil)
        #expect(own.count == 1)
        let e = own[0].meanEnergy
        var q = BackgroundQuery(reaction: r, energy: 340, gammas: own)
        let near = library([background("23Na(p,g)24Mg", "23Na", [e + 1])]), far = library([background("23Na(p,g)24Mg", "23Na", [e + 60])])
        #expect(near.assess(q)[0].conflicts.count == 1)
        #expect(far.assess(q)[0].conflicts.isEmpty)
        q.resolution = try #require(ResolutionModel.presets.first { $0.name.hasPrefix("NaI") }).model
        #expect(far.assess(q)[0].conflicts.count == 1)
    }

    @Test func spectrumRoundTrip() {
        var s = SpectrumSetup()
        // Known to the spectrum library: added as a contaminant.
        let f = background("19F(p,ag)16O", "19F", [6130])
        s.add(f, beamEnergy: 340); s.add(f, beamEnergy: 340)
        #expect(s.backgrounds.map(\.id) == ["19F(p,ag)"] && s.lines.isEmpty && s.shows(f))
        // Not known: lines at the listed energies, inside the window.
        let o = background("18O(p,g)19F", "18O", [8000, 197])
        s.add(o, beamEnergy: 340)
        #expect(s.lines.count == 2 && s.shows(o) && s.maximumEnergy >= 8000)
        s.remove(o); s.remove(f)
        #expect(s.lines.isEmpty && s.backgrounds.isEmpty)
    }
}

// The bundled files. Skipped while a file does not exist.
private func exists(_ name: String) -> Bool {
    MassTable.resourceURL(name: name, ext: "json").map { FileManager.default.fileExists(atPath: $0.path) } ?? false
}

@Suite("Planning data files")
struct PlanningDataTests {
    @Test(.enabled(if: exists("facilities"))) func facilities() throws {
        let l = FacilityLibrary.shared
        #expect(l.loadError == nil && !l.retrieved.isEmpty)
        try #require(!l.facilities.isEmpty)
        #expect(Set(l.facilities.map(\.id)).count == l.facilities.count)
        let kinds: Set<String> = ["underground", "stable", "radioactive", "neutron", "photon", "recoil separator", "storage ring"]
        for f in l.facilities {
            #expect(kinds.contains(f.kind), "\(f.id): kind \(f.kind)")
            #expect(URL(string: f.url)?.scheme?.hasPrefix("http") ?? false, "\(f.id): url \(f.url)")
            for p in f.projectiles where p != "gamma" {
                #expect(MassTable.ame2020.nuclide(named: p) != nil, "\(f.id): projectile \(p)")
            }
            for m in f.machines {
                if let lo = m.energyMinKeV, let hi = m.energyMaxKeV { #expect(lo <= hi, "\(f.id): \(m.name)") }
            }
        }
    }

    @Test(.enabled(if: exists("facilities"))) func facilityRules() throws {
        let p = try nuclide("p"), a = try nuclide("4He"), n = try nuclide("n")
        func get(_ id: String) throws -> Facility { try #require(FacilityLibrary.shared.facilities.first { $0.id == id }, "\(id)") }
        func machine(_ id: String, _ name: String) throws -> FacilityMachine {
            try #require(try get(id).machines.first { $0.name.hasPrefix(name) }, "\(id): \(name)")
        }
        #expect(try get("luna-400").match(projectile: p, energy: 380) == .fits(machines: ["LUNA-400"]))
        // 150 keV is the limit of the quoted currents, not of the machine.
        #expect(isCheck(try get("luna-400").match(projectile: p, energy: 100)))

        // 1. Not tabulated: check, with the note.
        let xtu = try machine("lnl", "Tandem XTU")
        #expect(xtu.energyMaxKeV == nil)
        #expect(xtu.match(projectile: p, energy: 5000) == .check("\(xtu.name): \(xtu.energyNote)"))
        for f in FacilityLibrary.shared.facilities {
            for m in f.machines where m.energyMinKeV == nil && m.energyMaxKeV == nil {
                if case .fits = m.match(projectile: p, energy: 1000) { Issue.record("\(f.id): \(m.name)") }
            }
        }
        // 2. Conventions.
        #expect(try get("bellotti-3.5mv").match(projectile: try nuclide("12C"), energy: 7000) == .fits(machines: ["Singletron 3.5 MV"]))
        #expect(isCheck(try machine("ganil-spiral2", "SPIRAL2 linac").match(projectile: p, energy: 20_000)))
        #expect(isCheck(try machine("triumf-isac", "ISAC-II").match(projectile: try nuclide("7Be"), energy: 20_000)))
        #expect(isCheck(try machine("frib", "ReA").match(projectile: a, energy: 10_000)))
        // Neutron and photon sources never match an ion beam.
        for id in ["gelina", "ntof", "nfs", "higs", "eli-np"] {
            for ion in ["p", "d", "3He", "4He", "12C"] {
                for e in [10.0, 300, 5000, 20_000] {
                    #expect(!(try get(id).match(projectile: try nuclide(ion), energy: e).isPossible), "\(id): \(ion) \(e)")
                }
            }
        }
        #expect(try get("nfs").match(projectile: n, energy: 5000) == .fits(machines: ["NFS"]))
        #expect(!(try get("luna-400").match(projectile: n, energy: 300).isPossible))
        // Machines for one ion.
        #expect(!(try machine("lnl", "SPES").match(projectile: a, energy: 40_000).isPossible))
        #expect(try machine("atomki", "MGC-20 cyclotron (alpha)").match(projectile: a, energy: 10_000).isPossible)
        #expect(!(try machine("atomki", "MGC-20 cyclotron (alpha)").match(projectile: p, energy: 10_000).isPossible))
        #expect(try get("atomki").match(projectile: try nuclide("3He"), energy: 10_000) == .fits(machines: ["MGC-20 cyclotron (3He)"]))
        #expect(!(try machine("jyvaskyla", "MCC30/15 (protons)").match(projectile: p, energy: 300).isPossible))
        #expect(!(try machine("jyvaskyla", "MCC30/15 (deuterons)").match(projectile: p, energy: 10_000).isPossible))
        // 3. A species the entry does not list.
        #expect(isCheck(try get("caspar").match(projectile: try nuclide("3He"), energy: 500)))
        // 4. Warnings.
        #expect(try get("caspar").hasStatusWarning && get("lns").hasStatusWarning && !get("luna-400").hasStatusWarning)
    }

    @Test(.enabled(if: exists("targets"))) func targets() throws {
        let l = TargetLibrary.shared
        #expect(l.loadError == nil && !l.retrieved.isEmpty)
        try #require(!l.targets.isEmpty)
        #expect(Set(l.targets.map(\.id)).count == l.targets.count)
        for t in l.targets {
            #expect(["solid", "implanted", "gas", "jet", "foil"].contains(t.form), "\(t.id): form \(t.form)")
            #expect(t.nuclide != nil, "\(t.id): isotope \(t.isotope)")
            let formula = try? ChemicalFormula(t.formula)
            #expect(formula != nil, "\(t.id): formula \(t.formula)")
            if let formula, let n = t.nuclide {
                #expect(formula.parts.contains { $0.z == n.z && ($0.massNumber ?? n.a) == n.a }, "\(t.id): \(t.isotope) not in \(t.formula)")
            }
            for c in t.contaminants { #expect(MassTable.ame2020.nuclide(named: c) != nil, "\(t.id): contaminant \(c)") }
            if let d = t.density { #expect(d > 0 && d < 23, "\(t.id): density \(d)") }
        }
    }

    @Test(.enabled(if: exists("beam_backgrounds"))) func backgrounds() throws {
        let l = BeamBackgroundLibrary.shared
        #expect(l.loadError == nil && !l.retrieved.isEmpty)
        try #require(!l.backgrounds.isEmpty)
        #expect(Set(l.backgrounds.map(\.id)).count == l.backgrounds.count)
        for b in l.backgrounds {
            let p = MassTable.ame2020.nuclide(named: b.projectile), c = MassTable.ame2020.nuclide(named: b.contaminant)
            #expect(p != nil && c != nil, "\(b.id): \(b.projectile) on \(b.contaminant)")
            // "2H(a,a)2H then 2H(d,n)3He" is a two-step process, not a two-body channel.
            #expect(b.channel != nil || b.reaction.contains(" then "), "\(b.id): reaction \(b.reaction)")
            if let r = b.channel { #expect(r.projectile == p && r.target == c, "\(b.id): \(b.reaction)") }
            // Thresholds quoted in the notes: "above Ea = 5119 keV".
            for g in b.gammas {
                guard let r = g.note.range(of: #"above E[a-z] = [0-9.]+"#, options: .regularExpression),
                      let quoted = Double(g.note[r].split(separator: " ").last ?? "") else { continue }
                #expect(b.openGammas(beamEnergy: quoted * 1.01).contains(g), "\(b.id): \(g.energyKeV) closed above \(quoted)")
                #expect(!b.openGammas(beamEnergy: quoted * 0.98).contains(g), "\(b.id): \(g.energyKeV) open below \(quoted)")
            }
            guard b.channel != nil, let t = b.neutronsAboveKeV, let p, let c else { continue }
            let n = try nuclide("n")
            guard let r = try? Reaction(target: c, projectile: p, ejectile: .nuclide(n)) else { Issue.record("\(b.id): no (x,n) channel"); continue }
            #expect(abs(t - r.threshold()) <= max(5, 0.01 * r.threshold()), "\(b.id): threshold \(t), AME2020 \(r.threshold())")
        }
    }

    @Test(.enabled(if: exists("targets"))) func targetsAsMaterials() throws {
        var count: [TargetEntry.DensitySource: Int] = [:]
        for t in TargetLibrary.shared.targets {
            let m = try #require(t.stoppingMaterial(), "\(t.id)")
            count[m.density, default: 0] += 1
            #expect((m.material.density > 0) == (m.density == .library || m.density == .srim), "\(t.id)")
            #expect(!t.reference.isEmpty || !t.doi.isEmpty, "\(t.id)")
            #expect(!t.doi.isEmpty || t.reference.contains("arXiv:"), "\(t.id): neither DOI nor arXiv id")
        }
        #expect((count[.library] ?? 0) > 0 && (count[.srim] ?? 0) > 0 && (count[.missing] ?? 0) > 0 && (count[.hostMissing] ?? 0) > 0)
    }

    @Test(.enabled(if: exists("beam_backgrounds"))) func backgroundsForASetup() throws {
        let l = BeamBackgroundLibrary.shared
        let r = try Reaction(notation: "14N(p,g)15O")
        let tin = StoppingTarget.formula(try ChemicalFormula("TiN"), density: 5.2)
        let out = l.assess(BackgroundQuery(reaction: r, energy: 340, exitEnergy: 320, target: tin,
                                           layers: [.element(73)], libraryTargets: TargetLibrary.shared.entries(for: r.target)))
        #expect(!out.isEmpty && !out.contains { $0.id == "p-14n" || $0.entry.projectile != "p" || $0.producesNeutrons })
        #expect(out.first { $0.id == "p-15n-ag" }?.presence == .target)
        #expect(out.first { $0.id == "p-19f-ag" }?.resonance == 340)
        // Closed inelastic channels are left out: 843.76 keV needs 875 keV of beam.
        #expect(!out.contains { $0.id == "p-27al-inel" })

        // ¹³C(α,n) at 400 keV gives neutrons but not yet the 6.13 MeV γ ray.
        let a = l.assess(BackgroundQuery(reaction: try Reaction(notation: "22Ne(a,g)26Mg"), energy: 400))
        let c13 = try #require(a.first { $0.id == "a-13c-n" })
        #expect(c13.producesNeutrons && c13.gammas.isEmpty)

        // Entries without γ lines or neutrons still show up; the two-step ²H one through its neutrons.
        #expect(a.contains { $0.id == "a-2h" && $0.producesNeutrons })
    }

    @Test(.enabled(if: exists("beam_backgrounds"))) func primariesFollowTheBeam() throws {
        let b = try #require(BeamBackgroundLibrary.shared.backgrounds.first { $0.id == "p-12c" })
        let e = try #require(b.openGammas(beamEnergy: 400).first { $0.note.contains("primary") }).energyKeV
        let r = try #require(b.channel)
        let exact = try #require(InBeamGamma.primary(r, beamEnergy: 400)).restEnergy
        #expect(abs(e - exact) < 2)
        #expect(b.openGammas(beamEnergy: 400).contains { $0.energyKeV == 511 })
    }

    /// Adding every background to the spectrum shows each channel once: known contaminants are not repeated as lines.
    @Test(.enabled(if: exists("beam_backgrounds"))) func spectrumHasNoDuplicates() {
        var s = SpectrumSetup()
        let l = BeamBackgroundLibrary.shared.backgrounds
        for b in l { s.add(b, beamEnergy: 1500); s.add(b, beamEnergy: 1500) }
        #expect(Set(s.backgrounds.map(\.id)).count == s.backgrounds.count)
        #expect(s.backgrounds.contains { $0.id == "23Na(p,p'g)" } && !s.lines.contains { $0.name.hasPrefix("23Na(p,p'g)") })
        #expect(Set(s.lines.map(\.name)).count == s.lines.count)
        for b in l where b.gammas.isEmpty { #expect(!s.shows(b), "\(b.id)") }
        for b in l { s.remove(b) }
        #expect(s.lines.isEmpty && s.backgrounds.isEmpty)
    }
}
