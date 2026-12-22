import Foundation

/// Codes that experimental nuclear physicists use next to this app, with the authors' pages.
public enum ExternalCodes {
    public struct Code: Identifiable, Hashable, Sendable {
        public let name: String, purpose: String
        public let url: URL
        public var id: String { name }
    }

    private static func code(_ name: String, _ purpose: String, _ url: String) -> Code {
        Code(name: name, purpose: purpose, url: URL(string: url)!)
    }

    public static let catalog: [Code] = [
        code("TALYS", "Statistical-model reaction cross sections", "https://github.com/arjankoning1/talys"),
        code("AZURE2", "Multichannel R-matrix fits and extrapolations", "https://github.com/AZURE2DEV/AZURE2"),
        code("FRESCO", "Coupled-channels and transfer reactions", "https://www.fresco.org.uk"),
        code("Geant4", "Detector and shielding simulation", "https://geant4.web.cern.ch"),
        code("SRIM", "Stopping and range tables", "http://www.srim.org"),
        code("LunaSRIM", "SRIM-2013 stopping from Python", "https://github.com/skowrons94/LunaSRIM"),
        code("NJOY2016", "Processing of ENDF evaluations", "https://github.com/njoy/NJOY2016"),
        code("PREPRO", "Resonance reconstruction and Doppler broadening of ENDF files", "https://github.com/IAEA-NDS/PREPRO"),
        code("KSHELL", "Shell-model calculations", "https://github.com/GaffaSnobb/kshell"),
        code("pynucastro", "Reaction rates and networks", "https://github.com/pynucastro/pynucastro"),
        code("MESA", "Stellar evolution", "https://docs.mesastar.org"),
        code("ROOT", "Data analysis", "https://root.cern"),
    ]

    /// The script writes into the Application Scripts folder of one app: this one, whatever identifier it was signed with.
    static func installer(_ script: String, bundle: String?) -> String {
        guard let bundle, bundle.wholeMatch(of: /[A-Za-z0-9.-]+/) != nil else { return script }
        return script.replacingOccurrences(of: "${GAMOW_BUNDLE:-com.acompagnucci.gamow.mac}", with: "${GAMOW_BUNDLE:-\(bundle)}")
    }

    /// Script that connects (or installs) TALYS on a Mac: Resources/gamow-codes.sh.
    public static var talysInstaller: String? {
        Bundle.module.url(forResource: "gamow-codes", withExtension: "sh").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            .map { installer($0, bundle: Bundle.main.bundleIdentifier) }
    }
}
