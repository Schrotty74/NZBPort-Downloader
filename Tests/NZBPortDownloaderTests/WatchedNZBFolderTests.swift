import Foundation
import DownloaderCore
import Testing
@testable import NZBPortDownloader

@MainActor @Test(arguments: [false, true])
func watchedFolderImportsExistingAndNewFilesOnce(_ trashesFiles: Bool) async throws {
    let fm = FileManager.default
    let token = UUID().uuidString
    let suite = "NZBPortDownloader.WatchedTests.\(token)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = fm.temporaryDirectory.appendingPathComponent(token, isDirectory: true)
    let folder = root.appendingPathComponent("Watched", isDirectory: true)
    let queue = root.appendingPathComponent("Queue", isDirectory: true)
    let existing = folder.appendingPathComponent("Existing.S01E01.\(token).nzb")
    let incoming = folder.appendingPathComponent("Incoming.S01E02.\(token).nzb")
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? fm.removeItem(at: root)
    }
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    var settings = UsenetSettings()
    settings.destination = root.appendingPathComponent("Downloads")
    settings.addsDownloadsPaused = true
    settings.trashesImportedNZBs = trashesFiles
    defaults.set(try JSONEncoder().encode(settings), forKey: UsenetSettings.storageKey)

    func nzb(_ id: String) -> Data {
        Data("<nzb><file><segments><segment number='1'>\(id)@invalid</segment></segments></file></nzb>".utf8)
    }
    try nzb("existing").write(to: existing)
    try Data("invalid file".utf8).write(to: folder.appendingPathComponent("Invalid.nzb"))

    let model = DirectDownloadsModel(defaults: defaults, directory: queue)
    // Tests must not fill the user's real Trash, which they are not allowed to clean up.
    let bin = root.appendingPathComponent("Trash", isDirectory: true)
    try fm.createDirectory(at: bin, withIntermediateDirectories: true)
    model.trashFile = { url in
        let target = bin.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }
    var scanner = try WatchedNZBFolderScanner(folder: folder)
    let initial = try scanner.poll()
    #expect(initial.count == 1)
    model.addWatched(initial)
    await model.linkTask?.value
    #expect(model.jobs.count == 1)

    try nzb("incoming").write(to: incoming)
    #expect(try scanner.poll().isEmpty)
    let later = try scanner.poll()
    #expect(later.count == 1)
    model.addWatched(later)
    await model.linkTask?.value
    let ids = model.jobs.map(\.id)
    #expect(ids.count == 2)
    #expect(model.notice == nil)
    #expect(fm.fileExists(atPath: existing.path) != trashesFiles)
    #expect(fm.fileExists(atPath: incoming.path) != trashesFiles)
    #expect(fm.fileExists(atPath: folder.appendingPathComponent("Invalid.nzb").path))

    let reopened = DirectDownloadsModel(defaults: defaults, directory: queue)
    var restartedScanner = try WatchedNZBFolderScanner(folder: folder)
    reopened.addWatched(try restartedScanner.poll())
    await reopened.linkTask?.value
    #expect(reopened.jobs.map(\.id) == ids)
    #expect(reopened.duplicateIntake == nil)

    let id = try #require(ids.first)
    #expect(await reopened.removeDownload(id))
    let afterRemoval = DirectDownloadsModel(defaults: defaults, directory: queue)
    var laterScanner = try WatchedNZBFolderScanner(folder: folder)
    afterRemoval.addWatched(try laterScanner.poll())
    await afterRemoval.linkTask?.value
    #expect(afterRemoval.jobs.map(\.id) == Array(ids.dropFirst()))
}

@MainActor @Test func watchedFileIsKeptWhenQueueCannotBeSaved() async throws {
    let fm = FileManager.default
    let suite = "NZBPortDownloader.WatchedFailure.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let folder = root.appendingPathComponent("Watched", isDirectory: true)
    let queue = root.appendingPathComponent("Queue", isDirectory: true)
    let blockedQueueFile = queue.appendingPathComponent("queue.json", isDirectory: true)
    let source = folder.appendingPathComponent("Existing.S01E01.nzb")
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? fm.removeItem(at: root)
    }
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("<nzb><file><segments><segment number='1'>test@invalid</segment></segments></file></nzb>".utf8)
        .write(to: source)
    var settings = UsenetSettings()
    settings.destination = root.appendingPathComponent("Downloads")
    settings.addsDownloadsPaused = true
    settings.trashesImportedNZBs = true
    defaults.set(try JSONEncoder().encode(settings), forKey: UsenetSettings.storageKey)

    let model = DirectDownloadsModel(defaults: defaults, directory: queue)
    try fm.createDirectory(at: blockedQueueFile, withIntermediateDirectories: true)
    var scanner = try WatchedNZBFolderScanner(folder: folder)
    model.addWatched(try scanner.poll())
    await model.linkTask?.value
    #expect(model.notice != nil)
    #expect(model.jobs.isEmpty)
    #expect(fm.fileExists(atPath: source.path))

    try fm.removeItem(at: blockedQueueFile)
    settings.trashesImportedNZBs = false
    defaults.set(try JSONEncoder().encode(settings), forKey: UsenetSettings.storageKey)
    let reopened = DirectDownloadsModel(defaults: defaults, directory: queue)
    var restartedScanner = try WatchedNZBFolderScanner(folder: folder)
    reopened.addWatched(try restartedScanner.poll())
    await reopened.linkTask?.value
    #expect(reopened.jobs.count == 1)
    #expect(try DirectDownloadStore(root: queue).loadQueueState().watchedImports.count == 1)
}
