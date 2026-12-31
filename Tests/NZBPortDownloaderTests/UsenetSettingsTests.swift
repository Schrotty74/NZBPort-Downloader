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
    legacy.removeValue(forKey: "directUnpackLimit")
    legacy.removeValue(forKey: "onlyPostProcessesVerifiedJobs")
    legacy.removeValue(forKey: "verifiesPAR2DuringDownload")
    legacy.removeValue(forKey: "extensionFilter")
    legacy.removeValue(forKey: "replacesFolderDots")
    let legacyData = try JSONSerialization.data(withJSONObject: legacy)
    let legacySettings = try JSONDecoder().decode(UsenetSettings.self, from: legacyData)
    #expect(legacySettings.archiveExtractionMode == .sevenZip)
    #expect(legacySettings.directUnpackLimit == 3)
    #expect(legacySettings.onlyPostProcessesVerifiedJobs)
    #expect(!legacySettings.verifiesPAR2DuringDownload)
    #expect(legacySettings.extensionFilter == DownloadExtensionFilter())
    #expect(!legacySettings.replacesFolderDots)
    legacy["archiveExtractionMode"] = "unrarDirect"
    let legacyDirectData = try JSONSerialization.data(withJSONObject: legacy)
    #expect(try JSONDecoder().decode(UsenetSettings.self, from: legacyDirectData).archiveExtractionMode.usesDirectUnpack)

    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    model.setSetting(\.directUnpackLimit, to: 2)
    #expect(!model.settings.verifiesPAR2DuringDownload)
    model.setSetting(\.verifiesPAR2DuringDownload, to: true)
    #expect(DirectDownloadsModel(defaults: defaults, directory: root).settings.verifiesPAR2DuringDownload)
    var filter = DownloadExtensionFilter(mode: .blockList, blockedExtensions: ["sfv"],
                                         allowedExtensions: ["mkv", "srt"], unwanted: ["images/*", "thumbs.db"])
    #expect(model.setExtensionFilter(filter))
    filter.mode = .allowList
    #expect(model.setExtensionFilter(filter))
    #expect(DirectDownloadsModel(defaults: defaults, directory: root).settings.extensionFilter == filter)
    model.setSetting(\.onlyPostProcessesVerifiedJobs, to: false)
    #expect(!DirectDownloadsModel(defaults: defaults, directory: root).settings.onlyPostProcessesVerifiedJobs)
    model.setSetting(\.replacesFolderDots, to: true)
    var sorting = DownloadSorting()
    sorting.series.enabled = true
    sorting.series.template = "%sn/Staffel %0s/S%0sE%0e - %en.%ext"
    #expect(model.setSorting(sorting))
    for mode in ArchiveExtractionMode.allCases {
        model.setSetting(\.archiveExtractionMode, to: mode)
        #expect(DirectDownloadsModel(defaults: defaults, directory: root).settings.archiveExtractionMode == mode)

        let backup = DownloaderSettingsBackup(settings: model.settings, defaults: defaults,
                                              launchAtLogin: false, watchedFolderPath: nil)
        let restored = try DownloaderSettingsBackup.decode(backup.encoded()).usenet
        #expect(restored.archiveExtractionMode == mode)
        #expect(restored.directUnpackLimit == 2)
        #expect(!restored.onlyPostProcessesVerifiedJobs)
        #expect(restored.verifiesPAR2DuringDownload)
        #expect(restored.archiveExtractionMode.usesUnRAR == (mode == .unrar || mode == .unrarDirect))
        #expect(restored.archiveExtractionMode.usesDirectUnpack == (mode == .unrarDirect))
        #expect(restored.extensionFilter == filter)
        #expect(restored.replacesFolderDots)
        #expect(restored.sorting == sorting)
    }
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
    model.setSetting(\.keepsNFOFiles, to: true)
    model.setSetting(\.addsDownloadsPaused, to: true)
    model.add([series])
    let duplicate = try #require(model.duplicateIntake)
    model.resolveDuplicate(duplicate, add: true)
    await model.linkTask?.value
    #expect(model.jobs.count == 3)
    #expect(model.jobs.last?.category == "series")
    #expect(model.jobs.last?.state == .paused)
    #expect(model.jobs.last?.startsAutomatically == false)

    model.setSetting(\.automaticallyCategorizes, to: false)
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
    model.setSetting(\.categoryRules, to: [.init(pattern: "Beispiel Serie", category: category.id)])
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

@Test func freshSettingsKeepTheDefaultDownloadPathImplicit() {
    var settings = UsenetSettings()
    #expect(settings.destination == UsenetSettings.defaultDestination)
    #expect(settings.customDestination == nil)
    settings.destination = settings.destination.appendingPathComponent("Example", isDirectory: true)
    #expect(settings.customDestination == settings.destination)
}

@MainActor @Test func categoryEditingPersistsAndKeepsExistingJobDestinations() async throws {
    let suite = "NZBPortDownloader.CategoryTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var initial = UsenetSettings()
    initial.destination = root.appendingPathComponent("Downloads")
    initial.addsDownloadsPaused = true
    initial.sorting.movies.enabled = true
    defaults.set(try JSONEncoder().encode(initial), forKey: UsenetSettings.storageKey)
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    let movies = try #require(model.settings.standardCategories.first { $0.id == "movies" })
    let movieFolder = root.appendingPathComponent("Movie Folder")
    model.setFolder(movieFolder, for: movies)
    model.toggleFavorite(movies.id)

    #expect(model.renameCategory(movies, to: "Cinema"))
    #expect(model.settings.standardCategories.first { $0.id == movies.id }?.title == "Cinema")
    #expect(model.settings.folder(for: .movies) == movieFolder)
    #expect(model.settings.categoryFavorites.contains(movies.id))
    #expect(model.settings.categoryMappings["movies"] == movies.id)
    #expect(!model.renameCategory(movies, to: "Path/Separator"))

    #expect(model.addCategory("Documentaries"))
    let custom = try #require(model.settings.customCategories.first)
    #expect(!model.renameCategory(custom, to: "Cinema"))
    #expect(model.renameCategory(custom, to: "Documentary Films"))
    #expect(model.settings.customCategories.first?.name == "Documentary Films")
    #expect(model.settings.customCategories.first?.id == custom.id)

    func backup(_ settings: UsenetSettings) throws -> UsenetSettings {
        let saved = DownloaderSettingsBackup(settings: settings, defaults: defaults, launchAtLogin: false, watchedFolderPath: nil)
        return try DownloaderSettingsBackup.decode(saved.encoded()).usenet
    }
    #expect(try backup(model.settings).categories.map(\.title) == model.settings.categories.map(\.title))
    let xml = #"<nzb><file><segments><segment number="1">example@invalid</segment></segments></file></nzb>"#
    let nzb = root.appendingPathComponent("Sample.Movie.nzb")
    try Data(xml.utf8).write(to: nzb)
    model.add([nzb])
    if let intake = model.categorySelection, let renamed = model.settings.standardCategories.first(where: { $0.id == movies.id }) {
        model.selectCategory(renamed, for: intake)
    }
    await model.linkTask?.value
    let job = try #require(model.jobs.first)
    #expect(job.categoryName == "Cinema")
    #expect(job.destination == movieFolder)

    model.removeCategory(movies)
    #expect(!model.settings.categories.contains { $0.id == movies.id })
    #expect(model.settings.categoryMappings["movies"] == nil)
    #expect(!model.settings.sorting.movies.enabled)
    #expect(model.jobs.first?.destination == movieFolder)
    #expect(model.settings.displayCategory(for: job) == "Cinema")
    for remaining in model.settings.categories { model.removeCategory(remaining) }
    #expect(try backup(model.settings).categories.isEmpty)
    #expect(DirectDownloadsModel(defaults: defaults, directory: root).settings.categories.isEmpty)

    let standardNZB = root.appendingPathComponent("No Category.nzb")
    try Data(xml.replacingOccurrences(of: "example@invalid", with: "second@invalid").utf8).write(to: standardNZB)
    model.add([standardNZB])
    await model.linkTask?.value
    #expect(model.jobs.count == 2)
    #expect(model.jobs.last?.category == nil)
    #expect(model.jobs.last?.destination == initial.destination)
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

    downloads.setSetting(\.asksAboutMultipleFollowUpNZBs, to: false)
    #expect(!DirectDownloadsModel(defaults: defaults, directory: directory).settings.asksAboutMultipleFollowUpNZBs)
    var backup = DownloaderSettingsBackup(settings: downloads.settings, defaults: defaults,
                                          launchAtLogin: false, watchedFolderPath: nil,
                                          mobileAccess: access.configuration)
    let restored = try DownloaderSettingsBackup.decode(backup.encoded())
    #expect(restored.mobileAccess == configured)
    #expect(!restored.usenet.asksAboutMultipleFollowUpNZBs)

    var legacyBackup = try #require(JSONSerialization.jsonObject(with: backup.encoded()) as? [String: Any])
    var legacySettings = try #require(legacyBackup["usenet"] as? [String: Any])
    legacySettings.removeValue(forKey: "asksAboutMultipleFollowUpNZBs")
    legacyBackup["usenet"] = legacySettings
    let legacyData = try JSONSerialization.data(withJSONObject: legacyBackup)
    #expect(try DownloaderSettingsBackup.decode(legacyData).usenet.asksAboutMultipleFollowUpNZBs)
    #expect(!restored.preview(encrypted: false).contains(code))
    #expect(restored.preview(encrypted: false).contains("8766"))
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
    #expect(model.jobs.first?.effectiveProcessingMode == .standard)
    model.setProcessingMode(.downloadOnly, for: job.id)
    let current = try #require(try store.loadQueue().first)
    #expect(current.effectiveProcessingMode == .downloadOnly)
    let initialFiles = try await model.downloadManifest(for: job.id)
    #expect(initialFiles.files.first?.suggestedFilename == "first.rar")
    #expect(initialFiles.files.first?.declaredBytes == 100)
    try await model.continueDownload(current, with: NZBFile(data: Data(inner.utf8), filename: "film.nzb"))

    let next = try #require(model.jobs.first)
    #expect(model.jobs.count == 1)
    #expect(next.id != job.id && next.state == .queued && next.startsAutomatically == true)
    #expect(next.category == "movies" && next.destination == job.destination && next.priority == .high)
    #expect(next.followedNZBs == 1)
    #expect(next.effectiveProcessingMode == .downloadOnly)
    #expect(model.inspectedJob?.id == next.id)
    let nextFiles = try await model.downloadManifest(for: next.id)
    #expect(nextFiles.files.first?.suggestedFilename == "movie.mkv")
    #expect(nextFiles.files.first?.declaredBytes == 800)
    #expect(try store.manifestData(for: next.id) == Data(inner.utf8))
    #expect(try store.loadQueue().first?.id == next.id)
}

@MainActor @Test(arguments: ["one", "all", "automatic"]) func retryOfFailedWrapperContinuesWithTheChosenFollowUpNZBs(mode: String) async throws {
    let name = "NZBPortDownloader.FollowUpChoiceTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let store = DirectDownloadStore(root: root)
    var job = DirectDownloadJob(title: "Example", destination: root.appendingPathComponent("Movies"))
    job.category = "movies"
    job.state = .failed
    job.downloadDestination = root.appendingPathComponent("Downloads")
    job.usesDownloadWorkspace = true
    try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
    func manifest(_ name: String) -> Data {
        Data(#"<nzb><file><segments><segment number="1">"#.utf8)
            + Data("\(name)@example.invalid</segment></segments></file></nzb>".utf8)
    }
    try manifest("first").write(to: job.downloadOutput.appendingPathComponent("first.nzb"))
    try manifest("second").write(to: job.downloadOutput.appendingPathComponent("second.nzb"))
    try store.saveManifest(manifest("outer"), for: job)
    try store.saveQueue([job])

    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    let automatic = mode == "automatic"
    #expect(model.saveServer(UsenetServerProfile(host: "127.0.0.1", port: "1")))
    #expect(model.settings.asksAboutMultipleFollowUpNZBs)
    if automatic { model.setSetting(\.asksAboutMultipleFollowUpNZBs, to: false) }
    model.requestStart(job.id)
    let deadline = ContinuousClock.now + .seconds(2)
    while model.transfers[job.id] != nil, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    let all = mode != "one"
    model.setQueuePaused(true)
    if !automatic {
        let options = try #require(model.followNZBOptions[job.id])
        #expect(model.jobs.first?.state == .paused)
        #expect(!model.hasPausedDownloads)
        #expect(fm.fileExists(atPath: job.downloadOutput.path))
        let last = try #require(options.last)
        await model.chooseFollowNZBs(for: job.id, optionID: all ? nil : last.id)
    }
    let selected = model.jobs
    #expect(selected.map(\.title) == (all ? ["first", "second"] : ["Example"]))
    #expect(selected.allSatisfy { $0.id != job.id && $0.category == "movies" })
    if !automatic { #expect(selected.allSatisfy { $0.state == .queued }) }
    while !model.transfers.isEmpty, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.transfers.isEmpty)
    #expect(try selected.map { try store.manifestData(for: $0.id) }
        == (all ? [manifest("first"), manifest("second")] : [manifest("second")]))
    #expect(try store.loadQueue().map(\.id) == selected.map(\.id))
    #expect(model.followNZBOptions[job.id] == nil)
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

@MainActor @Test func fullResetClearsQueueHistoryAndCacheAndKeepsCompletedFiles() async throws {
    let suite = "NZBPortDownloader.FullResetTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let storeRoot = root.appendingPathComponent("AppData")
    let store = DirectDownloadStore(root: storeRoot)
    let target = root.appendingPathComponent("Downloads")
    var finished = DirectDownloadJob(title: "Completed", destination: target)
    finished.downloadDestination = target
    finished.usesDownloadWorkspace = true
    finished.publishedOutput = finished.downloadOutput
    finished.state = .finished
    var pending = DirectDownloadJob(title: "Unfinished", destination: target)
    pending.downloadDestination = target
    pending.usesDownloadWorkspace = true
    pending.state = .paused
    let completed = finished.downloadOutput.appendingPathComponent("Keep.mkv")
    let segments = finished.downloadOutput.deletingLastPathComponent().appendingPathComponent("Segmente")
    let unfinished = pending.downloadOutput.appendingPathComponent("Temp.part")
    let orphan = storeRoot.appendingPathComponent("SegmentCache/Orphan")
    for file in [completed, segments.appendingPathComponent("Segment"), unfinished, orphan] {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: file)
    }
    try store.saveQueue([finished, pending])
    let model = DirectDownloadsModel(defaults: defaults, directory: storeRoot)
    let history = DownloadHistoryController(root: storeRoot, defaults: defaults)
    history.recordTerminal(finished)
    #expect(history.entries.count == 1)

    #expect(await model.resetDownloadData())
    try history.clearHistory()
    #expect(model.jobs.isEmpty)
    #expect(model.canUseQueue && !model.isResetting)
    #expect(try store.loadQueue().isEmpty)
    #expect(history.entries.isEmpty)
    #expect(DownloadHistoryController(root: storeRoot, defaults: defaults).entries.isEmpty)
    #expect(FileManager.default.fileExists(atPath: completed.path))
    #expect(!FileManager.default.fileExists(atPath: segments.path))
    #expect(!FileManager.default.fileExists(atPath: unfinished.path))
    #expect(!FileManager.default.fileExists(atPath: orphan.path))
    #expect(await model.resetDownloadData())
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

@MainActor @Test func repeatingSetupKeepsSettingsAndResetKeepsTheQueue() throws {
    let name = "NZBPortDownloader.SetupResetTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? fm.removeItem(at: root)
    }
    let store = DirectDownloadStore(root: root)
    let job = DirectDownloadJob(title: "Example", destination: root.appendingPathComponent("Downloads"))
    let manifest = Data(#"<nzb><file><segments><segment number="1">example@invalid</segment></segments></file></nzb>"#.utf8)
    try store.saveManifest(manifest, for: job)
    try store.saveQueue([job])

    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    let access = MobileDownloadsAccess(defaults: defaults)
    let config = MobileDownloadsAccess.Configuration(enabled: false, port: 8766,
                                                     accessCode: String(repeating: "a", count: 32))
    access.restoreConfiguration(config, downloads: model)
    try #require(model.saveServer(.init(host: "server.invalid", username: "fixture", password: "example")))
    model.finishOnboarding()
    model.restartOnboarding()
    #expect(model.showsOnboarding)
    #expect(model.settings.servers.first?.password == "example")
    #expect(access.configuration == config)
    #expect(!DirectDownloadsModel(defaults: defaults, directory: root).showsOnboarding)

    let reset = DownloaderSettingsBackup.standard()
    try #require(model.applySettings(reset.usenet))
    access.restoreConfiguration(reset.mobileAccess, downloads: model)
    model.restartOnboarding(resetCompletion: true)
    #expect(model.showsOnboarding && !model.hasCompletedOnboarding)
    #expect(model.settings.servers.isEmpty && access.code.isEmpty)
    #expect(access.port == MobileDownloadsAccess.defaultPort)
    #expect(model.jobs.map(\.id) == [job.id])
    #expect(try store.manifestData(for: job.id) == manifest)
    let reopened = DirectDownloadsModel(defaults: defaults, directory: root)
    #expect(reopened.showsOnboarding && reopened.settings.servers.isEmpty)
    #expect(MobileDownloadsAccess(defaults: defaults).code.isEmpty)
}

@MainActor @Test func pastedPostIsQueuedPausedAndCanBeRenamedBeforePublishing() async throws {
    let suite = "NZBPortDownloader.PastedPost.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? fm.removeItem(at: root)
    }
    var settings = UsenetSettings()
    settings.destination = root.appendingPathComponent("Downloads")
    settings.addsDownloadsPaused = false
    defaults.set(try JSONEncoder().encode(settings), forKey: UsenetSettings.storageKey)
    let store = DirectDownloadStore(root: root)
    let data = Data(#"<nzb><file><segments><segment number="1">post@example.invalid</segment></segments></file></nzb>"#.utf8)
    let model = DirectDownloadsModel(defaults: defaults, directory: root) { link in
        #expect(link.groups == ["alt.binaries.first", "alt.binaries.second"])
        #expect(link.header == "hidden+identifier")
        #expect(link.password == "test+pass&word:2024")
        return try NZBExport.file(data: data, title: link.title, password: link.password)
    }
    model.addClipboardText("""
        **Group**: alt.binaries.first, alt.binaries.second
        **Header**: hidden+identifier

        **Passwort**: test+pass&word:2024
        """)
    await model.linkTask?.value
    let job = try #require(model.jobs.first)
    #expect(model.categorySelection == nil)
    #expect(job.state == .paused && job.title == "hidden+identifier")
    #expect(job.category == nil)

    try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
    let originalFile = job.downloadOutput.appendingPathComponent("hidden.mkv")
    try Data("fixture".utf8).write(to: originalFile)
    #expect(model.renameDownload(job.id, to: " Example Movie.2024.1080p "))
    #expect(model.changeDestination(of: job.id, to: model.settings.visibleCategories.first { $0.id == "movies" }))
    let renamed = try #require(DirectDownloadsModel(defaults: defaults, directory: root).jobs.first)
    #expect(renamed.title == "Example Movie.2024.1080p")
    #expect(renamed.downloadOutput == job.downloadOutput)
    #expect(fm.fileExists(atPath: originalFile.path))

    let output = try await DirectDownloadEngine(store: store).finish(renamed, using: root.appendingPathComponent("unused"))
    guard case .files(let target) = output else { Issue.record("Expected finished files"); return }
    #expect(target.lastPathComponent == "Example Movie")
    #expect(fm.fileExists(atPath: target.appendingPathComponent("Example Movie.mkv").path))
}

@Test func postDetailsAcceptAnOptionalReleaseNameAndRejectMissingFields() throws {
    let link = try NZBLink(postDetails: """
        HIDE: OFF
        Gruppe: alt.binaries.test
        Betreff: example
        Release: Example.S01E02.WEB+DL
        """)
    #expect(link.title == "Example.S01E02.WEB+DL")
    #expect(link.password == nil)
    #expect(throws: RelayError.self) { try NZBLink(postDetails: "Group: alt.binaries.test") }
    #expect(throws: RelayError.self) { try NZBLink(postDetails: "Group: alt.binaries.test\nHeader: a\nHeader: b") }
}


@Test(arguments: [false, true])
func postDetailsRecognizeASeparateFilenameField(_ explicitPassword: Bool) throws {
    let passwordField = explicitPassword ? "Password\nexplicit-value" : ""
    let link = try NZBLink(postDetails: """
        Group(s)
        a.b.fixture | a.b.test
        Header
        search-for-this
        » Fill search form
        \(passwordField)
        Dateiname für SABnzbd und Newsleecher
        Example / Longer Title.2024.1080p{{name-value}}.nzb
        """)
    #expect(link.groups == ["a.b.fixture", "a.b.test"])
    #expect(link.header == "search-for-this")
    #expect(link.title == "Example / Longer Title.2024.1080p")
    #expect(link.password == (explicitPassword ? "explicit-value" : "name-value"))
}

@Test(arguments: [nil, false, true] as [Bool?])
func directSearchMigratesBuild94SettingsAndPersistsItsPosition(_ legacyEnabled: Bool?) throws {
    var legacy: [String: Any] = ["preferences": ["order": ["NZBKing", "NZBIndex"], "disabled": ["NZBIndex"]]]
    legacy["directSearchEnabled"] = legacyEnabled
    var indexers = try JSONDecoder().decode(DirectIndexerSettings.self,
                                            from: JSONSerialization.data(withJSONObject: legacy))
    // "NZBKing" was removed; saved settings and backups that name it still load.
    #expect(indexers.preferences.order.first == .nzbIndex)
    #expect(indexers.preferences.order.last == .directSearch)
    #expect(indexers.preferences.disabled.contains(.directSearch) == (legacyEnabled != true))
    #expect(indexers.preferences.disabled.contains(.nzbIndex))
    indexers.preferences.move(.directSearch, by: -1)
    indexers.preferences.setEnabled(true, for: .directSearch)
    indexers.configureForOnboarding([.binSearch], keepingSavedCredentials: indexers)
    #expect(!indexers.preferences.disabled.contains(.directSearch))
    let saved = try JSONEncoder().encode(indexers)
    #expect(try JSONDecoder().decode(DirectIndexerSettings.self, from: saved) == indexers)
}

@MainActor @Test func enabledDirectSearchExplainsMissingInputOrServer() async throws {
    let suite = "NZBPortDownloader.DirectSearchTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    var indexers = model.settings.indexers
    for indexer in indexers.preferences.order {
        indexers.preferences.setEnabled(indexer == .directSearch, for: indexer)
    }
    try #require(model.saveIndexers(indexers))

    let invalidDate = try NZBLink(postDetails: "Group: a.b.fixture\nHeader: fixture\nDate: 31.11.2026")
    let missingGroup = try NZBLink("nzblnk:?h=fixture&d=04.12.2026")
    let needsServer = try NZBLink(postDetails: "Group: a.b.fixture\nHeader: fixture")
    let cases: [(NZBLink, RelayError)] = [
        (invalidDate, .message("The upload date is invalid. Use DD.MM.YYYY or a 10-digit Unix timestamp.")),
        (missingGroup, .message("Direct search requires a valid newsgroup.")),
        (needsServer, .message("Enable at least one Usenet server."))
    ]
    for (link, expected) in cases {
        do {
            try await model.importFromMobile(.link(link), categoryID: "default")
            Issue.record("The request should have been rejected before attempting to connect.")
        } catch {
            #expect(error.localizedDescription == expected.localizedDescription)
        }
    }
    #expect(model.jobs.isEmpty)
}

@MainActor @Test func tooltipsAndAvailabilityPreferencesSurviveBackupAndDefaultCorrectly() throws {
    let suite = "NZBPortDownloader.InterfacePreferences.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    #expect(AppTooltips.isEnabled(in: defaults))
    var settings = UsenetSettings()
    #expect(!settings.checksAvailabilityBeforeDownload)
    settings.checksAvailabilityBeforeDownload = true
    defaults.set(false, forKey: AppTooltips.preferenceKey)
    let backup = DownloaderSettingsBackup(settings: settings, defaults: defaults, launchAtLogin: false,
                                          watchedFolderPath: nil)
    let restored = try DownloaderSettingsBackup.decode(backup.encoded())
    #expect(restored.usenet.checksAvailabilityBeforeDownload)
    defaults.removeObject(forKey: AppTooltips.preferenceKey)
    restored.writePreferences(to: defaults)
    #expect(!AppTooltips.isEnabled(in: defaults))

    var old = restored
    old.showsTooltips = nil
    try DownloaderSettingsBackup.decode(old.encoded()).writePreferences(to: defaults)
    #expect(!AppTooltips.isEnabled(in: defaults))
    DownloaderSettingsBackup.standard().writePreferences(to: defaults)
    #expect(AppTooltips.isEnabled(in: defaults))
}

@MainActor @Test func mediaVariantsCompareWithRestoredQueueAndHistoryAndAllowTheFirstCorrection() async throws {
    let name = "NZBPortDownloader.MediaDuplicates.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }
    let store = DirectDownloadStore(root: root)
    let originalEpisode = "Fixture.Show.S02E02.German.1080p.WEB.H264"
    var saved = DirectDownloadJob(title: originalEpisode, destination: root)
    saved.state = .paused
    try store.saveQueue([saved])

    let originalMovie = "Fixture.Movie.2025.720p.WEB.H264"
    let history = DownloadHistoryController(root: root, defaults: defaults)
    var completed = DirectDownloadJob(title: originalMovie, destination: root)
    completed.searchTitle = originalMovie
    completed.rename(to: "My movie")
    completed.state = .finished
    history.recordTerminal(completed)
    let reloadedHistory = DownloadHistoryController(root: root, defaults: defaults)
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    model.completedReleaseTitles = { reloadedHistory.completedReleaseTitles }
    #expect(model.settings.allowsCorrectedReleases)
    model.setSetting(\.addsDownloadsPaused, to: true)

    func source(_ title: String, _ id: String) throws -> DirectIntake.Source {
        let xml = "<nzb><file><segments><segment number='1'>\(id)@example.invalid</segment></segments></file></nzb>"
        return .file(try NZBFile(data: Data(xml.utf8), filename: title + ".nzb"))
    }
    func conflict(_ source: DirectIntake.Source) async throws -> String? {
        do {
            try await model.importFromMobile(source, categoryID: "default")
            return nil
        } catch DirectDownloadsModel.MobileImportProblem.duplicate(.mediaVariant(let title)) {
            return title
        }
    }

    let variant = try source("Fixture.Show.S02E02.German.4K.WEB.H265", "variant")
    #expect(try await conflict(variant) == originalEpisode)
    try await model.importFromMobile(variant, categoryID: "default", allowDuplicate: true)
    #expect(try await conflict(source("Fixture.Show.S02E03.German.720p.WEB.H264", "other-episode")) == nil)
    #expect(try await conflict(source("Fixture.Movie.2025.2160p.WEB.H265", "movie")) == originalMovie)

    let repack = try source("Fixture.Show.S02E02.German.REPACK.720p.WEB.H264", "repack")
    #expect(try await conflict(repack) == nil)
    let proper = try source("Fixture.Show.S02E02.German.PROPER.1080p.WEB.H264", "proper")
    #expect(try await conflict(proper) == "Fixture.Show.S02E02.German.REPACK.720p.WEB.H264")

    model.setSetting(\.allowsCorrectedReleases, to: false)
    let correctedMovie = try source("Fixture.Movie.2025.REPACK.2160p.WEB.H265", "corrected-movie")
    #expect(try await conflict(correctedMovie) == originalMovie)
    let backup = DownloaderSettingsBackup(settings: model.settings, defaults: defaults,
                                          launchAtLogin: false, watchedFolderPath: nil)
    #expect(try !DownloaderSettingsBackup.decode(backup.encoded()).usenet.allowsCorrectedReleases)

    try reloadedHistory.clearHistory()
    #expect(try await conflict(correctedMovie) == nil)
}

@MainActor @Test func downloadLinkDraftValidatesAndSubmitsOnlyOnce() async throws {
    let name = "NZBPortDownloader.LinkDraftTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }
    let model = DirectDownloadsModel(defaults: defaults, directory: root) { link in
        let nzb = Data(#"<nzb><file><segments><segment number="1">fixture@example.invalid</segment></segments></file></nzb>"#.utf8)
        return try NZBFile(data: nzb, filename: "\(link.title).nzb")
    }
    model.setSetting(\.addsDownloadsPaused, to: true)
    model.setSetting(\.automaticallyCategorizes, to: false)

    #expect(await model.submitLinkDraft("not an NZBlnk") == false)
    #expect(model.notice?.isError == true)
    #expect(model.categorySelection == nil)

    let valid = "nzblnk:?h=fixture&t=Example"
    #expect(model.categorySelection == nil)
    #expect(model.jobs.isEmpty)
    #expect(await model.submitLinkDraft(valid))
    let intake = try #require(model.categorySelection)
    #expect(await model.submitLinkDraft("") == false)
    #expect(model.categorySelection?.id == intake.id)
    #expect(model.pendingIntakes.isEmpty)
    model.selectStandardFolder(for: intake)
    await model.linkTask?.value
    #expect(model.jobs.map(\.title) == ["Example"])
    #expect(model.jobs.first?.state == .paused)
    #expect(defaults.dictionaryRepresentation().values.compactMap { $0 as? String }.contains(valid) == false)
}

@MainActor @Test func downloadLinkDraftImportsAnHTTPSNZBOnlyOnceWhileFetching() async throws {
    let name = "NZBPortDownloader.DirectURLTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }
    let input = "https://files.example.invalid/getnzb/fixture?r=example-token"
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    model.downloadNZB = { url in
        #expect(url.absoluteString == input)
        try await Task.sleep(for: .milliseconds(50))
        let nzb = Data(#"<nzb><file><segments><segment number="1">fixture@example.invalid</segment></segments></file></nzb>"#.utf8)
        return try NZBFile(data: nzb, filename: "Example.nzb")
    }
    model.setSetting(\.addsDownloadsPaused, to: true)
    model.setSetting(\.automaticallyCategorizes, to: false)
    let first = Task { await model.submitLinkDraft(input) }
    for _ in 0..<20 where !model.importingDirectNZB { try await Task.sleep(for: .milliseconds(2)) }
    try #require(model.importingDirectNZB)
    #expect(await model.submitLinkDraft(input) == false)
    #expect(await first.value)
    #expect(model.pendingIntakes.isEmpty)
    let intake = try #require(model.categorySelection)
    model.selectStandardFolder(for: intake)
    await model.linkTask?.value
    #expect(model.jobs.map(\.title) == ["Example"])
}

@Test func speedLimitAppliesOnlyBelowFullAndSurvivesSaving() throws {
    var settings = try JSONDecoder().decode(UsenetSettings.self, from: Data("{}".utf8))
    #expect(settings.speedLimitPercent == 100 && settings.speedLimitBytesPerSecond == nil)
    settings.speedLimitPercent = 50
    #expect(settings.speedLimitBytesPerSecond == nil)
    settings.lineSpeed = 12
    let saved = try JSONDecoder().decode(UsenetSettings.self, from: JSONEncoder().encode(settings))
    #expect(saved.speedLimitBytesPerSecond == 6_000_000)
}
