import Foundation

/// The two-body exit channels of a beam on a nucleus: which reactions are open, and where the others open.
public struct ExitChannel: Hashable, Sendable, Identifiable {
    public let reaction: Reaction
    /// Ground-state Q value, keV.
    public let qValue: Double
    /// Laboratory threshold, keV; 0 when exothermic.
    public let threshold: Double
    public var id: String { reaction.plainLabel }

    public func isOpen(at beamEnergy: Double) -> Bool { beamEnergy > threshold }
    public var emitsNeutron: Bool { reaction.ejectile.z == 0 && reaction.ejectile.a == 1 }

    /// The light ejectiles considered, in the order of the table.
    public static let ejectiles = ["g", "n", "p", "d", "t", "3He", "4He"]

    /// Capture and every channel with a light ejectile, elastic scattering left out. A pair of fragments that can be
    /// written two ways, such as d + t → n + α, appears once, with the lighter one as ejectile. Three-body channels,
    /// such as ⁹Be(p,pn), are not included; Q values are energies only and say nothing about the cross section.
    public static func all(target: Nuclide, projectile: Nuclide, table: MassTable = .ame2020) -> [ExitChannel] {
        var pairs = Set<Set<Nuclide>>()
        return ejectiles.compactMap { name in
            let ejectile: ReactionParticle
            if name == "g" { ejectile = .photon } else {
                guard let n = table.nuclide(named: name), n != projectile else { return nil }
                ejectile = .nuclide(n)
            }
            guard let r = try? Reaction(target: target, projectile: projectile, ejectile: ejectile, table: table) else { return nil }
            if let n = ejectile.nuclide, !pairs.insert([n, r.residual]).inserted || r.residual == projectile { return nil }
            return ExitChannel(reaction: r, qValue: r.qValue, threshold: r.threshold())
        }
    }

    /// The nuclei a beam can meet in a setup: the target nucleus first, then the isotopes in the target and the
    /// other layers, then usual contaminants. Natural isotopes below 0.1 % are left out, unless given explicitly.
    public static func nuclei(target: Nuclide, materials: [StoppingTarget], contaminants: [String] = commonContaminants) -> [(nuclide: Nuclide, inSetup: Bool)] {
        var out: [(nuclide: Nuclide, inSetup: Bool)] = [(target, true)]
        func add(_ n: Nuclide, _ inSetup: Bool) { if !out.contains(where: { $0.nuclide == n }) { out.append((n, inSetup)) } }
        for c in materials.flatMap(\.components) {
            if let a = c.isotopeMassNumber {
                if let n = MassTable.ame2020.nuclide(z: c.z, a: a) { add(n, true) }
            } else {
                for n in MassTable.ame2020.nuclides where n.z == c.z && (Nubase.nubase2020.groundState(z: n.z, a: n.a)?.abundance ?? 0) >= 0.1 { add(n, true) }
            }
        }
        for name in contaminants { if let n = MassTable.ame2020.nuclide(named: name) { add(n, false) } }
        return out
    }

    /// Light nuclei found on almost every target or beam line.
    public static let commonContaminants = ["2H", "7Li", "9Be", "10B", "11B", "12C", "13C", "14N", "15N", "16O", "17O", "18O", "19F", "23Na", "27Al"]
}
