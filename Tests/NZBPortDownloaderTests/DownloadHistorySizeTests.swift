import Foundation
import Testing
import DownloaderCore
@testable import NZBPortDownloader

@MainActor @Test func historyTotalsFinishedSizesAndKeepsThem() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let history = DownloadHistoryController(root: root)
    history.downloadSize = { _ in 100 }
    for state in [DirectDownloadJob.State.finished, .finished, .failed] {
        var job = DirectDownloadJob(title: "A", destination: root)
        job.state = state
        history.recordTerminal(job)
    }
    #expect(history.totalSize == 200)
    #expect(DownloadHistoryController(root: root).totalSize == 200)
}
