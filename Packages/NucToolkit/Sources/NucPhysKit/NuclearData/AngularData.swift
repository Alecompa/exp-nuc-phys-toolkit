import Foundation

// Measured angular distributions dσ/dΩ: the data used for target characterisation by RBS, elastic scattering and
// nuclear-reaction analysis, and for normalising to a monitor. Two sources: the EXFOR angular tables of
// IAEA-NDS/exfortables_py (same pinned commit as the cross-section index; Tools/build_angular_index.py), and R33
// files, the exchange format of IBANDL, which the user downloads from the IBANDL web page and imports.

// MARK: - Index

/// One measured set of angular distributions (EXFOR subentry and pointer) with its incident energies.
public struct AngularMeasurement: Hashable, Sendable, Identifiable {
    /// "p/Al-27/p-el"
    public let directory: String
    /// "Al-27_p-el_Al-27"
    let prefix: String
    /// "E.Rauhala-O0880-002-0-1989"
    let tail: String
    /// Energies as written in the file names, eV ("1.000e+06"); "-" when only the file header has it.
    let energyLabels: [String]

    public let projectile: String, target: String, outgoing: String
    /// Final level of the residual, nil when the directory does not name one.
    public let level: Int?
    public let author: String, entry: String, subentry: String, year: Int

    public var id: String { directory + "/" + prefix + "|" + tail }
    public var channel: ExforChannel { ExforChannel(projectile: projectile, target: target, outgoing: outgoing) }
    public var exforURL: URL { URL(string: "https://nds.iaea.org/EXFOR/\(entry)")! }

    /// One file: one incident energy.
    public struct File: Hashable, Sendable, Identifiable {
        public let path: String
        /// keV (laboratory); nil when only the file header has it.
        public let energy: Double?
        public var id: String { path }
    }

    public var files: [File] {
        energyLabels.map { e in
            e == "-" ? File(path: "\(directory)/angle/\(prefix)_\(tail).txt", energy: nil)
                : File(path: "\(directory)/angle/\(prefix)_E\(e)_\(tail).txt", energy: Double(e).map { $0 / 1000 })
        }
    }

    /// Lowest and highest incident energy, keV.
    public var energyRange: ClosedRange<Double>? {
        let e = energyLabels.compactMap(Double.init).map { $0 / 1000 }
        guard let lo = e.min(), let hi = e.max() else { return nil }
        return lo...hi
    }

    init?(directory: String, line: Substring) {
        let f = line.split(separator: "|", omittingEmptySubsequences: false)
        let d = directory.split(separator: "/").map(String.init)
        guard f.count == 3, d.count == 3, d[2].hasPrefix(d[0] + "-") else { return nil }
        let t = f[1].split(separator: "-", omittingEmptySubsequences: false)
        guard t.count >= 5, let y = Int(t[t.count - 1]) else { return nil }
        self.directory = directory
        prefix = String(f[0]); tail = String(f[1])
        energyLabels = f[2].split(separator: " ").map(String.init)
        projectile = d[0]; target = d[1]
        let (base, lvl) = ExforDataset.splitLevel(String(d[2].dropFirst(d[0].count + 1)))
        outgoing = base; level = lvl
        year = y
        subentry = String(t[t.count - 3]); entry = String(t[t.count - 4])
        author = t[..<(t.count - 4)].joined(separator: "-")
    }
}

/// Index of the EXFOR angular distributions for p, d, t, ³He and α beams.
public struct AngularIndex: Sendable {
    public let commit: String
    private let byTarget: [String: [(directory: String, lines: [Substring])]]
    /// Number of measurements.
    public let count: Int

    public init(text: String) throws {
        let lines = text.split(whereSeparator: \.isNewline)
        guard let h = lines.first, h.hasPrefix("#exfortables_py-angle ") else { throw ExforIndex.Failure.unreadable }
        commit = h.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        var map: [String: [(directory: String, lines: [Substring])]] = [:]
        var n = 0, i = 1
        while i < lines.count {
            let dir = String(lines[i].dropFirst())
            var j = i + 1
            while j < lines.count, !lines[j].hasPrefix("@") { j += 1 }
            let parts = dir.split(separator: "/")
            if lines[i].hasPrefix("@"), parts.count == 3 {
                map[String(parts[1]), default: []].append((dir, Array(lines[(i + 1)..<j])))
                n += j - i - 1
            }
            i = j
        }
        byTarget = map; count = n
    }

    public static let bundled: AngularIndex = {
        if let url = Bundle.module.url(forResource: "exfor_angle_index", withExtension: "deflate"),
           let data = try? Data(contentsOf: url),
           let raw = try? (data as NSData).decompressed(using: .zlib) as Data,
           let index = try? AngularIndex(text: String(decoding: raw, as: UTF8.self)) { return index }
        return try! AngularIndex(text: "#exfortables_py-angle unavailable -\n")
    }()

    /// Measurements on a target, newest first.
    public func measurements(target: Nuclide) -> [AngularMeasurement] {
        (byTarget[ExforIndex.name(target)] ?? []).flatMap { g in
            g.lines.compactMap { AngularMeasurement(directory: g.directory, line: $0) }
        }.sorted { $0.year != $1.year ? $0.year > $1.year : $0.id < $1.id }
    }

    /// Measurements for a two-body reaction, all final states.
    public func measurements(for r: Reaction) -> [AngularMeasurement] {
        let p = ExforChannel.projectileCode(r.projectile), out = Set(ExforChannel.outgoingCodes(r))
        return measurements(target: r.target).filter { $0.projectile == p && out.contains($0.outgoing) }
    }

    /// Elastic-scattering measurements of a beam on a target.
    public func elastic(projectile: Nuclide, target: Nuclide) -> [AngularMeasurement] {
        let p = ExforChannel.projectileCode(projectile)
        return measurements(target: target).filter { $0.projectile == p && $0.outgoing == "el" }
    }
}

// MARK: - Table

/// One angular distribution at one energy.
public struct AngularTable: Hashable, Sendable {
    public struct Point: Hashable, Sendable {
        /// Degrees, in the table's angle frame.
        public var angle: Double
        /// b/sr (or a ratio to Rutherford), in the table's data frame.
        public var value: Double
        public var uncertainty: Double?
    }
    public let angleFrame: ExforTable.Frame
    public let valueFrame: ExforTable.Frame
    public let isRatioToRutherford: Bool
    /// Incident laboratory energy, keV.
    public let energy: Double?
    /// Excitation energy of the final level, keV.
    public let levelEnergy: Double?
    public let points: [Point]
    public let title: String, firstAuthor: String, year: String, reference: String, entryID: String

    /// Parses an exfortables_py angular table.
    public static func parse(_ text: String) throws -> AngularTable {
        var meta: [String: String] = [:]
        var scale: Double?, uncScale = 1.0, ratio = false
        var frames = (angle: ExforTable.Frame.lab, value: ExforTable.Frame.lab)
        var points: [Point] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
                if body.hasPrefix("Angle_") {
                    let c = body.split(separator: " ").map(String.init)
                    guard c.count >= 4 else { throw ExforTable.ParseError.noColumns }
                    guard unit(c[0]) == "DEGREES" else { throw ExforTable.ParseError.unsupportedUnit(unit(c[0])) }
                    frames = (c[0].hasPrefix("Angle_cm") ? .cm : .lab, c[2].hasPrefix("data_cm") ? .cm : .lab)
                    (scale, ratio) = try dataUnit(unit(c[2]))
                    uncScale = try dataUnit(unit(c[3])).0
                } else if let k = body.firstIndex(of: ":") {
                    let key = body[..<k].trimmingCharacters(in: .whitespaces)
                    if meta[key] == nil { meta[key] = body[body.index(after: k)...].trimmingCharacters(in: .whitespaces) }
                }
                continue
            }
            guard let scale else { continue }
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map { Double($0).flatMap { $0.isFinite ? $0 : nil } }
            guard f.count >= 4, let a = f[0], let y = f[2], a.isFinite, y.isFinite else { continue }
            points.append(Point(angle: a, value: y * scale,
                                uncertainty: f[3].flatMap { $0.isFinite && $0 > 0 ? $0 * uncScale : nil }))
        }
        guard scale != nil else { throw ExforTable.ParseError.noColumns }
        guard !points.isEmpty else { throw ExforTable.ParseError.noData }
        return AngularTable(angleFrame: frames.angle, valueFrame: frames.value, isRatioToRutherford: ratio,
                            energy: meta["Incident energy"].flatMap(energy), levelEnergy: meta["Level energy"].flatMap(energy),
                            points: points.sorted { $0.angle < $1.angle }, title: meta["Title"] ?? "",
                            firstAuthor: meta["First author"] ?? "", year: meta["Year"] ?? "",
                            reference: meta["Reference"] ?? "", entryID: meta["Entry id"] ?? "")
    }

    private static func unit(_ column: String) -> String {
        guard let o = column.firstIndex(of: "("), let c = column.lastIndex(of: ")"), o < c else { return "" }
        return column[column.index(after: o)..<c].uppercased()
    }

    /// "1.0000e+00 MeV" → keV
    private static func energy(_ s: String) -> Double? {
        let p = s.split(separator: " ")
        guard let v = p.first.flatMap({ Double($0) }), let k = try? ExforTable.energyUnit(p.count > 1 ? String(p[1]) : "MeV")
        else { return nil }
        return v * k
    }

    /// b/sr per unit; ratios to Rutherford are dimensionless.
    private static func dataUnit(_ u: String) throws -> (Double, Bool) {
        if u == "NO-DIM" || u == "RATIO" { return (1, true) }
        guard u.hasSuffix("/SR") else { throw ExforTable.ParseError.unsupportedUnit(u) }
        let (q, k) = try ExforTable.dataUnit(String(u.dropLast(3)))
        guard q == .crossSection else { throw ExforTable.ParseError.unsupportedUnit(u) }
        return (k, false)
    }

    /// The value nearest to `angle` (degrees) when it lies within `tolerance`.
    public func value(near angle: Double, tolerance: Double) -> Point? {
        points.min { abs($0.angle - angle) < abs($1.angle - angle) }.flatMap { abs($0.angle - angle) <= tolerance ? $0 : nil }
    }
}

// MARK: - R33 (IBANDL)

/// An R33 file: an excitation function dσ/dΩ(E) at one laboratory angle, as distributed by IBANDL.
public struct R33File: Hashable, Sendable {
    public struct Point: Hashable, Sendable {
        /// Laboratory energy, keV
        public var energy: Double
        /// mb/sr in the laboratory, or the ratio to Rutherford
        public var value: Double
        public var uncertainty: Double?
    }
    public enum Unit: Hashable, Sendable { case millibarnPerSteradian, ratioToRutherford }

    public let reaction: String
    public let source: String
    /// Degrees, laboratory
    public let angle: Double
    public let unit: Unit
    public let points: [Point]
    public let comment: String

    public enum Failure: Error, Equatable, LocalizedError {
        case noData, noAngle, unsupportedUnit(String)
        public var errorDescription: String? {
            switch self {
            case .noData: "This is not an R33 file, or it has no data points."
            case .noAngle: "The R33 file gives no detector angle (Theta)."
            case .unsupportedUnit(let u): "R33 unit “\(u)” is not supported (only mb and rr)."
            }
        }
    }

    /// Parses an R33 file. Energies are keV and σ is in mb/sr (`Units: mb`) or relative to Rutherford (`rr`), each
    /// multiplied by the file's `Enfactors` and `Sigfactors`.
    public static func parse(_ text: String) throws -> R33File {
        var head: [String: String] = [:]
        var comment: [String] = [], points: [Point] = []
        var inData = false, inComment = false
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if inData {
                if line.lowercased().hasPrefix("enddata") { break }
                let f = line.split(whereSeparator: { " \t,;".contains($0) }).map { Double($0).flatMap { $0.isFinite ? $0 : nil } }
                guard f.count >= 3, let e = f[0], let s = f[2] else { continue }
                points.append(Point(energy: e, value: s, uncertainty: f.count > 3 ? f[3].flatMap { $0 > 0 ? $0 : nil } : nil))
                continue
            }
            if line.isEmpty { inComment = false; continue }
            if let k = line.firstIndex(of: ":"), !line[..<k].contains(" ") {
                let key = line[..<k].lowercased()
                let value = line[line.index(after: k)...].trimmingCharacters(in: .whitespaces)
                if key == "data" || key == "nvalues" { inData = true; continue }
                inComment = key == "comment"
                if inComment { comment.append(value) } else { head[key] = value }
            } else if inComment { comment.append(line) }
        }
        guard !points.isEmpty else { throw Failure.noData }
        func numbers(_ key: String) -> [Double] {
            (head[key] ?? "").split(whereSeparator: { " \t,;".contains($0) }).compactMap { Double($0) }
        }
        guard let angle = numbers("theta").first else { throw Failure.noAngle }
        let unit: Unit
        switch (head["units"] ?? "mb").lowercased() {
        case "mb", "mb/sr": unit = .millibarnPerSteradian
        case "rr": unit = .ratioToRutherford
        case let u: throw Failure.unsupportedUnit(u)
        }
        let ef = numbers("enfactors").first ?? 1, sf = numbers("sigfactors").first ?? 1
        return R33File(reaction: head["reaction"] ?? "", source: head["source"] ?? head["reference"] ?? "", angle: angle, unit: unit,
                       points: points.map { Point(energy: $0.energy * ef, value: $0.value * sf, uncertainty: $0.uncertainty.map { $0 * sf }) }
                        .sorted { $0.energy < $1.energy },
                       comment: comment.joined(separator: "\n"))
    }
}
