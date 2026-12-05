import RelayCore
import SwiftUI

struct DirectIndexerSettingsView: View {
    let model: DirectDownloadsModel
    @State var draft: DirectIndexerSettings
    @Environment(\.dismiss) private var dismiss
    @State private var selectedIndexer: IndexerPreferences.Indexer?
    @State private var expandedIndexer: IndexerPreferences.Indexer?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Suchdienste")).font(.headline)
            ScrollView { services }
            HStack {
                Spacer()
                Button(L("Abbrechen")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("Speichern")) {
                    if model.saveIndexers(draft) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft == model.settings.indexers)
            }
        }
        .padding(20)
        .frame(width: 520, height: 490)
    }

    private var services: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("NZBPort sucht von oben nach unten. Deaktivierte Suchdienste und Dienste ohne erforderliche Zugangsdaten werden übersprungen."))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.bottom, 4)

                ForEach(draft.preferences.order) { indexer in
                    if indexer != draft.preferences.order.first { Divider() }
                    HStack(spacing: 6) {
                        Toggle(indexer.rawValue, isOn: Binding(
                            get: { !draft.preferences.disabled.contains(indexer) },
                            set: { draft.preferences.setEnabled($0, for: indexer) }
                        ))
                        Spacer(minLength: 8)
                        if indexer == .easynews || apiKey(for: indexer) != nil {
                            Button {
                                expandedIndexer = expandedIndexer == indexer ? nil : indexer
                            } label: {
                                Label(L("Zugangsdaten für \(indexer.rawValue)"),
                                      systemImage: expandedIndexer == indexer ? "key.fill" : "key")
                            }
                            .labelStyle(.iconOnly)
                            .help(L("Zugangsdaten für \(indexer.rawValue)"))
                            .accessibilityValue(expandedIndexer == indexer ? L("Geöffnet") : L("Geschlossen"))
                        }
                        Button(L("Testen")) { selectedIndexer = indexer }
                            .disabled(!canTest(indexer))
                            .accessibilityLabel(L("\(indexer.rawValue) testen"))
                        Button(L("\(indexer.rawValue) nach oben"), systemImage: "arrow.up") {
                            draft.preferences.move(indexer, by: -1)
                        }
                        .labelStyle(.iconOnly)
                        .disabled(indexer == draft.preferences.order.first)
                        Button(L("\(indexer.rawValue) nach unten"), systemImage: "arrow.down") {
                            draft.preferences.move(indexer, by: 1)
                        }
                        .labelStyle(.iconOnly)
                        .disabled(indexer == draft.preferences.order.last)
                    }
                    .controlSize(.small)

                    if expandedIndexer == indexer {
                        VStack(alignment: .leading, spacing: 6) {
                            if indexer == .easynews {
                                TextField(L("Easynews-Benutzername"), text: $draft.easynewsUsername)
                                    .textFieldStyle(.roundedBorder)
                                    .autocorrectionDisabled()
                                SecureField(L("Easynews-Passwort"), text: $draft.easynewsPassword)
                                    .textFieldStyle(.roundedBorder)
                            } else if let key = apiKey(for: indexer) {
                                SecureField(L("API-Key"), text: key)
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityLabel("\(indexer.rawValue) API-Key")
                            }
                            Text(L("Die Zugangsdaten werden lokal und unverschlüsselt gespeichert."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.bottom, 4)
                    }
                }
                Label(L("Zugangsdaten bearbeitest du über das Schlüsselsymbol."), systemImage: "key")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
        .sheet(item: $selectedIndexer) { indexer in
            IndexerTestView(indexer: indexer, apiKey: apiKey(for: indexer)?.wrappedValue ?? "",
                            username: draft.easynewsUsername, password: draft.easynewsPassword)
        }
    }

    private func canTest(_ indexer: IndexerPreferences.Indexer) -> Bool {
        if indexer == .easynews {
            return !draft.easynewsUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !draft.easynewsPassword.isEmpty
        }
        guard let key = apiKey(for: indexer) else { return true }
        return !key.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func apiKey(for indexer: IndexerPreferences.Indexer) -> Binding<String>? {
        guard NewznabClient.Service.allCases.contains(where: { $0.indexer == indexer }) else { return nil }
        return Binding(
            get: { draft.apiKeys[indexer.rawValue, default: ""] },
            set: { draft.apiKeys[indexer.rawValue] = $0 }
        )
    }
}
