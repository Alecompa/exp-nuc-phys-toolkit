import NucPhysKit
import SwiftUI
import UniformTypeIdentifiers

/// Cross sections from TALYS for the setup's reaction. On the Mac the app runs an installed TALYS; elsewhere it
/// writes the input file and reads the output table.
struct TalysView: View {
    @Environment(Workbench.self) private var workbench
    @AppStorage("talys.min") private var minEnergy = 1000.0
    @AppStorage("talys.max") private var maxEnergy = 10000.0
    @AppStorage("talys.step") private var step = 250.0
    @State private var table: TalysJob.Table?
    /// Reaction the shown table was calculated for.
    @State private var tableReaction = ""
    @State private var message: String?
    @State private var running = false
    @State private var importing = false
    @State private var logY = true
    @State private var connected = false

    private var job: TalysJob? {
        workbench.reaction.map {
            TalysJob(projectile: $0.projectile, target: $0.target, minEnergy: minEnergy, maxEnergy: maxEnergy, step: step)
        }
    }

    var body: some View {
        ToolList {
            Section {
                ReactionTitle(reaction: workbench.reaction, fallback: workbench.reactionText)
                if let table {
                    ExforChart(series: [], quantity: .crossSection, frame: .lab, unit: workbench.energyUnit, logX: false, logY: logY,
                               curve: zip(table.energies, table.values).map { (x: $0, y: $1) }, curveLabel: table.source)
                        .padding(.vertical, 8)
                    if tableReaction != workbench.reaction?.plainLabel {
                        Label("Calculated for \(tableReaction), not for the current setup.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    Toggle("Logarithmic σ axis", isOn: $logY)
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
            }

            Section {
                EnergyField(title: "From", keV: $minEnergy, unit: workbench.energyUnit)
                EnergyField(title: "To", keV: $maxEnergy, unit: workbench.energyUnit)
                EnergyField(title: "Step", keV: $step, unit: workbench.energyUnit)
                #if os(macOS)
                Button(running ? "Running…" : "Run TALYS", systemImage: "play.fill") { Task { await run() } }
                    .disabled(running || !connected || job == nil)
                #endif
            } header: { Text("Beam energy (laboratory)") } footer: { Group {
                Text("TALYS gives the energy-averaged cross section of the Hauser–Feshbach statistical model, summed over the final levels of the residual. It has no single resonances: for light nuclei (A below about 20) or few open levels it is an order of magnitude at best.")
            }.wrappingFooter() }

            Section("Files") {
                if let input = try? job?.input() {
                    ShareLink(item: CSVFile(name: "talys_input", text: input), preview: SharePreview("talys.inp")) {
                        Label("Export the input file", systemImage: "square.and.arrow.up")
                    }
                    Button("Copy the input file", systemImage: "doc.on.doc") { Pasteboard.copy(input) }
                }
                Button("Open an output table…", systemImage: "folder") { importing = true }
                if let r = workbench.reaction, let n = r.residual as Nuclide? {
                    Text("The table of this reaction is \(TalysJob.residualFile(n)).").font(.footnote).foregroundStyle(.secondary)
                }
            }

            #if os(macOS)
            TalysConnectionSection(connected: $connected)
            #else
            Section("Run TALYS") {
                Text("iPhone and iPad cannot run TALYS. Run the input file on a computer and open the output table here, or use Gamow on the Mac, which runs an installed TALYS for you.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            #endif

            OtherCodesSection()
        }
        .navigationTitle("TALYS")
        .inlineTitle()
        .keyboardDoneButton()
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .plainText]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                table = try TalysJob.parse(String(decoding: Data(contentsOf: url), as: UTF8.self))
                // The table's own title names its reaction; the setup may be another one.
                tableReaction = table?.title ?? ""
                message = nil
            } catch { message = error.localizedDescription }
        }
        .notebookSnapshot {
            guard let table, let r = workbench.reaction, tableReaction == r.plainLabel else { return nil }
            var s = NotebookSnapshot(tool: .talys, title: r.label, subtitle: table.source)
            for (e, v) in zip(table.energies, table.values) {
                s.add("Cross section", "\(Fmt.keV(e)) keV", Fmt.significant(v * 1000), "mb")
            }
            return s
        }
    }

    #if os(macOS)
    private func run() async {
        guard let job, let r = workbench.reaction else { return }
        running = true
        defer { running = false }
        do {
            let text = try await TalysHelper.run(input: job.input(), table: TalysJob.residualFile(r.residual))
            guard !text.isEmpty else { throw TalysJob.Failure.noResult(r.label) }
            table = try TalysJob.parse(text)
            tableReaction = r.plainLabel
            message = nil
        } catch { message = error.localizedDescription }
    }
    #endif
}

#if os(macOS)
/// Starts the user's helper script. The app is sandboxed; `NSUserUnixTask` runs only scripts that the user has put
/// in the app's Application Scripts folder (Resources/gamow-codes.sh writes it).
enum TalysHelper {
    struct Failure: LocalizedError { let errorDescription: String? }

    static var url: URL? {
        try? FileManager.default.url(for: .applicationScriptsDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent("gamow-talys.sh")
    }
    static var isInstalled: Bool { url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    /// The installer script shipped with the app.
    static var installer: String? { ExternalCodes.talysInstaller }

    static func run(input: String, table: String) async throws -> String {
        guard let url, isInstalled else { throw Failure(errorDescription: "TALYS is not connected.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (inp, out, err) = (folder.appendingPathComponent("in"), folder.appendingPathComponent("out"), folder.appendingPathComponent("err"))
        try Data(input.utf8).write(to: inp)
        for f in [out, err] { try Data().write(to: f) }
        let task = try NSUserUnixTask(url: url)
        // Files, not pipes: a long error text cannot block the script.
        task.standardInput = try FileHandle(forReadingFrom: inp)
        task.standardOutput = try FileHandle(forWritingTo: out)
        task.standardError = try FileHandle(forWritingTo: err)
        do { try await task.execute(withArguments: [table]) }
        catch {
            let text = (try? String(contentsOf: err, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw text.isEmpty ? error : Failure(errorDescription: text)
        }
        return try String(contentsOf: out, encoding: .utf8)
    }
}

private struct TalysConnectionSection: View {
    @Binding var connected: Bool
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        Section {
            LabeledContent("Status") {
                StatusBadge(text: connected ? "Connected" : "Not connected",
                            symbol: connected ? "checkmark.circle.fill" : "bolt.slash.fill", tint: connected ? .green : .orange)
            }
            DisclosureGroup("Set up TALYS on this Mac") {
                Text("1. Save the set-up script and read it if you like: it is short.")
                Button("Save Set-Up Script…", systemImage: "square.and.arrow.down") { saving = true }
                Text("2. In Terminal, if TALYS is already installed:")
                command("zsh ~/Downloads/gamow-codes.sh connect /path/to/talys")
                Text("or to download and compile it (about 11 GB; needs git and gfortran, e.g. from “brew install gcc”):")
                command("zsh ~/Downloads/gamow-codes.sh install")
                Text("3. Come back and check the connection.")
                Button("Check Again", systemImage: "arrow.clockwise") { connected = TalysHelper.isInstalled }
                if let error { Text(error).foregroundStyle(.red) }
            }
        } header: { Text("Connection") } footer: { Group {
            Text("The script adds one file to Gamow's Application Scripts folder, the only place from which macOS lets a sandboxed app start other programs. Remove it with “gamow-codes.sh remove”.")
        }.wrappingFooter() }
        .onAppear { connected = TalysHelper.isInstalled }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            connected = TalysHelper.isInstalled
        }
        .fileExporter(isPresented: $saving, document: ScriptDocument(text: TalysHelper.installer ?? ""),
                      contentType: .shellScript, defaultFilename: "gamow-codes.sh") { r in
            if case .failure(let e) = r { error = e.localizedDescription } else { error = nil }
        }
    }

    private func command(_ text: String) -> some View {
        HStack {
            Text(text).font(.callout.monospaced()).textSelection(.enabled)
            Spacer()
            Button("Copy", systemImage: "doc.on.doc") { Pasteboard.copy(text) }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }
    }
}

private struct ScriptDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.shellScript]
    let text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
#endif

/// Where to get the other codes experimental nuclear physicists use.
private struct OtherCodesSection: View {
    var body: some View {
        Section {
            DisclosureGroup("Other nuclear codes") {
                ForEach(ExternalCodes.catalog) { c in
                    Link(destination: c.url) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).font(.body.weight(.medium))
                            Text(c.purpose).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } footer: { Group { Text("Links to the authors' pages. Gamow does not include or run these codes.") }.wrappingFooter() }
    }
}
