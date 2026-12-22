import NucPhysKit
import SwiftData
import SwiftUI

/// One project: the beam time first, then the checks, the physics, the plan, the runs and the texts.
struct ProjectPage: View {
    @Bindable var project: ProjectRecord
    /// Pushes a tool on the navigation stack.
    let open: (Tool) -> Void
    let delete: () -> Void

    @Environment(Workbench.self) private var workbench
    @Environment(\.modelContext) private var context
    /// Working copy of the project's content; nil when the stored data cannot be read, and then never written back.
    @State private var content: ProjectContent?
    @State private var loaded = false
    @State private var evaluation: ProjectEvaluation?
    @State private var sheet: Sheet?
    @State private var draft: SetupDraft?
    @State private var opening: ToolRequest?
    @State private var updating = false
    @State private var deleting = false
    @State private var error: String?
    @Query private var runs: [ExperimentRecord]

    private enum Sheet: Identifiable {
        case point(PlannedPoint), newPoint, scan, detection, run
        var id: String {
            switch self {
            case .point(let p): p.id.uuidString
            case .newPoint: "new"
            case .scan: "scan"
            case .detection: "detection"
            case .run: "run"
            }
        }
    }
    /// A private copy of the shared setup, so that the setup sheet can edit the project without touching the tools.
    private struct SetupDraft: Identifiable { let id = UUID(); let workbench: Workbench }
    private struct EvaluationKey: Equatable { let content: ProjectContent?; let facility: String }
    private struct ToolRequest { let tool: Tool; let point: PlannedPoint? }

    init(project: ProjectRecord, open: @escaping (Tool) -> Void, delete: @escaping () -> Void) {
        self.project = project
        self.open = open
        self.delete = delete
        let id: UUID? = project.identifier
        _runs = Query(filter: #Predicate { $0.projectID == id }, sort: \.date, order: .reverse)
    }

    var body: some View {
        ToolList {
            if let content {
                summary(content)
                checkSection
                overviewSection(content)
                planSection(content)
            } else if loaded {
                Section {
                    Text(project.title).font(.headline)
                    Label("The setup and run plan of this project could not be read. The texts and runs are kept.",
                          systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            runSection.sideColumn()
            proposalSection.sideColumn()
            if content != nil { taskSection.sideColumn() }
            Section("Project") {
                TextField("Name", text: $project.title)
                Picker("Status", selection: Binding(get: { project.status }, set: { project.status = $0; project.modified = .now })) {
                    ForEach(ProjectStatus.allCases) { Text($0.title).tag($0) }
                }
                TextField("Notes", text: $project.notes, axis: .vertical).lineLimit(2...10)
                Button("Delete project…", role: .destructive) { deleting = true }
            }
            .sideColumn()
        }
        .groupedList()
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneButton()
        .navigationTitle(project.title)
        .inlineTitle()
        .toolbar {
            if let content, let plan = content.plan(facility: project.facilityID) {
                ToolbarItem(placement: .trailingBar) {
                    ProjectExportMenu(project: project, content: content, plan: plan, runs: runs)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            content = project.readContent()
            loaded = true
        }
        .onChange(of: content) { old, new in
            // The first change is the load itself.
            guard old != nil, let new else { return }
            do { try project.store(new) } catch { self.error = error.localizedDescription }
        }
        .onDisappear(perform: save)
        .task(id: EvaluationKey(content: content, facility: project.facilityID)) { await evaluate() }
        .sheet(item: $sheet) { sheetView($0) }
        .sheet(item: $draft, onDismiss: nil) { d in
            ReactionSetupSheet()
                .environment(d.workbench)
                .setupSheetSize()
                .onDisappear { adopt(d.workbench) }
        }
        .confirmationDialog("Replace the current setup of the tools?", isPresented: Binding(get: { opening != nil }, set: { if !$0 { opening = nil } }),
                            titleVisibility: .visible, presenting: opening) { request in
            Button("Replace and open \(request.tool.title)") { restore(request) }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text("This changes: \(changes(request.point).joined(separator: ", ")). Save the present setup in a project first if you still need it.")
        }
        .confirmationDialog("Take over the setup of the tools?", isPresented: $updating, titleVisibility: .visible) {
            Button("Update project") {
                content?.setup = ExperimentSetup(workbench)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This changes in the project: \((content.map { ExperimentSetup(workbench).differences(from: $0.setup) } ?? []).joined(separator: ", ")). The run plan stays.")
        }
        .confirmationDialog("Delete this project?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete project", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(runs.isEmpty ? "The setup, run plan and texts are lost." : "The setup, run plan and texts are lost. Its \(runs.count) run\(runs.count == 1 ? " is" : "s are") kept as runs without a project.")
        }
        .alert("Project", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    // MARK: Actions

    private func evaluate() async {
        guard let plan = content?.plan(facility: project.facilityID) else { evaluation = nil; return }
        // Typing changes the content several times a second.
        if evaluation != nil { do { try await Task.sleep(for: .milliseconds(200)) } catch { return } }
        let result = await Task.detached(priority: .userInitiated) { plan.evaluate() }.value
        guard !Task.isCancelled else { return }
        evaluation = result
    }

    private func save() {
        do { try context.save() } catch { self.error = error.localizedDescription }
    }

    private func editSetup() {
        guard let content else { return }
        let suite = "gamow.projectDraft"
        guard let defaults = UserDefaults(suiteName: suite) else { return }
        defaults.removePersistentDomain(forName: suite)
        let copy = Workbench(defaults: defaults)
        do { try content.setup.restore(to: copy) } catch { self.error = error.localizedDescription; return }
        copy.energyUnit = workbench.energyUnit
        copy.thicknessUnit = workbench.thicknessUnit
        for text in workbench.savedReactions { if let r = try? Reaction(notation: text) { copy.toggleSaved(r) } }
        draft = SetupDraft(workbench: copy)
    }

    /// Takes the edited setup back; Cancel leaves the copy as it was, so nothing changes.
    private func adopt(_ copy: Workbench) {
        workbench.thicknessUnit = copy.thicknessUnit
        for text in Set(copy.savedReactions).symmetricDifference(workbench.savedReactions) {
            if let r = try? Reaction(notation: text) { workbench.toggleSaved(r) }
        }
        guard let old = content, let r = copy.reaction else { return }
        var setup = ExperimentSetup(copy)
        guard setup != old.setup else { return }
        if setup.reactionText != old.setup.reactionText {
            setup.adoptProfile(workbench.astroProfile(for: r), projectile: r.projectile)
        }
        content?.setup = setup
    }

    private func changes(_ point: PlannedPoint?) -> [String] {
        content?.toolSetup(at: point, for: workbench).differences(from: ExperimentSetup(workbench)) ?? []
    }

    private func request(_ tool: Tool, at point: PlannedPoint? = nil) {
        if changes(point).isEmpty { open(tool) } else { opening = ToolRequest(tool: tool, point: point) }
    }

    private func restore(_ request: ToolRequest) {
        do { try content?.toolSetup(at: request.point, for: workbench).restore(to: workbench); open(request.tool) }
        catch { self.error = error.localizedDescription }
    }

    // MARK: Sections

    private static let tools: [Tool] = [.qValue, .kinematics, .energyLoss, .reactionRate, .yieldEstimate, .spectrum, .detector, .exfor, .levelScheme]

    @ViewBuilder private func summary(_ content: ProjectContent) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                ReactionTitle(reaction: try? Reaction(notation: content.setup.reactionText), fallback: content.setup.reactionText)
                if let e = evaluation, !e.points.isEmpty {
                    let hasTime = e.pointsWithoutTime < e.points.count
                    HeroNumber(value: hasTime ? Fmt.significant(e.totalHours, digits: 3) : "—", unit: hasTime ? "h" : "",
                               caption: "Total beam time")
                    if hasTime {
                        Text("\(NumberEntry.format(e.shifts)) shift\(e.shifts == 1 ? "" : "s") of 8 h").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if e.pointsWithoutTime > 0 {
                        Label("\(e.pointsWithoutTime) of \(e.points.count) points without a finite time are not included.", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.orange)
                    }
                    if content.sFactorIsPlaceholder, content.run.points.contains(where: { $0.source == .sFactor }) {
                        Label("Based on a placeholder S factor.", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                    }
                } else if evaluation == nil { ProgressView() }
            }
            .padding(.vertical, 6)
            Button("Edit setup", systemImage: "slider.horizontal.3", action: editSetup)
            Menu {
                ForEach(Self.tools) { tool in
                    Button(tool.title, systemImage: tool.symbol) { request(tool) }
                }
            } label: { Label("Open in tools", systemImage: "arrow.up.forward.square") }
            if !ExperimentSetup(workbench).differences(from: content.setup).isEmpty {
                Button("Take over the setup of the tools…", systemImage: "arrow.down.doc") { updating = true }
            }
        }
    }

    @ViewBuilder private var checkSection: some View {
        if let e = evaluation {
            let rest = e.checks.filter { $0.status != .warn }
            Section("Cross-check") {
                ForEach(e.warnings) { CheckRow(check: $0) }
                if !rest.isEmpty {
                    DisclosureGroup {
                        ForEach(rest) { CheckRow(check: $0) }
                    } label: {
                        Label(e.warnings.isEmpty ? "No warnings in \(rest.count) checks" : "\(rest.count) other checks", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(e.warnings.isEmpty ? Color.green : Color.primary)
                    }
                }
            }
        }
    }

    @ViewBuilder private func overviewSection(_ content: ProjectContent) -> some View {
        if let o = evaluation?.overview, let r = try? Reaction(notation: content.setup.reactionText) {
            let unit = workbench.energyUnit
            let show = { (x: ClosedRange<Double>) -> String in
                let lo = Fmt.significant(x.lowerBound / unit.scale), hi = Fmt.significant(x.upperBound / unit.scale)
                return lo == hi ? lo : "\(lo)–\(hi)"
            }
            Section("Physics overview") {
                ValueRow(label: "Q value", value: Fmt.energy(o.qValue, unit: unit, uncertainty: o.qValueUncertainty),
                         uncertainty: Fmt.uncertainty(o.qValueUncertainty, unit: unit), unit: unit.label,
                         note: content.setup.residualExcitation > 0 ? "To the \(Fmt.keV(content.setup.residualExcitation)) keV level of \(r.residual.label)" : nil)
                if o.threshold > 0 { ValueRow(label: "Threshold (lab)", value: Fmt.energy(o.threshold, unit: unit), unit: unit.label) }
                if let cm = o.cmInTarget {
                    FactRow(label: "Energies in the target (c.m.)", value: show(cm), unit: unit.label)
                }
                if let loss = o.energyLoss {
                    FactRow(label: "Energy loss in the target", value: show(loss), unit: unit.label)
                }
                if let w = o.gamowWindow {
                    FactRow(label: "Gamow window (c.m.)", value: show(w.lower...w.upper), unit: unit.label,
                             note: "Peak \(Fmt.keV(w.peak)) keV at T₉ = \(Fmt.significant(content.setup.temperatureT9, digits: 3))")
                }
                DisclosureGroup("More") {
                    if o.threshold == 0 { ValueRow(label: "Threshold (lab)", value: "none", note: "Exothermic") }
                    FactRow(label: "Beam energy (lab)", value: show(o.beamEnergies), unit: unit.label)
                    FactRow(label: "Beam energy (c.m.)", value: show(o.cmEnergies), unit: unit.label, note: "Before any energy loss")
                    if let cn = o.compound, let ex = o.compoundExcitation {
                        FactRow(label: "Compound \(cn.label) excitation", value: show(ex), unit: unit.label)
                    }
                    ValueRow(label: "\(r.target.label) abundance", value: Fmt.significant(o.abundance), unit: "%",
                             note: o.naturalAbundance.map { $0 > 0 ? "Natural \(Fmt.significant($0)) % (NUBASE2020)" : "Not found in nature" } ?? "Not found in nature")
                    NumberField(title: "Temperature T₉", value: Binding(get: { self.content?.setup.temperatureT9 ?? 0.1 }, set: { self.content?.setup.temperatureT9 = $0 }),
                                unit: "GK", range: TemperatureControl.range)
                }
            }
        }
    }

    @ViewBuilder private func planSection(_ content: ProjectContent) -> some View {
        let estimates = Dictionary((evaluation?.points ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        Section {
            ForEach(content.run.points) { p in
                Button { sheet = .point(p) } label: { PointRow(point: p, estimate: estimates[p.id], unit: workbench.energyUnit) }
                    .foregroundStyle(.primary)
                    .rowButton()
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) { self.content?.run.points.removeAll { $0.id == p.id } }
                    }
                    .contextMenu {
                        Button("Open in Yield & Beam Time", systemImage: Tool.yieldEstimate.symbol) { request(.yieldEstimate, at: p) }
                        Button("Open in Energy Loss", systemImage: Tool.energyLoss.symbol) { request(.energyLoss, at: p) }
                        Button("Delete", systemImage: "trash", role: .destructive) { self.content?.run.points.removeAll { $0.id == p.id } }
                    }
            }
            Button("Add energy", systemImage: "plus") { sheet = .newPoint }
            Button("Add energy scan", systemImage: "chart.line.uptrend.xyaxis") { sheet = .scan }
            Button("Detection, target limit and overhead", systemImage: "gauge.with.dots.needle.50percent") { sheet = .detection }
        } header: { Text("Run plan") } footer: { Group {
            Text("Times without a clock symbol are the time needed for \(NumberEntry.format(content.run.detection.goalPercent, digits: 3)) % statistics.")
        }.wrappingFooter() }
    }

    @ViewBuilder private var runSection: some View {
        Section("Runs") {
            ForEach(runs) { r in NavigationLink(value: r) { RunRow(record: r, showsReaction: r.setup?.reactionText != project.reactionText) } }
            let charge = runs.reduce(0) { $0 + $1.chargeMicroCoulomb }
            if charge > 0 { ValueRow(label: "Measured charge, all runs", value: Fmt.significant(charge * 1e-6), unit: "C") }
            Button("Log a run", systemImage: "plus") { sheet = .run }
        }
    }

    private var proposalSection: some View {
        let missing = [project.motivation, project.objectives, project.method, project.facilityID, project.beamRequest, project.team, project.risks, project.references]
            .count { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return Section("Proposal") {
            NavigationLink { ProjectTextView(project: project) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Texts")
                    Text(missing == 0 ? "All sections written" : "\(missing) of 8 sections empty").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let plan = content?.plan(facility: project.facilityID) {
                NavigationLink { ProposalPreview(source: ProposalSource(text: project.proposalText, plan: plan)) } label: {
                    Text("Preview draft")
                }
            }
        }
    }

    private var taskSection: some View {
        Section("Tasks") {
            let tasks = Binding(get: { content?.tasks ?? [] }, set: { content?.tasks = $0 })
            ForEach(tasks) { $task in
                HStack(spacing: 12) {
                    Button { task.done.toggle() } label: {
                        Image(systemName: task.done ? "checkmark.circle.fill" : "circle").foregroundStyle(task.done ? Color.green : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(task.done ? "Done" : "Not done")
                    TextField("Task", text: $task.title, prompt: Text("Task"), axis: .vertical)
                        .labelsHidden()
                        .foregroundStyle(task.done ? .secondary : .primary)
                }
                .deletable { let id = task.id; content?.tasks.removeAll { $0.id == id } }
            }
            Button("Add task", systemImage: "plus") { content?.tasks.append(ProjectTask()) }
        }
    }

    @ViewBuilder private func sheetView(_ s: Sheet) -> some View {
        if let content {
            switch s {
            case .point(let p):
                PointEditor(point: p, setup: content.setup, isNew: false) { new in
                    if let i = self.content?.run.points.firstIndex(where: { $0.id == new.id }) { self.content?.run.points[i] = new }
                } delete: { self.content?.run.points.removeAll { $0.id == p.id } }
            case .newPoint:
                PointEditor(point: PlannedPoint(energy: content.run.points.last?.energy ?? content.setup.beamEnergy), setup: content.setup, isNew: true) {
                    self.content?.run.points.append($0)
                } delete: {}
            case .scan:
                ScanSheet(start: content.run.points.last?.energy ?? content.setup.beamEnergy) { self.content?.run.points += $0 }
            case .detection:
                DetectionPlanSheet(run: Binding(get: { self.content?.run ?? content.run }, set: { self.content?.run = $0 }),
                                   automaticGamma: evaluation?.points.compactMap(\.gammaEnergy).first)
            case .run:
                NewExperimentSheet(project: project, content: content)
            }
        }
    }
}

/// A label with a range of values: below the label when the two do not fit on one line.
private struct FactRow: View {
    let label: String
    let value: String
    let unit: String
    var note: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { Text(label).lineLimit(1); Spacer(minLength: 12); number.lineLimit(1) }
                VStack(alignment: .leading, spacing: 2) { Text(label); number }
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }

    private var number: some View {
        Text("\(value) \(Text(unit).foregroundStyle(.secondary))").monospacedDigit()
    }
}

private struct CheckRow: View {
    let check: ProjectCheck

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol.name).foregroundStyle(symbol.tint).accessibilityLabel(symbol.spoken)
            VStack(alignment: .leading, spacing: 2) {
                Text(check.title).font(.body.weight(.medium))
                Text(check.reason).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: (name: String, tint: Color, spoken: String) {
        switch check.status {
        case .warn: ("exclamationmark.triangle.fill", .orange, "Warning")
        case .pass: ("checkmark.circle.fill", .green, "Passed")
        case .info: ("info.circle.fill", .blue, "Note")
        }
    }
}
