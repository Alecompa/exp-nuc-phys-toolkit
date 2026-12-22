import NucPhysKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Projects, one per reaction measurement, and the runs that belong to none of them.
struct ProjectsView: View {
    @Environment(Workbench.self) private var workbench
    @Environment(\.modelContext) private var context
    @Query(sort: \ProjectRecord.modified, order: .reverse) private var projects: [ProjectRecord]
    @Query(sort: \ExperimentRecord.date, order: .reverse) private var records: [ExperimentRecord]
    @State private var path = NavigationPath()
    @State private var query = ""
    @State private var creating = false
    @State private var logging = false
    @State private var importing = false
    @State private var error: String?
    @Namespace private var zoom

    private var shownProjects: [ProjectRecord] {
        guard !query.isEmpty else { return projects }
        return projects.filter { p in
            [p.title, p.reactionText, p.facilityID, p.team, p.notes, p.status.title].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    /// Runs saved before projects existed, logged on their own, or left by a deleted project.
    private var looseRuns: [ExperimentRecord] {
        let known = Set(projects.map(\.identifier))
        return records.filter { r in
            (r.projectID.map { !known.contains($0) } ?? true)
                && (query.isEmpty || (r.title + r.note + r.reactionLabel + (r.setup?.reactionText ?? "")).localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if query.isEmpty {
                    Section {
                        Button("New project", systemImage: "plus.circle.fill") { creating = true }
                    }
                }
                let shown = shownProjects, runs = looseRuns
                if !shown.isEmpty {
                    Section("Projects") {
                        ForEach(shown) { p in
                            NavigationLink(value: p) { ProjectRow(project: p) }
                        }
                    }
                } else if projects.isEmpty, query.isEmpty {
                    ContentUnavailableView("No projects yet", systemImage: "flask",
                                           description: Text("A project keeps the setup, run plan, checks, runs and proposal text of one reaction together."))
                }
                if !runs.isEmpty {
                    Section("Runs without a project") {
                        ForEach(runs) { r in
                            NavigationLink(value: r) { RunRow(record: r) }
                        }
                    }
                }
                if !query.isEmpty, shown.isEmpty, runs.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .groupedList()
            .navigationTitle("Projects")
            .searchable(text: $query, prompt: "Project, run, reaction or notes")
            .toolbar {
                ToolbarItem(placement: .trailingBar) {
                    Menu {
                        Button("Log a run without a project", systemImage: "square.and.pencil") { logging = true }
                        Button("Import project (JSON)…", systemImage: "square.and.arrow.down") { importing = true }
                    } label: { Label("More", systemImage: "ellipsis.circle") }
                }
            }
            .navigationDestination(for: ProjectRecord.self) { p in
                ProjectPage(project: p, open: { path.append(Route.tool($0)) }, delete: { delete(p) }).readableContentWidth()
            }
            .navigationDestination(for: ExperimentRecord.self) { ExperimentDetail(record: $0).readableContentWidth() }
            .appDestinations(namespace: zoom)
            .sheet(isPresented: $creating) { NewProjectSheet { path.append($0) } }
            .sheet(isPresented: $logging) { NewExperimentSheet() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { load($0) }
            .alert("Projects", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
        .measuringToolWidth()
        #if DEBUG
        // Screenshot automation: GAMOW_DEMO_PROJECT=list or page makes a project of the setup when there is none (page opens it).
        .task {
            guard let demo = ProcessInfo.processInfo.environment["GAMOW_DEMO_PROJECT"], let r = workbench.reaction else { return }
            if projects.isEmpty, let p = try? ProjectRecord(title: r.label, content: .new(reaction: r, beamEnergy: workbench.beamEnergy, from: workbench)) {
                context.insert(p)
                try? context.save()
            }
            try? await Task.sleep(for: .milliseconds(500))
            if demo == "page", path.isEmpty, let p = projects.first { path.append(p) }
        }
        #endif
    }

    private func load(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            path.append(try ProjectFile.decode(Data(contentsOf: url)).insert(into: context))
        } catch { self.error = "The project could not be imported. \(error.localizedDescription)" }
    }

    /// Leaves the page first, so that it does not redraw a deleted record. The runs are kept.
    private func delete(_ project: ProjectRecord) {
        path = NavigationPath()
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            do { try ProjectRecord.delete(project, in: context) }
            catch { self.error = error.localizedDescription }
        }
    }
}

extension ProjectRecord {
    /// Deletes a project; its runs stay as runs without a project.
    @MainActor static func delete(_ project: ProjectRecord, in context: ModelContext) throws {
        let id: UUID? = project.identifier
        for run in try context.fetch(FetchDescriptor<ExperimentRecord>(predicate: #Predicate { $0.projectID == id })) { run.projectID = nil }
        context.delete(project)
        do { try context.save() } catch { context.rollback(); throw error }
    }
}

private struct ProjectRow: View {
    let project: ProjectRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(project.title).font(.headline)
            Text((try? Reaction(notation: project.reactionText))?.label ?? project.reactionText).font(.subheadline)
            StatusBadge(text: project.status.title, symbol: project.status.symbol, tint: project.status.tint)
            Text("Changed \(project.modified, format: .dateTime.year().month().day())")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Starts a project from the tools' setup or from a typed reaction.
private struct NewProjectSheet: View {
    let created: (ProjectRecord) -> Void
    @Environment(Workbench.self) private var workbench
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var usesCurrent = true
    @State private var notation = ""
    @State private var energy = 0.0
    @State private var error: String?

    private var parsed: Result<Reaction, ReactionError> { Workbench.parse(usesCurrent ? workbench.reactionText : notation) }
    private var reaction: Reaction? { try? parsed.get() }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Start from", selection: $usesCurrent) {
                        Text("Setup of the tools").tag(true)
                        Text("Another reaction").tag(false)
                    }
                    if !usesCurrent {
                        TextField("Reaction", text: $notation, prompt: Text("14N(p,g)15O"))
                            .font(.system(.title3, design: .monospaced))
                            .notationInput()
                    }
                    switch parsed {
                    case .success(let r):
                        Label(r.label, systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.headline)
                    case .failure(let e):
                        if usesCurrent || !notation.isEmpty {
                            Label(e.localizedDescription, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                    EnergyField(title: "Beam energy (lab)", keV: $energy, unit: workbench.energyUnit)
                } header: { Text("Reaction") } footer: { Group {
                    Text(usesCurrent ? "Copies the target, beam, S factor and detector of the tools. Later changes in the tools do not touch the project."
                                     : "Keeps the beam and detector of the tools. The target becomes the reaction's element unless the present material contains it.")
                }.wrappingFooter() }
                Section("Name") {
                    TextField("Name", text: $title, prompt: Text(reaction?.label ?? "Project name"))
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .groupedForm()
            .keyboardDoneButton()
            .navigationTitle("New project")
            .inlineTitle()
            .onAppear { energy = workbench.beamEnergy }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: create).disabled(reaction == nil || energy <= 0)
                }
            }
        }
        .environment(\.numberCommitDelay, .zero)
        .setupSheetSize()
    }

    private func create() {
        guard let reaction else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let project = try ProjectRecord(title: name.isEmpty ? reaction.label : name,
                                            content: .new(reaction: reaction, beamEnergy: energy, from: workbench))
            context.insert(project)
            do { try context.save() } catch { context.delete(project); throw error }
            dismiss()
            created(project)
        } catch { self.error = error.localizedDescription }
    }
}
