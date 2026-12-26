import DownloaderCore
import SwiftUI

struct RSSFeedsSettingsView: View {
    let model: DirectDownloadsModel
    let monitor: RSSFeedMonitor
    @State private var draft: RSSFeed?
    @State private var expanded: UUID?
    @State private var chosenProvider: String?
    @State private var showsRules = false
    @AppStorage("rssMatchDays") private var days = 1

    private var providers: [String] {
        Set(model.settings.rssFeeds.map(\.provider)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    private var provider: String? { providers.first { $0 == chosenProvider } ?? providers.first }
    private var feeds: [RSSFeed] {
        model.settings.rssFeeds.filter { $0.provider == provider }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Warenkorb-Feeds starten Downloads automatisch. Treffer anderer Feeds siehst du unter „Treffer anzeigen“; auf Wunsch legt ein Abo sie pausiert in die Downloadliste. Geprüft wird alle 10 Minuten; beim ersten Abruf werden vorhandene Einträge übersprungen."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !providers.isEmpty {
                Picker(L("Anbieter"), selection: Binding(get: { provider }, set: { chosenProvider = $0; draft = nil })) {
                    ForEach(providers, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .fixedSize()
                .overlay(alignment: .trailing) {
                    if let provider, let rules = rules(for: provider) {
                        Button(L("Sperrregeln"), systemImage: "exclamationmark.triangle.fill") { showsRules.toggle() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .foregroundStyle(.orange)
                            .appTooltip(rules)
                            .popover(isPresented: $showsRules, arrowEdge: .bottom) {
                                Text(rules).frame(width: 260, alignment: .leading).padding()
                            }
                            .offset(x: 28)
                    }
                }
            }
            ForEach(feeds) { feed in
                row(feed)
                if expanded == feed.id { matchList(feed) }
                Divider()
            }
            if let draft {
                RSSFeedEditor(model: model, draft: draft) { saved in
                    if let saved { chosenProvider = saved.provider }
                    self.draft = nil
                }
                    .id(draft.id)
            } else {
                Button(L("Abo hinzufügen"), systemImage: "plus") { draft = RSSFeed() }
            }
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder private func matchList(_ feed: RSSFeed) -> some View {
        if let matches = monitor.matches(for: feed) {
            let items = matches.filter { $0.isRecent(days: days) }
            Picker(L("Zeitraum"), selection: $days) {
                Text(L("Heute")).tag(1)
                Text(L("3 Tage")).tag(3)
                Text(L("7 Tage")).tag(7)
                Text(L("Alle")).tag(0)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            if items.isEmpty {
                hint(L("Keine passenden Einträge in diesem Zeitraum."))
            } else {
                // Computed once per update, not per row while scrolling.
                let exists = model.releaseMatcher()
                let existing = Set(items.filter { exists($0.title) }.map(\.key))
                // A List recycles its rows; its fixed height keeps a long feed from growing the window.
                List(items, id: \.key) { item in
                    matchRow(item, of: feed, exists: existing.contains(item.key))
                }
                .scrollContentBackground(.hidden)
                .frame(height: min(320, CGFloat(items.count) * 40))
            }
        } else if !monitor.checking.contains(feed.id), let last = monitor.states[feed.id]?.lastCheck {
            let next = last.addingTimeInterval(RSSFeedMonitor.minimumInterval)
            hint(L("Nächster Abruf möglich ab \(next.formatted(date: .omitted, time: .shortened))."))
        }
    }

    private func matchRow(_ item: RSSFeed.Item, of feed: RSSFeed, exists: Bool) -> some View {
        HStack {
            Text(item.title)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(item.title)
            Spacer(minLength: 8)
            if exists {
                Label(L("Schon vorhanden"), systemImage: "checkmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if monitor.adding.contains(item.key) {
                ProgressView().controlSize(.small)
            } else {
                Button(L("Hinzufügen")) { Task { await monitor.add(item, from: feed, downloads: model) } }
                    .buttonStyle(.borderless)
            }
        }
    }

    /// Only limits the indexers state themselves.
    private func rules(for provider: String) -> String? {
        switch provider {
        case "NZBFinder": L("NZBFinder sperrt Konten, wenn ein Downloader andere Feeds als „My Cart“ abruft oder öfter als alle 10 Minuten anfragt.")
        case "Treasure Maps": L("Bei Treasure Maps zählt jeder Abruf gegen dein API-Limit. Ist es erreicht, liefert der Feed bis zum Zurücksetzen nichts.")
        default: nil
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }

    private func row(_ feed: RSSFeed) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Toggle(feed.name, isOn: Binding(get: { feed.enabled }, set: { enabled in
                    model.changeSettings { settings in
                        if let index = settings.rssFeeds.firstIndex(where: { $0.id == feed.id }) {
                            settings.rssFeeds[index].enabled = enabled
                        }
                    }
                }))
                if let last = monitor.states[feed.id]?.lastCheck {
                    hint(L("Letzter Abruf: \(last.formatted(date: .abbreviated, time: .shortened))"))
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        let next = last.addingTimeInterval(RSSFeedMonitor.minimumInterval)
                        if next > context.date {
                            Label(L("Abruf gesperrt bis \(next.formatted(date: .omitted, time: .shortened))"),
                                  systemImage: "lock.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                if let error = monitor.states[feed.id]?.error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.caption)
                }
            }
            Spacer(minLength: 8)
            if monitor.checking.contains(feed.id) { ProgressView().controlSize(.small) }
            Button(expanded == feed.id ? L("Treffer ausblenden") : L("Treffer anzeigen")) {
                if expanded == feed.id { expanded = nil; return }
                expanded = feed.id
                if monitor.matches(for: feed) == nil { Task { await monitor.check(feed, downloads: model) } }
            }
            .disabled(feed.problem != nil)
            Button(L("Jetzt prüfen")) { Task { await monitor.check(feed, downloads: model) } }
                .disabled(monitor.checking.contains(feed.id))
                .appTooltip(L("Höchstens alle 10 Minuten, sonst sperren manche Indexer."))
            Button(L("Bearbeiten"), systemImage: "pencil") { draft = feed }
                .labelStyle(.iconOnly)
                .appTooltip(L("Bearbeiten"))
            Button(L("Löschen"), systemImage: "trash", role: .destructive) {
                if draft?.id == feed.id { draft = nil }
                model.changeSettings { $0.rssFeeds.removeAll { $0.id == feed.id } }
                monitor.forget(except: model.settings.rssFeeds)
            }
            .labelStyle(.iconOnly)
            .appTooltip(L("Löschen"))
        }
    }
}

private struct RSSFeedEditor: View {
    let model: DirectDownloadsModel
    @State var draft: RSSFeed
    let close: (RSSFeed?) -> Void
    @State private var showsAddress = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("Name"), text: $draft.name)
            HStack {
                // Hidden by default: the address carries the API key.
                if showsAddress {
                    TextField(L("RSS-Adresse"), text: $draft.address)
                } else {
                    SecureField(L("RSS-Adresse"), text: $draft.address)
                }
                Button(showsAddress ? L("Adresse verbergen") : L("Adresse anzeigen"),
                       systemImage: showsAddress ? "eye.slash" : "eye") { showsAddress.toggle() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .appTooltip(showsAddress ? L("Adresse verbergen") : L("Adresse anzeigen"))
            }
            HStack {
                TextField(L("Pflichtwörter (mit Komma trennen, * = alles)"), text: $draft.requiredWords)
                RSSExamplesButton(kind: draft.kind)
            }
            TextField(L("Ausschlusswörter (mit Komma trennen)"), text: $draft.excludedWords)
            Picker(L("Kategorie"), selection: $draft.categoryID) {
                Text(L("Automatisch")).tag(String?.none)
                ForEach(model.settings.visibleCategories) { Text($0.title).tag(String?.some($0.id)) }
            }
            Toggle(L("Neue Treffer in die Downloadliste legen"),
                   isOn: Binding(get: { draft.addsMatches }, set: { draft.queuesMatches = $0 }))
            if let problem = draft.problem {
                Text(message(for: problem)).font(.caption).foregroundStyle(.secondary)
            }
            if draft.name.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(L("Gib dem Abo einen Namen.")).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(L("Speichern"), action: save)
                    .disabled(draft.problem != nil || draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(L("Abbrechen"), role: .cancel) { close(nil) }
            }
        }
        .textFieldStyle(.roundedBorder)
    }

    private func message(for problem: RSSFeed.Problem) -> String {
        switch problem {
        case .address: L("Gib eine vollständige HTTPS-Adresse ein.")
        case .nzbFinderOnlyCart: L("NZBFinder erlaubt Downloadern nur den Feed „My Cart“.")
        case .requiredWords: L("Dieser Feed braucht mindestens ein Pflichtwort.")
        }
    }

    private func save() {
        let saved = model.changeSettings { settings in
            if let index = settings.rssFeeds.firstIndex(where: { $0.id == draft.id }) {
                settings.rssFeeds[index] = draft
            } else {
                settings.rssFeeds.append(draft)
            }
        }
        if saved { close(draft) }
    }
}

private struct RSSExamplesButton: View {
    let kind: RSSFeed.Kind
    @State private var shown = false

    var body: some View {
        Button(L("Beispiele"), systemImage: "info.circle") { shown.toggle() }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .appTooltip(L("Beispiele"))
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.headline)
                    ForEach(examples, id: \.0) { label, words in
                        LabeledContent(label) { Text(words).monospaced().textSelection(.enabled) }
                    }
                    Text(L("Alle Pflichtwörter müssen im Titel stehen, kein Ausschlusswort darf vorkommen. Leerzeichen im Titel sind meist Punkte."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 320, alignment: .leading)
                .padding()
            }
    }

    private var title: String {
        switch kind {
        case .cart: L("Warenkorb")
        case .movies: L("Filme")
        case .series: L("Serien")
        case .music: L("Musik")
        case .mac: L("Mac")
        case .games: L("Spiele")
        case .pc: L("PC")
        case .console: L("Konsole")
        case .books: L("Bücher")
        case .other: L("Allgemein")
        }
    }

    private var examples: [(String, String)] {
        let everything = (L("Alles"), "*")
        return switch kind {
        case .cart: [(L("Pflichtwörter"), L("leer lassen"))]
        case .movies: [everything, (L("Sprache"), "german"), (L("Auflösung"), "2160p / 1080p"),
                       ("Dolby Vision", ".dv."), ("HDR", "hdr"), (L("Ton"), "atmos"), (L("Ausschließen"), "cam, ts.md, 3d")]
        case .series: [everything, (L("Serie"), "the.rainmaker"), (L("Staffel"), "s02"), (L("Sprache"), "german"),
                       (L("Auflösung"), "2160p / 1080p"), ("Dolby Vision", ".dv."), ("HDR", "hdr"),
                       (L("Ausschließen"), "720p, complete")]
        case .music: [everything, (L("Interpret"), "daft.punk"), (L("Format"), "flac / mp3"),
                      (L("Qualität"), "24bit"), (L("Ausschließen"), "live, remix")]
        case .mac: [everything, (L("Programm"), "pixelmator"), (L("System"), "macos"),
                    (L("Ausschließen"), "win, linux")]
        case .games: [everything, (L("Titel"), "cyberpunk"), (L("Sprache"), "multi"),
                      (L("System"), "macos"), (L("Ausschließen"), "update, dlc, demo")]
        case .pc: [everything, (L("Programm"), "photoshop"), (L("System"), "x64 / macos"),
                   (L("Ausschließen"), "portable, keygen")]
        case .console: [everything, (L("Konsole"), "switch / ps5"), (L("Titel"), "zelda"),
                        (L("Ausschließen"), "update, dlc")]
        case .books: [everything, (L("Autor"), "stephen.king"), (L("Sprache"), "german"), (L("Format"), "epub")]
        case .other: [everything, (L("Titel"), "name.des.titels")]
        }
    }
}
