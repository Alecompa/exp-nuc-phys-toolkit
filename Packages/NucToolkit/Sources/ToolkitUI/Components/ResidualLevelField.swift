import NucPhysKit
import SwiftUI

/// ENSDF level scheme of a nuclide: the cached copy, downloaded again when it is missing or older than the client's
/// maximum age and online data are allowed (offline, the old copy).
enum LevelSchemeLoader {
    static var isOnlineAllowed: Bool { UserDefaults.standard.object(forKey: "livechart.autoload") as? Bool ?? true }

    static func load(_ nuclide: Nuclide, client: LiveChartClient = .shared, online: Bool = isOnlineAllowed) async -> LevelScheme? {
        guard online else { return await client.cached(z: nuclide.z, a: nuclide.a) }
        return try? await client.levelScheme(z: nuclide.z, a: nuclide.a)
    }
}

/// Residual excitation energy, typed or picked from the residual's ENSDF levels.
struct ResidualLevelField: View {
    let residual: Nuclide?
    @Binding var keV: Double
    let unit: EnergyUnit
    /// Highest level worth offering (the energy available in the exit channel), keV.
    var maximum: Double = .infinity

    @State private var scheme: LevelScheme?

    var body: some View {
        HStack(spacing: 10) {
            EnergyField(title: "Residual Eₓ", keV: $keV, unit: unit)
            if let levels = offered, !levels.isEmpty {
                Menu {
                    Button("Ground state") { keV = 0 }
                    ForEach(levels) { level in
                        Button("\(Fmt.keV(level.energy, digits: 6)) keV  \(level.spinParity)") { keV = level.energy }
                    }
                } label: {
                    Image(systemName: "list.bullet")
                        .accessibilityLabel("Choose a level of \(residual?.label ?? "the residual")")
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .task(id: residual) {
            scheme = nil
            if let residual { scheme = await LevelSchemeLoader.load(residual) }
        }
    }

    private var offered: [Level]? {
        scheme?.levels.filter { $0.energy > 0 && $0.energy <= maximum }.prefix(40).map { $0 }
    }
}
