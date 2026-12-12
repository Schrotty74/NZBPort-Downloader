import AppKit
import DownloaderCore
import SwiftUI

struct DownloaderOnboardingView: View {
    enum Step {
        case servers, indexers, appearance

        var title: String {
            switch self {
            case .servers: L("Usenet-Server")
            case .indexers: L("Suchdienste")
            case .appearance: L("Erscheinungsbild")
            }
        }
    }

    let model: DirectDownloadsModel
    @Bindable var appearance: AppearanceSettings
    @State private var step: Step
    @State private var server = UsenetServerProfile()
    @State private var indexers: DirectIndexerSettings
    @State private var selectedIndexers: Set<IndexerPreferences.Indexer>
    private let initiallySelectedIndexers: Set<IndexerPreferences.Indexer>
    private let isRepeatSetup: Bool
    @State private var setupError: Notice?
    @State private var formHeight: CGFloat = 290

    init(model: DirectDownloadsModel, appearance: AppearanceSettings, initialStep: Step = .servers) {
        _step = State(initialValue: initialStep)
        self.model = model
        self.appearance = appearance
        let saved = model.settings.indexers
        let selected = Set(saved.preferences.order.filter {
            $0 != .directSearch && !saved.preferences.disabled.contains($0) && saved.hasCredentials(for: $0)
        })
        _indexers = State(initialValue: saved)
        _selectedIndexers = State(initialValue: selected)
        initiallySelectedIndexers = selected
        isRepeatSetup = model.hasCompletedOnboarding
    }

    var body: some View {
        let inset: CGFloat = 22
        let screenHeight = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame.height ?? 650
        let maximumFormHeight = max(140, min(400, screenHeight - 210))
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Willkommen bei NZBPort Downloader")).font(.title2.bold())
            Text(step.title).font(.headline)
            if step == .appearance {
                appearanceStep
            } else {
                ScrollView {
                    Group {
                        if step == .servers { serverStep } else { indexerStep }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
                        formHeight = height
                    }
                }
                .frame(height: min(formHeight, maximumFormHeight))
                .scrollIndicators(formHeight > maximumFormHeight ? .automatic : .hidden, axes: .vertical)
                .contentMargins(.horizontal, inset, for: .scrollContent)
                .padding(.horizontal, -inset)
                .id(step)
            }
            if let setupError { NoticeView(notice: setupError) }
            Divider()
            HStack {
                Button(L("Einrichtung überspringen")) { model.finishOnboarding() }
                    .appTooltip(L("Einrichtung überspringen"))
                Spacer()
                if step != .servers {
                    Button(L("Zurück")) {
                        setupError = nil
                        step = step == .appearance ? .indexers : .servers
                    }
                    .appTooltip(L("Zurück"))
                }
                Button(step == .appearance ? L("Einrichtung abschließen") : L("Weiter"), action: advance)
                    .appTooltip(step == .appearance ? L("Einrichtung abschließen") : L("Weiter"))
                    .keyboardShortcut(.defaultAction)
                    .disabled(step == .indexers && !selectedIndexers.allSatisfy(indexers.hasCredentials(for:)))
            }
        }
        .padding(inset)
        .frame(maxWidth: 520, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var serverStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Füge deine Usenet-Server hinzu. Du kannst einen oder mehrere einrichten."))
                .foregroundStyle(.secondary)
            ForEach(model.settings.servers) { saved in
                Label(saved.title, systemImage: "checkmark.circle")
            }
            UsenetServerFields(server: $server)
            Button(L("Server hinzufügen"), systemImage: "plus") {
                _ = saveServer()
            }
            .appTooltip(L("Server hinzufügen"))
            .disabled(!hasServerHost)
        }
    }

    private var indexerStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Wähle die Suchdienste aus, die du verwenden möchtest. Du kannst mehrere auswählen."))
                .foregroundStyle(.secondary)
            ForEach(indexers.preferences.order.filter { $0 != .directSearch }) { indexer in
                Toggle(indexer.rawValue, isOn: Binding(
                    get: { selectedIndexers.contains(indexer) },
                    set: { enabled in
                        if enabled { selectedIndexers.insert(indexer) }
                        else { selectedIndexers.remove(indexer) }
                    }
                ))
                .appTooltip(L("\(indexer.rawValue)"))
                if selectedIndexers.contains(indexer) {
                    IndexerCredentialsFields(indexer: indexer, draft: $indexers)
                        .padding(.leading, 22)
                }
            }
        }
    }

    private var appearanceStep: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                Text(L("Farbschema")).gridColumnAlignment(.trailing)
                Picker(L("Farbschema"), selection: $appearance.mode) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                }
                .appTooltip(L("Farbschema"))
            }
            GridRow {
                Text(L("Farbthema"))
                Picker(L("Farbthema"), selection: $appearance.theme) {
                    ForEach(ColorTheme.allCases) { Text($0.title).tag($0) }
                }
                .appTooltip(L("Farbthema"))
            }
            GridRow {
                Text(L("Fensterhintergrund"))
                Picker(L("Fensterhintergrund"), selection: $appearance.background) {
                    ForEach(BackgroundStyle.allCases) { Text($0.title).tag($0) }
                }
                .appTooltip(L("Fensterhintergrund"))
            }
        }
        .labelsHidden()
    }

    private var hasServerHost: Bool {
        !server.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func saveServer() -> Bool {
        guard model.saveServer(server) else {
            setupError = model.notice
            return false
        }
        setupError = nil
        server = UsenetServerProfile()
        return true
    }

    private func advance() {
        switch step {
        case .servers:
            guard !hasServerHost || saveServer() else { return }
            setupError = nil
            step = .indexers
        case .indexers:
            var updated = indexers
            if !isRepeatSetup || selectedIndexers != initiallySelectedIndexers {
                updated.configureForOnboarding(selectedIndexers, keepingSavedCredentials: model.settings.indexers)
            }
            guard updated == model.settings.indexers || model.saveIndexers(updated) else {
                setupError = model.notice
                return
            }
            setupError = nil
            step = .appearance
        case .appearance:
            model.finishOnboarding()
        }
    }
}
