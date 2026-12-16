import AppKit
import DownloaderCore
import SwiftUI
import UniformTypeIdentifiers

enum DownloaderPanel: String, CaseIterable {
    case categories, indexers, archiveExtraction, fileExtensions, sorting, setup, backup, mobileAccess, about

    var compactContentSize: NSSize? {
        switch self {
        case .archiveExtraction: NSSize(width: 380, height: 150)
        case .backup: NSSize(width: 400, height: 225)
        default: nil
        }
    }

    var title: String {
        switch self {
        case .categories: L("Kategorien")
        case .indexers: L("Suchdienste")
        case .archiveExtraction: L("Archiv entpacken")
        case .fileExtensions: L("Dateiendungen")
        case .sorting: L("Sortierung")
        case .setup: L("Einrichtung")
        case .backup: L("Sicherung")
        case .mobileAccess: L("Handy-Zugriff")
        case .about: L("Über NZBPort Downloader")
        }
    }

}

struct RelayRootView: View {
    @Bindable var model: DirectDownloadsModel
    @Bindable var appearance: AppearanceSettings
    @Bindable var language: LanguageSettings
    let loginItem: LoginItemSettings
    let watcher: WatchedNZBFolderMonitor
    let history: DownloadHistoryController
    let mobileAccess: MobileDownloadsAccess
    var applyBackup: (DownloaderSettingsBackup) -> Void
    var resetSettings: () -> Void
    var resetApp: () -> Void = {}
    var openPanel: (DownloaderPanel) -> Void
    var goBack: () -> Void
    var openHistory: () -> Void
    var openFileList: (DirectDownloadJob) -> Void
    var fitContent: (CGFloat) -> Void
    var fitOnboarding: (CGFloat?) -> Void = { _ in }
    var fitSettings: (DownloaderPanel, CGFloat) -> Void = { _, _ in }
    @State private var dropTargeted = false
    @State private var headerHeight: CGFloat?
    @State private var bodyHeight: CGFloat?
    @State private var footerHeight: CGFloat?

    private func reportHeight() {
        guard !model.showsOnboarding, model.settingsPage == nil, let headerHeight, let bodyHeight, let footerHeight else { return }
        fitContent(headerHeight + bodyHeight + footerHeight)
    }

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSImage(named: "BrandMark") ?? NSImage(size: .zero))
                    .resizable().renderingMode(.template).scaledToFit()
                    .frame(width: 29, height: 29)
                    .foregroundStyle(appearance.theme.accent)
                    .accessibilityHidden(true)
                Text("NZBPort Downloader").font(RelayTheme.brandFont)
                Spacer()
                optionsMenu
            }
            .padding(.horizontal, RelayTheme.pagePadding).padding(.vertical, 12)
            Divider()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _, height in
            headerHeight = height
            reportHeight()
        }
    }

    private var optionsMenu: some View {
        Menu {
            Button(WindowOptionsEntry.clipboard.title, systemImage: WindowOptionsEntry.clipboard.symbol) { model.pasteLink() }
                .appTooltip(WindowOptionsEntry.clipboard.tooltip)
            Button(WindowOptionsEntry.categories.title, systemImage: WindowOptionsEntry.categories.symbol) { openPanel(.categories) }
                .appTooltip(WindowOptionsEntry.categories.tooltip)
            Button(WindowOptionsEntry.indexers.title, systemImage: WindowOptionsEntry.indexers.symbol) { openPanel(.indexers) }
                .appTooltip(WindowOptionsEntry.indexers.tooltip)
            Button(WindowOptionsEntry.history.title, systemImage: WindowOptionsEntry.history.symbol, action: openHistory)
                .appTooltip(WindowOptionsEntry.history.tooltip)
            Divider()
            Menu {
                DownloaderSettingsMenu(model: model, watcher: watcher, history: history, appearance: appearance,
                                       language: language, loginItem: loginItem, open: openPanel)
            } label: {
                Text(WindowOptionsEntry.settings.title)
            }
            .appTooltip(WindowOptionsEntry.settings.tooltip)
            Button(WindowOptionsEntry.about.title, systemImage: WindowOptionsEntry.about.symbol) { openPanel(.about) }
                .appTooltip(WindowOptionsEntry.about.tooltip)
        } label: {
            Image(systemName: "gearshape")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .appTooltip(L("App-Menü öffnen"))
        .accessibilityLabel(L("App-Menü öffnen"))
    }

    private var scrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RelayTheme.sectionSpacing) {
                if let notice = model.notice { NoticeView(notice: notice).id("directNotice") }
                if let duplicate = model.duplicateImport {
                    GroupBox(duplicate.reason.heading) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(duplicate.intake.title)
                            if case .mediaVariant = duplicate.reason {
                                Text(duplicate.reason.message).font(.caption).foregroundStyle(.secondary)
                            }
                            HStack {
                                Button(L("Trotzdem hinzufügen")) { model.resolveDuplicate(duplicate.intake, add: true) }
                                    .appTooltip(L("Fügt den bereits importierten Auftrag erneut hinzu."))
                                Button(L("Abbrechen"), role: .cancel) { model.resolveDuplicate(duplicate.intake, add: false) }
                                    .appTooltip(L("Schließt die Nachfrage und verwirft den doppelten Import."))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if let intake = model.categorySelection {
                    IntakeCategoryView(model: model, intake: intake).id(intake.id)
                }
                if let intake = model.currentIntake {
                    HStack {
                        ProgressView(L("NZB wird gesucht …"))
                        Text(intake.title).lineLimit(1)
                        if model.canCancelDirectSearch {
                            Button(L("Abbrechen"), action: model.cancelDirectSearch)
                                .appTooltip(L("Bricht die laufende Direktsuche ab."))
                        }
                    }
                }
                if !model.pendingIntakes.isEmpty {
                    GroupBox(L("Wartende Eingänge")) {
                        ForEach(model.pendingIntakes) { intake in
                            HStack {
                                Text(intake.title).lineLimit(1)
                                Spacer()
                                Button(L("NZB speichern …"), systemImage: "square.and.arrow.down") {
                                    model.saveNZB(for: intake)
                                }.labelStyle(.iconOnly)
                                    .appTooltip(L("Speichert die NZB-Datei an einem gewählten Ort."))
                                relayDestructiveButton {
                                    model.removePendingIntake(intake.id)
                                } label: {
                                    Label(L("Entfernen"), systemImage: "minus.circle")
                                        .labelStyle(.iconOnly)
                                }
                                .appTooltip(L("Entfernt diesen wartenden Import."))
                            }
                        }
                    }
                }
                DirectDownloadsView(model: model, userGuideURL: language.effectiveLanguage.userGuideURL,
                                    openFileList: openFileList)
            }
            .padding(RelayTheme.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _, height in
                bodyHeight = height
                reportHeight()
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 7) {
                Circle().fill(model.hasServer ? Color.green : Color.secondary).frame(width: 6, height: 6)
                Text(model.hasServer ? L("Usenet-Server bereit") : L("Usenet-Server einrichten"))
                    .lineLimit(1)
                Spacer()
                if let activeJob = model.activeJob {
                    Text(model.jobs.first(where: { $0.id == activeJob })?.title ?? L("Download läuft …"))
                        .lineLimit(1).truncationMode(.middle)
                } else {
                    Text(L("Für deinen Mac"))
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.horizontal, RelayTheme.pagePadding).padding(.vertical, 9)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _, height in
            footerHeight = height
            reportHeight()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.showsOnboarding {
                DownloaderOnboardingView(model: model, appearance: appearance)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        fitOnboarding(height)
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
            } else if let panel = model.settingsPage {
                HStack(spacing: 12) {
                    Button(L("Zurück"), systemImage: "chevron.left", action: goBack)
                        .appTooltip(L("Kehrt zur Downloadübersicht zurück."))
                    Text(panel.title).font(.headline)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, RelayTheme.pagePadding)
                .padding(.vertical, 12)
                Divider()
                DownloaderSettingsPageContent(
                    panel: panel, model: model, loginItem: loginItem, watcher: watcher,
                    mobileAccess: mobileAccess, applyBackup: applyBackup, resetSettings: resetSettings,
                    resetApp: resetApp, goBack: goBack,
                    reportOverflow: { fitSettings(panel, $0) }
                )
                .id(panel)
            } else {
                header.fixedSize(horizontal: false, vertical: true)
                scrollContent
                footer.fixedSize(horizontal: false, vertical: true)
            }
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(appearance.theme.accent, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL, .url, .plainText], delegate: NZBImportDropDelegate(isTargeted: $dropTargeted) {
            guard !model.showsOnboarding else { return }
            if model.settingsPage != nil { goBack() }
            model.add($0)
        })
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in dropTargeted = false }
        .onChange(of: model.showsOnboarding) { _, isRunning in
            if !isRunning { fitOnboarding(nil) }
        }
        .environment(\.locale, Localization.locale)
        .environment(\.colorTheme, appearance.theme)
        .tint(appearance.theme.accent)
        // AppKit sets the window minimum. Let the scroll viewport fit the content area it receives.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { RelayBackground(style: appearance.background) }
        .relayGlassControls()
        .id(language.effectiveLanguage)
        .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
            language.refreshSystemLanguage()
        }
    }
}

private struct NZBImportDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    let receive: ([URL]) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [UTType.fileURL, .url, .plainText])
    }

    func dropEntered(info: DropInfo) { isTargeted = validateDrop(info: info) }
    func dropExited(info: DropInfo) { isTargeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: validateDrop(info: info) ? .copy : .cancel)
    }
    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        let types: [UTType] = [.fileURL, .url, .plainText]
        let providers = info.itemProviders(for: types)
        for provider in providers {
            guard let format = types.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) else { continue }
            provider.loadItem(forTypeIdentifier: format.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    if format == .plainText {
                        url = String(data: data, encoding: .utf8).flatMap {
                            URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                    } else { url = URL(dataRepresentation: data, relativeTo: nil) }
                }
                else if let value = item as? URL { url = value }
                else if let value = item as? String { url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)) }
                else { url = nil }
                guard let url,
                      url.scheme?.lowercased() == "nzblnk" || (url.isFileURL && url.pathExtension.lowercased() == "nzb")
                else { return }
                Task { @MainActor in receive([url]) }
            }
        }
        return !providers.isEmpty
    }
}

private struct IntakeCategoryView: View {
    let model: DirectDownloadsModel
    let intake: DirectIntake
    @State private var filter = ""

    var body: some View {
        let categories = model.settings.visibleCategories.filter {
            filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter)
        }
        let suggested = model.settings.suggestedCategory(for: intake.title)
        GroupBox(L("Kategorie wählen")) {
            VStack(alignment: .leading, spacing: 9) {
                Text(intake.title)
                HStack {
                    TextField(L("Kategorien filtern"), text: $filter)
                    Picker(L("Priorität"), selection: Binding(
                        get: { model.chosenPriority }, set: { model.chosenPriority = $0 }
                    )) {
                        ForEach(DirectDownloadJob.Priority.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .appTooltip(L("Legt die Reihenfolge dieses Auftrags in der Warteschlange fest."))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 115))], alignment: .leading) {
                    ForEach(categories) { category in
                        Button {
                            model.selectCategory(category, for: intake)
                        } label: {
                            if category.id == suggested { Label(category.title, systemImage: "checkmark") }
                            else { Text(category.title) }
                        }
                        .appTooltip(L("Fügt den Auftrag in dieser Kategorie hinzu."))
                    }
                }
                HStack {
                    if model.settings.visibleCategories.isEmpty {
                        Button(L("Standardordner")) { model.selectStandardFolder(for: intake) }
                            .appTooltip(L("Fügt den Auftrag mit dem Standard-Zielordner hinzu."))
                    }
                    Button(L("NZB speichern …")) { model.saveNZB(for: intake) }
                        .appTooltip(L("Speichert die NZB-Datei an einem gewählten Ort."))
                    Button(L("Abbrechen"), role: .cancel) { model.cancelCategorySelection() }
                        .appTooltip(L("Verwirft den aktuellen Import."))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension DirectDownloadJob.Priority {
    var title: String {
        switch self {
        case .low: L("Niedrig")
        case .normal: L("Normal")
        case .high: L("Hoch")
        case .immediate: L("Sofort")
        }
    }
}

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
            get: { model.settings.addsDownloadsPaused }, set: { model.setAddsDownloadsPaused($0) }
        ))
        .appTooltip(L("Neue Aufträge warten auf einen manuellen Start."))
        Toggle(L("Korrigierte Releases zulassen"), isOn: Binding(
            get: { model.settings.allowsCorrectedReleases }, set: { model.setAllowsCorrectedReleases($0) }
        ))
        .appTooltip(L("Lässt die erste mit PROPER, REAL oder REPACK gekennzeichnete Korrektur ohne Variantenwarnung zu."))
        Toggle(L("Bei mehreren Folge-NZBs nachfragen"), isOn: Binding(
            get: { model.settings.asksAboutMultipleFollowUpNZBs }, set: { model.setAsksAboutMultipleFollowUpNZBs($0) }
        ))
        .appTooltip(L("Ohne Nachfrage werden alle gültigen Folge-NZBs übernommen."))
        Toggle(L("Punkte in Ordnernamen ersetzen"), isOn: Binding(
            get: { model.settings.replacesFolderDots }, set: { model.setReplacesFolderDots($0) }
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
        Toggle(L("Übernommene NZB-Dateien in den Papierkorb legen"), isOn: Binding(
            get: { model.settings.trashesImportedNZBs }, set: { model.setTrashesImportedNZBs($0) }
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

extension View {
    func reportSettingsScrollOverflow(_ report: @escaping (CGFloat) -> Void) -> some View {
        onScrollGeometryChange(for: CGFloat.self) { geometry in
            max(0, ceil(geometry.contentSize.height - geometry.containerSize.height))
        } action: { _, overflow in
            if overflow > 1 { report(overflow) }
        }
    }
}

private struct DownloaderSettingsPageContent: View {
    let panel: DownloaderPanel
    let model: DirectDownloadsModel
    let loginItem: LoginItemSettings
    let watcher: WatchedNZBFolderMonitor
    let mobileAccess: MobileDownloadsAccess
    let applyBackup: (DownloaderSettingsBackup) -> Void
    let resetSettings: () -> Void
    let resetApp: () -> Void
    let goBack: () -> Void
    let reportOverflow: (CGFloat) -> Void

    var body: some View {
        Group {
            switch panel {
            case .categories:
                DirectCategoriesView(model: model, reportOverflow: reportOverflow)
            case .indexers:
                DirectIndexerSettingsView(model: model, draft: model.settings.indexers, close: goBack,
                                          reportOverflow: reportOverflow)
            case .archiveExtraction, .fileExtensions, .sorting, .setup, .backup, .mobileAccess, .about:
                ScrollView {
                    settingsBody
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(RelayTheme.pagePadding)
                }
                .reportSettingsScrollOverflow(reportOverflow)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var settingsBody: some View {
        switch panel {
        case .archiveExtraction:
            ArchiveExtractionSettingsView(model: model)
        case .fileExtensions:
            DownloadExtensionSettingsView(model: model, filter: model.settings.extensionFilter)
        case .sorting:
            DownloadSortingSettingsView(model: model, sorting: model.settings.sorting)
        case .setup:
            DownloaderSetupSettingsView(model: model, resetSettings: resetSettings, resetApp: resetApp)
        case .backup:
            DownloaderSettingsBackupView(settings: model.settings, launchAtLogin: loginItem.requested,
                                         watchedFolderPath: watcher.backupPath, mobileAccess: mobileAccess,
                                         canReset: model.canApplySettings,
                                         onApply: applyBackup, onReset: resetSettings, onFullReset: resetApp)
            if model.isResetting { ProgressView() }
            if let notice = model.notice, notice.isError { Text(notice.text).foregroundStyle(.secondary) }
        case .mobileAccess:
            MobileDownloadsSettingsView(access: mobileAccess, downloads: model)
        case .about:
            DownloaderAboutView()
        case .categories, .indexers:
            EmptyView()
        }
    }
}

private struct DownloaderSetupSettingsView: View {
    let model: DirectDownloadsModel
    let resetSettings: () -> Void
    let resetApp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(L("Einrichtung erneut starten …")) { model.restartOnboarding() }
                .appTooltip(L("Öffnet den Einrichtungsassistenten erneut."))
            SettingsResetButtons(canReset: model.canApplySettings, onReset: resetSettings, onFullReset: resetApp)
            if model.isResetting {
                ProgressView()
            } else if !model.canApplySettings {
                Text(L("Halte den aktiven Download vor dem Wiederherstellen an."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let notice = model.notice, notice.isError { Text(notice.text).foregroundStyle(.secondary) }
        }
        .buttonStyle(.bordered)
    }
}

private struct DownloadSortingSettingsView: View {
    let model: DirectDownloadsModel
    @State var sorting: DownloadSorting
    @State private var showsPlaceholders = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 7) {
                Text(L("Sortiervorlagen")).font(.headline)
                Button(L("Platzhalter"), systemImage: "info.circle") { showsPlaceholders.toggle() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .appTooltip(L("Platzhalter"))
                    .popover(isPresented: $showsPlaceholders, arrowEdge: .bottom) {
                        SortingPlaceholderHelp()
                    }
            }
            sortingRule(L("Serien"), categoriesTitle: L("Kategorien für die Serienvorlage"),
                        rule: $sorting.series, example: DownloadSorting().series.template)
            Divider()
            sortingRule(L("Filme"), categoriesTitle: L("Kategorien für die Filmvorlage"),
                        rule: $sorting.movies, example: DownloadSorting().movies.template)
            if !sorting.isValid {
                Text(L("Wähle mindestens eine Kategorie für jede aktive Vorlage und beende den Dateinamen mit .%ext."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button(L("Speichern")) { _ = model.setSorting(sorting) }
                .appTooltip(L("Speichert die Sortiervorlagen."))
                .disabled(!sorting.isValid || sorting == model.settings.sorting)
        }
    }

    private func sortingRule(_ title: String, categoriesTitle: String,
                             rule: Binding<DownloadSorting.Rule>, example: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Toggle(L("Eigene Vorlage verwenden"), isOn: rule.enabled)
                .appTooltip(L("Wendet die Vorlage auf die ausgewählten Kategorien an."))
            TextField(L("Sortiervorlage"), text: rule.template, prompt: Text(example))
                .textFieldStyle(.roundedBorder)
            Text(categoriesTitle)
                .font(.subheadline.weight(.semibold))
                .padding(.top, 4)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 12, alignment: .leading)],
                      alignment: .leading, spacing: 6) {
                categoryToggle(L("Standardordner"), id: DownloadSorting.defaultCategory, rule: rule)
                ForEach(model.settings.categories) { category in
                    categoryToggle(category.title, id: category.id, rule: rule)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(categoriesTitle)
        }
    }

    private func categoryToggle(_ title: String, id: String, rule: Binding<DownloadSorting.Rule>) -> some View {
        Toggle(title, isOn: Binding(
            get: { rule.wrappedValue.categories.contains(id) },
            set: { enabled in
                if enabled { rule.wrappedValue.categories.insert(id) }
                else { rule.wrappedValue.categories.remove(id) }
            }
        ))
        .toggleStyle(.checkbox)
        .appTooltip(L("Wendet diese Vorlage auf die Kategorie an."))
    }
}

struct SortingPlaceholderHelp: View {
    private typealias Row = (String, String.LocalizationValue, String)

    private let shared: [Row] = [
        ("%title, %t, %sn, %sN", "Titel", "Example Show"),
        ("%.title, %.t, %s.n, %s.N", "Titel mit Punkten", "Example.Show"),
        ("%_title, %_t, %s_n, %s_N", "Titel mit Unterstrichen", "Example_Show"),
        ("%r", "Auflösung", "1080p"),
        ("%y, %year", "Jahr", "2021"),
        ("%decade, %0decade", "Jahrzehnt", "20 / 2020"),
        ("%fn", "Dateiname ohne Endung", "example-video"),
        ("%dn", "Auftragsname", "Example.Show.2021"),
        ("%ext", "Dateiendung", "mkv"),
        ("/", "Unterordner", "Example Show/Season 01"),
    ]
    private let series: [Row] = [
        ("%s, %0s", "Staffel", "1 / 01"),
        ("%e, %0e", "Folge", "5 / 05"),
        ("%en", "Episodentitel", "A New Day"),
        ("%e.n, %e_n", "Episodentitel mit Trennzeichen", "A.New.Day / A_New_Day"),
    ]

    var body: some View {
        let size = NSSize(width: 470, height: 400)
        PlaceholderScrollView(size: size) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("Für Filme und Serien")).font(.headline)
                entries(shared)
                Text(L("Zusätzlich für Serien")).font(.headline)
                entries(series)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .textSelection(.enabled)
        }
        .frame(width: size.width, height: size.height)
    }

    private func entries(_ rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(0..<rows.count, id: \.self) { index in
                let row = rows[index]
                HStack(alignment: .top, spacing: 10) {
                    Text(row.0).font(.system(size: 13, design: .monospaced))
                        .frame(width: 198, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L(row.1)).font(.system(size: 14))
                        Text(row.2).font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct PlaceholderScrollView<Content: View>: NSViewRepresentable {
    let size: NSSize
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: size))
        scroll.drawsBackground = false
        scroll.scrollerStyle = .legacy
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = false
        let document = FlippedDocumentView()
        let hostingView = NSHostingView(rootView: documentContent)
        hostingView.sizingOptions = .intrinsicContentSize
        document.addSubview(hostingView)
        layoutDocument(document, hostingView: hostingView)
        scroll.documentView = document
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let document = scroll.documentView,
              let hostingView = document.subviews.first as? NSHostingView<Document> else { return }
        hostingView.rootView = documentContent
        layoutDocument(document, hostingView: hostingView)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private var documentContent: Document {
        // Use the popover size even while SwiftUI is still sizing the scroll view.
        let width = NSScrollView.contentSize(
            forFrameSize: size, horizontalScrollerClass: nil, verticalScrollerClass: NSScroller.self,
            borderType: .noBorder, controlSize: .regular, scrollerStyle: .legacy
        ).width
        return Document(content: content(), width: width)
    }

    private func layoutDocument(_ document: NSView, hostingView: NSHostingView<Document>) {
        let documentSize = NSSize(width: hostingView.rootView.width, height: ceil(hostingView.intrinsicContentSize.height))
        document.setFrameSize(documentSize)
        hostingView.frame = NSRect(origin: .zero, size: documentSize)
    }

    private final class FlippedDocumentView: NSView {
        override var isFlipped: Bool { true }
    }

    private struct Document: View {
        let content: Content
        let width: CGFloat

        var body: some View {
            content.frame(width: width).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DownloadExtensionSettingsView: View {
    let model: DirectDownloadsModel
    @State private var mode: DownloadExtensionFilter.Mode
    @State private var blockedExtensions: String
    @State private var allowedExtensions: String
    @State private var unwanted: String

    init(model: DirectDownloadsModel, filter: DownloadExtensionFilter) {
        self.model = model
        _mode = State(initialValue: filter.mode)
        _blockedExtensions = State(initialValue: filter.blockedExtensions.joined(separator: ", "))
        _allowedExtensions = State(initialValue: filter.allowedExtensions.joined(separator: ", "))
        _unwanted = State(initialValue: (filter.unwanted ?? []).joined(separator: ", "))
    }

    var body: some View {
        let blocked = DownloadExtensionFilter.parse(blockedExtensions)
        let allowed = DownloadExtensionFilter.parse(allowedExtensions)
        let patterns = DownloadExtensionFilter.parseUnwanted(unwanted)
        let filter = DownloadExtensionFilter(mode: mode, blockedExtensions: blocked,
                                             allowedExtensions: allowed, unwanted: patterns)
        VStack(alignment: .leading, spacing: 12) {
            Picker(L("Filter"), selection: $mode) {
                Text(L("Aus")).tag(DownloadExtensionFilter.Mode.off)
                Text(L("Sperrliste")).tag(DownloadExtensionFilter.Mode.blockList)
                Text(L("Erlaubtliste")).tag(DownloadExtensionFilter.Mode.allowList)
            }
            .appTooltip(L("Wählt, wie Dateiendungen gefiltert werden."))
            if mode != .off {
                let blocksFiles = mode == .blockList
                let fieldLabel = L(blocksFiles ? "Gesperrte Endungen" : "Erlaubte Endungen")
                VStack(alignment: .leading, spacing: 4) {
                    Text(fieldLabel).font(.subheadline)
                    TextField(fieldLabel, text: blocksFiles ? $blockedExtensions : $allowedExtensions,
                              prompt: Text(blocksFiles ? "nfo, sfv, srr" : "mkv, srt"))
                        .textFieldStyle(.roundedBorder)
                }
                .id(mode)
                Text(L("Trenne die Endungen mit Kommas. Die Liste gilt für Dateien, die im Standardmodus abgelegt werden."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Unerwünschte Dateien")).font(.headline)
                Text(L("Diese Ausschlüsse gelten im Standardmodus unabhängig vom Filter oben. Trenne Endungen, Dateinamen und Muster mit Kommas."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField(L("Unerwünschte Dateien"), text: $unwanted, prompt: Text("thumbs.db, *.tmp, images/*"))
                    .textFieldStyle(.roundedBorder)
            }
            Button(L("Speichern")) {
                if model.setExtensionFilter(filter) {
                    blockedExtensions = blocked.joined(separator: ", ")
                    allowedExtensions = allowed.joined(separator: ", ")
                    unwanted = patterns.joined(separator: ", ")
                }
            }
            .disabled(!filter.isValid || filter == model.settings.extensionFilter)
            .appTooltip(L("Speichert die Regeln für Dateiendungen und Ausschlüsse."))
        }
    }
}

private struct ArchiveExtractionSettingsView: View {
    let model: DirectDownloadsModel
    @State private var showsDirectUnpackInfo = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            extractorButton(L("7-Zip"), mode: .sevenZip)
            HStack(spacing: 12) {
                extractorButton("UnRAR", mode: .unrar)
                directUnpackOptions
            }
            Toggle(L("PAR2-Dateien immer laden"), isOn: Binding(
                get: { model.settings.alwaysDownloadsPAR2 },
                set: { model.setAlwaysDownloadsPAR2($0) }
            ))
            .toggleStyle(.checkbox)
            .appTooltip(L("Lädt Wiederherstellungsdateien auch bei vollständigen Downloads."))
            Toggle(L("Nur überprüfte Aufträge nachbearbeiten"), isOn: Binding(
                get: { model.settings.onlyPostProcessesVerifiedJobs },
                set: { model.setOnlyPostProcessesVerifiedJobs($0) }
            ))
            .toggleStyle(.checkbox)
            .appTooltip(L("Prüft nach dem Download mit PAR2, sofern vorhanden. Entpackt erst nach erfolgreicher Prüfung oder Reparatur."))
            Toggle(L("Vor dem Download prüfen"), isOn: Binding(
                get: { model.settings.checksAvailabilityBeforeDownload },
                set: { model.setChecksAvailabilityBeforeDownload($0) }
            ))
            .toggleStyle(.checkbox)
            .appTooltip(L("Fragt vor dem Laden ab, welche Artikel auf den Servern verfügbar sind."))
        }
    }

    private func extractorButton(_ title: String, mode: ArchiveExtractionMode) -> some View {
        let selected = model.settings.archiveExtractionMode.extractor == mode
        return Button {
            if !selected { model.setArchiveExtractionMode(mode) }
        } label: {
            Label(title, systemImage: selected ? "largecircle.fill.circle" : "circle")
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .appTooltip(L("Verwendet dieses Werkzeug zum Entpacken."))
    }

    private var directUnpackOptions: some View {
        Group {
            Toggle(L("Direct Unpack"), isOn: Binding(
                get: { model.settings.archiveExtractionMode.usesDirectUnpack },
                set: { enabled in
                    if model.settings.archiveExtractionMode.usesUnRAR {
                        model.setArchiveExtractionMode(enabled ? .unrarDirect : .unrar)
                    }
                }
            ))
            .toggleStyle(.checkbox)
            .disabled(!model.settings.archiveExtractionMode.usesUnRAR)
            .appTooltip(L("Entpackt geeignete RAR-Archive während des Downloads. Ist die Prüfung vor der Nachbearbeitung aktiv, wartet UnRAR bei PAR2-Dateien auf die Prüfung."))

            Button(L("Über Direct Unpack"), systemImage: "info.circle") {
                showsDirectUnpackInfo.toggle()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .appTooltip(L("Über Direct Unpack"))
            .popover(isPresented: $showsDirectUnpackInfo) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Direct Unpack startet UnRAR bei geeigneten mehrteiligen RAR-Archiven schon während des Downloads. Prozessor, Arbeitsspeicher und Laufwerk können dabei gleichzeitig stärker belastet werden."))
                    Text(L("Ist „Nur überprüfte Aufträge nachbearbeiten“ aktiv und enthält die NZB PAR2-Dateien, prüft die App das Archiv nach dem Download und entpackt es anschließend."))
                }
                    .frame(width: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
            }
        }
    }
}
