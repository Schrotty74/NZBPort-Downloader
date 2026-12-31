import AppKit
import CryptoKit
import Observation
import os
import DownloaderCore
import UniformTypeIdentifiers

@MainActor
extension DirectDownloadsModel {
    func saveServer(_ profile: UsenetServerProfile) -> Bool {
        do {
            _ = try profile.connection()
            return changeSettings { settings in
                if let index = settings.servers.firstIndex(where: { $0.id == profile.id }) {
                    settings.servers[index] = profile
                } else {
                    settings.servers.append(profile)
                }
            }
        } catch {
            notice = Notice(error: error)
            return false
        }
    }

    func setEnabled(_ enabled: Bool, for id: UUID) {
        changeSettings { settings in
            if let index = settings.servers.firstIndex(where: { $0.id == id }) {
                settings.servers[index].enabled = enabled
            }
        }
    }

    func removeServer(_ id: UUID) {
        if changeSettings({ $0.servers.removeAll { $0.id == id } }) { resetServerUsage(id) }
    }

    func moveServer(_ id: UUID, by offset: Int) {
        changeSettings { settings in
            guard let index = settings.servers.firstIndex(where: { $0.id == id }),
                  settings.servers.indices.contains(index + offset) else { return }
            settings.servers.swapAt(index, index + offset)
        }
    }

    func chooseDestination() {
        chooseDirectory(startingAt: settings.destination) { [weak self] url in
            self?.changeSettings { $0.destination = url }
        }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "nzb") ?? .xml]
        panel.allowsMultipleSelection = true
        panel.begin { [weak self] result in
            if result == .OK { self?.add(panel.urls) }
        }
    }

    var canApplySettings: Bool { !isResetting && activeJob == nil && !resolvingLink && !importingDirectNZB && removingJob == nil }

    func resetDownloadData() async -> Bool {
        guard canApplySettings else { return false }
        let wasAvailable = canUseQueue
        isResetting = true
        canUseQueue = false
        defer { isResetting = false }

        do {
            try await Task.detached { [store, jobs] in
                try await store.resetDownloadData(for: jobs)
            }.value
            jobs.removeAll()
            followNZBOptions.removeAll()
            pendingIntakes.removeAll()
            recentIntakes.removeAll()
            watchedImports.removeAll()
            categorySelection = nil
            duplicateImport = nil
            inspectedJob = nil
            chosenPriority = .normal
            notice = nil
            canUseQueue = true
            return true
        } catch {
            notice = Notice(error: error)
            canUseQueue = wasAvailable
            return false
        }
    }

    func applySettings(_ replacement: UsenetSettings) -> Bool {
        guard canApplySettings else {
            notice = Notice(text: "Halte den aktiven Download vor dem Wiederherstellen an.", isError: true)
            return false
        }
        return changeSettings { $0 = replacement }
    }


    @discardableResult
    func setSetting<Value>(_ keyPath: WritableKeyPath<UsenetSettings, Value>, to value: Value) -> Bool {
        changeSettings { $0[keyPath: keyPath] = value }
    }

    func saveIndexers(_ indexers: DirectIndexerSettings) -> Bool {
        changeSettings { $0.indexers = indexers }
    }

    func setSorting(_ sorting: DownloadSorting) -> Bool {
        guard sorting.isValid else { return false }
        return changeSettings { $0.sorting = sorting }
    }

    func setExtensionFilter(_ filter: DownloadExtensionFilter) -> Bool {
        guard filter.isValid else { return false }
        return changeSettings { $0.extensionFilter = filter }
    }

    func setCategoryMapping(_ category: String, for kind: CategoryRecognition.Kind) {
        changeSettings { $0.categoryMappings[kind.rawValue] = category.isEmpty ? nil : category }
    }

    func setCategoryHidden(_ hidden: Bool, for id: String) {
        changeSettings {
            if hidden, $0.visibleCategories.count > 1 { $0.hiddenCategories.insert(id) }
            else if !hidden { $0.hiddenCategories.remove(id) }
        }
    }

    func toggleFavorite(_ id: String) {
        changeSettings {
            if $0.categoryFavorites.contains(id) { $0.categoryFavorites.removeAll { $0 == id } }
            else { $0.categoryFavorites.append(id) }
        }
    }

    func moveFavorite(_ id: String, by offset: Int) {
        changeSettings {
            // Hidden favorites are not listed in between, so they are skipped.
            let visible = $0.visibleFavorites
            guard let position = visible.firstIndex(of: id), visible.indices.contains(position + offset),
                  let index = $0.categoryFavorites.firstIndex(of: id),
                  let target = $0.categoryFavorites.firstIndex(of: visible[position + offset]) else { return }
            $0.categoryFavorites.swapAt(index, target)
        }
    }

    func addCategory(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validateCategoryName(name) else { return false }
        return changeSettings { $0.customCategories.append(DirectCategory(id: UUID().uuidString, name: name)) }
    }

    @discardableResult
    func renameCategory(_ category: DirectCategory, to name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validateCategoryName(name, excluding: category.id) else { return false }
        return changeSettings {
            let renamed = DirectCategory(id: category.id, name: name)
            if let index = $0.standardCategories.firstIndex(where: { $0.id == category.id }) {
                $0.standardCategories[index] = renamed
            } else if let index = $0.customCategories.firstIndex(where: { $0.id == category.id }) {
                $0.customCategories[index] = renamed
            }
        }
    }

    private func validateCategoryName(_ name: String, excluding id: String? = nil) -> Bool {
        guard DirectCategory.validName(name), !settings.categories.contains(where: {
            $0.id != id && ($0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
                || $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame)
        }) else {
            notice = Notice(text: "Wähle einen eindeutigen Kategorienamen ohne Pfadzeichen.", isError: true)
            return false
        }
        return true
    }

    func removeCategory(_ category: DirectCategory) {
        changeSettings {
            $0.standardCategories.removeAll { $0.id == category.id }
            $0.customCategories.removeAll { $0.id == category.id }
            $0.categoryFolders[category.id] = nil
            $0.categoryFavorites.removeAll { $0 == category.id }
            $0.hiddenCategories.remove(category.id)
            $0.categoryMappings = $0.categoryMappings.filter { $0.value != category.id }
            for index in $0.categoryRules.indices where $0.categoryRules[index].category == category.id {
                $0.categoryRules[index].category = nil
            }
            $0.sorting.series.categories.remove(category.id)
            $0.sorting.movies.categories.remove(category.id)
            if $0.sorting.series.categories.isEmpty { $0.sorting.series.enabled = false }
            if $0.sorting.movies.categories.isEmpty { $0.sorting.movies.enabled = false }
        }
    }

    func setFolder(_ url: URL, for category: CategoryRecognition.Kind) {
        setFolder(url, for: DirectCategory(id: category.rawValue, name: category.folderName))
    }

    func setFolder(_ url: URL, for category: DirectCategory) {
        guard url.isFileURL, settings.categories.contains(where: { $0.id == category.id }) else { return }
        changeSettings { $0.categoryFolders[category.id] = url }
    }

    func chooseCategoryFolder(_ category: DirectCategory) {
        chooseDirectory(startingAt: settings.folder(for: category)) { [weak self] url in
            self?.setFolder(url, for: category)
        }
    }
}
