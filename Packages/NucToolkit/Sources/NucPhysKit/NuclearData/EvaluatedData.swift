import Foundation

// Evaluated cross sections in ENDF-6 format: the charged-particle sublibraries of ENDF/B-VIII.1, downloaded from the
// NNDC as the archives it distributes (0.2 MB each, 12 MB for protons) and unpacked on the device, or any ENDF-6
// file the user opens (TENDL, JENDL, JEFF…). Only integrated cross sections (MF=3) are read.

// MARK: - ENDF-6

/// The cross sections (MF=3) of one ENDF-6 material.
public struct EndfFile: Hashable, Sendable {
    public struct Section: Hashable, Sendable, Identifiable {
        public let mt: Int
        /// Mass-difference and reaction Q values, keV.
        public let qMass: Double, qReaction: Double
        /// Laboratory energy in keV and cross section in barn, as tabulated.
        public let energies: [Double], values: [Double]
        /// Interpolation regions: index of the last point (1-based) and ENDF law INT.
        let regions: [(last: Int, law: Int)]
        /// Kinematic threshold in the laboratory, keV; 0 for an exothermic reaction.
        let threshold: Double
        public var id: Int { mt }

        public static func == (a: Section, b: Section) -> Bool {
            a.mt == b.mt && a.energies == b.energies && a.values == b.values
        }
        public func hash(into h: inout Hasher) { h.combine(mt); h.combine(energies.count) }

        /// Cross section at a laboratory energy (keV), barn; 0 outside the tabulated range.
        public func value(at e: Double) -> Double {
            guard let first = energies.first, let last = energies.last, e >= first, e <= last else { return 0 }
            var lo = 0, hi = energies.count - 1
            while hi - lo > 1 { let m = (lo + hi) / 2; if energies[m] <= e { lo = m } else { hi = m } }
            guard hi > lo else { return values[lo] }
            let (x1, x2, y1, y2) = (energies[lo], energies[hi], values[lo], values[hi])
            if x2 == x1 { return y2 }
            let law = regions.first { hi + 1 <= $0.last }?.law ?? 2
            switch law {
            case 1: return e == x2 ? y2 : y1
            case 3 where x1 > 0: return y1 + (y2 - y1) * log(e / x1) / log(x2 / x1)
            case 4 where y1 > 0 && y2 > 0: return y1 * exp(log(y2 / y1) * (e - x1) / (x2 - x1))
            case 5 where x1 > 0 && y1 > 0 && y2 > 0: return y1 * exp(log(y2 / y1) * log(e / x1) / log(x2 / x1))
            // Charged-particle penetrability, σ = A/E exp(−B/√(E−T)) (ENDF-6 manual, INT = 6).
            case 6 where x1 > threshold && y1 > 0 && y2 > 0:
                let r1 = 1 / (x1 - threshold).squareRoot(), r2 = 1 / (x2 - threshold).squareRoot()
                let b = log(x2 * y2 / (x1 * y1)) / (r1 - r2)
                return x1 * y1 / e * exp(b * (r1 - 1 / (e - threshold).squareRoot()))
            default: return y1 + (y2 - y1) * (e - x1) / (x2 - x1)
            }
        }
    }

    /// 1000 Z + A of the target
    public let za: Int
    public let sections: [Section]
    /// First text line of the description: material, laboratory, authors.
    public let summary: String
    /// The file has resolved or unresolved resonance parameters (MF=2) that MF=3 does not include: the cross
    /// section in that region needs a processing code (PREPRO, NJOY).
    public let needsReconstruction: Bool

    public enum Failure: Error, Equatable, LocalizedError {
        case notEndf, noCrossSections
        public var errorDescription: String? {
            switch self {
            case .notEndf: "This is not an ENDF-6 file."
            case .noCrossSections: "The file has no integrated cross sections (MF=3)."
            }
        }
    }

    /// An ENDF number: "1.234567+6", "-2.5-3", "1.0E+05", blank = 0.
    static func number(_ s: Substring) -> Double? {
        let t = s.filter { $0 != " " }
        if t.isEmpty { return 0 }
        if let v = Double(t) { return v.isFinite ? v : nil }
        guard let i = t.dropFirst().lastIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        return Double(t[..<i] + "e" + t[i...])
    }

    public static func parse(_ text: String) throws -> EndfFile {
        // ENDF is fixed-width ASCII; working on bytes keeps the column cuts exact and fast.
        let lines = text.utf8.split(whereSeparator: { $0 == 10 || $0 == 13 }).map { Array($0) }
        func field(_ l: [UInt8], _ i: Int) -> Substring {
            let a = i * 11, b = min(a + 11, l.count, 66)
            return a < b ? Substring(decoding: l[a..<b], as: UTF8.self) : ""
        }
        func int(_ l: [UInt8], _ r: Range<Int>) -> Int? {
            guard l.count >= r.upperBound else { return nil }
            return Int(String(decoding: l[r], as: UTF8.self).trimmingCharacters(in: .whitespaces))
        }
        func intField(_ l: [UInt8], _ i: Int) -> Int? { number(field(l, i)).flatMap { abs($0) < 1e9 ? Int($0) : nil } }

        var za: Int?, projectileMass = 1.0, summary = "", sections: [Section] = [], reconstruct = false
        var i = 0
        while i < lines.count {
            let l = lines[i]
            guard let mf = int(l, 70..<72), let mt = int(l, 72..<75), mt > 0 else { i += 1; continue }
            if mf == 1, mt == 451, za == nil {
                za = intField(l, 0)
                if i + 2 < lines.count, let awi = number(field(lines[i + 2], 0)), awi > 0 { projectileMass = awi }
                if i + 4 < lines.count {
                    summary = String(decoding: lines[i + 4].prefix(66), as: UTF8.self).trimmingCharacters(in: .whitespaces)
                }
            }
            if mf == 2, mt == 151 {
                // LRU of the first energy range (third CONT record): > 0 means resonance parameters are given.
                if i + 2 < lines.count, let lru = intField(lines[i + 2], 2), lru > 0 { reconstruct = true }
                while i < lines.count, int(lines[i], 70..<72) == 2 { i += 1 }
                continue
            }
            guard mf == 3 else { i += 1; continue }
            if za == nil { za = intField(l, 0) }
            guard i + 1 < lines.count, let qm = number(field(lines[i + 1], 0)), let qi = number(field(lines[i + 1], 1)),
                  let nr = intField(lines[i + 1], 4), let np = intField(lines[i + 1], 5), nr > 0, np > 0, np < 10_000_000 else { throw Failure.notEndf }
            var k = i + 2
            func read(_ count: Int) throws -> [Double] {
                var v: [Double] = []; v.reserveCapacity(count)
                while v.count < count {
                    guard k < lines.count else { throw Failure.notEndf }
                    for c in 0..<6 where v.count < count {
                        guard let x = number(field(lines[k], c)) else { throw Failure.notEndf }
                        v.append(x)
                    }
                    k += 1
                }
                return v
            }
            let targetMass = number(field(l, 1)) ?? 0
            let threshold = qi < 0 && targetMass > 0 ? -qi / 1000 * (1 + projectileMass / targetMass) : 0
            let reg = try read(2 * nr), xy = try read(2 * np)
            sections.append(Section(mt: mt, qMass: qm / 1000, qReaction: qi / 1000,
                                    energies: (0..<np).map { xy[2 * $0] / 1000 }, values: (0..<np).map { xy[2 * $0 + 1] },
                                    regions: (0..<nr).map { (Int(reg[2 * $0]), Int(reg[2 * $0 + 1])) }, threshold: threshold))
            i = k
        }
        guard let za else { throw Failure.notEndf }
        guard !sections.isEmpty else { throw Failure.noCrossSections }
        return EndfFile(za: za, sections: sections, summary: summary, needsReconstruction: reconstruct)
    }

    /// Reaction types of a reaction's ejectile, the summed one before the one to the ground state.
    public static func reactionTypes(_ r: Reaction) -> [Int] {
        guard let e = r.ejectile.nuclide else { return [102] }
        if e == r.projectile { return [] }
        switch (e.z, e.a) {
        case (0, 1): return [4, 50]
        case (1, 1): return [103, 600]
        case (1, 2): return [104, 650]
        case (1, 3): return [105, 700]
        case (2, 3): return [106, 750]
        case (2, 4): return [107, 800]
        default: return []
        }
    }

    /// Evaluated σ (barn) of a reaction at a laboratory energy (keV); nil when the file has no such section there,
    /// or leaves part of it in resonance parameters.
    public func crossSection(_ r: Reaction, at energy: Double) -> (value: Double, groundStateOnly: Bool)? {
        guard !needsReconstruction else { return nil }
        for mt in Self.reactionTypes(r) {
            if let s = sections.first(where: { $0.mt == mt }), let lo = s.energies.first, let hi = s.energies.last, (lo...hi).contains(energy) {
                return (s.value(at: energy), [50, 600, 650, 700, 750, 800].contains(mt))
            }
        }
        return nil
    }

    /// Name of a reaction type: "(z,n₁)", "(z,γ)"… with z the projectile.
    public static func label(mt: Int, projectile z: String) -> String {
        func levels(_ base: Int, _ p: String) -> String {
            mt == base + 49 && base != 50 || mt == 91 ? "(\(z),\(p)) continuum" : "(\(z),\(p)\(sub(mt - base)))"
        }
        switch mt {
        case 1: return "Total"
        case 2: return "(\(z),\(z)) elastic"
        case 3: return "Nonelastic"
        case 4: return "(\(z),n)"
        case 5: return "Sum of other reactions"
        case 11: return "(\(z),2nd)"
        case 16: return "(\(z),2n)"
        case 17: return "(\(z),3n)"
        case 18: return "Fission"
        case 22: return "(\(z),nα)"
        case 24: return "(\(z),2nα)"
        case 28: return "(\(z),np)"
        case 32: return "(\(z),nd)"
        case 45: return "(\(z),npα)"
        case 50...91: return levels(50, "n")
        case 102: return "(\(z),γ)"
        case 103: return "(\(z),p)"
        case 104: return "(\(z),d)"
        case 105: return "(\(z),t)"
        case 106: return "(\(z),³He)"
        case 107: return "(\(z),α)"
        case 111: return "(\(z),2p)"
        case 112: return "(\(z),pα)"
        case 117: return "(\(z),dα)"
        case 201: return "Neutron production"
        case 600...649: return levels(600, "p")
        case 650...699: return levels(650, "d")
        case 700...749: return levels(700, "t")
        case 750...799: return levels(750, "³He")
        case 800...849: return levels(800, "α")
        default: return "MT \(mt)"
        }
    }

    private static func sub(_ n: Int) -> String {
        String(String(n).unicodeScalars.map { Character(UnicodeScalar(0x2080 + $0.value - 48)!) })
    }

    /// For a charged projectile MF=3 MT=2 holds a flag (1.0), not a cross section: the elastic data are in MF=6.
    public func plottable(chargedProjectile: Bool) -> [Section] {
        sections.filter { !(chargedProjectile && $0.mt == 2) }
    }
}

// MARK: - Archives

/// Reads the .tar.gz archives in which the NNDC distributes ENDF/B.
enum TarGz {
    enum Failure: Error { case unreadable }

    static func gunzip(_ d: Data) throws -> Data {
        let b = [UInt8](d.prefix(4096))
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { throw Failure.unreadable }
        var i = 10
        if b[3] & 4 != 0 { i += 2 + Int(b[i]) + Int(b[i + 1]) << 8 }
        for flag in [UInt8(8), 16] where b[3] & flag != 0 {
            while i < b.count, b[i] != 0 { i += 1 }
            i += 1
        }
        if b[3] & 2 != 0 { i += 2 }
        guard i < b.count else { throw Failure.unreadable }
        // Raw DEFLATE between the header and the 8-byte trailer.
        return try (d.dropFirst(i).dropLast(8) as NSData).decompressed(using: .zlib) as Data
    }

    /// Regular files of a tar archive: name and content.
    static func entries(_ tar: Data) -> [(name: String, data: Data)] {
        var out: [(String, Data)] = []
        var o = tar.startIndex
        while o + 512 <= tar.endIndex, tar[o] != 0 {
            let name = String(decoding: tar[o..<(o + 100)].prefix { $0 != 0 }, as: UTF8.self)
            let size = Int(String(decoding: tar[(o + 124)..<(o + 136)], as: UTF8.self)
                .trimmingCharacters(in: CharacterSet(charactersIn: " \0")), radix: 8) ?? 0
            let kind = tar[o + 156], start = o + 512
            guard size >= 0, start + size <= tar.endIndex else { break }
            if kind == 48 || kind == 0 { out.append((name, Data(tar[start..<(start + size)]))) }
            o = start + (size + 511) / 512 * 512
        }
        return out
    }
}

// MARK: - Client

/// Downloads an ENDF/B-VIII.1 charged-particle sublibrary from the NNDC and keeps its files on the device.
public actor EndfClient {
    public static let shared = EndfClient()

    public enum Sublibrary: String, CaseIterable, Sendable, Identifiable {
        case protons, deuterons, tritons, helium3s, alphas
        public var id: String { rawValue }
        /// exfortables projectile code
        public var projectile: String {
            switch self { case .protons: "p"; case .deuterons: "d"; case .tritons: "t"; case .helium3s: "h"; case .alphas: "a" }
        }
        public init?(projectile n: Nuclide) {
            let code = ExforChannel.projectileCode(n)
            guard let s = Self.allCases.first(where: { $0.projectile == code }) else { return nil }
            self = s
        }
        public var downloadSize: String { self == .protons ? "12 MB" : "0.2 MB" }
        public var url: URL {
            URL(string: "https://www.nndc.bnl.gov/endf-releases/releases/B-VIII.1/\(rawValue)/\(rawValue)-version.VIII.1.tar.gz")!
        }
    }

    public enum Failure: Error, LocalizedError {
        case http(Int), offline, archive
        public var errorDescription: String? {
            switch self {
            case .http(let c): "The NNDC server answered with HTTP \(c)."
            case .offline: "Not connected to the internet, and this library is not downloaded yet."
            case .archive: "The library archive could not be read."
            }
        }
    }

    private let session: URLSession
    private let root: URL

    public init(session: URLSession = .shared, cacheDirectory: URL? = nil) {
        self.session = session
        root = cacheDirectory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ENDF-B-VIII.1", isDirectory: true)
    }

    private func directory(_ s: Sublibrary) -> URL { root.appendingPathComponent(s.rawValue, isDirectory: true) }

    /// "p-003_Li_007.endf" → (3, 7)
    static func nuclide(fileName: String) -> (z: Int, a: Int)? {
        let f = fileName.replacingOccurrences(of: ".endf", with: "").split(separator: "_")
        guard f.count == 3, let z = f[0].split(separator: "-").last.flatMap({ Int($0) }), let a = Int(f[2]) else { return nil }
        return (z, a)
    }

    public func isDownloaded(_ s: Sublibrary) -> Bool { !((try? files(s)) ?? []).isEmpty }

    private func files(_ s: Sublibrary) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory(s).path).filter { $0.hasSuffix(".endf") }.sorted()
    }

    /// Targets in a downloaded sublibrary.
    public func targets(_ s: Sublibrary) -> [(z: Int, a: Int)] {
        ((try? files(s)) ?? []).compactMap { Self.nuclide(fileName: $0) }
    }

    public func download(_ s: Sublibrary) async throws {
        var req = URLRequest(url: s.url)
        req.setValue("Gamow-toolkit/1.0", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 60
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: req) }
        catch let e as URLError where e.code == .notConnectedToInternet { throw Failure.offline }
        if let h = response as? HTTPURLResponse, h.statusCode != 200 { throw Failure.http(h.statusCode) }
        try install(archive: data, as: s)
    }

    func install(archive: Data, as s: Sublibrary) throws {
        guard let tar = try? TarGz.gunzip(archive) else { throw Failure.archive }
        let files = TarGz.entries(tar).compactMap { e -> (String, Data)? in
            // Only the last path component is used, so an archive cannot write outside the cache.
            let name = (e.name as NSString).lastPathComponent
            return name.hasSuffix(".endf") && Self.nuclide(fileName: name) != nil ? (name, e.data) : nil
        }
        guard !files.isEmpty else { throw Failure.archive }
        try FileManager.default.createDirectory(at: directory(s), withIntermediateDirectories: true)
        for (name, d) in files { try d.write(to: directory(s).appendingPathComponent(name), options: .atomic) }
    }

    /// The evaluation for a target, or nil when the (downloaded) sublibrary has none.
    public func evaluation(_ s: Sublibrary, target: Nuclide) throws -> EndfFile? {
        guard let f = try files(s).first(where: { Self.nuclide(fileName: $0).map { $0 == (target.z, target.a) } ?? false })
        else { return nil }
        return try EndfFile.parse(String(decoding: Data(contentsOf: directory(s).appendingPathComponent(f)), as: UTF8.self))
    }

    public func clearCache() { try? FileManager.default.removeItem(at: root) }
}
