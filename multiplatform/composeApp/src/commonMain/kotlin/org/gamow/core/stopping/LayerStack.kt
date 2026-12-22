package org.gamow.core.stopping

import kotlin.math.max
import kotlin.random.Random

/** One layer of a target stack: a material and its thickness (Å) along the layer normal. */
data class StackLayer(
    val target: StoppingTarget,
    /** Å */
    val thickness: Double,
    val id: String = newLayerId(),
)

private fun newLayerId(): String = Random.nextLong().toULong().toString(16).padStart(16, '0')

/** A beam crossing several layers in turn (window, dead layer, target, backing…). */
object LayerStack {
    /**
     * Energy loss in each layer the beam reaches, in beam order. The mean energy and the energy spread leaving one
     * layer enter the next; the list ends early when the beam stops. The tilt `angle` (degrees to the normal)
     * applies to every layer.
     */
    fun transport(ion: StoppingIon, layers: List<StackLayer>, energy: Double, angle: Double = 0.0, sigmaIn: Double = 0.0,
                  data: SRIMData = SRIMData.shared): List<StoppingCalculator.EnergyLoss> {
        val out = ArrayList<StoppingCalculator.EnergyLoss>()
        var e = energy
        var sigma = sigmaIn
        for (layer in layers) {
            if (!(layer.thickness > 0)) continue
            val r = StoppingCalculator(ion, layer.target, data).energyLoss(e, layer.thickness, angle, sigma)
            out.add(r)
            if (r.stopped) break
            e = r.energyOut
            sigma = r.sigma
        }
        return out
    }
}

/** Gas targets: density from pressure and temperature (ideal gas). */
object GasTarget {
    /** Boltzmann constant, J/K. */
    internal const val BOLTZMANN = 1.380_649e-23

    /** Atoms per cm³ of a gas at `pressure` mbar and `temperature` K with `atomsPerMolecule`. */
    fun atomDensity(pressure: Double, temperature: Double, atomsPerMolecule: Double): Double =
        pressure * 100 / (BOLTZMANN * temperature) * 1e-6 * atomsPerMolecule

    /**
     * Mass density (g/cm³) giving `target` the atom density of the gas, with SRIM's Avogadro constant, so that
     * `target.atomDensity` reproduces p/(kT) exactly.
     */
    fun density(target: StoppingTarget, pressure: Double, temperature: Double, atomsPerMolecule: Double): Double =
        atomDensity(pressure, temperature, atomsPerMolecule) * target.meanMass / 6.022e23

    /**
     * Atoms per molecule: 2 for the diatomic gases H, N, O, F, Cl, Br, I as single elements, 1 for other single
     * elements, the tabulated size of the gases in SRIM's dictionary (which lists atom fractions only), otherwise the
     * sum of the stoichiometries (N₂O → 3).
     */
    fun defaultAtomsPerMolecule(target: StoppingTarget): Double {
        if (target.components.size == 1) {
            val z = target.components[0].z
            val stoich = target.components[0].stoichiometry
            if (stoich > 1 && stoich == roundHalfAway(stoich)) return stoich
            return if (z in setOf(1, 7, 8, 9, 17, 35, 53)) 2.0 else 1.0
        }
        val key = libraryKey(target.name)
        moleculeSizes[key]?.let { if (isLibraryGas(target, key)) return it }
        mixtureSizes.entries.firstOrNull { isLibraryGas(target, it.key) }?.let { return it.value }
        // A noble gas next to other elements is a mixture, not a molecule: no integer formula to recover.
        val isMixture = target.components.any { it.z in setOf(2, 10, 18, 36, 54, 86) }
        val counts = if (isMixture) target.components.map { it.stoichiometry } else target.displayStoichiometries
        return max(1.0, counts.fold(0.0) { s, n -> s + n })
    }

    /** Atoms per molecule of the dictionary gases whose atom fractions reduce to a smaller formula than the molecule's (C₂H₄ → CH₂). */
    private val moleculeSizes = mapOf(
        "acetylene" to 4.0, "ethylene" to 6.0, "ethane" to 8.0, "cyclopropane" to 9.0, "cyclobutane" to 12.0, "butene" to 12.0,
        "butyne" to 10.0, "1-3 butadiene" to 10.0, "iso-butane" to 14.0, "butane, n-butane" to 14.0,
        "1 2 difluoroethane" to 8.0, "1 2 difluoroethene" to 6.0, "ethane hexafluoride" to 8.0, "freon-116" to 8.0, "freon-c-318" to 12.0,
    )

    /**
     * Mean atoms per molecule of the dictionary's gas mixtures. Dry air: N₂, O₂, Ar and CO₂ in the listed atom fractions.
     * P-10: 0.90 Ar + 0.02 CH₄ as listed (atom fractions). Tissue-equivalent gases, by partial pressure: 64.4 % CH₄ or
     * 55 % C₃H₈, with 32.4 % or 39.6 % CO₂ and 3.2 % or 5.4 % N₂.
     */
    private val mixtureSizes = mapOf(
        "air, dry" to 1.991, "p-10 gas" to 1 / 0.92,
        "tissue-eq. gas methane based" to 4.256, "tissue-eq. gas propane based" to 7.346,
    )

    /** Dictionary name without its ICRU number, lower case. */
    private fun libraryKey(name: String): String = name.substringBefore('(').replace('_', ' ').trim().lowercase()

    /** `target` still has the composition of the dictionary gas called `key`. */
    private fun isLibraryGas(target: StoppingTarget, key: String): Boolean {
        val parts = target.components.zip(target.fractions)
        return SRIMData.shared.compounds.any { c ->
            c.gas && c.elements.size == parts.size && libraryKey(c.name) == key &&
                parts.all { (comp, f) -> c.elements.any { it[0].toInt() == comp.z && kotlin.math.abs(it[1] - f) < 2e-3 } }
        }
    }
}
