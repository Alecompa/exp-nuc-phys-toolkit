import NucPhysKit
import SwiftUI

struct SettingsView: View {
    @Environment(Workbench.self) private var workbench
    @AppStorage("livechart.autoload") private var autoloadLevels = true
    @State private var cacheCleared = 0
    @State private var exforCache: (bytes: Int, tables: Int)?

    var body: some View {
        @Bindable var workbench = workbench
        NavigationStack {
            Form {
                Section {
                    Picker("Energy unit", selection: $workbench.energyUnit) {
                        ForEach(EnergyUnit.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Units")
                } footer: { Group {
                    Text("Inputs and results across all tools use this unit.")
                }.wrappingFooter() }

                Section("Data") {
                    LabeledContent("Atomic masses", value: "AME2020")
                    LabeledContent("Nuclides", value: MassTable.ame2020.nuclides.count.formatted())
                    LabeledContent("Half-lives, Jπ, isomers", value: "NUBASE2020")
                    LabeledContent("Levels, γ rays", value: "ENSDF (IAEA)")
                    LabeledContent("Cross sections", value: "EXFOR (IAEA), \(ExforIndex.bundled.date)")
                    Link(destination: URL(string: "https://doi.org/10.1088/1674-1137/abddaf")!) {
                        Label("Wang et al., Chin. Phys. C 45, 030003 (2021)", systemImage: "doc.text")
                    }
                }

                Section {
                    LabeledContent("Kinematics", value: "Relativistic, ion masses")
                    LabeledContent("Q uncertainties", value: "Quadrature")
                } header: {
                    Text("Conventions")
                } footer: { Group {
                    Text("Kinematic masses are atomic masses minus Z electron masses, so kinematic and tabulated Q values agree exactly. Mass correlations in AME are neglected.")
                }.wrappingFooter() }

                Section {
                    Toggle("Load ENSDF levels automatically", isOn: $autoloadLevels)
                    Button("Clear Level Cache", role: .destructive) { LiveChartCache.clear(); cacheCleared += 1 }
                } header: {
                    Text("Online data")
                } footer: { Group {
                    Text("Level schemes come from the IAEA LiveChart of Nuclides the first time a nuclide is opened, and are cached for offline use for 30 days.")
                }.wrappingFooter() }

                Section {
                    LabeledContent("Downloaded tables", value: exforCache.map {
                        "\($0.tables) · \(ByteCountFormatter.string(fromByteCount: Int64($0.bytes), countStyle: .file))"
                    } ?? "…")
                    Button("Delete ENDF/B Libraries", role: .destructive) {
                        Task { await EndfClient.shared.clearCache(); cacheCleared += 1 }
                    }
                    Button("Clear EXFOR Cache", role: .destructive) {
                        Task {
                            await ExforCache.clear()
                            exforCache = await ExforCache.usage()
                            cacheCleared += 1
                        }
                    }
                } header: {
                    Text("EXFOR and ENDF/B")
                } footer: { Group {
                    Text("Cross-section tables come from the IAEA's EXFOR tables on GitHub (IAEA-NDS/exfortables_py, snapshot \(ExforIndex.bundled.date)). Only the index is in the app; a table downloads when you open its reaction and is kept for offline use. ENDF/B-VIII.1 libraries download when you ask for them.")
                }.wrappingFooter() }

                Section {
                    NavigationLink { AboutView() } label: { Label("About Gamow", systemImage: "info.circle") }
                    NavigationLink { LicencesView() } label: { Label("Data Sources & Licences", systemImage: "books.vertical") }
                    NavigationLink { PrivacyView() } label: { Label("Privacy", systemImage: "hand.raised") }
                } footer: { Group {
                    Text("Version \(AboutView.version)")
                }.wrappingFooter() }
            }
            .navigationTitle("Settings")
            .largeTitle()
            .sensoryFeedback(.success, trigger: cacheCleared)
            .task { exforCache = await ExforCache.usage() }
        }
    }
}
