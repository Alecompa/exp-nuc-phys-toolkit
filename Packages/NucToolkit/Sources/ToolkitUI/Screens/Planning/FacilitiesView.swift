import NucPhysKit
import SwiftUI

/// Accelerator facilities, sorted by whether they can deliver the beam of the current setup.
struct FacilitiesView: View {
    @Environment(Workbench.self) private var workbench
    @State private var library: FacilityLibrary?
    @State private var query = ""
    @State private var kind = ""
    @AppStorage("facilities.fitsOnly") private var fitsOnly = false

    private struct Row: Identifiable {
        let facility: Facility
        let match: FacilityMatch?
        var id: String { facility.id }
    }

    var body: some View {
        List {
            if let library {
                if library.facilities.isEmpty {
                    ContentUnavailableView("No facility data", systemImage: "building.columns", description: Text(library.loadError ?? ""))
                } else {
                    content(library)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .groupedList()
        .alwaysVisibleSearch(text: $query, prompt: "Name, country, instrument, beam")
        .navigationTitle("Facilities")
        .inlineTitle()
        .task { library = await Task.detached { FacilityLibrary.shared }.value }
    }

    @ViewBuilder
    private func content(_ library: FacilityLibrary) -> some View {
        let rows = library.facilities
            .filter { (kind.isEmpty || $0.kind == kind) && $0.contains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { f in Row(facility: f, match: workbench.reaction.map { f.match(projectile: $0.projectile, energy: workbench.beamEnergy) }) }
        let fitting = rows.filter { if case .fits = $0.match { true } else { false } }
        let toCheck = rows.filter { if case .check = $0.match { true } else { false } }
        let others = rows.filter { !($0.match?.isPossible ?? false) }
        let beam = workbench.reaction.map {
            "\($0.projectile.reactionLabel) at \(Fmt.energy(workbench.beamEnergy, unit: workbench.energyUnit, decimals: workbench.energyUnit == .keV ? 0 : 2)) \(workbench.energyUnit.label)"
        }

        Section {
            if let beam {
                VStack(alignment: .leading, spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        HStack { ReactionMenu(); Spacer(minLength: 8); BeamEnergyControl() }
                        VStack(alignment: .leading) { ReactionMenu(); BeamEnergyControl() }
                    }
                    Text(fitting.isEmpty ? "No listed range covers \(beam)" : "\(fitting.count) \(fitting.count == 1 ? "facility covers" : "facilities cover") \(beam)")
                        .font(.headline)
                    if !toCheck.isEmpty {
                        Text("\(toCheck.count) more to check").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                Toggle("Fits my setup", isOn: $fitsOnly.animation(.smooth))
            }
            Picker("Kind", selection: $kind) {
                Text("All").tag("")
                ForEach(Set(library.facilities.map(\.kind)).sorted(), id: \.self) { Text($0.capitalizedFirst).tag($0) }
            }
        }

        if rows.isEmpty { ContentUnavailableView("No facility matches", systemImage: "magnifyingglass") }
        if let beam, !fitting.isEmpty { section("Covers \(beam)", fitting, library) }
        if !toCheck.isEmpty { section("To check", toCheck, library) }
        if !others.isEmpty, !fitsOnly || workbench.reaction == nil {
            section(workbench.reaction == nil ? "Facilities" : "Other facilities", others, library)
        }
        Section {} footer: { Group {
            Text("Retrieved \(library.retrieved). Beams, energies and access change: confirm them with the facility before planning.")
        }.wrappingFooter() }
    }

    private func section(_ title: String, _ rows: [Row], _ library: FacilityLibrary) -> some View {
        Section(title) {
            ForEach(rows) { row in
                NavigationLink {
                    FacilityDetailView(facility: row.facility, retrieved: library.retrieved).readableContentWidth()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.facility.name).font(.body.weight(.medium))
                        Text([row.facility.city, row.facility.country, row.facility.kind].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if row.facility.hasStatusWarning {
                            Label(row.facility.strengths, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
                        }
                        if case .check(let why) = row.match {
                            Label(why, systemImage: "questionmark.circle").font(.caption).foregroundStyle(.orange)
                        } else if case .fits(let machines) = row.match {
                            Label(machines.joined(separator: ", "), systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

struct FacilityDetailView: View {
    @Environment(Workbench.self) private var workbench
    let facility: Facility
    let retrieved: String

    var body: some View {
        let unit = workbench.energyUnit
        let matches = workbench.reaction.map { facility.machineMatches(projectile: $0.projectile, energy: workbench.beamEnergy) }
        ToolList {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(facility.name).font(.system(.title2, design: .rounded, weight: .semibold))
                    Text([facility.institute, facility.city, facility.country].filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let r = workbench.reaction {
                        switch facility.match(projectile: r.projectile, energy: workbench.beamEnergy) {
                        case .fits(let m): matchLabel("Covers your beam: \(m.joined(separator: ", "))", "checkmark.circle.fill", .green)
                        case .check(let why): matchLabel("Check: \(why)", "questionmark.circle.fill", .orange)
                        case .no(let why): matchLabel(why, "xmark.circle", .secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
                if facility.hasStatusWarning {
                    Label(facility.strengths, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                } else if !facility.strengths.isEmpty {
                    Text(facility.strengths)
                }
                if let url = URL(string: facility.url), url.scheme != nil {
                    Link(destination: url) { Label("Official page", systemImage: "safari") }
                }
            }

            Section("Machines") {
                ForEach(Array(facility.machines.enumerated()), id: \.offset) { i, m in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(m.name).font(.body.weight(.medium))
                        if !m.type.isEmpty { Text(m.type).font(.subheadline).foregroundStyle(.secondary) }
                        Text(range(m, unit)).monospacedDigit()
                        if let match = matches?[i] {
                            switch match {
                            case .fits: Label("Covers your beam", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green)
                            case .check: Label("Check for your beam", systemImage: "questionmark.circle").font(.caption).foregroundStyle(.orange)
                            case .no: Label("Not for your beam", systemImage: "xmark.circle").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        ForEach([m.energyNote, m.beams, m.currentNote].filter { !$0.isEmpty }, id: \.self) {
                            Text($0).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .opacity(matches.map { $0[i].isPossible } ?? true ? 1 : 0.6)
                    .accessibilityElement(children: .combine)
                }
                TextBlock(title: "Beams", text: facility.projectiles.joined(separator: ", "))
            }

            Section("Access") {
                if facility.access.isEmpty { Text("Not found; ask the facility").foregroundStyle(.secondary) } else { Text(facility.access) }
            }
            if !(facility.instruments.isEmpty && facility.background.isEmpty) {
                Section("Experiments") {
                    TextBlock(title: "Instruments", text: facility.instruments.joined(separator: "\n"))
                    TextBlock(title: "Background", text: facility.background)
                }
            }
            if !facility.sources.isEmpty {
                Section {
                    DisclosureGroup("Sources") {
                        ForEach(facility.sources, id: \.self) { s in
                            if let url = URL(string: s), url.scheme?.hasPrefix("http") ?? false { Link(s, destination: url).font(.footnote) }
                            else { Text(s).font(.footnote) }
                        }
                        TextBlock(title: "Verified", text: facility.verified.joined(separator: "\n"))
                    }
                }
            }
            Section {} footer: { Group {
                Text("Retrieved \(retrieved). Values must be confirmed with the facility.")
            }.wrappingFooter() }
        }
        .groupedList()
        .navigationTitle(facility.name)
        .inlineTitle()
    }

    private func matchLabel(_ text: String, _ symbol: String, _ tint: Color) -> some View {
        Label(text, systemImage: symbol).font(.subheadline.weight(.medium)).foregroundStyle(tint)
    }

    private func range(_ m: FacilityMachine, _ unit: EnergyUnit) -> String {
        func e(_ x: Double) -> String { Fmt.significant(x / unit.scale, digits: 4) }
        switch (m.energyMinKeV, m.energyMaxKeV) {
        case (let lo?, let hi?): return "\(e(lo))–\(e(hi)) \(unit.label)"
        case (nil, let hi?): return "Up to \(e(hi)) \(unit.label)"
        case (let lo?, nil): return "From \(e(lo)) \(unit.label)"
        case (nil, nil): return "Energy range not tabulated"
        }
    }
}

/// A titled paragraph that wraps at any text size; nothing when the text is empty.
struct TextBlock: View {
    let title: String
    let text: String

    var body: some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

/// A literature reference with its DOI.
struct ReferenceRow: View {
    let reference: String
    let doi: String

    var body: some View {
        if !reference.isEmpty || !doi.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if !reference.isEmpty { Text(reference).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                if !doi.isEmpty, let url = URL(string: doi.hasPrefix("http") ? doi : "https://doi.org/\(doi)") {
                    Link(destination: url) { Label(doi, systemImage: "link").font(.subheadline) }
                } else if let r = reference.range(of: #"arXiv:[0-9]{4}\.[0-9]{4,5}"#, options: .regularExpression),
                          let url = URL(string: "https://arxiv.org/abs/\(reference[r].dropFirst(6))") {
                    Link(destination: url) { Label(String(reference[r]), systemImage: "link").font(.subheadline) }
                }
            }
        }
    }
}

extension String {
    /// "gas" → "Gas", leaving the other letters alone.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
