import NucPhysKit
import SwiftUI

/// Edits the shared setup. Works on a draft; Done commits, Cancel discards.
struct ReactionSetupSheet: View {
    @Environment(Workbench.self) private var workbench
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var guided = true
    @State private var targetText = "12C"
    @State private var projectileText = "p"
    @State private var ejectileText = "g"
    @State private var residualText = ""
    private var notation: String {
        guided ? "\(targetText)(\(projectileText),\(ejectileText))\(residualText)" : text
    }
    @State private var beam: Double = 0
    @State private var excitation: Double = 0
    /// nil: the reaction's target element.
    @State private var material: StoppingTarget?
    @State private var thickness: Double = 0
    @State private var tilt: Double = 0
    @State private var abundance: Double = 100
    @State private var editingMaterial = false
    @State private var pickedPreset = 0
    /// The last reaction that parsed: typing passes through unparseable text, which must not hide a change.
    @State private var lastReaction: Reaction?
    @FocusState private var notationFocused: Bool

    private var parsed: Result<Reaction, ReactionError> { Workbench.parse(notation) }
    private var reaction: Reaction? { try? parsed.get() }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Reaction entry", selection: $guided) {
                        Text("Builder").tag(true)
                        Text("Notation").tag(false)
                    }.pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: guided) { old, _ in
                        if old { text = "\(targetText)(\(projectileText),\(ejectileText))\(residualText)" }
                        else { loadFields(text) }
                    }
                    if guided {
                        LabeledContent("Target isotope") { TextField("14N", text: $targetText).notationInput().multilineTextAlignment(.trailing).rowField(width: 140) }
                        LabeledContent("Projectile") { TextField("p or 12C", text: $projectileText).notationInput().multilineTextAlignment(.trailing).rowField(width: 140) }
                        LabeledContent("Ejectile") { TextField("g, n or a", text: $ejectileText).notationInput().multilineTextAlignment(.trailing).rowField(width: 140) }
                        LabeledContent("Residual") { TextField("Automatic", text: $residualText).notationInput().multilineTextAlignment(.trailing).rowField(width: 140) }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        if !guided { TextField("12C(p,g)13N", text: $text)
                            .font(.system(.title3, design: .monospaced))
                            .notationInput()
                            .focused($notationFocused)
                            .submitLabel(.done) }
                        preview
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Reaction")
                } footer: { Group {
                    Text("Light ions p d t h a n, photon g. Leave the residual empty to infer it.")
                }.wrappingFooter() }

                if let r = reaction {
                    Section {
                        Button {
                            withAnimation(.smooth) { workbench.toggleSaved(r) }
                        } label: {
                            Label(workbench.isSaved(r) ? "Remove \(r.label) from My Reactions" : "Add \(r.label) to My Reactions",
                                  systemImage: workbench.isSaved(r) ? "star.slash" : "star")
                        }
                    }
                }

                if !workbench.savedReactions.isEmpty {
                    chipSection("My reactions", workbench.savedReactions, removable: true)
                }
                let recent = workbench.recentReactions.filter { !workbench.savedReactions.contains($0) }
                if !recent.isEmpty {
                    chipSection("Recent", Array(recent.prefix(8)), removable: false)
                }

                Section("Energies") {
                    EnergyField(title: "Beam energy (lab)", keV: $beam, unit: workbench.energyUnit)
                    ResidualLevelField(residual: reaction?.residual, keV: $excitation, unit: workbench.energyUnit,
                                       maximum: reaction.map { TwoBodyKinematics(reaction: $0, beamEnergy: beam).centerOfMassEnergy + $0.qValue } ?? .infinity)
                }

                targetSection

                Section("Examples") {
                    ForEach(Presets.groups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                            FlowLayout(spacing: 8) {
                                ForEach(group.items, id: \.self) { item in
                                    presetChip(item)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

            }
            .groupedForm()
            .scrollDismissesKeyboard(.interactively)
            .keyboardDoneButton()
            .navigationTitle("Setup")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", role: .confirm) { commit() }
                        .disabled(reaction == nil || !beam.isFinite || beam < 0 || !excitation.isFinite || excitation < 0)
                }
            }
            .sensoryFeedback(.selection, trigger: pickedPreset)
            .onChange(of: reaction) { _, new in
                // Abundance follows the reaction: its stored value, or the natural abundance.
                guard let new, new != lastReaction else { return }
                // A level belongs to its nucleus.
                if let old = lastReaction, old.residual != new.residual { excitation = 0 }
                if lastReaction != nil { abundance = workbench.astroProfile(for: new).isotopicAbundance }
                lastReaction = new
            }
        }
        .presentationDetents([.large])
        .environment(\.numberCommitDelay, .zero)
        .onAppear {
            lastReaction = workbench.reaction
            text = workbench.reactionText
            loadFields(text)
            beam = workbench.beamEnergy
            excitation = workbench.residualExcitation
            material = workbench.customTarget
            thickness = workbench.layerThickness
            tilt = workbench.layerAngle
            abundance = workbench.isotopicAbundance
        }
        .sheet(isPresented: $editingMaterial) {
            if let current = currentMaterial {
                TargetEditor(title: "Target", initial: current, thickness: thickness, reactionTarget: reactionElement) { t, d in
                    material = t == reactionElement ? nil : t
                    thickness = d
                }
            }
        }
    }

    // MARK: Target

    private var reactionElement: StoppingTarget? {
        guard let z = reaction?.target.z, (1...92).contains(z) else { return nil }
        return .element(z)
    }

    private var currentMaterial: StoppingTarget? { material ?? reactionElement }

    @ViewBuilder
    private var targetSection: some View {
        if let t = currentMaterial {
            Section {
                Button { editingMaterial = true } label: {
                    LabeledContent {
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    } label: {
                        Text(t.name).foregroundStyle(.primary)
                        Text(TargetSummary.line(t, reaction: material == nil))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tint(.primary)
                if let r = reaction, !t.components.contains(where: { $0.z == r.target.z }) {
                    HStack {
                        Label("No \(r.target.symbol) in \(t.name)", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Use \(r.target.symbol)") {
                            if let new = reactionElement { thickness = workbench.thicknessUnit.converted(thickness, from: t, to: new) }
                            material = nil
                        }.buttonStyle(.bordered).controlSize(.small)
                    }
                    .font(.subheadline)
                }
                ThicknessField(angstrom: $thickness, target: t, unit: Bindable(workbench).thicknessUnit)
                NumberField(title: "Tilt", value: $tilt, unit: "°", range: 0...89)
                NumberField(title: "\(reaction?.target.label ?? "Isotope") abundance", value: $abundance, unit: "%", range: 0...100)
            } header: {
                Text("Target")
            } footer: { Group {
                Text("Backings and covers: Energy Loss tool.")
            }.wrappingFooter() }
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch parsed {
        case .success(let r):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                ReactionTitle(reaction: r, font: .system(.headline, design: .rounded))
                Spacer()
                Text("Q = \(Fmt.energy(r.qValue, unit: workbench.energyUnit, uncertainty: r.qValueUncertainty)) \(workbench.energyUnit.label)")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            .transition(.opacity)
        case .failure(let e):
            Label(e.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(text.isEmpty ? .secondary : Color.orange)
                .transition(.opacity)
        }
    }

    private func chipSection(_ title: String, _ items: [String], removable: Bool) -> some View {
        Section {
            FlowLayout(spacing: 8) {
                ForEach(items, id: \.self) { item in
                    presetChip(item)
                        .contextMenu {
                            if removable {
                                Button("Remove from My Reactions", systemImage: "star.slash", role: .destructive) {
                                    withAnimation(.smooth) { workbench.removeSaved(item) }
                                }
                            }
                        }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(title)
        } footer: { Group {
            if removable { Text("\(GestureWords.hold) a reaction to remove it.") }
        }.wrappingFooter() }
    }

    private func presetChip(_ notation: String) -> some View {
        let r = try? Reaction(notation: notation)
        let selected = r != nil && r == reaction
        return Button {
            withAnimation(.smooth) {
                text = r?.plainLabel ?? notation
                loadFields(text)
            }
            pickedPreset += 1
        } label: {
            Text(r?.label ?? notation)
                .font(.system(.subheadline, design: .rounded, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? AnyShapeStyle(Color.accent) : AnyShapeStyle(.fill.tertiary), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func loadFields(_ notation: String) {
        guard let f = Self.fields(of: notation) else { return }
        (targetText, projectileText, ejectileText, residualText) = f
    }

    /// The four fields of a notation. A residual that follows from the rest is empty ("Automatic"), so that changing
    /// the target infers the new one.
    static func fields(of notation: String) -> (target: String, projectile: String, ejectile: String, residual: String)? {
        guard let open = notation.firstIndex(of: "("), let close = notation.firstIndex(of: ")"), open < close else { return nil }
        let pair = notation[notation.index(after: open)..<close].split(separator: ",", omittingEmptySubsequences: false)
        guard pair.count == 2 else { return nil }
        let inferred = try? Reaction(notation: String(notation[...close]))
        let residual = inferred != nil && inferred == (try? Reaction(notation: notation)) ? "" : String(notation[notation.index(after: close)...])
        return (String(notation[..<open]), String(pair[0]), String(pair[1]), residual)
    }

    private func commit() {
        guard let reaction else { return }
        workbench.reactionText = reaction.plainLabel
        workbench.beamEnergy = beam
        workbench.residualExcitation = excitation
        workbench.customTarget = material
        workbench.layerThickness = thickness
        workbench.layerAngle = tilt
        workbench.isotopicAbundance = abundance
        dismiss()
    }
}

enum Presets {
    struct Group { let title: String; let items: [String] }

    static let groups: [Group] = [
        Group(title: "Hydrogen burning", items: [
            "d(p,g)", "3He(a,g)", "7Be(p,g)", "12C(p,g)", "13C(p,g)", "14N(p,g)", "15N(p,g)", "15N(p,a)",
            "17O(p,g)", "17O(p,a)", "18O(p,g)", "19F(p,a)", "22Ne(p,g)", "23Na(p,g)", "25Mg(p,g)",
        ]),
        Group(title: "Helium & carbon burning, s-process", items: [
            "12C(a,g)", "14N(a,g)", "13C(a,n)", "22Ne(a,n)", "22Ne(a,g)", "12C(12C,a)", "12C(12C,p)",
        ]),
        Group(title: "BBN & light elements", items: [
            "d(a,g)", "d(d,n)", "d(d,p)", "7Li(p,a)", "6Li(p,g)", "10B(p,a)", "11B(p,a)",
        ]),
        Group(title: "Calibration & neutrons", items: [
            "27Al(p,g)", "7Li(p,n)", "t(d,n)", "197Au(p,p)", "197Au(a,a)",
        ]),
    ]
}

/// Wrapping horizontal layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, sub) in subviews.enumerated() {
            let size = sub.sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let last = rows.count - 1
            rows[last].width += rows[last].indices.isEmpty ? size.width : size.width + spacing
            rows[last].height = max(rows[last].height, size.height)
            rows[last].indices.append(i)
        }
        return rows
    }
}
