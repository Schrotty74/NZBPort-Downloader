import Foundation
import Testing
@testable import DownloaderCore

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
