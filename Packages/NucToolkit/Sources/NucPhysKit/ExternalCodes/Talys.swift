import Foundation

/// A TALYS calculation of the cross sections of one beam on one target. TALYS (A. Koning, S. Hilaire, S. Goriely)
/// is not part of the app: this type writes its input file and reads its output.
public struct TalysJob: Hashable, Sendable {
    public var projectile: Nuclide
    public var target: Nuclide
    /// Laboratory energies, keV.
    public var minEnergy: Double, maxEnergy: Double, step: Double

    public enum Failure: Error, Equatable, LocalizedError {
        case projectile, target, energies, noResult(String), unreadable
        public var errorDescription: String? {
            switch self {
            case .projectile: "TALYS takes n, p, d, t, ³He or α as projectile."
            case .target: "TALYS needs a target with A ≥ 5; its statistical model is meant for A above about 12."
            case .energies: "Choose energies between 1 keV and 1 GeV, with at most 500 steps."
            case .noResult(let s): "TALYS wrote no cross section for \(s): the channel is closed at these energies."
            case .unreadable: "The TALYS output could not be read."
            }
        }
    }

    public init(projectile: Nuclide, target: Nuclide, minEnergy: Double, maxEnergy: Double, step: Double) {
        self.projectile = projectile; self.target = target
        self.minEnergy = minEnergy; self.maxEnergy = maxEnergy; self.step = step
    }

    /// TALYS projectile symbol.
    static func symbol(_ n: Nuclide) -> String? {
        switch (n.z, n.a) {
        case (0, 1): "n"
        case (1, 1): "p"
        case (1, 2): "d"
        case (1, 3): "t"
        case (2, 3): "h"
        case (2, 4): "a"
        default: nil
        }
    }

    /// The input file, energies in MeV.
    public func input() throws -> String {
        guard let p = Self.symbol(projectile) else { throw Failure.projectile }
        guard target.a >= 5, target.z >= 3 else { throw Failure.target }
        guard minEnergy >= 1, maxEnergy <= 1e6, maxEnergy >= minEnergy, step > 0,
              (maxEnergy - minEnergy) / step <= 500 else { throw Failure.energies }
        func mev(_ e: Double) -> String { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), e / 1000) }
        // TALYS writes the residual tables only for two or more energies.
        let top = max(maxEnergy, minEnergy + step)
        let energy = "\(mev(minEnergy)) \(mev(top)) \(mev(step))"
        return "projectile \(p)\nelement \(target.symbol.lowercased())\nmass \(target.a)\nenergy \(energy)\n"
    }

    /// Output file with the production cross section of a residual nucleus, summed over its levels.
    public static func residualFile(_ n: Nuclide) -> String { String(format: "rp%03d%03d.tot", n.z, n.a) }

    public struct Table: Hashable, Sendable {
        public let title: String
        /// e.g. "TALYS-2.24"
        public let source: String
        /// Laboratory energy, keV
        public let energies: [Double]
        /// barn
        public let values: [Double]
    }

    /// Reads a TALYS table in YANDF format; the first two columns must be energy in MeV and cross section in mb.
    public static func parse(_ text: String) throws -> Table {
        var title = "", source = "", units: [Substring] = [], e: [Double] = [], v: [Double] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("##") {
                let f = line.dropFirst(2).split(separator: " ")
                if f.first == "[MeV]" { units = f }
            } else if line.hasPrefix("#") {
                let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
                if body.hasPrefix("title:") { title = body.dropFirst(6).trimmingCharacters(in: .whitespaces) }
                if body.hasPrefix("source:") { source = body.dropFirst(7).trimmingCharacters(in: .whitespaces) }
            } else {
                let f = line.split(separator: " ")
                guard f.count >= 2, let x = Double(f[0]), x.isFinite, let y = Double(f[1]), y.isFinite else { continue }
                e.append(x * 1000); v.append(y * 1e-3)
            }
        }
        guard units.count >= 2, units[1] == "[mb]", !e.isEmpty else { throw Failure.unreadable }
        return Table(title: title, source: source, energies: e, values: v)
    }
}
