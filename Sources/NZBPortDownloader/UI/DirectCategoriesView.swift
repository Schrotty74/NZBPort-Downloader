import AppKit
import DownloaderCore
import SwiftUI

struct DirectCategoriesView: View {
    let model: DirectDownloadsModel
    let reportOverflow: (CGFloat) -> Void
    @State private var confirmsDefault = false
    @State private var registrationMessage: String?
    @State private var editingRules = false
    @State private var newCategory = ""
    @State private var categoryToRename: DirectCategory?
    @State private var renamedCategory = ""
    @State private var categoryToRemove: DirectCategory?
    @State private var favoriteReorder = RowReorder<String>()
    @State private var ruleReorder = RowReorder<UUID>()
    private static let rowSpacing: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(L("Kategorie aus dem Titel erkennen und Download starten"), isOn: Binding(
                get: { model.settings.automaticallyCategorizes },
                set: { model.setSetting(\.automaticallyCategorizes, to: $0) }
            ))
            .appTooltip(L("Kategorie aus dem Titel erkennen und Download starten"))
            Toggle(L("NFO-Dateien am Ziel ablegen"), isOn: Binding(
                get: { model.settings.keepsNFOFiles },
                set: { model.setSetting(\.keepsNFOFiles, to: $0) }
            ))
            .appTooltip(L("NFO-Dateien am Ziel ablegen"))
            Picker(L("Kategorien"), selection: $editingRules) {
                Text(L("Ordner und Favoriten")).tag(false)
                Text(L("Titelregeln")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .appTooltip(L("Kategorien"))
            ScrollView {
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    if editingRules { rules } else { categories }
                }
                .padding(3)
            }
            .reportSettingsScrollOverflow(reportOverflow)
            Divider()
            HStack {
                Button(model.handlerRegistered ? L("Als Link-App eingerichtet") : L("Als App für NZBlnk-Links verwenden …")) {
                    confirmsDefault = true
                }
                .disabled(model.handlerRegistered)
                .appTooltip(model.handlerRegistered ? L("Als Link-App eingerichtet") : L("Als App für NZBlnk-Links verwenden …"))
                Spacer()
            }
            if let registrationMessage { Text(registrationMessage).font(.callout) }
            if let notice = model.notice, notice.isError { Text(notice.text).foregroundStyle(.secondary) }
        }
        .padding(22)
        .onAppear { model.refreshHandlerRegistration() }
        .confirmationDialog(L("Standard-App für NZBlnk-Links ändern?"), isPresented: $confirmsDefault) {
            Button(L("NZBPort Downloader verwenden")) {
                Task {
                    do {
                        try await NSWorkspace.shared.setDefaultApplication(
                            at: Bundle.main.bundleURL, toOpenURLsWithScheme: "nzblnk"
                        )
                        model.refreshHandlerRegistration()
                        registrationMessage = L("NZBPort Downloader ist für NZBlnk-Links eingerichtet.")
                    } catch { registrationMessage = error.localizedDescription }
                }
            }
            .appTooltip(L("NZBPort Downloader verwenden"))
        }
        .alert(L("Kategorie umbenennen"), isPresented: Binding(
            get: { categoryToRename != nil }, set: { if !$0 { categoryToRename = nil } }
        ), presenting: categoryToRename) { category in
            TextField(L("Kategoriename"), text: $renamedCategory)
            Button(L("Speichern")) { model.renameCategory(category, to: renamedCategory) }
                .appTooltip(L("Speichern"))
            Button(L("Abbrechen"), role: .cancel) {}
                .appTooltip(L("Abbrechen"))
        }
        .alert(L("Kategorie entfernen?"), isPresented: Binding(
            get: { categoryToRemove != nil }, set: { if !$0 { categoryToRemove = nil } }
        ), presenting: categoryToRemove) { category in
            Button(L("Entfernen"), role: .destructive) { model.removeCategory(category) }
                .appTooltip(L("Kategorie entfernen"))
            Button(L("Abbrechen"), role: .cancel) {}
                .appTooltip(L("Abbrechen"))
        } message: { category in Text(category.title) }
    }

    private var categories: some View {
        Group {
            HStack {
                TextField(L("Neue Kategorie"), text: $newCategory)
                Button(L("Hinzufügen")) {
                    if model.addCategory(newCategory) { newCategory = "" }
                }
                .disabled(newCategory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .appTooltip(L("Hinzufügen"))
            }
            let order = model.settings.visibleCategories + model.settings.categories.filter {
                model.settings.hiddenCategories.contains($0.id)
            }
            let favorites = model.settings.visibleFavorites
            ForEach(order) { category in
                let id = category.id
                let favorite = model.settings.categoryFavorites.contains(id)
                let canMove = favorites.count > 1 && favorites.contains(id)
                HStack {
                    // Keeps its space in every row, so the columns line up.
                    if favorites.count > 1 {
                        ReorderHandle(id: id, state: $favoriteReorder, spacing: Self.rowSpacing,
                                      order: { model.settings.visibleFavorites }) { model.moveFavorite(id, by: $0) }
                            .opacity(canMove ? 1 : 0)
                            .allowsHitTesting(canMove)
                    }
                    RowToggle(title: category.title, isOn: Binding(
                        get: { !model.settings.hiddenCategories.contains(id) },
                        set: { model.setCategoryHidden(!$0, for: id) }
                    )) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(category.title).lineLimit(1)
                            Text(model.settings.categoryFolders[id]?.path ?? L("Kein eigener Ordner gewählt"))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .appTooltip(L("Kategorie aktivieren oder deaktivieren"))
                    Spacer(minLength: 8)
                    HStack {
                        Button(L("Ordner wählen …")) { model.chooseCategoryFolder(category) }
                            .appTooltip(L("Ordner wählen …"))
                        Button(L("Favorit"), systemImage: favorite ? "star.fill" : "star") { model.toggleFavorite(id) }
                            .labelStyle(.iconOnly)
                            .appTooltip(L("Favorit"))
                        Menu {
                            Button(L("Kategorie umbenennen"), systemImage: "pencil") {
                                renamedCategory = category.title
                                categoryToRename = category
                            }
                            .appTooltip(L("Kategorie umbenennen"))
                            relayDestructiveButton {
                                categoryToRemove = category
                            } label: {
                                Label(L("Kategorie entfernen"), systemImage: "minus.circle")
                            }
                            .appTooltip(L("Kategorie entfernen"))
                        } label: {
                            Label(L("Kategorie bearbeiten"), systemImage: "ellipsis")
                                .labelStyle(.iconOnly)
                        }
                        .menuIndicator(.hidden)
                        .appTooltip(L("Kategorie bearbeiten"))
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .contextMenu { if canMove { moveButtons(category, favorites: favorites) } }
                .accessibilityElement(children: .contain)
                .accessibilityActions { if canMove { moveButtons(category, favorites: favorites) } }
                .reorderableRow(id, $favoriteReorder)
            }
        }
    }

    private func moveButtons(_ category: DirectCategory, favorites: [String]) -> some View {
        MoveButtons(id: category.id, name: category.title, order: favorites) { model.moveFavorite(category.id, by: $0) }
    }

    private func moveButtons(_ rule: CategoryRecognition.Rule, order: [UUID]) -> some View {
        MoveButtons(id: rule.id, name: rule.pattern.isEmpty ? L("Titelregel") : rule.pattern, order: order) {
            moveRule(rule.id, by: $0)
        }
    }

    private var rules: some View {
        let order = model.settings.categoryRules.map(\.id)
        return Group {
            ForEach(CategoryRecognition.Kind.allCases, id: \.self) { kind in
                Picker(kind.title, selection: Binding(
                    get: { model.settings.categoryMappings[kind.rawValue] ?? "" },
                    set: { model.setCategoryMapping($0, for: kind) }
                )) {
                    Text(L("Kategorie auswählen")).tag("")
                    ForEach(model.settings.categories) { category in Text(category.title).tag(category.id) }
                }
                .appTooltip(kind.title)
            }
            Divider()
            Text(L("Die erste passende Titelregel gilt.")).font(.caption).foregroundStyle(.secondary)
            ForEach(model.settings.categoryRules) { rule in
                HStack {
                    if order.count > 1 {
                        ReorderHandle(id: rule.id, state: $ruleReorder, spacing: Self.rowSpacing,
                                      order: { model.settings.categoryRules.map(\.id) }) { moveRule(rule.id, by: $0) }
                    }
                    TextField(L("Text im Titel"), text: Binding(
                        get: { currentRule(rule).pattern },
                        set: { value in editRule(rule.id) { $0.pattern = value } }
                    ))
                    Picker(L("Kategorie"), selection: Binding(
                        get: { currentRule(rule).category ?? "" },
                        set: { value in editRule(rule.id) { $0.category = value.isEmpty ? nil : value } }
                    )) {
                        Text(L("Kategorie auswählen")).tag("")
                        ForEach(model.settings.categories) { category in Text(category.title).tag(category.id) }
                    }
                    .labelsHidden()
                    .appTooltip(L("Kategorie"))
                    relayDestructiveButton {
                        model.setSetting(\.categoryRules, to: model.settings.categoryRules.filter { $0.id != rule.id })
                    } label: {
                        Label(L("Titelregel entfernen"), systemImage: "minus.circle")
                            .labelStyle(.iconOnly)
                    }
                    .appTooltip(L("Titelregel entfernen"))
                }
                .contextMenu { moveButtons(rule, order: order) }
                .accessibilityElement(children: .contain)
                .accessibilityActions { moveButtons(rule, order: order) }
                .reorderableRow(rule.id, $ruleReorder)
            }
            Button(L("Titelregel hinzufügen"), systemImage: "plus") {
                model.setSetting(\.categoryRules, to: model.settings.categoryRules + [.init()])
            }
            .appTooltip(L("Titelregel hinzufügen"))
        }
    }

    private func currentRule(_ original: CategoryRecognition.Rule) -> CategoryRecognition.Rule {
        model.settings.categoryRules.first { $0.id == original.id } ?? original
    }

    private func editRule(_ id: UUID, _ change: (inout CategoryRecognition.Rule) -> Void) {
        var rules = model.settings.categoryRules
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        change(&rules[index])
        model.setSetting(\.categoryRules, to: rules)
    }

    private func moveRule(_ id: UUID, by offset: Int) {
        var rules = model.settings.categoryRules
        guard let index = rules.firstIndex(where: { $0.id == id }), rules.indices.contains(index + offset) else { return }
        rules.swapAt(index, index + offset)
        model.setSetting(\.categoryRules, to: rules)
    }
}
