import Foundation
import NucPhysKit
import Observation

/// The measured spectrum being analysed. It belongs to the `Workbench`, not to the screen, so the file, its
/// calibration and its peaks are still there after a look at another tool.
@MainActor @Observable
public final class SpectrumSession {
    private(set) var spectrum: MeasuredSpectrum?
    /// Changes on every import, so a new file with the same name and size is searched again.
    private(set) var generation = UUID()
    private(set) var calibration: EnergyCalibration?
    private(set) var result: CalibrationResult?
    var calibrationNote: String?
    private(set) var peaks: [FoundPeak] = []
    private(set) var importError: String?
    /// Visible range and cursor, in the units of the axis (channels, or keV once calibrated).
    var zoom: ClosedRange<Double>?
    var selection: Double?

    struct Search: Hashable { let generation: UUID; let fwhm: Double; let threshold: Double }
    /// The settings `peaks` were found with.
    @ObservationIgnored private var searched: Search?

    init() {}

    func load(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            show(try MeasuredSpectrum.read(Data(contentsOf: url), name: url.lastPathComponent))
        } catch { fail(error) }
    }

    func fail(_ error: Error) { importError = error.localizedDescription }

    func show(_ s: MeasuredSpectrum) {
        importError = nil
        spectrum = s
        generation = UUID()
        peaks = []
        result = nil
        zoom = nil; selection = nil
        calibration = s.fileCalibration
        calibrationNote = s.fileCalibration == nil ? nil : "Calibration read from the file."
    }

    /// Axis position of a channel: energy when calibrated, the channel otherwise.
    func x(_ channel: Double) -> Double { calibration?.energy(channel: channel) ?? channel }

    /// Axis range of the whole spectrum; ordered even for a calibration with negative gain.
    func fullRange(_ s: MeasuredSpectrum) -> ClosedRange<Double> {
        let a = x(0), b = x(Double(max(1, s.counts.count - 1)))
        return a == b ? a...(a + 1) : min(a, b)...max(a, b)
    }

    /// Replaces the calibration. The visible range and the cursor stay on the same channels.
    func calibrate(_ new: EnergyCalibration?, result: CalibrationResult? = nil, note: String? = nil) {
        let old = calibration
        func moved(_ x: Double) -> Double {
            let ch = old?.channel(energy: x) ?? x
            return new?.energy(channel: ch) ?? ch
        }
        if let z = zoom {
            let a = moved(z.lowerBound), b = moved(z.upperBound)
            zoom = a.isFinite && b.isFinite && a != b ? min(a, b)...max(a, b) : nil
        }
        selection = selection.map(moved).flatMap { $0.isFinite ? $0 : nil }
        calibration = new
        self.result = result
        calibrationNote = note
    }

    /// Peak search off the main thread; repeated only when the spectrum or a setting changed.
    func search(fwhm: Double, threshold: Double) async {
        guard let counts = spectrum?.counts else { return }
        let key = Search(generation: generation, fwhm: fwhm, threshold: threshold)
        guard key != searched else { return }
        do { try await Task.sleep(for: .milliseconds(120)) } catch { return }      // a slider still moving
        let found = await Task.detached(priority: .userInitiated) { PeakSearch.find(counts, fwhm: fwhm, threshold: threshold) }.value
        guard !Task.isCancelled, key.generation == generation else { return }
        peaks = found
        searched = key
    }
}
