import Foundation
import os
import Testing
@testable import DownloaderCore

private struct Server: NNTPArticleSource {
    enum Behavior { case complete, missing(Set<String>), offline }
    let behavior: Behavior
    let requests: OSAllocatedUnfairLock<[String]>

    func body(messageID: String) async throws -> [Data] {
        requests.withLock { $0.append(messageID) }
        switch behavior {
        case .offline: throw URLError(.networkConnectionLost)
        case .missing(let ids) where ids.contains(messageID): throw DirectNNTPError.serverRejected(430)
        default: break
        }
        let name = String(messageID.prefix { $0 != "@" })
        return [Data("=ybegin line=128 size=1 name=\(name).bin".utf8), Data([65 &+ 42]), Data("=yend size=1".utf8)]
    }
    func close() async {}
}

private func download(_ servers: [(Server.Behavior, reserve: Bool)]) async throws -> (requests: [[String]], bytes: [Int], failed: (any Error)?) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("jobs"))
    let job = DirectDownloadJob(title: "Fixture", destination: root.appendingPathComponent("output"))
    let files = (0..<20).map { "<file><segments><segment number='1'>a\($0)@invalid</segment></segments></file>" }.joined()
    try store.saveManifest(Data("<nzb>\(files)</nzb>".utf8), for: job)
    let logs = servers.map { _ in OSAllocatedUnfairLock<[String]>(initialState: []) }
    let bytes = servers.map { _ in OSAllocatedUnfairLock(initialState: 0) }
    let pools = servers.enumerated().map { index, server in
        DirectDownloadEngine.ServerPool(connections: 2, isReserve: server.reserve,
                                        onReceive: { count in bytes[index].withLock { $0 += count } }) {
            Server(behavior: server.0, requests: logs[index])
        }
    }
    var failure: (any Error)?
    do { _ = try await DirectDownloadEngine(store: store).run(job, servers: pools) } catch { failure = error }
    return (logs.map { $0.withLock { $0 } }, bytes.map { $0.withLock { $0 } }, failure)
}

@Test func reserveServerOnlySuppliesMissingArticles() async throws {
    let result = try await download([(.complete, true), (.missing(["a3@invalid", "a7@invalid"]), false), (.missing(["a3@invalid"]), false)])
    #expect(result.failed == nil)
    #expect(result.requests[0] == ["a3@invalid"])
    #expect(result.requests[1].count + result.requests[2].count >= 20)
    #expect(result.bytes[0] > 0 && result.bytes[1] > result.bytes[0])
}

@Test func reserveServerStaysUnusedWhenNothingIsMissingOrTheRegularServerIsOffline() async throws {
    let complete = try await download([(.complete, false), (.complete, true)])
    #expect(complete.failed == nil && complete.requests[1].isEmpty && complete.bytes[1] == 0)
    let offline = try await download([(.offline, false), (.complete, true)])
    #expect(offline.failed is URLError && offline.requests[1].isEmpty)
}

@Test func reserveServersLoadNormallyWithoutARegularServerAndReportMissingArticles() async throws {
    let alone = try await download([(.complete, true), (.complete, true)])
    #expect(alone.failed == nil && alone.requests.allSatisfy { !$0.isEmpty })
    // An unreachable reserve does not hide that the article is missing.
    let missing = try await download([(.missing(["a1@invalid"]), false), (.offline, true)])
    #expect(missing.failed is IncompleteUsenetDownload)
}
