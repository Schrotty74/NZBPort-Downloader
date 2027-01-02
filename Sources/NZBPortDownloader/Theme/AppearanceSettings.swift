import DownloaderCore
import AppKit
import Observation

enum AppAppearance: String, CaseIterable, Identifiable, Codable, Sendable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self { case .system: L("System"); case .light: L("Hell"); case .dark: L("Dunkel") }
    }
    var native: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum BackgroundStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case system, translucent, opaque
    var id: String { rawValue }
    var title: String {
        switch self { case .system: L("System"); case .translucent: L("Transparent"); case .opaque: L("Deckend") }
    }
}

@MainActor @Observable
final class AppearanceSettings {
    var mode: AppAppearance {
        didSet {
            defaults.set(mode.rawValue, forKey: "appearance")
            onModeChange?()
        }
    }
    var background: BackgroundStyle {
        didSet { defaults.set(background.rawValue, forKey: "backgroundStyle") }
    }
    /// 0 to 1, used only by the transparent background. The default is the look without adjustment.
    var transparency: Double {
        didSet { defaults.set(transparency, forKey: Self.transparencyKey) }
    }
    var theme: ColorTheme {
        didSet {
            defaults.set(theme.rawValue, forKey: "colorTheme")
            onModeChange?()
        }
    }
    nonisolated static let transparencyKey = "backgroundTransparency"
    nonisolated static let defaultTransparency = 0.5

    nonisolated static func transparency(in defaults: UserDefaults) -> Double {
        guard let value = defaults.object(forKey: transparencyKey) as? Double, value.isFinite else { return defaultTransparency }
        return min(max(value, 0), 1)
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var onModeChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = AppAppearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        background = BackgroundStyle(rawValue: defaults.string(forKey: "backgroundStyle") ?? "") ?? .system
        transparency = Self.transparency(in: defaults)
        theme = ColorTheme(rawValue: defaults.string(forKey: "colorTheme") ?? "") ?? .standard
    }
}
