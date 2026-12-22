import NucPhysKit
import SwiftUI

/// Evaluated cross sections: ENDF/B-VIII.1 charged-particle files from the NNDC, or any ENDF-6 file.
struct EvaluatedDataView: View {
    @Environment(Workbench.self) private var workbench
    @State private var file: EndfFile?
    @State private var fileName: String?
    @State private var section: Int?
    @State private var targets: [(z: Int, a: Int)] = []
    @State private var downloaded = false
    @State private var working = false
    @State private var message: String?
    @State private var importing = false
    @State private var logX = true
    @State private var logY = true
    @State private var showMeasured = true
    @State private var measured: [ExforChart.Series] = []

    private var library: EndfClient.Sublibrary? { workbench.reaction.flatMap { EndfClient.Sublibrary(projectile: $0.projectile) } }
    /// An opened file can have a neutron beam; its elastic section is then a real cross section.
    private var charged: Bool { fileName == nil }
    private var projectile: String { fileName == nil ? library.map { ExforChannel.particleLabel($0.projectile) } ?? "z" : "z" }
    private var sections: [EndfFile.Section] { file?.plottable(chargedProjectile: charged) ?? [] }
    private var current: EndfFile.Section? { sections.first { $0.mt == section } }

    private struct Key: Hashable { let reaction: String; let downloaded: Bool }

    var body: some View {
        ToolList {
            Section {
                if let fileName {
                    LabeledContent("File", value: fileName)
                    Button("Back to the setup's reaction", systemImage: "arrow.uturn.backward") { self.fileName = nil; Task { await load() } }
                } else {
                    ReactionTitle(reaction: workbench.reaction, fallback: workbench.reactionText)
                }
                if let current {
                    ExforChart(series: fileName == nil && showMeasured ? measured : [], quantity: .crossSection, frame: .lab, unit: workbench.energyUnit,
                               logX: logX, logY: logY, curve: curve(current), curveLabel: "Evaluation")
                        .padding(.vertical, 8)
                    Picker("Reaction", selection: $section) {
                        ForEach(sections) { s in Text(EndfFile.label(mt: s.mt, projectile: projectile)).tag(Int?.some(s.mt)) }
                    }
                    if fileName == nil {
                        let v = Fmt.crossSection(current.value(at: workbench.beamEnergy))
                        ValueRow(label: "σ at the beam energy", value: v.value, unit: v.unit)
                        if !measured.isEmpty { Toggle("Measured data (EXFOR)", isOn: $showMeasured) }
                    }
                    ValueRow(label: "Q value in the file", value: Fmt.keV(current.qReaction, digits: 6), unit: "keV")
                    DisclosureGroup("Plot options") {
                        Toggle("Logarithmic energy axis", isOn: $logX)
                        Toggle("Logarithmic σ axis", isOn: $logY)
                    }
                    if file?.needsReconstruction == true {
                        Label("This file keeps its resonances as parameters, so the curve is incomplete in the resonance region. Process it with PREPRO or NJOY first.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                } else if working {
                    HStack(spacing: 10) { ProgressView(); Text("Working…").foregroundStyle(.secondary) }
                } else if let library, fileName == nil {
                    if downloaded {
                        Text("ENDF/B-VIII.1 has no usable evaluation for this beam and target. It has: \(targetList).").foregroundStyle(.secondary)
                    } else {
                        Text("Evaluated data for \(ExforChannel.particleLabel(library.projectile)) beams are not on this device yet.").foregroundStyle(.secondary)
                        Button("Download from the NNDC (\(library.downloadSize))", systemImage: "arrow.down.circle") { Task { await download(library) } }
                    }
                } else {
                    Text("ENDF/B-VIII.1 covers p, d, t, ³He and α beams.").foregroundStyle(.secondary)
                }
                if let message { Text(message).foregroundStyle(.red) }
            } footer: { Group {
                Text("ENDF/B-VIII.1 (NNDC, Brookhaven). Its charged-particle files cover mostly light targets and are made for transport calculations: check them against the measured data before using them at astrophysical energies.")
            }.wrappingFooter() }

            Section {
                Button("Open an ENDF-6 file…", systemImage: "folder") { importing = true }
                Link(destination: URL(string: "https://www.nndc.bnl.gov/sigma/")!) { Label("NNDC Sigma: neutron cross sections", systemImage: "safari") }
                Link(destination: URL(string: "https://www-nds.iaea.org/exfor/endf.htm")!) { Label("IAEA ENDF retrieval: TENDL, JENDL, JEFF…", systemImage: "safari") }
            } header: { Text("Other libraries") } footer: { Group {
                Text("Save a file from these pages and open it here. Only integrated cross sections (MF 3) are shown.")
            }.wrappingFooter() }
        }
        .navigationTitle("Evaluated Data")
        .inlineTitle()
        .toolbar {
            if let current {
                ToolbarItem(placement: .trailingBar) {
                    ShareLink(item: CSVFile(name: "endf_mt\(current.mt)", text: "E_lab_keV,sigma_b\n" + zip(current.energies, current.values)
                        .map { String(format: "%.8g,%.6g", $0, $1) }.joined(separator: "\n") + "\n"), preview: SharePreview("Evaluated cross section")) {
                        Label("Export CSV", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .task(id: Key(reaction: workbench.reaction?.plainLabel ?? "", downloaded: downloaded)) { if fileName == nil { await load() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .plainText]) { result in
            guard case .success(let url) = result else { return }
            Task { await open(url) }
        }
    }

    private var targetList: String {
        targets.map { "\(Superscript.digits($0.a))\(Elements.symbol(z: $0.z) ?? "")" }.joined(separator: ", ")
    }

    /// At most 1500 points: long evaluations are thinned for the chart only, sparse ones filled in by their interpolation law.
    private func curve(_ s: EndfFile.Section) -> [(x: Double, y: Double)] {
        if s.energies.count < 200 {
            return zip(s.energies, s.energies.dropFirst()).flatMap { a, b in
                (0..<6).map { let e = a + (b - a) * Double($0) / 6; return (x: e, y: s.value(at: e)) }
            } + (s.energies.last.map { [(x: $0, y: s.value(at: $0))] } ?? [])
        }
        let step = max(1, s.energies.count / 1500)
        return stride(from: 0, to: s.energies.count, by: step).map { (x: s.energies[$0], y: s.values[$0]) }
    }

    private func download(_ s: EndfClient.Sublibrary) async {
        working = true; message = nil
        do { try await EndfClient.shared.download(s); downloaded = true }
        catch { message = error.localizedDescription }
        working = false
    }

    private func load() async {
        file = nil; section = nil; measured = []; message = nil
        guard let r = workbench.reaction, let library else { downloaded = false; return }
        let here = await EndfClient.shared.isDownloaded(library)
        downloaded = here
        guard here else { return }
        targets = await EndfClient.shared.targets(library)
        do {
            let f = try await EndfClient.shared.evaluation(library, target: r.target)
            guard !Task.isCancelled else { return }
            file = f
        } catch { message = error.localizedDescription; return }
        section = preferred(r) ?? sections.first?.mt
        await loadMeasured(r)
    }

    private func preferred(_ r: Reaction) -> Int? { EndfFile.reactionTypes(r).first { mt in sections.contains { $0.mt == mt } } }

    /// Up to ten recent EXFOR tables of the setup's reaction, for comparison.
    private func loadMeasured(_ r: Reaction) async {
        guard preferred(r) != nil, let entrance = ChargedChannel(projectile: r.projectile, target: r.target) as ChargedChannel? else { return }
        let index = await exforIndex()
        let sets = index.datasets(for: r).filter { ($0.level ?? 0) == 0 }.prefix(10)
        var out: [ExforChart.Series] = []
        for (i, d) in sets.enumerated() {
            guard !Task.isCancelled else { return }
            guard let t = try? await ExforClient.shared.table(d) else { continue }
            out.append(.init(id: d.id, label: "\(d.author) (\(String(d.year)))", color: ExforPalette.color(i), upperLimit: t.qualifier == .upperLimit,
                             points: t.points(as: .crossSection, frame: .lab, channel: entrance)))
        }
        if !Task.isCancelled { measured = out }
    }

    private func open(_ url: URL) async {
        working = true; message = nil
        let result = await Task.detached(priority: .userInitiated) { () -> Result<EndfFile, Error> in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return Result { try EndfFile.parse(String(decoding: Data(contentsOf: url), as: UTF8.self)) }
        }.value
        working = false
        switch result {
        case .success(let f): file = f; fileName = url.lastPathComponent; measured = []; section = f.plottable(chargedProjectile: false).first?.mt
        case .failure(let e): message = e.localizedDescription
        }
    }
}
