import Foundation
import Testing
import NucPhysKit
@testable import ToolkitUI

/// Regressions of the 2026-12 review in the shared setup.
@Suite("Setup regressions", .serialized) @MainActor
struct SetupRegressionTests {
    private func isolatedDefaults() -> UserDefaults { UserDefaults(suiteName: "gamow.tests.\(UUID().uuidString)")! }

    @Test func modelPickerKeepsThePlaceholderWarning() {
        let defaults = isolatedDefaults()
        let workbench = Workbench(defaults: defaults)
        workbench.reactionText = "14N(p,g)15O"
        workbench.sFactorModel.kind = .table
        workbench.sFactorModel.kind = .polynomial
        #expect(workbench.sFactorIsPlaceholder && Workbench(defaults: defaults).sFactorIsPlaceholder)
        workbench.sFactorModel.s0 = 1.6
        #expect(!workbench.sFactorIsPlaceholder)
    }

    @Test func restoringASetupKeepsThePlaceholderFlag() throws {
        let workbench = Workbench(defaults: isolatedDefaults())
        workbench.reactionText = "14N(p,g)15O"
        let untouched = ExperimentSetup(workbench)
        workbench.sFactorModel = SFactorModel(s0: 1.6)
        let measured = ExperimentSetup(workbench)
        try untouched.restore(to: workbench)
        #expect(workbench.sFactorModel.s0 == 1 && workbench.sFactorIsPlaceholder)
        #expect(workbench.astroProfile(for: try #require(workbench.reaction)).placeholder)
        try measured.restore(to: workbench)
        #expect(workbench.sFactorModel.s0 == 1.6 && !workbench.sFactorIsPlaceholder)
        // Files written before the flag existed.
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(untouched)) as? [String: Any])
        json["sFactorIsPlaceholder"] = nil
        let old = try JSONDecoder().decode(ExperimentSetup.self, from: JSONSerialization.data(withJSONObject: json))
        try old.restore(to: workbench)
        #expect(!workbench.sFactorIsPlaceholder)
    }

    /// 100 µA of protons are 100e-6 C/s / e = 6.24e14 per second.
    @Test func chargeStateFitsTheProjectile() throws {
        let workbench = Workbench(defaults: isolatedDefaults())
        workbench.reactionText = "12C(a,g)16O"
        workbench.chargeState = 2; workbench.beamCurrent = 100
        let alpha = ExperimentSetup(workbench)
        workbench.reactionText = "12C(p,g)13N"
        #expect(workbench.chargeState == 1)
        #expect(abs(workbench.particlesPerSecond / (100e-6 / 1.602_176_634e-19) - 1) < 1e-9)
        try alpha.restore(to: workbench)
        #expect(workbench.chargeState == 2)
    }

    @Test func infiniteStoredThicknessIsRepaired() {
        let defaults = isolatedDefaults()
        Workbench(defaults: defaults).layerThickness = .infinity
        #expect(Workbench(defaults: defaults).layerThickness == 1000)
    }

    /// A scheme older than the client's 30 days is fetched again; offline or with loading switched off the old one stays.
    @Test func staleLevelSchemesAreRefreshed() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("livechart-test-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let gammas = "energy,start_level_energy,end_level_energy\n"
        let old = try LiveChartClient.parse(levels: "idx,energy,jp\n0,0,0+\n", gammas: gammas, retrieved: Date(timeIntervalSinceNow: -31 * 86400))
        try JSONEncoder().encode(old).write(to: directory.appendingPathComponent("28si.json"))
        LevelStub.levels = "idx,energy,jp\n0,0,0+\n1,1779.03,2+\n"; LevelStub.gammas = gammas
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LevelStub.self]
        let client = LiveChartClient(session: URLSession(configuration: config), cacheDirectory: directory)
        let si = try #require(MassTable.ame2020.nuclide(named: "28Si"))

        LevelStub.offline = true
        #expect(await LevelSchemeLoader.load(si, client: client, online: true)?.levels.count == 1)
        LevelStub.offline = false
        #expect(await LevelSchemeLoader.load(si, client: client, online: false)?.levels.count == 1)
        #expect(await LevelSchemeLoader.load(si, client: client, online: true)?.levels.count == 2)
        LevelStub.offline = true                                    // now fresh in the cache
        #expect(await LevelSchemeLoader.load(si, client: client, online: true)?.levels.count == 2)
    }
}

private final class LevelStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var levels = "", gammas = "", offline = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard !Self.offline else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let body = request.url!.absoluteString.contains("fields=levels") ? Self.levels : Self.gammas
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
