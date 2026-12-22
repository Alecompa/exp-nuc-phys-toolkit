import Foundation
import Testing
@testable import NucPhysKit

private func resource(_ name: String, _ ext: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: ext)
        ?? Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Resources")))
}

@Suite("ENDF-6 evaluations")
struct EndfTests {
    @Test func numbers() {
        #expect(EndfFile.number("-5.025402+6") == -5.025402e6)
        #expect(EndfFile.number(" 2.19100-34") == 2.191e-34)
        #expect(EndfFile.number(" 1.0E+05   ") == 1e5)
        #expect(EndfFile.number("           ") == 0)
        #expect(EndfFile.number("abc") == nil)
    }

    /// The NNDC archive as downloaded: gunzip, tar, install, read back. d(d,n)³He is compared with the
    /// Bosch–Hale parametrisation (Nucl. Fusion 32, 611 (1992)), an independent fit, at E_cm = 50 and 200 keV.
    @Test func deuteronSublibrary() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let client = EndfClient(cacheDirectory: dir)
        #expect(await client.isDownloaded(.deuterons) == false)
        try await client.install(archive: resource("endf_b81_deuterons.tar", "gz"), as: .deuterons)
        #expect(await client.targets(.deuterons).count == 6)
        let d = try #require(MassTable.ame2020.nuclide(named: "2H"))
        let file = try #require(try await client.evaluation(.deuterons, target: d))
        #expect(file.za == 1002)
        #expect(!file.needsReconstruction)
        #expect(!file.plottable(chargedProjectile: true).contains { $0.mt == 2 })
        let dn = try #require(file.sections.first { $0.mt == 50 })
        let q = try Reaction(notation: "d(d,n)3He").qValue
        #expect(abs(dn.qReaction - q) < 1)
        func boschHale(_ e: Double) -> Double {  // keV c.m. → b
            let s = 5.3701e4 + e * (3.3027e2 + e * (-1.2706e-1 + e * (2.9327e-5 - e * 2.5151e-9)))
            return s / (e * exp(31.3970 / e.squareRoot())) * 1e-3
        }
        for ecm in [50.0, 200] {
            #expect(abs(dn.value(at: 2 * ecm) / boschHale(ecm) - 1) < 0.05)
        }
        #expect(dn.value(at: 1e9) == 0)
        // INT = 6 (penetrability) between 10 and 11 keV of ³He(d,p); the value is from an independent script.
        let he3 = try #require(MassTable.ame2020.nuclide(named: "3He"))
        let dp = try #require(try await client.evaluation(.deuterons, target: he3)?.sections.first { $0.mt == 600 })
        #expect(abs(dp.value(at: 10.4) / 1.138271e-09 - 1) < 1e-4)
        #expect(throws: (any Error).self) { try EndfFile.parse("not an ENDF file") }
    }

    @Test func labels() {
        #expect(EndfFile.label(mt: 800, projectile: "p") == "(p,α₀)")
        #expect(EndfFile.label(mt: 649, projectile: "d") == "(d,p) continuum")
        #expect(EndfFile.label(mt: 61, projectile: "p") == "(p,n₁₁)")
    }

    @Test func badArchive() async {
        await #expect(throws: EndfClient.Failure.self) {
            try await EndfClient(cacheDirectory: FileManager.default.temporaryDirectory).install(archive: Data("x".utf8), as: .alphas)
        }
    }
}

@Suite("Angular distributions and R33")
struct AngularTests {
    @Test func bundledIndex() throws {
        let index = AngularIndex.bundled
        #expect(index.commit == ExforIndex.bundled.commit)
        #expect(index.count == 12543)
        let al = try #require(MassTable.ame2020.nuclide(named: "27Al")), p = try #require(MassTable.ame2020.nuclide(named: "p"))
        let sets = index.elastic(projectile: p, target: al)
        let r = try #require(sets.first { $0.author == "E.Rauhala" && $0.entry == "O0880" })
        #expect(r.files.contains { $0.energy == 1000
            && $0.path == "p/Al-27/p-el/angle/Al-27_p-el_Al-27_E1.000e+06_E.Rauhala-O0880-002-0-1989.txt" })
        // Files without an energy in the name keep a usable path.
        let c = try #require(index.measurements(target: al).first { $0.entry == "F1116" })
        #expect(c.files.contains { $0.energy == nil && $0.path.hasSuffix("Al-27_O.H.Gailar-F1116-005-0-1958.txt") })
    }

    @Test func table() throws {
        let t = try AngularTable.parse(String(decoding: resource("exfor_angle_c12aa", "txt"), as: UTF8.self))
        #expect(!t.points.isEmpty)
        #expect(t.energy != nil)
        #expect(t.points.allSatisfy { (0...180).contains($0.angle) })
        let first = t.points[0]
        #expect(t.value(near: first.angle + 0.1, tolerance: 0.5) != nil)
        #expect(t.value(near: first.angle - 50, tolerance: 0.5) == nil)
    }

    @Test func r33() throws {
        let f = try R33File.parse("""
        Comment: digitised
        second line

        Version: R33
        Source: Test
        Reaction: 12C(p,p0)12C
        Masses: 1.0, 12.0, 1.0, 12.0
        Theta: 170.0
        Enfactors: 1000, 0, 0, 0
        Sigfactors: 2.0, 0.05
        Units: mb
        Data:
        1.5, 0.0, 100.0, 5.0
        1.0 0.0 50.0 0
        EndData:
        """)
        #expect(f.angle == 170 && f.points.count == 2)
        #expect(f.points[0] == .init(energy: 1000, value: 100, uncertainty: nil))
        #expect(f.points[1] == .init(energy: 1500, value: 200, uncertainty: 10))
        #expect(throws: R33File.Failure.noData) { try R33File.parse("hello") }
    }
}

@Suite("TALYS files")
struct TalysTests {
    let table = MassTable.ame2020

    @Test func input() throws {
        let p = try #require(table.nuclide(named: "p")), al = try #require(table.nuclide(named: "27Al"))
        let job = TalysJob(projectile: p, target: al, minEnergy: 500, maxEnergy: 3000, step: 500)
        #expect(try job.input() == "projectile p\nelement al\nmass 27\nenergy 0.500000 3.000000 0.500000\n")
        // A single energy is widened to two: TALYS writes no table for one.
        #expect(try TalysJob(projectile: p, target: al, minEnergy: 1000, maxEnergy: 1000, step: 100).input().hasSuffix("energy 1.000000 1.100000 0.100000\n"))
        #expect(throws: TalysJob.Failure.target) {
            try TalysJob(projectile: p, target: p, minEnergy: 1, maxEnergy: 2, step: 1).input()
        }
        #expect(throws: TalysJob.Failure.projectile) {
            try TalysJob(projectile: al, target: al, minEnergy: 1, maxEnergy: 2, step: 1).input()
        }
        let si = try #require(table.nuclide(named: "28Si"))
        #expect(TalysJob.residualFile(si) == "rp014028.tot")
    }

    /// Output of TALYS 2.24 for p + ²⁷Al.
    @Test func output() throws {
        let t = try TalysJob.parse(String(decoding: resource("talys_27Al_p_28Si", "tot"), as: UTF8.self))
        #expect(t.source == "TALYS-2.24")
        #expect(t.energies == [500, 1000, 1500, 2000, 2500, 3000])
        #expect(abs(t.values[1] / 3.873571e-5 - 1) < 1e-9)
        #expect(throws: TalysJob.Failure.unreadable) { try TalysJob.parse("nothing") }
    }
}

@Suite("S(E) table units")
struct TableUnitTests {
    /// Energies in MeV or S in eV b would be off by 1000: refused, not guessed.
    @Test(arguments: ["E (MeV), S (MeV b)\n0.1, 2\n0.2, 3", "# E [MeV]  S [keV b]\n0.1 2\n0.2 3", "E_MeV;S_keVb\n0.1;2\n0.2;3", "E (keV), S (eV b)\n100, 2\n200, 3"])
    func refused(_ text: String) {
        #expect(throws: SFactorModel.ParseError.self) { try SFactorModel.parseTable(text) }
    }

    @Test(arguments: ["E (keV), S (keV b)\n100, 2\n200, 3", "# measured with a 3 MeV accelerator\n100 2\n200 3", "E_cm_keV,S_keVb\n100,2\n200,3", "100 2\n200 3"])
    func accepted(_ text: String) throws {
        #expect(try SFactorModel.parseTable(text).map(\.energy) == [100, 200])
    }
}

@Suite("TALYS installer")
struct TalysInstallerTests {
    @Test func scriptNamesTheAppThatExportsIt() throws {
        let script = "BUNDLE=${GAMOW_BUNDLE:-com.acompagnucci.gamow.mac}"
        #expect(try #require(ExternalCodes.talysInstaller).contains("BUNDLE=${GAMOW_BUNDLE:-"))
        #expect(ExternalCodes.installer(script, bundle: "org.example.gamow") == "BUNDLE=${GAMOW_BUNDLE:-org.example.gamow}")
        #expect(ExternalCodes.installer(script, bundle: "a; rm") == script)
        #expect(ExternalCodes.installer(script, bundle: nil) == script)
    }
}
