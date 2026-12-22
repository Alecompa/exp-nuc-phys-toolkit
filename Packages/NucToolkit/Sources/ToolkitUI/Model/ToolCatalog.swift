import SwiftUI

/// Tools that are implemented and navigable.
enum Tool: String, CaseIterable, Identifiable, Hashable {
    case qValue, kinematics, rutherford, stopping, energyLoss, exfor
    case gamowWindow, penetrability, sFactor, resonanceStrength, reactionRate
    case gammaDoppler, yieldEstimate, beamCurrent, detector, spectrum, spectrumAnalysis, sources, decay
    case constants, units, formulas
    case openChannels, levelScheme, angular, evaluated, talys, targets, backgrounds, simulation, facilities

    var id: String { rawValue }

    var title: String {
        switch self {
        case .qValue: "Q-Value"
        case .kinematics: "Kinematics"
        case .stopping: "Stopping Power"
        case .energyLoss: "Energy Loss"
        case .rutherford: "Rutherford Scattering"
        case .gamowWindow: "Gamow Window"
        case .penetrability: "Penetrability & Widths"
        case .sFactor: "S-Factor ↔ Cross Section"
        case .resonanceStrength: "Resonance Strength"
        case .reactionRate: "Reaction Rate"
        case .gammaDoppler: "Gamma Doppler Shift"
        case .yieldEstimate: "Yield & Beam Time"
        case .beamCurrent: "Beam Current"
        case .spectrum: "Detector Spectrum"
        case .spectrumAnalysis: "Spectrum Analysis"
        case .detector: "Detector Response"
        case .sources: "Calibration Sources"
        case .decay: "Decay Calculator"
        case .constants: "Constants"
        case .units: "Unit Converter"
        case .formulas: "Formula Sheet"
        case .exfor: "EXFOR Cross Sections"
        case .openChannels: "Open Channels"
        case .levelScheme: "Level Scheme"
        case .angular: "Angular Distributions"
        case .evaluated: "Evaluated Data"
        case .talys: "TALYS"
        case .targets: "Target Library"
        case .backgrounds: "Beam-Induced Background"
        case .simulation: "Quick Simulation"
        case .facilities: "Facilities"
        }
    }

    var subtitle: String {
        switch self {
        case .qValue: "Masses, thresholds, final states"
        case .kinematics: "Relativistic two-body, lab ↔ CM"
        case .stopping: "SRIM-2013, ranges, straggling"
        case .energyLoss: "Layer stacks, straggling, mean energy"
        case .rutherford: "dσ/dΩ lab and CM, monitor counts"
        case .gamowWindow: "E₀ and Δ vs T₉, Sommerfeld η"
        case .penetrability: "Coulomb penetrability, Wigner limit, θ²"
        case .sFactor: "Conversion with electron screening"
        case .resonanceStrength: "Thick-target yield ↔ ωγ, widths"
        case .reactionRate: "Nₐ⟨σv⟩ from S(E) and resonances"
        case .gammaDoppler: "Shift and broadening at a detector"
        case .yieldEstimate: "Count rate, statistics, beam time"
        case .beamCurrent: "µA ↔ pps, charge, power on target"
        case .spectrum: "γ or particle peaks behind foils"
        case .spectrumAnalysis: "Import, find peaks, auto-calibrate"
        case .detector: "Resolution model, efficiency fit"
        case .sources: "Activity today, γ lines, dose rate"
        case .decay: "Activity, atoms, mass, time"
        case .constants: "CODATA 2018, nuclear and atomic"
        case .units: "Energy, T₉, barns, lengths, activity"
        case .formulas: "Kinematics, astrophysics, decay, detectors"
        case .exfor: "Measured σ and S factors for the setup"
        case .openChannels: "What the beam can do on every nucleus"
        case .levelScheme: "ENSDF levels, γ rays, thresholds"
        case .angular: "EXFOR dσ/dΩ, IBANDL R33 files"
        case .evaluated: "ENDF/B-VIII.1 and ENDF-6 files"
        case .talys: "Statistical-model cross sections"
        case .targets: "Materials, backings, contaminants"
        case .backgrounds: "Contaminant reactions at your energy"
        case .simulation: "Monte Carlo of target and detector"
        case .facilities: "Accelerators, beams, how to apply"
        }
    }

    var symbol: String {
        switch self {
        case .qValue: "scalemass.fill"
        case .kinematics: "arrow.triangle.branch"
        case .stopping: "gauge.with.dots.needle.67percent"
        case .energyLoss: "arrow.down.right"
        case .rutherford: "scope"
        case .gamowWindow: "sun.max.fill"
        case .penetrability: "wave.3.right"
        case .sFactor: "function"
        case .resonanceStrength: "waveform.path.ecg"
        case .reactionRate: "flame.fill"
        case .gammaDoppler: "dot.radiowaves.right"
        case .yieldEstimate: "clock.badge.checkmark.fill"
        case .beamCurrent: "bolt.horizontal.fill"
        case .spectrum: "waveform.path"
        case .spectrumAnalysis: "waveform.badge.magnifyingglass"
        case .detector: "cylinder.split.1x2.fill"
        case .sources: "rays"
        case .decay: "hourglass"
        case .constants: "number"
        case .units: "arrow.left.arrow.right"
        case .formulas: "sum"
        case .exfor: "chart.dots.scatter"
        case .openChannels: "tablecells"
        case .levelScheme: "chart.bar.doc.horizontal"
        case .angular: "angle"
        case .evaluated: "books.vertical.fill"
        case .talys: "cpu.fill"
        case .targets: "square.stack.3d.up.fill"
        case .backgrounds: "exclamationmark.triangle.fill"
        case .simulation: "dice.fill"
        case .facilities: "building.columns.fill"
        }
    }

    var tint: Color {
        switch self {
        case .qValue: .indigo
        case .kinematics: .teal
        case .stopping: .orange
        case .energyLoss: .brown
        case .rutherford: .mint
        case .gamowWindow: .yellow
        case .penetrability: .cyan
        case .sFactor: .purple
        case .resonanceStrength: .pink
        case .reactionRate: .red
        case .gammaDoppler: .pink
        case .yieldEstimate: .green
        case .beamCurrent: .blue
        case .spectrum: .purple
        case .spectrumAnalysis: .indigo
        case .detector: .gray
        case .sources: .orange
        case .decay: .cyan
        case .constants: .gray
        case .units: .blue
        case .formulas: .indigo
        case .exfor: .mint
        case .openChannels: .orange
        case .levelScheme: .teal
        case .angular: .orange
        case .evaluated: .indigo
        case .talys: .purple
        case .targets: .brown
        case .backgrounds: .red
        case .simulation: .green
        case .facilities: .blue
        }
    }
}

struct ToolSection: Identifiable {
    let title: String
    let tools: [Tool]
    var id: String { title }
}

enum ToolCatalog {
    static let sections: [ToolSection] = [
        ToolSection(title: "Reaction", tools: [.qValue, .openChannels, .kinematics, .levelScheme, .rutherford, .gammaDoppler]),
        ToolSection(title: "Cross-Section Data", tools: [.exfor, .angular, .evaluated, .talys]),
        ToolSection(title: "Targets & Stopping", tools: [.targets, .stopping, .energyLoss, .backgrounds]),
        ToolSection(title: "Nuclear Astrophysics",
                    tools: [.gamowWindow, .sFactor, .resonanceStrength, .reactionRate, .penetrability]),
        ToolSection(title: "Planning & Simulation", tools: [.yieldEstimate, .simulation, .beamCurrent, .facilities]),
        ToolSection(title: "Detectors & Spectra", tools: [.spectrum, .spectrumAnalysis, .detector, .sources, .decay]),
        ToolSection(title: "Reference", tools: [.constants, .units, .formulas]),
    ]
}
