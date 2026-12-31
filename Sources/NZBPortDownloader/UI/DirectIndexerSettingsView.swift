import DownloaderCore
import SwiftUI

struct DirectIndexerSettingsView: View {
    let model: DirectDownloadsModel
    @State var draft: DirectIndexerSettings
    let close: () -> Void
    let reportOverflow: (CGFloat) -> Void
    @State private var selectedIndexer: IndexerPreferences.Indexer?
    @State private var expandedIndexer: IndexerPreferences.Indexer?
    @State private var showParallelInfo = false
    @State private var reorder = RowReorder<IndexerPreferences.Indexer>()
    @Environment(\.colorTheme) private var colorTheme
    private static let rowSpacing: CGFloat = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView { services }
                .reportSettingsScrollOverflow(reportOverflow)
            HStack {
                Spacer()
                Button(L("Abbrechen"), action: close)
                    .appTooltip(L("Abbrechen"))
                    .keyboardShortcut(.cancelAction)
                Button(L("Speichern")) {
                    if model.saveIndexers(draft) { close() }
                }
                .appTooltip(L("Speichern"))
                .keyboardShortcut(.defaultAction)
                .disabled(draft == model.settings.indexers)
            }
        }
        .padding(20)
    }

    private var services: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("NZBPort Downloader sucht von oben nach unten. Deaktivierte Suchdienste und Dienste ohne erforderliche Zugangsdaten werden übersprungen."))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.bottom, 4)

                ForEach(draft.preferences.order) { indexer in
                    let name = indexer == .directSearch ? L("Direktsuche am Usenet-Server") : indexer.rawValue
                    VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    Divider().opacity(indexer == draft.preferences.order.first ? 0 : 1)
                    HStack(spacing: 6) {
                        ReorderHandle(id: indexer, state: $reorder, spacing: Self.rowSpacing,
                                      order: { draft.preferences.order }) { draft.preferences.move(indexer, by: $0) }
                        Toggle(name, isOn: Binding(
                            get: { !draft.preferences.disabled.contains(indexer) },
                            set: { draft.preferences.setEnabled($0, for: indexer) }
                        ))
                        .appTooltip(L("\(name)"))
                        if indexer != .directSearch {
                            Text(indexer == .easynews ? L("Usenet-Suchdienst") : L("Indexer"))
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Toggle(L("Alle Server gleichzeitig"), isOn: $draft.parallelDirectSearch)
                                .padding(.leading, 12)
                                .disabled(draft.preferences.disabled.contains(.directSearch))
                                .appTooltip(L("Durchsucht alle aktiven Usenet-Server gleichzeitig und übernimmt den ersten vollständigen Treffer."))
                            Button {
                                showParallelInfo.toggle()
                            } label: {
                                Image(systemName: "info.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L("Info zur parallelen Direktsuche"))
                            .appTooltip(L("Durchsucht alle aktiven Usenet-Server gleichzeitig und übernimmt den ersten vollständigen Treffer."))
                            .popover(isPresented: $showParallelInfo, arrowEdge: .bottom) {
                                Text(L("Durchsucht alle aktiven Usenet-Server gleichzeitig und übernimmt den ersten vollständigen Treffer. Ist diese Option aus, werden die Server der Reihe nach geprüft."))
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(width: 280)
                                    .padding(12)
                            }
                        }
                        Spacer(minLength: 8)
                        if indexer != .directSearch && !draft.hasCredentials(for: indexer) {
                            Label(L("Zugangsdaten fehlen"), systemImage: "exclamationmark.circle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        // Both keep their space in every row, so the columns line up.
                        Button(L("Testen")) { selectedIndexer = indexer }
                            .appTooltip(L("\(name) testen"))
                            .disabled(!draft.hasCredentials(for: indexer))
                            .accessibilityLabel(L("\(name) testen"))
                            .opacity(indexer == .directSearch ? 0 : 1)
                            .disabled(indexer == .directSearch)
                            .accessibilityHidden(indexer == .directSearch)
                        let hasKey = indexer == .easynews || DirectIndexerSettings.needsAPIKey(indexer)
                        Button {
                            expandedIndexer = expandedIndexer == indexer ? nil : indexer
                        } label: {
                            Label(L("Zugangsdaten für \(indexer.rawValue)"),
                                  systemImage: expandedIndexer == indexer ? "key.fill" : "key")
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .tint(.red)
                        .appTooltip(L("Zugangsdaten für \(indexer.rawValue)"))
                        .accessibilityValue(expandedIndexer == indexer ? L("Geöffnet") : L("Geschlossen"))
                        .opacity(hasKey ? 1 : 0)
                        .disabled(!hasKey)
                        .accessibilityHidden(!hasKey)
                    }
                    .controlSize(.small)
                    .contextMenu { moveButtons(indexer, name: name) }
                    .accessibilityElement(children: .contain)
                    .accessibilityActions { moveButtons(indexer, name: name) }

                    if indexer == .directSearch {
                        Text(L("Die Direktsuche braucht eine Gruppe und einen Header. Ein Upload-Datum ist optional."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if expandedIndexer == indexer {
                        IndexerCredentialsFields(indexer: indexer, draft: $draft)
                            .padding(.bottom, 4)
                    }
                    }
                    .reorderableRow(indexer, $reorder)
                }
                Label(L("Zugangsdaten bearbeitest du über das Schlüsselsymbol."), systemImage: "key")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
        .sheet(item: $selectedIndexer) { indexer in
            IndexerTestView(indexer: indexer, apiKey: draft.apiKeys[indexer.rawValue, default: ""],
                            username: draft.easynewsUsername, password: draft.easynewsPassword)
                .relayDialogBackground(colorTheme)
        }
    }

    private func moveButtons(_ indexer: IndexerPreferences.Indexer, name: String) -> some View {
        MoveButtons(id: indexer, name: name, order: draft.preferences.order) { draft.preferences.move(indexer, by: $0) }
    }
}

struct IndexerCredentialsFields: View {
    let indexer: IndexerPreferences.Indexer
    @Binding var draft: DirectIndexerSettings

    var body: some View {
        if indexer == .easynews || DirectIndexerSettings.needsAPIKey(indexer) {
            VStack(alignment: .leading, spacing: 6) {
                if indexer == .easynews {
                    TextField(L("Easynews-Benutzername"), text: $draft.easynewsUsername)
                        .autocorrectionDisabled()
                    SecureField(L("Easynews-Passwort"), text: $draft.easynewsPassword)
                } else {
                    SecureField(L("API-Key"), text: Binding(
                        get: { draft.apiKeys[indexer.rawValue, default: ""] },
                        set: { draft.apiKeys[indexer.rawValue] = $0 }
                    ))
                        .accessibilityLabel("\(indexer.rawValue) API-Key")
                }
                Text(L("Die Zugangsdaten werden lokal und unverschlüsselt gespeichert."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .textFieldStyle(.roundedBorder)
        }
    }
}
