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
    @State private var dragged: IndexerPreferences.Indexer?
    @State private var dragOffset: CGFloat = 0
    /// Distance already covered by swaps during the current drag.
    @State private var swapped: CGFloat = 0
    @State private var rowHeights: [IndexerPreferences.Indexer: CGFloat] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                        Image(systemName: "line.3.horizontal")
                            .fontWeight(.semibold)
                            .frame(width: 28, height: 28)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .contentShape(.circle)
                            .pointerStyle(.grabIdle)
                            .gesture(reorder(indexer))
                            .appTooltip(L("Zum Sortieren ziehen"))
                            .accessibilityHidden(true)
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
                    // The dragged row lifts and follows the pointer; the others slide aside.
                    .background(colorTheme.accent.opacity(dragged == indexer ? 0.18 : 0),
                                in: .rect(cornerRadius: 10))
                    .shadow(color: .black.opacity(dragged == indexer ? 0.35 : 0), radius: 8, y: 3)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeights[indexer] = $0 }
                    .offset(y: dragged == indexer ? dragOffset : 0)
                    .zIndex(dragged == indexer ? 1 : 0)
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
        }
    }

    private func reorder(_ indexer: IndexerPreferences.Indexer) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                dragged = indexer
                var offset = value.translation.height - swapped
                // One direction per event, so the loop always ends.
                let step = offset > 0 ? 1 : -1
                while let index = draft.preferences.order.firstIndex(of: indexer),
                      draft.preferences.order.indices.contains(index + step),
                      let height = rowHeights[draft.preferences.order[index + step]],
                      offset * CGFloat(step) > (height + Self.rowSpacing) / 2 {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                        draft.preferences.move(indexer, by: step)
                    }
                    swapped += CGFloat(step) * (height + Self.rowSpacing)
                    offset = value.translation.height - swapped
                }
                dragOffset = offset
            }
            .onEnded { _ in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                    dragged = nil
                    dragOffset = 0
                }
                swapped = 0
            }
    }

    @ViewBuilder
    private func moveButtons(_ indexer: IndexerPreferences.Indexer, name: String) -> some View {
        Button(L("\(name) nach oben"), systemImage: "arrow.up") { draft.preferences.move(indexer, by: -1) }
            .disabled(indexer == draft.preferences.order.first)
        Button(L("\(name) nach unten"), systemImage: "arrow.down") { draft.preferences.move(indexer, by: 1) }
            .disabled(indexer == draft.preferences.order.last)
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
