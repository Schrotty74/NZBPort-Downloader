import Foundation
import Testing
@testable import DownloaderCore

private actor FixtureArticleSource: NNTPArticleSource {
    let articles: [String: [Data]]
    private(set) var requests: [String] = []

    init(articles: [String: [Data]]) { self.articles = articles }

    func body(messageID: String) async throws -> [Data] {
        requests.append(messageID)
        guard let article = articles[messageID] else { throw URLError(.networkConnectionLost) }
        return article
    }

    func close() async {}
}

private actor ReceivedByteProbe {
    private(set) var samples: [Int64] = []
    private(set) var pendingChecks: [Int] = []

    func record(_ bytes: Int64, pending: Int) {
        samples.append(bytes)
        pendingChecks.append(pending)
    }
}

private func yEncLines(_ text: String, part: Int, from: Int, to: Int) -> [Data] {
    [
        Data("=ybegin part=\(part) total=2 line=128 size=9 name=fixture.bin".utf8),
        Data("=ypart begin=\(from) end=\(to)".utf8),
        Data(text.utf8.map { $0 &+ 42 }),
        Data("=yend size=\(text.utf8.count) part=\(part) crc32=cbf43926".utf8)
    ]
}

@Test(arguments: [false, true])
func directUnpackRequestsRARVolumesInExtractionOrder(_ usesUnrar: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let filenames = ["fixture.par2", "fixture.r01", "fixture.r00", "fixture.rar", "fixture.nfo"]
    let ids = filenames.indices.map { "article\($0)@invalid" }
    let files = zip(filenames, ids).map { name, id in
        "<file subject='&quot;\(name)&quot;'><segments><segment number='1'>\(id)</segment></segments></file>"
    }
    let articles = Dictionary(uniqueKeysWithValues: zip(ids, filenames).map { id, name in
        (id, [Data("=ybegin line=128 size=1 name=\(name)".utf8), Data([42]), Data("=yend size=1".utf8)])
    })
    var job = DirectDownloadJob(title: "Fixture", destination: root.appendingPathComponent("output"))
    job.downloadDestination = root.appendingPathComponent("downloads")
    job.usesDownloadWorkspace = true
    job.usesDirectWrite = true
    let store = DirectDownloadStore(root: root.appendingPathComponent("queue"))
    try store.saveManifest(Data(("<nzb>" + files.joined() + "</nzb>").utf8), for: job)
    let source = FixtureArticleSource(articles: articles)
    let result = try await DirectDownloadEngine(store: store).runForProcessing(
        job, servers: [.init(connections: 1, makeSource: { source })], budget: nil,
        unrar: usesUnrar ? URL(fileURLWithPath: "/usr/bin/true") : nil, alwaysDownloadsPAR2: true,
        mayStartDirectUnpack: { false }
    )
    let expected = usesUnrar ? [ids[3], ids[2], ids[1], ids[0], ids[4]] : ids
    #expect(await source.requests == expected)
    #expect(try FileManager.default.contentsOfDirectory(atPath: result.directory.path).sorted() == filenames.sorted())
}

@Test(arguments: [(false, false), (true, false), (true, true)])
func directDownloadResumesFromPersistentSegmentsWithAFreshStore(_ modes: (workspace: Bool, direct: Bool)) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let queueDir = root.appendingPathComponent("private-queue", isDirectory: true)
    let destination = root.appendingPathComponent("output", isDirectory: true)
    let manifest = Data("""
    <nzb><file><segments>
    <segment number="1">first@example.invalid</segment>
    <segment number="2">second@example.invalid</segment>
    </segments></file></nzb>
    """.utf8)
    let store = DirectDownloadStore(root: queueDir)
    var job = DirectDownloadJob(title: "Synthetic fixture", destination: destination)
    job.state = .paused
    job.usesDirectWrite = modes.direct
    if modes.workspace {
        job.usesDownloadWorkspace = true
        job.downloadDestination = root.appendingPathComponent("Downloads")
    }
    try store.saveManifest(manifest, for: job)
    try store.saveQueue([job])

    let first = FixtureArticleSource(articles: ["first@example.invalid": yEncLines("12345", part: 1, from: 1, to: 5)])
    await #expect(throws: URLError.self) {
        try await DirectDownloadEngine(store: store).run(job, servers: [.init(connections: 1, makeSource: { first })])
    }
    #expect(await first.requests == ["first@example.invalid", "second@example.invalid"])
    #expect(!FileManager.default.fileExists(atPath: job.downloadOutput.path))
    if modes.workspace {
        let segments = try #require(job.downloadWorkspace).appendingPathComponent("Segmente")
        #expect(try FileManager.default.contentsOfDirectory(atPath: segments.path).count == (modes.direct ? 2 : 1))
        if modes.direct {
            #expect(try Data(contentsOf: segments.appendingPathComponent("0.partial")) == Data("12345".utf8))
        }
    }

    let reopenedStore = DirectDownloadStore(root: queueDir)
    let reopened = try #require(try reopenedStore.loadQueue().first)
    #expect(reopened.id == job.id && reopened.state == .paused)
    let second = FixtureArticleSource(articles: ["second@example.invalid": yEncLines("6789", part: 2, from: 6, to: 9)])
    let bytes = ReceivedByteProbe()
    let result = try await DirectDownloadEngine(store: reopenedStore).run(
        reopened, servers: [.init(connections: 1, makeSource: { second })]
    ) { _, _, downloadedBytes, _, pending in
        await bytes.record(downloadedBytes, pending: pending)
    }
    #expect(await bytes.samples == [0, 4, 4])
    #expect(await bytes.pendingChecks == [1, 1, 0])
    #expect(await second.requests == ["second@example.invalid"])
    #expect(try Data(contentsOf: result.appendingPathComponent("fixture.bin")) == Data("123456789".utf8))
    #expect(try await DirectDownloadEngine(store: reopenedStore).run(reopened, servers: [.init(connections: 1, makeSource: { second })]) == result)
    #expect(await second.requests == ["second@example.invalid"])
    try reopenedStore.clearCache(for: reopened.id)
    #expect(try reopenedStore.loadQueue().first?.id == reopened.id)
}

@Test func nntpRejectsInvalidSettingsBeforeOpeningASocket() throws {
    #expect(throws: (any Error).self) { try NNTPServer(host: "https://example.invalid") }
    #expect(throws: (any Error).self) { try NNTPServer(host: "example.invalid", port: 0) }
    #expect(throws: (any Error).self) {
        try NNTPServer(host: "example.invalid", username: "test", password: "value\r\nAUTHINFO USER other")
    }
    #expect(try NNTPServer(host: "example.invalid").port == 563)
}

private actor PoolProbe {
    private var running: [Int: Int] = [:]
    private(set) var maximumPerServer: [Int: Int] = [:]
    private(set) var maximumServers = 0
    private(set) var initialLanesReady = false
    private(set) var requests: [String: Set<Int>] = [:]

    func begin(server: Int, message: String) {
        running[server, default: 0] += 1
        maximumPerServer[server] = max(maximumPerServer[server, default: 0], running[server, default: 0])
        maximumServers = max(maximumServers, running.values.filter { $0 > 0 }.count)
        requests[message, default: []].insert(server)
        if running.values.reduce(0, +) == 45 { initialLanesReady = true }
    }

    func finish(server: Int) { running[server, default: 0] -= 1 }
}

private struct RecordedArticleSource: NNTPArticleSource {
    let server: Int
    let probe: PoolProbe

    func body(messageID: String) async throws -> [Data] {
        await probe.begin(server: server, message: messageID)
        do {
            let deadline = ContinuousClock.now + .seconds(1)
            while await !probe.initialLanesReady, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(2))
            }
        } catch {
            await probe.finish(server: server)
            throw error
        }
        await probe.finish(server: server)
        if server == 0 && messageID == "article0@example.invalid" {
            throw DirectNNTPError.serverRejected(430)
        }
        let name = String(messageID.prefix { $0 != "@" })
        return [
            Data("=ybegin line=128 size=1 name=\(name).bin".utf8),
            Data([65 &+ 42]),
            Data("=yend size=1".utf8)
        ]
    }
    func close() async {}
}

@Test func threeServersRunTogetherWithIndependentConnectionLimitsAndArticleFallback() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("jobs"))
    let job = DirectDownloadJob(title: "Parallel fixture", destination: root.appendingPathComponent("output"))
    let entries = (0..<45).map { index in
        "<file><segments><segment number=\"1\">article\(index)@example.invalid</segment></segments></file>"
    }.joined()
    try store.saveManifest(Data("<nzb>\(entries)</nzb>".utf8), for: job)
    let probe = PoolProbe()
    let servers = (0..<3).map { server in
        DirectDownloadEngine.ServerPool(connections: 15, makeSource: { RecordedArticleSource(server: server, probe: probe) })
    }

    let output = try await DirectDownloadEngine(store: store).run(job, servers: servers)
    #expect(await probe.maximumServers == 3)
    let peaks = await probe.maximumPerServer
    #expect(peaks.count == 3 && peaks.values.allSatisfy { $0 == 15 })
    let attempts = await probe.requests["article0@example.invalid"]
    #expect(attempts?.count == 2 && attempts?.contains(0) == true)
    #expect(try FileManager.default.contentsOfDirectory(atPath: output.path).count == 45)
    #expect(try Data(contentsOf: output.appendingPathComponent("article0.bin")) == Data("A".utf8))
}

@Test func directWriteRestoresOutOfOrderPartsAndRejectsChangedBytes() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let writer = DirectWriteStorage(directory: root)
    let last = try YEncPart.decode(yEncLines("6789", part: 2, from: 6, to: 9))
    try await writer.write(last, file: 0, number: 2)
    let partial = root.appendingPathComponent("0.partial")
    #expect(try Data(contentsOf: partial) == Data([0, 0, 0, 0, 0]) + Data("6789".utf8))

    let resumed = DirectWriteStorage(directory: root)
    #expect(await resumed.restore(file: 0, number: 2))
    let first = try YEncPart.decode(yEncLines("12345", part: 1, from: 1, to: 5))
    try await resumed.write(first, file: 0, number: 1)
    let staging = root.appendingPathComponent("staging")
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    try await resumed.complete(file: 0, manifest: .init(segments: [
        .init(number: 1, messageID: "first@example.invalid"), .init(number: 2, messageID: "last@example.invalid")
    ], suggestedFilename: nil), in: staging)
    #expect(try Data(contentsOf: staging.appendingPathComponent("fixture.bin")) == Data("123456789".utf8))

    let output = try FileHandle(forWritingTo: partial)
    try output.write(contentsOf: Data("x".utf8))
    try output.close()
    let recovered = DirectWriteStorage(directory: root)
    #expect(!(await recovered.restore(file: 0, number: 1)))
    #expect(await recovered.restore(file: 0, number: 2))
}

@Test func directWriteChecksTheCombinedWholeFileCRC() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let storage = DirectWriteStorage(directory: root)
    let badFirst = try YEncPart.decode(yEncLines("xxxxx", part: 1, from: 1, to: 5))
    let correctSecond = try YEncPart.decode(yEncLines("6789", part: 2, from: 6, to: 9))
    try await storage.write(badFirst, file: 0, number: 1)
    try await storage.write(correctSecond, file: 0, number: 2)
    let parts: [DirectNZB.File.Segment] = [
        .init(number: 1, messageID: "one@example.invalid"),
        .init(number: 2, messageID: "two@example.invalid")
    ]
    await #expect(throws: RelayError.self) { try await storage.complete(file: 0, manifest: .init(segments: parts, suggestedFilename: nil), in: root) }
    #expect(!fm.fileExists(atPath: root.appendingPathComponent("fixture.bin").path))
}

@Test(arguments: [false, true])
func downloadJoinsObfuscatedPartsAndUsesTheNZBFilename(_ directWrite: Bool) async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("Cache"))
    var job = DirectDownloadJob(title: "Example", destination: root.appendingPathComponent("Output"))
    job.usesDirectWrite = directWrite
    let xml = """
    <nzb><file subject="Collection &quot;episode.mkv&quot; yEnc"><segments>
    <segment number="1">first@example.invalid</segment><segment number="2">second@example.invalid</segment>
    </segments></file></nzb>
    """
    try store.saveManifest(Data(xml.utf8), for: job)
    var first = yEncLines("12345", part: 1, from: 1, to: 5)
    var second = yEncLines("6789", part: 2, from: 6, to: 9)
    first[0] = Data("=ybegin part=1 total=2 line=128 size=9 name=maskedFirst".utf8)
    second[0] = Data("=ybegin part=2 total=2 line=128 size=9 name=maskedSecond".utf8)
    let server = FixtureArticleSource(articles: ["first@example.invalid": first, "second@example.invalid": second])
    let output = try await DirectDownloadEngine(store: store).run(
        job, servers: [.init(connections: 1, makeSource: { server })]
    )
    #expect(try fm.contentsOfDirectory(atPath: output.path) == ["episode.mkv"])
    #expect(try Data(contentsOf: output.appendingPathComponent("episode.mkv")) == Data("123456789".utf8))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"] != nil), arguments: [false, true])
func par2VerifiesCompletePayloadAndRepairsWhenPossible(directWrite: Bool) async throws {
    actor Source: NNTPArticleSource {
        let articles: [String: [Data]]
        private(set) var requests: [String] = []

        init(articles: [String: [Data]]) { self.articles = articles }

        func body(messageID: String) async throws -> [Data] {
            requests.append(messageID)
            guard let body = articles[messageID] else { throw DirectNNTPError.serverRejected(430) }
            return body
        }
        func checkArticle(messageID: String) async throws {
            guard articles[messageID] != nil else { throw DirectNNTPError.serverRejected(430) }
        }

        func close() async {}
    }
    func encode(_ bytes: Data) -> [Data] {
        stride(from: 0, to: bytes.count, by: 64).map { offset in
            var encoded = Data()
            for byte in bytes[offset..<min(offset + 64, bytes.count)] {
                let shifted = byte &+ 42
                if [0, 10, 13, 61].contains(shifted) { encoded.append(61); encoded.append(shifted &+ 64) }
                else { encoded.append(shifted) }
            }
            return encoded
        }
    }

    let path = try #require(ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"])
    let par2 = URL(fileURLWithPath: path).appendingPathComponent("par2")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let fixture = root.appendingPathComponent("Fixtures")
    try fm.createDirectory(at: fixture, withIntermediateDirectories: true)
    let original = Data((0..<4096).map { UInt8($0 % 251) })
    let name = "setup-1.bin"
    try original.write(to: fixture.appendingPathComponent(name))
    let create = Process()
    create.executableURL = par2
    create.currentDirectoryURL = fixture
    create.arguments = ["c", "-q", "-s256", "-c8", "setup.par2", name]
    create.standardOutput = FileHandle.nullDevice
    try await DirectArchiveExtraction.runProcess(create)
    #expect(create.terminationStatus == 0)

    var files = ["<file subject='&quot;\(name)&quot;'><segments><segment number='1' bytes='512'>missing@invalid</segment><segment number='2' bytes='3584'>part@invalid</segment></segments></file>"]
    var articles = [
        "part@invalid": [Data("=ybegin part=2 total=2 line=128 size=4096 name=\(name)".utf8),
                         Data("=ypart begin=513 end=4096".utf8)]
            + encode(Data(original.dropFirst(512))) + [Data("=yend size=3584 part=2".utf8)]
    ]
    var recoveryIDs = Set<String>()
    var indexID = ""
    for (index, recovery) in try fm.contentsOfDirectory(at: fixture, includingPropertiesForKeys: nil).enumerated()
    where recovery.pathExtension == "par2" {
        let bytes = try Data(contentsOf: recovery)
        let id = "par\(index)@invalid"
        recoveryIDs.insert(id)
        if recovery.lastPathComponent == "setup.par2" { indexID = id }
        files.append("<file subject='&quot;\(recovery.lastPathComponent)&quot;'><segments><segment number='1' bytes='\(bytes.count)'>\(id)</segment></segments></file>")
        let encodedName = "obfuscated-\(index).par2"
        articles[id] = [Data("=ybegin line=128 size=\(bytes.count) name=\(encodedName)".utf8)]
            + encode(bytes) + [Data("=yend size=\(bytes.count)".utf8)]
    }
    var job = DirectDownloadJob(title: "Example", destination: root.appendingPathComponent("Output"))
    job.downloadDestination = root.appendingPathComponent("Downloads")
    job.usesDownloadWorkspace = true
    job.usesDirectWrite = directWrite
    job.processingMode = .downloadAndRepair
    let store = DirectDownloadStore(root: root.appendingPathComponent("Queue"))
    try store.saveManifest(Data(("<nzb>" + files.joined() + "</nzb>").utf8), for: job)
    let source = Source(articles: articles)
    let engine = DirectDownloadEngine(store: store)
    let raw = try await engine.runForProcessing(job, servers: [.init(connections: 1) { source }], budget: nil, par2: par2,
                                                checksAvailabilityBeforeDownload: true)
    #expect(try Data(contentsOf: raw.directory.appendingPathComponent(name)) == original)
    let requested = await source.requests
    #expect(requested.first == "missing@invalid")
    #expect(requested.dropFirst().first == "part@invalid")
    #expect(!recoveryIDs.isDisjoint(with: requested))
    #expect(recoveryIDs.intersection(requested).count < recoveryIDs.count)
    let result = try await engine.finish(job, using: root.appendingPathComponent("unused"), par2: par2)
    guard case .files(let target) = result else { Issue.record("Expected the repaired files"); return }
    #expect(try Data(contentsOf: target.appendingPathComponent(name)) == original)

    let completeFile = "<file subject='&quot;\(name)&quot;'><segments><segment number='1'>payload@invalid</segment></segments></file>"
    let manifest = Data(("<nzb>" + completeFile + files.dropFirst().joined() + "</nzb>").utf8)
    for (enabled, damage, repairable) in [(true, false, true), (true, true, true), (true, true, false), (false, true, false)] {
        var standard = DirectDownloadJob(title: "Verify", destination: job.destination)
        standard.downloadDestination = job.downloadDestination
        standard.usesDownloadWorkspace = true
        standard.usesDirectWrite = directWrite
        try store.saveManifest(manifest, for: standard)
        var payload = original
        if damage { payload[0] ^= 0xff }
        var bodies = repairable ? articles : articles.filter { $0.key == indexID }
        bodies["payload@invalid"] = [Data("=ybegin line=128 size=4096 name=\(name)".utf8)]
            + encode(payload) + [Data("=yend size=4096".utf8)]
        let server = Source(articles: bodies)
        do {
            let result = try await engine.runForProcessing(standard, servers: [.init(connections: 1) { server }],
                                                           budget: nil, par2: par2, onlyPostProcessesVerifiedJobs: enabled)
            #expect(!enabled || repairable)
            #expect(try Data(contentsOf: result.directory.appendingPathComponent(name)) == (enabled ? original : payload))
        } catch IncompleteUsenetDownload.insufficientRecovery {
            #expect(enabled && !repairable)
            #expect(!fm.fileExists(atPath: standard.downloadOutput.path))
        }
        let requested = await server.requests
        #expect(requested.contains(indexID) == enabled)
        #expect(!recoveryIDs.subtracting([indexID]).isDisjoint(with: requested) == (enabled && damage))
    }
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func fileActivityCountsConcurrentArticleRequestsAndClearsAfterTransfer(_ rejectsArticle: Bool) async throws {
    actor Source: NNTPArticleSource {
        let activity: DirectDownloadEngine.FileActivity
        let rejectsArticle: Bool
        var waiting: [CheckedContinuation<Void, Never>] = []
        var peak: [Int: Int] = [:]

        init(activity: DirectDownloadEngine.FileActivity, rejectsArticle: Bool) {
            self.activity = activity
            self.rejectsArticle = rejectsArticle
        }

        func body(messageID: String) async throws -> [Data] {
            await withCheckedContinuation { continuation in
                waiting.append(continuation)
                if waiting.count == 3 {
                    peak = activity.snapshot.mapValues(\.activeConnections)
                    let ready = waiting
                    waiting.removeAll()
                    ready.forEach { $0.resume() }
                }
            }
            switch messageID {
            case "first@invalid": return yEncLines("12345", part: 1, from: 1, to: 5)
            case "second@invalid": return yEncLines("6789", part: 2, from: 6, to: 9)
            default:
                if rejectsArticle { throw DirectNNTPError.serverRejected(430) }
                return [Data("=ybegin line=128 size=1 name=other.bin".utf8), Data([42]), Data("=yend size=1".utf8)]
            }
        }

        func close() async {}
    }

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let job = DirectDownloadJob(title: "Fixture", destination: root.appendingPathComponent("output"))
    let store = DirectDownloadStore(root: root.appendingPathComponent("queue"))
    try store.saveManifest(Data("""
        <nzb><file subject='"fixture.bin"'><segments>
        <segment number="1">first@invalid</segment>
        <segment number="2">second@invalid</segment>
        </segments></file><file subject='"other.bin"'><segments>
        <segment number="1">other@invalid</segment>
        </segments></file></nzb>
        """.utf8), for: job)
    let activity = DirectDownloadEngine.FileActivity()
    let source = Source(activity: activity, rejectsArticle: rejectsArticle)
    let engine = DirectDownloadEngine(store: store)
    let result = try? await engine.runForProcessing(
        job, servers: [.init(connections: 3, makeSource: { source })], budget: nil, fileActivity: activity
    )
    #expect((result == nil) == rejectsArticle)
    #expect(await source.peak == [0: 2, 1: 1])
    #expect(activity.snapshot.values.allSatisfy { $0.activeConnections == 0 })
    #expect(activity.snapshot[0]?.completedSegments == 2)
    #expect(activity.snapshot[1]?.completedSegments == (rejectsArticle ? 0 : 1))
}

@Test(arguments: [false, true])
func completePayloadOnlyFetchesPAR2WhenEnabled(_ enabled: Bool) async throws {
    actor Source: NNTPArticleSource {
        private(set) var requested: [String] = []
        func body(messageID: String) async throws -> [Data] {
            requested.append(messageID)
            let name = messageID == "parity@invalid" ? "test.par2" : "test.txt"
            return [Data("=ybegin line=128 size=1 name=\(name)".utf8), Data([107]), Data("=yend size=1".utf8)]
        }
        func close() async {}
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("Queue"))
    let job = DirectDownloadJob(title: "Example", destination: root.appendingPathComponent("Output"))
    try store.saveManifest(Data("""
        <nzb>
          <file subject='"test.txt" yEnc'><segments><segment number="1">payload@invalid</segment></segments></file>
          <file subject='"test.par2" yEnc'><segments><segment number="1">parity@invalid</segment></segments></file>
        </nzb>
        """.utf8), for: job)
    let source = Source()
    let run = try await DirectDownloadEngine(store: store).runForProcessing(
        job, servers: [.init(connections: 1) { source }], budget: nil, alwaysDownloadsPAR2: enabled)
    #expect(await source.requested.contains("parity@invalid") == enabled)
    #expect(FileManager.default.fileExists(atPath: run.directory.appendingPathComponent("test.par2").path) == enabled)
}

@Test func alternateNZBDoesNotReuseSegmentsOrAcceptUnrelatedFiles() async throws {
    actor Source: NNTPArticleSource {
        let bytes: [String: UInt8]
        init(_ bytes: [String: UInt8]) { self.bytes = bytes }
        func body(messageID: String) async throws -> [Data] {
            guard let byte = bytes[messageID] else { throw DirectNNTPError.serverRejected(430) }
            let name = messageID == "missing@invalid" ? "part2.bin" : "episode.bin"
            return [Data("=ybegin line=128 size=1 name=\(name)".utf8), Data([byte &+ 42]), Data("=yend size=1".utf8)]
        }
        func close() async {}
    }
    func manifest(_ name: String, _ id: String, addMissingFile: Bool) throws -> NZBFile {
        let missing = addMissingFile ? "<file subject='&quot;part2.bin&quot;'><segments><segment number='1'>missing@invalid</segment></segments></file>" : ""
        let first = "<file subject='&quot;\(name)&quot;'><segments><segment number='1'>\(id)</segment></segments></file>"
        return try NZBFile(data: Data(("<nzb>" + first + missing + "</nzb>").utf8), filename: "Example.nzb")
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("Queue"))
    let job = DirectDownloadJob(title: "Example", destination: root.appendingPathComponent("Output"))
    let original = try manifest("episode.bin", "first@invalid", addMissingFile: true)
    try store.saveManifest(original.data, for: job)
    let first = Source(["first@invalid": 65])
    let engine = DirectDownloadEngine(store: store)
    await #expect(throws: IncompleteUsenetDownload.self) {
        try await engine.runForProcessing(job, servers: [.init(connections: 1) { first }], budget: nil)
    }
    #expect(throws: RelayError.self) { try store.useAlternateManifest(original, for: job) }
    let unrelated = try manifest("other.bin", "second@invalid", addMissingFile: true)
    #expect(throws: RelayError.self) { try store.useAlternateManifest(unrelated, for: job) }
    let alternate = try manifest("episode.bin", "second@invalid", addMissingFile: true)
    try store.useAlternateManifest(alternate, for: job)
    let second = Source(["missing@invalid": 66])
    await #expect(throws: IncompleteUsenetDownload.self) {
        try await engine.runForProcessing(job, servers: [.init(connections: 1) { second }], budget: nil)
    }
    #expect(try store.manifestData(for: job.id) == alternate.data)
    let resumed = Source(["second@invalid": 67])
    let output = try await engine.runForProcessing(job, servers: [.init(connections: 1) { resumed }], budget: nil)
    #expect(try Data(contentsOf: output.directory.appendingPathComponent("episode.bin")) == Data([67]))
    #expect(try Data(contentsOf: output.directory.appendingPathComponent("part2.bin")) == Data([66]))
}

@Test(arguments: [false, true])
func availabilityCheckOnlyRequestsBodiesAfterAllNeededArticlesAreFound(_ complete: Bool) async throws {
    actor Source: NNTPArticleSource {
        let hasArticle: Bool
        let log: EventLog
        init(hasArticle: Bool, log: EventLog) { self.hasArticle = hasArticle; self.log = log }
        func checkArticle(messageID: String) async throws {
            await log.add("check-\(hasArticle)-\(messageID)")
            guard hasArticle || messageID == "par2@invalid" else { throw DirectNNTPError.serverRejected(430) }
        }
        func body(messageID: String) async throws -> [Data] {
            await log.add("body-\(messageID)")
            guard hasArticle else { throw DirectNNTPError.serverRejected(430) }
            return [Data("=ybegin line=128 size=1 name=example.txt".utf8), Data([107]), Data("=yend size=1".utf8)]
        }
        func close() async {}
    }
    actor EventLog {
        var events: [String] = []
        func add(_ value: String) { events.append(value) }
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("Queue"))
    let job = DirectDownloadJob(title: "Example", destination: root.appendingPathComponent("Output"))
    try store.saveManifest(Data("""
        <nzb>
          <file subject='"example.txt" yEnc'><segments><segment number="1" bytes="500">payload@invalid</segment></segments></file>
          <file subject='"example.vol0+1.par2" yEnc'><segments><segment number="1" bytes="100">par2@invalid</segment></segments></file>
        </nzb>
        """.utf8), for: job)
    let log = EventLog()
    let servers: [DirectDownloadEngine.ServerPool] = [
        .init(connections: 1) { Source(hasArticle: false, log: log) },
        .init(connections: 1) { Source(hasArticle: complete, log: log) }
    ]
    let engine = DirectDownloadEngine(store: store)
    var finished = false
    do {
        let result = try await engine.runForProcessing(
            job, servers: servers, budget: DownloadConnectionBudget(serverLimits: [1, 1]),
            par2: root.appendingPathComponent("unused"), checksAvailabilityBeforeDownload: true,
            onAvailabilityCheck: { await log.add("checking-\($0)") })
        #expect(FileManager.default.fileExists(atPath: result.directory.appendingPathComponent("example.txt").path))
        finished = true
    } catch IncompleteUsenetDownload.insufficientRecovery {
        #expect(!complete)
    }
    #expect(finished == complete)
    let events = await log.events
    #expect(events.first == "checking-true")
    #expect(events.contains("check-false-payload@invalid"))
    #expect(events.contains("check-false-par2@invalid") == !complete)
    let end = try #require(events.firstIndex(of: "checking-false"))
    #expect(events[..<end].allSatisfy { !$0.hasPrefix("body-") })
    #expect(events[(end + 1)...].contains("body-payload@invalid") == complete)
    #expect(!events.contains("body-par2@invalid"))
}
