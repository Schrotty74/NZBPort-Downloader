import AppKit
import DownloaderCore
import SwiftUI
import UniformTypeIdentifiers

extension View {
    func reportSettingsScrollOverflow(_ report: @escaping (CGFloat) -> Void) -> some View {
        onScrollGeometryChange(for: CGFloat.self) { geometry in
            max(0, ceil(geometry.contentSize.height - geometry.containerSize.height))
        } action: { _, overflow in
            if overflow > 1 { report(overflow) }
        }
    }
}

struct DownloaderSettingsPageContent: View {
    let panel: DownloaderPanel
    let model: DirectDownloadsModel
    let appearance: AppearanceSettings
    let loginItem: LoginItemSettings
    let watcher: WatchedNZBFolderMonitor
    let mobileAccess: MobileDownloadsAccess
    let feeds: RSSFeedMonitor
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
            case .archiveExtraction, .fileExtensions, .sorting, .setup, .backup, .mobileAccess, .rss, .transparency, .about:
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
        case .rss:
            RSSFeedsSettingsView(model: model, monitor: feeds)
        case .transparency:
            TransparencySettingsView(appearance: appearance)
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
                set: { model.setSetting(\.alwaysDownloadsPAR2, to: $0) }
            ))
            .toggleStyle(.checkbox)
            .appTooltip(L("Lädt Wiederherstellungsdateien auch bei vollständigen Downloads."))
            Toggle(L("Nur überprüfte Aufträge nachbearbeiten"), isOn: Binding(
                get: { model.settings.onlyPostProcessesVerifiedJobs },
                set: { model.setSetting(\.onlyPostProcessesVerifiedJobs, to: $0) }
            ))
            .toggleStyle(.checkbox)
            .appTooltip(L("Prüft nach dem Download mit PAR2, sofern vorhanden. Entpackt erst nach erfolgreicher Prüfung oder Reparatur."))
            Toggle(L("PAR2 schon während des Downloads prüfen"), isOn: Binding(
                get: { model.settings.verifiesPAR2DuringDownload },
                set: { model.setSetting(\.verifiesPAR2DuringDownload, to: $0) }
            ))
            .toggleStyle(.checkbox)
            .appTooltip(L("Prüft empfangene Teile frühzeitig mit PAR2. Falls das nicht möglich ist, erfolgt die Prüfung nach dem Download."))
            Toggle(L("Vor dem Download prüfen"), isOn: Binding(
                get: { model.settings.checksAvailabilityBeforeDownload },
                set: { model.setSetting(\.checksAvailabilityBeforeDownload, to: $0) }
            ))
            .toggleStyle(.checkbox)
            .appTooltip(L("Fragt vor dem Laden ab, welche Artikel auf den Servern verfügbar sind."))
            Divider()
            ArchivePasswordListView(model: model)
        }
    }

    private func extractorButton(_ title: String, mode: ArchiveExtractionMode) -> some View {
        let selected = model.settings.archiveExtractionMode.extractor == mode
        return Button {
            if !selected { model.setSetting(\.archiveExtractionMode, to: mode) }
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
                        model.setSetting(\.archiveExtractionMode, to: enabled ? .unrarDirect : .unrar)
                    }
                }
            ))
            .toggleStyle(.checkbox)
            .disabled(!model.settings.archiveExtractionMode.usesUnRAR)
            .appTooltip(L("Entpackt geeignete RAR-Archive während des Downloads."))

            Stepper(value: Binding(
                get: { model.settings.directUnpackLimit },
                set: { model.setSetting(\.directUnpackLimit, to: $0) }
            ), in: 1...Int.max) {
                Text(model.settings.directUnpackLimit.formatted())
                    .monospacedDigit()
            }
            .fixedSize()
            .accessibilityLabel(L("Parallele Vorgänge"))
            .disabled(!model.settings.archiveExtractionMode.usesDirectUnpack)
            .appTooltip(L("Parallele Vorgänge"))

            Button(L("Über Direct Unpack"), systemImage: "info.circle") {
                showsDirectUnpackInfo.toggle()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .appTooltip(L("Über Direct Unpack"))
            .popover(isPresented: $showsDirectUnpackInfo) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Direct Unpack startet UnRAR bei geeigneten mehrteiligen RAR-Archiven schon während des Downloads. Prozessor, Arbeitsspeicher und Laufwerk können dabei gleichzeitig stärker belastet werden."))
                    Text(L("Mit „PAR2 schon während des Downloads prüfen“ gibt die App jeden RAR-Teil nach erfolgreicher PAR2-Prüfung an UnRAR weiter."))
                    Text(L("Ist nur „Nur überprüfte Aufträge nachbearbeiten“ aktiv oder scheitert die frühe PAR2-Prüfung, wartet UnRAR bei NZBs mit PAR2 auf die vollständige Prüfung oder Reparatur."))
                }
                    .frame(width: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
            }
        }
    }
}

private struct ArchivePasswordListView: View {
    let model: DirectDownloadsModel
    @State private var text = ""

    private var entered: [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Archivpasswörter")).font(.headline)
            Text(L("Ein Passwort pro Zeile. Die App probiert sie der Reihe nach, wenn ein Archiv geschützt ist und kein passendes Passwort mitgeliefert wurde. Sie werden unverschlüsselt gespeichert."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text)
                .font(.body.monospaced())
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .padding(4)
                .frame(height: 90)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.separator) }
                .accessibilityLabel(L("Archivpasswörter"))
            Button(L("Speichern")) { model.setSetting(\.archivePasswords, to: entered) }
                .disabled(entered == model.settings.archivePasswords)
                .appTooltip(L("Speichern"))
        }
        .onAppear { text = model.settings.archivePasswords.joined(separator: "\n") }
    }
}
