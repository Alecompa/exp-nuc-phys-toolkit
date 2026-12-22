import Foundation
import PDFKit
import SwiftData
import Testing
import NucPhysKit
@testable import ToolkitUI

/// The store as it was before projects: `ExperimentRecord` without `projectID`, no `ProjectRecord`.
private enum StoreBeforeProjects {
    @Model final class ExperimentRecord {
        var title: String = ""
        var date: Date = Date()
        var note: String = ""
        var chargeMicroCoulomb: Double = 0
        var elapsedSeconds: Double = 0
        var setupData: Data = Data()
        init(title: String, setupData: Data) { self.title = title; self.setupData = setupData; chargeMicroCoulomb = 120 }
    }
}

@Suite("Projects", .serialized) @MainActor
struct ProjectTests {
    private func workbench() -> Workbench {
        let w = Workbench(defaults: UserDefaults(suiteName: "gamow.tests.\(UUID().uuidString)")!)
        w.reactionText = "14N(p,g)15O"; w.beamEnergy = 380
        return w
    }
    private func context() throws -> ModelContext {
        let schema = Schema([NotebookEntry.self, ExperimentRecord.self, ProjectRecord.self])
        return ModelContext(try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }
    private func content(_ w: Workbench) throws -> ProjectContent {
        .new(reaction: try #require(w.reaction), beamEnergy: w.beamEnergy, from: w)
    }

    @Test func runsSavedBeforeProjectsSurvive() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gamow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("default.store")
        let setup = ExperimentSetup(workbench())
        do {
            let old = try ModelContainer(for: Schema([NotebookEntry.self, StoreBeforeProjects.ExperimentRecord.self]), configurations: ModelConfiguration(url: url))
            let c = ModelContext(old)
            c.insert(StoreBeforeProjects.ExperimentRecord(title: "Run 42", setupData: try JSONEncoder().encode(setup)))
            c.insert(NotebookEntry(tool: .qValue, title: "Kept", subtitle: "", items: []))
            try c.save()
        }
        let new = ModelContext(try ModelContainer(for: NotebookEntry.self, ExperimentRecord.self, ProjectRecord.self, configurations: ModelConfiguration(url: url)))
        let runs = try new.fetch(FetchDescriptor<ExperimentRecord>())
        #expect(runs.count == 1 && runs[0].title == "Run 42" && runs[0].chargeMicroCoulomb == 120)
        #expect(runs[0].projectID == nil && runs[0].setup == setup)
        #expect(try new.fetchCount(FetchDescriptor<NotebookEntry>()) == 1)
        #expect(try new.fetchCount(FetchDescriptor<ProjectRecord>()) == 0)
    }

    @Test func deletingAProjectKeepsItsRuns() throws {
        let c = try context(), w = workbench()
        let project = try ProjectRecord(title: "A", content: content(w))
        let other = try ProjectRecord(title: "B", content: content(w))
        c.insert(project); c.insert(other)
        for (name, id) in [("mine", project.identifier), ("other", other.identifier)] {
            let run = try ExperimentRecord(title: name, note: "", charge: 1, seconds: 1, setup: ExperimentSetup(w))
            run.projectID = id
            c.insert(run)
        }
        try c.save()
        try ProjectRecord.delete(project, in: c)
        let runs = try c.fetch(FetchDescriptor<ExperimentRecord>(sortBy: [SortDescriptor(\.title)]))
        #expect(runs.map(\.title) == ["mine", "other"])
        #expect(runs[0].projectID == nil && runs[1].projectID == other.identifier)
        #expect(try c.fetch(FetchDescriptor<ProjectRecord>()).map(\.title) == ["B"])
    }

    @Test func fileRoundTripMakesANewProject() throws {
        let c = try context(), w = workbench()
        var body = try content(w)
        body.run.points = PlannedPoint.scan(from: 300, to: 340, step: 20)
        body.run.detection.backgroundPerHour = 3
        body.tasks = [ProjectTask(title: "Order target", done: true)]
        let project = try ProjectRecord(title: "¹⁴N", content: body)
        project.motivation = "CNO"; project.references = "Ref"; project.status = .submitted
        c.insert(project)
        let run = try ExperimentRecord(title: "Run 1", note: "n", charge: 5, seconds: 6, setup: ExperimentSetup(w))
        run.projectID = project.identifier
        c.insert(run)
        try c.save()

        let data = try ProjectFile(project, content: body, runs: [run]).encoded()
        let copy = try ProjectFile.decode(data).insert(into: c)
        #expect(copy.identifier != project.identifier && copy.readContent() == body)
        #expect(copy.proposalText == project.proposalText && copy.status == .submitted)
        let id: UUID? = copy.identifier
        let runs = try c.fetch(FetchDescriptor<ExperimentRecord>(predicate: #Predicate { $0.projectID == id }))
        #expect(runs.count == 1 && runs[0].chargeMicroCoulomb == 5 && runs[0].setup == run.setup)

        #expect(throws: ProjectFileError.notAProject) { try ProjectFile.decode(Data("{}".utf8)) }
        let newer = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"title\" : \"¹⁴N\",\n  \"version\" : 1", with: "\"title\" : \"¹⁴N\",\n  \"version\" : 9")
        #expect(throws: ProjectFileError.newerVersion) { try ProjectFile.decode(Data(newer.utf8)) }
        // An element outside the stopping tables would stop the app later on.
        var bad = body
        bad.setup.customTarget = StoppingTarget(name: "X", components: [.init(z: 99, stoichiometry: 1, mass: 250)], density: 1)
        let badData = try ProjectFile(project, content: bad, runs: []).encoded()
        #expect(throws: ProjectFileError.badTarget) { try ProjectFile.decode(badData) }
        // Values no field of the app accepts.
        let edits: [(inout ProjectContent) -> Void] = [{ $0.setup.beamEnergy = -5 }, { $0.setup.beamEnergy = 1e200 }, { $0.setup.layerAngle = 120 },
                                                       { $0.setup.layerThickness = -1 }, { $0.run.points[0].energy = -1 }]
        for edit in edits {
            var odd = body
            edit(&odd)
            let oddData = try ProjectFile(project, content: odd, runs: []).encoded()
            #expect(throws: ProjectFileError.badValue) { try ProjectFile.decode(oddData) }
        }
    }

    @Test func placeholderSFactorStaysAPlaceholder() throws {
        let w = workbench()
        let project = try content(w)
        #expect(project.sFactorIsPlaceholder)
        w.reactionText = "12C(p,g)13N"
        try project.toolSetup(for: w).restore(to: w)
        #expect(w.reaction?.plainLabel == "14N(p,g)15O" && w.beamEnergy == 380 && w.sFactorIsPlaceholder)
        // An S factor set since then is not overwritten by the project's placeholder.
        w.sFactorModel = SFactorModel(s0: 1.6)
        try project.toolSetup(for: w).restore(to: w)
        #expect(w.sFactorModel.s0 == 1.6 && !w.sFactorIsPlaceholder)
        // A real one of the project is restored.
        var known = project
        known.setup.sFactorModel = SFactorModel(s0: 1.7); known.setup.sFactorIsPlaceholder = false
        try known.toolSetup(at: PlannedPoint(energy: 300, thickness: 500, current: 7), for: w).restore(to: w)
        #expect(w.sFactorModel.s0 == 1.7 && w.beamEnergy == 300 && w.layerThickness == 500 && w.beamCurrent == 7)
    }

    @Test func projectForAnotherReactionTakesItsDefaults() throws {
        let w = workbench()
        w.customTarget = .formula(try ChemicalFormula("TiN"), density: 5.4)
        w.sFactorModel = SFactorModel(s0: 1.6); w.residualExcitation = 5183
        let c = ProjectContent.new(reaction: try Reaction(notation: "17O(p,a)14N"), beamEnergy: 200, from: w)
        #expect(c.setup.customTarget == nil && c.setup.residualExcitation == 0 && c.setup.beamEnergy == 200)
        #expect(c.sFactorIsPlaceholder && c.setup.sFactorModel.s0 == 1 && c.setup.isotopicAbundance < 1)
        #expect(c.plan()?.target == .element(8))
        #expect(w.reaction?.plainLabel == "14N(p,g)15O" && w.sFactorModel.s0 == 1.6)       // the tools are untouched
        #expect(c.setup.differences(from: ExperimentSetup(w)).contains("reaction"))
        #expect(ExperimentSetup(w).differences(from: ExperimentSetup(w)).isEmpty)
    }

    /// The project's yield is the one of the tools' own chain (Energy Loss → Yield & Beam Time).
    @Test func rateAgreesWithTheWorkbench() throws {
        let w = workbench()
        w.customTarget = .formula(try ChemicalFormula("TiN"), density: 5.4)
        w.layerThickness = 1500; w.layerAngle = 45; w.isotopicAbundance = 99.6
        w.layersBefore = [StackLayer(target: .element(6), thickness: 200)]
        w.sFactorModel = SFactorModel(s0: 1.6); w.screeningPotential = 100
        let layer = try #require(w.stackOutcome?.target), channel = try #require(w.entranceChannel)
        let expected = channel.targetYield(sFactor: w.sFactorModel, entranceEnergy: layer.energyIn, exitEnergy: layer.energyOut,
                                           screening: 100, steps: 120, stopping: { w.effectiveStopping(at: $0) ?? 0 })
        let point = try #require(try content(w).plan()?.evaluate().points.first)
        #expect(abs((point.yieldPerIon ?? 0) / expected - 1) < 1e-9)
        #expect(point.energyIn == layer.energyIn && point.energyOut == layer.energyOut)
        #expect(abs(point.reactionsPerSecond / (expected * w.particlesPerSecond) - 1) < 1e-9)
    }

    @Test func pdfHasEverySectionAndBreaksPages() throws {
        let w = workbench()
        var body = try content(w)
        body.run.points = PlannedPoint.scan(from: 300, to: 1000, step: 10)
        body.run.detection = DetectionPlan(usesCurve: false, efficiencyPercent: 1, backgroundPerHour: 2)
        var text = ProposalText()
        text.title = "Capture on nitrogen"
        text.motivation = (1...120).map { "Sentence number \($0) of a long motivation." }.joined(separator: " ")
        let source = ProposalSource(text: text, plan: try #require(body.plan()))
        let data = ProposalPDF.data(source.draft())
        if let path = ProcessInfo.processInfo.environment["GAMOW_PDF_OUT"] { try data.write(to: URL(fileURLWithPath: path)) }
        let pdf = try #require(PDFDocument(data: data))
        #expect(pdf.pageCount >= 3)
        let all = (pdf.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for s in ["Capture on nitrogen", "Sentence number 1 of", "Sentence number 120 of", "Rate estimate and beam time", "Total beam time", "TODO: objectives", "References"] {
            #expect(all.contains(s), "\(s)")
        }
        #expect(ProjectExportMenu.fileName("12C/13C: a?") == "12C-13C- a-")
    }
}
