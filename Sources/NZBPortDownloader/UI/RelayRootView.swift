import AppKit
import DownloaderCore
import SwiftUI
import UniformTypeIdentifiers

enum DownloaderPanel: String, Identifiable {
    case backup, notifications, mobileAccess, about
    var id: Self { self }

    var title: String {
        switch self {
        case .backup: L("Sicherung")
        case .notifications: L("Mitteilungen")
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
    var openHistory: () -> Void
    var openFileList: (DirectDownloadJob) -> Void
    var fitContent: (CGFloat) -> Void
    @State private var dropTargeted = false
    @State private var headerHeight: CGFloat?
    @State private var bodyHeight: CGFloat?
    @State private var footerHeight: CGFloat?

    private func reportHeight() {
        guard let headerHeight, let bodyHeight, let footerHeight else { return }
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
            Button(L("NZBlnk aus Zwischenablage"), systemImage: "doc.on.clipboard") { model.pasteLink() }
            Button(L("Kategorien …"), systemImage: "folder") { model.showsCategories = true }
            Button(L("Suchdienste"), systemImage: "magnifyingglass") { model.showsIndexers = true }
            Button(L("Downloadverlauf"), systemImage: "clock", action: openHistory)
            Divider()
            Menu(L("Einstellungen"), systemImage: "gearshape") {
                DownloaderSettingsMenu(model: model, watcher: watcher, appearance: appearance,
                                       language: language, loginItem: loginItem, open: { model.panel = $0 })
            }
            Button(L("Über NZBPort Downloader"), systemImage: "info.circle") { model.panel = .about }
        } label: {
            Image(systemName: "gearshape")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("App-Menü öffnen"))
        .accessibilityLabel(L("App-Menü öffnen"))
    }

    private var scrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RelayTheme.sectionSpacing) {
                if let notice = model.notice { NoticeView(notice: notice).id("directNotice") }
                if let duplicate = model.duplicateIntake {
                    GroupBox(L("Download bereits hinzugefügt")) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(duplicate.title)
                            HStack {
                                Button(L("Trotzdem hinzufügen")) { model.resolveDuplicate(duplicate, add: true) }
                                Button(L("Abbrechen"), role: .cancel) { model.resolveDuplicate(duplicate, add: false) }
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
                                Button(L("Entfernen"), systemImage: "minus.circle") {
                                    model.removePendingIntake(intake.id)
                                }.labelStyle(.iconOnly)
                            }
                        }
                    }
                }
                DirectDownloadsView(model: model, openFileList: openFileList)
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
            header
                .fixedSize(horizontal: false, vertical: true)
            scrollContent
            footer
                .fixedSize(horizontal: false, vertical: true)
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(appearance.theme.accent, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL, .url, .plainText], delegate: NZBImportDropDelegate(isTargeted: $dropTargeted) { model.add($0) })
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in dropTargeted = false }
        .sheet(isPresented: $model.showsOnboarding) {
            DownloaderOnboardingView(model: model, appearance: appearance)
        }
        .sheet(isPresented: $model.showsCategories) {
            DirectCategoriesView(model: model)
        }
        .sheet(isPresented: $model.showsIndexers) {
            DirectIndexerSettingsView(model: model, draft: model.settings.indexers)
        }
        .sheet(item: $model.panel) { panel in
            DownloaderPanelSheet(panel: panel, model: model, loginItem: loginItem,
                                 watcher: watcher, history: history, mobileAccess: mobileAccess, applyBackup: applyBackup)
        }
        .environment(\.locale, Localization.locale)
        .environment(\.colorTheme, appearance.theme)
        .tint(appearance.theme.accent)
        // AppKit sets the window minimum. Let the scroll viewport fit the content area it receives.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { RelayBackground(style: appearance.background) }
        .preferredColorScheme(appearance.mode.colorScheme)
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
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 115))], alignment: .leading) {
                    ForEach(categories) { category in
                        Button {
                            model.selectCategory(category, for: intake)
                        } label: {
                            if category.id == suggested { Label(category.title, systemImage: "checkmark") }
                            else { Text(category.title) }
                        }
                    }
                }
                HStack {
                    Button(L("NZB speichern …")) { model.saveNZB(for: intake) }
                    Button(L("Abbrechen"), role: .cancel) { model.cancelCategorySelection() }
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
    @Bindable var appearance: AppearanceSettings
    @Bindable var language: LanguageSettings
    let loginItem: LoginItemSettings
    let open: (DownloaderPanel) -> Void

    var body: some View {
        Toggle(L("Neue Downloads pausiert hinzufügen"), isOn: Binding(
            get: { model.settings.addsDownloadsPaused }, set: { model.setAddsDownloadsPaused($0) }
        ))
        Menu(L("Downloadordner"), systemImage: "folder.badge.plus") {
            if let folder = watcher.folder {
                Text(folder.lastPathComponent)
                Button(L("Überwachung beenden")) { watcher.stop() }
            }
            Button(L("Überwachten Ordner wählen …")) { watcher.chooseFolder() }
            Toggle(L("Übernommene NZB-Dateien in den Papierkorb legen"), isOn: Binding(
                get: { model.settings.trashesImportedNZBs },
                set: { model.setTrashesImportedNZBs($0) }
            ))
        }
        Picker(L("Archiv entpacken"), selection: Binding(
            get: { model.settings.archiveExtractionMode },
            set: { model.setArchiveExtractionMode($0) }
        )) {
            ForEach(ArchiveExtractionMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        Button(L("Mitteilungen …"), systemImage: "bell") { open(.notifications) }
        Button(L("Handy-Zugriff …"), systemImage: "iphone") { open(.mobileAccess) }
        Divider()
        Picker(L("Sprache"), selection: $language.selection) {
            ForEach(AppLanguage.allCases) { choice in Text(choice.title).tag(choice) }
        }
        Menu(L("Autostart"), systemImage: "power") {
            Toggle(L("Beim Anmelden starten"), isOn: Binding(
                get: { loginItem.requested }, set: { loginItem.setEnabled($0) }
            ))
            .disabled(loginItem.changing)
            if loginItem.needsApproval {
                Button(L("In macOS erlauben …")) { loginItem.openSystemSettings() }
            }
        }
        Menu(L("Erscheinungsbild"), systemImage: "circle.lefthalf.filled") {
            Picker(L("Farbschema"), selection: $appearance.mode) {
                ForEach(AppAppearance.allCases) { mode in Text(mode.title).tag(mode) }
            }
            Picker(L("Farbthema"), selection: $appearance.theme) {
                ForEach(ColorTheme.allCases) { theme in Text(theme.title).tag(theme) }
            }
            Picker(L("Fensterhintergrund"), selection: $appearance.background) {
                ForEach(BackgroundStyle.allCases) { style in Text(style.title).tag(style) }
            }
        }
        Divider()
        Button(L("Sicherung …"), systemImage: "externaldrive") { open(.backup) }
    }
}

private struct DownloaderPanelSheet: View {
    @Environment(\.dismiss) private var dismiss
    let panel: DownloaderPanel
    let model: DirectDownloadsModel
    let loginItem: LoginItemSettings
    let watcher: WatchedNZBFolderMonitor
    let history: DownloadHistoryController
    let mobileAccess: MobileDownloadsAccess
    let applyBackup: (DownloaderSettingsBackup) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if panel != .about { Text(panel.title).font(.headline) }
            switch panel {
            case .backup:
                DownloaderSettingsBackupView(settings: model.settings, launchAtLogin: loginItem.requested,
                                             watchedFolderPath: watcher.backupPath, mobileAccess: mobileAccess,
                                             onApply: applyBackup)
                if let notice = model.notice, notice.isError { Text(notice.text).foregroundStyle(.secondary) }
            case .notifications:
                DownloadNotificationSettingsView(controller: history)
            case .mobileAccess:
                MobileDownloadsSettingsView(access: mobileAccess, downloads: model)
            case .about:
                DownloaderAboutView()
            }
            HStack {
                Spacer()
                Button(L("Fertig")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520, alignment: .leading)
    }
}
