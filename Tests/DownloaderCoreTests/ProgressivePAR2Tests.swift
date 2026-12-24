import Foundation
import Testing
@testable import DownloaderCore

private struct ParityFixture {
    let root: URL
    let tool: URL
    let first = Data((0..<705).map { UInt8($0 % 251) })
    let second = Data((0..<813).map { UInt8(($0 + 90) % 251) })

    func create() async throws -> [URL] {
        let directory = root.appendingPathComponent("fixtures")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try first.write(to: directory.appendingPathComponent("sample.part01.rar"))
        try second.write(to: directory.appendingPathComponent("sample.part02.rar"))
        let process = Process()
        process.executableURL = tool
        process.currentDirectoryURL = directory
        process.arguments = ["c", "-q", "-s256", "-c4", "sample.par2", "sample.part01.rar", "sample.part02.rar"]
        process.standardOutput = FileHandle.nullDevice
        try await DirectArchiveExtraction.runProcess(process)
        try #require(process.terminationStatus == 0)
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "par2" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func article(_ data: Data, named name: String, offset: Int = 0, total: Int? = nil) -> [Data] {
        var lines: [Data] = []
        let part = offset == 0 ? 1 : 2
        if let total {
            lines = [Data("=ybegin part=\(part) total=2 line=128 size=\(total) name=\(name)".utf8),
                     Data("=ypart begin=\(offset + 1) end=\(offset + data.count)".utf8)]
        } else {
            lines = [Data("=ybegin line=128 size=\(data.count) name=\(name)".utf8)]
        }
        for start in stride(from: 0, to: data.count, by: 64) {
            var line = Data()
            for byte in data.dropFirst(start).prefix(64) {
                let shifted = byte &+ 42
                if [0, 10, 13, 61].contains(shifted) {
                    line.append(61)
                    line.append(shifted &+ 64)
                } else { line.append(shifted) }
            }
            lines.append(line)
        }
        lines.append(Data("=yend size=\(data.count)\(total == nil ? "" : " part=\(part)")".utf8))
        return lines
    }

    static func file(_ name: String, ids: [String]) -> String {
        let segments = ids.enumerated().map { "<segment number='\($0.offset + 1)'>\($0.element)</segment>" }
        return "<file subject='&quot;\(name)&quot; yEnc'><segments>\(segments.joined())</segments></file>"
    }
}

private func waitForFixture(_ check: () async -> Bool) async throws {
    let end = ContinuousClock.now.advanced(by: .seconds(5))
    while await !check() {
        guard ContinuousClock.now < end else { throw URLError(.timedOut) }
        try await Task.sleep(for: .milliseconds(50))
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"] != nil))
func progressivePAR2ChecksCoveredSlicesBeforeFileCompletes() async throws {
    let helpers = try #require(ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"])
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = ParityFixture(root: root, tool: URL(fileURLWithPath: helpers).appendingPathComponent("par2"))
    let parity = try #require(try await fixture.create().first)
    let name = "sample.part01.rar"
    let files = ParityFixture.file(name, ids: ["a@invalid", "b@invalid"])
        + ParityFixture.file("sample.par2", ids: ["par@invalid"])
    let manifest = try DirectNZB(data: Data("<nzb>\(files)</nzb>".utf8))
    let writer = DirectWriteStorage(directory: root)
    let verifier = ProgressivePAR2Verification(manifest: manifest, writer: writer, indexFiles: [1])
    let index = ParityFixture.article(try Data(contentsOf: parity), named: "sample.par2")
    try await writer.write(YEncPart.decode(index), file: 1, number: 1)
    let received = ParityFixture.article(Data(fixture.first.prefix(300)), named: name, total: fixture.first.count)
    try await writer.write(YEncPart.decode(received), file: 0, number: 1)
    let checking = Task { await verifier.run() }
    defer { checking.cancel() }
    try await waitForFixture { await verifier.verifiedSliceCount(for: 0) == 1 }
    #expect(await verifier.confirmation(for: 0) == nil)
    #expect(await !writer.isComplete(file: 0, manifest: manifest.files[0]))
    let remaining = ParityFixture.article(Data(fixture.first.dropFirst(300)), named: name, offset: 300, total: fixture.first.count)
    try await writer.write(YEncPart.decode(remaining), file: 0, number: 2)
    try await waitForFixture { await verifier.confirmation(for: 0) == true }
    #expect(await verifier.verifiedSliceCount(for: 0) == 3)
    await writer.markDownloadFinished()
    await checking.value
}

private actor GatedPAR2Articles: NNTPArticleSource {
    let articles: [String: [Data]]
    let gate: @Sendable (String) async throws -> Void
    private(set) var requests: [String] = []

    init(articles: [String: [Data]], gate: @escaping @Sendable (String) async throws -> Void) {
        self.articles = articles
        self.gate = gate
    }

    func body(messageID: String) async throws -> [Data] {
        requests.append(messageID)
        try await gate(messageID)
        guard let data = articles[messageID] else { throw DirectNNTPError.serverRejected(430) }
        return data
    }

    func close() async {}
}

enum ProgressivePAR2Scenario: CaseIterable, Sendable {
    case clean, damaged, disabled, missingIndex, noPAR2
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"] != nil), arguments: ProgressivePAR2Scenario.allCases)
func progressivePAR2GatesExtractionAndFallsBack(_ scenario: ProgressivePAR2Scenario) async throws {
    let helpers = try #require(ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"])
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = ParityFixture(root: root, tool: URL(fileURLWithPath: helpers).appendingPathComponent("par2"))
    let parities = try await fixture.create()
    let extractor = root.appendingPathComponent("unrar-test")
    try Data("""
    #!/bin/sh
    for argument do
        if [ "$argument" = "-vp" ]; then direct=yes; fi
        archive=$target
        target=$argument
    done
    test -f "$archive" || exit 10
    if [ "$direct" = "yes" ]; then
        printf 'ready' > "${target}first-opened"
        IFS= read -r reply || exit 11
        [ "$reply" = C ] || exit 12
        rm "${target}first-opened"
    fi
    cat "${archive%.part01.rar}.part02.rar" > "${target}extracted.txt"

    """.utf8).write(to: extractor)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: extractor.path)

    var job = DirectDownloadJob(title: "Fixture", destination: root.appendingPathComponent("output"))
    job.downloadDestination = root.appendingPathComponent("downloads")
    job.usesDownloadWorkspace = true
    job.usesDirectWrite = true
    let workspace = try #require(job.downloadWorkspace)
    let downloadOutput = job.downloadOutput
    let store = DirectDownloadStore(root: root.appendingPathComponent("queue"))
    let firstName = "sample.part01.rar"
    let secondName = "sample.part02.rar"
    var second = fixture.second
    if scenario == .damaged { second[300] ^= 0xff }
    var articles = ["first@invalid": ParityFixture.article(fixture.first, named: firstName),
                    "second@invalid": ParityFixture.article(second, named: secondName),
                    "tail@invalid": ParityFixture.article(Data([0]), named: "sample.nfo")]
    var files = ParityFixture.file(firstName, ids: ["first@invalid"])
        + ParityFixture.file(secondName, ids: ["second@invalid"])
        + ParityFixture.file("sample.nfo", ids: ["tail@invalid"])
    if scenario != .noPAR2 {
        for url in parities {
            let name = url.lastPathComponent
            let id = name + "@invalid"
            files += ParityFixture.file(name, ids: [id])
            if scenario != .missingIndex || name != "sample.par2" {
                articles[id] = ParityFixture.article(try Data(contentsOf: url), named: name)
            }
        }
    }
    try store.saveManifest(Data("<nzb>\(files)</nzb>".utf8), for: job)

    let source = GatedPAR2Articles(articles: articles) { id in
        guard scenario == .clean || scenario == .damaged || scenario == .noPAR2 else { return }
        @Sendable func scratch() -> URL? {
            (try? FileManager.default.contentsOfDirectory(at: workspace, includingPropertiesForKeys: nil))?
                .first { $0.lastPathComponent.hasPrefix(".direct-unpack-") }
        }
        if id == "second@invalid" {
            try await waitForFixture {
                guard let directory = scratch() else { return false }
                return FileManager.default.fileExists(atPath: directory.appendingPathComponent("output/first-opened").path)
            }
        } else if id == "tail@invalid" {
            try await waitForFixture {
                guard let directory = scratch() else { return scenario == .damaged }
                return FileManager.default.fileExists(atPath: directory.appendingPathComponent("output/extracted.txt").path)
            }
            #expect(!FileManager.default.fileExists(atPath: downloadOutput.path))
            if scenario == .damaged { #expect(scratch() == nil) }
        }
    }
    let engine = DirectDownloadEngine(store: store)
    let result = try await engine.runForProcessing(
        job, servers: [.init(connections: 1) { source }], budget: nil, unrar: extractor, par2: fixture.tool,
        onlyPostProcessesVerifiedJobs: true, verifiesPAR2DuringDownload: scenario != .disabled
    )
    defer { result.preparedRAR?.discard() }
    let startedEarly = scenario == .clean || scenario == .noPAR2
    #expect((result.preparedRAR != nil) == startedEarly)
    let requests = await source.requests
    #expect(requests.first == (scenario == .disabled || scenario == .noPAR2 ? "first@invalid" : "sample.par2@invalid"))
    #expect(try Data(contentsOf: result.directory.appendingPathComponent(secondName)) == fixture.second)
    let final = try await engine.finish(job, using: extractor, unrar: extractor, preparedRAR: result.preparedRAR)
    guard case .files(let directory) = final else { Issue.record("Expected extracted files"); return }
    #expect(try Data(contentsOf: directory.appendingPathComponent("extracted.txt")) == fixture.second)
}

private actor UnRARStartProbe {
    private(set) var started = 0
    func recordStart() { started += 1 }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NZBPORT_TEST_RAR_CREATOR"] != nil
    && ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"] != nil), arguments: [1, 2])
func progressivePAR2ExtractsWithBundledUnRAR(jobCount: Int) async throws {
    let helpers = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"]))
    let rar = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["NZBPORT_TEST_RAR_CREATOR"]))
    let unrar = helpers.appendingPathComponent("unrar")
    let par2 = helpers.appendingPathComponent("par2")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = root.appendingPathComponent("fixtures")
    try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
    let contents = Data((0..<18_913).map { UInt8($0 % 251) })
    try contents.write(to: fixture.appendingPathComponent("payload.txt"))
    let archive = Process()
    archive.executableURL = rar
    archive.currentDirectoryURL = fixture
    archive.arguments = ["a", "-cfg-", "-idq", "-m0", "-v8k", "sample.rar", "payload.txt"]
    archive.standardOutput = FileHandle.nullDevice
    try await DirectArchiveExtraction.runProcess(archive)
    try #require(archive.terminationStatus == 0)
    let parts = try FileManager.default.contentsOfDirectory(at: fixture, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "rar" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    try #require(parts.count > 1)
    let parity = Process()
    parity.executableURL = par2
    parity.currentDirectoryURL = fixture
    parity.arguments = ["c", "-q", "-s512", "-c2", "sample.par2"] + parts.map(\.lastPathComponent)
    parity.standardOutput = FileHandle.nullDevice
    try await DirectArchiveExtraction.runProcess(parity)
    try #require(parity.terminationStatus == 0)

    let store = DirectDownloadStore(root: root.appendingPathComponent("queue"))
    var articles: [String: [Data]] = [:]
    var files = ""
    let inputs = parts + [fixture.appendingPathComponent("sample.par2")]
    for (index, url) in inputs.enumerated() {
        let id = "file\(index)@invalid"
        files += ParityFixture.file(url.lastPathComponent, ids: [id])
        articles[id] = ParityFixture.article(try Data(contentsOf: url), named: url.lastPathComponent)
    }
    let manifest = Data("<nzb>\(files)</nzb>".utf8)
    let fixtureArticles = articles
    let remainingRARArticles = Set(parts.indices.dropFirst().map { "file\($0)@invalid" })
    let probe = UnRARStartProbe()
    let engine = DirectDownloadEngine(store: store)
    try await withThrowingTaskGroup(of: Void.self) { tasks in
        for index in 0..<jobCount {
            var job = DirectDownloadJob(title: "Fixture", destination: root.appendingPathComponent("output-\(index)"))
            job.downloadDestination = root.appendingPathComponent("downloads")
            job.usesDownloadWorkspace = true
            job.usesDirectWrite = true
            try store.saveManifest(manifest, for: job)
            tasks.addTask { [job] in
                let lookahead = index > 0
                let budget = DownloadConnectionBudget(serverLimits: [2])
                let held = lookahead ? try await budget.acquire(serverIndex: 0, isLookahead: false, generation: 0) : nil
                let generation = lookahead ? await budget.beginLookaheadGeneration() : 0
                let timeout = Task {
                    try await Task.sleep(for: .seconds(6))
                    await held?.release()
                }
                defer { timeout.cancel() }
                let source = GatedPAR2Articles(articles: fixtureArticles) { id in
                    if remainingRARArticles.contains(id) {
                        try await waitForFixture { await probe.started == jobCount }
                    }
                }
                let result = try await engine.runForProcessing(
                    job, servers: [.init(connections: lookahead ? 2 : 1) { source }],
                    budget: lookahead ? budget : nil, isLookahead: lookahead, lookaheadGeneration: generation,
                    unrar: unrar, par2: par2,
                    onlyPostProcessesVerifiedJobs: true, verifiesPAR2DuringDownload: true,
                    onDirectUnpackActivity: {
                        if $0 {
                            await probe.recordStart()
                            await held?.release()
                        }
                    }
                )
                let prepared = try #require(result.preparedRAR)
                defer { prepared.discard() }
                let final = try await engine.finish(job, using: unrar, unrar: unrar, preparedRAR: prepared)
                guard case .files(let directory) = final else { Issue.record("Expected extracted files"); return }
                #expect(try Data(contentsOf: directory.appendingPathComponent("payload.txt")) == contents)
            }
        }
        try await tasks.waitForAll()
    }
}
