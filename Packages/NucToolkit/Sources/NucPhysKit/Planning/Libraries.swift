import Foundation

// Reference libraries for planning a measurement: where (facilities), on what (targets) and with which
// beam-induced background. The JSON files are bundled; a missing or unreadable file gives an empty library
// with `loadError` set, never a crash.

// MARK: - Models

public struct FacilityMachine: Codable, Hashable, Sendable {
    public let name: String
    public let type: String
    public let beams: String
    /// Beam energy range, keV; nil when unknown. See `energyNote` for what the numbers refer to.
    public let energyMinKeV: Double?
    public let energyMaxKeV: Double?
    public let energyNote: String
    public let currentNote: String
}

public struct Facility: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let institute: String
    public let city: String
    public let country: String
    public let kind: String
    public let machines: [FacilityMachine]
    public let projectiles: [String]
    public let instruments: [String]
    public let background: String
    public let strengths: String
    public let access: String
    public let url: String
    public let sources: [String]
    /// Dates or items checked against the facility's own pages.
    public let verified: [String]
}

public struct TargetEntry: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let isotope: String
    public let form: String
    public let material: String
    public let formula: String
    /// g/cm³
    public let density: Double?
    public let backing: String
    public let preparation: String
    public let typicalThickness: String
    public let meltingPointC: Double?
    public let stability: String
    public let contaminants: [String]
    public let enrichment: String
    public let usedFor: String
    public let reference: String
    public let doi: String

    public var nuclide: Nuclide? { MassTable.ame2020.nuclide(named: isotope) }
    public var isGas: Bool { ["gas", "jet"].contains(form.lowercased()) }
}

public struct BeamBackground: Codable, Hashable, Sendable, Identifiable {
    public struct Gamma: Codable, Hashable, Sendable {
        public let energyKeV: Double
        public let note: String
    }

    public let id: String
    public let reaction: String
    public let projectile: String
    public let contaminant: String
    public let source: String
    public let gammas: [Gamma]
    /// Laboratory threshold of neutron production on the same contaminant, keV; nil when not given.
    public let neutronsAboveKeV: Double?
    public let resonancesLabKeV: [Double]
    public let mitigation: String
    public let reference: String
    public let doi: String
}

public struct FacilityLibrary: Codable, Sendable {
    public var retrieved = ""
    public var facilities: [Facility] = []
    public var loadError: String?
    public init() {}
    private enum CodingKeys: String, CodingKey { case retrieved, facilities }

    /// Decoded on first use; call it off the main thread.
    public static let shared: FacilityLibrary = PlanningFile.load("facilities", empty: FacilityLibrary()) { $0.loadError = $1 }
}

public struct TargetLibrary: Codable, Sendable {
    public var retrieved = ""
    public var targets: [TargetEntry] = []
    public var loadError: String?
    public init() {}
    private enum CodingKeys: String, CodingKey { case retrieved, targets }

    /// Decoded on first use; call it off the main thread.
    public static let shared: TargetLibrary = PlanningFile.load("targets", empty: TargetLibrary()) { $0.loadError = $1 }
}

public struct BeamBackgroundLibrary: Codable, Sendable {
    public var retrieved = ""
    public var backgrounds: [BeamBackground] = []
    public var loadError: String?
    public init() {}
    private enum CodingKeys: String, CodingKey { case retrieved, backgrounds }

    /// Decoded on first use; call it off the main thread.
    public static let shared: BeamBackgroundLibrary = PlanningFile.load("beam_backgrounds", empty: BeamBackgroundLibrary()) { $0.loadError = $1 }
}

enum PlanningFile {
    static func load<T: Decodable>(_ name: String, empty: T, note: (inout T, String) -> Void) -> T {
        load(url: MassTable.resourceURL(name: name, ext: "json"), name: name, empty: empty, note: note)
    }

    static func load<T: Decodable>(url: URL?, name: String, empty: T, note: (inout T, String) -> Void) -> T {
        var out = empty
        guard let url, let data = try? Data(contentsOf: url) else {
            note(&out, "\(name).json is not in this build.")
            return out
        }
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            note(&out, "\(name).json could not be read.")
            return out
        }
    }
}

// MARK: - Reading free text

enum PlanningText {
    /// Letters and digits kept together ("12C", "Ta2O5"), everything else separates.
    static func tokens(_ text: String) -> [String] {
        text.replacingOccurrences(of: "°C", with: " ")
            .replacingOccurrences(of: "[⁰¹²³⁴⁵⁶⁷⁸⁹]*⁺", with: " ", options: .regularExpression)
            .split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// Elements a description names, by symbol, formula or name ("Ta backing", "Ta2O5", "tantalum", "19F").
    static func elements(in text: String) -> Set<Int> {
        // Words that are also element symbols.
        let words: Set<String> = ["As", "At", "In", "I", "No", "V", "K"]
        var out = Set<Int>()
        var previous = ""
        for t in tokens(text) {
            defer { previous = t }
            if let z = Elements.names.dropFirst().firstIndex(where: { $0.lowercased() == t.lowercased() }) { out.insert(z); continue }
            if t.lowercased() == "aluminum" { out.insert(13); continue }
            if t.count > 1, t.contains(where: \.isNumber), let n = NuclideNotation.parse(t) { out.insert(n.z); continue }
            // "300 K", "5 T": a letter after a number is a unit. All capitals are acronyms (OFHC, PVD), except BN.
            if !previous.isEmpty, previous.allSatisfy(\.isNumber), t.count <= 2 { continue }
            if words.contains(t) || (t.count > 1 && t != "BN" && t.allSatisfy(\.isUppercase)) { continue }
            if let f = try? ChemicalFormula(t) { out.formUnion(f.parts.map(\.z)) }
        }
        return out
    }

    /// Beam lists with charges taken off and shared mass numbers written out: "12,13C2+" → "12C 13C", "He++" → "He".
    private static func plainBeams(_ beams: String) -> String {
        beams.replacingOccurrences(of: #"([0-9]+),([0-9]+)([A-Z][a-z]?)"#, with: "$1$3, $2$3", options: .regularExpression)
            .replacingOccurrences(of: #"([A-Z][a-z]?)[0-9]*\++"#, with: "$1 ", options: .regularExpression)
    }

    /// Charge states written for an element in a beam list: "4He+, 12C2+" → [2] for carbon.
    static func charges(z: Int, in beams: String) -> Set<Int> {
        guard let symbol = Elements.symbol(z: z), let re = try? NSRegularExpression(pattern: #"([A-Z][a-z]?)([0-9]*)(\++)"#) else { return [] }
        var out = Set<Int>()
        for m in re.matches(in: beams, range: NSRange(beams.startIndex..., in: beams)) {
            let g = (1...3).map { i in Range(m.range(at: i), in: beams).map { String(beams[$0]) } ?? "" }
            if g[0] == symbol { out.insert(Int(g[1]) ?? g[2].count) }
        }
        return out
    }

    enum BeamMention { case named, unclear, excluded }

    /// What a list of beams says about a projectile. The lists hold only the species their sources name, so a
    /// missing species is unclear, not excluded, unless the list is a single other species or neutrons or photons.
    static func mention(of projectile: Nuclide, in beams: String) -> BeamMention {
        var others = Set<String>()
        var neutral = false
        for t in tokens(plainBeams(beams)) {
            let single = t.count > 3 && t.hasSuffix("s") ? String(t.dropLast()) : t
            if ["gamma", "photon"].contains(single.lowercased()) { neutral = true; others.insert(single); continue }
            if t != "a", t != "h", let n = NuclideNotation.parse(single) {
                if n == (projectile.z, projectile.a) { return .named }
                if n.z == 0 { neutral = true }
                others.insert(single)
            } else if let z = Elements.symbols.dropFirst().firstIndex(of: t)
                        ?? Elements.names.dropFirst().firstIndex(where: { $0.lowercased() == t.lowercased() }) {
                // A bare element means its most abundant isotope.
                if z == projectile.z, StoppingIon(z: z).mass.rounded() == Double(projectile.a) { return .named }
                others.insert(z == projectile.z ? "" : t)
            }
        }
        if projectile.z == 0 { return neutral || others.isEmpty == false ? .excluded : .unclear }
        if generic(beams) || others.contains("") { return .unclear }
        return others.count == 1 || (neutral && !others.isEmpty) ? .excluded : .unclear
    }

    /// "heavy ions", "stable beams", "H to U": more beams than those listed.
    static func generic(_ s: String) -> Bool {
        s.range(of: #"\b(ions?|beams?|isotopes?|elements|species|others?|etc|many|most|all|any|to)\b"#,
                options: [.regularExpression, .caseInsensitive]) != nil
    }
}

// MARK: - Facilities

/// Whether a facility can deliver a beam, as far as the library tells.
public enum FacilityMatch: Hashable, Sendable {
    /// These machines cover the energy.
    case fits(machines: [String])
    /// Possible, but the entry does not settle it; the text says why.
    case check(String)
    case no(String)

    public var isPossible: Bool { if case .no = self { false } else { true } }
}

extension FacilityMachine {
    /// What the tabulated energies refer to; `mixed` when the note gives more than one convention.
    enum EnergyConvention { case total, perNucleon, perCharge, mixed }

    var convention: EnergyConvention {
        func has(_ pattern: String) -> Bool { energyNote.range(of: pattern, options: .regularExpression) != nil }
        let nucleon = has(#"per nucleon|eV/u|eV/A"#), charge = has(#"per charge|charge state|eV/q"#)
        if has("^keV per nucleon"), !charge { return .perNucleon }
        if has("^keV per charge state"), !nucleon { return .perCharge }
        // "He2+ doubles the energy": the range holds for some charge states only.
        return nucleon || charge || has(#"[A-Z][a-z]?[0-9]\+"#) ? .mixed : .total
    }

    /// Species a name ending in "(p)", "(alpha)" or "(p, d)" restricts the machine to.
    private var onlySpecies: [(z: Int, a: Int)]? {
        guard let open = name.lastIndex(of: "("), name.hasSuffix(")") else { return nil }
        let words = name[name.index(after: open)...].dropLast().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let species = words.compactMap { NuclideNotation.parse($0) ?? ($0.hasSuffix("s") ? NuclideNotation.parse(String($0.dropLast())) : nil) }
        return species.count == words.count ? species : nil
    }

    /// Compares one machine with a projectile at a laboratory energy (keV). `confirmed`: the facility lists the
    /// projectile and this is its only machine.
    public func match(projectile p: Nuclide, energy: Double, confirmed: Bool = false) -> FacilityMatch {
        let mention = PlanningText.mention(of: p, in: beams)
        if mention == .excluded || onlySpecies.map({ !$0.contains { $0 == (p.z, p.a) } }) ?? false { return .no("\(name): other beams only") }
        func check(_ why: String) -> FacilityMatch { .check("\(name): \(why)") }

        // A missing limit is a value nobody tabulated, not a machine that cannot.
        guard energyMinKeV != nil || energyMaxKeV != nil else {
            return check(energyNote.isEmpty ? "energy range not tabulated" : energyNote)
        }
        func covers(_ e: Double) -> Bool { e >= energyMinKeV ?? 0 && e <= energyMaxKeV ?? .infinity }
        let charges = Array(1...max(p.z, 1)), convention = self.convention
        let readings: [Double] = switch convention {
        case .total: [energy]
        case .perNucleon: [energy / Double(p.a)]
        case .perCharge: charges.map { energy / Double($0) }
        case .mixed: [energy, energy / Double(p.a)] + charges.map { energy / Double($0) }
        }
        guard readings.contains(where: covers) else {
            // Ranges quoted for one beam line or current are not the machine's limits.
            if energyNote.contains("quoted") { return check("outside the quoted range; \(energyNote)") }
            return .no("\(name): outside its energy range")
        }
        if convention == .mixed { return check(energyNote) }
        guard energyMinKeV != nil else { return check("lowest energy not tabulated") }
        guard energyMaxKeV != nil else { return check("highest energy not tabulated") }
        if type.range(of: "driver|under upgrade|under commissioning", options: .regularExpression) != nil { return check(type) }
        guard mention == .named || confirmed else { return check("confirm that it delivers \(p.reactionLabel)") }
        if convention == .perCharge {
            let listed = PlanningText.charges(z: p.z, in: beams)
            let possible = charges.filter { covers(energy / Double($0)) }
            guard possible.contains(where: { listed.isEmpty ? $0 == 1 : listed.contains($0) }) else {
                return check("needs charge state \(possible.map { "\($0)+" }.joined(separator: " or "))")
            }
        }
        return .fits(machines: [name])
    }
}

extension Facility {
    /// Compares every machine with the projectile at a laboratory energy (keV): any machine that fits, else the
    /// first one to check, else why not.
    public func match(projectile: Nuclide, energy: Double) -> FacilityMatch {
        guard !machines.isEmpty else { return .check("No machine data") }
        let results = machineMatches(projectile: projectile, energy: energy)
        let fitting = results.flatMap { r -> [String] in if case .fits(let m) = r { m } else { [] } }
        // A machine in storage or under commissioning covers the energy, but offers no beam time yet.
        if !fitting.isEmpty { return hasStatusWarning ? .check("\(fitting.joined(separator: ", ")): covers the energy, but is not in normal operation") : .fits(machines: fitting) }
        if let check = results.first(where: \.isPossible) { return check }
        return results.first { if case .no(let why) = $0 { why.hasSuffix("range") } else { false } } ?? .no("Other beams only")
    }

    /// One result per machine, in order.
    public func machineMatches(projectile: Nuclide, energy: Double) -> [FacilityMatch] {
        let listed = projectiles.contains { NuclideNotation.parse($0).map { $0 == (projectile.z, projectile.a) } ?? false }
        return machines.map { $0.match(projectile: projectile, energy: energy, confirmed: listed && machines.count == 1) }
    }

    /// The facility is not in normal operation (hibernation, upgrade, commissioning), as `strengths` says.
    public var hasStatusWarning: Bool { strengths.hasPrefix("STATUS") }

    /// Search over name, place, instruments and beams.
    public func contains(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return ([name, institute, city, country, kind, strengths] + instruments + projectiles + machines.flatMap { [$0.name, $0.type] })
            .contains { $0.localizedStandardContains(q) }
    }
}

// MARK: - Targets

/// A thickness read from text such as "10–50 µg/cm²" or "1-3e18 at/cm2".
public struct TypicalThickness: Hashable, Sendable {
    public let range: ClosedRange<Double>
    public let unit: ThicknessUnit
    /// Middle of the range, in `unit`.
    public var middle: Double { (range.lowerBound + range.upperBound) / 2 }

    /// The first length or areal density in the text; nil when it gives neither (e.g. keV of beam energy loss).
    public init?(_ text: String) {
        let supers = Dictionary(uniqueKeysWithValues: zip("⁰¹²³⁴⁵⁶⁷⁸⁹", "0123456789"))
        // 10¹⁸ → 10^18, then unit superscripts → plain digits.
        var s = text.replacingOccurrences(of: "10([⁰¹²³⁴⁵⁶⁷⁸⁹]+)", with: "10^$1", options: .regularExpression)
        s = String(s.map { supers[$0] ?? $0 })
            .replacingOccurrences(of: "[–—−]", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "[µμ]", with: "u", options: .regularExpression)
            .replacingOccurrences(of: "cm^2", with: "cm2")
        let number = #"([0-9]+(?:\.[0-9]+)?(?:[eE][0-9]+)?|10\^[0-9]+)"#
        let power = #"(?:\s*[x×·*]\s*10\^?([0-9]+))?"#
        let unit = #"\s*((?:at(?:oms?)?|[0-9A-Za-z]+ (?:at(?:oms?)?|nuclei))\s*/\s*cm2|(?:at(?:oms?)?|nuclei) cm-2|ug\s*/\s*cm2|mg\s*/\s*cm2|nm|um|mm|Å)(?![A-Za-z])"#
        let pattern = number + power + #"(?:\s*(?:-|to)\s*"# + number + power + ")?" + unit
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        func group(_ i: Int) -> String? { Range(m.range(at: i), in: s).map { String(s[$0]) } }
        func value(_ t: String) -> Double? {
            t.hasPrefix("10^") ? Double(t.dropFirst(3)).map { pow(10, $0) } : Double(t)
        }
        let p1 = group(2).flatMap(Double.init), p2 = group(4).flatMap(Double.init)
        guard var lo = group(1).flatMap(value), let u = group(5) else { return nil }
        var hi = group(3).flatMap(value) ?? lo
        // "1–3 × 10¹⁸": the power belongs to both ends.
        if let p = p1 ?? p2 { lo *= pow(10, p) }
        if group(3) != nil { if let p = p2 { hi *= pow(10, p) } } else { hi = lo }
        let compact = u.replacingOccurrences(of: " ", with: "")
        switch compact {
        case "ug/cm2": self.unit = .microgramCm2
        case "mg/cm2": self.unit = .milligramCm2
        case "nm": self.unit = .nanometre
        case "um": self.unit = .micrometre
        case "mm": self.unit = .millimetre
        case "Å": self.unit = .angstrom
        default: self.unit = .atoms1e15; lo /= 1e15; hi /= 1e15
        }
        guard lo.isFinite, hi.isFinite, hi > 0 else { return nil }
        range = min(lo, hi)...max(lo, hi)
    }
}

extension TargetEntry {
    public enum DensitySource: Hashable, Sendable {
        /// The library's bulk value.
        case library
        /// SRIM's value for the element or compound.
        case srim
        /// Has to be entered.
        case missing
        /// The formula holds only the implanted or loaded isotope, not the host: composition and density have to be entered.
        case hostMissing
    }

    /// The formula gives the implanted or loaded isotope without the material that holds it.
    private func lacksHost(_ f: ChemicalFormula) -> Bool {
        f.parts.count == 1 && !isGas && (form.lowercased() == "implanted" || SRIMStopping.isNaturalGas(f.parts[0].z))
    }

    /// The entry as a stopping material. Without a density in the library, SRIM's is used for an element or a
    /// compound of its dictionary (solids only); otherwise the density is 0 and has to be entered.
    /// nil when the formula cannot be read.
    public func stoppingMaterial(data: SRIMData = .shared) -> (material: StoppingTarget, density: DensitySource)? {
        guard let f = try? ChemicalFormula(formula) else { return nil }
        var t = StoppingTarget.formula(f, density: density ?? 0, gas: isGas, data: data)
        if lacksHost(f) { t.density = 0; return (t, .hostMissing) }
        if let density, density > 0 { return (t, .library) }
        if !isGas {
            if t.components.count == 1 {
                t.density = data.element(t.components[0].z).density
                return (t, .srim)
            }
            let fractions = zip(t.components, t.fractions)
            if let c = data.compounds.first(where: { c in
                !c.gas && c.elements.count == t.components.count && fractions.allSatisfy { comp, x in
                    c.elements.contains { Int($0[0]) == comp.z && abs($0[1] - x) < 2e-3 }
                }
            }) {
                t.density = c.density
                return (t, .srim)
            }
        }
        return (t, .missing)
    }

    public func contains(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        if let n = nuclide, n.symbol.lowercased() == q.lowercased() || n.elementName.lowercased().hasPrefix(q.lowercased()) { return true }
        return [isotope, material, formula, form, backing, usedFor].contains { $0.localizedStandardContains(q) }
    }
}

extension TargetLibrary {
    /// Entries for exactly this isotope.
    public func entries(for isotope: Nuclide) -> [TargetEntry] {
        targets.filter { $0.nuclide.map { $0.z == isotope.z && $0.a == isotope.a } ?? false }
    }

    /// Entries grouped by element, in order of Z; entries whose isotope cannot be read come last (z = nil).
    public static func byElement(_ entries: [TargetEntry]) -> [(z: Int?, entries: [TargetEntry])] {
        let groups = Dictionary(grouping: entries) { $0.nuclide?.z }
        return groups.keys.sorted { ($0 ?? .max) < ($1 ?? .max) }.map { z in
            (z, groups[z]!.sorted { ($0.nuclide?.a ?? 0, $0.material) < ($1.nuclide?.a ?? 0, $1.material) })
        }
    }
}

// MARK: - Beam-induced background

extension BeamBackground {
    /// The two-body channel; "(p,αγ)", "(p,p'γ)" and "(α,nγ)" name the same channel as without the γ.
    /// nil when the notation is not a two-body reaction.
    public var channel: Reaction? {
        guard let open = reaction.firstIndex(of: "("), let comma = reaction[open...].firstIndex(of: ","),
              let close = reaction[comma...].firstIndex(of: ")") else { return nil }
        var ejectile = String(reaction[reaction.index(after: comma)..<close]).trimmingCharacters(in: .whitespaces)
        if ejectile.count > 1, ejectile != "gamma", let last = ejectile.last, last == "g" || last == "γ" { ejectile.removeLast() }
        return try? Reaction(notation: reaction[...comma] + ejectile + reaction[close...])
    }

    /// γ rays that can be emitted at this beam energy, with capture primaries moved to it.
    public func openGammas(beamEnergy: Double) -> [Gamma] { gammas.compactMap { gamma($0, beamEnergy: beamEnergy) } }

    private func gamma(_ g: Gamma, beamEnergy: Double) -> Gamma? {
        guard let main = channel else { return g }
        // A note may assign the line to another channel on the same nucleus: "from the competing 16O(d,p) channel".
        let named = g.note.range(of: #"[0-9]+[A-Z][a-z]?\([^)]+\)"#, options: .regularExpression)
            .flatMap { try? Reaction(notation: String(g.note[$0])) }
        let c = named ?? main
        guard c.threshold() <= beamEnergy else { return nil }
        if c.ejectile.isPhoton { return Self.primary(g, c, beamEnergy: beamEnergy) }
        // A prompt γ ray needs at least its own energy as excitation of the residual; one that follows the
        // radioactive decay of the residual does not.
        let delayed = abs(g.energyKeV - 511) < 1 || g.note.contains("annihilation") || g.note.contains("delayed")
        return delayed || c.threshold(residualExcitation: g.energyKeV) <= beamEnergy ? g : nil
    }

    /// Beam energy a capture primary is tabulated at ("ground-state primary at Ep = 163 keV"); nil for other lines.
    static func primaryReference(_ g: Gamma) -> Double? {
        guard g.note.contains("primary"),
              let r = g.note.range(of: #"at E[a-z] = [0-9.]+ keV"#, options: .regularExpression) else { return nil }
        return Double(g.note[r].split(separator: " ")[3])
    }

    /// The primary follows the centre-of-mass energy.
    private static func primary(_ g: Gamma, _ c: Reaction, beamEnergy: Double) -> Gamma {
        guard let e0 = primaryReference(g), abs(e0 - beamEnergy) > 0.5 else { return g }
        let shift = (beamEnergy - e0) * c.target.kinematicMass / (c.target.kinematicMass + c.projectile.kinematicMass)
        return Gamma(energyKeV: g.energyKeV + shift, note: g.note + "; moved to \(InBeamGamma.fmt(beamEnergy)) keV")
    }

    /// Neutron emission at this beam energy: from the listed threshold, or from the (beam,n) reaction on the same
    /// nucleus whatever channel the entry is about. Break-up, such as ⁹Be(p,pn), is not considered.
    public func producesNeutrons(beamEnergy: Double) -> Bool {
        if let t = neutronsAboveKeV, beamEnergy >= t { return true }
        guard let c = channel, let n = try? Reaction(notation: "\(c.target.plainLabel)(\(c.projectile.plainLabel),n)") else { return false }
        return n.threshold() <= beamEnergy
    }

    /// The entry of the detector-spectrum library for the same channel, if there is one.
    public var spectrumSource: BackgroundSource? {
        guard let c = channel else { return nil }
        return BackgroundLibrary.beamInduced.first { $0.reaction == c }
    }
}

/// The measurement a background is judged against.
public struct BackgroundQuery: Hashable, Sendable {
    public var reaction: Reaction
    /// Beam energy at the target, lab keV.
    public var energy: Double
    /// Beam energy leaving the target layer, keV; 0 when it stops there.
    public var exitEnergy: Double
    public var target: StoppingTarget?
    /// Windows, dead layers and backing around the target layer.
    public var layers: [StoppingTarget]
    /// Library targets that describe the setup (their backing and contaminants).
    public var libraryTargets: [TargetEntry]
    public var resolution: ResolutionModel
    public var geometry: GammaGeometry
    /// The reaction's own γ rays.
    public var gammas: [InBeamLine]

    public init(reaction: Reaction, energy: Double, exitEnergy: Double? = nil, target: StoppingTarget? = nil,
                layers: [StoppingTarget] = [], libraryTargets: [TargetEntry] = [],
                resolution: ResolutionModel = ResolutionModel.presets[0].model,
                geometry: GammaGeometry = GammaGeometry(), gammas: [InBeamLine] = []) {
        self.reaction = reaction; self.energy = energy; self.exitEnergy = exitEnergy ?? energy
        self.target = target; self.layers = layers; self.libraryTargets = libraryTargets
        self.resolution = resolution; self.geometry = geometry; self.gammas = gammas
    }
}

/// A background reaction open for the beam, with the reasons it matters for this measurement.
public struct BackgroundAssessment: Identifiable, Hashable, Sendable {
    public enum Presence: Int, Hashable, Sendable, Comparable {
        case notExpected, typicalContaminant, backing, target
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    public struct Conflict: Hashable, Sendable {
        /// keV
        public let background: Double
        /// keV
        public let reaction: Double
        public let reactionLabel: String
    }

    public let entry: BeamBackground
    public let presence: Presence
    /// Where the contaminant is, e.g. "N in the target (0.36 % ¹⁵N)".
    public let presenceText: String?
    /// Listed resonance crossed by or close to the beam, lab keV.
    public let resonance: Double?
    public let gammas: [BeamBackground.Gamma]
    public let conflicts: [Conflict]
    public let producesNeutrons: Bool
    /// The notation could not be read, so the threshold was not checked.
    public let thresholdUnknown: Bool

    public var id: String { entry.id }

    /// Presence first, then what it does to the measurement.
    public var score: Int {
        [0, 2, 3, 4][presence.rawValue] * 2 + (conflicts.isEmpty ? 0 : 3) + (resonance == nil ? 0 : 2) + (producesNeutrons ? 1 : 0)
    }
    public var isLikely: Bool { presence > .notExpected }
}

extension BeamBackgroundLibrary {
    /// Backgrounds open for the beam, most relevant first. The reaction of interest itself is left out.
    public func assess(_ q: BackgroundQuery) -> [BackgroundAssessment] {
        backgrounds.compactMap { Self.assess($0, q) }
            .sorted { ($1.score, $0.entry.reaction) < ($0.score, $1.entry.reaction) }
    }

    static func assess(_ b: BeamBackground, _ q: BackgroundQuery) -> BackgroundAssessment? {
        guard let p = MassTable.ame2020.nuclide(named: b.projectile), p == q.reaction.projectile else { return nil }
        let channel = b.channel
        guard channel != q.reaction else { return nil }
        let gammas = b.openGammas(beamEnergy: q.energy)
        let neutrons = b.producesNeutrons(beamEnergy: q.energy)
        guard !gammas.isEmpty || neutrons || (b.gammas.isEmpty && channel.map { $0.threshold() <= q.energy } ?? true) else { return nil }

        let (presence, text) = presence(of: b, q)
        // Resonances the beam meets in the target layer (with a margin for tails and energy spread) or, for a
        // contaminant of the backing, anywhere below the energy it enters with, since it stops there.
        let margin = max(10, 0.02 * q.energy)
        let low = presence == .backing ? 0 : q.exitEnergy - margin
        let resonance = b.resonancesLabKeV.filter { $0 >= low && $0 <= q.energy + margin }
            .min { abs($0 - q.energy) < abs($1 - q.energy) }

        return BackgroundAssessment(entry: b, presence: presence, presenceText: text, resonance: resonance, gammas: gammas,
                                    conflicts: conflicts(b, gammas, q), producesNeutrons: neutrons,
                                    thresholdUnknown: channel == nil && b.neutronsAboveKeV == nil)
    }

    private static func presence(of b: BeamBackground, _ q: BackgroundQuery) -> (BackgroundAssessment.Presence, String?) {
        let nuclide = MassTable.ame2020.nuclide(named: b.contaminant)
        guard let z = nuclide?.z ?? Elements.symbols.dropFirst().firstIndex(of: b.contaminant) else { return (.notExpected, nil) }
        let symbol = Elements.symbol(z: z) ?? b.contaminant
        let abundance = nuclide.map { Nubase.nubase2020.groundState(z: $0.z, a: $0.a)?.abundance ?? 0 }

        func share() -> String {
            guard let n = nuclide, let x = abundance, x < 99 else { return "" }
            return " (\(x.formatted(.number.precision(.significantDigits(1...2)))) % \(n.label) in natural \(symbol))"
        }
        func inside(_ t: StoppingTarget) -> Bool {
            t.components.contains { c in
                guard c.z == z else { return false }
                guard let n = nuclide else { return true }
                if let a = c.isotopeMassNumber { return a == n.a }
                return (abundance ?? 0) > 0
            }
        }
        if let n = nuclide, n == q.reaction.target { return (.target, "Another channel on the \(n.label) you measure") }
        if let t = q.target, inside(t) { return (.target, "\(symbol) in the target, \(t.name)\(share())") }
        if let l = q.layers.first(where: inside) { return (.backing, "\(symbol) in the layer \(l.name)\(share())") }
        for t in q.libraryTargets {
            if t.contaminants.contains(where: { text in
                if let c = NuclideNotation.parse(text) { return c.z == z && (nuclide == nil || c.a == nuclide!.a) }
                return PlanningText.elements(in: text).contains(z) && (nuclide == nil || (abundance ?? 0) > 0)
            }) { return (.typicalContaminant, "Known contaminant of \(t.material) targets") }
        }
        if nuclide == nil || (abundance ?? 0) > 0,
           let t = q.libraryTargets.first(where: { PlanningText.elements(in: $0.backing).contains(z) }) {
            return (.typicalContaminant, "\(symbol) in the usual backing of \(t.material)\(share())")
        }
        return (.notExpected, nil)
    }

    /// γ rays of the background closer to one of the reaction than the detector resolution. Channels known to the
    /// spectrum library are also compared at their energy for this beam and angle (capture lines move with the beam).
    private static func conflicts(_ b: BeamBackground, _ gammas: [BeamBackground.Gamma],
                                  _ q: BackgroundQuery) -> [BackgroundAssessment.Conflict] {
        guard !gammas.isEmpty else { return [] }
        let known = b.spectrumSource?.lines(beamEnergy: q.energy, geometry: q.geometry) ?? []
        // Primaries are emitted in flight: seen at the detector angle they are Doppler shifted.
        let beta = b.channel.map { TwoBodyKinematics(reaction: $0, beamEnergy: q.energy).beta } ?? 0
        var lines = gammas.map { g in
            (energy: BeamBackground.primaryReference(g) == nil ? g.energyKeV
                : GammaDoppler.meanOverCone(g.energyKeV, beta: beta, angle: q.geometry.angle * .pi / 180,
                                            halfOpening: q.geometry.halfOpening * .pi / 180), width: 0.0)
        }
        lines += known.map { ($0.meanEnergy, $0.halfWidth * $0.fractionInFlight) }
        return overlaps(lines, q)
    }

    /// Room lines (⁴⁰K, ²⁰⁸Tl, ²¹⁴Bi, 511 keV) that overlap a γ ray of the reaction, by name of their source.
    public static func roomConflicts(_ q: BackgroundQuery) -> [(name: String, conflict: BackgroundAssessment.Conflict)] {
        BackgroundLibrary.room.flatMap { s in
            overlaps(s.lines(beamEnergy: q.energy, geometry: q.geometry).map { ($0.meanEnergy, 0) }, q).map { (s.name, $0) }
        }
    }

    /// The first of `q.gammas` of a capture reaction is the primary (see `InBeamGamma.lines`). The beam slows down in
    /// the target, so the primary reaches down by the c.m. energy lost there.
    private static func overlaps(_ lines: [(energy: Double, width: Double)], _ q: BackgroundQuery) -> [BackgroundAssessment.Conflict] {
        let r = q.reaction
        let loss = max(0, q.energy - q.exitEnergy) * r.target.kinematicMass / (r.target.kinematicMass + r.projectile.kinematicMass)
        return q.gammas.enumerated().compactMap { i, g in
            let own = g.halfWidth * g.fractionInFlight
            let below = r.ejectile.isPhoton && i == 0 ? loss : 0
            let near = lines.filter {
                let reach = q.resolution.fwhm(at: g.meanEnergy) + own + $0.width
                return $0.energy >= g.meanEnergy - below - reach && $0.energy <= g.meanEnergy + reach
            }
                .min { abs($0.energy - g.meanEnergy) < abs($1.energy - g.meanEnergy) }
            return near.map { .init(background: $0.energy, reaction: g.meanEnergy, reactionLabel: g.label) }
        }
    }
}

extension InBeamGamma {
    /// The reaction's own γ rays with the residual left at `excitation` keV: the capture primary and the ENSDF
    /// cascade of that level (a direct decay to the ground state when no level scheme is available).
    public static func lines(_ r: Reaction, beamEnergy: Double, excitation: Double, scheme: LevelScheme?,
                             geometry: GammaGeometry = GammaGeometry()) -> [InBeamLine] {
        var out: [InBeamLine] = []
        if let p = primary(r, beamEnergy: beamEnergy, finalLevel: excitation, geometry: geometry) { out.append(p) }
        guard excitation > 1 else { return out }
        guard let scheme, case let c = GammaCascade.from(excitation: excitation, scheme: scheme), !c.lines.isEmpty else {
            return out + [residualLevel(r, beamEnergy: beamEnergy, level: excitation, meanLife: nil, geometry: geometry)].compactMap { $0 }
        }
        let times = GammaCascade.meanDecayTimes(c.lines) { level in
            scheme.levels.first { abs($0.energy - level) < 0.5 }?.halfLifeSeconds.map { $0 / log(2.0) }
        }
        return out + c.lines.compactMap { g in
            residualLevel(r, beamEnergy: beamEnergy, level: c.startLevel ?? excitation, transition: g.energy, finalLevel: g.finalLevel,
                          meanLife: times[g.initialLevel], intensity: g.intensity, geometry: geometry,
                          label: "\(r.residual.label) \(fmt(g.initialLevel)) → \(fmt(g.finalLevel))")
        }
    }
}

extension TargetLibrary {
    /// Library entries that describe a setup: those for the isotope made of the same elements as `material`,
    /// or every entry for the isotope when none is.
    public func entries(for isotope: Nuclide, like material: StoppingTarget?) -> [TargetEntry] {
        let all = entries(for: isotope)
        guard let material else { return all }
        let elements = Set(material.components.map(\.z))
        let same = all.filter { (try? ChemicalFormula($0.formula)).map { Set($0.parts.map(\.z)) } == elements }
        return same.isEmpty ? all : same
    }
}

extension SpectrumSetup {
    private static func linePrefix(_ b: BeamBackground) -> String { b.reaction + " · " }

    /// Whether a background is switched on in the spectrum.
    public func shows(_ b: BeamBackground) -> Bool {
        if let s = b.spectrumSource, backgrounds.contains(where: { $0.id == s.id && $0.enabled }) { return true }
        return lines.contains { $0.enabled && $0.name.hasPrefix(Self.linePrefix(b)) }
    }

    /// Adds a background to the spectrum: as a contaminant of `BackgroundLibrary`, whose energies follow the beam,
    /// when the channel is there and open, otherwise as lines at the listed γ energies.
    public mutating func add(_ b: BeamBackground, beamEnergy: Double, counts: Double = 1000) {
        guard !shows(b) else { return }
        if let s = b.spectrumSource, !s.lines(beamEnergy: beamEnergy, geometry: geometry).isEmpty {
            if let i = backgrounds.firstIndex(where: { $0.id == s.id }) { backgrounds[i].enabled = true }
            else { backgrounds.append(BackgroundEntry(id: s.id, counts: counts)) }
        }
        lines.removeAll { $0.name.hasPrefix(Self.linePrefix(b)) }          // lines switched off earlier
        // Listed lines that the spectrum library does not have, for example other branches of a capture.
        let known = b.spectrumSource?.lines(beamEnergy: beamEnergy, geometry: geometry).map(\.restEnergy) ?? []
        let gammas = b.openGammas(beamEnergy: beamEnergy).filter { g in
            (1...20000).contains(g.energyKeV) && !known.contains { abs($0 - g.energyKeV) < 5 }
        }
        lines += gammas.map { SpectrumLine(name: Self.linePrefix(b) + InBeamGamma.fmt($0.energyKeV), energy: $0.energyKeV, counts: counts) }
        if let top = gammas.map(\.energyKeV).max(), top > maximumEnergy * 0.95 {
            maximumEnergy = min(20000, (top * 1.1 / 500).rounded(.up) * 500)
        }
    }

    public mutating func remove(_ b: BeamBackground) {
        if let s = b.spectrumSource { backgrounds.removeAll { $0.id == s.id } }
        lines.removeAll { $0.name.hasPrefix(Self.linePrefix(b)) }
    }
}
