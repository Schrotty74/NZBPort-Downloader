import Foundation

public actor DestinationPublicationGate {
    private var locked = false
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, any Error>)] = []

    public init() {}

    public func acquire() async throws {
        try Task.checkCancellation()
        if !locked {
            locked = true
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if !locked {
                    locked = true
                    continuation.resume()
                } else if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append((id, continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
        if Task.isCancelled {
            release()
            throw CancellationError()
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }

    public func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume()
        } else {
            locked = false
        }
    }

    public nonisolated func withLock<T: Sendable>(_ operation: () async throws -> T) async throws -> T {
        try await acquire()
        do {
            let result = try await operation()
            await release()
            return result
        } catch {
            await release()
            throw error
        }
    }
}

enum DirectArchiveExtraction {
    static let videoExtensions: Set<String> = ["avi", "m2ts", "m4v", "mkv", "mov", "mp4", "mpeg", "mpg", "ts", "webm", "wmv"]

    static func entryArchives(in folder: URL) throws -> [URL] {
        let files = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
        )
        return try files.filter { url in
            let name = url.lastPathComponent.lowercased()
            let candidate: Bool
            if let range = name.range(of: #"\.part[0-9]+\.rar$"#, options: .regularExpression) {
                candidate = name[range].range(of: #"^\.part0*1\.rar$"#, options: .regularExpression) != nil
            } else {
                candidate = ["rar", "zip", "7z"].contains(url.pathExtension.lowercased())
                    || name.hasSuffix(".7z.001") || name.hasSuffix(".zip.001")
            }
            guard candidate else { return false }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return values.isRegularFile == true && values.isSymbolicLink != true
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func finish(_ job: DirectDownloadJob, archives: [URL], tool: URL, unrar: URL? = nil,
                       preparedRAR: PreparedRARExtraction? = nil, password knownPassword: String?,
                       otherPasswords: [String] = [], keepNFO: Bool = false, extensionFilter: DownloadExtensionFilter = .init(),
                       replacesFolderDots: Bool = false, sorting: DownloadSorting = .init(),
                       destinationGate: DestinationPublicationGate? = nil,
                       onPhase: DirectDownloadEngine.ProcessingProgress? = nil) async throws -> DirectDownloadEngine.Completion {
        let fm = FileManager.default
        let rawPath = (job.downloadWorkspace ?? job.downloadOutput).resolvingSymlinksInPath().path
        func isOutsideRawFiles(_ destination: URL) -> Bool {
            let path = destination.resolvingSymlinksInPath().path
            return path != rawPath && !path.hasPrefix(rawPath + "/")
        }
        try fm.createDirectory(at: job.destination, withIntermediateDirectories: true)
        let inputs = try fm.contentsOfDirectory(at: job.downloadOutput, includingPropertiesForKeys: [.fileSizeKey])
        let downloadVolume = job.downloadOutput.deletingLastPathComponent()
        let preparedOnly = preparedRAR != nil
            && unrar != nil
            && archives.count == 1
            && archives[0].pathExtension.lowercased() == "rar"
            && archives[0].lastPathComponent == preparedRAR?.firstVolume
        let extractsOnDownloadVolume = !archives.isEmpty
            && (preparedOnly
                ? isDifferentVolume(downloadVolume, job.destination)
                : canStageOnDownloadVolume(downloadVolume, insteadOf: job.destination, inputs: inputs))
        let stagingRoot = extractsOnDownloadVolume ? downloadVolume : job.destination
        let staging = try prepareStaging(in: stagingRoot, label: "unpacking", job: job)
        defer { try? fm.removeItem(at: staging) }
        await onPhase?(archives.isEmpty ? .preparing : .extracting)
        let archiveParts = #"(?i)(?:\.(?:rar|zip|7z|r[0-9]{2,3}|z[0-9]{2,3})|\.(?:7z|zip)\.[0-9]+)$"#
        if archives.isEmpty, inputs.contains(where: {
            $0.lastPathComponent.range(of: archiveParts, options: .regularExpression) != nil
        }) {
            throw RelayError.message("The first volume of the archive is missing.")
        }
        var password = knownPassword
        let passwords = [knownPassword] + otherPasswords.filter { $0 != knownPassword }
        if !archives.isEmpty {
            for (index, archive) in archives.enumerated() {
                try Task.checkCancellation()
                var target = staging
                if archives.count > 1 {
                    target = staging.appendingPathComponent(String(index + 1), isDirectory: true)
                    try fm.createDirectory(at: target, withIntermediateDirectories: false)
                }
                if let unrar, archive.pathExtension.lowercased() == "rar" {
                    if let preparedRAR, archive.lastPathComponent == preparedRAR.firstVolume {
                        for item in try fm.contentsOfDirectory(at: preparedRAR.output, includingPropertiesForKeys: nil) {
                            try Task.checkCancellation()
                            try fm.moveItem(at: item, to: target.appendingPathComponent(item.lastPathComponent))
                        }
                    } else {
                        password = try await ArchivePasswords.unpack(to: target, passwords: passwords) {
                            try await DirectRARExtraction.extract(archive, to: target, tool: unrar, password: $0)
                        }
                    }
                } else {
                    guard fm.isExecutableFile(atPath: tool.path) else {
                        throw RelayError.message("7-Zip is missing from this build of NZBPort Downloader.")
                    }
                    password = try await ArchivePasswords.unpack(to: target, passwords: passwords) {
                        try await extract(archive, to: target, tool: tool, password: $0, keepNFO: keepNFO)
                    }
                }
            }
        }
        let skippedExtensions = keepNFO ? ["par", "par2"] : ["par", "par2", "nfo"]
        for file in inputs where file.lastPathComponent.range(of: archiveParts, options: .regularExpression) == nil
            && !skippedExtensions.contains(file.pathExtension.lowercased()) {
            try Task.checkCancellation()
            try fm.copyItem(at: file, to: staging.appendingPathComponent(file.lastPathComponent))
        }
        if !keepNFO { try removeNFOFiles(in: staging) }
        try Task.checkCancellation()
        if let nested = try followNZBs(in: staging, title: job.title, password: password) {
            return nested
        }
        if extensionFilter.hasRules {
            guard try filterFiles(in: staging, using: extensionFilter) else {
                throw RelayError.message("The file extension filter excluded every file. The downloaded files were kept.")
            }
        }
        let sortingRule = sorting.rule(for: job)
        let formatted = try sortingRule.map { _ in
            try prepareStaging(in: stagingRoot, label: "sorting", job: job)
        }
        defer { if let formatted { try? fm.removeItem(at: formatted) } }
        let customOutput: URL?
        if let formatted, let (kind, rule) = sortingRule {
            customOutput = try sortMedia(in: staging, into: formatted, job: job, kind: kind, rule: rule,
                                         replacesFolderDots: replacesFolderDots)
        } else {
            customOutput = nil
        }
        let destination: URL
        let publicationRoot: URL
        let publicationSource: URL
        if let customOutput, let formatted {
            destination = customOutput
            publicationRoot = job.destination
            publicationSource = formatted
        } else {
            destination = try finishedFolder(for: job, replacesDots: replacesFolderDots)
            let mediaName = job.usesExactDestination == true ? (mediaTitle(for: job) ?? job.title) : destination.lastPathComponent
            try nameMedia(in: staging, job: job, title: mediaName)
            publicationRoot = destination
            publicationSource = staging
        }
        func publish() async throws {
            await onPhase?(.checkingDestination)
            guard isOutsideRawFiles(destination), isOutsideRawFiles(publicationRoot) else {
                throw RelayError.message("The extraction destination is already occupied.")
            }
            let moves = try publicationPlan(publicationSource, at: publicationRoot)
            guard moves.allSatisfy({ isOutsideRawFiles($0.target) }) else {
                throw RelayError.message("The extraction destination is already occupied.")
            }
            if !moves.isEmpty, extractsOnDownloadVolume {
                await onPhase?(.copyingToDestination)
                let transfer = try prepareStaging(in: job.destination, label: "publishing", job: job)
                defer { try? fm.removeItem(at: transfer) }
                try applyPublication(moves, via: transfer)
            } else {
                try applyPublication(moves)
            }
        }
        if let destinationGate {
            try await destinationGate.withLock(publish)
        } else {
            try await publish()
        }
        return .files(destination)
    }

    private static func filterFiles(in directory: URL, using filter: DownloadExtensionFilter, prefix: String = "") throws -> Bool {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        var hasFiles = false
        for file in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) {
            try Task.checkCancellation()
            let flags = try file.resourceValues(forKeys: Set(keys))
            let path = prefix + file.lastPathComponent
            if flags.isDirectory == true, flags.isSymbolicLink != true {
                if try filterFiles(in: file, using: filter, prefix: path + "/") { hasFiles = true }
                else { try fm.removeItem(at: file) }
            } else if filter.keeps(file, relativePath: path) {
                hasFiles = true
            } else {
                try fm.removeItem(at: file)
            }
        }
        return hasFiles
    }

    static func finishWithoutUnpacking(_ job: DirectDownloadJob, archives: [URL], tool: URL, par2: URL?,
                                       password: String?, replacesFolderDots: Bool,
                                       destinationGate: DestinationPublicationGate? = nil,
                                       onPhase: DirectDownloadEngine.ProcessingProgress?) async throws
        -> DirectDownloadEngine.Completion {
        let fm = FileManager.default
        let inputs = try fm.contentsOfDirectory(at: job.downloadOutput,
                                                includingPropertiesForKeys: [.fileSizeKey])
        try fm.createDirectory(at: job.destination, withIntermediateDirectories: true)
        let downloadVolume = job.downloadOutput.deletingLastPathComponent()
        let stagesOnDownloadVolume = canStageOnDownloadVolume(downloadVolume, insteadOf: job.destination, inputs: inputs)
        let staging = try prepareStaging(in: stagesOnDownloadVolume ? downloadVolume : job.destination, label: "publishing", job: job)
        defer { try? fm.removeItem(at: staging) }
        let payload = staging.appendingPathComponent("payload", isDirectory: true)
        try fm.createDirectory(at: payload, withIntermediateDirectories: false)
        for input in inputs {
            try Task.checkCancellation()
            try fm.copyItem(at: input, to: payload.appendingPathComponent(input.lastPathComponent))
        }
        if job.effectiveProcessingMode == .downloadAndRepair,
           inputs.contains(where: { $0.pathExtension.lowercased() == "par2" }) {
            await onPhase?(.repairing)
            guard let par2 else {
                throw RelayError.message("The PAR2 helper is missing from this build of NZBPort Downloader.")
            }
            try await DirectPAR2.repair(in: payload, tool: par2)
        }
        if job.effectiveProcessingMode == .downloadAndRepair {
            try DirectDeobfuscation.deobfuscateByContent(in: payload, title: job.title)
        }
        if archives.count == 1, let archive = archives.first, isSmallWrapperCandidate(inputs),
           FileManager.default.isExecutableFile(atPath: tool.path) {
            let probe = staging.appendingPathComponent("follow-up", isDirectory: true)
            try fm.createDirectory(at: probe, withIntermediateDirectories: false)
            let candidate = payload.appendingPathComponent(archive.lastPathComponent)
            if try await containsOnlyFollowUpFiles(candidate, in: probe, tool: tool, password: password) {
                try await extract(candidate, to: probe, tool: tool, password: password, keepNFO: true)
                if let followUp = try followNZBs(in: probe, title: job.title, password: password) { return followUp }
            }
        }
        let destination = job.usesExactDestination == true ? job.destination
            : generatedOutputFolder(for: job, replacesDots: replacesFolderDots)
        let rawPath = (job.downloadWorkspace ?? job.downloadOutput).resolvingSymlinksInPath().path
        let outputPath = destination.resolvingSymlinksInPath().path
        guard outputPath != rawPath, !outputPath.hasPrefix(rawPath + "/") else {
            throw RelayError.message("The extraction destination is already occupied.")
        }
        func publish() async throws {
            await onPhase?(.checkingDestination)
            let moves = try publicationPlan(payload, at: destination)
            if !moves.isEmpty, stagesOnDownloadVolume {
                await onPhase?(.copyingToDestination)
                let transfer = try prepareStaging(in: job.destination, label: "publishing", job: job)
                defer { try? fm.removeItem(at: transfer) }
                try applyPublication(moves, via: transfer)
            } else {
                try applyPublication(moves)
            }
        }
        if let destinationGate {
            try await destinationGate.withLock(publish)
        } else {
            try await publish()
        }
        return .files(destination)
    }

    private static let followUpAuxiliaryExtensions: Set<String> = ["nfo", "sfv", "srr", "md5", "txt", "par", "par2"]

    private static func isSmallWrapperCandidate(_ inputs: [URL]) -> Bool {
        var remaining = 32 * 1_048_576
        for input in inputs {
            guard let size = try? input.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= remaining else { return false }
            remaining -= size
        }
        return true
    }

    private static func containsOnlyFollowUpFiles(_ archive: URL, in probe: URL, tool: URL,
                                                 password: String?) async throws -> Bool {
        let listing = probe.deletingLastPathComponent().appendingPathComponent("contents.txt")
        guard FileManager.default.createFile(atPath: listing.path, contents: nil) else { return false }
        let output = try FileHandle(forWritingTo: listing)
        defer { try? output.close() }
        let process = try sandboxedProcess(tool: tool, target: probe) { _ in ["l", "-ba", "-slt", "--", archive.path] }
        process.standardOutput = output
        process.standardInput = try archiveInput(password: password)
        try await runProcess(process)
        guard process.terminationStatus == 0,
              let size = try listing.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_048_576,
              let contents = try? String(contentsOf: listing, encoding: .utf8) else { return false }
        var foundNZB = false
        var unpackedSize = 0
        for record in contents.components(separatedBy: "\n\n") {
            let lines = record.split(separator: "\n").map(String.init)
            if lines.isEmpty { continue }
            let paths = lines.filter { $0.hasPrefix("Path = ") }
            guard paths.count == 1 else { return false }
            if lines.contains("Folder = +") { continue }
            let ext = URL(fileURLWithPath: String(paths[0].dropFirst(7))).pathExtension.lowercased()
            guard ext == "nzb" || followUpAuxiliaryExtensions.contains(ext),
                  let sizeLine = lines.first(where: { $0.hasPrefix("Size = ") }),
                  let bytes = Int(sizeLine.dropFirst(7)), bytes >= 0,
                  bytes <= 32 * 1_048_576 - unpackedSize else { return false }
            unpackedSize += bytes
            foundNZB = foundNZB || ext == "nzb"
        }
        return foundNZB
    }

    static func followNZBs(in folder: URL, title: String, password: String?) throws -> DirectDownloadEngine.Completion? {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let tree = fm.enumerator(at: folder, includingPropertiesForKeys: keys,
                                       options: [.skipsHiddenFiles, .producesRelativePathURLs]) else {
            return nil
        }
        var manifests: [URL] = []
        for case let file as URL in tree {
            try Task.checkCancellation()
            let flags = try file.resourceValues(forKeys: Set(keys))
            if flags.isDirectory == true, flags.isSymbolicLink != true { continue }
            guard flags.isRegularFile == true, flags.isSymbolicLink != true else { return nil }
            let ext = file.pathExtension.lowercased()
            if ext == "nzb" {
                manifests.append(file)
            } else if !followUpAuxiliaryExtensions.contains(ext) {
                return nil
            }
        }
        guard let first = manifests.first else { return nil }
        func load(_ manifest: URL) throws -> NZBFile {
            let source = try NZBFile(url: manifest)
            let contents = try DirectNZB(data: source.data)
            return try NZBExport.file(data: source.data, title: title,
                                      password: contents.archivePassword == nil ? password : nil)
        }
        if manifests.count == 1 { return .followNZB(try load(first)) }

        let sorted = manifests.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        let options: [DirectDownloadEngine.FollowNZBOption] = try sorted.compactMap { candidate in
            try Task.checkCancellation()
            return (try? load(candidate)).map { .init(name: candidate.relativePath, file: $0) }
        }
        guard !options.isEmpty else { throw RelayError.message("The NZB file is invalid.") }
        if options.count == 1 { return .followNZB(options[0].file) }
        return .chooseFollowNZB(options)
    }

    private static func isDifferentVolume(_ first: URL, _ second: URL) -> Bool {
        let fm = FileManager.default
        guard let firstDevice = try? fm.attributesOfItem(atPath: first.path)[.systemNumber] as? NSNumber,
              let secondDevice = try? fm.attributesOfItem(atPath: second.path)[.systemNumber] as? NSNumber
        else { return false }
        return firstDevice != secondDevice
    }

    private static func canStageOnDownloadVolume(_ download: URL, insteadOf destination: URL, inputs: [URL]) -> Bool {
        guard isDifferentVolume(download, destination),
              var available = (try? download.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity
        else { return false }
        for file in inputs {
            guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                  size <= available else { return false }
            available -= size
        }
        return true
    }

    private static func prepareStaging(in parent: URL, label: String, job: DirectDownloadJob) throws -> URL {
        let fm = FileManager.default
        let staging = parent.appendingPathComponent(".\(label)-\(job.id.uuidString)", isDirectory: true)
        if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        return staging
    }

    private static func removeNFOFiles(in staging: URL) throws {
        let fm = FileManager.default
        guard let staged = fm.enumerator(at: staging, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for case let file as URL in staged where file.pathExtension.lowercased() == "nfo" {
            let item = try file.resourceValues(forKeys: [.isDirectoryKey])
            if item.isDirectory != true { try fm.removeItem(at: file) }
        }
    }

    typealias Publication = (source: URL, target: URL)

    static func publicationPlan(_ staging: URL, at destination: URL) throws -> [Publication] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        func validate(_ url: URL) throws {
            let item = try url.resourceValues(forKeys: Set(keys))
            guard item.isSymbolicLink != true, item.isDirectory == true || item.isRegularFile == true else {
                throw RelayError.message("The archive contains an unsupported file type.")
            }
            if item.isDirectory == true {
                for child in try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: keys) {
                    try validate(child)
                }
            }
        }
        var moves: [Publication] = []
        func check(_ source: URL, _ target: URL) throws {
            let input = try source.resourceValues(forKeys: Set(keys))
            let existing: URLResourceValues
            do { existing = try target.resourceValues(forKeys: Set(keys)) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                moves.append((source, target))
                return
            }
            guard existing.isSymbolicLink != true else {
                throw RelayError.message("The extraction destination is already occupied.")
            }
            if input.isDirectory == true, existing.isDirectory == true {
                for child in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: keys) {
                    try check(child, target.appendingPathComponent(child.lastPathComponent))
                }
                return
            }
            if input.isRegularFile == true, existing.isRegularFile == true, input.fileSize == existing.fileSize,
               try filesMatch(source, target) { return }
            throw RelayError.message("An existing file in the destination differs from the downloaded file.")
        }
        guard !(try fm.contentsOfDirectory(atPath: staging.path)).isEmpty else {
            throw RelayError.message("The archive did not produce any files.")
        }
        try validate(staging)
        try check(staging, destination)
        return moves
    }

    static func applyPublication(_ moves: [Publication], via transfer: URL? = nil) throws {
        let fm = FileManager.default
        var ready = moves
        if let transfer {
            ready = try moves.enumerated().map { index, move in
                try Task.checkCancellation()
                let copy = transfer.appendingPathComponent(String(index))
                try fm.copyItem(at: move.source, to: copy)
                return (copy, move.target)
            }
        }
        try Task.checkCancellation()
        for move in ready { try fm.moveItem(at: move.source, to: move.target) }
    }

    private static func filesMatch(_ source: URL, _ destination: URL) throws -> Bool {
        let left = try FileHandle(forReadingFrom: source)
        defer { try? left.close() }
        let right = try FileHandle(forReadingFrom: destination)
        defer { try? right.close() }
        func chunk(from handle: FileHandle) throws -> Data {
            var bytes = Data()
            let size = 4 * 1_048_576
            while bytes.count < size,
                  let next = try handle.read(upToCount: size - bytes.count), !next.isEmpty {
                bytes.append(next)
            }
            return bytes
        }
        while true {
            try Task.checkCancellation()
            let a = try chunk(from: left)
            let b = try chunk(from: right)
            if a != b { return false }
            if a.isEmpty { return true }
        }
    }

    static func sandboxedProcess(tool: URL, target: URL, arguments: (String) -> [String]) throws -> Process {
        let output = try target.withUnsafeFileSystemRepresentation { path in
            guard let path, let canonical = realpath(path, nil) else {
                throw RelayError.message("The extraction destination is not accessible.")
            }
            defer { free(canonical) }
            return String(cString: canonical)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = [
            "-D", "OUTPUT=\(output)", "-p",
            "(version 1) (allow default) (deny file-write*) (deny network*) (allow file-write* (subpath (param \"OUTPUT\")))",
            tool.path
        ] + arguments(output)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }

    private static func extract(_ archive: URL, to target: URL, tool: URL, password: String?,
                                keepNFO: Bool) async throws {
        let process = try sandboxedProcess(tool: tool, target: target) { output in
            ["x", "-y", "-bd", "-spd", "-aou", "-o\(output)"]
                + (keepNFO ? [] : ["-ssc-", "-xr!*.nfo"]) + ["--", archive.path]
        }
        process.standardInput = try archiveInput(password: password)
        let log = try ExtractionLog(for: process)
        try await runProcess(process)
        guard process.terminationStatus == 0 else {
            // 7-Zip asks for a password only if the archive is encrypted.
            if log.contains(anyOf: ["Enter password", "Wrong password"]) { throw ArchivePasswordRequired() }
            throw RelayError.message("The archive could not be extracted. The downloaded files were kept.")
        }
    }

    private static func archiveInput(password: String?) throws -> Pipe {
        guard password?.utf8.contains(where: { $0 == 0 || $0 == 10 || $0 == 13 }) != true else {
            throw RelayError.message("The archive password contains an unsupported line break or control character.")
        }
        let input = Pipe()
        if let password { try input.fileHandleForWriting.write(contentsOf: Data((password + "\n").utf8)) }
        try input.fileHandleForWriting.close()
        return input
    }

    static func runProcess(_ process: Process) async throws {
        try Task.checkCancellation()
        try process.run()
        do {
            while process.isRunning { try await Task.sleep(for: .milliseconds(150)) }
            try Task.checkCancellation()
        } catch {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
            throw error
        }
    }
}
