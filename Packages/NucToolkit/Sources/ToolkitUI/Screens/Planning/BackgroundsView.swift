import NucPhysKit
import SwiftUI

/// Beam-induced background expected for the current beam and target.
struct BackgroundsView: View {
    @Environment(Workbench.self) private var workbench
    @State private var library: BeamBackgroundLibrary?
    @State private var targets = TargetLibrary()
    @State private var scheme: LevelScheme?
    @State private var results: [BackgroundAssessment]?
    @State private var room: [(name: String, conflict: BackgroundAssessment.Conflict)] = []
    @State private var editingSetup = false
    @State private var showOthers = false

    /// Everything the assessment depends on.
    private struct Input: Hashable {
        let reaction: Reaction?
        let energy: Double
        let exitEnergy: Double
        let target: StoppingTarget?
        let layers: [StoppingTarget]
        let excitation: Double
        let scheme: LevelScheme?
        let resolution: ResolutionModel
        let geometry: GammaGeometry
        let loaded: Bool
    }

    var body: some View {
        let outcome = workbench.stackOutcome
        // An empty stack outcome means no charged beam or nothing to cross; a missing target layer, a stopped beam.
        let blocked = outcome != nil && outcome?.target == nil
        let energy = outcome?.target?.energyIn ?? workbench.beamEnergy
        let input = Input(reaction: workbench.reaction, energy: energy,
                          exitEnergy: outcome?.target.map { $0.stopped ? 0 : $0.energyOut } ?? energy,
                          target: workbench.stoppingTarget, layers: (workbench.layersBefore + workbench.layersAfter).map(\.target),
                          excitation: workbench.residualExcitation, scheme: scheme, resolution: workbench.resolutionModel,
                          geometry: workbench.spectrumSetup.geometry, loaded: library != nil)
        ToolList {
            if let library, library.backgrounds.isEmpty {
                ContentUnavailableView("No background data", systemImage: "exclamationmark.triangle", description: Text(library.loadError ?? ""))
            } else if let r = workbench.reaction {
                content(r, energy: energy, blocked: blocked)
            } else {
                ContentUnavailableView {
                    Label("No reaction", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Backgrounds depend on the beam, its energy and the target.")
                } actions: {
                    Button("Edit Setup") { editingSetup = true }.buttonStyle(.glassProminent)
                }
            }
        }
        .groupedList()
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneButton()
        .navigationTitle("Beam-Induced Background")
        .inlineTitle()
        .task {
            let loaded = await Task.detached { (BeamBackgroundLibrary.shared, TargetLibrary.shared) }.value
            targets = loaded.1
            library = loaded.0
        }
        .task(id: workbench.reaction?.residual) {
            scheme = nil
            if let residual = workbench.reaction?.residual { scheme = await LevelSchemeLoader.load(residual) }
        }
        .task(id: input) {
            guard let library, let r = input.reaction else { results = nil; return }
            let targets = targets
            let assessed = await Task.detached(priority: .userInitiated) {
                let q = BackgroundQuery(
                    reaction: r, energy: input.energy, exitEnergy: input.exitEnergy, target: input.target, layers: input.layers,
                    libraryTargets: targets.entries(for: r.target, like: input.target), resolution: input.resolution, geometry: input.geometry,
                    gammas: InBeamGamma.lines(r, beamEnergy: input.energy, excitation: input.excitation, scheme: input.scheme, geometry: input.geometry))
                return (library.assess(q), BeamBackgroundLibrary.roomConflicts(q))
            }.value
            guard !Task.isCancelled else { return }
            results = assessed.0
            room = assessed.1
        }
        .sheet(isPresented: $editingSetup) { ReactionSetupSheet() }
    }

    @ViewBuilder
    private func content(_ r: Reaction, energy: Double, blocked: Bool) -> some View {
        let all = results ?? []
        let overlapping = all.filter { !$0.conflicts.isEmpty }
        let rest = all.filter { $0.conflicts.isEmpty }
        let neutrons = rest.filter(\.producesNeutrons)
        let likely = rest.filter { $0.isLikely && !$0.producesNeutrons }
        let others = rest.filter { !$0.isLikely && !$0.producesNeutrons }

        Section {
            VStack(alignment: .leading, spacing: 8) {
                if results == nil {
                    ProgressView()
                } else if blocked {
                    Label("The beam stops before the target layer", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else {
                    Text(headline(all)).font(.headline)
                    let clashes = overlapping.count + room.count
                    if clashes > 0 {
                        Label("\(clashes) overlap\(clashes == 1 ? "s" : "") a γ ray of the reaction", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline).foregroundStyle(.red)
                    }
                }
            }
            .padding(.vertical, 4)
            ResidualLevelField(residual: r.residual, keV: Bindable(workbench).residualExcitation, unit: workbench.energyUnit,
                               maximum: TwoBodyKinematics(reaction: r, beamEnergy: energy).centerOfMassEnergy + r.qValue)
        } footer: { Group {
            Text(gammaNote(r))
        }.wrappingFooter() }

        if !overlapping.isEmpty || !room.isEmpty {
            Section("Overlaps your γ rays") {
                ForEach(overlapping) { row($0, energy) }
                ForEach(Array(room.enumerated()), id: \.offset) { _, c in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(c.name), room background").font(.body.weight(.semibold))
                        Label("\(Fmt.keV(c.conflict.background)) keV overlaps \(c.conflict.reactionLabel) at \(Fmt.keV(c.conflict.reaction)) keV", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.red)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        if !neutrons.isEmpty {
            Section("Neutron producers") { ForEach(neutrons) { row($0, energy) } }
        }
        if !likely.isEmpty {
            Section("Expected with this target") { ForEach(likely) { row($0, energy) } }
        }
        if !others.isEmpty {
            Section {
                DisclosureGroup("If the contaminant is present (\(others.count))", isExpanded: $showOthers) {
                    ForEach(others) { row($0, energy) }
                }
            }
        }
        Section {
            NavigationLink(value: Route.tool(.openChannels)) { Label("All open channels", systemImage: Tool.openChannels.symbol) }
            NavigationLink(value: Route.tool(.spectrum)) { Label("Detector Spectrum", systemImage: Tool.spectrum.symbol) }
        } footer: { Group {
            Text("Contaminants are found from your target, its layers and the library's known contaminants; the list is not complete. Rates depend on the amount of contaminant and are not estimated.")
        }.wrappingFooter() }
    }

    private func headline(_ all: [BackgroundAssessment]) -> String {
        let likely = all.filter(\.isLikely).count
        if all.isEmpty { return "No listed background is open at this energy" }
        if likely == 0 { return "\(all.count) open, none expected from this target" }
        return "\(likely) background\(likely == 1 ? "" : "s") expected from this target"
    }

    private func gammaNote(_ r: Reaction) -> String {
        if !r.ejectile.isPhoton && workbench.residualExcitation <= 1 {
            return "To the ground state the reaction emits no γ ray: choose a residual level to look for overlaps."
        }
        return "Overlaps are judged for the γ rays of this residual level, with the resolution set in Detector Response."
    }

    private func row(_ a: BackgroundAssessment, _ energy: Double) -> some View {
        BackgroundRow(assessment: a, energy: energy)
    }
}

private struct BackgroundRow: View {
    @Environment(Workbench.self) private var workbench
    let assessment: BackgroundAssessment
    let energy: Double

    var body: some View {
        let b = assessment.entry
        DisclosureGroup {
            ForEach(Array(assessment.gammas.enumerated()), id: \.offset) { _, g in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Fmt.keV(g.energyKeV)) keV").monospacedDigit()
                    if !g.note.isEmpty { Text(g.note).font(.caption).foregroundStyle(.secondary) }
                }
                .accessibilityElement(children: .combine)
            }
            if assessment.gammas.isEmpty { Text("No γ ray tabulated at this energy").foregroundStyle(.secondary) }
            TextBlock(title: "Resonances (lab, keV)", text: b.resonancesLabKeV.isEmpty ? "None tabulated"
                      : b.resonancesLabKeV.map { Fmt.significant($0) }.joined(separator: ", "))
            if let c = b.channel { ChannelDataRows(reaction: c, energy: energy) }
            if !b.reference.isEmpty || !b.doi.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reference for the reaction").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ReferenceRow(reference: b.reference, doi: b.doi)
                }
            }
            // Laboratory experience, not statements of the reference above.
            TextBlock(title: "General practice", text: [b.source.isEmpty ? "" : "Found in: \(b.source).",
                                                        b.mitigation.isEmpty ? "" : "To reduce it: \(b.mitigation)."]
                .filter { !$0.isEmpty }.joined(separator: "\n"))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(b.channel.map { label($0, b) } ?? b.reaction).font(.body.weight(.semibold))
                if !assessment.gammas.isEmpty {
                    Text("γ \(assessment.gammas.prefix(4).map { Fmt.keV($0.energyKeV) }.joined(separator: ", "))\(assessment.gammas.count > 4 ? "…" : "") keV")
                        .font(.subheadline).monospacedDigit()
                }
                ForEach(Array(assessment.conflicts.enumerated()), id: \.offset) { _, c in
                    Label("\(Fmt.keV(c.background)) keV overlaps \(c.reactionLabel) at \(Fmt.keV(c.reaction)) keV", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
                if let p = assessment.presenceText { Label(p, systemImage: "square.stack.3d.up").foregroundStyle(.secondary) }
                else if assessment.producesNeutrons { Label("Not expected from this target", systemImage: "square.stack.3d.up.slash").foregroundStyle(.secondary) }
                if let e = assessment.resonance { Label("Resonance at \(Fmt.keV(e)) keV", systemImage: "waveform.path.ecg").foregroundStyle(.secondary) }
                if assessment.producesNeutrons { Label("Neutrons at this energy", systemImage: "circle.dotted").foregroundStyle(.orange) }
                if assessment.thresholdUnknown { Label("Threshold not checked", systemImage: "questionmark.circle").foregroundStyle(.orange) }
            }
            .font(.caption)
        }
        if !assessment.gammas.isEmpty {
            let shown = workbench.spectrumSetup.shows(b)
            Button {
                if shown { workbench.spectrumSetup.remove(b) }
                else { workbench.spectrumSetup.add(b, beamEnergy: workbench.reactionEnergy) }
            } label: {
                Label(shown ? "In the detector spectrum" : "Add to detector spectrum", systemImage: shown ? "checkmark.circle.fill" : "plus.circle")
                    .font(.subheadline)
            }
            .accessibilityHint(shown ? "Removes \(b.reaction) from the spectrum" : "Adds the γ rays of \(b.reaction) to the spectrum")
        }
    }

    /// The channel with superscripts, keeping the γ of "(p,αγ)".
    private func label(_ c: Reaction, _ b: BeamBackground) -> String {
        let hasGamma = !c.ejectile.isPhoton && b.reaction.range(of: #"[gγ]\s*\)"#, options: .regularExpression) != nil
        let prime = b.reaction.contains { "'’′".contains($0) } ? "′" : ""
        return "\(c.target.label)(\(c.projectile.reactionLabel),\(c.ejectile.reactionLabel)\(prime)\(hasGamma ? "γ" : ""))\(c.residual.label)"
    }
}
