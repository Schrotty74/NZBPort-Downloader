import AppKit
import Foundation
import Testing
@testable import DownloaderCore
@testable import NZBPortDownloader

@MainActor private func withModel(_ body: (DirectDownloadsModel, UserDefaults, URL) throws -> Void) throws {
    let name = "NZBPortDownloader.ComfortTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }
    try body(DirectDownloadsModel(defaults: defaults, directory: root), defaults, root)
}

@Test func speedScheduleCoversDayNightAndMidnight() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
    func active(_ start: Int, _ end: Int, at minute: Int, enabled: Bool = true) -> Bool {
        var schedule = SpeedSchedule()
        schedule.enabled = enabled
        schedule.start = start
        schedule.end = end
        return schedule.isActive(at: Date(timeIntervalSince1970: Double(minute * 60)), calendar: calendar)
    }
    #expect(active(480, 1320, at: 480) && active(480, 1320, at: 1319))
    #expect(!active(480, 1320, at: 1320) && !active(480, 1320, at: 479))
    #expect(!active(480, 1320, at: 600, enabled: false))
    #expect(active(1320, 360, at: 1380) && active(1320, 360, at: 100) && !active(1320, 360, at: 360))
    #expect(active(600, 600, at: 0))
}

@MainActor @Test func changingTheSpeedAffectsTheLimitThatAppliesNow() throws {
    try withModel { model, _, _ in
        #expect(!model.setActiveSpeedPercent(50))
        model.setSetting(\.lineSpeed, to: 10)
        #expect(model.setActiveSpeedPercent(70) && !model.setActiveSpeedPercent(45))
        #expect(model.settings.speedLimitPercent == 70 && model.speedScheduleEnd == nil)
        model.changeSettings {
            $0.speedSchedule.enabled = true
            $0.speedSchedule.start = 0
            $0.speedSchedule.end = 0
        }
        #expect(model.settings.speedLimitBytesPerSecond == 5_000_000)
        #expect(model.speedScheduleTask != nil)
        #expect(model.setActiveSpeedPercent(20))
        #expect(model.settings.speedSchedule.percent == 20 && model.settings.speedLimitPercent == 70)
        let saved = try JSONDecoder().decode(UsenetSettings.self, from: JSONEncoder().encode(model.settings))
        #expect(saved.speedSchedule == model.settings.speedSchedule)
        model.setSetting(\.speedSchedule.enabled, to: false)
        #expect(model.speedScheduleTask == nil)
        model.setSetting(\.speedLimitPercent, to: 100)
    }
}

@Test func interpolatedPercentTextsAreTranslated() {
    let active = 50, end = "22:00"
    #expect(Localization.string("Geschwindigkeit: \(active) % bis \(end)", language: .english) == "Speed: 50 % until 22:00")
    #expect(Localization.string("Geschwindigkeit: \(active) %", language: .english) == "Speed: 50 %")
    #expect(Localization.string("Geschwindigkeit: \(active) %", language: .german) == "Geschwindigkeit: 50 %")
}

@MainActor @Test func historyFindsEntriesAndLoadsThemAgain() throws {
    try withModel { model, defaults, root in
        model.setSetting(\.addsDownloadsPaused, to: true)
        let history = DownloadHistoryController(root: root, defaults: defaults)
        history.nzbData = { try? model.store.manifestData(for: $0) }
        history.isQueued = { id in model.jobs.contains { $0.id == id && $0.state != .finished } }
        history.addDownload = { model.downloadAgain($0, nzb: $1) }
        let nzb = Data("<nzb><file><segments><segment number='1' bytes='9'>a@invalid</segment></segments></file></nzb>".utf8)
        var job = DirectDownloadJob(title: "Beispiel.Linux.2026", destination: root)
        job.archivePassword = "geheim"
        job.category = "movies"
        job.state = .finished
        try model.store.saveManifest(nzb, for: job)
        try model.persist([job])
        history.recordTerminal(job)
        try model.store.clearCache(for: job.id)

        #expect(history.entries(matching: "linux beispiel").count == 1)
        #expect(history.entries(matching: "Linux.2026").count == 1)
        #expect(history.entries(matching: "anderes").isEmpty)

        let reopened = DownloadHistoryController(root: root, defaults: defaults)
        reopened.addDownload = history.addDownload
        let entry = try #require(reopened.entries.first)
        #expect(reopened.canDownloadAgain(entry) && reopened.downloadAgain(entry))
        let again = try #require(model.jobs.last)
        #expect(model.jobs.count == 2 && again.id != job.id && again.state == .paused)
        #expect(again.title == job.title && again.archivePassword == "geheim" && again.category == "movies")
        #expect(try model.store.manifestData(for: again.id) == nzb)

        for number in 0..<(DownloadHistoryController.limit + 5) {
            var other = DirectDownloadJob(title: "Film \(number)", destination: root)
            other.state = .finished
            history.recordTerminal(other)
        }
        #expect(history.entries.count == DownloadHistoryController.limit)
        #expect(history.completedReleaseTitles.count == 10)
        let folder = root.appendingPathComponent("HistoryNZB")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        try history.clearHistory()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        try history.clearHistory()
    }
}

@MainActor @Test func oldHistoryEntriesStillLoad() throws {
    let old = Data(#"[{"id":"\#(UUID().uuidString)","title":"Alt","state":"finished","date":0,"outputPath":"/x"}]"#.utf8)
    let entries = try JSONDecoder().decode([DownloadHistoryEntry].self, from: old)
    #expect(entries.first?.job == nil && entries.first?.hasNZB == nil)
}

@MainActor @Test func queueProgressCountsEndedRunningAndWaitingJobs() throws {
    try withModel { model, _, root in
        #expect(model.queueProgress == nil)
        var waiting = DirectDownloadJob(title: "B", destination: root)
        waiting.startsAutomatically = true
        var paused = DirectDownloadJob(title: "C", destination: root)
        paused.state = .paused
        try model.persist([waiting, paused])
        var transfer = DirectDownloadsModel.Transfer()
        transfer.totalSegments = 10
        transfer.completedSegments = 5
        model.transfers[UUID()] = transfer
        #expect(model.queueProgress == 0.25)
        model.endedInRun = 2
        #expect(model.queueProgress == 0.625)
        model.transfers = [:]
        #expect(model.queueProgress == nil)
    }
}

@MainActor @Test func serverUsageAddsUpAndIsKept() throws {
    try withModel { model, defaults, root in
        let first = UUID(), second = UUID()
        model.usageRecorder.add(100, server: first)
        model.usageRecorder.add(50, server: first)
        model.usageRecorder.add(7, server: second)
        model.saveServerUsage()
        #expect(model.serverUsage == [first: 150, second: 7])
        #expect(DirectDownloadsModel(defaults: defaults, directory: root).serverUsage == [first: 150, second: 7])
        model.resetServerUsage(first)
        #expect(DirectDownloadsModel.savedServerUsage(in: defaults) == [second: 7])
        var server = UsenetServerProfile(host: "news.example.invalid")
        #expect(!server.isReserve)
        server.isReserve = true
        let restored = try JSONDecoder().decode(UsenetServerProfile.self, from: JSONEncoder().encode(server))
        #expect(restored.isReserve)
    }
}

@MainActor @Test func movingAFavoriteSkipsHiddenOnes() throws {
    try withModel { model, _, _ in
        let ids = Array(model.settings.categories.map(\.id).prefix(3))
        try #require(ids.count == 3)
        ids.forEach(model.toggleFavorite)
        model.setCategoryHidden(true, for: ids[1])
        let visible = model.settings.visibleFavorites
        #expect(visible == [ids[0], ids[2]])
        model.moveFavorite(ids[2], by: -1)
        #expect(model.settings.visibleFavorites == [ids[2], ids[0]])
        #expect(Array(model.settings.visibleCategories.map(\.id).prefix(2)) == [ids[2], ids[0]])
        model.moveFavorite(ids[2], by: -1)
        #expect(model.settings.visibleFavorites == [ids[2], ids[0]])
    }
}
