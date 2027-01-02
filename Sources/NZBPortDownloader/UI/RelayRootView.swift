import AppKit
import DownloaderCore
import SwiftUI
import UniformTypeIdentifiers

enum DownloaderPanel: String, CaseIterable {
    case categories, indexers, archiveExtraction, fileExtensions, sorting, setup, backup, mobileAccess, rss, transparency, about

    var compactContentSize: NSSize? {
        switch self {
        case .archiveExtraction: NSSize(width: 380, height: 176)
        case .backup: NSSize(width: 400, height: 252)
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
        case .rss: L("RSS-Abos")
        case .transparency: L("Transparenz")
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
    let feeds: RSSFeedMonitor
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
        .background(appearance.theme.barColor)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _, height in
            headerHeight = height
            reportHeight()
        }
    }

    private var optionsMenu: some View {
        WindowOptionsButton(tint: appearance.theme.accent) {
            let menu = NSHostingMenu(rootView: DownloaderSettingsMenu(
                model: model, watcher: watcher, history: history,
                appearance: appearance, language: language, loginItem: loginItem, open: openPanel
            ))
            DownloaderSettingsMenu.applySymbols(to: menu)
            return menu
        } select: { option in
            switch option {
            case .clipboard: model.pasteLink()
            case .categories: openPanel(.categories)
            case .indexers: openPanel(.indexers)
            case .rss: openPanel(.rss)
            case .history: openHistory()
            case .about: openPanel(.about)
            case .settings: break
            }
        }
        .frame(width: 24, height: 24)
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
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            ProgressView(L("NZB wird gesucht …"))
                            Text(intake.title).lineLimit(1)
                            if model.canCancelDirectSearch {
                                Button(L("Abbrechen"), action: model.cancelDirectSearch)
                                    .appTooltip(L("Bricht die laufende Direktsuche ab."))
                            }
                        }
                        ForEach(model.directSearchProgresses.values.sorted { $0.serverIndex < $1.serverIndex },
                                id: \.serverIndex) { progress in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(directSearchStatusText(progress))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .lineLimit(1)
                                if progress.stage == "scanning" && progress.total > 0 {
                                    ProgressView(value: Double(min(progress.scanned, progress.total)),
                                                 total: Double(progress.total))
                                        .controlSize(.small)
                                }
                            }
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
        .background(appearance.theme.barColor)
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
                .background(appearance.theme.barColor)
                Divider()
                DownloaderSettingsPageContent(
                    panel: panel, model: model, appearance: appearance, loginItem: loginItem, watcher: watcher,
                    mobileAccess: mobileAccess, feeds: feeds, applyBackup: applyBackup, resetSettings: resetSettings,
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
        .groupBoxStyle(RelayGroupBoxStyle(theme: appearance.theme))
        // AppKit sets the window minimum. Let the scroll viewport fit the content area it receives.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RelayBackground(style: appearance.background, colorTheme: appearance.theme, transparency: appearance.transparency)
        }
        .relayGlassControls()
        .id(language.effectiveLanguage)
        .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
            language.refreshSystemLanguage()
        }
    }

    private func directSearchStatusText(_ progress: NNTPDirectSearch.Progress) -> String {
        var prefixes: [String] = []
        if progress.serverCount > 1 {
            prefixes.append(String(format: L("Server %d/%d"), progress.serverIndex, progress.serverCount))
        }
        if progress.deepPass {
            prefixes.append(L("Tiefensuche"))
        }
        let detail: String
        if progress.stage == "scanning" && progress.total > 0 {
            let clamped = min(progress.scanned, progress.total)
            let percent = Int((Double(clamped) / Double(progress.total) * 100).rounded(.down))
            detail = String(format: L("%@ · %@ / %@ Artikel (%d %%)"),
                            progress.group, clamped.formatted(), progress.total.formatted(), percent)
        } else {
            detail = String(format: L("Grenzen werden bestimmt: %@"), progress.group)
        }
        return prefixes.isEmpty ? detail : (prefixes + [detail]).joined(separator: " · ")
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

