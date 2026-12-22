import Foundation

/// Fast Monte Carlo of one reaction in a target layer seen by one detector.
///
/// Every event is a reaction. Its depth x and laboratory energy E are drawn together from
/// ρ(x, E) ∝ G(E; Ē(x), s(x)) σ(E), where Ē(x) and s(x) are the mean energy and the energy spread of the beam at
/// depth x from `StoppingCalculator` (beam spread, straggling in the layers before and in the target). A reaction
/// samples one point of a projectile's path, so these one-depth distributions are all that is needed.
/// Two-body kinematics at E then gives the ejectile for an emission angle drawn from W(θ).
public enum MonteCarlo {

    // MARK: Input

    /// The cross section along the beam path.
    public enum CrossSection: Hashable, Sendable {
        /// Independent of the energy, barn.
        case constant(Double)
        /// S factor with electron screening (U_e in eV) plus narrow resonances, as in the yield and rate tools.
        case sFactor(SFactorModel, resonances: [NarrowResonance], screening: Double)
    }

    public enum Detected: Hashable, Sendable {
        /// The light product of the reaction: a particle, or the capture γ ray to the chosen final level.
        case ejectile
        /// The γ ray of the residual level to the ground state. `inFlight` is the fraction of nuclei that
        /// decay before they slow down; the others decay at rest.
        case residualGamma(inFlight: Double)
    }

    public enum Resolution: Hashable, Sendable {
        /// keV FWHM, the same at every energy.
        case fixed(Double)
        case model(ResolutionModel)

        public func fwhm(at energy: Double) -> Double {
            switch self {
            case .fixed(let w): w
            case .model(let m): m.fwhm(at: energy)
            }
        }
    }

    /// A circular detector facing the beam spot, which is a point.
    public struct Detector: Hashable, Sendable {
        /// Angle of the detector axis to the beam, degrees.
        public var angle: Double
        /// Distance from the target to the detector face, and its radius (same units).
        public var distance: Double
        public var radius: Double
        public var resolution: Resolution

        public init(angle: Double, distance: Double, radius: Double, resolution: Resolution) {
            self.angle = angle; self.distance = distance; self.radius = radius; self.resolution = resolution
        }

        /// Fraction of 4π covered by the face.
        public var solidAngleFraction: Double {
            Geometry.diskSolidAngle(radius: radius, distance: distance) / (4 * .pi)
        }
    }

    public struct Input: Hashable, Sendable {
        public var reaction: Reaction
        /// Laboratory energy of the beam, keV, and its spread, keV FWHM.
        public var beamEnergy: Double
        public var beamSpread: Double = 0
        /// Excitation energy of the residual, keV.
        public var residualExcitation: Double = 0
        /// Layers the beam crosses before the target layer.
        public var layersBefore: [StackLayer] = []
        public var target: StackLayer
        /// Beam angle to the layer normal, degrees. A tilted target is turned to face the detector.
        public var targetAngle: Double = 0
        /// Fraction of the target atoms that are the reaction's target nuclide.
        public var activeFraction: Double = 1
        public var crossSection: CrossSection
        /// W(θ) = 1 + a₂P₂ + a₄P₄, in the c.m. for the ejectile, in the rest frame of the residual for its γ ray.
        public var a2: Double = 0
        public var a4: Double = 0
        public var detected: Detected = .ejectile
        public var detector: Detector
        /// Slow a charged ejectile down on its way out of the target layer.
        public var ejectileLoss = true
        public var events = 100_000
        public var seed: UInt64 = 1

        public init(reaction: Reaction, beamEnergy: Double, target: StackLayer, crossSection: CrossSection, detector: Detector) {
            self.reaction = reaction; self.beamEnergy = beamEnergy; self.target = target
            self.crossSection = crossSection; self.detector = detector
        }
    }

    public enum Failure: Error, Equatable, LocalizedError {
        case neutralBeam, invalidGeometry, noTargetNuclei, beamStops, noReactions, negativeAngularDistribution

        public var errorDescription: String? {
            switch self {
            case .neutralBeam: "The beam must be a charged particle with an energy above zero."
            case .invalidGeometry: "Check the distance and radius of the detector, the target thickness and its angle."
            case .noTargetNuclei: "The target material does not contain the target nuclide."
            case .beamStops: "The beam stops before the target layer."
            case .noReactions: "The cross section is zero everywhere on the beam's path, or the energy is below threshold."
            case .negativeAngularDistribution: "W(θ) is negative at some angles. Reduce a₂ or a₄."
            }
        }
    }

    // MARK: Output

    public struct Histogram: Hashable, Sendable {
        public let lower: Double
        public let width: Double
        public let counts: [Int]

        public init(lower: Double, width: Double, counts: [Int]) {
            self.lower = lower; self.width = width; self.counts = counts
        }

        /// Equal bins over `range` (default: all values). The bin width follows the interquartile range
        /// (Freedman–Diaconis), with 20 to 400 bins, unless `bins` is given.
        public init(_ values: [Double], range: ClosedRange<Double>? = nil, bins: Int? = nil) {
            guard let lo = range?.lowerBound ?? values.min(), let hi = range?.upperBound ?? values.max() else {
                self.init(lower: 0, width: 1, counts: []); return
            }
            let span = hi - lo
            guard span > 1e-9 * max(abs(hi), 1e-9) else {
                self.init(lower: lo - 0.5, width: 1, counts: [values.count]); return
            }
            var n = bins ?? 0
            if n <= 0 {
                // Quartiles of a subsample are enough for a bin width.
                let step = max(1, values.count / 5000)
                let s = stride(from: 0, to: values.count, by: step).map { values[$0] }.sorted()
                let iqr = s[3 * (s.count - 1) / 4] - s[(s.count - 1) / 4]
                let w = 2 * iqr / pow(Double(values.count), 1.0 / 3)
                n = w > 0 ? Int(min(400, max(20, (span / w).rounded(.up)))) : 20
            }
            let w = span / Double(n)
            var c = [Int](repeating: 0, count: n)
            for v in values where v >= lo && v <= hi { c[min(n - 1, Int((v - lo) / w))] += 1 }
            self.init(lower: lo, width: w, counts: c)
        }

        public func center(_ i: Int) -> Double { lower + (Double(i) + 0.5) * width }

        /// Width between the outermost half-maximum points of the lightly smoothed (1-2-1) histogram;
        /// nil below 100 entries, where it only follows the statistical fluctuations.
        public var fwhm: Double? {
            guard counts.count > 2, counts.reduce(0, +) >= 100 else { return nil }
            let c = [0.0, 0.0] + counts.map(Double.init) + [0.0, 0.0]
            var s = c
            for i in 1..<(c.count - 1) { s[i] = (c[i - 1] + 2 * c[i] + c[i + 1]) / 4 }
            let half = s.max()! / 2
            guard let a = s.firstIndex(where: { $0 >= half }), let b = s.lastIndex(where: { $0 >= half }),
                  a > 0, b < s.count - 1 else { return nil }
            let left = Double(a) - (s[a] - half) / (s[a] - s[a - 1])
            let right = Double(b) + (s[b] - half) / (s[b] - s[b + 1])
            return (right - left) * width
        }
    }

    public struct Sample: Hashable, Sendable {
        /// Laboratory angle, rad, and energy, keV, at emission.
        public let angle: Double
        public let energy: Double
    }

    public struct Output: Sendable {
        public let events: Int
        /// Events emitted towards the detector face.
        public let hits: Int
        /// Of these, particles that stop in the target layer.
        public let stoppedInTarget: Int
        public var detected: Int { hits - stoppedInTarget }

        /// Reactions per beam particle in the target layer.
        public let yieldPerIon: Double

        /// Detected energy, keV.
        public let energy: Histogram
        public let meanEnergy: Double?
        /// Standard deviation of the detected energy, keV.
        public let rms: Double?
        /// Reaction depth along the layer normal, Å.
        public let depth: Histogram
        public let meanDepth: Double
        /// Centre-of-mass energy of the reactions, keV.
        public let effectiveEnergy: Histogram
        public let meanEffectiveEnergy: Double
        /// Mean laboratory energy of the projectile at the reaction, keV.
        public let meanLabEnergy: Double

        /// The first events of the run, wherever they go, and the first that hit the detector.
        public let emitted: [Sample]
        public let accepted: [Sample]

        /// Fraction of the reactions emitted towards the detector and its binomial standard error.
        public var geometricEfficiency: Double { Double(hits) / Double(events) }
        public var efficiencyError: Double {
            // At least one count, so that an empty detector does not claim a zero error.
            let p = Double(max(hits, 1)) / Double(events)
            return (p * max(1 - p, 1 / Double(events)) / Double(events)).squareRoot()
        }

        public var csv: String {
            var out = "histogram,low,high,counts\n"
            for (name, h) in [("detected_energy_keV", energy), ("depth_A", depth), ("cm_energy_keV", effectiveEnergy)] {
                for (i, c) in h.counts.enumerated() {
                    out += "\(name),\(h.lower + Double(i) * h.width),\(h.lower + Double(i + 1) * h.width),\(c)\n"
                }
            }
            return out
        }
    }

    // MARK: Run

    /// Runs the simulation on the calling thread. `progress` receives the finished fraction. Throws
    /// `CancellationError` when the current task is cancelled.
    public static func run(_ input: Input, progress: (Double) -> Void = { _ in }) throws -> Output {
        let r = input.reaction, d = input.detector
        guard d.distance > 0, d.radius > 0, input.events > 0, input.target.thickness > 0,
              abs(input.targetAngle) < 90 else { throw Failure.invalidGeometry }
        let w = AngularDistribution(a2: input.a2, a4: input.a4)
        guard w.minimum >= 0 else { throw Failure.negativeAngularDistribution }
        let source = try ReactionSource(input)
        try Task.checkCancellation()

        // Detector axis in the x–z plane, beam along z. The layer normal n points downstream and is turned
        // so that the layer faces the detector.
        let theta = d.angle * .pi / 180
        let axis = (x: sin(theta), z: cos(theta))
        let cosEdge = d.distance / (d.distance * d.distance + d.radius * d.radius).squareRoot()
        let tilt = abs(input.targetAngle) * .pi / 180
        let normal = (x: (axis.z > 0 ? 1.0 : -1.0) * sin(tilt), z: cos(tilt))
        let thickness = input.target.thickness

        // The slowest and fastest ejectiles are within the c.m. sphere at the highest beam energy.
        var exit: RangeTable?
        if case .ejectile = input.detected, input.ejectileLoss, let e = r.ejectile.nuclide, e.z > 0 {
            let top = TwoBodyKinematics(reaction: r, beamEnergy: source.maximumEnergy, residualExcitation: input.residualExcitation)
            let fastest = max(top.solution(cmAngle: 0)?.ejectileEnergy ?? 0, top.solution(cmAngle: .pi)?.ejectileEnergy ?? 0)
            exit = try RangeTable(ion: StoppingIon(nuclide: e), target: input.target.target, maximumEnergy: fastest * 1.01)
        }
        let transition = GammaDoppler.recoilCorrected(transition: input.residualExcitation, mass: r.residual.kinematicMass)
        let channel = ChargedChannel.entrance(r)

        var rng = Generator(seed: input.seed)
        var energies: [Double] = [], depths: [Double] = [], cmEnergies: [Double] = []
        depths.reserveCapacity(input.events); cmEnergies.reserveCapacity(input.events)
        var emitted: [Sample] = [], accepted: [Sample] = []
        var hits = 0, stopped = 0, labSum = 0.0
        let block = 4096

        for i in 0..<input.events {
            if i % block == 0 {
                try Task.checkCancellation()
                progress(Double(i) / Double(input.events))
            }
            let (path, eLab) = source.sample(&rng)
            let depth = path * cos(tilt)
            depths.append(depth)
            cmEnergies.append(channel.cmEnergy(lab: eLab))
            labSum += eLab

            let k = TwoBodyKinematics(reaction: r, beamEnergy: eLab, residualExcitation: input.residualExcitation)
            var phi = 2 * .pi * rng.uniform()
            var cosLab: Double, energy: Double
            switch input.detected {
            case .ejectile:
                guard let s = k.solution(cmAngle: acos(w.sample(&rng))) else { continue }
                cosLab = cos(s.ejectileAngle); energy = s.ejectileEnergy
            case .residualGamma(let inFlight):
                guard let s = k.solution(cmAngle: acos(1 - 2 * rng.uniform())) else { continue }
                let c = w.sample(&rng), sn = (1 - c * c).squareRoot(), chi = 2 * .pi * rng.uniform()
                var n = (sn * cos(chi), sn * sin(chi), c)
                energy = transition
                if rng.uniform() < inFlight {
                    let beta = s.residualMomentum / (s.residualEnergy + k.m4)
                    let st = sin(s.residualAngle)
                    let b = (-beta * st * cos(phi), -beta * st * sin(phi), beta * cos(s.residualAngle))
                    let g = 1 / (1 - beta * beta).squareRoot()
                    let bn = b.0 * n.0 + b.1 * n.1 + b.2 * n.2
                    // Boost of the photon from the residual's rest frame to the laboratory.
                    let f = g * g / (g + 1) * bn + g
                    let e = g * (1 + bn)
                    n = ((n.0 + f * b.0) / e, (n.1 + f * b.1) / e, (n.2 + f * b.2) / e)
                    energy *= e
                }
                cosLab = max(-1, min(1, n.2)); phi = atan2(n.1, n.0)
            }

            let sinLab = max(0, 1 - cosLab * cosLab).squareRoot()
            let ux = sinLab * cos(phi)
            let isHit = ux * axis.x + cosLab * axis.z >= cosEdge
            if emitted.count < 1500 { emitted.append(Sample(angle: acos(cosLab), energy: energy)) }
            guard isHit else { continue }
            hits += 1
            if accepted.count < 500 { accepted.append(Sample(angle: acos(cosLab), energy: energy)) }

            if let exit {
                let along = ux * normal.x + cosLab * normal.z
                let out = along > 0 ? (thickness - depth) / along : depth / max(-along, 1e-12)
                guard let left = exit.energy(energy, after: out) else { stopped += 1; continue }
                energy = left
            }
            energies.append(energy + rng.gaussian() * d.resolution.fwhm(at: energy) / fwhmPerSigma)
        }
        progress(1)

        let n = Double(input.events)
        let mean = energies.isEmpty ? nil : energies.reduce(0, +) / Double(energies.count)
        let rms = mean.flatMap { m in
            energies.count > 1 ? (energies.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(energies.count - 1)).squareRoot() : nil
        }
        return Output(events: input.events, hits: hits, stoppedInTarget: stopped, yieldPerIon: source.yieldPerIon,
                      energy: Histogram(energies), meanEnergy: mean, rms: rms,
                      depth: Histogram(depths, range: 0...(source.pathLength * cos(tilt)), bins: 50), meanDepth: depths.reduce(0, +) / n,
                      effectiveEnergy: Histogram(cmEnergies), meanEffectiveEnergy: cmEnergies.reduce(0, +) / n,
                      meanLabEnergy: labSum / n, emitted: emitted, accepted: accepted)
    }

    static let fwhmPerSigma = 2 * (2 * log(2.0)).squareRoot()

    // MARK: - Random numbers

    /// SplitMix64: small, fast and the same on every platform, so a seed always reproduces its run.
    struct Generator {
        private var state: UInt64
        init(seed: UInt64) { state = seed }

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        /// Uniform in [0, 1).
        mutating func uniform() -> Double { Double(next() >> 11) * 0x1p-53 }

        /// Standard normal (Box–Muller).
        mutating func gaussian() -> Double {
            (-2 * log(1 - uniform())).squareRoot() * cos(2 * .pi * uniform())
        }
    }

    /// W(θ) = 1 + a₂P₂(cos θ) + a₄P₄(cos θ).
    struct AngularDistribution {
        let a2: Double, a4: Double

        func value(_ c: Double) -> Double {
            let c2 = c * c
            return 1 + a2 * (3 * c2 - 1) / 2 + a4 * (35 * c2 * c2 - 30 * c2 + 3) / 8
        }

        var minimum: Double { (0...200).map { value(Double($0) / 200) }.min()! }

        /// cos θ by rejection under the bound 1 + |a₂| + |a₄|.
        func sample(_ rng: inout Generator) -> Double {
            if a2 == 0, a4 == 0 { return 1 - 2 * rng.uniform() }
            let top = 1 + abs(a2) + abs(a4)
            while true {
                let c = 1 - 2 * rng.uniform()
                if rng.uniform() * top < value(c) { return c }
            }
        }
    }

    // MARK: - Reaction depth and energy

    /// Tabulated ρ(x, E) in the target layer: cells in depth × cells in (E − Ē)/s, plus one row per resonance.
    struct ReactionSource {
        private static let nz = 80, zMax = 8.0

        /// Per depth cell: start and length along the path (Å), energies at both ends and spread (keV).
        private var cells: [(x: Double, dx: Double, e0: Double, e1: Double, sigma: Double)] = []
        /// Resonance energies in the laboratory, keV.
        private var resonances: [Double] = []
        private var cumulative: [Double] = []

        /// Path length in the layer that can react, Å.
        let pathLength: Double
        let maximumEnergy: Double
        let yieldPerIon: Double

        init(_ input: Input) throws {
            let r = input.reaction
            guard input.beamEnergy > 0, r.projectile.z > 0 else { throw Failure.neutralBeam }
            guard input.activeFraction > 0 else { throw Failure.noTargetNuclei }
            let ion = StoppingIon(nuclide: r.projectile)
            var energy = input.beamEnergy, sigma = max(0, input.beamSpread) / fwhmPerSigma
            for loss in try LayerStack.transport(ion: ion, layers: input.layersBefore, energy: energy,
                                                 angle: input.targetAngle, sigmaIn: sigma) {
                guard !loss.stopped else { throw Failure.beamStops }
                energy = loss.energyOut; sigma = loss.sigma
            }

            let calculator = StoppingCalculator(ion: ion, target: input.target.target)
            let loss = try calculator.energyLoss(energy: energy, thickness: input.target.thickness,
                                                 angle: input.targetAngle, sigmaIn: sigma)

            let channel = ChargedChannel.entrance(r)
            let threshold = r.threshold(residualExcitation: input.residualExcitation)
            // Active nuclei per cm² and Å of path.
            let density = input.target.target.atomDensity * input.activeFraction * 1e-8
            let dz = 2 * Self.zMax / Double(Self.nz)
            let gauss = (0..<Self.nz).map { k in
                let z = -Self.zMax + (Double(k) + 0.5) * dz
                return exp(-z * z / 2) / (2 * Double.pi).squareRoot() * dz
            }
            func sigmaBarn(_ e: Double) -> Double {
                guard e > max(threshold, 1e-3) else { return 0 }
                switch input.crossSection {
                case .constant(let s): return s
                case .sFactor(let model, _, let ue):
                    let ecm = channel.cmEnergy(lab: e)
                    let s = channel.crossSection(sFactor: model.s(at: ecm), energy: ecm)
                    return ue > 0 ? s * channel.screeningFactor(energy: ecm, potential: ue) : s
                }
            }

            var sum = 0.0, top = 0.0
            let p = loss.profile
            cumulative.reserveCapacity(p.count * Self.nz)
            for i in p.indices.dropLast() {
                let c = (x: p[i].depth, dx: p[i + 1].depth - p[i].depth, e0: p[i].energy, e1: p[i + 1].energy,
                         sigma: (p[i].sigma + p[i + 1].sigma) / 2)
                cells.append(c)
                let mean = (c.e0 + c.e1) / 2
                for k in 0..<Self.nz {
                    let e = mean + (-Self.zMax + (Double(k) + 0.5) * dz) * c.sigma
                    let weight = gauss[k] * sigmaBarn(e) * 1e-24 * density * c.dx
                    if weight > 0 { sum += weight; if gauss[k] > 1e-9 { top = max(top, e + c.sigma) } }
                    cumulative.append(sum)
                }
            }
            if case .sFactor(_, let list, _) = input.crossSection {
                for res in list where res.energy > 0 && res.strength > 0 {
                    let eR = channel.labEnergy(cm: res.energy)
                    guard eR > threshold else { continue }
                    resonances.append(eR)
                    // ∫σ dE of a narrow resonance over the laboratory energy, cm² keV.
                    let area = channel.deBroglieHalfSquared(energy: res.energy) * res.strength * 1e-3
                        * (channel.m1 + channel.m2) / channel.m2
                    for c in cells {
                        // The probability density of having E_R, integrated over the cell with Ē linear in x.
                        let above = Self.normal((c.e0 - eR) / c.sigma) - Self.normal((c.e1 - eR) / c.sigma)
                        let weight = c.e0 > c.e1 ? area * density * c.dx * above / (c.e0 - c.e1) : 0
                        if weight > 0 { sum += weight; top = max(top, eR) }
                        cumulative.append(sum)
                    }
                }
            }
            guard sum > 0, sum.isFinite else { throw Failure.noReactions }
            yieldPerIon = sum
            maximumEnergy = top
            pathLength = p.last!.depth
        }

        /// Normal cumulative distribution; a step for ±∞ (no spread).
        private static func normal(_ z: Double) -> Double { z.isNaN ? 0.5 : 0.5 * erfc(-z / 2.0.squareRoot()) }

        /// Depth along the path (Å) and laboratory energy (keV) of one reaction.
        func sample(_ rng: inout Generator) -> (path: Double, energy: Double) {
            let u = rng.uniform() * yieldPerIon
            // First entry above u.
            var lo = 0, hi = cumulative.count - 1
            while lo < hi {
                let mid = (lo + hi) / 2
                if cumulative[mid] > u { hi = mid } else { lo = mid + 1 }
            }
            let smooth = cells.count * Self.nz
            let f = rng.uniform()
            if lo >= smooth {
                let (row, i) = (lo - smooth).quotientAndRemainder(dividingBy: cells.count)
                return (cells[i].x + f * cells[i].dx, resonances[row])
            }
            let c = cells[lo / Self.nz]
            let z = -Self.zMax + (Double(lo % Self.nz) + rng.uniform()) * 2 * Self.zMax / Double(Self.nz)
            return (c.x + f * c.dx, max(1e-3, c.e0 + f * (c.e1 - c.e0) + z * c.sigma))
        }
    }

    // MARK: - Ejectile on its way out

    /// Path length ∫dE/S of an ion in a material from 1 keV up, tabulated once per run.
    struct RangeTable {
        private let logStep: Double
        private var ranges: [Double] = [0]
        private static let floor = 1.0

        init(ion: StoppingIon, target: StoppingTarget, maximumEnergy: Double, points: Int = 600) throws {
            let calculator = StoppingCalculator(ion: ion, target: target)
            let top = max(maximumEnergy, 2 * Self.floor)
            logStep = log(top / Self.floor) / Double(points)
            // eV/(10¹⁵ atoms/cm²) → keV/Å
            let factor = 10 * target.atomsPerA3 / 1000
            var previous = Self.floor / (try calculator.stopping(at: Self.floor).total * factor)
            for i in 1...points {
                let e = Self.floor * exp(Double(i) * logStep)
                let f = e / (try calculator.stopping(at: e).total * factor)      // dE/S = E/S d(ln E)
                ranges.append(ranges[i - 1] + (previous + f) / 2 * logStep)
                previous = f
            }
        }

        /// Energy left after `path` Å, or nil when the ion stops (falls below 1 keV).
        func energy(_ e: Double, after path: Double) -> Double? {
            guard e > Self.floor else { return nil }
            let t = min(log(e / Self.floor) / logStep, Double(ranges.count - 1))
            let i = min(Int(t), ranges.count - 2)
            let left = ranges[i] + (t - Double(i)) * (ranges[i + 1] - ranges[i]) - path
            guard left > 0 else { return nil }
            var lo = 0, hi = ranges.count - 1
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if ranges[mid] <= left { lo = mid } else { hi = mid }
            }
            let f = (left - ranges[lo]) / (ranges[hi] - ranges[lo])
            return Self.floor * exp((Double(lo) + f) * logStep)
        }
    }
}
