import NucPhysKit
import SwiftUI

/// Which reactions the beam can start on the target, its layers and the usual contaminants, as a table of nuclei
/// against ejectiles.
struct OpenChannelsView: View {
    @Environment(Workbench.self) private var workbench
    @State private var selected: ExitChannel?
    @State private var rows: [Row] = []

    private struct Row: Identifiable {
        let nuclide: Nuclide, inSetup: Bool, channels: [ExitChannel]
        var id: Nuclide { nuclide }
        func channel(_ ejectile: String) -> ExitChannel? {
            channels.first { c in
                ejectile == "g" ? c.reaction.ejectile.isPhoton : c.reaction.ejectile.nuclide.map { $0 == MassTable.ame2020.nuclide(named: ejectile) } ?? false
            }
        }
    }

    private struct Input: Hashable { let reaction: Reaction?, materials: [StoppingTarget] }

    var body: some View {
        let materials = [workbench.stoppingTarget].compactMap { $0 } + (workbench.layersBefore + workbench.layersAfter).map(\.target)
        ToolList {
            if let r = workbench.reaction {
                let open = rows.filter(\.inSetup).flatMap(\.channels).filter { $0.isOpen(at: workbench.beamEnergy) }
                let neutrons = open.filter(\.emitsNeutron)
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(open.count) channel\(open.count == 1 ? "" : "s") open in your target and layers").font(.headline)
                        if neutrons.isEmpty {
                            Label("No neutron channel is open on them", systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            Label("Neutrons from \(neutrons.map(\.reaction.target.label).joined(separator: ", "))", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline).foregroundStyle(.red)
                        }
                    }
                    .padding(.vertical, 4)
                    table(rows.filter(\.inSetup))
                } header: { Text("\(r.projectile.reactionLabel) on your target and layers") }
                if let selected { detail(selected) }
                Section {
                    table(rows.filter { !$0.inSetup })
                } header: { Text("On usual contaminants") } footer: { Group {
                    Text("Green is an open channel, a red n an open neutron channel; a number is the threshold in MeV (lab). Energies only, from AME2020: an open channel can still be far too weak to see below the Coulomb barrier. Elastic and inelastic scattering and three-body channels such as ⁹Be(p,pn) are not in the table.")
                }.wrappingFooter() }
                Section {
                    NavigationLink(value: Route.tool(.backgrounds)) { Label("Known background lines", systemImage: Tool.backgrounds.symbol) }
                }
            } else {
                SetupUnavailable(title: "No valid reaction", symbol: "tablecells",
                                 message: workbench.reactionError?.localizedDescription ?? "The beam comes from the reaction of the setup.")
            }
        }
        .groupedList()
        .navigationTitle("Open Channels")
        .inlineTitle()
        .task(id: Input(reaction: workbench.reaction, materials: materials)) {
            guard let r = workbench.reaction else { rows = []; return }
            let new = await Task.detached(priority: .userInitiated) {
                ExitChannel.nuclei(target: r.target, materials: materials).map { n in
                    Row(nuclide: n.nuclide, inSetup: n.inSetup, channels: ExitChannel.all(target: n.nuclide, projectile: r.projectile))
                }
            }.value
            guard !Task.isCancelled else { return }
            rows = new
            if let s = selected, s.reaction.projectile != r.projectile { selected = nil }
        }
    }

    @ViewBuilder private func table(_ rows: [Row]) -> some View {
        // A channel written the other way round, such as d(³He,p)α, stands in the column of its lighter fragment.
        let columns = ExitChannel.ejectiles.filter { e in rows.contains { $0.channel(e) != nil } }
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .center, horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    Text("Nucleus").gridColumnAlignment(.leading).font(.caption).foregroundStyle(.secondary)
                    ForEach(columns, id: \.self) { Text(Self.name($0)).font(.subheadline.weight(.semibold)) }
                }
                ForEach(rows) { row in
                    GridRow {
                        Text(row.nuclide.label).font(.subheadline.weight(.medium)).padding(.trailing, 6)
                        ForEach(columns, id: \.self) { e in cell(row.channel(e)) }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private static func name(_ e: String) -> String { e == "g" ? "γ" : MassTable.ame2020.nuclide(named: e)?.reactionLabel ?? e }

    @ViewBuilder private func cell(_ c: ExitChannel?) -> some View {
        if let c {
            let open = c.isOpen(at: workbench.beamEnergy), tint: Color = c.emitsNeutron ? .red : .green
            Button { withAnimation(.smooth) { selected = selected == c ? nil : c } } label: {
                Group {
                    if open { Image(systemName: c.emitsNeutron ? "n.circle.fill" : "circle.fill").font(c.emitsNeutron ? .body : .footnote).foregroundStyle(tint) }
                    else { Text((c.threshold / 1000).formatted(.number.precision(.significantDigits(2)))).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                }
                .frame(minWidth: 38, minHeight: 32)
                .background(open ? AnyShapeStyle(tint.opacity(0.14)) : AnyShapeStyle(.fill.quaternary), in: .rect(cornerRadius: 8, style: .continuous))
                .overlay { if selected == c { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary, lineWidth: 1.5) } }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(c.reaction.label)
            .accessibilityValue(open ? "Open" : "Opens at \(Fmt.keV(c.threshold)) keV")
            .help(open ? "\(c.reaction.label) is open" : "\(c.reaction.label) opens at \(Fmt.keV(c.threshold)) keV")
        } else {
            Text("–").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
    }

    private func detail(_ c: ExitChannel) -> some View {
        Section {
            ValueRow(label: "Q value", value: Fmt.keV(c.qValue), unit: "keV")
            ValueRow(label: "Threshold", value: c.threshold > 0 ? Fmt.keV(c.threshold) : "none", unit: c.threshold > 0 ? "keV" : nil, note: "Lab")
            ChannelDataRows(reaction: c.reaction, energy: workbench.beamEnergy)
            if c.reaction != workbench.reaction {
                Button("Make it the current reaction", systemImage: "arrow.left.arrow.right") {
                    withAnimation(.smooth) { workbench.switchReaction(to: c.reaction.plainLabel) }
                }
            }
        } header: { Text(c.reaction.label) }
    }
}

/// Cross section of any channel at one beam energy: from an ENDF/B library on this device, and from the EXFOR
/// tables, which are only downloaded on request.
struct ChannelDataRows: View {
    let reaction: Reaction
    /// Laboratory, keV
    let energy: Double
    @State private var evaluated: (value: Double, groundStateOnly: Bool)?
    @State private var tables: [ExforDataset] = []
    @State private var measured: Measured?
    @State private var searching = false

    private struct Key: Hashable { let reaction: Reaction, energy: Double }
    private enum Measured { case none, found(low: Double, high: Double, tables: Int, closest: Double) }

    var body: some View {
        Group {
            if let evaluated {
                let v = Fmt.crossSection(evaluated.value)
                ValueRow(label: "Evaluated σ", value: v.value, unit: v.unit, note: evaluated.groundStateOnly ? "ENDF/B-VIII.1, to the ground state" : "ENDF/B-VIII.1")
            }
            switch measured {
            case .found(let low, let high, let n, let closest):
                let a = Fmt.crossSection(low), b = Fmt.crossSection(high)
                ValueRow(label: "Measured σ", value: low == high ? a.value : "\(a.value) \(a.unit) – \(b.value)", unit: b.unit,
                         note: "\(n) EXFOR table\(n == 1 ? "" : "s") within 5 %, closest at \(Fmt.keV(closest)) keV")
            case .some(.none): Text("No measured point within 5 % of \(Fmt.keV(energy)) keV").foregroundStyle(.secondary)
            case nil:
                if !tables.isEmpty {
                    Button { Task { await search() } } label: {
                        if searching { HStack(spacing: 8) { ProgressView(); Text("Reading EXFOR tables…") } }
                        else { Label("Find the measured σ at this energy", systemImage: "magnifyingglass") }
                    }
                    .disabled(searching)
                }
            }
            if tables.isEmpty {
                Text("No cross-section table in EXFOR").foregroundStyle(.secondary)
            } else {
                NavigationLink {
                    let c = ChargedChannel.entrance(reaction)
                    ExforChannelView(title: reaction.label, target: reaction.target, entrance: c.isCharged ? c : nil, datasets: tables)
                } label: { Label("\(tables.count) EXFOR table\(tables.count == 1 ? "" : "s")", systemImage: Tool.exfor.symbol) }
            }
        }
        .task(id: Key(reaction: reaction, energy: energy)) {
            measured = nil; evaluated = nil
            let index = await exforIndex(), r = reaction, e = energy
            tables = await Task.detached { index.datasets(for: r) }.value
            guard let library = EndfClient.Sublibrary(projectile: r.projectile),
                  let file = try? await EndfClient.shared.evaluation(library, target: r.target) else { return }
            if !Task.isCancelled { evaluated = file.crossSection(r, at: e) }
        }
    }

    /// At most 12 tables of the summed channel, the newest first in the index's order.
    private func search() async {
        searching = true
        defer { searching = false }
        let r = reaction, e = energy, channel = ChargedChannel.entrance(r)
        var values: [Double] = [], closest = Double.infinity, n = 0
        for d in tables.filter({ $0.level == nil }).prefix(12) {
            guard let t = try? await ExforClient.shared.table(d), t.qualifier != .upperLimit else { continue }
            let near = t.points(as: .crossSection, frame: .lab, channel: channel).filter { abs($0.energy - e) <= 0.05 * e && $0.value > 0 }
            guard let best = near.min(by: { abs($0.energy - e) < abs($1.energy - e) }) else { continue }
            values.append(best.value); n += 1
            if abs(best.energy - e) < abs(closest - e) { closest = best.energy }
        }
        guard r == reaction, e == energy else { return }
        measured = values.isEmpty ? Measured.none : .found(low: values.min()!, high: values.max()!, tables: n, closest: closest)
    }
}
