import Foundation
import Testing
@testable import DownloaderCore

private actor SharedConnectionProbe {
    private var active = 0
    private(set) var maximumActive = 0
    private(set) var messages: [String] = []
    private var slowFinished = false

    func begin(_ messageID: String) {
        messages.append(messageID)
        active += 1
        maximumActive = max(maximumActive, active)
    }

    func end(_ messageID: String) {
        active -= 1
        if messageID == "slow@example.invalid" { slowFinished = true }
    }

    func messageCount() -> Int { messages.count }
    func slowArticleFinished() -> Bool { slowFinished }
}

private struct SharedBudgetSource: NNTPArticleSource {
    let probe: SharedConnectionProbe

    func body(messageID: String) async throws -> [Data] {
        await probe.begin(messageID)
        let delay: Int = switch messageID {
        case "slow@example.invalid": 1_200
        case "fast@example.invalid": 300
        default: 20
        }
        do { try await Task.sleep(for: .milliseconds(delay)) }
        catch { await probe.end(messageID); throw error }
        await probe.end(messageID)
        let name = String(messageID.prefix { $0 != "@" })
        return [Data("=ybegin line=128 size=1 name=\(name).bin".utf8), Data([107]), Data("=yend size=1".utf8)]
    }

    func close() async {}
}

private actor RunStartSignal {
    private var started = false

    func markStarted() { started = true }
    func hasStarted() -> Bool { started }
}

@Test func simultaneousRunsSharePerServerConnectionLimit() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("jobs"))
    let probe = SharedConnectionProbe()
    let budget = DownloadConnectionBudget(serverLimits: [2])
    let engine = DirectDownloadEngine(store: store)

    func makeJob(_ title: String, messages: [String]) throws -> DirectDownloadJob {
        let job = DirectDownloadJob(title: title, destination: root.appendingPathComponent("output-\(title)"))
        let segments = messages.map { message in
            "<file><segments><segment number=\"1\">\(message)</segment></segments></file>"
        }.joined()
        try store.saveManifest(Data("<nzb>\(segments)</nzb>".utf8), for: job)
        return job
    }
    let first = try makeJob("first", messages: ["slow@example.invalid", "fast@example.invalid"])
    let second = try makeJob("second", messages: ["lookahead@example.invalid"])
    let servers: [DirectDownloadEngine.ServerPool] = [
        .init(connections: 2, makeSource: { SharedBudgetSource(probe: probe) })
    ]
    let releaseSignal = RunStartSignal()
    let firstRun = Task {
        try await engine.run(first, servers: servers, budget: budget, onConnectionReleased: {
            await releaseSignal.markStarted()
        })
    }
    for _ in 0..<100 {
        if await probe.messageCount() >= 2 { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await probe.messageCount() == 2)

    let generation = await budget.beginLookaheadGeneration()
    let secondSignal = RunStartSignal()
    let secondRun = Task {
        await secondSignal.markStarted()
        return try await engine.run(second, servers: servers, budget: budget, isLookahead: true,
                                   lookaheadGeneration: generation)
    }
    for _ in 0..<100 {
        if await secondSignal.hasStarted() { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    try await Task.sleep(for: .milliseconds(500))

    #expect(await secondSignal.hasStarted())
    #expect(await releaseSignal.hasStarted())
    #expect(await probe.messageCount() == 3)
    #expect(await probe.slowArticleFinished() == false)
    _ = try await firstRun.value
    _ = try await secondRun.value
    #expect(await probe.maximumActive == 2)
    #expect(Set(await probe.messages) == Set(["slow@example.invalid", "fast@example.invalid", "lookahead@example.invalid"]))
}

@Test func cancelledBudgetWaiterDoesNotConsumeOrLeakPermit() async throws {
    let budget = DownloadConnectionBudget(serverLimits: [1])
    let first = try await budget.acquire(serverIndex: 0, isLookahead: false, generation: 0)
    let queued = Task { try await budget.acquire(serverIndex: 0, isLookahead: false, generation: 0) }
    try await Task.sleep(for: .milliseconds(20))
    queued.cancel()
    await #expect(throws: CancellationError.self) { try await queued.value }

    await first.release()
    let next = try await budget.acquire(serverIndex: 0, isLookahead: false, generation: 0)
    await next.release()
}
