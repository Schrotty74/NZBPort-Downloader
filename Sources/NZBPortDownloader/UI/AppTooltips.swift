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

@MainActor
enum WindowOptionsEntry: CaseIterable {
    case clipboard, categories, indexers, rss, history, settings, about

    var title: String {
        switch self {
        case .clipboard: L("Aus Zwischenablage hinzufügen")
        case .categories: L("Kategorien …")
        case .indexers: L("Suchdienste")
        case .rss: L("RSS-Abos")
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
        case .rss: "dot.radiowaves.up.forward"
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
        case .rss: L("Verwaltet abonnierte RSS-Feeds deiner Indexer.")
        case .history: L("Öffnet den Verlauf der Downloads.")
        case .settings: L("Öffnet die Einstellungen der App.")
        case .about: L("Zeigt Versionsinformationen und Updates.")
        }
    }

    static func makeMenu(settings: NSMenu, target: AnyObject?, action: Selector?, tooltips: Bool) -> NSMenu {
        let menu = NSMenu()
        for option in allCases {
            if option == .settings { menu.addItem(.separator()) }
            let item = NSMenuItem(title: option.title, action: action, keyEquivalent: "")
            item.setAppMenuSymbol(option.symbol)
            item.toolTip = tooltips ? option.tooltip : nil
            if option == .settings {
                item.action = nil
                item.submenu = settings
            } else {
                item.target = target
                item.representedObject = option
            }
            menu.addItem(item)
        }
        return menu
    }
}

struct WindowOptionsButton: NSViewRepresentable {
    let tint: Color
    let makeSettingsMenu: () -> NSMenu
    let select: (WindowOptionsEntry) -> Void
    @AppStorage(AppTooltips.preferenceKey) private var tooltips = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSButton {
        let label = L("App-Menü öffnen")
        let icon = NSImage(systemSymbolName: "gearshape", accessibilityDescription: label) ?? NSImage()
        let button = NSButton(image: icon, target: context.coordinator, action: #selector(Coordinator.openMenu(_:)))
        button.isBordered = false
        button.setAccessibilityLabel(label)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.parent = self
        button.contentTintColor = NSColor(tint)
        button.toolTip = tooltips ? L("App-Menü öffnen") : nil
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: WindowOptionsButton

        init(_ parent: WindowOptionsButton) { self.parent = parent }

        @objc func openMenu(_ button: NSButton) {
            let menu = WindowOptionsEntry.makeMenu(settings: parent.makeSettingsMenu(), target: self,
                                                   action: #selector(selectItem(_:)), tooltips: parent.tooltips)
            menu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: button.bounds.minY), in: button)
        }

        @objc private func selectItem(_ item: NSMenuItem) {
            guard let option = item.representedObject as? WindowOptionsEntry else { return }
            parent.select(option)
        }
    }
}
