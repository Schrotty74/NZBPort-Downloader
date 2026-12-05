import DownloaderCore
import SwiftUI

struct DownloaderOnboardingView: View {
    private enum Step {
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
    @State private var step = Step.servers
    @State private var server = UsenetServerProfile()
    @State private var indexers: DirectIndexerSettings
    @State private var selectedIndexers: Set<IndexerPreferences.Indexer>
    @State private var setupError: Notice?

    init(model: DirectDownloadsModel, appearance: AppearanceSettings) {
        self.model = model
        self.appearance = appearance
        let saved = model.settings.indexers
        _indexers = State(initialValue: saved)
        _selectedIndexers = State(initialValue: Set(saved.preferences.order.filter {
            !saved.preferences.disabled.contains($0) && saved.hasCredentials(for: $0)
        }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Willkommen bei NZBPort Downloader")).font(.title2.bold())
            Text(step.title).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch step {
                    case .servers: serverStep
                    case .indexers: indexerStep
                    case .appearance: appearanceStep
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(step)
            if let setupError { NoticeView(notice: setupError) }
            Divider()
            HStack {
                Button(L("Einrichtung überspringen")) { model.finishOnboarding() }
                Spacer()
                if step != .servers {
                    Button(L("Zurück")) {
                        setupError = nil
                        step = step == .appearance ? .indexers : .servers
                    }
                }
                Button(step == .appearance ? L("Einrichtung abschließen") : L("Weiter"), action: advance)
                    .keyboardShortcut(.defaultAction)
                    .disabled(step == .indexers && !selectedIndexers.allSatisfy(indexers.hasCredentials(for:)))
            }
        }
        .padding(22)
        .frame(width: 520, height: 440)
        .interactiveDismissDisabled()
        .tint(appearance.theme.accent)
        .preferredColorScheme(appearance.mode.colorScheme)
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
            .disabled(!hasServerHost)
        }
    }

    private var indexerStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Wähle die Suchdienste aus, die du verwenden möchtest. Du kannst mehrere auswählen."))
                .foregroundStyle(.secondary)
            ForEach(indexers.preferences.order) { indexer in
                Toggle(indexer.rawValue, isOn: Binding(
                    get: { selectedIndexers.contains(indexer) },
                    set: { enabled in
                        if enabled { selectedIndexers.insert(indexer) }
                        else { selectedIndexers.remove(indexer) }
                    }
                ))
                if selectedIndexers.contains(indexer) {
                    IndexerCredentialsFields(indexer: indexer, draft: $indexers)
                        .padding(.leading, 22)
                }
            }
        }
    }

    private var appearanceStep: some View {
        Form {
            Picker(L("Farbschema"), selection: $appearance.mode) {
                ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
            }
            Picker(L("Farbthema"), selection: $appearance.theme) {
                ForEach(ColorTheme.allCases) { Text($0.title).tag($0) }
            }
            Picker(L("Fensterhintergrund"), selection: $appearance.background) {
                ForEach(BackgroundStyle.allCases) { Text($0.title).tag($0) }
            }
        }
        .formStyle(.columns)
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
            updated.configureForOnboarding(selectedIndexers, keepingSavedCredentials: model.settings.indexers)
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
