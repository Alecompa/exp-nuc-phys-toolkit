import Foundation
@testable import NucPhysKit
import Testing
@testable import ToolkitUI

@Suite("Level scheme layout")
struct LevelSchemeLayoutTests {
    private func level(_ i: Int, _ e: Double) -> Level {
        Level(index: i, energy: e, energyUncertainty: nil, spinParity: "2+", halfLife: "", halfLifeSeconds: nil)
    }

    private func gamma(_ from: Double, _ to: Double, _ intensity: Double?) -> GammaTransition {
        GammaTransition(initialLevel: from, finalLevel: to, initialSpinParity: "", finalSpinParity: "", energy: from - to,
                        energyUncertainty: nil, relativeIntensity: intensity, multipolarity: "")
    }

    private func isValid(_ p: [Double], spacing: Double, in room: ClosedRange<Double>) -> Bool {
        zip(p, p.dropFirst()).allSatisfy { $1 - $0 >= spacing - 1e-9 } && p.allSatisfy { $0 >= room.lowerBound - 1e-9 && $0 <= room.upperBound + 1e-9 }
    }

    @Test func labelsThatDoNotCollideStay() {
        #expect(LevelSchemeLayout.spread([10, 50, 90], spacing: 15, in: 0...100) == [10, 50, 90])
        #expect(LevelSchemeLayout.spread([], spacing: 15, in: 0...100).isEmpty)
    }

    @Test func collidingLabelsMoveApartSymmetrically() {
        let p = LevelSchemeLayout.spread([50, 50, 50], spacing: 10, in: 0...100)
        #expect(zip(p, [40, 50, 60]).allSatisfy { abs($0 - $1) < 1e-9 })
        // Against an edge the group is pushed inwards.
        #expect(LevelSchemeLayout.spread([99, 100], spacing: 10, in: 0...100) == [90, 100])
        #expect(LevelSchemeLayout.spread([0, 1], spacing: 10, in: 0...100) == [0, 10])
    }

    @Test func randomLabelsNeverOverlap() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let n = Int.random(in: 1...40, using: &rng)
            let ys = (0..<n).map { _ in Double.random(in: 0...600, using: &rng) }.sorted()
            #expect(isValid(LevelSchemeLayout.spread(ys, spacing: 15, in: 0...600), spacing: 15, in: 0...600))
        }
    }

    @Test func crowdedLabelsAreDroppedButNotTheProtectedOnes() {
        let ys = (0..<200).map { 100 + Double($0) * 0.5 } + [400]
        let kept = LevelSchemeLayout.thinned(ys, spacing: 20, in: 0...400, keeping: [77])
        #expect(kept.count == 21)
        #expect(kept.contains(77) && kept.contains(200))
    }

    @Test func positionsArrowsAndTaps() throws {
        let levels = [0, 1000, 1005, 3000, 9000].enumerated().map { level($0.offset, Double($0.element)) }
        let scheme = LevelScheme(levels: levels, gammas: [gamma(3000, 0, 50), gamma(3000, 1000, 200), gamma(1000, 0, 100), gamma(9000, 0, 100)],
                                 reference: "", retrieved: Date())
        let marks = [LevelSchemeLayout.Mark(title: "p", energy: 2000, isBeam: false), .init(title: "far", energy: 20_000, isBeam: false)]
        let l = LevelSchemeLayout(scheme: scheme, marks: marks, range: 0...4000, height: 420, labelHeight: 20)
        #expect(l.lines.count == 4 && l.marks.count == 1 && l.arrows.count == 3)
        #expect(l.y(4000) == 10 && l.y(0) == 410 && l.y(2000) == 210)
        #expect(isValid(l.lines.compactMap(\.labelY), spacing: 20, in: 10...410))
        // 50 of 200 is a quarter of the strongest branch.
        #expect(l.arrows.first { $0.gamma.finalLevel == 0 && $0.gamma.initialLevel == 3000 }?.weight == 0.25)
        #expect(Set(l.arrows.map(\.x)).count == 3 && l.arrows.allSatisfy { $0.y1 > $0.y0 })
        #expect(l.level(at: l.y(3000) + 4, inLabels: false)?.energy == 3000)
        let label = try #require(l.lines.first { $0.level.energy == 1005 }?.labelY)
        #expect(l.level(at: label, inLabels: true)?.energy == 1005)
        #expect(l.level(at: l.y(2000), inLabels: false) == nil)
    }

    @Test func manyTransitionsKeepTheSelectedLevel() {
        let levels = (0...100).map { level($0, Double($0) * 100) }
        let gammas = (1...100).map { gamma(Double($0) * 100, 0, 100) } + [gamma(5000, 100, 1)]
        let l = LevelSchemeLayout(scheme: LevelScheme(levels: levels, gammas: gammas, reference: "", retrieved: Date()), marks: [],
                                  range: 0...10_000, height: 600, labelHeight: 17, selected: 50)
        #expect(l.arrows.count == LevelSchemeLayout.maximumArrows)
        #expect(l.arrows.count { $0.gamma.initialLevel == 5000 } == 2)
        #expect(l.lines.first { $0.id == 50 }?.labelY != nil && l.lines.first { $0.id == 0 }?.labelY != nil)
        #expect(isValid(l.lines.compactMap(\.labelY), spacing: 17, in: 8.5...591.5))
    }

    @Test @MainActor func widthsAndLimits() {
        func text(_ h: String, _ s: Double?) -> String {
            LevelSchemeView.lifetime(Level(index: 0, energy: 1, energyUncertainty: nil, spinParity: "", halfLife: h, halfLifeSeconds: s))
        }
        #expect(text("LT 350 eV", 1e-18) == "Γ < 350 eV" && text("31.7 keV", 1e-20) == "Γ 31.7 keV")
        #expect(text("STABLE", nil) == "stable")
        #expect(text("LT 5 fs", 5e-15).hasPrefix("< 5") && text("475 fs", 475e-15).hasPrefix("475"))
    }

    /// ¹²C(p,γ)¹³N at 400 keV: S_p = 1943.5 keV, E_x = S_p + E_cm.
    @Test func thresholdsAndEntranceChannel() throws {
        let r = try Reaction(notation: "12C(p,g)13N")
        let m = LevelSchemeMarks.make(r.residual, reaction: r, energy: 400, t9: 0.1)
        let sp = try #require(m.marks.first { $0.title.hasSuffix("+p") }).energy
        #expect(abs(sp - r.qValue) < 1e-6 && abs(sp - 1943.5) < 0.5)
        #expect(abs(try #require(m.beam) - (sp + 400 * 12 / 13.0)) < 1)
        let w = ChargedChannel.entrance(r).gamowWindow(t9: 0.1), g = try #require(m.gamow)
        #expect(abs(g.lowerBound - sp - w.lower) < 1e-6 && abs(g.upperBound - sp - w.upper) < 1e-6)
        // Transfer reaction: the residual is fed up to E_cm + Q, the target up to E_cm.
        let t = try Reaction(notation: "27Al(p,a)24Mg")
        let ecm = TwoBodyKinematics(reaction: t, beamEnergy: 1000).centerOfMassEnergy
        #expect(abs(try #require(LevelSchemeMarks.make(t.residual, reaction: t, energy: 1000, t9: 1).beam) - ecm - t.qValue) < 1e-3)
        #expect(abs(try #require(LevelSchemeMarks.make(t.target, reaction: t, energy: 1000, t9: 1).beam) - ecm) < 1e-3)
    }
}
