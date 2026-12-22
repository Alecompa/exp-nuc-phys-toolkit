import Charts
import NucPhysKit
import SwiftUI

/// Measured dσ/dΩ for the setup: EXFOR angular distributions, and R33 files from IBANDL.
struct AngularDataView: View {
    @Environment(Workbench.self) private var workbench
    enum Channel: Hashable { case reaction, elastic }
    @State private var channel = Channel.reaction
    @State private var sets: [AngularMeasurement]?
    @State private var nearBeam = false
    @State private var importing = false
    @State private var r33: R33File?
    @State private var importError: String?

    private struct Key: Hashable { let reaction: String; let channel: Channel }

    /// Measurements with an energy within 20 % of the beam energy, when that filter is on.
    private var shown: [AngularMeasurement] {
        guard nearBeam else { return sets ?? [] }
        let e = workbench.beamEnergy
        return (sets ?? []).filter { $0.files.contains { f in f.energy.map { abs($0 - e) <= 0.2 * e } ?? false } }
    }

    var body: some View {
        ToolList {
            Section {
                ReactionTitle(reaction: workbench.reaction, fallback: workbench.reactionText)
                if let r = workbench.reaction {
                    Picker("Data", selection: $channel) {
                        Text(r.label).tag(Channel.reaction)
                        Text("Beam elastic on \(r.target.label)").tag(Channel.elastic)
                    }
                    Toggle("Only within 20 % of the beam energy", isOn: $nearBeam)
                }
            }
            Section {
                if let sets {
                    if sets.isEmpty {
                        Text("No angular distributions in EXFOR for this channel.").foregroundStyle(.secondary)
                    } else if shown.isEmpty {
                        Text("None within 20 % of \(Fmt.energy(workbench.beamEnergy, unit: workbench.energyUnit)) \(workbench.energyUnit.label); \(sets.count) at other energies.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(shown) { m in
                        NavigationLink {
                            AngularMeasurementView(measurement: m, reaction: workbench.reaction, startEnergy: workbench.beamEnergy)
                        } label: { AngularRow(measurement: m, unit: workbench.energyUnit) }
                    }
                } else if workbench.reaction != nil {
                    HStack(spacing: 10) { ProgressView(); Text("Reading the index…").foregroundStyle(.secondary) }
                } else {
                    Text("Set a valid reaction first.").foregroundStyle(.secondary)
                }
            } header: { Text("EXFOR measurements, newest first") } footer: { Group {
                Text("From IAEA-NDS/exfortables_py, the same snapshot as the cross sections. A table downloads when you open it and stays available offline.")
            }.wrappingFooter() }

            Section {
                Button("Open an R33 file…", systemImage: "folder") { importing = true }
                if let r33 {
                    NavigationLink { R33View(file: r33, reaction: workbench.reaction) } label: {
                        Text("\(r33.reaction.isEmpty ? "R33 file" : r33.reaction), \(Fmt.significant(r33.angle))°, \(r33.points.count) points")
                    }
                }
                if let importError { Text(importError).foregroundStyle(.red) }
                Link(destination: URL(string: "https://www-nds.iaea.org/ibandl/")!) { Label("Open IBANDL in the browser", systemImage: "safari") }
            } header: { Text("Ion-beam analysis (IBANDL)") } footer: { Group {
                Text("IBANDL does not let apps download its files. Save an R33 file from its page and open it here.")
            }.wrappingFooter() }
        }
        .navigationTitle("Angular Distributions")
        .inlineTitle()
        .task(id: Key(reaction: workbench.reaction?.plainLabel ?? "", channel: channel)) {
            guard let r = workbench.reaction else { sets = nil; return }
            sets = nil
            let c = channel
            let found = await Task.detached(priority: .userInitiated) {
                c == .elastic ? AngularIndex.bundled.elastic(projectile: r.projectile, target: r.target) : AngularIndex.bundled.measurements(for: r)
            }.value
            if !Task.isCancelled { sets = found }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .plainText]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                r33 = try R33File.parse(String(decoding: Data(contentsOf: url), as: UTF8.self))
                importError = nil
            } catch { importError = error.localizedDescription }
        }
    }
}

private struct AngularRow: View {
    let measurement: AngularMeasurement
    let unit: EnergyUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(measurement.author) (\(String(measurement.year)))").font(.body.weight(.medium))
            Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var p = [measurement.channel.label + (measurement.level.map { $0 == 0 ? " ground state" : " level \($0)" } ?? "")]
        if let r = measurement.energyRange {
            let lo = Fmt.significant(r.lowerBound / unit.scale), hi = Fmt.significant(r.upperBound / unit.scale)
            p.append(lo == hi ? "\(lo) \(unit.label)" : "\(lo)–\(hi) \(unit.label)")
        }
        p.append("\(measurement.files.count) \(measurement.files.count == 1 ? "energy" : "energies")")
        return p.joined(separator: " · ")
    }
}

/// One measurement: the angular distribution at an energy, or the excitation function at an angle.
private struct AngularMeasurementView: View {
    @Environment(Workbench.self) private var workbench
    let measurement: AngularMeasurement
    let reaction: Reaction?
    let startEnergy: Double

    @State private var path = ""
    @State private var table: AngularTable?
    @State private var error: String?
    @State private var logY = true
    @State private var angle = 170.0
    @State private var excitation: [(energy: Double, point: AngularTable.Point)] = []
    @State private var progress: Double?
    @State private var job: Task<Void, Never>?
    /// Downloads for one excitation function; larger sets are thinned evenly.
    private static let maxFiles = 120

    var body: some View {
        let unit = workbench.energyUnit
        ToolList {
            Section {
                if let table {
                    AngularChart(table: table, rutherford: rutherford(table), logY: logY).padding(.vertical, 8)
                    Toggle("Logarithmic axis", isOn: $logY)
                } else if let error {
                    Text(error).foregroundStyle(.red)
                } else {
                    HStack(spacing: 10) { ProgressView(); Text("Downloading…").foregroundStyle(.secondary) }
                }
                if measurement.files.count > 1 {
                    Picker("Energy", selection: $path) {
                        ForEach(measurement.files) { f in
                            Text(f.energy.map { "\(Fmt.significant($0 / unit.scale, digits: 5)) \(unit.label)" } ?? "in the table").tag(f.path)
                        }
                    }
                } else if let e = table?.energy {
                    ValueRow(label: "Energy", value: Fmt.significant(e / unit.scale, digits: 5), unit: unit.label)
                }
            } footer: { Group {
                if let table {
                    Text("Angles in the \(table.angleFrame == .cm ? "centre of mass" : "laboratory"), \(table.isRatioToRutherford ? "ratio to Rutherford" : "dσ/dΩ in the \(table.valueFrame == .cm ? "centre of mass" : "laboratory")")." + (rutherford(table).isEmpty ? "" : " Line: Rutherford scattering."))
                }
            }.wrappingFooter() }

            if measurement.files.count > 2 {
                Section {
                    NumberField(title: "Detector angle", value: $angle, unit: "°", range: 0...180)
                    if let progress {
                        ProgressView(value: progress) { Text("Downloading…") }
                        Button("Stop", role: .cancel) { job?.cancel() }
                    } else {
                        Button("Plot against energy", systemImage: "chart.xyaxis.line") { loadExcitation() }
                    }
                    if !excitation.isEmpty {
                        Chart(Array(excitation.enumerated()), id: \.offset) { _, p in
                            PointMark(x: .value("Energy", p.energy / unit.scale), y: .value("dσ/dΩ", p.point.value * 1000))
                                .symbolSize(18)
                        }
                        .chartXAxisLabel("E lab (\(unit.label))").chartYAxisLabel("dσ/dΩ (mb/sr)")
                        .chartXScale(domain: .automatic(includesZero: false))
                        .frame(height: 240)
                        .accessibilityLabel("Excitation function at \(Fmt.significant(angle)) degrees, \(excitation.count) points")
                    }
                } header: { Text("Excitation function") } footer: { Group {
                    Text("Points within 2.5° of the angle. Up to \(Self.maxFiles) energies are downloaded, evenly spread" + (measurement.files.count > Self.maxFiles ? " over the \(measurement.files.count) measured." : "."))
                }.wrappingFooter() }
            }

            Section("Source") {
                if let table, !table.reference.isEmpty { Text(table.reference).font(.footnote).textSelection(.enabled) }
                Link(destination: measurement.exforURL) { Label("EXFOR entry \(measurement.entry)", systemImage: "safari") }
            }
        }
        .navigationTitle("\(measurement.author) (\(String(measurement.year)))")
        .inlineTitle()
        .keyboardDoneButton()
        .toolbar {
            if let table {
                ToolbarItem(placement: .trailingBar) {
                    ShareLink(item: CSVFile(name: "angular_\(measurement.entry)_\(measurement.subentry)", text: csv(table)),
                              preview: SharePreview("Angular distribution")) { Label("Export CSV", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .onAppear {
            if path.isEmpty {
                path = measurement.files.min { abs(($0.energy ?? .infinity) - startEnergy) < abs(($1.energy ?? .infinity) - startEnergy) }?.path ?? ""
            }
        }
        .onDisappear { job?.cancel() }
        .task(id: path) {
            guard !path.isEmpty else { return }
            do {
                let t = try AngularTable.parse(try await ExforClient.shared.text(path: path))
                guard !Task.isCancelled else { return }
                table = t; error = nil
            } catch where isCancellation(error) { return }
            catch { table = nil; self.error = error.localizedDescription }
        }
    }

    /// Rutherford scattering over the table's angles, when beam and ejectile are the same and both frames agree.
    private func rutherford(_ t: AngularTable) -> [(x: Double, y: Double)] {
        guard measurement.outgoing == "el", !t.isRatioToRutherford, t.angleFrame == t.valueFrame, let e = t.energy, e > 0,
              let r = reaction, r.projectile.z > 0, r.projectile != r.target,
              let a = t.points.first?.angle, let b = t.points.last?.angle, b > a else { return [] }
        let s = RutherfordScattering(projectile: r.projectile, target: r.target, beamEnergy: e)
        return (0...120).compactMap { i in
            let deg = max(1, a) + (b - max(1, a)) * Double(i) / 120, th = deg * .pi / 180
            let y = t.angleFrame == .cm ? s.crossSectionCM(thetaCM: th) : s.at(labAngle: th).map(\.crossSectionLab).max()
            return y.flatMap { $0.isFinite ? (x: deg, y: $0) : nil }
        }
    }

    private func loadExcitation() {
        let all = measurement.files.filter { $0.energy != nil }
        let stride = max(1, (all.count + Self.maxFiles - 1) / Self.maxFiles)
        let files = all.enumerated().filter { $0.offset % stride == 0 }.map(\.element)
        let target = angle
        excitation = []; progress = 0
        job = Task {
            var done = 0, out: [(energy: Double, point: AngularTable.Point)] = []
            await withTaskGroup(of: (Double, AngularTable.Point)?.self) { group in
                var next = files.makeIterator()
                func add() {
                    guard !Task.isCancelled, let f = next.next(), let e = f.energy else { return }
                    group.addTask {
                        guard let text = try? await ExforClient.shared.text(path: f.path), let t = try? AngularTable.parse(text),
                              !t.isRatioToRutherford, let p = t.value(near: target, tolerance: 2.5) else { return nil }
                        return (e, p)
                    }
                }
                for _ in 0..<6 { add() }
                for await r in group {
                    done += 1
                    progress = Double(done) / Double(max(files.count, 1))
                    if let r { out.append((energy: r.0, point: r.1)) }
                    add()
                }
            }
            excitation = out.sorted { $0.energy < $1.energy }
            progress = nil
        }
    }

    private func csv(_ t: AngularTable) -> String {
        "angle_\(t.angleFrame.rawValue)_deg,\(t.isRatioToRutherford ? "ratio_to_Rutherford" : "dsigma_dOmega_\(t.valueFrame.rawValue)_b_per_sr"),uncertainty\n"
            + t.points.map { String(format: "%g,%.6g,", $0.angle, $0.value) + ($0.uncertainty.map { String(format: "%.6g", $0) } ?? "") }.joined(separator: "\n") + "\n"
    }
}

private struct AngularChart: View {
    let table: AngularTable
    let rutherford: [(x: Double, y: Double)]
    let logY: Bool

    var body: some View {
        let k = table.isRatioToRutherford ? 1.0 : 1000.0
        let points = table.points.filter { !logY || $0.value > 0 }
        Chart {
            ForEach(Array(rutherford.enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Angle", p.x), y: .value("Rutherford", p.y * k)).foregroundStyle(.secondary)
            }
            ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                if let u = p.uncertainty {
                    RuleMark(x: .value("Angle", p.angle), yStart: .value("low", max((p.value - u) * k, logY ? p.value * k * 1e-3 : -.infinity)),
                             yEnd: .value("high", (p.value + u) * k)).foregroundStyle(.orange.opacity(0.6))
                }
                PointMark(x: .value("Angle", p.angle), y: .value("dσ/dΩ", p.value * k)).symbolSize(24).foregroundStyle(.orange)
            }
        }
        .chartYScale(type: logY ? .log : .linear)
        .chartXAxisLabel("θ \(table.angleFrame == .cm ? "c.m." : "lab") (°)")
        .chartYAxisLabel(table.isRatioToRutherford ? "σ / Rutherford" : "dσ/dΩ (mb/sr)")
        .frame(height: 280)
        .accessibilityLabel("Angular distribution, \(points.count) points")
    }
}

private struct R33View: View {
    @Environment(Workbench.self) private var workbench
    let file: R33File
    let reaction: Reaction?

    var body: some View {
        let unit = workbench.energyUnit
        ToolList {
            Section {
                Chart(Array(file.points.enumerated()), id: \.offset) { _, p in
                    PointMark(x: .value("Energy", p.energy / unit.scale), y: .value("Value", p.value)).symbolSize(18)
                }
                .chartXScale(domain: .automatic(includesZero: false))
                .chartXAxisLabel("E lab (\(unit.label))")
                .chartYAxisLabel(file.unit == .ratioToRutherford ? "σ / Rutherford" : "dσ/dΩ (mb/sr)")
                .frame(height: 280).padding(.vertical, 8)
                .accessibilityLabel("Excitation function, \(file.points.count) points")
                ValueRow(label: "Detector angle (lab)", value: Fmt.significant(file.angle), unit: "°")
                if let p = file.points.min(by: { abs($0.energy - workbench.beamEnergy) < abs($1.energy - workbench.beamEnergy) }) {
                    ValueRow(label: "Nearest to the beam energy", value: Fmt.significant(p.value), uncertainty: p.uncertainty.map { Fmt.significant($0, digits: 2) },
                             unit: file.unit == .ratioToRutherford ? nil : "mb/sr", note: "at \(Fmt.significant(p.energy / unit.scale, digits: 5)) \(unit.label)")
                }
            }
            Section("Source") {
                Text(file.source.isEmpty ? "Not stated in the file" : file.source)
                if !file.comment.isEmpty { Text(file.comment).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(file.reaction.isEmpty ? "R33" : file.reaction)
        .inlineTitle()
    }
}
