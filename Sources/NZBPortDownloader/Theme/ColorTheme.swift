import AppKit
import SwiftUI

/// The palettes are independent of the system/light/dark appearance setting.
enum ColorTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case standard, coffee, ivory, mint

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: L("Standard")
        case .coffee: L("Coffee")
        case .ivory: L("Elfenbein")
        case .mint: L("Minze")
        }
    }

    var accent: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            switch self {
            case .standard:
                return NSColor(red: 0.16, green: 0.38, blue: 0.85, alpha: 1)
            case .coffee:
                return dark
                    ? NSColor(red: 0.86, green: 0.65, blue: 0.43, alpha: 1)
                    : NSColor(red: 0.45, green: 0.27, blue: 0.16, alpha: 1)
            case .ivory:
                return dark
                    ? NSColor(red: 0.95, green: 0.89, blue: 0.70, alpha: 1)
                    : NSColor(red: 0.48, green: 0.36, blue: 0.12, alpha: 1)
            case .mint:
                return dark
                    ? NSColor(red: 0.43, green: 0.82, blue: 0.64, alpha: 1)
                    : NSColor(red: 0.13, green: 0.42, blue: 0.31, alpha: 1)
            }
        })
    }

    /// Fill of boxes on top of the window color. The standard theme keeps the native look.
    var boxColor: Color { self == .standard ? .clear : accent.opacity(0.12) }

    /// Fill of the header and footer.
    var barColor: Color { self == .standard ? .clear : accent.opacity(0.08) }

    var windowColor: NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            switch self {
            case .standard:
                return .windowBackgroundColor
            case .coffee:
                return dark
                    ? NSColor(red: 0.19, green: 0.11, blue: 0.075, alpha: 1)
                    : NSColor(red: 0.89, green: 0.79, blue: 0.69, alpha: 1)
            case .ivory:
                return dark
                    ? NSColor(red: 0.37, green: 0.34, blue: 0.27, alpha: 1)
                    : NSColor(red: 0.99, green: 0.97, blue: 0.89, alpha: 1)
            case .mint:
                return dark
                    ? NSColor(red: 0.05, green: 0.19, blue: 0.145, alpha: 1)
                    : NSColor(red: 0.80, green: 0.93, blue: 0.86, alpha: 1)
            }
        }
    }
}
