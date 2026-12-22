import NucPhysKit
import SwiftUI

/// What the setup bar offers besides the reaction.
struct SetupParts: OptionSet {
    let rawValue: Int
    static let energy = SetupParts(rawValue: 1)
    static let target = SetupParts(rawValue: 2)
    static let finalState = SetupParts(rawValue: 4)
    static let all: SetupParts = [.energy, .target, .finalState]
}

extension Tool {
    /// Parts of the shared setup the tool computes with; nil for tools that do not read the reaction (no bar).
    var setupParts: SetupParts? {
        switch self {
        case .qValue, .kinematics, .gammaDoppler, .spectrumAnalysis: [.energy, .finalState]
        case .rutherford, .stopping, .energyLoss, .resonanceStrength, .targets, .backgrounds, .openChannels: [.energy, .target]
        case .yieldEstimate, .spectrum, .simulation: .all
        case .sFactor, .penetrability, .beamCurrent, .angular, .evaluated, .levelScheme: .energy
        case .exfor, .gamowWindow, .reactionRate, .talys: []
        // Facilities puts the same controls into its list, next to what they select.
        case .detector, .sources, .decay, .constants, .units, .formulas, .facilities: nil
        }
    }
}

extension View {
    /// Pins the setup bar above a tool. Applied once, where a route becomes a screen (`appDestinations` and the Mac
    /// window), so a new tool gets the bar by listing what it uses in `Tool.setupParts` and draws no header of its own.
    @ViewBuilder func setupBar(for route: Route) -> some View {
        if case .tool(let tool) = route, let parts = tool.setupParts {
            contentMargins(.top, 10, for: .scrollContent)     // the bar separates enough
                .safeAreaBar(edge: .top) { SetupBar(parts: parts) }
                .keyboardDoneButton()
        } else {
            self
        }
    }
}

/// The shared setup in one or two lines: reaction (menu with my and recent reactions), beam energy (typed or
/// stepped in place), target layer and final state. Every change applies at once to all tools.
struct SetupBar: View {
    let parts: SetupParts
    @Environment(Workbench.self) private var workbench
    @State private var width: CGFloat = 0

    /// From this width everything fits on one line.
    static let oneLineWidth: CGFloat = 640

    private var hasDetails: Bool {
        parts.contains(.target) && workbench.stoppingTarget != nil
            || parts.contains(.finalState) && workbench.residualExcitation > 0
            || parts.contains(.energy) && workbench.isUsingTargetMeanEnergy
    }

    var body: some View {
        let wide = width >= Self.oneLineWidth
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ReactionMenu()
                if wide { details }
                Spacer(minLength: 4)
                if parts.contains(.energy) { BeamEnergyControl() }
            }
            if !wide, hasDetails {
                ScrollView(.horizontal, showsIndicators: false) { details }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // Like a system bar: it stays small enough to leave room for the content, and the largest sizes get the
        // system's large-content viewer instead.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Setup")
    }

    private var details: some View {
        HStack(spacing: 6) {
            if parts.contains(.target) { TargetChip() }
            if parts.contains(.finalState), workbench.residualExcitation > 0 { FinalStateChip() }
            if parts.contains(.energy), workbench.isUsingTargetMeanEnergy { MeanEnergyChip() }
        }
    }
}

/// The reaction as a menu: one tap opens it, a second one switches to a saved or recent reaction.
struct ReactionMenu: View {
    var font: Font = .system(.headline, design: .rounded, weight: .semibold)
    @Environment(Workbench.self) private var workbench
    @State private var editing = false

    var body: some View {
        Menu {
            Button("Edit Setup…", systemImage: "slider.horizontal.3") { editing = true }
            if let r = workbench.reaction {
                Button(workbench.isSaved(r) ? "Remove from My Reactions" : "Add to My Reactions",
                       systemImage: workbench.isSaved(r) ? "star.slash" : "star") { workbench.toggleSaved(r) }
            }
            let saved = workbench.savedReactions.filter { $0 != workbench.reaction?.plainLabel }
            if !saved.isEmpty { Section("My Reactions") { items(saved) } }
            let recent = workbench.recentReactions.filter { !workbench.savedReactions.contains($0) && $0 != workbench.reaction?.plainLabel }
            if !recent.isEmpty { Section("Recent") { items(Array(recent.prefix(8))) } }
        } label: {
            HStack(spacing: 5) {
                Text(workbench.reaction?.label ?? workbench.reactionText).font(font).lineLimit(1).minimumScaleFactor(0.75)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        #if os(macOS)
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .fixedSize()
        #else
        .menuStyle(.button)
        .buttonStyle(.plain)
        .frame(minHeight: 36)
        #endif
        .layoutPriority(1)
        .accessibilityLabel("Reaction, \(workbench.reaction.map(ReactionTitle.spoken) ?? "not valid")")
        .accessibilityHint("Switches or edits the reaction")
        .accessibilityShowsLargeContentViewer { Text(workbench.reaction?.label ?? workbench.reactionText) }
        .sensoryFeedback(.selection, trigger: workbench.reactionText)
        .sheet(isPresented: $editing) { ReactionSetupSheet().setupSheetSize() }
    }

    private func items(_ notations: [String]) -> some View {
        ForEach(notations, id: \.self) { n in
            Button((try? Reaction(notation: n))?.label ?? n) { withAnimation(.smooth) { workbench.switchReaction(to: n) } }
        }
    }
}

/// Beam energy of the shared setup: a field to type in, − and + (Mac: a stepper) and, on the unit, a menu with the
/// step and the unit. ↑ and ↓ step the energy while the field has the focus.
struct BeamEnergyControl: View {
    @Environment(Workbench.self) private var workbench
    @AppStorage("beam.step") private var step = 10.0     // keV
    @ScaledMetric private var width = 72.0
    private static let steps: [Double] = [1, 5, 10, 25, 50, 100, 500, 1000]

    var body: some View {
        @Bindable var workbench = workbench
        HStack(spacing: 4) {
            #if !os(macOS)
            stepButton("minus", up: false).disabled(workbench.beamEnergy <= 0)
            #endif
            NumericTextField(title: "Beam energy", value: Binding(
                get: { workbench.beamEnergy / workbench.energyUnit.scale },
                set: { workbench.beamEnergy = $0 * workbench.energyUnit.scale }
            ), range: 0...(1e9 / workbench.energyUnit.scale), width: width, onStep: { change(up: $0 > 0) })
            Menu {
                Picker("Step", selection: $step) {
                    ForEach(Self.steps, id: \.self) { Text("Step \(Int($0)) keV").tag($0) }
                }
                .pickerStyle(.inline)
                Picker("Unit", selection: $workbench.energyUnit) {
                    ForEach(EnergyUnit.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(workbench.energyUnit.label).foregroundStyle(.secondary).frame(minHeight: 28).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .help("Step size and energy unit")
            .accessibilityLabel("Step \(Int(step)) keV, unit \(workbench.energyUnit.label)")
            #if os(macOS)
            Stepper("Beam energy", onIncrement: { change(up: true) }, onDecrement: { change(up: false) })
                .labelsHidden()
                .help("Change the beam energy by \(Int(step)) keV (⌥⌘↑ and ⌥⌘↓)")
            #else
            stepButton("plus", up: true)
            #endif
        }
        #if !os(macOS)
        .padding(.horizontal, 2)
        .background(.fill.tertiary, in: .capsule)
        .sensoryFeedback(.selection, trigger: workbench.beamEnergy)
        #endif
        .fixedSize(horizontal: true, vertical: false)
    }

    private func stepButton(_ symbol: String, up: Bool) -> some View {
        Button { change(up: up) } label: {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).frame(width: 34, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .tint(.primary)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel("\(up ? "Raise" : "Lower") the beam energy by \(Int(step)) keV")
    }

    private func change(up: Bool) { workbench.stepBeamEnergy(up: up) }
}

extension Workbench {
    /// The next multiple of `step` above or below `energy` (never below zero): 149 keV with a 100 keV step goes
    /// down to 100 and up to 200.
    nonisolated static func steppedEnergy(_ energy: Double, step: Double, up: Bool) -> Double {
        let n = energy / step
        return max(0, (up ? (n + 1e-9).rounded(.down) + 1 : (n - 1e-9).rounded(.up) - 1) * step)
    }

    /// One step of the size chosen in the beam-energy control.
    func stepBeamEnergy(up: Bool) {
        let step = UserDefaults.standard.object(forKey: "beam.step") as? Double ?? 10
        withAnimation(.smooth) { beamEnergy = Self.steppedEnergy(beamEnergy, step: max(step, 1e-3), up: up) }
    }
}

extension ThicknessUnit {
    /// The length (Å) in `new` that has the same value in this unit as `angstrom` has in `old`: 10 µg/cm² of carbon
    /// become 10 µg/cm² of Ta₂O₅.
    func converted(_ angstrom: Double, from old: StoppingTarget, to new: StoppingTarget) -> Double {
        let a = toAngstrom(fromAngstrom(angstrom, target: old), target: new)
        return a.isFinite && a > 0 ? a : angstrom
    }
}

private struct SetupChip<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label
    var body: some View {
        Button(action: action) { label.font(.footnote.weight(.medium)).monospacedDigit().lineLimit(1) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .tint(.secondary)
            .foregroundStyle(.primary)
    }
}

/// Target layer: material and thickness; opens the target editor.
struct TargetChip: View {
    @Environment(Workbench.self) private var workbench
    @State private var editing = false

    var body: some View {
        if let t = workbench.stoppingTarget {
            SetupChip { editing = true } label: {
                Label("\(t.name), \(Fmt.significant(workbench.thicknessUnit.fromAngstrom(workbench.layerThickness, target: t), digits: 3)) \(workbench.thicknessUnit.rawValue)",
                      systemImage: "square.stack.3d.up")
            }
            .help("Edit the target material and thickness")
            .accessibilityHint("Edits the target")
            .sheet(isPresented: $editing) { TargetSheet(initial: t).setupSheetSize() }
        }
    }
}

struct FinalStateChip: View {
    @Environment(Workbench.self) private var workbench
    var body: some View {
        Menu {
            Button("Ground state") { withAnimation(.smooth) { workbench.residualExcitation = 0 } }
        } label: {
            Text("Eₓ \(Fmt.energy(workbench.residualExcitation, unit: workbench.energyUnit, decimals: workbench.energyUnit == .keV ? 1 : 4)) \(workbench.energyUnit.label)")
                .font(.footnote.weight(.medium)).monospacedDigit()
        }
        .setupChipMenu()
        .accessibilityLabel("Final state at \(Fmt.keV(workbench.residualExcitation)) keV")
    }
}

/// Shown while the tools compute at the mean energy in the target instead of the beam energy.
struct MeanEnergyChip: View {
    @Environment(Workbench.self) private var workbench
    var body: some View {
        Menu {
            Button("Use the beam energy") { withAnimation(.smooth) { workbench.useTargetMeanEnergy = false } }
        } label: {
            Text("Mean in target \(Fmt.energy(workbench.reactionEnergy, unit: workbench.energyUnit, decimals: workbench.energyUnit == .keV ? 1 : 4)) \(workbench.energyUnit.label)")
                .font(.footnote.weight(.medium)).monospacedDigit()
        }
        .setupChipMenu()
        .accessibilityHint("Tools compute at the mean energy in the target layer")
    }
}

private extension View {
    func setupChipMenu() -> some View {
        menuStyle(.button).menuIndicator(.hidden).buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
            .tint(.secondary).foregroundStyle(.primary).fixedSize()
    }
}

extension View {
    /// Mac sheets take their content's minimum size, which for a form is a few rows.
    func setupSheetSize() -> some View {
        #if os(macOS)
        frame(minWidth: 540, idealWidth: 600, minHeight: 560, idealHeight: 680)
        #else
        self
        #endif
    }
}

/// Empty state of a tool that cannot work with the current setup, with the way out.
struct SetupUnavailable: View {
    let title: String
    let symbol: String
    let message: String
    @State private var editing = false

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            Button("Edit Setup") { editing = true }.buttonStyle(.glassProminent)
        }
        .sheet(isPresented: $editing) { ReactionSetupSheet().setupSheetSize() }
    }
}
