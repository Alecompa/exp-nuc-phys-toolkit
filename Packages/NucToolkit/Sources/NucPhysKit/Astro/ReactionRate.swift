import Foundation

/// CGS constants for reaction rates.
enum CGS {
    static let avogadro = 6.022_140_76e23
    static let erg = 1.602_176_634e-9          // erg per keV
    static let atomicMassGram = 1.660_539_066_60e-24
    static let hbar = 1.054_571_817e-27        // erg s
    static let barn = 1e-24                     // cm²
}

// MARK: - S factor

/// Astrophysical S factor S(E) = σ(E) E exp(2πη), keV b, as a function of the centre-of-mass energy (keV).
public struct SFactorModel: Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable, CaseIterable {
        case polynomial, table
    }
    public struct Point: Hashable, Sendable, Codable {
        /// keV, centre of mass
        public var energy: Double
        /// keV b
        public var s: Double
        public init(energy: Double, s: Double) { self.energy = energy; self.s = s }
    }

    public var kind: Kind
    /// S(0), keV b
    public var s0: Double
    /// S'(0), b
    public var s1: Double
    /// S''(0), b/keV; the quadratic term is s2 E²/2: S = s0 + s1 E + s2 E²/2
    public var s2: Double
    /// Sorted by energy.
    public var table: [Point]

    public init(kind: Kind = .polynomial, s0: Double = 1, s1: Double = 0, s2: Double = 0, table: [Point] = []) {
        self.kind = kind; self.s0 = s0; self.s1 = s1; self.s2 = s2
        self.table = table.sorted { $0.energy < $1.energy }
    }

    /// S(E), keV b. Tables interpolate linearly in ln S (linearly where S ≤ 0) and are held constant
    /// beyond their ends. A negative S (a background-subtracted point) counts as 0, as in the polynomial.
    public func s(at e: Double) -> Double {
        switch kind {
        case .polynomial:
            return max(0, s0 + s1 * e + 0.5 * s2 * e * e)
        case .table:
            guard let first = table.first, let last = table.last else { return 0 }
            if e <= first.energy { return max(0, first.s) }
            if e >= last.energy { return max(0, last.s) }
            var lo = 0, hi = table.count - 1
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if table[mid].energy <= e { lo = mid } else { hi = mid }
            }
            let a = table[lo], b = table[hi]
            let t = (e - a.energy) / (b.energy - a.energy)
            if a.s > 0, b.s > 0 { return exp(log(a.s) + t * (log(b.s) - log(a.s))) }
            return max(0, a.s + t * (b.s - a.s))
        }
    }

    /// Energy range the model is defined on without extrapolation (nil for a polynomial).
    public var tableRange: ClosedRange<Double>? {
        guard kind == .table, let a = table.first?.energy, let b = table.last?.energy else { return nil }
        return a...b
    }

    public enum ParseError: Error, Equatable, LocalizedError {
        case tooFewPoints(Int)
        case badLine(Int)
        /// The header names a quantity the table cannot take (σ, laboratory energies, a rate).
        case unsupportedColumn(String)
        public var errorDescription: String? {
            switch self {
            case .tooFewPoints(let n): "Need at least 2 points (found \(n))."
            case .badLine(let n): "Line \(n) is not two numbers."
            case .unsupportedColumn(let c): "Column \(c) cannot be used: the table needs S in keV b at centre-of-mass energies in keV."
            }
        }
    }

    /// Parses "E S" rows (keV, keV b): separators comma, semicolon, tab or spaces; '#' starts a comment;
    /// a non-numeric first line is taken as a header, whose names choose the E and S columns when it has more
    /// than these two (E, dE, S, dS). In lines with a semicolon or tab a comma is a decimal comma.
    public static func parseTable(_ text: String) throws -> [Point] {
        var points: [Point] = []
        var columns: TableColumns?
        var seenContent = false
        for (i, raw) in text.split(whereSeparator: \.isNewline).enumerated() {
            let line = (raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "")
                .trimmingCharacters(in: .whitespaces)
            // Column units, in the header or in a commented header such as "# E (MeV)  S (MeV b)".
            if points.isEmpty, let unit = wrongUnit(String(raw), commented: line.isEmpty) { throw ParseError.unsupportedColumn(unit) }
            guard line.contains(where: { !",;\t ".contains($0) }) else { continue }
            let isFirst = !seenContent
            seenContent = true
            // "100,5 1,2": decimal commas, or three or four columns? Never guess.
            guard !hasAmbiguousCommas(line) else { throw ParseError.badLine(i + 1) }
            if let row = columns?.row(line) ?? (columns == nil ? plainRow(line) : nil) {
                points.append(row)
            } else if isFirst {
                columns = try TableColumns(header: line)
            } else {
                throw ParseError.badLine(i + 1)
            }
        }
        guard points.count >= 2 else { throw ParseError.tooFewPoints(points.count) }
        return points.sorted { $0.energy < $1.energy }
    }

    /// An energy unit other than keV in a header; in a comment only when it stands in brackets, like a column unit.
    private static func wrongUnit(_ line: String, commented: Bool) -> String? {
        let pattern = commented ? #"[(\[]\s*[MG]?eV(?![A-Za-z])"# : #"(?<![A-Za-z])[MG]?eV(?![A-Za-z])"#
        return line.range(of: pattern, options: [.regularExpression, .caseInsensitive])
            .map { line[$0].trimmingCharacters(in: CharacterSet(charactersIn: "([ ")) }
    }

    /// A line without semicolon or tab that has both spaces and a comma between two digits.
    private static func hasAmbiguousCommas(_ line: String) -> Bool {
        !line.contains(";") && !line.contains("\t") && line.contains(" ")
            && line.range(of: #"[0-9],[0-9]"#, options: .regularExpression) != nil
    }

    /// The first two numbers of a line.
    private static func plainRow(_ line: String) -> Point? {
        let decimalComma = line.contains(";") || line.contains("\t")
        let fields = line.split(whereSeparator: { (decimalComma ? ";\t " : ",;\t ").contains($0) })
            .map { number(String($0), decimalComma: decimalComma) }
        guard fields.count >= 2, let e = fields[0], let s = fields[1] else { return nil }
        return e.isFinite && s.isFinite ? Point(energy: e, s: s) : nil
    }

    private static func number(_ field: String, decimalComma: Bool) -> Double? {
        guard decimalComma else { return Double(field) }
        // "100,<tab>1.5": the comma ends the field, it is not a decimal comma.
        let f = field.hasSuffix(",") ? String(field.dropLast()) : field
        return Double(f.replacingOccurrences(of: ",", with: "."))
    }

    /// The columns of E and S named by a header, when they are not simply the first two.
    private struct TableColumns {
        /// nil: columns separated by spaces.
        let separator: Character?
        let energy: Int, s: Int

        /// nil when the first two columns are to be read.
        init?(header: String) throws {
            separator = [";", "\t", ","].first { header.contains($0) }
            // Units and arguments in brackets are no names of their own: "E (keV)", "S(E) [keV b]"; "(lab)" is kept.
            var text = header
            while let r = text.range(of: #"[(\[][^)\]]*[)\]]"#, options: .regularExpression) {
                text.replaceSubrange(r, with: text[r].lowercased().contains("lab") ? "_lab" : "")
            }
            let names = Self.cells(text, separator)
            func named(_ name: String, _ letter: Character, _ words: [String]) -> Bool {
                let n = name.lowercased()
                return words.contains { n.hasPrefix($0) } || (n.first == letter && !(n.dropFirst().first?.isLetter ?? false))
            }
            let energies = names.indices.filter { named(names[$0], "e", ["energy", "ecm", "elab"]) }
            let sFactors = names.indices.filter { named(names[$0], "s", ["sfac"]) }
            if sFactors.isEmpty, let other = names.first(where: { n in
                ["sig", "σ", "xs", "cross", "t9", "rate"].contains { n.lowercased().hasPrefix($0) }
            }) { throw ParseError.unsupportedColumn(other) }
            let cm = energies.first { !names[$0].lowercased().contains("lab") }
            if cm == nil, let lab = energies.first { throw ParseError.unsupportedColumn(names[lab]) }
            guard let cm, let sColumn = sFactors.first, (cm, sColumn) != (0, 1) else { return nil }
            energy = cm; s = sColumn
        }

        func row(_ line: String) -> Point? {
            let f = Self.cells(line, separator)
            guard f.indices.contains(energy), f.indices.contains(s),
                  let e = number(f[energy], decimalComma: separator != "," && separator != nil),
                  let v = number(f[s], decimalComma: separator != "," && separator != nil) else { return nil }
            return e.isFinite && v.isFinite ? Point(energy: e, s: v) : nil
        }

        /// Cells of a line, empty ones included (a missing dE keeps its place); separators in quotes do not count.
        private static func cells(_ line: String, _ separator: Character?) -> [String] {
            guard let separator else { return line.split(separator: " ").map(String.init) }
            var out: [String] = [], cell = "", quoted = false
            for c in line {
                if c == "\"" { quoted.toggle() } else if c == separator, !quoted { out.append(cell); cell = "" } else { cell.append(c) }
            }
            return (out + [cell]).map { $0.trimmingCharacters(in: .whitespaces) }
        }
    }

    /// Two-column text of the table (keV, keV b).
    public var tableText: String {
        table.map { "\(Self.fmt($0.energy)), \(Self.fmt($0.s))" }.joined(separator: "\n")
    }

    private static func fmt(_ x: Double) -> String { String(format: "%.6g", x) }
}

extension ChargedChannel {
    /// σ(E) = S(E)/E · exp(−2πη), barn, for S in keV b and E in keV.
    public func crossSection(sFactor s: Double, energy e: Double) -> Double {
        s / e * gamowFactor(e)
    }

    /// S(E) = σ E exp(2πη), keV b.
    public func sFactor(crossSection sigma: Double, energy e: Double) -> Double {
        sigma * e * exp(2 * .pi * sommerfeld(e))
    }

    /// Electron-screening enhancement f = exp(πη U_e/E) (Assenbaum, Langanke & Rolfs), U_e in eV.
    public func screeningFactor(energy e: Double, potential ue: Double) -> Double {
        exp(.pi * sommerfeld(e) * ue / 1000 / e)
    }
}

// MARK: - Narrow resonances

/// A narrow resonance: energy (keV, centre of mass) and strength ωγ (eV).
public struct NarrowResonance: Hashable, Sendable, Codable, Identifiable {
    public var id: UUID
    public var energy: Double
    public var strength: Double

    public init(id: UUID = UUID(), energy: Double, strength: Double) {
        self.id = id; self.energy = energy; self.strength = strength
    }

    /// ω = (2J+1)/((2j₁+1)(2j₂+1)) (× (1+δ₁₂) for identical particles, not included).
    public static func spinFactor(j: Double, j1: Double, j2: Double) -> Double {
        (2 * j + 1) / ((2 * j1 + 1) * (2 * j2 + 1))
    }

    /// ωγ = ω Γ_a Γ_b / Γ (any common width unit).
    public static func strength(omega: Double, gammaA: Double, gammaB: Double, total: Double) -> Double {
        total > 0 ? omega * gammaA * gammaB / total : 0
    }
}

extension ChargedChannel {
    /// λ²/2 with λ the centre-of-mass de Broglie wavelength h/p at `e` keV, cm².
    public func deBroglieHalfSquared(energy e: Double) -> Double {
        let lambdaFm = 2 * .pi * PhysicalConstants.hbarC / (2 * reducedMassEnergy * e).squareRoot()
        return pow(lambdaFm * 1e-13, 2) / 2
    }

    /// Maximum thick-target yield (reactions per projectile) of a narrow resonance:
    /// Y = (λ²/2) · (m₁+m₂)/m₂ · ωγ/ε_eff, with ε_eff the laboratory stopping cross section per active
    /// nucleus (eV cm²) at the resonance energy, ωγ in eV.
    public func thickTargetYield(resonanceEnergy e: Double, strength: Double, effectiveStopping eps: Double) -> Double {
        deBroglieHalfSquared(energy: e) * (m1 + m2) / m2 * strength / eps
    }

    /// ωγ (eV) from a measured maximum thick-target yield; inverse of `thickTargetYield`.
    public func resonanceStrength(resonanceEnergy e: Double, yield y: Double, effectiveStopping eps: Double) -> Double {
        y * eps / (deBroglieHalfSquared(energy: e) * (m1 + m2) / m2)
    }

    /// N_A⟨σv⟩ of a narrow resonance, cm³ mol⁻¹ s⁻¹:
    /// N_A (2π/(μkT))^{3/2} ħ² ωγ exp(−E_R/kT).
    public func narrowResonanceRate(_ r: NarrowResonance, t9: Double) -> Double {
        let kT = Self.kT(t9) * CGS.erg
        let mu = reducedMass * CGS.atomicMassGram
        let wg = r.strength * 1e-3 * CGS.erg
        let arg = r.energy / Self.kT(t9)
        guard arg < 700 else { return 0 }
        return CGS.avogadro * pow(2 * .pi / (mu * kT), 1.5) * CGS.hbar * CGS.hbar * wg * exp(-arg)
    }
}

// MARK: - Non-resonant rate

extension ChargedChannel {
    /// N_A⟨σv⟩ (cm³ mol⁻¹ s⁻¹) from an S factor by numerical integration:
    /// N_A √(8/(πμ)) (kT)^{−3/2} ∫ S(E) exp(−2πη − E/kT) dE, Simpson's rule in ln E.
    /// The integral starts at `threshold` (keV, c.m.; 0 for an exothermic reaction): below it there is no reaction,
    /// whatever S the model extrapolates. A table is integrated from node to node, since S is smooth only between its
    /// points: a uniform grid can step over a resonance.
    public func rate(sFactor model: SFactorModel, t9: Double, threshold: Double = 0, points: Int = 2000) -> Double {
        let kT = Self.kT(t9)
        let w = gamowWindow(t9: t9)
        let lo = max(w.peak / 200, 1e-6, threshold)
        let hi = max(w.peak + 12 * w.width, w.peak + 60 * kT, threshold + 60 * kT)
        let nodes = model.kind == .table ? model.table.map(\.energy).filter { $0 > lo && $0 < hi } : []
        let edges = ([lo] + nodes + [hi]).map { log($0) }
        let span = edges[edges.count - 1] - edges[0]
        let sqrtEG = gamowEnergy.squareRoot()
        var integral = 0.0                                        // keV² b
        for (a, b) in zip(edges, edges.dropFirst()) where b > a {
            let m = max(4, Int((Double(points) * (b - a) / span).rounded(.up))), n = m % 2 == 0 ? m : m + 1
            let h = (b - a) / Double(n)
            var sum = 0.0
            for i in 0...n {
                let e = exp(a + Double(i) * h)
                let x = -sqrtEG / e.squareRoot() - e / kT
                let fx = x < -700 ? 0 : model.s(at: e) * exp(x) * e       // dE = E d(ln E)
                let wgt: Double = (i == 0 || i == n) ? 1 : (i % 2 == 1 ? 4 : 2)
                sum += wgt * fx
            }
            integral += sum * h / 3
        }
        let mu = reducedMass * CGS.atomicMassGram
        let kTerg = kT * CGS.erg
        return CGS.avogadro * (8 / (.pi * mu)).squareRoot() * pow(kTerg, -1.5)
            * integral * CGS.erg * CGS.erg * CGS.barn
    }

    /// The standard temperature grid of rate tables (REACLIB/STARLIB-like), GK.
    public static let rateGrid: [Double] = [0.001, 0.002, 0.003, 0.004, 0.005, 0.006, 0.007, 0.008, 0.009,
        0.01, 0.011, 0.012, 0.013, 0.014, 0.015, 0.016, 0.018, 0.02, 0.025, 0.03, 0.04, 0.05, 0.06, 0.07,
        0.08, 0.09, 0.1, 0.11, 0.12, 0.13, 0.14, 0.15, 0.16, 0.18, 0.2, 0.25, 0.3, 0.35, 0.4, 0.45, 0.5,
        0.6, 0.7, 0.8, 0.9, 1, 1.25, 1.5, 1.75, 2, 2.5, 3, 3.5, 4, 5, 6, 7, 8, 9, 10]
}

// MARK: - Rutherford scattering

/// Elastic Coulomb (Rutherford) scattering of the projectile on the target, relativistic kinematics.
/// Identical nuclei follow Mott's formula, which counts either of the two particles in the detector.
public struct RutherfordScattering: Sendable {
    public let kinematics: TwoBodyKinematics
    public let z1: Int, z2: Int
    /// Projectile and target are the same nuclide in its ground state (Mott scattering).
    public let isIdentical: Bool
    /// Weight (−1)^{2I} 2/(2I+1) of the interference term, I the ground-state spin; 0 when I is unknown.
    private let interference: Double
    /// Sommerfeld parameter η = Z²e²/(ħv).
    private let eta: Double

    public init(projectile: Nuclide, target: Nuclide, beamEnergy: Double) {
        z1 = projectile.z; z2 = target.z
        isIdentical = projectile.z == target.z && projectile.a == target.a
        kinematics = TwoBodyKinematics(m1: projectile.kinematicMass, m2: target.kinematicMass,
                                       m3: projectile.kinematicMass, m4: target.kinematicMass, beamEnergy: beamEnergy)
        let spin = isIdentical ? Nubase.nubase2020.groundState(z: projectile.z, a: projectile.a)?.spin : nil
        interference = spin.map { (Int(2 * $0) % 2 == 0 ? 1 : -1) * 2 / (2 * $0 + 1) } ?? 0
        eta = ChargedChannel(projectile: projectile, target: target).sommerfeld(kinematics.centerOfMassEnergy)
    }

    public struct Point: Hashable, Sendable {
        public let thetaCM: Double
        public let energy: Double
        /// b/sr
        public let crossSectionCM: Double
        /// b/sr
        public let crossSectionLab: Double
    }

    /// dσ/dΩ in the centre of mass, b/sr: (Z₁Z₂e²/(4E))² / sin⁴(θ/2). Identical nuclei of spin I (Mott):
    /// (Z²e²/(4E))² [sin⁻⁴(θ/2) + cos⁻⁴(θ/2) + (−1)^{2I} 2/(2I+1) cos(η ln tan²(θ/2)) / (sin²(θ/2) cos²(θ/2))].
    public func crossSectionCM(thetaCM: Double) -> Double {
        let a = Double(z1 * z2) * PhysicalConstants.coulombConstant / (4 * kinematics.centerOfMassEnergy)  // fm
        guard isIdentical else { return a * a / pow(sin(thetaCM / 2), 4) * 1e-2 }
        let s2 = pow(sin(thetaCM / 2), 2), c2 = pow(cos(thetaCM / 2), 2)
        let sum = 1 / (s2 * s2) + 1 / (c2 * c2) + interference * cos(eta * log(s2 / c2)) / (s2 * c2)
        return a * a * sum * 1e-2
    }

    /// The scattered projectile at laboratory angle `theta` (radians); two solutions when it is heavier
    /// than the target.
    public func at(labAngle theta: Double) -> [Point] {
        // Equal masses give a degenerate second branch at θ* = π with zero energy.
        kinematics.solutions(labAngle: theta).filter { $0.ejectileEnergy > 1e-6 * kinematics.beamEnergy }.map { s in
            let cm = crossSectionCM(thetaCM: s.thetaCM)
            return Point(thetaCM: s.thetaCM, energy: s.ejectileEnergy, crossSectionCM: cm, crossSectionLab: cm * s.jacobian)
        }
    }
}

extension ExforTable {
    /// The table can serve as S(E) of the rate: at least two measured values, not upper limits.
    public var isUsableAsSFactor: Bool { points.count >= 2 && qualifier != .upperLimit }
}
