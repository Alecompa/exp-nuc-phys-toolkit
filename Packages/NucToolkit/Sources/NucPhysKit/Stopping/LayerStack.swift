import Foundation

/// One layer of a target stack: a material and its thickness along the layer normal.
public struct StackLayer: Hashable, Sendable, Codable, Identifiable {
    public var id: UUID
    public var target: StoppingTarget
    /// Å
    public var thickness: Double

    public init(id: UUID = UUID(), target: StoppingTarget, thickness: Double) {
        self.id = id
        self.target = target
        self.thickness = thickness
    }
}

/// A beam crossing several layers in turn (window, dead layer, target, backing…).
public enum LayerStack {
    /// Energy loss in each layer the beam reaches, in beam order. The mean energy and the energy
    /// variance leaving one layer enter the next; the list ends early when the beam stops.
    /// The tilt `angle` (degrees to the normal) applies to every layer.
    public static func transport(ion: StoppingIon, layers: [StackLayer], energy: Double, angle: Double = 0,
                                 sigmaIn: Double = 0, data: SRIMData = .shared) throws -> [StoppingCalculator.EnergyLoss] {
        var out: [StoppingCalculator.EnergyLoss] = []
        var e = energy, sigma = sigmaIn
        for layer in layers where layer.thickness > 0 {
            let r = try StoppingCalculator(ion: ion, target: layer.target, data: data)
                .energyLoss(energy: e, thickness: layer.thickness, angle: angle, sigmaIn: sigma)
            out.append(r)
            if r.stopped { break }
            e = r.energyOut
            sigma = r.sigma
        }
        return out
    }
}

/// Gas targets: density from pressure and temperature (ideal gas).
public enum GasTarget {
    /// Boltzmann constant, J/K.
    static let boltzmann = 1.380_649e-23
    /// Temperature assumed for a gas unless another one is set, K (20 °C).
    public static let defaultTemperature = 293.15

    /// Atoms per cm³ of a gas at `pressure` mbar and `temperature` K with `atomsPerMolecule`.
    public static func atomDensity(pressure: Double, temperature: Double, atomsPerMolecule: Double) -> Double {
        pressure * 100 / (boltzmann * temperature) * 1e-6 * atomsPerMolecule
    }

    /// Mass density (g/cm³) to give `target` the atom density of the gas, with SRIM's Avogadro
    /// constant, so that `target.atomDensity` reproduces p/(kT) exactly.
    public static func density(of target: StoppingTarget, pressure: Double, temperature: Double,
                               atomsPerMolecule: Double) -> Double {
        atomDensity(pressure: pressure, temperature: temperature, atomsPerMolecule: atomsPerMolecule)
            * target.meanMass / 6.022e23
    }

    /// Atoms per molecule: 2 for the diatomic gases H, N, O, F, Cl, Br, I as single elements,
    /// 1 for other single elements, the tabulated size of the gases in SRIM's dictionary (which lists atom
    /// fractions only), otherwise the sum of the stoichiometries (N₂O → 3).
    public static func defaultAtomsPerMolecule(_ target: StoppingTarget) -> Double {
        if target.components.count == 1 {
            let z = target.components[0].z
            let stoich = target.components[0].stoichiometry
            if stoich > 1, stoich == stoich.rounded() { return stoich }
            return [1, 7, 8, 9, 17, 35, 53].contains(z) ? 2 : 1
        }
        let key = libraryKey(target.name)
        if let n = moleculeSizes[key], isLibraryGas(target, key) { return n }
        if let mixture = mixtureSizes.first(where: { isLibraryGas(target, $0.key) }) { return mixture.value }
        // A noble gas next to other elements is a mixture, not a molecule: no integer formula to recover.
        let isMixture = target.components.contains { [2, 10, 18, 36, 54, 86].contains($0.z) }
        let counts = isMixture ? target.components.map(\.stoichiometry) : target.displayStoichiometries
        return max(1, counts.reduce(0, +))
    }

    /// Atoms per molecule of the dictionary gases whose atom fractions reduce to a smaller formula than the
    /// molecule's (C₂H₄ → CH₂).
    private static let moleculeSizes: [String: Double] = [
        "acetylene": 4, "ethylene": 6, "ethane": 8, "cyclopropane": 9, "cyclobutane": 12, "butene": 12,
        "butyne": 10, "1-3 butadiene": 10, "iso-butane": 14, "butane, n-butane": 14,
        "1 2 difluoroethane": 8, "1 2 difluoroethene": 6, "ethane hexafluoride": 8, "freon-116": 8, "freon-c-318": 12,
    ]

    /// Mean atoms per molecule of the dictionary's gas mixtures. Dry air: N₂, O₂, Ar and CO₂ in the listed atom
    /// fractions. P-10: 0.90 Ar + 0.02 CH₄ as listed (atom fractions). Tissue-equivalent gases, by partial
    /// pressure: 64.4 % CH₄ or 55 % C₃H₈, with 32.4 % or 39.6 % CO₂ and 3.2 % or 5.4 % N₂.
    private static let mixtureSizes: [String: Double] = [
        "air, dry": 1.991, "p-10 gas": 1 / 0.92,
        "tissue-eq. gas methane based": 4.256, "tissue-eq. gas propane based": 7.346,
    ]

    /// Dictionary name without its ICRU number, lower case.
    private static func libraryKey(_ name: String) -> String {
        (name.split(separator: "(").first.map(String.init) ?? "").replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// `target` still has the composition of the dictionary gas called `key`.
    private static func isLibraryGas(_ target: StoppingTarget, _ key: String) -> Bool {
        let parts = Array(zip(target.components, target.fractions))
        return SRIMData.shared.compounds.contains { c in
            c.gas && c.elements.count == parts.count && libraryKey(c.name) == key
                && parts.allSatisfy { part in c.elements.contains { Int($0[0]) == part.0.z && abs($0[1] - part.1) < 2e-3 } }
        }
    }
}
