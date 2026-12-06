import Foundation

/// A download's inputs and output location are fixed when it joins the queue.
public struct DirectDownloadJob: Codable, Identifiable, Sendable {
    public enum ProcessingMode: String, Codable, CaseIterable, Sendable {
        case standard, downloadOnly, downloadAndRepair
    }

    public enum State: String, Codable, Sendable { case queued, paused, failed, finished }
    public enum Priority: Int, Codable, Sendable, CaseIterable { case low, normal, high, immediate }

    public let id: UUID
    public let title: String
    public var destination: URL
    public var usesExactDestination: Bool?
    public var legacyDownloadDestination: URL?
    public var state: State
    public var error: String?
    public var category: String?
    public var categoryName: String?
    public var mediaKind: String?
    public var priority: Priority?
    public var completedAt: Date?
    public var followedNZBs: Int?
    public var effectivePriority: Priority { priority ?? .normal }
    public var startsAutomatically: Bool?
    public var downloadDestination: URL?
    public var usesDownloadWorkspace: Bool?
    public var usesDirectWrite: Bool?
    public var publishedOutput: URL?
    public var processingMode: ProcessingMode?
    public var effectiveProcessingMode: ProcessingMode { processingMode ?? .standard }

    public init(title: String, destination: URL) {
        id = UUID()
        self.title = title
        self.destination = destination
        state = .queued
    }

    public var output: URL { publishedOutput ?? releaseFolder(in: destination) }
    var downloadWorkspace: URL? {
        guard usesDownloadWorkspace == true, let downloadDestination else { return nil }
        return releaseFolder(in: downloadDestination, suffix: " (Download)")
    }

    public var downloadOutput: URL {
        if let downloadWorkspace {
            return downloadWorkspace.appendingPathComponent("Dateien", isDirectory: true)
        }
        guard let downloadDestination else { return releaseFolder(in: legacyDownloadDestination ?? destination) }
        return releaseFolder(in: downloadDestination, suffix: " (Download)")
    }

    private func releaseFolder(in destination: URL, suffix: String = "") -> URL {
        let cleaned = title.unicodeScalars.map { scalar in
            scalar == "/" || scalar == ":" || scalar == "\\" || CharacterSet.controlCharacters.contains(scalar)
                ? "_" : String(scalar)
        }.joined()
        let name = String(cleaned.prefix(64)).trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        let base = name.isEmpty ? "NZB" : name
        return destination.appendingPathComponent("\(base) [\(id.uuidString)]\(suffix)", isDirectory: true)
    }
}

/// Saves the queue and manifests and retains the segment cache for older jobs.
public struct DirectDownloadStore: Sendable {
    public let root: URL
    private var queueFile: URL { root.appendingPathComponent("queue.json") }
    private var cache: URL { root.appendingPathComponent("SegmentCache", isDirectory: true) }

    public init(root: URL) { self.root = root }

    public func removeRawFiles(for job: DirectDownloadJob) throws {
        guard job.state == .finished, let output = job.publishedOutput else {
            throw RelayError.message("The raw files can only be removed after successful extraction.")
        }
        let raw = job.downloadWorkspace ?? job.downloadOutput
        let rawPath = raw.resolvingSymlinksInPath().path
        let outputPath = output.resolvingSymlinksInPath().path
        let values = try output.resourceValues(forKeys: [.isDirectoryKey])
        guard values.isDirectory == true, outputPath != rawPath, !outputPath.hasPrefix(rawPath + "/") else {
            throw RelayError.message("The raw files can only be removed after successful extraction.")
        }
        try removeTemporaryFolder(raw, id: job.id)
    }

    public func discardUnfinishedFiles(for job: DirectDownloadJob) async throws {
        guard job.state != .finished, job.publishedOutput == nil else { return }
        let raw = job.downloadWorkspace ?? job.downloadOutput
        try removeTemporaryFolder(raw, id: job.id)
        try clearCache(for: job.id)
    }

    private func removeTemporaryFolder(_ raw: URL, id: UUID) throws {
        let fm = FileManager.default
        let cleanup = raw.deletingLastPathComponent()
            .appendingPathComponent(".nzbport-cleanup-\(id.uuidString)", isDirectory: true)
        if fm.fileExists(atPath: raw.path) { try fm.moveItem(at: raw, to: cleanup) }
        do { try fm.removeItem(at: cleanup) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { return }
        catch {
            // Finder can write .DS_Store while the last directory is being removed.
            guard (try? fm.contentsOfDirectory(atPath: cleanup.path)) == [".DS_Store"] else { throw error }
            try fm.removeItem(at: cleanup)
        }
    }

    public func loadQueue() throws -> [DirectDownloadJob] {
        do { return try JSONDecoder().decode([DirectDownloadJob].self, from: Data(contentsOf: queueFile)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    public func saveQueue(_ jobs: [DirectDownloadJob]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(jobs).write(to: queueFile, options: .atomic)
    }

    public func saveManifest(_ data: Data, for job: DirectDownloadJob) throws {
        _ = try DirectNZB(data: data)
        let dir = directory(for: job.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: dir.appendingPathComponent("source.nzb"), options: .atomic)
    }

    public func manifestData(for id: UUID) throws -> Data {
        try Data(contentsOf: directory(for: id).appendingPathComponent("source.nzb"), options: .mappedIfSafe)
    }

    fileprivate func manifest(for id: UUID) throws -> DirectNZB {
        try DirectNZB(data: manifestData(for: id))
    }

    fileprivate func directory(for id: UUID) -> URL {
        cache.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// Keep a completed job's persistent queue row, but drop its manifest and segment cache.
    public func clearCache(for id: UUID) throws {
        do { try FileManager.default.removeItem(at: directory(for: id)) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }
}

public struct DirectDownloadEngine: Sendable {
    public typealias SourceFactory = @Sendable () -> any NNTPArticleSource
    public typealias Progress = @Sendable (
        _ completedSegments: Int, _ totalSegments: Int, _ downloadedBytes: Int64,
        _ restoredSegments: Int, _ pendingCacheChecks: Int
    ) async -> Void

    public struct ServerPool: Sendable {
        public let connections: Int
        let makeSource: SourceFactory

        public init(server: NNTPServer, connections: Int) {
            self.init(connections: connections, makeSource: { DirectNNTP(server: server) })
        }

        init(connections: Int, makeSource: @escaping SourceFactory) {
            self.connections = min(max(connections, 1), 15)
            self.makeSource = makeSource
        }
    }

    public enum Completion: Sendable {
        case files(URL)
        case followNZB(NZBFile)
        case chooseFollowNZB([FollowNZBOption])
    }

    public struct FollowNZBOption: Sendable, Identifiable {
        public let name: String
        public let file: NZBFile
        public var id: UUID { file.id }
    }

    public enum ProcessingPhase: Sendable { case preparing, extracting, repairing, checkingDestination, copyingToDestination }
    public typealias ProcessingProgress = @Sendable (ProcessingPhase) async -> Void

    private let store: DirectDownloadStore

    public init(store: DirectDownloadStore) { self.store = store }

    public func run(_ job: DirectDownloadJob, servers: [ServerPool],
                    progress: Progress? = nil) async throws -> URL {
        try await run(job, servers: servers, budget: nil, progress: progress)
    }

    public func run(_ job: DirectDownloadJob, servers: [ServerPool],
                    budget: DownloadConnectionBudget?, isLookahead: Bool = false,
                    lookaheadGeneration: UInt64 = 0,
                    onConnectionReleased: (@Sendable () async -> Void)? = nil,
                    progress: Progress? = nil) async throws -> URL {
        try await runForProcessing(job, servers: servers, budget: budget, isLookahead: isLookahead,
                                   lookaheadGeneration: lookaheadGeneration,
                                   onConnectionReleased: onConnectionReleased, progress: progress).directory
    }

    public func runForProcessing(_ job: DirectDownloadJob, servers: [ServerPool],
                                 budget: DownloadConnectionBudget?, isLookahead: Bool = false,
                                 lookaheadGeneration: UInt64 = 0, unrar: URL? = nil, par2: URL? = nil,
                                 mayStartDirectUnpack: @escaping @Sendable () async -> Bool = { true },
                                 onDirectUnpackActivity: (@Sendable (Bool) async -> Void)? = nil,
                                 onConnectionReleased: (@Sendable () async -> Void)? = nil,
                                 onRepair: (@Sendable () async -> Void)? = nil,
                                 progress: Progress? = nil) async throws -> (directory: URL, preparedRAR: PreparedRARExtraction?) {
        guard job.destination.isFileURL,
              !job.destination.path.isEmpty, job.destination.path.hasPrefix("/") else {
            throw RelayError.message("Choose a local download folder.")
        }
        try Task.checkCancellation()
        // The entire output directory is published atomically in assemble. Its
        // per-job UUID also lets a restart recover if it stopped after that move.
        if FileManager.default.fileExists(atPath: job.downloadOutput.path) {
            let values = try job.downloadOutput.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw RelayError.message("The download destination is already occupied.")
            }
            return (job.downloadOutput, nil)
        }

        let manifest = try store.manifest(for: job.id)
        let cache = try segmentDirectory(for: job)
        let writer = job.usesDirectWrite == true ? DirectWriteStorage(directory: cache) : nil
        let repairTool = job.effectiveProcessingMode == .downloadAndRepair ? par2 : nil
        let volumes = job.effectiveProcessingMode == .standard && writer != nil && job.downloadWorkspace != nil && unrar != nil
            ? DirectRARExtraction.plan(for: manifest) : []
        let archiveFiles = volumes.map(\.fileIndex)
        let archiveFileSet = Set(archiveFiles)
        let orderedFiles = archiveFiles + manifest.files.indices.filter { !archiveFileSet.contains($0) }
        let prioritizedSegments = archiveFiles.reduce(0) { $0 + manifest.files[$1].segments.count }
        let work = orderedFiles.flatMap { index in
            manifest.files[index].segments.map { SegmentWork(file: index, segment: $0, cache: cache) }
        }
        async let preparedRAR: PreparedRARExtraction? = {
            guard !volumes.isEmpty, let writer, let unrar, let workspace = job.downloadWorkspace else { return nil }
            let prepared = await DirectRARExtraction.prepare(volumes: volumes, manifest: manifest, writer: writer, workspace: workspace, tool: unrar,
                                                           mayStart: mayStartDirectUnpack, onStart: { await onDirectUnpackActivity?(true) })
            await onDirectUnpackActivity?(false)
            return prepared
        }()
        // A RAR can finish before the remaining NZB files succeed. Discard its provisional output on failure.
        do {
            let damaged = try await fetchMissing(work, prioritizedSegments: prioritizedSegments, servers: servers,
                                                 budget: budget, isLookahead: isLookahead,
                                                 lookaheadGeneration: lookaheadGeneration,
                                                 onConnectionReleased: onConnectionReleased, progress: progress,
                                                 writer: writer, cache: cache, allowsRepair: repairTool != nil)
            try Task.checkCancellation()
            if let repairTool, !damaged.isEmpty {
                await onRepair?()
                try await assembleForRepair(manifest, cache: cache, job: job, writer: writer,
                                            damaged: damaged, tool: repairTool)
                return (job.downloadOutput, nil)
            }
            if let writer {
                let staging = try prepareAssembly(for: job)
                defer { try? FileManager.default.removeItem(at: staging) }
                for (index, file) in manifest.files.enumerated() {
                    try Task.checkCancellation()
                    try await writer.complete(file: index, manifest: file, in: staging)
                }
                try Task.checkCancellation()
                try FileManager.default.moveItem(at: staging, to: job.downloadOutput)
                await writer.markDownloadFinished()
                return (job.downloadOutput, await preparedRAR)
            }
            return (try assemble(manifest, cache: cache, job: job), nil)
        } catch {
            if let writer { await writer.markDownloadFailed() }
            await preparedRAR?.discard()
            throw error
        }
    }

    private func segmentDirectory(for job: DirectDownloadJob) throws -> URL {
        guard let workspace = job.downloadWorkspace else { return store.directory(for: job.id) }
        let cache = workspace.appendingPathComponent("Segmente", isDirectory: true)
        let fm = FileManager.default
        for directory in [workspace, cache] {
            if !fm.fileExists(atPath: directory.path) {
                try fm.createDirectory(at: directory, withIntermediateDirectories: directory == workspace)
            }
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw RelayError.message("The download destination is already occupied.")
            }
        }
        return cache
    }

    private func fetchMissing(_ work: [SegmentWork], prioritizedSegments: Int, servers: [ServerPool], budget: DownloadConnectionBudget?,
                              isLookahead: Bool, lookaheadGeneration: UInt64,
                              onConnectionReleased: (@Sendable () async -> Void)?,
                              progress: Progress?, writer: DirectWriteStorage?, cache: URL,
                              allowsRepair: Bool) async throws -> Set<Int> {
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: cache.path))
        let suffix = writer == nil ? "part" : "receipt"
        let cached = Set(work.indices.filter { names.contains(work[$0].cacheKey + "." + suffix) })
        let tracker = DirectDownloadProgress(total: work.count, cached: cached, report: progress)
        await progress?(0, work.count, 0, 0, cached.count)
        if servers.isEmpty {
            for index in work.indices {
                try Task.checkCancellation()
                guard cached.contains(index), await Self.restore(work[index], writer: writer) else {
                    throw RelayError.message("Enable at least one Usenet server.")
                }
                await tracker.advance(restoring: index)
            }
            return []
        }
        // Verify cached RAR segments in volume order too, so a resumed set can start unpacking early.
        // For ordinary files, begin missing requests before verifying cached payloads.
        let ordinary = work.indices.dropFirst(prioritizedSegments)
        var waiting = Array(work.indices.prefix(prioritizedSegments))
            + ordinary.filter { !cached.contains($0) } + ordinary.filter { cached.contains($0) }
        let maximum = servers.map(\.connections).max() ?? 1
        // Give each server a slot before adding its extra connections. Even
        // small NZBs can benefit from more than one server.
        let slots = (0..<maximum).flatMap { lane in
            servers.indices.filter { servers[$0].connections > lane }
        }
        var previousAttempts: [Int: Set<Int>] = [:]
        var missingResponses: [Int: Int] = [:]
        var repairableResponses: [Int: Int] = [:]
        var damaged = Set<Int>()
        var nextSlot = 0

        while !waiting.isEmpty {
            var assignments = Array(repeating: [Int](), count: servers.count)
            for index in waiting {
                try Task.checkCancellation()
                let attempted = previousAttempts[index] ?? []
                guard let offset = (0..<slots.count).first(where: {
                    !attempted.contains(slots[(nextSlot + $0) % slots.count])
                }) else {
                    throw RelayError.message("No active Usenet server could supply a required article.")
                }
                let chosen = (nextSlot + offset) % slots.count
                assignments[slots[chosen]].append(index)
                nextSlot = (chosen + 1) % slots.count
            }

            let failed = try await withThrowingTaskGroup(of: [FetchFailure].self) { workers in
                for (serverIndex, indices) in assignments.enumerated() where !indices.isEmpty {
                    let server = servers[serverIndex]
                    let count = min(server.connections, indices.count)
                    for lane in 0..<count {
                        workers.addTask {
                            try await Self.fetchLane(indices, lane: lane, laneCount: count, serverIndex: serverIndex,
                                                     server: server, work: work, tracker: tracker, writer: writer, cached: cached,
                                                     budget: budget, isLookahead: isLookahead,
                                                     lookaheadGeneration: lookaheadGeneration,
                                                     onConnectionReleased: onConnectionReleased)
                        }
                    }
                }
                var failures: [FetchFailure] = []
                for try await batch in workers { failures.append(contentsOf: batch) }
                return failures
            }
            waiting = []
            for failure in failed {
                previousAttempts[failure.index, default: []].insert(failure.server)
                if let error = failure.error as? DirectNNTPError,
                   case .serverRejected(let status) = error, status == 423 || status == 430 {
                    missingResponses[failure.index, default: 0] += 1
                }
                if failure.isRepairable { repairableResponses[failure.index, default: 0] += 1 }
                if previousAttempts[failure.index]?.count == servers.count {
                    if allowsRepair, repairableResponses[failure.index] == servers.count {
                        damaged.insert(work[failure.index].file)
                        continue
                    }
                    if missingResponses[failure.index] == servers.count {
                        throw RelayError.message("A required article is missing on all active Usenet servers.")
                    }
                    throw failure.error
                }
                waiting.append(failure.index)
            }
        }
        return damaged
    }

    private struct FetchFailure: Sendable {
        let index: Int
        let server: Int
        let error: any Error
        var isRepairable = false
    }

    private static func restore(_ item: SegmentWork, writer: DirectWriteStorage?) async -> Bool {
        if let writer { return await writer.restore(file: item.file, number: item.segment.number) }
        return (try? item.read()) != nil
    }

    private static func fetchLane(_ indices: [Int], lane: Int, laneCount: Int, serverIndex: Int, server: ServerPool,
                                  work: [SegmentWork], tracker: DirectDownloadProgress,
                                  writer: DirectWriteStorage?, cached: Set<Int>,
                                  budget: DownloadConnectionBudget?, isLookahead: Bool,
                                  lookaheadGeneration: UInt64,
                                  onConnectionReleased: (@Sendable () async -> Void)?) async throws -> [FetchFailure] {
        var connection: (any NNTPArticleSource)?
        var lease: DownloadConnectionBudget.Lease?
        var failures: [FetchFailure] = []
        var connectionError: (any Error)?

        func releaseConnection() async {
            let closedPhysicalConnection = connection != nil
            if let connection { await connection.close() }
            if let lease { await lease.release() }
            connection = nil
            lease = nil
            if closedPhysicalConnection { await onConnectionReleased?() }
        }

        do {
            for position in stride(from: lane, to: indices.count, by: laneCount) {
                try Task.checkCancellation()
                let index = indices[position]
                let item = work[index]
                if cached.contains(index) {
                    if await restore(item, writer: writer) {
                        await tracker.advance(restoring: index)
                        continue
                    }
                    await tracker.rejectCached(index)
                }
                if let connectionError {
                    failures.append(.init(index: index, server: serverIndex, error: connectionError))
                    continue
                }
                if connection == nil {
                    lease = try await budget?.acquire(serverIndex: serverIndex, isLookahead: isLookahead,
                                                      generation: lookaheadGeneration)
                    try Task.checkCancellation()
                    connection = server.makeSource()
                }
                guard let currentConnection = connection else { continue }
                let lines: [Data]
                do {
                    lines = try await currentConnection.body(messageID: item.segment.messageID)
                } catch DirectNNTPError.serverRejected(let status) where status == 423 || status == 430 {
                    failures.append(.init(index: index, server: serverIndex, error: DirectNNTPError.serverRejected(status),
                                          isRepairable: true))
                    if isLookahead, let budget,
                       await budget.shouldYieldLookahead(serverIndex: serverIndex, generation: lookaheadGeneration) {
                        await releaseConnection()
                    }
                    continue
                } catch {
                    try Task.checkCancellation()
                    if error is CancellationError { throw error }
                    connectionError = error
                    failures.append(.init(index: index, server: serverIndex, error: error))
                    await releaseConnection()
                    continue
                }
                let part: YEncPart
                do { part = try YEncPart.decode(lines) }
                catch {
                    failures.append(.init(index: index, server: serverIndex, error: error, isRepairable: true))
                    if isLookahead, let budget,
                       await budget.shouldYieldLookahead(serverIndex: serverIndex, generation: lookaheadGeneration) {
                        await releaseConnection()
                    }
                    continue
                }
                try Task.checkCancellation()
                if let writer {
                    try await writer.write(part, file: item.file, number: item.segment.number)
                } else {
                    try item.save(part)
                }
                await tracker.advance(downloadedBytes: part.data.count)
                if isLookahead, let budget,
                   await budget.shouldYieldLookahead(serverIndex: serverIndex, generation: lookaheadGeneration) {
                    await releaseConnection()
                }
            }
        } catch {
            await releaseConnection()
            throw error
        }
        await releaseConnection()
        return failures
    }

    private func prepareAssembly(for job: DirectDownloadJob) throws -> URL {
        let fm = FileManager.default
        let downloadFolder = job.downloadOutput.deletingLastPathComponent()
        try fm.createDirectory(at: downloadFolder, withIntermediateDirectories: true)
        let staging = downloadFolder.appendingPathComponent(".nzbport-\(job.id.uuidString)", isDirectory: true)
        // A previous app stop can leave an incomplete assembly. The job UUID
        // reserves this staging path; only this job can rebuild it.
        if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        return staging
    }

    private func assemble(_ manifest: DirectNZB, cache: URL, job: DirectDownloadJob) throws -> URL {
        let fm = FileManager.default
        let staging = try prepareAssembly(for: job)
        defer { try? fm.removeItem(at: staging) }
        var names = Set<String>()
        for (index, file) in manifest.files.enumerated() {
            try stageCachedFile(file, index: index, cache: cache, staging: staging, names: &names)
        }
        try Task.checkCancellation()
        try fm.moveItem(at: staging, to: job.downloadOutput)
        return job.downloadOutput
    }

    private func stageCachedFile(_ file: DirectNZB.File, index: Int, cache: URL, staging: URL,
                                 names: inout Set<String>) throws {
        let fm = FileManager.default
        try Task.checkCancellation()
        guard let first = file.segments.first else { throw Self.incomplete }
        let part = try SegmentWork(file: index, segment: first, cache: cache).read()
        let safeName = file.outputFilename(from: part.filename)
        guard !safeName.isEmpty, safeName != ".", safeName != "..", !safeName.contains("/"), !safeName.contains("\\"),
              names.insert(safeName.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
            throw RelayError.message("The download includes an invalid or duplicate filename.")
        }
        let url = staging.appendingPathComponent(safeName)
        guard fm.createFile(atPath: url.path, contents: nil) else {
            throw RelayError.message("Could not create the downloaded file.")
        }
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        var offset: Int64 = 0
        var checksumState = UInt32.max
        var expectedChecksum: UInt32?
        for segment in file.segments {
            try Task.checkCancellation()
            let next = try SegmentWork(file: index, segment: segment, cache: cache).read()
            guard next.totalSize == part.totalSize, next.offset == offset,
                  Int64(next.bytes.count) <= next.totalSize - offset else { throw Self.incomplete }
            if let crc = next.fullCRC32 {
                guard expectedChecksum == nil || expectedChecksum == crc else { throw Self.incomplete }
                expectedChecksum = crc
            }
            checksumState = YEncCRC32.update(next.bytes, state: checksumState)
            try output.write(contentsOf: next.bytes)
            offset += Int64(next.bytes.count)
        }
        guard offset == part.totalSize, expectedChecksum.map({ $0 == ~checksumState }) ?? true else {
            throw Self.incomplete
        }
        try output.synchronize()
    }

    private func assembleForRepair(_ manifest: DirectNZB, cache: URL, job: DirectDownloadJob,
                                   writer: DirectWriteStorage?, damaged: Set<Int>, tool: URL) async throws {
        let fm = FileManager.default
        let staging = try prepareAssembly(for: job)
        defer { try? fm.removeItem(at: staging) }
        let fragments = staging.appendingPathComponent(".repair-input", isDirectory: true)
        try fm.createDirectory(at: fragments, withIntermediateDirectories: false)
        var needed = Set<String>()
        var damagedNames = Set<String>()
        var names = Set<String>()
        var partials: [URL] = []
        for (index, file) in manifest.files.enumerated() {
            try Task.checkCancellation()
            if !damaged.contains(index) {
                if let writer {
                    try await writer.complete(file: index, manifest: file, in: staging, copy: true)
                } else {
                    try stageCachedFile(file, index: index, cache: cache, staging: staging, names: &names)
                }
                continue
            }
            let partial = fragments.appendingPathComponent(String(index))
            let name: String?
            if let writer {
                name = try await writer.copyPartial(file: index, manifest: file, to: partial)
            } else {
                name = try copyCachedPartial(file, index: index, cache: cache, to: partial)
            }
            guard let name, DirectPAR2.safeFilename(name) else { throw Self.incomplete }
            if URL(fileURLWithPath: name).pathExtension.lowercased() != "par2" {
                guard damagedNames.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                    throw RelayError.message("The download includes an invalid or duplicate filename.")
                }
                needed.insert(name)
                if fm.fileExists(atPath: partial.path) { partials.append(partial) }
            }
        }
        try await DirectPAR2.repair(in: staging, tool: tool, required: needed, fragments: partials, requiresRecovery: true)
        try fm.removeItem(at: fragments)
        try Task.checkCancellation()
        try fm.moveItem(at: staging, to: job.downloadOutput)
    }

    private func copyCachedPartial(_ file: DirectNZB.File, index: Int, cache: URL, to url: URL) throws -> String? {
        var name: String?
        var input: FileHandle?
        defer { try? input?.close() }
        for segment in file.segments {
            try Task.checkCancellation()
            guard let part = try? SegmentWork(file: index, segment: segment, cache: cache).read(),
                  part.offset >= 0, part.offset <= part.totalSize,
                  part.bytes.count <= part.totalSize - part.offset else { continue }
            if input == nil {
                guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw Self.incomplete }
                input = try FileHandle(forWritingTo: url)
                name = part.filename
            }
            try input?.seek(toOffset: UInt64(part.offset))
            try input?.write(contentsOf: part.bytes)
        }
        return name.map { file.outputFilename(from: $0) } ?? file.suggestedFilename
    }

    public func finish(_ job: DirectDownloadJob, using tool: URL, unrar: URL? = nil,
                       preparedRAR: PreparedRARExtraction? = nil, keepNFO: Bool = false, par2: URL? = nil,
                       extensionFilter: DownloadExtensionFilter = .init(), replacesFolderDots: Bool = false,
                       sorting: DownloadSorting = .init(), onPhase: ProcessingProgress? = nil) async throws -> Completion {
        let password = try store.manifest(for: job.id).archivePassword
        if let nested = try DirectArchiveExtraction.followNZBs(in: job.downloadOutput, title: job.title, password: password) {
            return nested
        }
        let archives = try DirectArchiveExtraction.entryArchives(in: job.downloadOutput)
        if job.effectiveProcessingMode != .standard {
            return try await DirectArchiveExtraction.finishWithoutUnpacking(job, archives: archives, tool: tool,
                                                                          par2: par2, password: password,
                                                                          replacesFolderDots: replacesFolderDots, onPhase: onPhase)
        }
        return try await DirectArchiveExtraction.finish(job, archives: archives, tool: tool, unrar: unrar,
                                                        preparedRAR: preparedRAR, password: password,
                                                        keepNFO: keepNFO, extensionFilter: extensionFilter,
                                                        replacesFolderDots: replacesFolderDots, sorting: sorting, onPhase: onPhase)
    }

    private static let incomplete = RelayError.message("The downloaded segments are incomplete or inconsistent.")
}

private struct SegmentWork: Sendable {
    let file: Int
    let segment: DirectNZB.File.Segment
    let cache: URL
    var cacheKey: String { "\(file)-\(segment.number)" }
    private var url: URL { cache.appendingPathComponent(cacheKey + ".part") }

    struct Record: Codable {
        let filename: String
        let offset: Int64
        let totalSize: Int64
        let bytes: Data
        let fullCRC32: UInt32?
    }

    func read() throws -> Record {
        try PropertyListDecoder().decode(Record.self, from: Data(contentsOf: url))
    }

    func save(_ part: YEncPart) throws {
        let record = Record(filename: part.filename, offset: part.offset, totalSize: part.totalSize,
                            bytes: part.data, fullCRC32: part.fullCRC32)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(record).write(to: url, options: .atomic)
    }
}

private actor DirectDownloadProgress {
    let total: Int
    let report: DirectDownloadEngine.Progress?
    var count = 0
    var downloadedBytes: Int64 = 0
    var restoredSegments = 0
    var pendingCache: Set<Int>

    init(total: Int, cached: Set<Int>, report: DirectDownloadEngine.Progress?) {
        self.total = total
        self.pendingCache = cached
        self.report = report
    }

    func advance(downloadedBytes bytes: Int = 0, restoring index: Int? = nil) async {
        count += 1
        if let index {
            pendingCache.remove(index)
            restoredSegments += 1
        }
        downloadedBytes += Int64(bytes)
        await report?(count, total, downloadedBytes, restoredSegments, pendingCache.count)
    }

    func rejectCached(_ index: Int) async {
        guard pendingCache.remove(index) != nil else { return }
        await report?(count, total, downloadedBytes, restoredSegments, pendingCache.count)
    }
}
