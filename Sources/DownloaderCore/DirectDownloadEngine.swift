import Foundation
import CryptoKit
import Synchronization

/// A queued download retains its raw-file location when its display name changes.
public struct DirectDownloadJob: Codable, Identifiable, Sendable {
    public enum ProcessingMode: String, Codable, CaseIterable, Sendable {
        case standard, downloadOnly, downloadAndRepair
    }

    public enum State: String, Codable, Sendable { case queued, paused, failed, finished }
    public enum Priority: Int, Codable, Sendable, CaseIterable { case low, normal, high, immediate }

    public let id: UUID
    public private(set) var title: String
    private var downloadTitle: String?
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
    public var searchHeader: String?
    public var searchGroups: [String]?
    public var searchTitle: String?
    public var searchProvider: String?
    public var processingMode: ProcessingMode?
    /// Entered by the user; takes precedence over the password in the NZB.
    public var archivePassword: String?
    public var needsArchivePassword: Bool?
    public var effectiveProcessingMode: ProcessingMode { processingMode ?? .standard }

    public init(title: String, destination: URL) {
        id = UUID()
        self.title = title
        self.destination = destination
        state = .queued
    }

    public static func validatedTitle(_ input: String) -> String? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...255).contains(name.utf8.count), name.rangeOfCharacter(from: .controlCharacters) == nil,
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\")) == nil,
              !name.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).isEmpty else { return nil }
        return name
    }

    public mutating func rename(to name: String) {
        if downloadTitle == nil { downloadTitle = title }
        title = name
    }

    public var output: URL { publishedOutput ?? releaseFolder(in: destination) }
    var downloadWorkspace: URL? {
        guard usesDownloadWorkspace == true, let downloadDestination else { return nil }
        return releaseFolder(in: downloadDestination, suffix: " (Download)", name: downloadTitle)
    }

    public var downloadOutput: URL {
        if let downloadWorkspace {
            return downloadWorkspace.appendingPathComponent("Dateien", isDirectory: true)
        }
        guard let downloadDestination else { return releaseFolder(in: legacyDownloadDestination ?? destination, name: downloadTitle) }
        return releaseFolder(in: downloadDestination, suffix: " (Download)", name: downloadTitle)
    }

    private func releaseFolder(in destination: URL, suffix: String = "", name: String? = nil) -> URL {
        let cleaned = (name ?? title).unicodeScalars.map { scalar in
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

    public func resetDownloadData(for jobs: [DirectDownloadJob]) async throws {
        let completedOutputs = jobs.filter { $0.state == .finished || $0.publishedOutput != nil }.map {
            $0.output.resolvingSymlinksInPath().path
        }
        let cachePath = cache.resolvingSymlinksInPath().path
        guard !completedOutputs.contains(where: { $0 == cachePath || $0.hasPrefix(cachePath + "/") }) else {
            throw RelayError.message("The cache contains a completed download and could not be cleared.")
        }

        for job in jobs {
            guard let workspace = job.downloadWorkspace else { continue }
            if job.state != .finished && job.publishedOutput == nil {
                let path = workspace.resolvingSymlinksInPath().path
                guard !completedOutputs.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) else { continue }
                try await discardUnfinishedFiles(for: job)
            } else {
                let segments = workspace.appendingPathComponent("Segmente", isDirectory: true)
                let path = segments.resolvingSymlinksInPath().path
                guard !completedOutputs.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) else { continue }
                do { try FileManager.default.removeItem(at: segments) }
                catch let error as CocoaError where error.code == .fileNoSuchFile { }
            }
        }
        do { try FileManager.default.removeItem(at: cache) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
        try saveQueue([])
    }

    public struct QueueState: Codable, Sendable {
        public let jobs: [DirectDownloadJob]
        public let watchedImports: Set<String>
    }

    public func loadQueue() throws -> [DirectDownloadJob] { try loadQueueState().jobs }

    public func loadQueueState() throws -> QueueState {
        let data: Data
        do { data = try Data(contentsOf: queueFile) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return QueueState(jobs: [], watchedImports: [])
        }
        let decoder = JSONDecoder()
        if let legacy = try? decoder.decode([DirectDownloadJob].self, from: data) {
            return QueueState(jobs: legacy, watchedImports: [])
        }
        return try decoder.decode(QueueState.self, from: data)
    }

    public func saveQueue(_ jobs: [DirectDownloadJob], watchedImports: Set<String> = []) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        let data = try watchedImports.isEmpty ? encoder.encode(jobs)
            : encoder.encode(QueueState(jobs: jobs, watchedImports: watchedImports))
        try data.write(to: queueFile, options: .atomic)
    }

    public func saveManifest(_ data: Data, for job: DirectDownloadJob) throws {
        _ = try DirectNZB(data: data)
        let dir = directory(for: job.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: dir.appendingPathComponent("source.nzb"), options: .atomic)
    }

    public func manifestData(for id: UUID) throws -> Data {
        try currentManifest(for: id).data
    }

    private func originalManifestData(for id: UUID) throws -> Data {
        try Data(contentsOf: directory(for: id).appendingPathComponent("source.nzb"), options: .mappedIfSafe)
    }

    private func alternateManifestURL(for id: UUID) -> URL {
        directory(for: id).appendingPathComponent("alternate.nzb")
    }

    fileprivate func currentManifest(for id: UUID) throws -> (data: Data, isAlternate: Bool) {
        do { return (try Data(contentsOf: alternateManifestURL(for: id), options: .mappedIfSafe), true) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return (try originalManifestData(for: id), false)
        }
    }

    fileprivate func manifest(for id: UUID) throws -> DirectNZB {
        try DirectNZB(data: manifestData(for: id))
    }

    public func alternateSearchLink(for job: DirectDownloadJob) throws -> NZBLink {
        let original = try DirectNZB(data: originalManifestData(for: job.id))
        let title = job.searchTitle ?? job.title
        var uri = URLComponents()
        uri.scheme = "nzblnk"
        uri.queryItems = [URLQueryItem(name: "h", value: job.searchHeader ?? title),
                          URLQueryItem(name: "t", value: title)]
            + (job.searchGroups ?? []).map { URLQueryItem(name: "g", value: $0) }
        if let password = job.archivePassword ?? original.archivePassword {
            uri.queryItems?.append(URLQueryItem(name: "p", value: password))
        }
        uri.percentEncodedQuery = uri.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return try NZBLink(uri.string ?? "")
    }

    public func useAlternateManifest(_ candidate: NZBFile, for job: DirectDownloadJob) throws {
        let original = try DirectNZB(data: originalManifestData(for: job.id))
        let proposed = try DirectNZB(data: candidate.data)
        let current = try manifest(for: job.id)
        guard let names = original.payloadFilenames, names == proposed.payloadFilenames else {
            throw RelayError.message("The alternative NZB could not be verified as the same release.")
        }
        guard !proposed.hasSameArticles(as: original), !proposed.hasSameArticles(as: current) else {
            throw RelayError.message("The alternative NZB references the same Usenet articles.")
        }
        try candidate.data.write(to: alternateManifestURL(for: job.id), options: .atomic)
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

public enum IncompleteUsenetDownload: Error, LocalizedError {
    case missingArticles, unavailableRecovery, insufficientRecovery

    public var errorDescription: String? {
        let message: String.LocalizationValue = switch self {
        case .missingArticles: "A required article is missing on all active Usenet servers."
        case .unavailableRecovery: "No PAR2 recovery files are available to repair this download."
        case .insufficientRecovery: "The available PAR2 files could not repair this download."
        }
        return Localization.string(message, table: "Errors")
    }
}

public struct DirectDownloadEngine: Sendable {
    public typealias SourceFactory = @Sendable () -> any NNTPArticleSource
    public typealias Progress = @Sendable (
        _ completedSegments: Int, _ totalSegments: Int, _ downloadedBytes: Int64,
        _ restoredSegments: Int, _ pendingCacheChecks: Int
    ) async -> Void

    public final class FileActivity: Sendable {
        public struct FileProgress: Equatable, Sendable {
            public fileprivate(set) var activeConnections = 0
            public fileprivate(set) var completedSegments = 0
        }

        private let files = Mutex<[Int: FileProgress]>([:])

        public init() {}

        public var snapshot: [Int: FileProgress] { files.withLock { $0 } }

        public func reset() { files.withLock { $0.removeAll() } }

        fileprivate func begin(file: Int) {
            files.withLock { $0[file, default: FileProgress()].activeConnections += 1 }
        }

        fileprivate func end(file: Int) {
            files.withLock { $0[file, default: FileProgress()].activeConnections -= 1 }
        }

        fileprivate func completeSegment(file: Int) {
            files.withLock { $0[file, default: FileProgress()].completedSegments += 1 }
        }
    }

    public struct ServerPool: Sendable {
        public let connections: Int
        let makeSource: SourceFactory
        let configuredServer: NNTPServer?
        /// Used only for articles that a regular server reported as missing or damaged.
        let isReserve: Bool
        let onReceive: (@Sendable (Int) -> Void)?

        public init(server: NNTPServer, connections: Int, isReserve: Bool = false,
                    onReceive: (@Sendable (Int) -> Void)? = nil) {
            self.init(connections: connections, configuredServer: server, isReserve: isReserve,
                      onReceive: onReceive) { DirectNNTP(server: server) }
        }

        init(connections: Int, configuredServer: NNTPServer? = nil, isReserve: Bool = false,
             onReceive: (@Sendable (Int) -> Void)? = nil, makeSource: @escaping SourceFactory) {
            self.isReserve = isReserve
            self.onReceive = onReceive
            self.connections = min(max(connections, 1), 15)
            self.configuredServer = configuredServer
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

    public enum ProcessingPhase: Sendable { case checkingAvailability, preparing, extracting, repairing, checkingDestination, copyingToDestination }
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
                                 alwaysDownloadsPAR2: Bool = false, checksAvailabilityBeforeDownload: Bool = false,
                                 onlyPostProcessesVerifiedJobs: Bool = false,
                                 verifiesPAR2DuringDownload: Bool = false,
                                 onAvailabilityCheck: (@Sendable (Bool) async -> Void)? = nil,
                                 mayStartDirectUnpack: @escaping @Sendable () async -> Bool = { true },
                                 onDirectUnpackActivity: (@Sendable (Bool) async -> Void)? = nil,
                                 onConnectionReleased: (@Sendable () async -> Void)? = nil,
                                 onRepair: (@Sendable () async -> Void)? = nil,
                                 fileActivity: FileActivity? = nil,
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

        let source = try store.currentManifest(for: job.id)
        let manifest = try DirectNZB(data: source.data)
        let segmentRoot = try segmentDirectory(for: job)
        let cache: URL
        if source.isAlternate {
            // Segment receipts are indexed by file and segment number and cannot be shared across manifests.
            let key = SHA256.hash(data: source.data).map { String(format: "%02x", $0) }.joined()
            cache = segmentRoot.appendingPathComponent("alternate-" + key, isDirectory: true)
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            let values = try cache.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw RelayError.message("The download destination is already occupied.")
            }
        } else {
            cache = segmentRoot
        }
        let writer = DirectWriteStorage(directory: cache)
        let repairTool = job.effectiveProcessingMode == .downloadOnly ? nil : par2
        let parityFiles = Set(manifest.files.indices.filter { manifest.files[$0].isPAR2 })
        let parityOrder = parityFiles.sorted { lhs, rhs in
            let left = manifest.files[lhs]
            let right = manifest.files[rhs]
            if left.isPAR2Volume != right.isPAR2Volume { return !left.isPAR2Volume }
            return (left.declaredBytes ?? .max, lhs) < (right.declaredBytes ?? .max, rhs)
        }
        let paritySets = Dictionary(grouping: parityOrder) { index in
            DirectPAR2.setName(manifest.files[index].suggestedFilename ?? "")
        }
        let hasPayload = parityFiles.count < manifest.files.count
        let verifiesEarly = verifiesPAR2DuringDownload && hasPayload && !parityFiles.isEmpty
            && job.effectiveProcessingMode != .downloadOnly
        let verifiesBeforeProcessing = verifiesEarly
            || (onlyPostProcessesVerifiedJobs && job.effectiveProcessingMode == .standard)
        let expectedSets = verifiesBeforeProcessing && hasPayload ? Set(paritySets.keys) : []
        let initialParity = Set(paritySets.values.compactMap(\.first))
        let indexFiles = verifiesEarly ? parityOrder.filter(initialParity.contains) : []
        let progressive = verifiesEarly && repairTool != nil
            ? ProgressivePAR2Verification(manifest: manifest, writer: writer, indexFiles: indexFiles)
            : nil
        let skipped: Set<Int>
        if !alwaysDownloadsPAR2 && hasPayload {
            skipped = expectedSets.isEmpty ? parityFiles : parityFiles.subtracting(initialParity)
        } else {
            skipped = []
        }
        let volumes = job.effectiveProcessingMode == .standard && (expectedSets.isEmpty || progressive != nil)
            && job.downloadWorkspace != nil && unrar != nil
            ? DirectRARExtraction.plan(for: manifest) : []
        let archiveFiles = volumes.map(\.fileIndex)
        let priorityFiles = indexFiles + archiveFiles
        let priorityFileSet = Set(priorityFiles)
        let orderedFiles = priorityFiles + manifest.files.indices.filter {
            !priorityFileSet.contains($0) && !skipped.contains($0)
        }
        let prioritizedSegments = priorityFiles.reduce(0) { $0 + manifest.files[$1].segments.count }
        func segments(of files: [Int]) -> [SegmentWork] {
            files.flatMap { index in
                manifest.files[index].segments.map { SegmentWork(file: index, segment: $0) }
            }
        }
        let work = segments(of: orderedFiles)
        if checksAvailabilityBeforeDownload {
            func check(_ entries: [SegmentWork]) async throws -> Set<Int> {
                try await fetchMissing(
                    entries, prioritizedSegments: 0, servers: servers, budget: budget,
                    isLookahead: isLookahead, lookaheadGeneration: lookaheadGeneration,
                    onConnectionReleased: onConnectionReleased, progress: nil, writer: writer, cache: cache,
                    allowsRepair: true, fileActivity: nil, checksAvailability: true)
            }
            await onAvailabilityCheck?(true)
            do {
                let payload = work.filter { !parityFiles.contains($0.file) }
                let needsCheck = alwaysDownloadsPAR2 || payload.isEmpty ? work : payload
                let missing = try await check(needsCheck)
                if !missing.isEmpty, repairTool == nil { throw IncompleteUsenetDownload.missingArticles }
                let missingPayload = missing.map { needsCheck[$0] }.filter { !parityFiles.contains($0.file) }
                if !missing.isEmpty && payload.isEmpty { throw IncompleteUsenetDownload.missingArticles }

                // An unnamed file might be PAR2 and makes the estimate inconclusive.
                if !missingPayload.isEmpty,
                   payload.allSatisfy({ manifest.files[$0.file].suggestedFilename != nil }) {
                    let recovery = segments(of: parityFiles.sorted())
                    let badRecoveryFiles: Set<Int>
                    if alwaysDownloadsPAR2 {
                        badRecoveryFiles = Set(missing.map { needsCheck[$0].file }).intersection(parityFiles)
                    } else {
                        badRecoveryFiles = Set(try await check(recovery).map { recovery[$0].file })
                    }
                    let usableRecovery = recovery.filter { !badRecoveryFiles.contains($0.file) }
                    if usableRecovery.isEmpty { throw IncompleteUsenetDownload.unavailableRecovery }
                    if let needed = Self.totalBytes(missingPayload), let available = Self.totalBytes(usableRecovery),
                       available < needed {
                        throw IncompleteUsenetDownload.insufficientRecovery
                    }
                }
            } catch {
                await onAvailabilityCheck?(false)
                throw error
            }
            await onAvailabilityCheck?(false)
        }
        async let earlyVerification: Void? = progressive?.run()
        async let preparedRAR: PreparedRARExtraction? = {
            guard !volumes.isEmpty, let unrar, let workspace = job.downloadWorkspace else { return nil }
            let prepared = await DirectRARExtraction.prepare(volumes: volumes, manifest: manifest, writer: writer, workspace: workspace, tool: unrar,
                                                           password: job.archivePassword ?? manifest.archivePassword,
                                                           mayStart: mayStartDirectUnpack, authorizeVolume: { index in
                guard let progressive else { return true }
                return await progressive.confirmation(for: index)
            }, onStart: { await onDirectUnpackActivity?(true) })
            await onDirectUnpackActivity?(false)
            return prepared
        }()
        // A RAR can finish before the remaining NZB files succeed. Discard its provisional output on failure.
        do {
            let missing = try await fetchMissing(work, prioritizedSegments: prioritizedSegments, servers: servers,
                                                 budget: budget, isLookahead: isLookahead,
                                                 lookaheadGeneration: lookaheadGeneration,
                                                 onConnectionReleased: onConnectionReleased, progress: progress,
                                                 writer: writer, cache: cache, allowsRepair: repairTool != nil,
                                                 fileActivity: fileActivity)
            try Task.checkCancellation()
            if verifiesEarly && repairTool == nil {
                throw RelayError.message("The PAR2 helper is missing from this build of NZBPort Downloader.")
            }
            let damaged = Set(missing.map { work[$0].file })
            let omitted = repairTool == nil ? skipped : skipped.union(damaged.intersection(parityFiles))
            let brokenPayload = damaged.subtracting(parityFiles)
            func recover(using tool: URL) async throws {
                if verifiesEarly { await writer.markDownloadFailed() }
                try await assembleForRepair(
                    manifest, job: job, writer: writer, damaged: brokenPayload,
                    skipping: omitted, recovery: parityOrder.filter { skipped.contains($0) },
                    tool: tool, expectedSets: expectedSets
                ) { index in
                    let failed = try await fetchMissing(
                        segments(of: [index]), prioritizedSegments: 0, servers: servers,
                        budget: budget, isLookahead: isLookahead, lookaheadGeneration: lookaheadGeneration,
                        onConnectionReleased: onConnectionReleased, progress: nil, writer: writer, cache: cache,
                        allowsRepair: true, fileActivity: fileActivity)
                    return failed.isEmpty
                }
            }

            var repaired = false
            if !brokenPayload.isEmpty, let repairTool {
                await onRepair?()
                try await recover(using: repairTool)
                repaired = true
            } else {
                do {
                    let staging = try prepareAssembly(for: job)
                    defer { try? FileManager.default.removeItem(at: staging) }
                    for (index, file) in manifest.files.enumerated() where !omitted.contains(index) {
                        try Task.checkCancellation()
                        try await writer.complete(file: index, manifest: file, in: staging,
                                                  useNZBParityName: repairTool != nil)
                    }
                    if job.effectiveProcessingMode != .downloadOnly {
                        try DirectDeobfuscation.deobfuscateWithPAR2(in: staging)
                    }
                    if verifiesBeforeProcessing, hasPayload, let repairTool {
                        if !expectedSets.isEmpty { await onRepair?() }
                        try await DirectPAR2.repair(in: staging, tool: repairTool, expectedSets: expectedSets, verifyOnly: true)
                    }
                    try Task.checkCancellation()
                    try FileManager.default.moveItem(at: staging, to: job.downloadOutput)
                } catch let error as IncompleteUsenetDownload {
                    guard verifiesBeforeProcessing, let repairTool else { throw error }
                    try await recover(using: repairTool)
                    repaired = true
                }
            }
            await writer.markDownloadFinished()
            _ = await earlyVerification
            if repaired {
                await preparedRAR?.discard()
                return (job.downloadOutput, nil)
            }
            return (job.downloadOutput, await preparedRAR)
        } catch {
            await writer.markDownloadFailed()
            _ = await earlyVerification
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
                              progress: Progress?, writer: DirectWriteStorage, cache: URL,
                              allowsRepair: Bool, fileActivity: FileActivity?,
                              checksAvailability: Bool = false) async throws -> Set<Int> {
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: cache.path))
        let cached = Set(work.indices.filter { names.contains(work[$0].cacheKey + ".receipt") })
        let tracker = DirectDownloadProgress(total: work.count, cached: cached, report: progress)
        await progress?(0, work.count, 0, 0, cached.count)
        if servers.isEmpty {
            for index in work.indices {
                try Task.checkCancellation()
                guard cached.contains(index), await Self.restore(work[index], writer: writer) else {
                    throw RelayError.message("Enable at least one Usenet server.")
                }
                fileActivity?.completeSegment(file: work[index].file)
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
        // Reserve servers wait for missing articles, unless no regular server is active.
        let reserve = servers.allSatisfy(\.isReserve) ? [] : Set(servers.indices.filter { servers[$0].isReserve })
        let regularCount = servers.count - reserve.count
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
                let needsReserve = attempted.subtracting(reserve).count == regularCount
                guard let offset = (0..<slots.count).first(where: {
                    let server = slots[(nextSlot + $0) % slots.count]
                    return !attempted.contains(server) && reserve.contains(server) == needsReserve
                }) else {
                    throw RelayError.message("No active Usenet server could supply a required article.")
                }
                let chosen = (nextSlot + offset) % slots.count
                assignments[slots[chosen]].append(index)
                nextSlot = (chosen + 1) % slots.count
            }

            let failed = try await withThrowingTaskGroup(of: [FetchFailure].self) { workers in
                var sharedAssignments: [Int: DirectSegmentAssignments] = [:]
                for (serverIndex, indices) in assignments.enumerated() where !indices.isEmpty {
                    let server = servers[serverIndex]
                    let count = min(server.connections, indices.count)
                    // A follow-up job may get only some of the server's connections at first.
                    // Let those workers finish its earliest volumes without waiting on other lanes.
                    let shared = isLookahead && prioritizedSegments > 0 ? DirectSegmentAssignments(indices) : nil
                    sharedAssignments[serverIndex] = shared
                    for lane in 0..<count {
                        workers.addTask {
                            try await Self.fetchLane(indices, lane: lane, laneCount: count, serverIndex: serverIndex,
                                                     server: server, work: work, tracker: tracker, writer: writer, cached: cached,
                                                     budget: budget, isLookahead: isLookahead,
                                                     lookaheadGeneration: lookaheadGeneration,
                                                     onConnectionReleased: onConnectionReleased, fileActivity: fileActivity,
                                                     checksAvailability: checksAvailability, shared: shared)
                        }
                    }
                }
                var failures: [FetchFailure] = []
                for try await batch in workers { failures.append(contentsOf: batch) }
                for (serverIndex, shared) in sharedAssignments {
                    let pending = await shared.pending
                    guard !pending.isEmpty else { continue }
                    // Workers that lose their connection leave unclaimed articles for the
                    // surviving workers. If all connections fail, retry on the other servers.
                    let error = failures.first { $0.server == serverIndex && !$0.isRepairable }?.error
                        ?? RelayError.message("No active Usenet server could supply a required article.")
                    failures.append(contentsOf: pending.map { FetchFailure(index: $0, server: serverIndex, error: error) })
                }
                return failures
            }
            waiting = []
            for failure in failed {
                previousAttempts[failure.index, default: []].insert(failure.server)
                // An unreachable or used-up reserve server must not prevent a repair with PAR2.
                let isReserve = reserve.contains(failure.server)
                if isReserve {
                    missingResponses[failure.index, default: 0] += 1
                } else if let error = failure.error as? DirectNNTPError,
                          case .serverRejected(let status) = error, status == 423 || status == 430 {
                    missingResponses[failure.index, default: 0] += 1
                }
                if failure.isRepairable || isReserve { repairableResponses[failure.index, default: 0] += 1 }
                if previousAttempts[failure.index]?.count == servers.count {
                    if allowsRepair, repairableResponses[failure.index] == servers.count {
                        damaged.insert(failure.index)
                        continue
                    }
                    if missingResponses[failure.index] == servers.count {
                        throw IncompleteUsenetDownload.missingArticles
                    }
                    throw failure.error
                }
                // A lost connection or rejected login must not move the whole download to a reserve server.
                if !reserve.isEmpty, repairableResponses[failure.index] == nil,
                   previousAttempts[failure.index]?.subtracting(reserve).count == regularCount {
                    throw failure.error
                }
                waiting.append(failure.index)
            }
        }
        return damaged
    }

    private static func totalBytes(_ work: [SegmentWork]) -> Double? {
        var total = 0.0
        for item in work {
            guard let bytes = item.segment.declaredBytes else { return nil }
            total += Double(bytes)
        }
        return total
    }

    private struct FetchFailure: Sendable {
        let index: Int
        let server: Int
        let error: any Error
        var isRepairable = false
    }

    private static func restore(_ item: SegmentWork, writer: DirectWriteStorage) async -> Bool {
        await writer.restore(file: item.file, number: item.segment.number)
    }

    private static func fetchLane(_ indices: [Int], lane: Int, laneCount: Int, serverIndex: Int, server: ServerPool,
                                  work: [SegmentWork], tracker: DirectDownloadProgress,
                                  writer: DirectWriteStorage, cached: Set<Int>,
                                  budget: DownloadConnectionBudget?, isLookahead: Bool,
                                  lookaheadGeneration: UInt64,
                                  onConnectionReleased: (@Sendable () async -> Void)?,
                                  fileActivity: FileActivity?, checksAvailability: Bool,
                                  shared: DirectSegmentAssignments?) async throws -> [FetchFailure] {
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
            var positions = stride(from: lane, to: indices.count, by: laneCount).makeIterator()
            while true {
                try Task.checkCancellation()
                let index: Int
                if let shared {
                    guard !(await shared.pending.isEmpty) else { break }
                    if lease == nil {
                        lease = try await budget?.acquire(serverIndex: serverIndex, isLookahead: isLookahead,
                                                          generation: lookaheadGeneration)
                        try Task.checkCancellation()
                    }
                    guard let next = await shared.next() else { break }
                    index = next
                } else {
                    guard let position = positions.next() else { break }
                    index = indices[position]
                }
                let item = work[index]
                if cached.contains(index) {
                    if await restore(item, writer: writer) {
                        fileActivity?.completeSegment(file: item.file)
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
                    if lease == nil {
                        lease = try await budget?.acquire(serverIndex: serverIndex, isLookahead: isLookahead,
                                                          generation: lookaheadGeneration)
                        try Task.checkCancellation()
                    }
                    connection = server.makeSource()
                }
                guard let currentConnection = connection else { continue }
                let lines: [Data]
                do {
                    fileActivity?.begin(file: item.file)
                    defer { fileActivity?.end(file: item.file) }
                    if checksAvailability {
                        try await currentConnection.checkArticle(messageID: item.segment.messageID)
                        lines = []
                    } else {
                        lines = try await currentConnection.body(messageID: item.segment.messageID)
                        server.onReceive?(lines.reduce(0) { $0 + $1.count + 2 })
                    }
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
                    if shared != nil { break }
                    continue
                }
                if checksAvailability {
                    await tracker.advance()
                } else {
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
                    try await writer.write(part, file: item.file, number: item.segment.number)
                    fileActivity?.completeSegment(file: item.file)
                    try await DownloadRateLimit.shared.consume(part.data.count)
                    await tracker.advance(downloadedBytes: part.data.count)
                }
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

    private func assembleForRepair(_ manifest: DirectNZB, job: DirectDownloadJob,
                                   writer: DirectWriteStorage, damaged: Set<Int>, skipping: Set<Int>,
                                   recovery: [Int], tool: URL, expectedSets: Set<String>,
                                   fetchParity: (Int) async throws -> Bool) async throws {
        let fm = FileManager.default
        let staging = try prepareAssembly(for: job)
        defer { try? fm.removeItem(at: staging) }
        await writer.resetAssembly(in: staging)
        let fragments = staging.appendingPathComponent(".repair-input", isDirectory: true)
        try fm.createDirectory(at: fragments, withIntermediateDirectories: false)
        var needed = Set<String>()
        var damagedNames = Set<String>()
        var partials: [URL] = []
        func stageFile(_ index: Int) async throws {
            let file = manifest.files[index]
            try await writer.complete(file: index, manifest: file, in: staging, copy: true, useNZBParityName: true)
        }
        for (index, file) in manifest.files.enumerated() where !skipping.contains(index) {
            try Task.checkCancellation()
            if !damaged.contains(index) {
                try await stageFile(index)
                continue
            }
            let partial = fragments.appendingPathComponent(String(index))
            let name = try await writer.copyPartial(file: index, manifest: file, to: partial)
            guard let name, DirectPAR2.safeFilename(name) else { throw IncompleteUsenetDownload.insufficientRecovery }
            if URL(fileURLWithPath: name).pathExtension.lowercased() != "par2" {
                guard damagedNames.insert(DirectPAR2.normalizedKey(name)).inserted else {
                    throw RelayError.message("The download includes an invalid or duplicate filename.")
                }
                needed.insert(name)
                if fm.fileExists(atPath: partial.path) { partials.append(partial) }
            }
        }
        var attempts = recovery.map(Optional.some)
        if attempts.isEmpty || !expectedSets.isEmpty { attempts.insert(nil, at: 0) }
        var failure: IncompleteUsenetDownload? = .unavailableRecovery
        var continuingRepair = false
        try DirectDeobfuscation.deobfuscateWithPAR2(in: staging)
        for index in attempts {
            if let index {
                guard try await fetchParity(index) else { continue }
                try await stageFile(index)
                try DirectDeobfuscation.deobfuscateWithPAR2(in: staging)
            }
            do {
                try await DirectPAR2.repair(in: staging, tool: tool, required: needed, fragments: partials,
                                            requiresRecovery: true, continuingRepair: continuingRepair,
                                            expectedSets: expectedSets)
                failure = nil
                break
            } catch let error as IncompleteUsenetDownload {
                if case .insufficientRecovery = error { continuingRepair = true }
                failure = error
            }
        }
        if let failure { throw failure }
        try fm.removeItem(at: fragments)
        try Task.checkCancellation()
        try fm.moveItem(at: staging, to: job.downloadOutput)
    }

    public func canDeliverPreparedRAR(_ job: DirectDownloadJob, preparedRAR: PreparedRARExtraction?, unrar: URL?) -> Bool {
        let fm = FileManager.default
        guard job.effectiveProcessingMode == .standard,
              let preparedRAR, let unrar,
              fm.isExecutableFile(atPath: unrar.path),
              fm.fileExists(atPath: preparedRAR.output.path),
              fm.fileExists(atPath: job.downloadOutput.path),
              let archives = try? DirectArchiveExtraction.entryArchives(in: job.downloadOutput),
              archives.count == 1,
              archives[0].pathExtension.lowercased() == "rar",
              archives[0].lastPathComponent == preparedRAR.firstVolume
        else { return false }
        return true
    }

    public func finish(_ job: DirectDownloadJob, using tool: URL, unrar: URL? = nil,
                       preparedRAR: PreparedRARExtraction? = nil, otherPasswords: [String] = [],
                       keepNFO: Bool = false, par2: URL? = nil,
                       extensionFilter: DownloadExtensionFilter = .init(), replacesFolderDots: Bool = false,
                       sorting: DownloadSorting = .init(),
                       destinationGate: DestinationPublicationGate? = nil,
                       onPhase: ProcessingProgress? = nil) async throws -> Completion {
        let suppliedPassword = try store.manifest(for: job.id).archivePassword
        let password = job.archivePassword ?? suppliedPassword
        if job.effectiveProcessingMode != .downloadOnly {
            try DirectDeobfuscation.deobfuscateWithPAR2(in: job.downloadOutput)
        }
        if job.effectiveProcessingMode == .standard {
            try DirectDeobfuscation.deobfuscateByContent(in: job.downloadOutput, title: job.title)
        }
        if let nested = try DirectArchiveExtraction.followNZBs(in: job.downloadOutput, title: job.title, password: password) {
            return nested
        }
        let archives = try DirectArchiveExtraction.entryArchives(in: job.downloadOutput)
        if job.effectiveProcessingMode != .standard {
            return try await DirectArchiveExtraction.finishWithoutUnpacking(job, archives: archives, tool: tool,
                                                                          par2: par2, password: password,
                                                                          replacesFolderDots: replacesFolderDots,
                                                                          destinationGate: destinationGate, onPhase: onPhase)
        }
        return try await DirectArchiveExtraction.finish(job, archives: archives, tool: tool, unrar: unrar,
                                                        preparedRAR: preparedRAR, password: password,
                                                        otherPasswords: [suppliedPassword].compactMap { $0 } + otherPasswords,
                                                        keepNFO: keepNFO, extensionFilter: extensionFilter,
                                                        replacesFolderDots: replacesFolderDots, sorting: sorting,
                                                        destinationGate: destinationGate, onPhase: onPhase)
    }
}

private struct SegmentWork: Sendable {
    let file: Int
    let segment: DirectNZB.File.Segment
    var cacheKey: String { "\(file)-\(segment.number)" }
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
