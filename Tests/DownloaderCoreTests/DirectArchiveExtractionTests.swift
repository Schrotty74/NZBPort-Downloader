import Foundation
import Testing
@testable import DownloaderCore

@Test(arguments: [false, true])
func publishingFlattensIndividualEpisodeFoldersInSeriesPack(_ customSorting: Bool) async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let category = root.appendingPathComponent("Series")
    let series = category.appendingPathComponent("Example Show")
    try fm.createDirectory(at: series, withIntermediateDirectories: true)
    let previous = series.appendingPathComponent("Example Show - S06E02 -.mkv")
    try Data("previous".utf8).write(to: previous)
    var job = DirectDownloadJob(title: "Example.Show.S06E03-05.2160p", destination: category)
    job.category = "series"
    job.downloadDestination = root.appendingPathComponent("downloads")
    job.usesDownloadWorkspace = true
    let pack = job.downloadOutput.appendingPathComponent(job.title)
    for episode in ["03", "04", "05"] {
        let name = "Example.Show.S06E\(episode).German.2160p"
        let folder = pack.appendingPathComponent(name)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(episode.utf8).write(to: folder.appendingPathComponent(name + ".mkv"))
        if episode == "04" { try Data("subtitles".utf8).write(to: folder.appendingPathComponent(name + ".srt")) }
    }

    var sorting = DownloadSorting()
    sorting.series.enabled = customSorting
    sorting.series.template = "%title/Staffel %0s/%title S%0sE%0e.%ext"
    let result = try await DirectArchiveExtraction.finish(
        job, archives: [], tool: root.appendingPathComponent("unused"), password: nil, sorting: sorting
    )
    guard case .files(let output) = result else { Issue.record("Expected episode files"); return }
    let expected = customSorting ? series.appendingPathComponent("Staffel 06") : series
    #expect(output.resolvingSymlinksInPath().path == expected.resolvingSymlinksInPath().path)
    func stem(_ episode: String) -> String {
        customSorting ? "Example Show S06E\(episode)" : "Example Show - S06E\(episode) -"
    }
    var names = Set([stem("04") + ".srt"])
    if !customSorting { names.insert(previous.lastPathComponent) }
    for episode in ["03", "04", "05"] {
        let name = stem(episode) + ".mkv"
        names.insert(name)
        #expect(try Data(contentsOf: output.appendingPathComponent(name)) == Data(episode.utf8))
    }
    #expect(try Set(fm.contentsOfDirectory(atPath: output.path)) == names)
    #expect(try Data(contentsOf: previous) == Data("previous".utf8))
}

@Test func publishingReusesExistingSeriesFolderAndProtectsFiles() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let category = root.appendingPathComponent("Serien")
    let existing = category.appendingPathComponent("Sample - Show")
    try fm.createDirectory(at: existing, withIntermediateDirectories: true)
    var job = DirectDownloadJob(title: "Sample.Show.S02E10.1080p", destination: category)
    job.category = "series"
    job.downloadDestination = root.appendingPathComponent("Standardordner")
    job.usesDownloadWorkspace = true
    let wrapper = job.downloadOutput.appendingPathComponent(job.title)
    try fm.createDirectory(at: wrapper, withIntermediateDirectories: true)
    let raw = wrapper.appendingPathComponent("sample.show.s02e10.german.dl.1080p.mkv")
    let par = job.downloadOutput.appendingPathComponent("episode.par2")
    let older = existing.appendingPathComponent("previous.mkv")
    try Data("new".utf8).write(to: raw)
    try Data("info".utf8).write(to: raw.deletingPathExtension().appendingPathExtension("nfo"))
    try Data("recovery".utf8).write(to: par)
    try Data("older".utf8).write(to: older)
    let unusedTool = root.appendingPathComponent("unused")
    let result = try await DirectArchiveExtraction.finish(job, archives: [], tool: unusedTool, password: nil, keepNFO: true)
    guard case .files(let output) = result else { Issue.record("Expected media files"); return }
    #expect(output.resolvingSymlinksInPath().path == existing.resolvingSymlinksInPath().path)
    let episode = output.appendingPathComponent("Sample - Show - S02E10 -.mkv")
    let publishedNames = try Set(fm.contentsOfDirectory(atPath: output.path))
    #expect(publishedNames == ["previous.mkv", "Sample - Show - S02E10 -.mkv", "Sample - Show - S02E10 -.nfo"])
    #expect(try Data(contentsOf: episode) == Data("new".utf8))
    #expect(fm.fileExists(atPath: par.path))

    try Data("different".utf8).write(to: raw)
    await #expect(throws: RelayError.self) {
        try await DirectArchiveExtraction.finish(job, archives: [], tool: unusedTool, password: nil)
    }
    #expect(try Data(contentsOf: episode) == Data("new".utf8))
    let store = DirectDownloadStore(root: root.appendingPathComponent("Cache"))
    #expect(throws: RelayError.self) { try store.removeRawFiles(for: job) }
    #expect(fm.fileExists(atPath: par.path))
    job.publishedOutput = output
    job.state = .finished
    try store.saveQueue([job])
    let savedWorkspace = try #require(job.downloadWorkspace)
    try Data("Finder".utf8).write(to: savedWorkspace.appendingPathComponent(".DS_Store"))
    try store.removeRawFiles(for: job)
    try store.removeRawFiles(for: job)
    let workspace = try #require(job.downloadWorkspace)
    #expect(!fm.fileExists(atPath: workspace.path))
    #expect(try Data(contentsOf: episode) == Data("new".utf8))
}

@Test func derivesMissingSeriesFolderAndSelectsFirstArchiveVolume() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    var job = DirectDownloadJob(title: "Sample.Show.S02.Complete", destination: root)
    job.category = "series"
    #expect(try DirectArchiveExtraction.finishedFolder(for: job).lastPathComponent == "Sample Show")
    for name in ["show.part01.rar", "show.part02.rar", "additional.zip", "show.par2"] {
        try Data().write(to: root.appendingPathComponent(name))
    }
    #expect(try DirectArchiveExtraction.entryArchives(in: root).map(\.lastPathComponent)
            == ["additional.zip", "show.part01.rar"])
}

@Test func publishingNamesMoviesAndKeepsAnIdentifiedEpisodeTitle() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    for (release, category, expected) in [
        ("Example.Film.2024.German.1080p", "movies", "Example Film.mkv"),
        ("Fixture.Film.1995.4K.Remastered.German.DL.1 080p.DV.HDR.UHDBD", "movies", "Fixture Film.mkv"),
        ("Example.Show.S01E02.The.Title.German.1080p", "series", "Example Show - S01E02 - The Title.mkv")
    ] {
        var job = DirectDownloadJob(title: release, destination: root.appendingPathComponent(category))
        job.category = category
        job.downloadDestination = root.appendingPathComponent("Standardordner")
        job.usesDownloadWorkspace = true
        try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
        try Data("video".utf8).write(to: job.downloadOutput.appendingPathComponent("video.mkv"))
        try Data("metadata".utf8).write(to: job.downloadOutput.appendingPathComponent("video.NFO"))
        let result = try await DirectArchiveExtraction.finish(
            job, archives: [], tool: root.appendingPathComponent("unused"), password: nil
        )
        guard case .files(let output) = result else { Issue.record("Expected media files"); return }
        #expect(try fm.contentsOfDirectory(atPath: output.path) == [expected])
    }
}

@Test func publicationCopiesOnlyFilesMissingFromAnExistingDestination() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let staging = root.appendingPathComponent("local")
    let target = root.appendingPathComponent("target")
    let transfer = root.appendingPathComponent("transfer")
    for folder in [staging, target, transfer] {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let old = Data("same".utf8)
    let new = Data("new".utf8)
    try old.write(to: target.appendingPathComponent("episode 1.mkv"))
    try old.write(to: staging.appendingPathComponent("episode 1.mkv"))
    try new.write(to: staging.appendingPathComponent("episode 2.mkv"))
    let plan = try DirectArchiveExtraction.publicationPlan(staging, at: target)
    #expect(plan.map { $0.target.lastPathComponent } == ["episode 2.mkv"])
    try DirectArchiveExtraction.applyPublication(plan, via: transfer)
    #expect(try Data(contentsOf: target.appendingPathComponent("episode 1.mkv")) == old)
    #expect(try Data(contentsOf: target.appendingPathComponent("episode 2.mkv")) == new)
    #expect(try Data(contentsOf: staging.appendingPathComponent("episode 2.mkv")) == new)

    try Data("diff".utf8).write(to: staging.appendingPathComponent("episode 1.mkv"))
    #expect(throws: RelayError.self) {
        try DirectArchiveExtraction.publicationPlan(staging, at: target)
    }
}

@Test func rawNZBIsFollowedWithoutPublishingItInTheFilmFolder() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    var job = DirectDownloadJob(title: "Example.Film.2024.UHDBD", destination: root.appendingPathComponent("Movies"))
    job.category = "movies"
    job.downloadDestination = root.appendingPathComponent("Downloads")
    job.usesDownloadWorkspace = true
    try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
    let inner = #"<nzb><file><segments><segment number="1">film@example.invalid</segment></segments></file></nzb>"#
    let outer = #"<nzb><head><meta type="password">archive</meta></head><file><segments><segment number="1">outer@example.invalid</segment></segments></file></nzb>"#
    let file = job.downloadOutput.appendingPathComponent("payload.nzb")
    try Data(inner.utf8).write(to: file)
    let store = DirectDownloadStore(root: root.appendingPathComponent("Cache"))
    try store.saveManifest(Data(outer.utf8), for: job)
    let engine = DirectDownloadEngine(store: store)
    let result = try await engine.finish(job, using: root.appendingPathComponent("unused"))
    guard case .followNZB(let next) = result else { Issue.record("Expected to follow the nested NZB"); return }
    let manifest = try DirectNZB(data: next.data)
    #expect(manifest.files.first?.segments.first?.messageID == "film@example.invalid")
    #expect(manifest.archivePassword == "archive")
    #expect(!fm.fileExists(atPath: job.destination.path))
    #expect(fm.fileExists(atPath: file.path))
}

@Test func multipleFollowUpNZBsOfferNamedChoicesAndPreservePasswords() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    var job = DirectDownloadJob(title: "Example", destination: root.appendingPathComponent("Movies"))
    job.downloadDestination = root.appendingPathComponent("Downloads")
    job.usesDownloadWorkspace = true
    try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
    let outer = #"<nzb><head><meta type="password">archive</meta></head><file><segments><segment number="1">outer@example.invalid</segment></segments></file></nzb>"#
    let first = #"<nzb><file><segments><segment number="1">first@example.invalid</segment></segments></file></nzb>"#
    let second = #"<nzb><head><meta type="password">own</meta></head><file><segments><segment number="1">second@example.invalid</segment></segments></file></nzb>"#
    let firstURL = job.downloadOutput.appendingPathComponent("Part 2.nzb")
    try Data(first.utf8).write(to: firstURL)
    try Data(second.utf8).write(to: job.downloadOutput.appendingPathComponent("Part 10.NZB"))
    try Data("invalid".utf8).write(to: job.downloadOutput.appendingPathComponent("Broken.nzb"))
    let store = DirectDownloadStore(root: root.appendingPathComponent("Cache"))
    try store.saveManifest(Data(outer.utf8), for: job)
    let engine = DirectDownloadEngine(store: store)

    let result = try await engine.finish(job, using: root.appendingPathComponent("unused"))
    guard case .chooseFollowNZB(let options) = result else {
        Issue.record("Expected to choose a follow-up NZB")
        return
    }
    #expect(options.map(\.name) == ["Part 2.nzb", "Part 10.NZB"])
    let manifests = try options.map { try DirectNZB(data: $0.file.data) }
    #expect(manifests.map(\.archivePassword) == ["archive", "own"])
    #expect(manifests.map { $0.files.first?.segments.first?.messageID }
        == ["first@example.invalid", "second@example.invalid"])
    #expect(fm.fileExists(atPath: firstURL.path))
    #expect(!fm.fileExists(atPath: job.destination.path))
}

@Test func explicitlyChosenDirectoryGetsFileWithItsMediaTitle() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let target = root.appendingPathComponent("Chosen Folder")
    var job = DirectDownloadJob(title: "Example.Film.2024.UHDBD", destination: target)
    job.category = "movies"
    job.usesExactDestination = true
    job.downloadDestination = root.appendingPathComponent("Downloads")
    try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
    try Data("video".utf8).write(to: job.downloadOutput.appendingPathComponent("raw.mkv"))
    let result = try await DirectArchiveExtraction.finish(
        job, archives: [], tool: root.appendingPathComponent("unused"), password: nil
    )
    guard case .files(let output) = result else { Issue.record("Expected media files"); return }
    #expect(output == target)
    #expect(try fm.contentsOfDirectory(atPath: target.path) == ["Example Film.mkv"])
}

@Test func seriesReleaseYearPrefersTheExistingSeriesFolderWithoutTheYear() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let canonical = root.appendingPathComponent("Yellowjackets", isDirectory: true)
    let yearFolder = root.appendingPathComponent("Yellowjackets 2021", isDirectory: true)
    try fm.createDirectory(at: yearFolder, withIntermediateDirectories: true)
    var job = DirectDownloadJob(title: "Yellowjackets.2021.S04E02.German.2160p.WEB", destination: root)
    job.category = "series"
    #expect(try DirectArchiveExtraction.finishedFolder(for: job).lastPathComponent == "Yellowjackets 2021")
    try fm.createDirectory(at: canonical, withIntermediateDirectories: false)
    #expect(try DirectArchiveExtraction.finishedFolder(for: job).lastPathComponent == "Yellowjackets")

    var numericTitle = DirectDownloadJob(title: "Blade.Runner.2099.S01E02.WEB", destination: root)
    numericTitle.category = "series"
    try fm.createDirectory(at: root.appendingPathComponent("Blade Runner"), withIntermediateDirectories: false)
    #expect(try DirectArchiveExtraction.finishedFolder(for: numericTitle).lastPathComponent == "Blade Runner 2099")
}

@Test func seriesFoldersMatchExpandedCreditsOnlyWhenTheYearAndTitleSuffixAreExact() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let expandedTitle = "Carl.Hiaasens.Bad.Monkey.2024.S02E01.German.WEB"
    var firstEpisode = DirectDownloadJob(
        title: expandedTitle,
        destination: root
    )
    firstEpisode.category = "series"
    let expandedFolder = try DirectArchiveExtraction.finishedFolder(for: firstEpisode)
    #expect(expandedFolder.lastPathComponent == "Carl Hiaasens Bad Monkey 2024")
    try fm.createDirectory(at: expandedFolder, withIntermediateDirectories: true)

    var secondEpisode = DirectDownloadJob(title: "Bad.Monkey.2024.S02E02.German.WEB", destination: root)
    secondEpisode.category = "series"
    let secondFolder = try DirectArchiveExtraction.finishedFolder(for: secondEpisode)
    #expect(secondFolder.resolvingSymlinksInPath().path == expandedFolder.resolvingSymlinksInPath().path)

    let reverseRoot = root.appendingPathComponent("reverse", isDirectory: true)
    let reverseExisting = reverseRoot.appendingPathComponent("Carl Hiaasens Bad Monkey 2024", isDirectory: true)
    try fm.createDirectory(at: reverseExisting, withIntermediateDirectories: true)
    var shortFirst = DirectDownloadJob(
        title: "Bad.Monkey.2024.S02E02.German.WEB",
        destination: reverseRoot
    )
    shortFirst.category = "series"
    let shortFolder = try DirectArchiveExtraction.finishedFolder(for: shortFirst)
    #expect(shortFolder.resolvingSymlinksInPath().path == reverseExisting.resolvingSymlinksInPath().path)

    let unrelatedRoot = root.appendingPathComponent("unrelated", isDirectory: true)
    let unrelatedExisting = unrelatedRoot.appendingPathComponent("Bad Monkey 2024", isDirectory: true)
    try fm.createDirectory(at: unrelatedExisting, withIntermediateDirectories: true)
    var oneWordPrefix = DirectDownloadJob(
        title: "The.Bad.Monkey.2024.S02E01.WEB",
        destination: unrelatedRoot
    )
    oneWordPrefix.category = "series"
    #expect(try DirectArchiveExtraction.finishedFolder(for: oneWordPrefix).lastPathComponent == "The Bad Monkey 2024")
}

@Test func directUnpackRecognizesOneConsecutiveRARVolumeSet() throws {
    func plan(_ filenames: [String]) throws -> [String] {
        let files = filenames.enumerated().map { index, name in
            "<file subject='&quot;\(name)&quot;'><segments><segment number='1'>article\(index)@invalid</segment></segments></file>"
        }
        let manifest = try DirectNZB(data: Data(("<nzb>" + files.joined() + "</nzb>").utf8))
        return DirectRARExtraction.plan(for: manifest).map(\.filename)
    }

    #expect(try plan(["sample.part02.rar", "sample.par2", "sample.part01.rar"]) == ["sample.part01.rar", "sample.part02.rar"])
    #expect(try plan(["sample.r00", "sample.rar"]) == ["sample.rar", "sample.r00"])
    #expect(try plan(["sample.part01.rar", "sample.part03.rar"]).isEmpty)
    #expect(try plan(["sample.part01.rar", "other.part02.rar"]).isEmpty)
    #expect(try plan(["sample.part01.rar", "sample.part01.rar", "sample.part02.rar"]).isEmpty)
}

@Test func extensionListsFilterStandardOutputAndKeepTheRawFiles() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let extensions = DownloadExtensionFilter.parse(" .Sfv, txt ; .sfv ")
    #expect(extensions == ["sfv", "txt"])
    for mode in [DownloadExtensionFilter.Mode.blockList, .allowList] {
        let job = DirectDownloadJob(title: mode.rawValue, destination: root)
        try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
        for name in ["Setup-1.BIN", "checksum.SFV", "readme.txt"] {
            try Data(name.utf8).write(to: job.downloadOutput.appendingPathComponent(name))
        }
        let filter = DownloadExtensionFilter(mode: mode, blockedExtensions: extensions, allowedExtensions: ["bin", "sfv"])
        let result = try await DirectArchiveExtraction.finish(
            job, archives: [], tool: root.appendingPathComponent("unused"), password: nil, extensionFilter: filter
        )
        guard case .files(let target) = result else { Issue.record("Expected filtered files"); return }
        let expected = mode == .blockList ? ["Setup-1.BIN"] : ["Setup-1.BIN", "checksum.SFV"]
        #expect(try fm.contentsOfDirectory(atPath: target.path).sorted() == expected)
        #expect(try fm.contentsOfDirectory(atPath: job.downloadOutput.path).count == 3)
    }
}

@Test(arguments: [DownloadExtensionFilter.Mode.blockList, .allowList, .off])
func legacyExtensionFilterKeepsItsModeAndMigratesItsList(_ mode: DownloadExtensionFilter.Mode) throws {
    let old = Data("""
    {"mode":"\(mode.rawValue)","extensions":["jpg","png"],"unwanted":["*.tmp"]}
    """.utf8)
    let migrated = try JSONDecoder().decode(DownloadExtensionFilter.self, from: old)
    #expect(migrated.mode == mode)
    #expect(migrated.blockedExtensions == (mode == .allowList ? [] : ["jpg", "png"]))
    #expect(migrated.allowedExtensions == (mode == .allowList ? ["jpg", "png"] : []))
    #expect(migrated.unwanted == ["*.tmp"])
    #expect(migrated.isValid)
    let encoded = try JSONEncoder().encode(migrated)
    #expect(try JSONDecoder().decode(DownloadExtensionFilter.self, from: encoded) == migrated)
}

@Test func downloadOnlyKeepsArchivesAndNamesWithoutUsingAnExtractor() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    var job = DirectDownloadJob(title: "Example.Film.2024", destination: root)
    job.category = "movies"
    job.processingMode = .downloadOnly
    try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
    let names = ["setup-1.bin", "Game.part1.RAR", "Game.part2.RAR", "Game.par2"]
    for name in names { try Data(name.utf8).write(to: job.downloadOutput.appendingPathComponent(name)) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("Queue"))
    try store.saveManifest(Data(#"<nzb><file><segments><segment number="1">wrapper@example.invalid</segment></segments></file></nzb>"#.utf8), for: job)
    let filter = DownloadExtensionFilter(mode: .allowList, extensions: ["mkv"])
    let result = try await DirectDownloadEngine(store: store).finish(
        job, using: root.appendingPathComponent("unused"), extensionFilter: filter
    )
    guard case .files(let target) = result else { Issue.record("Expected the original files"); return }
    #expect(target.path != job.downloadOutput.path)
    #expect(try fm.contentsOfDirectory(atPath: target.path).sorted() == names.sorted())
    for name in names {
        #expect(try Data(contentsOf: target.appendingPathComponent(name)) == Data(name.utf8))
    }
}

@Test func unwantedFilePatternsMatchExtensionsNamesAndRelativePaths() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let job = DirectDownloadJob(title: "Example", destination: root)
    let names = ["setup.bin", "release.SFV", "THUMBS.DB", "data.tmp", "images/cover.jpg", "docs/manual.jpg", "docs/test.jpg"]
    for name in names {
        let file = job.downloadOutput.appendingPathComponent(name)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(name.utf8).write(to: file)
    }
    let filter = DownloadExtensionFilter(unwanted: DownloadExtensionFilter.parseUnwanted("sfv, thumbs.db, *.tmp, images/*, */test.jpg"))
    let result = try await DirectArchiveExtraction.finish(
        job, archives: [], tool: root.appendingPathComponent("unused"), password: nil, extensionFilter: filter
    )
    guard case .files(let target) = result else { Issue.record("Expected filtered files"); return }
    #expect(try fm.contentsOfDirectory(atPath: target.path).sorted() == ["docs", "setup.bin"])
    #expect(try fm.contentsOfDirectory(atPath: target.appendingPathComponent("docs").path) == ["manual.jpg"])
    #expect(fm.fileExists(atPath: job.downloadOutput.appendingPathComponent("docs/test.jpg").path))
}

@Test func replacingDotsChangesOnlyTheAutomaticallyNamedOutputFolder() throws {
    let root = URL(fileURLWithPath: "/tmp/User.Chosen", isDirectory: true)
    var job = DirectDownloadJob(title: "Example.Title", destination: root)
    #expect(try DirectArchiveExtraction.finishedFolder(for: job).lastPathComponent.hasPrefix("Example.Title "))
    let formatted = try DirectArchiveExtraction.finishedFolder(for: job, replacesDots: true)
    #expect(formatted.lastPathComponent.hasPrefix("Example Title "))
    #expect(formatted.deletingLastPathComponent().path == root.path)
    #expect(job.downloadOutput.lastPathComponent.hasPrefix("Example.Title "))
    job.usesExactDestination = true
    #expect(try DirectArchiveExtraction.finishedFolder(for: job, replacesDots: true) == root)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"] != nil))
func downloadOnlyFollowsMetadataZIPButKeepsPayloadZIPPacked() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"])
    let tool = URL(fileURLWithPath: path).appendingPathComponent("7zz")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("Queue"))
    let engine = DirectDownloadEngine(store: store)
    let manifest = Data(#"<nzb><file><segments><segment number="1">wrapper@example.invalid</segment></segments></file></nzb>"#.utf8)
    for isWrapper in [true, false] {
        var job = DirectDownloadJob(title: isWrapper ? "Wrapper" : "Payload", destination: root)
        job.processingMode = .downloadOnly
        try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
        let input = root.appendingPathComponent(isWrapper ? "follow.nzb" : "setup-1.bin")
        try (isWrapper ? manifest : Data("installer component".utf8)).write(to: input)
        let archive = job.downloadOutput.appendingPathComponent("files.zip")
        let create = Process()
        create.executableURL = tool
        create.currentDirectoryURL = root
        create.arguments = ["a", archive.path, input.lastPathComponent]
        create.standardOutput = FileHandle.nullDevice
        try await DirectArchiveExtraction.runProcess(create)
        #expect(create.terminationStatus == 0)
        try store.saveManifest(manifest, for: job)
        let result = try await engine.finish(job, using: tool)
        if isWrapper {
            guard case .followNZB(let file) = result else { Issue.record("Expected to follow the wrapper NZB"); return }
            #expect(file.data == manifest)
        } else {
            guard case .files(let target) = result else { Issue.record("Expected the archived payload"); return }
            #expect(try fm.contentsOfDirectory(atPath: target.path) == ["files.zip"])
        }
    }
}

@Test func customSortingUsesRelativeFoldersAndKeepsMatchingSidecars() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    var sorting = DownloadSorting()
    sorting.series.enabled = true
    sorting.series.template = "%sn/Staffel.%0s/%sn - S%0sE%0e - %en.%ext"
    sorting.series.categories = ["custom-tv"]
    sorting.movies.enabled = true
    sorting.movies.template = "%title (%year)/%title (%year).%ext"
    #expect(sorting.isValid)
    let fixtures: [(release: String, category: String, kind: String, name: String, folder: String, stem: String)] = [
        ("Example.Show.S02E03E04.A.New.Day.1080p", "custom-tv", "series", "Example.Show.S02E03E04.A.New.Day",
         "Example Show/Staffel 02", "Example Show - S02E03E04 - A New Day"),
        ("Example.Movie.2025.1080p.WEB", "movies", "movies", "original",
         "Example Movie (2025)", "Example Movie (2025)"),
    ]
    for fixture in fixtures {
        var job = DirectDownloadJob(title: fixture.release, destination: root)
        job.category = fixture.category
        job.mediaKind = fixture.kind
        try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
        for ext in ["mkv", "srt"] {
            try Data(ext.utf8).write(to: job.downloadOutput.appendingPathComponent(fixture.name + "." + ext))
        }
        let result = try await DirectArchiveExtraction.finish(
            job, archives: [], tool: root.appendingPathComponent("unused"), password: nil,
            replacesFolderDots: true, sorting: sorting
        )
        guard case .files(let target) = result else { Issue.record("Expected sorted files"); return }
        #expect(target.path == root.appendingPathComponent(fixture.folder).path)
        #expect(try fm.contentsOfDirectory(atPath: target.path).sorted() == [fixture.stem + ".mkv", fixture.stem + ".srt"])
    }

    sorting.movies.template = "../%title.%ext"
    #expect(!sorting.isValid)
    sorting.movies.template = "%unknown/%title.%ext"
    #expect(!sorting.isValid)
}

@Test func customSortingRejectsFilenameCollisionsWithoutChangingRawFiles() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    var job = DirectDownloadJob(title: "Example.Show.S01.1080p", destination: root)
    job.category = "series"
    try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
    let names = ["Example.Show.S01E01.mkv", "Example.Show.S01E02.mkv"]
    for name in names { try Data(name.utf8).write(to: job.downloadOutput.appendingPathComponent(name)) }
    var sorting = DownloadSorting()
    sorting.series.enabled = true
    sorting.series.template = "%sn/%sn.%ext"
    await #expect(throws: RelayError.self) {
        try await DirectArchiveExtraction.finish(job, archives: [], tool: root.appendingPathComponent("unused"),
                                                 password: nil, sorting: sorting)
    }
    #expect(try fm.contentsOfDirectory(atPath: job.downloadOutput.path).sorted() == names)
    #expect(!fm.fileExists(atPath: root.appendingPathComponent("Example Show").path))
}

@Test func sortingHelpTokensRenderTitleVariantsAndFileMetadata() throws {
    let rule = DownloadSorting.Rule(template: "%0decade/%s.n/S%0sE%0e - %e_n [%r] - %fn.%ext", categories: ["series"])
    let values = [
        "%title": "Café Show", "%0decade": "2020", "%0s": "01", "%0e": "05",
        "%en": "A New Day", "%r": "1080p", "%fn": "file", "%ext": "mkv",
    ]
    #expect(rule.isValid)
    #expect(DownloadSorting.render(rule, values: values, replacesFolderDots: false)
        == ["2020", "Café.Show", "S01E05 - A_New_Day [1080p] - file.mkv"])
    #expect(DownloadSorting.render(rule, values: values, replacesFolderDots: true)?.dropFirst().first == "Café Show")
}

@Test func preparedRARPublishesWhileAnotherJobIsStillExtracting() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("store"))
    let engine = DirectDownloadEngine(store: store)
    let gate = DestinationPublicationGate()
    let manifest = Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <nzb xmlns="http://www.newzbin.com/DTD/2003/nzb">
      <file poster="a" date="1" subject="sample">
        <groups><group>alt.binaries.test</group></groups>
        <segments><segment bytes="1" number="1">id@example.test</segment></segments>
      </file>
    </nzb>
    """.utf8)

    // Job A: blocked inside fake 7zz extracting
    let destA = root.appendingPathComponent("destA")
    let jobA = DirectDownloadJob(title: "JobA.2026.1080p", destination: destA)
    try store.saveManifest(manifest, for: jobA)
    try fm.createDirectory(at: jobA.downloadOutput, withIntermediateDirectories: true)
    try Data("archive-a".utf8).write(to: jobA.downloadOutput.appendingPathComponent("a.zip"))

    let started = root.appendingPathComponent("jobA.started")
    let release = root.appendingPathComponent("jobA.release")
    let fake7zz = root.appendingPathComponent("fake-7zz")
    let script = """
    #!/bin/sh
    OUT=""
    for arg in "$@"; do
      case "$arg" in
        -o*) OUT="${arg#-o}" ;;
      esac
    done
    touch "$OUT/.started"
    touch "\(started.path)"
    while [ ! -f "\(release.path)" ]; do
      sleep 0.05
    done
    printf "from-a" > "$OUT/a.mkv"
    """
    try Data(script.utf8).write(to: fake7zz)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake7zz.path)

    // Wait: sandbox-exec denies writes outside OUTPUT, so put marker inside a writable OUTPUT?
    // Use direct DirectArchiveExtraction.finish with fake script? Wait: sandbox-exec writes only inside OUTPUT.
    // Instead, Job A can write its marker file inside its own staging output directory and poll a read-only release file!
    let taskA = Task {
        try await engine.finish(jobA, using: fake7zz, destinationGate: gate)
    }

    // Job B: completed Direct Unpack (prepared RAR) ready to publish immediately
    let destB = root.appendingPathComponent("destB")
    let jobB = DirectDownloadJob(title: "JobB.2026.1080p", destination: destB)
    try store.saveManifest(manifest, for: jobB)
    try fm.createDirectory(at: jobB.downloadOutput, withIntermediateDirectories: true)
    try Data("rar-part1".utf8).write(to: jobB.downloadOutput.appendingPathComponent("b.part1.rar"))

    let preparedScratch = root.appendingPathComponent("preparedB")
    let preparedOut = preparedScratch.appendingPathComponent("output")
    try fm.createDirectory(at: preparedOut, withIntermediateDirectories: true)
    try Data("movie-b".utf8).write(to: preparedOut.appendingPathComponent("b.mkv"))
    let preparedB = PreparedRARExtraction(firstVolume: "b.part1.rar", output: preparedOut)

    let dummyUnrar = root.appendingPathComponent("dummy-unrar")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: dummyUnrar)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dummyUnrar.path)

    #expect(engine.canDeliverPreparedRAR(jobB, preparedRAR: preparedB, unrar: dummyUnrar))

    // Wait until Job A has started extracting (its .unpacking-<id>/.started file exists inside destA)
    let expectedMarker = destA.appendingPathComponent(".unpacking-\(jobA.id.uuidString)/.started")
    for _ in 0..<100 {
        if fm.fileExists(atPath: expectedMarker.path) { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(fm.fileExists(atPath: expectedMarker.path))

    // Job B finishes and delivers to destB WHILE Job A is still blocked in extracting
    let resultB = try await engine.finish(jobB, using: fake7zz, unrar: dummyUnrar,
                                          preparedRAR: preparedB, destinationGate: gate)
    guard case .files(let folderB) = resultB else { Issue.record("Expected files for Job B"); return }
    #expect(fm.fileExists(atPath: folderB.appendingPathComponent("b.mkv").path))
    #expect(!fm.fileExists(atPath: destA.appendingPathComponent("JobA.2026.1080p/a.mkv").path))

    // Now release Job A and verify it finishes too
    try Data("go".utf8).write(to: release)
    let resultA = try await taskA.value
    guard case .files(let folderA) = resultA else { Issue.record("Expected files for Job A"); return }
    #expect(fm.fileExists(atPath: folderA.appendingPathComponent("a.mkv").path))
}

@Test func canDeliverPreparedRARRejectsPendingOrMixedJobs() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("store"))
    let engine = DirectDownloadEngine(store: store)
    let dummyUnrar = root.appendingPathComponent("dummy-unrar")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: dummyUnrar)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dummyUnrar.path)

    var job = DirectDownloadJob(title: "Mixed.2026.1080p", destination: root.appendingPathComponent("dest"))
    try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
    try Data("rar".utf8).write(to: job.downloadOutput.appendingPathComponent("a.part1.rar"))
    let preparedOut = root.appendingPathComponent("prepared/output")
    try fm.createDirectory(at: preparedOut, withIntermediateDirectories: true)
    let prepared = PreparedRARExtraction(firstVolume: "a.part1.rar", output: preparedOut)

    #expect(!engine.canDeliverPreparedRAR(job, preparedRAR: nil, unrar: dummyUnrar))
    #expect(engine.canDeliverPreparedRAR(job, preparedRAR: prepared, unrar: dummyUnrar))

    job.processingMode = .downloadAndRepair
    #expect(!engine.canDeliverPreparedRAR(job, preparedRAR: prepared, unrar: dummyUnrar))

    job.processingMode = .standard
    try Data("zip".utf8).write(to: job.downloadOutput.appendingPathComponent("extra.zip"))
    #expect(!engine.canDeliverPreparedRAR(job, preparedRAR: prepared, unrar: dummyUnrar))
}

@Test func destinationGateSerializesConcurrentPublications() async throws {
    actor Counter {
        var active = 0
        var maxActive = 0
        func enter() {
            active += 1
            maxActive = max(maxActive, active)
        }
        func leave() { active -= 1 }
    }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let gate = DestinationPublicationGate()
    let counter = Counter()

    func makeJob(_ name: String) throws -> DirectDownloadJob {
        let job = DirectDownloadJob(title: name, destination: root.appendingPathComponent("dest-\(name)"))
        try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
        try Data(name.utf8).write(to: job.downloadOutput.appendingPathComponent("\(name).mkv"))
        return job
    }
    let job1 = try makeJob("One")
    let job2 = try makeJob("Two")
    let unused = root.appendingPathComponent("unused")

    async let r1 = DirectArchiveExtraction.finish(job1, archives: [], tool: unused, password: nil, destinationGate: gate) { phase in
        if phase == .checkingDestination {
            await counter.enter()
            try? await Task.sleep(for: .milliseconds(150))
            await counter.leave()
        }
    }
    async let r2 = DirectArchiveExtraction.finish(job2, archives: [], tool: unused, password: nil, destinationGate: gate) { phase in
        if phase == .checkingDestination {
            await counter.enter()
            try? await Task.sleep(for: .milliseconds(150))
            await counter.leave()
        }
    }
    _ = try await (r1, r2)
    #expect(await counter.maxActive == 1)
}

@Test func destinationGateConflictProtectsExistingFileAndKeepsRawFiles() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let gate = DestinationPublicationGate()
    let sharedDest = root.appendingPathComponent("shared")
    let unused = root.appendingPathComponent("unused")

    var job1 = DirectDownloadJob(title: "Same.Movie.2026", destination: sharedDest)
    job1.usesExactDestination = true
    try fm.createDirectory(at: job1.downloadOutput, withIntermediateDirectories: true)
    try Data("content-one".utf8).write(to: job1.downloadOutput.appendingPathComponent("movie.mkv"))

    var job2 = DirectDownloadJob(title: "Same.Movie.2026", destination: sharedDest)
    job2.usesExactDestination = true
    try fm.createDirectory(at: job2.downloadOutput, withIntermediateDirectories: true)
    let raw2 = job2.downloadOutput.appendingPathComponent("movie.mkv")
    try Data("content-two-different".utf8).write(to: raw2)

    _ = try await DirectArchiveExtraction.finish(job1, archives: [], tool: unused, password: nil, destinationGate: gate)
    await #expect(throws: RelayError.self) {
        try await DirectArchiveExtraction.finish(job2, archives: [], tool: unused, password: nil, destinationGate: gate)
    }
    let existing = try Data(contentsOf: sharedDest.appendingPathComponent("movie.mkv"))
    #expect(String(data: existing, encoding: .utf8) == "content-one")
    #expect(fm.fileExists(atPath: raw2.path))
}

@Test func cancelledPublicationWaiterPreservesRawFilesAndReleasesGate() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let gate = DestinationPublicationGate()
    let job = DirectDownloadJob(title: "Retry.Movie.2026", destination: root.appendingPathComponent("dest"))
    try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
    let raw = job.downloadOutput.appendingPathComponent("movie.mkv")
    try Data("keep-me".utf8).write(to: raw)

    try await gate.acquire()
    let waiter = Task {
        try await DirectArchiveExtraction.finish(job, archives: [], tool: root.appendingPathComponent("unused"),
                                                 password: nil, destinationGate: gate)
    }
    try await Task.sleep(for: .milliseconds(50))
    waiter.cancel()
    await #expect(throws: CancellationError.self) { _ = try await waiter.value }
    await gate.release()

    #expect(fm.fileExists(atPath: raw.path))
    #expect(!fm.fileExists(atPath: root.appendingPathComponent("dest/Retry.Movie.2026").path))
    // Gate must still be acquirable after cancellation
    try await gate.acquire()
    await gate.release()
}
