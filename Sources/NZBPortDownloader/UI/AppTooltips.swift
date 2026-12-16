import AppKit
import SwiftUI

enum AppTooltips {
    static let preferenceKey = "showAppTooltips"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: preferenceKey) as? Bool ?? true
    }

    static func text(_ message: String) -> String? {
        isEnabled() ? message : nil
    }
}

private struct AppTooltip: ViewModifier {
    @AppStorage(AppTooltips.preferenceKey) private var isEnabled = true
    let message: String

    func body(content: Content) -> some View {
        if isEnabled {
            content.help(message)
        } else {
            content
        }
    }
}

extension View {
    func appTooltip(_ message: String) -> some View {
        modifier(AppTooltip(message: message))
    }
}

@MainActor
extension NSMenuItem {
    func setAppMenuSymbol(_ symbol: String) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) {
            preferredImageVisibility = .visible
        }
    }
}

/// The window's SwiftUI popup does not consistently forward help on its first level.
@MainActor
enum WindowOptionsEntry: CaseIterable {
    case clipboard, categories, indexers, history, settings, about

    var title: String {
        switch self {
        case .clipboard: L("Aus Zwischenablage hinzufügen")
        case .categories: L("Kategorien …")
        case .indexers: L("Suchdienste")
        case .history: L("Downloadverlauf")
        case .settings: L("Einstellungen")
        case .about: L("Über NZBPort Downloader")
        }
    }

    var symbol: String {
        switch self {
        case .clipboard: "doc.on.clipboard"
        case .categories: "folder"
        case .indexers: "magnifyingglass"
        case .history: "clock"
        case .settings: "gearshape"
        case .about: "info.circle"
        }
    }

    var tooltip: String {
        switch self {
        case .clipboard: L("Importiert einen NZBlnk oder kopierte Usenet-Angaben.")
        case .categories: L("Verwaltet Kategorien, Zielordner und Titelregeln.")
        case .indexers: L("Legt fest, welche Dienste in welcher Reihenfolge suchen.")
        case .history: L("Öffnet den Verlauf der Downloads.")
        case .settings: L("Öffnet die Einstellungen der App.")
        case .about: L("Zeigt Versionsinformationen und Updates.")
        }
    }

    static func applyPresentation(to menu: NSMenu, enabled: Bool) {
        let entries = menu.items.filter { !$0.isSeparatorItem && !$0.isHidden }
        let options = allCases
        guard entries.map(\.title) == options.map(\.title) else { return }
        for (item, option) in zip(entries, options) {
            item.indentationLevel = 0
            item.setAppMenuSymbol(option.symbol)
            item.toolTip = enabled ? option.tooltip : nil
        }
    }
}
