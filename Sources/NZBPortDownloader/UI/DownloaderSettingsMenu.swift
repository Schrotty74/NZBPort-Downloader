import AppKit
import DownloaderCore
import SwiftUI
import UniformTypeIdentifiers

struct DownloaderSettingsMenu: View {
    let model: DirectDownloadsModel
    let watcher: WatchedNZBFolderMonitor
    let history: DownloadHistoryController
    @Bindable var appearance: AppearanceSettings
    @Bindable var language: LanguageSettings
    let loginItem: LoginItemSettings
    let open: (DownloaderPanel) -> Void
    @AppStorage(AppTooltips.preferenceKey) private var showsAppTooltips = true

    var body: some View {
        Menu(L("Schalter"), systemImage: "switch.2") {
            switches
        }
        .appTooltip(L("Schaltet einzelne App-Funktionen ein oder aus."))
        Menu(L("Downloadordner"), systemImage: "folder.badge.plus") {
            if let folder = watcher.folder {
                Text(folder.lastPathComponent)
                Button(L("Überwachung beenden")) { watcher.stop() }
                    .appTooltip(L("Beendet den automatischen Import aus diesem Ordner."))
            }
            Button(L("Überwachten Ordner wählen …")) { watcher.chooseFolder() }
                .appTooltip(L("Wählt den Ordner für den automatischen NZB-Import."))
        }
        .appTooltip(L("Verwaltet den Ordner für den automatischen NZB-Import."))
        Button(L("Archiv entpacken"), systemImage: "archivebox") { open(.archiveExtraction) }
            .appTooltip(L("Öffnet die Einstellungen für Entpacken, PAR2 und Vorabprüfung."))
        Button(L("Dateiendungen"), systemImage: "line.3.horizontal.decrease") { open(.fileExtensions) }
            .appTooltip(L("Legt fest, welche Dateiendungen am Ziel abgelegt werden."))
        Button(L("Sortierung"), systemImage: "folder") { open(.sorting) }
            .appTooltip(L("Bearbeitet die Sortiervorlagen für Filme und Serien."))
        Button(L("Handy-Zugriff …"), systemImage: "iphone") { open(.mobileAccess) }
            .appTooltip(L("Öffnet die Einstellungen für die Weboberfläche im Heimnetz."))
        Divider()
        Menu(L("Sprache"), systemImage: "globe") {
            Picker(L("Sprache"), selection: $language.selection) {
                ForEach(AppLanguage.allCases) { choice in Text(choice.title).tag(choice) }
            }
            .pickerStyle(.inline)
        }
        .appTooltip(L("Ändert die Sprache der App."))
        Menu(L("Erscheinungsbild"), systemImage: "circle.lefthalf.filled") {
            Picker(L("Farbschema"), selection: $appearance.mode) {
                ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
            }
            .appTooltip(L("Wählt helles, dunkles oder systemabhängiges Aussehen."))
            Picker(L("Farbthema"), selection: $appearance.theme) {
                ForEach(ColorTheme.allCases) { theme in Text(theme.title).tag(theme) }
            }
            .appTooltip(L("Ändert das Farbthema der App."))
            Picker(L("Fensterhintergrund"), selection: $appearance.background) {
                ForEach(BackgroundStyle.allCases) { style in Text(style.title).tag(style) }
            }
            .appTooltip(L("Wählt den Fensterhintergrund."))
            Button(L("Transparenz …")) { open(.transparency) }
                .disabled(appearance.background != .translucent)
                .appTooltip(L("Stellt ein, wie stark der Schreibtisch durchscheint."))
        }
        .appTooltip(L("Ändert Farben und Hintergrund der App."))
        Divider()
        Button(L("Einrichtung …"), systemImage: "wand.and.stars") { open(.setup) }
            .appTooltip(L("Öffnet die Optionen für Einrichtung und Zurücksetzen."))
        Button(L("Sicherung …"), systemImage: "externaldrive") { open(.backup) }
            .appTooltip(L("Öffnet Import und Export der Einstellungen."))
    }

    @ViewBuilder private var switches: some View {
        Toggle(L("Neue Downloads pausiert hinzufügen"), isOn: Binding(
            get: { model.settings.addsDownloadsPaused }, set: { model.setSetting(\.addsDownloadsPaused, to: $0) }
        ))
        .appTooltip(L("Neue Aufträge warten auf einen manuellen Start."))
        Toggle(L("Korrigierte Releases zulassen"), isOn: Binding(
            get: { model.settings.allowsCorrectedReleases }, set: { model.setSetting(\.allowsCorrectedReleases, to: $0) }
        ))
        .appTooltip(L("Lässt die erste mit PROPER, REAL oder REPACK gekennzeichnete Korrektur ohne Variantenwarnung zu."))
        Toggle(L("Bei mehreren Folge-NZBs nachfragen"), isOn: Binding(
            get: { model.settings.asksAboutMultipleFollowUpNZBs }, set: { model.setSetting(\.asksAboutMultipleFollowUpNZBs, to: $0) }
        ))
        .appTooltip(L("Ohne Nachfrage werden alle gültigen Folge-NZBs übernommen."))
        Toggle(L("Punkte in Ordnernamen ersetzen"), isOn: Binding(
            get: { model.settings.replacesFolderDots }, set: { model.setSetting(\.replacesFolderDots, to: $0) }
        ))
        .appTooltip(L("Ersetzt Punkte durch Leerzeichen in automatisch erstellten Zielordnern."))
        Toggle(L("Mitteilungen bei Abschluss und Fehler"), isOn: Binding(
            get: { history.notificationsEnabled },
            set: { enabled in Task { await history.setNotificationsEnabled(enabled) } }
        ))
        .disabled(history.requestingNotificationPermission)
        .appTooltip(L("Benachrichtigt bei abgeschlossenen und fehlgeschlagenen Downloads."))
        if let message = history.notificationMessage { Text(message) }
        Toggle(L("Beim Anmelden starten"), isOn: Binding(
            get: { loginItem.requested }, set: { loginItem.setEnabled($0) }
        ))
        .disabled(loginItem.changing)
        .appTooltip(L("Startet NZBPort Downloader bei der Anmeldung."))
        if loginItem.needsApproval {
            Button(L("In macOS erlauben …")) { loginItem.openSystemSettings() }
                .appTooltip(L("Öffnet die macOS-Einstellungen für Anmeldeobjekte."))
        }
        Toggle(L("Mac beim Laden wach halten"), isOn: Binding(
            get: { model.settings.keepsMacAwake }, set: { model.setSetting(\.keepsMacAwake, to: $0) }
        ))
        .appTooltip(L("Verhindert den Ruhezustand, solange Downloads laufen. Der Bildschirm darf sich ausschalten."))
        Toggle(L("Übernommene NZB-Dateien in den Papierkorb legen"), isOn: Binding(
            get: { model.settings.trashesImportedNZBs }, set: { model.setSetting(\.trashesImportedNZBs, to: $0) }
        ))
        .appTooltip(L("Legt erfolgreich importierte NZB-Dateien in den Papierkorb."))
        Toggle(L("Tooltips anzeigen"), isOn: $showsAppTooltips)
            .appTooltip(L("Zeigt Kurzhinweise, wenn der Mauszeiger über einer Schaltfläche steht."))
    }

    static func applySymbols(to menu: NSMenu) {
        guard menu.items.contains(where: { $0.title == L("Schalter") && $0.hasSubmenu }) else { return }
        let symbols = [
            L("Schalter"): "switch.2",
            L("Downloadordner"): "folder.badge.plus",
            L("Archiv entpacken"): "archivebox",
            L("Dateiendungen"): "line.3.horizontal.decrease",
            L("Sortierung"): "folder",
            L("Handy-Zugriff …"): "iphone",
            L("Sprache"): "globe",
            L("Erscheinungsbild"): "circle.lefthalf.filled",
            L("Einrichtung …"): "wand.and.stars",
            L("Sicherung …"): "externaldrive"
        ]
        for item in menu.items {
            if let symbol = symbols[item.title] { item.setAppMenuSymbol(symbol) }
        }
    }
}
