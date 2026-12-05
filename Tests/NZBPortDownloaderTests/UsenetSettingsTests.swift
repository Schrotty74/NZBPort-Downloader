import Foundation
import DownloaderCore
import Testing
@testable import NZBPortDownloader

@MainActor @Test func legacyServerIsMigratedAndThreeServerProfilesPersist() throws {
    let name = "NZBPortDownloader.ServerTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    defaults.set(Data("""
        {"host":"old.invalid","port":"563","username":"fixture","password":"fixture-secret",
         "destination":"file:///tmp/fixture-dest/"}
        """.utf8), forKey: UsenetSettings.storageKey)

    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    let migrated = try #require(model.settings.servers.first)
    #expect(migrated.host == "old.invalid" && migrated.connections == 4 && migrated.enabled)
    #expect(migrated.username == "fixture" && migrated.password == "fixture-secret")
    var eu = UsenetServerProfile(host: "eu.invalid")
    var us = UsenetServerProfile(host: "us.invalid")
    eu.connections = 15
    us.connections = 9
    #expect(model.saveServer(eu))
    #expect(model.saveServer(us))
    model.moveServer(eu.id, by: -1)
    model.setEnabled(false, for: migrated.id)

    #expect(model.settings.indexers.preferences.order == IndexerPreferences.Indexer.allCases)
    var indexers = model.settings.indexers
    indexers.preferences.move(.newzBay, by: -1)
    indexers.preferences.setEnabled(false, for: .nzbIndex)
    indexers.apiKeys[IndexerPreferences.Indexer.newzBay.rawValue] = "fixture-key"
    indexers.easynewsUsername = "fixture"
    indexers.easynewsPassword = "fixture-secret"
    #expect(model.saveIndexers(indexers))

    let reopened = DirectDownloadsModel(defaults: defaults, directory: root)
    #expect(reopened.settings.indexers == indexers)
    #expect(reopened.settings.servers.map(\.host) == ["eu.invalid", "old.invalid", "us.invalid"])
    #expect(reopened.settings.servers.map(\.connections) == [15, 4, 9])
    #expect(reopened.settings.servers.map(\.enabled) == [true, false, true])
    #expect(reopened.settings.destination.path.hasSuffix("fixture-dest"))
}

@MainActor @Test func archiveExtractionChoicePersistsAndOldSettingsDefaultToSevenZip() throws {
    let suite = "NZBPortDownloader.ArchiveModeTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }

    var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(UsenetSettings())) as? [String: Any])
    legacy.removeValue(forKey: "archiveExtractionMode")
    let legacyData = try JSONSerialization.data(withJSONObject: legacy)
    #expect(try JSONDecoder().decode(UsenetSettings.self, from: legacyData).archiveExtractionMode == .sevenZip)

    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    model.setArchiveExtractionMode(.unrarDirect)
    #expect(DirectDownloadsModel(defaults: defaults, directory: root).settings.archiveExtractionMode == .unrarDirect)

    let backup = DownloaderSettingsBackup(settings: model.settings, defaults: defaults,
                                          launchAtLogin: false, watchedFolderPath: nil)
    let restored = try DownloaderSettingsBackup.decode(backup.encoded())
    #expect(restored.usenet.archiveExtractionMode == .unrarDirect)
}

@MainActor @Test func linksRecognizeSeriesAndUseManualCategoryWhenNeeded() async throws {
    let name = "NZBPortDownloader.CategoryTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var initial = UsenetSettings()
    initial.destination = root.appendingPathComponent("Downloads")
    defaults.set(try JSONEncoder().encode(initial), forKey: UsenetSettings.storageKey)
    let model = DirectDownloadsModel(defaults: defaults, directory: root) { link in
        try NZBFile(data: Data(#"<nzb><file><segments><segment number="1">example@invalid</segment></segments></file></nzb>"#.utf8), filename: "\(link.title).nzb")
    }

    let seriesFolder = root.appendingPathComponent("Series", isDirectory: true)
    model.setFolder(seriesFolder, for: .series)
    let series = try #require(URL(string: "nzblnk:?h=id&t=Blade.Runner.2099.2026.Complete.German"))
    model.add([series])
    await model.linkTask?.value
    #expect(model.categorySelection == nil)
    #expect(model.jobs.first?.category == "series")
    #expect(model.jobs.first?.destination == seriesFolder)
    #expect(model.jobs.first?.startsAutomatically == true)

    model.addLink("nzblnk:?h=unclassified&t=Unclassified")
    let unclassified = try #require(model.categorySelection)
    #expect(model.jobs.count == 1)
    model.selectCategory(.games, for: unclassified)
    await model.linkTask?.value
    #expect(model.jobs.last?.destination == model.settings.folder(for: .games))
    #expect(model.jobs.last?.category == "games")

    #expect(!model.settings.keepsNFOFiles)
    model.setKeepsNFOFiles(true)
    model.setAddsDownloadsPaused(true)
    model.add([series])
    let duplicate = try #require(model.duplicateIntake)
    model.resolveDuplicate(duplicate, add: true)
    await model.linkTask?.value
    #expect(model.jobs.count == 3)
    #expect(model.jobs.last?.category == "series")
    #expect(model.jobs.last?.state == .paused)
    #expect(model.jobs.last?.startsAutomatically == false)

    model.setAutomaticCategories(false)
    model.addLink("nzblnk:?h=other&t=Example.S02E02")
    #expect(model.categorySelection != nil)
    let reopened = DirectDownloadsModel(defaults: defaults, directory: root)
    #expect(reopened.settings.folder(for: .series) == seriesFolder)
    #expect(!reopened.settings.automaticallyCategorizes)
    #expect(reopened.settings.addsDownloadsPaused)
    #expect(reopened.settings.keepsNFOFiles)
    #expect(reopened.jobs.last?.state == .paused)

    let paused = try #require(reopened.jobs.last)
    let fm = FileManager.default
    let workspace = paused.downloadOutput.deletingLastPathComponent()
    defer { try? fm.removeItem(at: workspace) }
    try fm.createDirectory(at: paused.downloadOutput, withIntermediateDirectories: true)
    try Data("partial".utf8).write(to: paused.downloadOutput.appendingPathComponent("unfinished"))
    await reopened.removeDownload(paused.id)
    #expect(reopened.notice == nil)
    #expect(reopened.jobs.count == 2)
    #expect(!fm.fileExists(atPath: workspace.path))
    #expect(try DirectDownloadStore(root: root).loadQueue().count == 2)
}

@MainActor @Test func localNZBUsesCustomTitleRuleAndBackupPreservesIt() async throws {
    let name = "NZBPortDownloader.LocalIntakeTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var initial = UsenetSettings()
    initial.destination = root.appendingPathComponent("Downloads")
    defaults.set(try JSONEncoder().encode(initial), forKey: UsenetSettings.storageKey)
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    #expect(model.addCategory("Familienserien"))
    let category = try #require(model.settings.customCategories.first)
    let destination = root.appendingPathComponent("Familie")
    model.setFolder(destination, for: category)
    model.toggleFavorite(category.id)
    model.setCategoryHidden(true, for: "series")
    model.setCategoryRules([.init(pattern: "Beispiel Serie", category: category.id)])
    let file = root.appendingPathComponent("Beispiel.Serie.S01E02.nzb")
    let xml = #"<nzb><file><segments><segment number="1">example@invalid</segment></segments></file></nzb>"#
    try Data(xml.utf8).write(to: file)
    model.add([file])
    await model.linkTask?.value
    #expect(model.jobs.first?.categoryName == category.name)
    #expect(model.jobs.first?.mediaKind == "series")
    #expect(model.jobs.first?.destination == destination)
    #expect(FileManager.default.fileExists(atPath: file.path))

    let backup = DownloaderSettingsBackup(settings: model.settings, defaults: defaults,
                                          launchAtLogin: false, watchedFolderPath: root.path)
    let imported = try DownloaderSettingsBackup.decode(backup.encoded())
    #expect(imported.usenet.categoryRules == model.settings.categoryRules)
    #expect(imported.usenet.visibleCategories.first?.id == category.id)
    #expect(imported.usenet.folder(for: category) == destination)
    #expect(imported.watchedFolderPath == root.path)
    #expect(!imported.usenet.trashesImportedNZBs)
}

@MainActor @Test func settingsBackupRestoresMobileAccessAndAcceptsOlderFiles() throws {
    let suite = "NZBPortDownloader.MobileBackupTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let downloads = DirectDownloadsModel(defaults: defaults, directory: directory)
    let access = MobileDownloadsAccess(defaults: defaults)
    let code = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    let configured = MobileDownloadsAccess.Configuration(enabled: false, port: 8766, accessCode: code)
    access.restoreConfiguration(configured, downloads: downloads)

    var backup = DownloaderSettingsBackup(settings: downloads.settings, defaults: defaults,
                                          launchAtLogin: false, watchedFolderPath: nil,
                                          mobileAccess: access.configuration)
    let restored = try DownloaderSettingsBackup.decode(backup.encoded())
    #expect(restored.mobileAccess == configured)
    #expect(!restored.preview.contains(code))
    #expect(restored.preview.contains("8766"))
    access.restoreConfiguration(.init(enabled: false, port: 8765, accessCode: ""), downloads: downloads)
    access.restoreConfiguration(restored.mobileAccess, downloads: downloads)
    #expect(MobileDownloadsAccess(defaults: defaults).configuration == configured)

    backup.mobileAccess = nil
    let old = try DownloaderSettingsBackup.decode(backup.encoded())
    #expect(old.mobileAccess == nil)
    access.restoreConfiguration(old.mobileAccess, downloads: downloads)
    #expect(access.configuration == configured)

    backup.mobileAccess = .init(enabled: true, port: 8766, accessCode: code)
    #expect(try DownloaderSettingsBackup.decode(backup.encoded()).mobileAccess?.enabled == true)
    for invalid in [
        MobileDownloadsAccess.Configuration(enabled: true, port: 8766, accessCode: ""),
        MobileDownloadsAccess.Configuration(enabled: false, port: 8766, accessCode: code + "\n"),
        MobileDownloadsAccess.Configuration(enabled: false, port: 80, accessCode: code),
    ] {
        backup.mobileAccess = invalid
        let data = try backup.encoded()
        #expect(throws: NSError.self) { try DownloaderSettingsBackup.decode(data) }
    }
}

@MainActor @Test func uhdBluRayReleaseIsAutomaticallyQueuedAsAMovie() async throws {
    let name = "NZBPortDownloader.UHDMovieTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let model = DirectDownloadsModel(defaults: defaults, directory: root) { link in
        let nzb = #"<nzb><file><segments><segment number="1">example@invalid</segment></segments></file></nzb>"#
        return try NZBFile(data: Data(nzb.utf8), filename: "\(link.title).nzb")
    }

    model.addLink("nzblnk:?h=fixture&t=Stirb.langsam.Jetzt.erst.recht.1995.4K.Remastered.German.EAC3.DL.1%20080p.DV.HDR.UHDBD.2HD.H265")
    await model.linkTask?.value
    #expect(model.categorySelection == nil)
    #expect(model.jobs.first?.category == "movies")
    #expect(model.jobs.first?.destination == model.settings.folder(for: .movies))
    #expect(model.jobs.first?.startsAutomatically == true)
}

@MainActor @Test func nestedNZBReplacesCurrentJobWithQueuedFilmPayload() async throws {
    let name = "NZBPortDownloader.NestedNZBTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DirectDownloadStore(root: root)
    var job = DirectDownloadJob(title: "Example.Film.2024.UHDBD", destination: root.appendingPathComponent("Movies"))
    job.category = "movies"
    job.priority = .high
    job.state = .paused
    job.downloadDestination = root.appendingPathComponent("Downloads")
    job.usesDownloadWorkspace = true
    let outer = #"<nzb><file subject="&quot;first.rar&quot;"><segments><segment number="1" bytes="100">outer@example.invalid</segment></segments></file></nzb>"#
    let inner = #"<nzb><file subject="&quot;movie.mkv&quot;"><segments><segment number="1" bytes="800">film@example.invalid</segment></segments></file></nzb>"#
    try store.saveManifest(Data(outer.utf8), for: job)
    try store.saveQueue([job])
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    model.inspectedJob = job
    let initialFiles = try await model.downloadManifest(for: job.id)
    #expect(initialFiles.files.first?.suggestedFilename == "first.rar")
    #expect(initialFiles.files.first?.declaredBytes == 100)
    try await model.continueDownload(job, with: NZBFile(data: Data(inner.utf8), filename: "film.nzb"))

    let next = try #require(model.jobs.first)
    #expect(model.jobs.count == 1)
    #expect(next.id != job.id && next.state == .queued && next.startsAutomatically == true)
    #expect(next.category == "movies" && next.destination == job.destination && next.priority == .high)
    #expect(next.followedNZBs == 1)
    #expect(model.inspectedJob?.id == next.id)
    let nextFiles = try await model.downloadManifest(for: next.id)
    #expect(nextFiles.files.first?.suggestedFilename == "movie.mkv")
    #expect(nextFiles.files.first?.declaredBytes == 800)
    #expect(try store.manifestData(for: next.id) == Data(inner.utf8))
    #expect(try store.loadQueue().first?.id == next.id)
}

@MainActor @Test func pausedDownloadsCanBeScheduledTogetherAndChangeDestination() throws {
    let name = "NZBPortDownloader.QueueTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DirectDownloadStore(root: root)
    var first = DirectDownloadJob(title: "Example.Title.S01E02", destination: root.appendingPathComponent("Movies"))
    first.state = .paused
    first.downloadDestination = root.appendingPathComponent("Downloads")
    first.usesDownloadWorkspace = true
    let originalWork = first.downloadOutput
    var second = DirectDownloadJob(title: "Second", destination: root)
    second.state = .paused
    var failed = DirectDownloadJob(title: "Failed", destination: root)
    failed.state = .failed
    try store.saveQueue([first, second, failed])
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    model.setFolder(root.appendingPathComponent("Series"), for: .series)
    let series = try #require(model.settings.categories.first(where: { $0.id == "series" }))
    model.changeDestination(of: first.id, to: series)
    #expect(model.jobs.first?.category == "series")
    #expect(model.jobs.first?.destination == model.settings.folder(for: .series))
    let custom = root.appendingPathComponent("Custom")
    model.changeDestination(of: first.id, to: custom)
    #expect(model.jobs.first?.usesExactDestination == true)
    #expect(model.jobs.first?.category == "series")
    #expect(model.jobs.first?.downloadOutput == originalWork)

    model.requestStart(first.id)
    #expect(model.jobs.map(\.state) == [.queued, .paused, .failed])
    model.resumeAllDownloads()
    let saved = try store.loadQueue()
    #expect(saved.map(\.state) == [.queued, .queued, .failed])
    #expect(saved.prefix(2).allSatisfy { $0.startsAutomatically == true })
    #expect(saved.first?.destination == custom)
}

@MainActor @Test(arguments: [false, true])
func onboardingOnlyStartsForNewInstallationsWithUnfinishedSetup(existingInstallation: Bool) throws {
    let name = "NZBPortDownloader.OnboardingTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }

    if existingInstallation {
        defaults.set(try JSONEncoder().encode(UsenetSettings()), forKey: UsenetSettings.storageKey)
    }
    let first = DirectDownloadsModel(defaults: defaults, directory: root)
    #expect(first.showsOnboarding == !existingInstallation)
    try #require(first.saveServer(UsenetServerProfile(host: "server.invalid")))

    let resumed = DirectDownloadsModel(defaults: defaults, directory: root)
    #expect(resumed.showsOnboarding == !existingInstallation)
    resumed.finishOnboarding()
    #expect(!resumed.showsOnboarding)
    let reopened = DirectDownloadsModel(defaults: defaults, directory: root)
    #expect(!reopened.showsOnboarding)
    #expect(reopened.settings.servers.first?.host == "server.invalid")
}

@Test func onboardingEnablesMultipleIndexersAndOnlySavesNewlySelectedCredentials() {
    var saved = DirectIndexerSettings()
    saved.apiKeys[IndexerPreferences.Indexer.nzbFinder.rawValue] = "existing-fixture"
    var draft = saved
    draft.apiKeys[IndexerPreferences.Indexer.videothek.rawValue] = "selected-fixture"
    draft.apiKeys[IndexerPreferences.Indexer.drunkenSlug.rawValue] = "unselected-fixture"
    draft.easynewsUsername = "fixture"
    #expect(!draft.hasCredentials(for: .easynews))
    draft.easynewsPassword = "fixture-password"
    #expect(draft.hasCredentials(for: .easynews))

    let selected: Set<IndexerPreferences.Indexer> = [.videothek, .easynews]
    draft.configureForOnboarding(selected, keepingSavedCredentials: saved)
    #expect(Set(draft.preferences.order).subtracting(draft.preferences.disabled) == selected)
    #expect(draft.apiKeys[IndexerPreferences.Indexer.videothek.rawValue] == "selected-fixture")
    #expect(draft.apiKeys[IndexerPreferences.Indexer.nzbFinder.rawValue] == "existing-fixture")
    #expect(draft.apiKeys[IndexerPreferences.Indexer.drunkenSlug.rawValue] == nil)
    #expect(draft.easynewsPassword == "fixture-password")
}
