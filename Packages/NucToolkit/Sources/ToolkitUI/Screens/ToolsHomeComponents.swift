import SwiftUI

extension ToolSection {
    var symbol: String {
        switch title {
        case "Reaction": "atom"
        case "Cross-Section Data": "chart.dots.scatter"
        case "Targets & Stopping": "square.stack.3d.down.right.fill"
        case "Nuclear Astrophysics": "sun.max.fill"
        case "Planning & Simulation": "calendar.badge.clock"
        case "Detectors & Spectra": "dot.radiowaves.left.and.right"
        default: "books.vertical.fill"
        }
    }
    var tint: Color {
        switch title {
        case "Reaction": .indigo
        case "Cross-Section Data": .mint
        case "Targets & Stopping": .orange
        case "Nuclear Astrophysics": .yellow
        case "Planning & Simulation": .green
        case "Detectors & Spectra": .purple
        default: .gray
        }
    }
}
