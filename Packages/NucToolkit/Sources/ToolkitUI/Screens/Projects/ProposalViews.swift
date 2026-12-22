import NucPhysKit
import SwiftUI
import UniformTypeIdentifiers

/// The user's text of the proposal. Empty sections are printed as TODO in the draft.
struct ProjectTextView: View {
    @Bindable var project: ProjectRecord
    @State private var facilities: [Facility] = []

    var body: some View {
        Form {
            section("Scientific motivation", $project.motivation, "What is not known, and what this measurement decides")
            section("Objectives", $project.objectives, "One per line")
            section("Method", $project.method, "Technique, detectors, normalisation")
            Section("Facility") {
                let listed = facilities.contains { $0.id == project.facilityID }
                Picker("Facility", selection: Binding(get: { listed ? project.facilityID : "" }, set: { project.facilityID = $0 })) {
                    Text("Not in the list").tag("")
                    ForEach(facilities) { Text("\($0.name), \($0.country)").tag($0.id) }
                }
                if !listed {
                    TextField("Name", text: $project.facilityID, prompt: Text("Laboratory and accelerator"))
                }
            }
            section("Beam request", $project.beamRequest, "Ion, energies, current, stability, dates")
            section("Team", $project.team, "Spokesperson, participants, institutes")
            section("Risks and mitigation", $project.risks, "One per line")
            section("References", $project.references, "One per line")
        }
        .groupedForm()
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneButton()
        .navigationTitle("Proposal texts")
        .inlineTitle()
        .task {
            facilities = await Task.detached { FacilityLibrary.shared.facilities.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }.value
        }
        .onChange(of: project.proposalText) { project.modified = .now }
    }

    private func section(_ title: String, _ text: Binding<String>, _ prompt: String) -> some View {
        Section(title) {
            TextField(title, text: text, prompt: Text(prompt), axis: .vertical).labelsHidden().lineLimit(3...20)
        }
    }
}

/// What a draft is made from. The draft itself is computed when it is shown or exported, so it always
/// matches the project.
struct ProposalSource: Hashable, Sendable {
    let text: ProposalText
    let plan: ProjectPlan
    func draft() -> ProposalDraft { ProposalDraft(text: text, plan: plan, evaluation: plan.evaluate()) }
}

struct ProposalPreview: View {
    let source: ProposalSource
    @State private var draft: ProposalDraft?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let draft {
                    ForEach(Array(draft.blocks.enumerated()), id: \.offset) { _, block in view(block) }
                } else { ProgressView() }
            }
            .textSelection(.enabled)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Proposal draft")
        .inlineTitle()
        .task(id: source) {
            let source = source
            draft = await Task.detached(priority: .userInitiated) { source.draft() }.value
        }
        .toolbar {
            if let draft {
                ToolbarItem(placement: .trailingBar) {
                    Button("Copy as Markdown", systemImage: "doc.on.doc") { Pasteboard.copy(draft.markdown) }
                }
            }
        }
    }

    @ViewBuilder private func view(_ block: ProposalDraft.Block) -> some View {
        switch block {
        case .title(let s): Text(s).font(.title2.bold()).accessibilityAddTraits(.isHeader)
        case .heading(let s): Text(s).font(.headline).padding(.top, 8).accessibilityAddTraits(.isHeader)
        case .paragraph(let s): Text(s)
        case .bullets(let items):
            ForEach(Array(items.enumerated()), id: \.offset) { _, s in Text("•  \(s)") }
        case .todo(let s): Label("TODO: \(s)", systemImage: "pencil.and.outline").foregroundStyle(.orange)
        case .table(let header, let rows) where header.count <= 2:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.first ?? "").font(.caption).foregroundStyle(.secondary)
                        Text(row.dropFirst().joined(separator: " "))
                    }
                }
            }
        case .table(let header, let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow { ForEach(Array(header.enumerated()), id: \.offset) { _, s in Text(s).fontWeight(.semibold) } }
                    Divider()
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow { ForEach(Array(row.enumerated()), id: \.offset) { _, s in Text(s).monospacedDigit() } }
                    }
                }
                .font(.footnote)
                .fixedSize()
                .padding(.bottom, 8)
            }
        }
    }
}

// MARK: - Export

/// The three files of a project. `ShareLink` sends them; "Save" writes them, which the Mac's share menu cannot.
struct ProjectExportMenu: View {
    let project: ProjectRecord
    let content: ProjectContent
    let plan: ProjectPlan
    let runs: [ExperimentRecord]
    @State private var saving = false
    @State private var document: ExportedDocument?
    @State private var type = UTType.pdf
    @State private var error: String?

    var body: some View {
        let source = ProposalSource(text: project.proposalText, plan: plan)
        let name = Self.fileName(project.title)
        Menu {
            Section("Proposal draft") {
                ShareLink(item: ProposalPDFFile(source: source, name: name), preview: SharePreview("\(project.title) (PDF)")) {
                    Label("Share PDF", systemImage: "doc.richtext")
                }
                ShareLink(item: ProposalMarkdownFile(source: source, name: name), preview: SharePreview("\(project.title) (Markdown)")) {
                    Label("Share Markdown", systemImage: "doc.plaintext")
                }
                Button("Save PDF…", systemImage: "square.and.arrow.down") { save(.pdf) { ProposalPDF.data(source.draft()) } }
                Button("Save Markdown…", systemImage: "square.and.arrow.down") { save(.gamowMarkdown) { Data(source.draft().markdown.utf8) } }
                Button("Save LaTeX…", systemImage: "square.and.arrow.down") { save(.gamowLatex) { Data(source.draft().latex.utf8) } }
            }
            Section("Project data") {
                let unreadable = runs.filter { $0.setup == nil }.count
                if unreadable > 0 {
                    Text("Left out of the JSON: \(unreadable) run\(unreadable == 1 ? "" : "s") whose saved setup cannot be read")
                }
                Button("Save project (JSON)…", systemImage: "square.and.arrow.down") {
                    let file = ProjectFile(project, content: content, runs: runs)
                    save(.json) { try file.encoded() }
                }
            }
        } label: { Label("Export", systemImage: "square.and.arrow.up") }
        .fileExporter(isPresented: $saving, document: document, contentType: type, defaultFilename: name) { result in
            if case .failure(let e) = result { error = e.localizedDescription }
            document = nil
        }
        .alert("Could not export", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func save(_ type: UTType, _ make: @escaping @Sendable () throws -> Data) {
        Task {
            do {
                document = ExportedDocument(data: try await Task.detached(priority: .userInitiated, operation: make).value)
                self.type = type
                saving = true
            } catch { self.error = error.localizedDescription }
        }
    }

    static func fileName(_ title: String) -> String {
        let s = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?*|\"<>").union(.newlines)).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "project" : String(s.prefix(80))
    }
}

extension UTType {
    static let gamowLatex = UTType(filenameExtension: "tex", conformingTo: .plainText) ?? .plainText
    static let gamowMarkdown = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
}

struct ExportedDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.pdf, .json, .gamowMarkdown, .gamowLatex, .plainText]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct ProposalPDFFile: Transferable {
    let source: ProposalSource
    let name: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { ProposalPDF.data($0.source.draft()) }
            .suggestedFileName { "\($0.name).pdf" }
    }
}

struct ProposalMarkdownFile: Transferable {
    let source: ProposalSource
    let name: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .gamowMarkdown) { Data($0.source.draft().markdown.utf8) }
            .suggestedFileName { "\($0.name).md" }
    }
}
