import NucPhysKit
import SwiftUI

/// One planned energy: time and counts first, then what differs from the project's setup.
struct PointRow: View {
    let point: PlannedPoint
    let estimate: PointEstimate?
    let unit: EnergyUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Side by side when it fits; stacked at large text sizes.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { energy; Spacer(minLength: 12); time }
                VStack(alignment: .leading, spacing: 2) { energy; time }
            }
            if let e = estimate, e.signalPerHour > 0 {
                Text("\(Fmt.significant(e.counts, digits: 3)) counts · \(Fmt.significant(100 * e.uncertainty, digits: 2)) % · \(Fmt.significant(e.signalPerHour, digits: 3)) counts/h")
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
            if !own.isEmpty { Text(own.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
            if !point.comment.isEmpty { Text(point.comment).font(.caption).foregroundStyle(.secondary) }
            if let note = estimate?.note {
                Label(note, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Edit this point")
    }

    private var energy: some View {
        Text("\(NumberEntry.format(point.energy / unit.scale)) \(unit.label)").font(.headline).monospacedDigit()
    }

    private var time: some View {
        HStack(spacing: 4) {
            if point.hours != nil { Image(systemName: "clock").font(.caption).accessibilityLabel("Fixed time") }
            Text(estimate.map { $0.hours.isFinite ? "\(Fmt.significant($0.hours, digits: 3)) h" : "no finite time" } ?? "…")
                .font(.headline).monospacedDigit()
        }
    }

    /// Values set for this point only.
    private var own: [String] {
        var s: [String] = []
        if let t = point.target { s.append(t.name) }
        if let x = point.thickness { let l = Fmt.length(x); s.append("\(l.value) \(l.unit)") }
        if let i = point.current { s.append("\(Fmt.significant(i)) µA") }
        switch point.source {
        case .sFactor: break
        case .crossSection(let barn): let c = Fmt.crossSection(barn); s.append("σ = \(c.value) \(c.unit)")
        case .resonance(let e, let wg): s.append("Resonance at \(Fmt.keV(e)) keV, ωγ = \(Fmt.significant(wg)) eV")
        }
        return s
    }
}

/// Edits a planned energy on a draft. Values that are switched off follow the project.
struct PointEditor: View {
    let setup: ExperimentSetup
    let isNew: Bool
    let save: (PlannedPoint) -> Void
    let delete: () -> Void

    private enum Source: String, CaseIterable, Identifiable {
        case sFactor = "S factor", crossSection = "Cross section", resonance = "Resonance"
        var id: String { rawValue }
    }

    @Environment(Workbench.self) private var workbench
    @Environment(\.dismiss) private var dismiss
    @State private var point: PlannedPoint
    @State private var source: Source
    @State private var sigma = 1.0
    @State private var sigmaUnit = CrossSectionUnit.nb
    @State private var resonanceEnergy: Double
    @State private var strength = 1e-3
    @State private var editingTarget = false

    init(point: PlannedPoint, setup: ExperimentSetup, isNew: Bool, save: @escaping (PlannedPoint) -> Void, delete: @escaping () -> Void) {
        self.setup = setup; self.isNew = isNew; self.save = save; self.delete = delete
        _point = State(initialValue: point)
        _resonanceEnergy = State(initialValue: point.energy)
        switch point.source {
        case .sFactor: _source = State(initialValue: .sFactor)
        case .crossSection(let barn):
            _source = State(initialValue: .crossSection)
            _sigma = State(initialValue: barn / CrossSectionUnit.nb.scale)
        case .resonance(let e, let wg):
            _source = State(initialValue: .resonance)
            _resonanceEnergy = State(initialValue: e)
            _strength = State(initialValue: wg)
        }
    }

    private var projectTarget: StoppingTarget? {
        if let t = setup.customTarget { return t }
        guard let z = (try? Reaction(notation: setup.reactionText))?.target.z, (1...92).contains(z) else { return nil }
        return .element(z)
    }
    private var material: StoppingTarget? { point.target ?? projectTarget }

    var body: some View {
        @Bindable var workbench = workbench
        NavigationStack {
            Form {
                Section {
                    EnergyField(title: "Beam energy (lab)", keV: $point.energy, unit: workbench.energyUnit)
                    Toggle("Fix the beam time", isOn: Binding(get: { point.hours != nil }, set: { point.hours = $0 ? 8 : nil }))
                    if point.hours != nil {
                        NumberField(title: "Beam time", value: Binding(get: { point.hours ?? 0 }, set: { point.hours = $0 }), unit: "h", range: 0...1e5)
                    }
                } footer: { Group {
                    Text("Otherwise the time is the one that reaches the statistics goal.")
                }.wrappingFooter() }

                Section("Cross section") {
                    Picker("From", selection: $source) {
                        ForEach(Source.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .onChange(of: source) { _, new in
                        // At the beam energy itself the resonance would sit on the surface: start in mid-target.
                        guard new == .resonance, resonanceEnergy == point.energy,
                              let e = ProjectContent(setup: setup, run: RunPlan()).plan()?.estimate(point),
                              let hi = e.energyIn, let lo = e.energyOut else { return }
                        resonanceEnergy = ((hi + lo) / 2).rounded(toPlaces: 1)
                    }
                    switch source {
                    case .sFactor:
                        Text("The project's S(E), integrated over the energy loss in the target.").font(.footnote).foregroundStyle(.secondary)
                    case .crossSection:
                        ScientificField(title: "σ", value: $sigma)
                        Picker("Unit", selection: $sigmaUnit) {
                            ForEach(CrossSectionUnit.allCases) { Text($0.rawValue).tag($0) }
                        }
                    case .resonance:
                        NumberField(title: "E_R (lab)", value: $resonanceEnergy, unit: "keV", range: 1e-3...1e6)
                        ScientificField(title: "ωγ", value: $strength, unit: "eV")
                    }
                }

                Section("Only for this point") {
                    Toggle("Another target", isOn: Binding(get: { point.target != nil || point.thickness != nil }, set: { on in
                        point.target = on ? projectTarget : nil
                        point.thickness = on ? setup.layerThickness : nil
                    }))
                    if point.target != nil || point.thickness != nil, let material {
                        Button { editingTarget = true } label: {
                            LabeledContent("Material", value: material.name).contentShape(Rectangle())
                        }
                        .foregroundStyle(.primary)
                        .rowButton()
                        ThicknessField(angstrom: Binding(get: { point.thickness ?? setup.layerThickness }, set: { point.thickness = $0 }),
                                       target: material, unit: $workbench.thicknessUnit)
                    }
                    Toggle("Another beam current", isOn: Binding(get: { point.current != nil }, set: { point.current = $0 ? setup.beamCurrent : nil }))
                    if point.current != nil {
                        NumberField(title: "Current", value: Binding(get: { point.current ?? 0 }, set: { point.current = $0 }), unit: "µA", range: 0...1e6)
                    }
                }
                Section("Comment") {
                    TextField("Comment", text: $point.comment, prompt: Text("Purpose, detector position…"), axis: .vertical)
                        .labelsHidden().lineLimit(1...6)
                }
                if !isNew {
                    Button("Delete point", role: .destructive) { dismiss(); delete() }
                }
            }
            .groupedForm()
            .keyboardDoneButton()
            .navigationTitle(isNew ? "Add energy" : "Planned energy")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Done", action: commit).disabled(point.energy <= 0)
                }
            }
            .sheet(isPresented: $editingTarget) {
                if let material {
                    TargetEditor(title: "Target material", initial: material, thickness: nil, reactionTarget: projectTarget) { t, _ in point.target = t }
                }
            }
        }
        .environment(\.numberCommitDelay, .zero)
        .setupSheetSize()
    }

    private func commit() {
        var p = point
        switch source {
        case .sFactor: p.source = .sFactor
        case .crossSection: p.source = .crossSection(barn: sigma * sigmaUnit.scale)
        case .resonance: p.source = .resonance(labEnergy: resonanceEnergy, strength: strength)
        }
        save(p)
        dismiss()
    }
}

/// Adds evenly spaced energies.
struct ScanSheet: View {
    @State var start: Double
    let add: ([PlannedPoint]) -> Void
    @Environment(Workbench.self) private var workbench
    @Environment(\.dismiss) private var dismiss
    @State private var stop = 0.0
    @State private var step = 20.0

    private var points: [PlannedPoint] { PlannedPoint.scan(from: start, to: stop, step: step) }

    var body: some View {
        let count = points.count
        NavigationStack {
            Form {
                Section {
                    EnergyField(title: "First energy (lab)", keV: $start, unit: workbench.energyUnit)
                    EnergyField(title: "Last energy (lab)", keV: $stop, unit: workbench.energyUnit)
                    EnergyField(title: "Step", keV: $step, unit: workbench.energyUnit)
                } footer: { Group {
                    Text(count == 200 ? "200 points, the most in one scan." : "\(count) point\(count == 1 ? "" : "s").")
                }.wrappingFooter() }
            }
            .groupedForm()
            .keyboardDoneButton()
            .navigationTitle("Add energy scan")
            .inlineTitle()
            .onAppear { if stop == 0 { stop = start + 100 } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add(points); dismiss() }.disabled(count == 0)
                }
            }
        }
        .environment(\.numberCommitDelay, .zero)
        .setupSheetSize()
    }
}

/// Efficiency, background, goal, target limit and overhead: the same for all planned energies.
struct DetectionPlanSheet: View {
    @Binding var run: RunPlan
    /// γ-ray energy worked out from the reaction at the first planned energy.
    let automaticGamma: Double?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Efficiency from the detector curve", isOn: $run.detection.usesCurve)
                    if run.detection.usesCurve {
                        OptionalNumberField(title: "γ-ray energy", value: $run.detection.gammaEnergy, unit: "keV", range: 1...1e5,
                                            prompt: automaticGamma.map { Fmt.keV($0) } ?? "automatic")
                    } else {
                        OptionalNumberField(title: "Efficiency", value: $run.detection.efficiencyPercent, unit: "%", range: 0...100)
                    }
                    NumberField(title: "Branching", value: $run.detection.branchingPercent, unit: "%", range: 0...100)
                } header: { Text("Detection") } footer: { Group {
                    Text("The curve is the one of Detector Response saved with the project's setup. Without a γ-ray energy, the capture γ ray or the residual level is used.")
                }.wrappingFooter() }
                Section("Statistics") {
                    OptionalNumberField(title: "Background in peak", value: $run.detection.backgroundPerHour, unit: "counts/h", range: 0...1e12)
                    Toggle("Background from equal-time run", isOn: $run.detection.backgroundFromEqualTime)
                    NumberField(title: "Goal", value: $run.detection.goalPercent, unit: "%", range: 0.01...100)
                }
                Section {
                    OptionalNumberField(title: "Target power limit", value: $run.powerLimit, unit: "W", range: 0...1e9)
                    NumberField(title: "Overhead", value: $run.overheadHours, unit: "h", range: 0...1e5)
                    OptionalNumberField(title: "Beam time available", value: $run.availableHours, unit: "h", range: 0...1e5)
                } header: { Text("Beam") } footer: { Group {
                    Text("Overhead: beam tuning, energy and target changes, calibrations.")
                }.wrappingFooter() }
            }
            .groupedForm()
            .keyboardDoneButton()
            .navigationTitle("Rate assumptions")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .environment(\.numberCommitDelay, .zero)
        .setupSheetSize()
    }
}

/// A number that may be unknown: an empty field is nil, not zero. Every keystroke counts, so that Done sees it.
struct OptionalNumberField: View {
    let title: String
    @Binding var value: Double?
    let unit: String
    let range: ClosedRange<Double>
    var prompt = "not set"
    @State private var text = ""
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(title) {
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 6) {
                    TextField(title, text: $text, prompt: Text(prompt))
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .decimalKeyboard()
                        .rowField()
                        .focused($focused)
                    Text(unit).foregroundStyle(.secondary)
                }
                if let problem { Text(problem).font(.caption2).foregroundStyle(.red) }
            }
        }
        .fieldRow()
        .onAppear { text = value.map { NumberEntry.format($0) } ?? "" }
        .onChange(of: text) {
            guard focused else { return }
            problem = nil
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { value = nil; return }
            switch NumberEntry.evaluate(text, in: range) {
            case .value(let v): value = v
            case .outOfRange: problem = NumberEntry.describe(range)
            case .unreadable: problem = "Not a number"
            }
        }
        .onChange(of: focused) {
            if !focused { problem = nil; text = value.map { NumberEntry.format($0) } ?? "" }
        }
    }
}
