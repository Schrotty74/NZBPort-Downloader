import Foundation
import Testing
@testable import DownloaderCore
@testable import NZBPortDownloader

@MainActor private func withModel(_ body: (DirectDownloadsModel, URL) async throws -> Void) async throws {
    let name = "NZBPortDownloader.SafeguardTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    model.changeSettings {
        $0.servers = [UsenetServerProfile(host: "127.0.0.1", port: "9")]
        $0.destination = root.appendingPathComponent("Downloads")
    }
    try await body(model, root)
}

@MainActor private func addJob(to model: DirectDownloadsModel, _ root: URL) throws -> UUID {
    let nzb = "<nzb><file><segments><segment number='1' bytes='100'>a@invalid</segment></segments></file></nzb>"
    let job = DirectDownloadJob(title: "Fixture", destination: root.appendingPathComponent("Downloads"))
    try model.store.saveManifest(Data(nzb.utf8), for: job)
    try model.persist([job])
    return job.id
}

@MainActor @Test func lowDiskSpacePausesTheJobAndResumingByHandOverridesIt() async throws {
    try await withModel { model, root in
        let shortage = InsufficientDiskSpace(needed: 2_000, available: 1_000, volume: "Disk")
        model.diskSpaceShortage = { _, _ in shortage }
        let id = try addJob(to: model, root)
        model.requestStart(id)
        #expect(model.sleepAssertion != nil)
        await model.tasks[id]?.value
        #expect(model.jobs.first?.state == .paused)
        #expect(model.jobs.first?.error == shortage.localizedDescription)
        #expect(model.jobs.first?.error?.contains("Disk") == true)
        #expect(model.sleepAssertion == nil)

        model.requestStart(id)
        #expect(model.jobs.first?.error == nil)
        await model.tasks[id]?.value
        // The check was skipped, so the job got as far as the unreachable server.
        #expect(model.jobs.first?.error != shortage.localizedDescription)
        #expect(model.jobs.first?.state == .failed)
    }
}

@MainActor @Test func macStaysAwakeOnlyWhileDownloadingAndOnlyIfEnabled() async throws {
    try await withModel { model, root in
        model.diskSpaceShortage = { _, _ in nil }
        let id = try addJob(to: model, root)
        model.setSetting(\.keepsMacAwake, to: false)
        model.requestStart(id)
        #expect(model.sleepAssertion == nil)
        model.setSetting(\.keepsMacAwake, to: true)
        #expect(model.sleepAssertion != nil)
        await model.tasks[id]?.value
        #expect(model.sleepAssertion == nil)
    }
}

@MainActor @Test func archivePasswordsAreSavedWithTheJobAndTheSettings() async throws {
    try await withModel { model, root in
        let id = try addJob(to: model, root)
        #expect(model.setArchivePassword("geheim", for: id))
        #expect(try model.store.loadQueue().first?.archivePassword == "geheim")
        #expect(!model.setArchivePassword("a\nb", for: id))
        #expect(model.setArchivePassword("", for: id))
        #expect(model.jobs.first?.archivePassword == nil)

        model.setSetting(\.archivePasswords, to: ["eins", "zwei"])
        let saved = try JSONDecoder().decode(UsenetSettings.self, from: JSONEncoder().encode(model.settings))
        #expect(saved.archivePasswords == ["eins", "zwei"])
        let old = try JSONDecoder().decode(UsenetSettings.self, from: Data("{}".utf8))
        #expect(old.keepsMacAwake && old.archivePasswords.isEmpty)
    }
}
