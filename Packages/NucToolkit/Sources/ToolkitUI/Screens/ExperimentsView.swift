import NucPhysKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

@Model final class ExperimentRecord {
    var title: String = ""
    var date: Date = Date()
    var note: String = ""
    var chargeMicroCoulomb: Double = 0
    var elapsedSeconds: Double = 0
    var setupData: Data = Data()
    /// `ProjectRecord.identifier` of the project this run belongs to; nil for runs on their own.
    var projectID: UUID? = nil

    init(title: String, note: String, charge: Double, seconds: Double, setup: ExperimentSetup) throws {
        self.title = title; self.note = note; chargeMicroCoulomb = charge; elapsedSeconds = seconds
        setupData = try JSONEncoder().encode(setup)
    }
    var setup: ExperimentSetup? { try? JSONDecoder().decode(ExperimentSetup.self, from: setupData) }
}

/// A run as a file; also the form in which a project file carries its runs.
struct ExperimentExport: Codable, Sendable, Transferable {
    var title: String
    var date: Date
    var note: String
    var chargeMicroCoulomb: Double
    var elapsedSeconds: Double
    var setup: ExperimentSetup

    /// nil when the saved setup cannot be read.
    init?(_ record: ExperimentRecord) {
        guard let setup = record.setup else { return nil }
        title = record.title; date = record.date; note = record.note
        chargeMicroCoulomb = record.chargeMicroCoulomb; elapsedSeconds = record.elapsedSeconds
        self.setup = setup
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { value in
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(value)
        }.suggestedFileName("experiment.json")
    }
}

/// A run in a list.
struct RunRow: View {
    let record: ExperimentRecord
    /// The project page already shows the reaction.
    var showsReaction = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(record.title).font(.headline)
            if showsReaction { Text(record.reactionLabel).font(.subheadline) }
            Text(record.date, format: .dateTime.year().month().day().hour().minute())
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

extension ExperimentRecord {
    var reactionLabel: String {
        guard let text = setup?.reactionText else { return "Unreadable setup" }
        return (try? Reaction(notation: text))?.label ?? text
    }
}

/// Logs a run, or edits the notes and totals of one.
struct NewExperimentSheet: View {
    var record: ExperimentRecord? = nil
    /// The project a new run belongs to, with its content for the choice of the setup.
    var project: ProjectRecord? = nil
    var content: ProjectContent? = nil
    @Environment(Workbench.self) private var workbench
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var note = ""
    @State private var charge = 0.0
    @State private var seconds = 0.0
    @State private var error: String?
    @State private var source = SetupSource.project(nil)
    @State private var projectID: UUID?
    @Query(sort: \ProjectRecord.title) private var projects: [ProjectRecord]

    /// Where the setup saved with a new run comes from: the project, at one of its planned energies, or the tools.
    private enum SetupSource: Hashable { case project(PlannedPoint?), tools }

    private var newSetup: ExperimentSetup {
        if case .project(let point) = source, let content { return content.setup(at: point) }
        return ExperimentSetup(workbench)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Run / setup") {
                    TextField("Name or run number", text: $title)
                    if let record {
                        Text(record.reactionLabel).font(.headline)
                    } else {
                        let setup = newSetup
                        Text("\(setup.reactionText) at \(Fmt.keV(setup.beamEnergy)) keV").font(.headline)
                        if let content {
                            Picker("Setup", selection: $source) {
                                Text("Project setup").tag(SetupSource.project(nil))
                                ForEach(content.run.points) { p in
                                    Text("Planned point, \(Fmt.keV(p.energy)) keV").tag(SetupSource.project(p))
                                }
                                Text("Current setup of the tools").tag(SetupSource.tools)
                            }
                        }
                    }
                    if !projects.isEmpty {
                        Picker("Project", selection: $projectID) {
                            Text("None").tag(UUID?.none)
                            ForEach(projects) { Text($0.title).tag(UUID?.some($0.identifier)) }
                        }
                    }
                    TextField("Target ID, detector position, observations…", text: $note, axis: .vertical)
                        .lineLimit(4...10)
                }
                Section {
                    NumberField(title: "Integrated charge", value: $charge, unit: "µC", range: 0...1e15)
                    NumberField(title: "Elapsed time", value: $seconds, unit: "s", range: 0...1e12)
                } header: { Text("Measured run totals (optional)") } footer: { Group {
                    Text("Measured totals; leave zero if not measured.")
                }.wrappingFooter() }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .groupedForm()
            .navigationTitle(record == nil ? "Log a run" : "Edit run")
            .inlineTitle()
            .onAppear {
                if let record {
                    // A deleted project leaves the run on its own.
                    projectID = projects.contains { $0.identifier == record.projectID } ? record.projectID : nil
                    title = record.title; note = record.note
                    charge = record.chargeMicroCoulomb; seconds = record.elapsedSeconds
                } else { projectID = project?.identifier }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (record == nil && (try? Reaction(notation: newSetup.reactionText)) == nil))
                }
            }
        }
        .environment(\.numberCommitDelay, .zero)
        .setupSheetSize()
    }
    private func save() {
        if let record {
            let old = (record.title, record.note, record.chargeMicroCoulomb, record.elapsedSeconds, record.projectID)
            record.title = title; record.note = note; record.chargeMicroCoulomb = charge; record.elapsedSeconds = seconds
            record.projectID = projectID
            do { try context.save(); dismiss() }
            catch {
                (record.title, record.note, record.chargeMicroCoulomb, record.elapsedSeconds, record.projectID) = old
                self.error = error.localizedDescription
            }
            return
        }
        var inserted: ExperimentRecord?
        do {
            let record = try ExperimentRecord(title: title, note: note, charge: charge, seconds: seconds, setup: newSetup)
            record.projectID = projectID
            context.insert(record); inserted = record
            try context.save(); dismiss()
        } catch {
            if let inserted { context.delete(inserted) }
            self.error = error.localizedDescription
        }
    }
}

struct ExperimentDetail: View {
    @Environment(Workbench.self) private var workbench
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let record: ExperimentRecord
    @State private var restoring = false
    @State private var deleting = false
    @State private var error: String?
    @State private var restored = false
    @State private var editing = false
    var body: some View {
        List {
            Section("Run record") {
                Text(record.title).font(.headline)
                Text(record.date, format: .dateTime)
                if !record.note.isEmpty { Text(record.note) }
                Button("Edit notes, totals & project", systemImage: "square.and.pencil") { editing = true }
                ValueRow(label: "Integrated charge", value: Fmt.significant(record.chargeMicroCoulomb), unit: "µC")
                ValueRow(label: "Elapsed time", value: Fmt.significant(record.elapsedSeconds), unit: "s")
                if record.elapsedSeconds > 0, record.chargeMicroCoulomb > 0 {
                    ValueRow(label: "Mean electrical current", value: Fmt.significant(record.chargeMicroCoulomb / record.elapsedSeconds), unit: "µA")
                }
            }
            if let setup = record.setup {
                Section("Saved setup") {
                    Text(setup.reactionText).font(.headline)
                    ValueRow(label: "Beam energy", value: Fmt.keV(setup.beamEnergy), unit: "keV")
                    Text("Target: \(setup.customTarget?.name ?? "reaction element")")
                    Text("\(setup.layersBefore.count) entrance layers · \(setup.layersAfter.count) backing layers")
                    Text("\(setup.spectrumSetup.lines.count) gamma lines · \(setup.spectrumSetup.foils.count) detector foils")
                    if record.chargeMicroCoulomb > 0 {
                        ValueRow(label: "Incident ions", value: Fmt.significant(Beam.particles(charge: record.chargeMicroCoulomb * 1e-6, chargeState: setup.chargeState)))
                    }
                    Button(restored ? "Restored — open Tools to calculate" : "Restore this setup", systemImage: "arrow.uturn.backward") { restoring = true }
                    if let export = ExperimentExport(record) {
                        ShareLink(item: export, preview: SharePreview(record.title)) {
                            Label("Export run & setup JSON", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            } else {
                Text("The saved setup could not be read; the notes are kept.").foregroundStyle(.orange)
            }
            if let error { Text(error).foregroundStyle(.red) }
            Button("Delete record", role: .destructive) { deleting = true }
        }
        .navigationTitle(record.title)
        .sheet(isPresented: $editing) { NewExperimentSheet(record: record) }
        .confirmationDialog("Replace the current shared setup? Save it first if you need it for another run.", isPresented: $restoring, titleVisibility: .visible) {
            Button("Restore setup") {
                do { try record.setup?.restore(to: workbench); restored = true }
                catch { self.error = error.localizedDescription }
            }
        }
        .confirmationDialog("Delete this saved run and setup?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                context.delete(record)
                do { try context.save(); dismiss() }
                catch { context.rollback(); self.error = error.localizedDescription }
            }
        }
    }
}
