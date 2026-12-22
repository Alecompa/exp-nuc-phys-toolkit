package org.gamow

import org.gamow.core.*
import org.gamow.core.astro.*
import org.gamow.core.exfor.ExforTable
import org.gamow.core.spectra.MeasuredSpectrum
import org.gamow.core.spectra.SpectrumImportException
import org.gamow.core.stopping.*
import org.gamow.ui.ExperimentStore
import org.gamow.ui.RunState
import org.gamow.ui.matchesLetters
import org.gamow.ui.steppedBeam
import java.io.File
import kotlin.math.*
import kotlin.test.*

/** The Kotlin side of the Swift PhysicsRegressionTests; expected values from formulas, tables or conservation laws. */
class PhysicsRegressionTest {
    private fun nuclide(name: String) = MassTable.ame2020.nuclide(named = name)!!
    private fun close(want: Double, got: Double, rel: Double, what: String = "") =
        assertTrue(abs(got / want - 1) < rel, "$what: want $want, got $got")

    @Test fun equalMassElasticHasOneSolutionBelow90Degrees() {
        for (name in listOf("p", "4He", "12C", "16O")) for (i in 1..100) {
            val e = 50.0 * i
            val k = RutherfordScattering(nuclide(name), nuclide(name), e).kinematics
            val s = k.solutions(45.0.radians)
            assertEquals(1, s.size, "$name $e")
            close(e / 2, s[0].ejectileEnergy, 2e-3)                       // T = T₀ cos²θ
            assertTrue(k.solutions(120.0.radians).isEmpty(), "$name $e")
            assertEquals(PI / 2, k.maxEjectileAngle)
            val curve = k.curve(181)
            assertEquals(180, curve.size)
            assertTrue(curve.all { abs(it.ejectileAngle - it.thetaCM / 2) < 2e-3 })
        }
    }

    @Test fun everyIsomerIsFoundByItsOwnLabel() {
        val n = Nubase.nubase2020
        for (s in n.states) assertEquals(s.id, n.state(s.plainLabel)?.id, s.plainLabel)
        assertEquals("55Mn", n.state("55mn")?.plainLabel)
        assertEquals("60Ni", n.state("60ni")?.plainLabel)
        assertEquals(1.5, n.groundState(3, 7)?.spin)
        assertNull(n.groundState(3, 10)?.spin)                            // (1-,2-)
    }

    /** Mean atomic mass × atoms per molecule is the molar mass. */
    @Test fun libraryGasesHaveTheirMolecularSize() {
        val molar = mapOf("Methane (ICRU-197)" to 16.043, "Carbon Dioxide (ICRU-134)" to 44.010, "Ethylene (ICRU-155)" to 28.054,
            "Ethane (ICRU-424)" to 30.070, "Butane, n-Butane (ICRU-340)" to 58.124, "1-3 Butadiene (ICRU-334)" to 54.092,
            "Freon-C-318 (ICRU-455)" to 200.03, "Air, Dry (ICRU-104)" to 28.96,
            "Tissue-Eq. Gas Methane Based (ICRU-263)" to 0.644 * 16.043 + 0.324 * 44.010 + 0.032 * 28.013,
            "P-10 Gas" to (0.90 * 39.948 + 0.02 * 16.043) / 0.92)
        for ((name, m) in molar) {
            val t = StoppingTarget.compound(SRIMData.shared.compounds.first { it.gas && it.name == name })
            close(m, GasTarget.defaultAtomsPerMolecule(t) * t.meanMass, 2e-3, name)
        }
    }

    @Test fun heavyHalogensAreSolidTargets() {
        for ((z, rho) in listOf(35 to 3.199, 53 to 4.9373, 85 to 10.0)) {
            val t = StoppingTarget.element(z)
            assertFalse(t.isGas); assertEquals(rho, t.density, 1e-9)
        }
        assertTrue(StoppingTarget.element(17).isGas)
    }

    /** LunaSRIM with fine steps: 400 keV p stopping in C lose 396 keV with a mean of 219 keV, whatever the thickness. */
    @Test fun thickLayerLosesTheWholeEnergy() {
        val calc = StoppingCalculator(StoppingIon(nuclide("p")), StoppingTarget.element(6))
        for (thickness in listOf(1e7, 5e7, 1e9)) {
            val r = calc.energyLoss(400.0, thickness)
            assertTrue(r.stopped)
            assertEquals(396.0, r.energyLoss, 1.0); assertEquals(219.0, r.meanEnergy, 1.5)
            assertEquals(r.energyLoss, r.electronicLoss + r.nuclearLoss, 1e-3)
        }
    }

    /** At 90° c.m.: [4 + 4 + (−1)^{2I} 8/(2I+1)] / 4 times Rutherford. */
    @Test fun identicalNucleiScatterAfterMott() {
        for ((name, want) in listOf("12C" to 4.0, "4He" to 4.0, "p" to 1.0, "d" to 8.0 / 3)) {
            val r = RutherfordScattering(nuclide(name), nuclide(name), 1000.0)
            val a = r.z1.toDouble().pow(2) * 1439.964 / (4 * r.kinematics.centerOfMassEnergy)
            close(want, r.crossSectionCM(PI / 2) / (4 * a * a * 1e-2), 1e-4, name)
        }
        assertFalse(RutherfordScattering(nuclide("12C"), nuclide("13C"), 1000.0).isIdentical)
    }

    private fun rows(text: String) = SFactorModel.parseTable(text).map { it.energy to it.s }

    @Test fun sFactorTables() {
        assertEquals(listOf(100.0 to 1.5, 200.0 to 2.0), rows("# data from X\nE S\n100 1.5\n200 2.0"))
        assertEquals(listOf(100.0 to 1.5, 200.0 to 2.5), rows("# EXFOR X\nE_cm_keV,dE_cm_keV,S_keVb,dS_keVb\n100,2,1.5,0.1\n200,,2.5,\n"))
        assertEquals(listOf(100.0 to 1.5, 200.0 to 2.5), rows("E (keV) dE (keV) S (keV b) dS\n100 1 1.5 0.1\n200 1 2.5 0.1"))
        for (h in listOf("E_cm_keV,dE_cm_keV,sigma_b,dsigma_b", "E_lab_keV,dE_lab_keV,S_keVb,dS_keVb", "T9,nonresonant,resonant,total"))
            assertFailsWith<SFactorParseException.UnsupportedColumn>(h) { rows("# x\n$h\n1,2,3,4\n2,3,4,5") }
        assertEquals(listOf(100.0 to 1.5, 200.0 to 2.5), rows("100;1,5\n200;2,5"))
        assertEquals(listOf(100.5 to 1.2e-3, 200.5 to 1.6), rows("E;S\n100,5;1,2e-3\n200,5;1,6"))
        assertEquals(listOf(100.0 to 1.5, 200.0 to 2.5), rows("100,\t1.5\n200, 2.5"))
        assertFailsWith<SFactorParseException.BadLine> { rows("100,5 1,2\n200,5 1,3") }
    }

    @Test fun upperLimitsAreNoSFactor() {
        val points = listOf(100.0, 200.0).map { ExforTable.Point(it, null, 1.0, null) }
        fun table(q: ExforTable.Qualifier) = ExforTable(ExforTable.Quantity.S_FACTOR, ExforTable.Frame.CM, q, points, 0)
        assertTrue(table(ExforTable.Qualifier.VALUE).isUsableAsSFactor)
        assertFalse(table(ExforTable.Qualifier.UPPER_LIMIT).isUsableAsSFactor)
    }

    @Test fun spectrumFiles() {
        val fit = "\$ENER_FIT:\n0.5 0.25\n"; val mca = "\$MCA_CAL:\n3\n0.5 0.25 1E-07 keV\n"; val data = "\$DATA:\n0 1\n4\n5\n"
        for (text in listOf(fit + mca + data, mca + fit + data))
            assertEquals(2006.9, MeasuredSpectrum.read(text.encodeToByteArray(), "a.spe").fileCalibration!!.energy(8000.0), 1e-6)
        for (sep in listOf(";", "\t")) {
            val s = MeasuredSpectrum.read("100,0${sep}23\n100,5${sep}24\n101,0${sep}25".encodeToByteArray(), "a.csv")
            assertEquals(listOf(23.0, 24.0, 25.0), s.counts)
            assertEquals(listOf(100.0, 0.5), s.fileCalibration?.coefficients)
        }
    }

    // Interface bugs with logic outside the composables.

    @Test fun nuclideSearchAcceptsBothIsomerOrders() {
        assertTrue(matchesLetters("mal", "26", "al", "aluminium", 1))
        assertTrue(matchesLetters("alm", "26", "al", "aluminium", 1))
        assertFalse(matchesLetters("mal", "26", "al", "aluminium", 0))
        assertFalse(matchesLetters("mo", "", "o", "oxygen", 1))
    }

    @Test fun materialChangeKeepsArealThickness() {
        val c = StoppingTarget.element(6)
        val ta2o5 = StoppingTarget.formula(ChemicalFormula.parse("Ta2O5"), 8.2)
        val a = 10e-6 / c.density * 1e8                                   // 10 µg/cm² in Å
        assertEquals(10e-6, RunState.convertThickness(a, c, ta2o5, ThicknessUnit.MICROGRAM_CM2) * 1e-8 * 8.2, 1e-15)
        assertEquals(a, RunState.convertThickness(a, c, ta2o5, ThicknessUnit.NANOMETRE), 1e-6)
    }

    @Test fun beamStepsToTheNextGridPoint() {
        assertEquals(100.0, steppedBeam(149.0, 100.0, up = false)); assertEquals(1500.0, steppedBeam(1400.0, 500.0, up = true))
        assertEquals(300.0, steppedBeam(400.0, 100.0, up = false)); assertEquals(410.0, steppedBeam(400.0, 10.0, up = true))
        assertEquals(0.0, steppedBeam(49.0, 100.0, up = false)); assertEquals(0.0, steppedBeam(0.0, 100.0, up = false))
    }

    @Test fun placeholderSurvivesPickerAndRestore() {
        val placeholder = RunState.Profile(SFactorModel(s0 = 1.0), emptyList(), 0.0, 99.6, true)
        assertTrue(placeholder.withKind(SFactorModel.Kind.TABLE).withKind(SFactorModel.Kind.POLYNOMIAL).placeholder)
        val setup = ExperimentStore.fromJson(File("../../Shared/sample_ios_experiment.json").readText())!!.setup
        assertFalse(ExperimentStore.restoredProfile(setup, placeholder).placeholder)
        assertTrue(ExperimentStore.restoredProfile(setup + ("sFactorIsPlaceholder" to true), placeholder).placeholder)
        assertFalse(ExperimentStore.restoredProfile(setup - "sFactorIsPlaceholder", placeholder).placeholder)      // older files
    }

    /** Energies in MeV or S in eV b would be off by 1000: refused, not guessed. */
    @Test fun tablesInOtherEnergyUnitsAreRefused() {
        for (t in listOf("E (MeV), S (MeV b)\n0.1, 2\n0.2, 3", "# E [MeV]  S [keV b]\n0.1 2\n0.2 3", "E (keV), S (eV b)\n100, 2\n200, 3"))
            assertFailsWith<SFactorParseException.UnsupportedColumn>(t) { SFactorModel.parseTable(t) }
        for (t in listOf("E (keV), S (keV b)\n100, 2\n200, 3", "# measured with a 3 MeV accelerator\n100 2\n200 3"))
            kotlin.test.assertEquals(listOf(100.0, 200.0), SFactorModel.parseTable(t).map { it.energy })
    }

    /** ⁷Li(p,n), S = 4000 keV b: the rate integral starts at the c.m. threshold (REACLIB: 6.0e-8 at T9 = 0.5). */
    @Test
    fun rateStartsAtTheThreshold() {
        val r = Reaction.parse("7Li(p,n)7Be")
        val c = ChargedChannel.entrance(r)
        val m = SFactorModel(SFactorModel.Kind.TABLE, table = listOf(SFactorModel.Point(1650.0, 4000.0), SFactorModel.Point(2500.0, 4000.0)))
        for ((t9, expected) in listOf(0.5 to 6.0e-8, 1.0 to 8.50, 2.0 to 8.8e4, 5.0 to 1.93e7)) {
            assertEquals(1.0, c.rate(m, t9, threshold = -r.qValue) / expected, 0.01, "T9 = $t9")
        }
    }

    /** Damaged spectra are refused; the first channel of a file keeps its number. */
    @Test
    fun damagedSpectra() {
        for (bad in listOf("1e300 5\n", "3000000000 5\n", "\$DATA:\n0 99999999\n1\n", "\$DATA:\n0 3\n1\nx\n3\n4\n")) {
            assertFailsWith<SpectrumImportException>(bad) { MeasuredSpectrum.read(bad.encodeToByteArray(), "a.txt") }
        }
        assertEquals(listOf(0.0, 0.0, 7.0, 8.0, 9.0), MeasuredSpectrum.read("\$DATA:\n2 4\n7\n8\n9\n".encodeToByteArray(), "a.Spe").counts)
    }
}
