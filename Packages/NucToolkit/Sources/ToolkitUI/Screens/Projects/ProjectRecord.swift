import Foundation
import NucPhysKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum ProjectStatus: String, CaseIterable, Identifiable, Codable {
    case idea, planned, submitted, approved, running, analysis, published
    var id: String { rawValue }
    var title: String {
        switch self {
        case .idea: "Idea"
        case .planned: "Planned"
        case .submitted: "Proposal submitted"
        case .approved: "Approved"
        case .running: "Running"
        case .analysis: "In analysis"
        case .published: "Published"
        }
    }
    var symbol: String {
        switch self {
        case .idea: "lightbulb"
        case .planned: "list.bullet.clipboard"
        case .submitted: "paperplane"
        case .approved: "checkmark.seal"
        case .running: "bolt.fill"
        case .analysis: "chart.xyaxis.line"
        case .published: "book.closed"
        }
    }
    var tint: Color {
        switch self {
        case .idea: .gray
        case .planned: .blue
        case .submitted: .indigo
        case .approved, .published: .green
        case .running: .orange
        case .analysis: .purple
        }
    }
}

struct ProjectTask: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var title = ""
    var done = false
}

/// The physics side of a project: the shared setup of the tools, the run plan and the task list.
struct ProjectContent: Codable, Equatable, Sendable {
    var setup: ExperimentSetup
    var run = RunPlan()
    var tasks: [ProjectTask] = []

    /// Nobody has set an S(E) for the reaction.
    var sFactorIsPlaceholder: Bool { setup.sFactorIsPlaceholder ?? false }
}

/// One reaction measurement. Runs refer to it by `identifier` (`ExperimentRecord.projectID`).
@Model final class ProjectRecord {
    var identifier: UUID = UUID()
    var title: String = ""
    /// Copy of the setup's reaction, for the list and the search.
    var reactionText: String = ""
    var motivation: String = ""
    var objectives: String = ""
    var method: String = ""
    /// Identifier in the facility library, or the user's own text.
    var facilityID: String = ""
    var beamRequest: String = ""
    var team: String = ""
    var notes: String = ""
    var statusID: String = ProjectStatus.idea.rawValue
    var risks: String = ""
    var references: String = ""
    var created: Date = Date()
    var modified: Date = Date()
    var contentData: Data = Data()

    init(title: String, content: ProjectContent) throws {
        self.title = title
        try store(content)
    }

    var status: ProjectStatus {
        get { ProjectStatus(rawValue: statusID) ?? .idea }
        set { statusID = newValue.rawValue }
    }
    /// Decoded on every call: views keep a copy.
    func readContent() -> ProjectContent? { try? JSONDecoder().decode(ProjectContent.self, from: contentData) }
    func store(_ content: ProjectContent) throws {
        contentData = try JSONEncoder().encode(content)
        reactionText = content.setup.reactionText
        modified = .now
    }

    var proposalText: ProposalText {
        var t = ProposalText()
        t.title = title; t.facility = facilityID; t.beamRequest = beamRequest; t.team = team
        t.motivation = motivation; t.objectives = objectives; t.method = method
        t.risks = risks; t.references = references
        return t
    }
}

// MARK: - Setup ↔ project

extension ProjectContent {
    /// The input of the calculations; nil when the reaction cannot be read.
    func plan(facility: String = "") -> ProjectPlan? {
        guard let r = try? Reaction(notation: setup.reactionText) else { return nil }
        var p = ProjectPlan(reaction: r, beamEnergy: setup.beamEnergy)
        p.residualExcitation = setup.residualExcitation
        if let t = setup.customTarget { p.target = t }
        p.thickness = setup.layerThickness
        p.angle = setup.layerAngle
        p.layersBefore = setup.layersBefore
        p.temperatureT9 = setup.temperatureT9
        p.sFactor = setup.sFactorModel
        p.sFactorIsPlaceholder = sFactorIsPlaceholder
        p.resonances = setup.resonances
        p.screeningPotential = setup.screeningPotential
        p.abundance = setup.isotopicAbundance
        p.current = setup.beamCurrent
        p.chargeState = setup.chargeState
        p.efficiencyCurve = setup.efficiencyCurve
        p.run = run
        p.facilityID = facility
        return p
    }

    /// The project's setup at one planned energy.
    func setup(at point: PlannedPoint?) -> ExperimentSetup {
        guard let point else { return setup }
        var s = setup
        s.beamEnergy = point.energy
        if let t = point.target { s.customTarget = t }
        if let x = point.thickness { s.layerThickness = x }
        if let i = point.current { s.beamCurrent = i }
        return s
    }

    /// The setup to hand to the tools. A placeholder S factor never replaces one the user has set for this reaction.
    @MainActor func toolSetup(at point: PlannedPoint? = nil, for workbench: Workbench) -> ExperimentSetup {
        var s = setup(at: point)
        if sFactorIsPlaceholder, let r = try? Reaction(notation: s.reactionText) {
            let known = workbench.astroProfile(for: r)
            if !known.placeholder { s.sFactorModel = known.sFactorModel; s.sFactorIsPlaceholder = false }
        }
        return s
    }

    /// Content for a new project: the tools' current setup, or the same beam and detector with another reaction.
    @MainActor static func new(reaction: Reaction, beamEnergy: Double, from workbench: Workbench) -> ProjectContent {
        var s = ExperimentSetup(workbench)
        s.beamEnergy = beamEnergy
        guard reaction.plainLabel != workbench.reaction?.plainLabel else {
            var run = RunPlan(detection: .fromYieldTool(workbench))
            run.points = [PlannedPoint(energy: beamEnergy, source: .fromYieldTool(workbench))]
            return ProjectContent(setup: s, run: run)
        }
        s.reactionText = reaction.plainLabel
        s.residualExcitation = 0
        if let t = s.customTarget, !t.components.contains(where: { $0.z == reaction.target.z }) { s.customTarget = nil }
        let profile = workbench.astroProfile(for: reaction)
        s.adoptProfile(profile, projectile: reaction.projectile)
        s.isotopicAbundance = profile.isotopicAbundance
        return ProjectContent(setup: s, run: RunPlan(points: [PlannedPoint(energy: beamEnergy)]))
    }
}

extension ExperimentSetup {
    /// Takes the S factor, resonances and screening stored for a new reaction.
    mutating func adoptProfile(_ p: Workbench.AstroProfile, projectile: Nuclide) {
        sFactorIsPlaceholder = p.placeholder
        sFactorModel = p.sFactorModel
        resonances = p.resonances
        screeningPotential = p.screeningPotential
        chargeState = min(chargeState, max(1, projectile.z))
    }

    /// Names of the inputs that differ, for the confirmation before one setup replaces another.
    func differences(from other: ExperimentSetup) -> [String] {
        var out: [String] = []
        func check(_ name: String, _ same: Bool) { if !same { out.append(name) } }
        check("reaction", reactionText == other.reactionText)
        check("beam energy", beamEnergy == other.beamEnergy)
        check("residual level", residualExcitation == other.residualExcitation)
        check("target", customTarget == other.customTarget && layerThickness == other.layerThickness && layerAngle == other.layerAngle)
        check("other layers", layersBefore == other.layersBefore && layersAfter == other.layersAfter)
        check("abundance", isotopicAbundance == other.isotopicAbundance)
        check("S factor", sFactorModel == other.sFactorModel && (sFactorIsPlaceholder ?? false) == (other.sFactorIsPlaceholder ?? false) && screeningPotential == other.screeningPotential)
        check("resonances", resonances == other.resonances)
        check("temperature", temperatureT9 == other.temperatureT9)
        check("beam current", beamCurrent == other.beamCurrent && chargeState == other.chargeState)
        check("detector", efficiencyCurve == other.efficiencyCurve && resolutionModel == other.resolutionModel
              && spectrumSetup == other.spectrumSetup && particleDetector == other.particleDetector)
        check("calculation options", useTargetMeanEnergy == other.useTargetMeanEnergy && channelRadiusR0 == other.channelRadiusR0)
        return out
    }
}

extension PlannedRateSource {
    /// σ or the resonance entered in Yield & Beam Time for the current reaction and level; otherwise S(E).
    @MainActor static func fromYieldTool(_ workbench: Workbench, defaults: UserDefaults = .standard) -> PlannedRateSource {
        guard let r = workbench.reaction,
              defaults.string(forKey: "yield.inputsFor") == "\(r.plainLabel)@\(workbench.residualExcitation)" else { return .sFactor }
        func number(_ key: String) -> Double? { defaults.object(forKey: "yield." + key) as? Double }
        switch defaults.string(forKey: "yield.source").flatMap(YieldEstimateView.Source.init) {
        case .crossSection:
            let unit = defaults.string(forKey: "yield.sigmaUnit").flatMap(CrossSectionUnit.init) ?? .nb
            return .crossSection(barn: (number("sigma") ?? 1) * unit.scale)
        case .resonance:
            guard let e = number("resonanceLab"), e > 0, let wg = number("strength") else { return .sFactor }
            return .resonance(labEnergy: e, strength: wg)
        default: return .sFactor
        }
    }
}

extension DetectionPlan {
    /// The detection inputs of Yield & Beam Time, when they were entered for the current reaction and level.
    @MainActor static func fromYieldTool(_ workbench: Workbench, defaults: UserDefaults = .standard) -> DetectionPlan {
        guard let r = workbench.reaction,
              defaults.string(forKey: "yield.inputsFor") == "\(r.plainLabel)@\(workbench.residualExcitation)" else { return DetectionPlan() }
        func number(_ key: String) -> Double? { defaults.object(forKey: "yield." + key) as? Double }
        var d = DetectionPlan()
        d.usesCurve = defaults.object(forKey: "yield.useCurve") as? Bool ?? true
        d.efficiencyPercent = number("efficiency")
        if case .nuclide = r.ejectile, workbench.residualExcitation == 0 { d.usesCurve = false }
        d.branchingPercent = number("branching") ?? 100
        d.backgroundPerHour = number("background")
        d.goalPercent = number("goal") ?? 5
        d.backgroundFromEqualTime = defaults.object(forKey: "yield.equalBackground") as? Bool ?? true
        // Keep a γ-ray energy only when it is not the one the project works out by itself.
        if let e = number("gammaEnergy"), e > 0, d.usesCurve, abs(e - (number("autoGamma") ?? 0)) > 0.06 {
            var plan = ProjectPlan(reaction: r, beamEnergy: workbench.beamEnergy)
            plan.residualExcitation = workbench.residualExcitation
            let automatic = plan.gammaEnergy(cmEnergy: workbench.reactionEnergyCM)
            if automatic.map({ abs($0 - e) > 0.11 }) ?? false { d.gammaEnergy = e }
        }
        return d
    }
}

// MARK: - JSON file

/// A project with its runs, for exchange between devices and colleagues.
struct ProjectFile: Codable, Sendable {
    static let formatName = "gamow.project"
    var format = formatName
    var version = 1
    var title: String
    var status: String
    var motivation, objectives, method, facilityID, beamRequest, team, notes, risks, references: String
    var created: Date
    var content: ProjectContent
    var runs: [ExperimentExport]

    init(_ p: ProjectRecord, content: ProjectContent, runs: [ExperimentRecord]) {
        title = p.title; status = p.statusID
        motivation = p.motivation; objectives = p.objectives; method = p.method
        facilityID = p.facilityID; beamRequest = p.beamRequest; team = p.team; notes = p.notes
        risks = p.risks; references = p.references; created = p.created
        self.content = content
        self.runs = runs.compactMap(ExperimentExport.init)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> ProjectFile {
        struct Header: Decodable { var format: String?; var version: Int? }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let header = try? decoder.decode(Header.self, from: data), header.format == formatName else { throw ProjectFileError.notAProject }
        guard header.version == 1 else { throw ProjectFileError.newerVersion }
        let file = try decoder.decode(ProjectFile.self, from: data)
        for setup in [file.content.setup] + file.runs.map(\.setup) { try check(setup) }
        guard file.content.run.points.compactMap(\.target).allSatisfy(isSound) else { throw ProjectFileError.badTarget }
        guard file.content.run.points.allSatisfy({ (0...maximumEnergy).contains($0.energy) }) else { throw ProjectFileError.badValue }
        return file
    }

    private static func check(_ s: ExperimentSetup) throws {
        guard s.version == 1 else { throw ExperimentError.unsupportedVersion }
        _ = try Reaction(notation: s.reactionText)
        let materials = [s.customTarget].compactMap { $0 } + (s.layersBefore + s.layersAfter).map(\.target)
        guard materials.allSatisfy(isSound) else { throw ProjectFileError.badTarget }
        // Values no field of the app accepts, which its calculations do not expect.
        guard (0...maximumEnergy).contains(s.beamEnergy), (0...maximumEnergy).contains(s.residualExcitation),
              (0..<90).contains(s.layerAngle), s.layerThickness.isFinite, s.layerThickness >= 0,
              (s.layersBefore + s.layersAfter).allSatisfy({ $0.thickness.isFinite && $0.thickness >= 0 }) else { throw ProjectFileError.badValue }
    }

    /// keV: 1 TeV, above any beam the tools are made for.
    private static let maximumEnergy = 1e9

    /// The stopping tables cover Z = 1–92; anything else in a hand-edited file would stop the app.
    private static func isSound(_ t: StoppingTarget) -> Bool {
        t.density.isFinite && t.density > 0 && !t.components.isEmpty
            && t.components.allSatisfy { (1...92).contains($0.z) && $0.stoichiometry > 0 && $0.stoichiometry.isFinite && (0.5...400).contains($0.mass) }
    }

    /// Adds the project and its runs as new records; an existing project is never overwritten.
    @MainActor func insert(into context: ModelContext) throws -> ProjectRecord {
        let p = try ProjectRecord(title: title, content: content)
        p.statusID = status
        p.motivation = motivation; p.objectives = objectives; p.method = method
        p.facilityID = facilityID; p.beamRequest = beamRequest; p.team = team; p.notes = notes
        p.risks = risks; p.references = references; p.created = created
        let records = try runs.map { run in
            let r = try ExperimentRecord(title: run.title, note: run.note, charge: run.chargeMicroCoulomb, seconds: run.elapsedSeconds, setup: run.setup)
            r.date = run.date
            r.projectID = p.identifier
            return r
        }
        context.insert(p)
        records.forEach(context.insert)
        do { try context.save() } catch {
            records.forEach(context.delete)
            context.delete(p)
            throw error
        }
        return p
    }
}

enum ProjectFileError: LocalizedError {
    case notAProject, newerVersion, badTarget, badValue
    var errorDescription: String? {
        switch self {
        case .notAProject: "This file is not a Gamow project."
        case .newerVersion: "This project was written by a newer version of the app."
        case .badValue: "An energy, angle or thickness in this file is outside the range of the app."
        case .badTarget: "A target material in this file cannot be used (elements 1–92 with a positive density are needed)."
        }
    }
}
