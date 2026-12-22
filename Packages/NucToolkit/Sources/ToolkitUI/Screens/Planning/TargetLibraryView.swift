import NucPhysKit
import SwiftUI

/// Targets used in nuclear-astrophysics and low-energy experiments: those for the setup's isotope first.
struct TargetLibraryView: View {
    @Environment(Workbench.self) private var workbench
    @State private var library: TargetLibrary?
    @State private var query = ""

    var body: some View {
        List {
            if let library {
                if library.targets.isEmpty {
                    ContentUnavailableView("No target data", systemImage: "square.stack.3d.up", description: Text(library.loadError ?? ""))
                } else {
                    content(library)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .groupedList()
        .alwaysVisibleSearch(text: $query, prompt: "Element, isotope, formula, backing")
        .navigationTitle("Target Library")
        .inlineTitle()
        .task { library = await Task.detached { TargetLibrary.shared }.value }
    }

    @ViewBuilder
    private func content(_ library: TargetLibrary) -> some View {
        let shown = library.targets.filter { $0.contains(query) }
        if let r = workbench.reaction {
            let mine = library.entries(for: r.target).filter { $0.contains(query) }
            Section {
                ForEach(mine) { row($0) }
                if mine.isEmpty, query.isEmpty { Text("No \(r.target.label) target in the library.").foregroundStyle(.secondary) }
            } header: { Text("\(r.target.label) targets") }
        }
        if shown.isEmpty { ContentUnavailableView.search(text: query) }
        ForEach(TargetLibrary.byElement(shown), id: \.z) { group in
            Section(group.z.flatMap { Elements.name(z: $0) } ?? "Other") {
                ForEach(group.entries) { row($0) }
            }
        }
        Section {} footer: { Group {
            Text("Compiled from the cited papers, retrieved \(library.retrieved).")
        }.wrappingFooter() }
    }

    private func row(_ t: TargetEntry) -> some View {
        NavigationLink {
            TargetDetailView(entry: t).readableContentWidth()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(t.nuclide?.label ?? t.isotope) · \(t.material)").font(.body.weight(.medium))
                Text([t.form.capitalizedFirst, t.typicalThickness, ["", "none"].contains(t.backing.lowercased()) ? "" : "on \(t.backing)"].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct TargetDetailView: View {
    @Environment(Workbench.self) private var workbench
    let entry: TargetEntry
    @State private var loss: StoppingCalculator.EnergyLoss?
    @State private var lossFailed = false
    @State private var enteringDensity: DensityDraft?

    private struct DensityDraft: Identifiable {
        let id = UUID()
        let material: StoppingTarget
    }

    /// The layer the energy loss is computed for.
    private struct Layer: Hashable {
        let ion: StoppingIon
        let material: StoppingTarget
        /// Å
        let thickness: Double
        let energy: Double
        let angle: Double
        let label: String
    }

    var body: some View {
        let material = entry.stoppingMaterial()
        let layer = material?.density == .hostMissing ? nil : layer(material?.material)
        let unit = workbench.energyUnit
        ToolList {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(entry.nuclide?.label ?? entry.isotope) · \(entry.material)")
                        .font(.system(.title2, design: .rounded, weight: .semibold))
                    if let layer, let r = workbench.reaction {
                        if let loss {
                            HeroNumber(value: loss.stopped ? "Stopped" : Fmt.energy(loss.energyLoss, unit: unit, decimals: unit == .keV ? 1 : 3),
                                       unit: loss.stopped ? "" : unit.label, caption: "Energy loss of the \(r.projectile.reactionLabel) beam")
                            Text("\(Fmt.energy(layer.energy, unit: unit, decimals: unit == .keV ? 0 : 3)) \(unit.label) beam in \(layer.label)")
                                .font(.subheadline).foregroundStyle(.secondary)
                        } else if lossFailed {
                            Text("Beam energy outside the stopping tables").font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            ProgressView()
                        }
                    }
                }
                .padding(.vertical, 4)
                if let material { useButton(material.material, material.density) }
                else { Text("The composition cannot be used for stopping calculations.").foregroundStyle(.secondary) }
            } footer: { Group {
                if let material { Text(note(material.density)) }
            }.wrappingFooter() }

            Section("Target") {
                TextBlock(title: "Preparation", text: entry.preparation)
                TextBlock(title: "Backing", text: entry.backing)
                TextBlock(title: "Typical thickness", text: entry.typicalThickness)
                TextBlock(title: "Stability under beam", text: entry.stability)
                TextBlock(title: "Contaminants", text: entry.contaminants.map { MassTable.ame2020.nuclide(named: $0)?.label ?? $0 }.joined(separator: ", "))
                TextBlock(title: "Enrichment", text: entry.enrichment)
                TextBlock(title: "Used for", text: entry.usedFor)
            }
            Section {
                DisclosureGroup("Material properties") {
                    TextBlock(title: "Form", text: entry.form.capitalizedFirst)
                    TextBlock(title: "Formula", text: (try? ChemicalFormula(entry.formula))?.label ?? entry.formula)
                    TextBlock(title: "Bulk density", text: entry.density.map { "\(Fmt.significant($0)) g/cm³" } ?? "")
                    TextBlock(title: "Bulk melting point", text: entry.meltingPointC.map { "\(Fmt.significant($0)) °C" } ?? "")
                }
            }
            if !entry.reference.isEmpty || !entry.doi.isEmpty {
                Section("Reference") { ReferenceRow(reference: entry.reference, doi: entry.doi) }
            }
        }
        .groupedList()
        .navigationTitle(entry.material)
        .inlineTitle()
        .task(id: layer) {
            loss = nil; lossFailed = false
            guard let layer else { return }
            let result = await Task.detached(priority: .userInitiated) {
                try? StoppingCalculator(ion: layer.ion, target: layer.material)
                    .energyLoss(energy: layer.energy, thickness: layer.thickness, angle: layer.angle)
            }.value
            guard !Task.isCancelled else { return }
            loss = result; lossFailed = result == nil
        }
        .sheet(item: $enteringDensity) { draft in
            TargetEditor(title: "Target", initial: draft.material, thickness: nil) { t, _ in workbench.customTarget = t }
        }
    }

    @ViewBuilder
    private func useButton(_ material: StoppingTarget, _ density: TargetEntry.DensitySource) -> some View {
        if density == .missing || density == .hostMissing {
            Button { enteringDensity = DensityDraft(material: material) } label: {
                Label(density == .missing ? "Enter density and use as target" : "Enter composition and use as target", systemImage: "square.and.pencil")
            }
        } else if workbench.customTarget == material {
            Label("Target of your setup", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            // The layer thickness of the setup is left as it is.
            Button { withAnimation(.smooth) { workbench.customTarget = material } } label: {
                Label("Use as target", systemImage: "arrow.down.to.line")
            }
        }
    }

    private func note(_ density: TargetEntry.DensitySource) -> String {
        var parts: [String] = []
        switch density {
        case .library: parts.append("Uses the bulk density, \(Fmt.significant(entry.density ?? 0)) g/cm³; a deposited film can be less dense.")
        case .srim: parts.append("The library has no density: SRIM's \(Fmt.significant(entry.stoppingMaterial()?.material.density ?? 0)) g/cm³ is used.")
        case .hostMissing: parts.append("The library gives only the \(entry.nuclide?.label ?? entry.isotope), not how much of the host material holds it: enter the layer as a formula, e.g. with \(entry.backing.isEmpty ? "its host" : entry.backing), and its density.")
        case .missing: parts.append(entry.isGas ? "The gas density depends on your pressure." : "The library has no density for this material.")
        }
        let formula = try? ChemicalFormula(entry.formula)
        if let n = entry.nuclide, let part = formula?.parts.first(where: { $0.z == n.z }), part.massNumber == nil {
            parts.append("The composition is natural \(n.symbol): set the \(n.label) abundance of your material in Yield & Beam Time.")
        }
        if let n = entry.nuclide, let same = formula?.parts.filter({ $0.z == n.z }), same.count > 1 {
            parts.append("Enriched, not pure \(n.label): the formula carries the enrichment below. Where the source does not give the remainder, the most abundant other isotope is assumed.")
        }
        if let t = workbench.reaction?.target, let formula, !formula.parts.contains(where: { $0.z == t.z }) {
            parts.append("It contains no \(t.symbol), the target of \(workbench.reaction?.label ?? "your reaction").")
        }
        return parts.joined(separator: " ")
    }

    /// The typical thickness of the entry, or the setup's layer thickness when the entry gives none as a length.
    private func layer(_ material: StoppingTarget?) -> Layer? {
        guard var material, let ion = workbench.stoppingIon, workbench.beamEnergy > 0 else { return nil }
        let typical = TypicalThickness(entry.typicalThickness)
        let areal = typical.map { [.microgramCm2, .milligramCm2, .atoms1e15].contains($0.unit) } ?? false
        // The loss in a layer of given areal density does not depend on the density.
        if material.density <= 0 {
            guard areal else { return nil }
            material.density = 1e-3
        }
        let thickness: Double, label: String
        if let typical, areal || !entry.isGas {
            thickness = typical.unit.toAngstrom(typical.middle, target: material)
            label = "a typical layer of \(Fmt.significant(typical.middle, digits: 3)) \(typical.unit.rawValue)"
        } else {
            thickness = workbench.layerThickness
            let u = workbench.thicknessUnit
            label = "your layer of \(Fmt.significant(u.fromAngstrom(thickness, target: material), digits: 3)) \(u.rawValue)"
        }
        guard thickness > 0, thickness.isFinite else { return nil }
        return Layer(ion: ion, material: material, thickness: thickness, energy: workbench.beamEnergy, angle: workbench.layerAngle, label: label)
    }
}
