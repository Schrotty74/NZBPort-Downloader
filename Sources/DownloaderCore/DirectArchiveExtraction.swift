import Foundation

public struct DownloadExtensionFilter: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable { case off, blockList, allowList }

    public var mode: Mode
    public var blockedExtensions: [String]
    public var allowedExtensions: [String]
    public var unwanted: [String]?

    public init(mode: Mode = .off, extensions: [String] = [], unwanted: [String] = []) {
        self.init(mode: mode, blockedExtensions: mode == .allowList ? [] : extensions,
                  allowedExtensions: mode == .allowList ? extensions : [], unwanted: unwanted)
    }

    public init(mode: Mode, blockedExtensions: [String], allowedExtensions: [String], unwanted: [String] = []) {
        self.mode = mode
        self.blockedExtensions = blockedExtensions
        self.allowedExtensions = allowedExtensions
        self.unwanted = unwanted.isEmpty ? nil : unwanted
    }

    private enum CodingKeys: String, CodingKey { case mode, extensions, blockedExtensions, allowedExtensions, unwanted }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let mode = try values.decode(Mode.self, forKey: .mode)
        let legacy = try values.decodeIfPresent([String].self, forKey: .extensions) ?? []
        self.init(mode: mode,
                  blockedExtensions: try values.decodeIfPresent([String].self, forKey: .blockedExtensions)
                      ?? (mode == .allowList ? [] : legacy),
                  allowedExtensions: try values.decodeIfPresent([String].self, forKey: .allowedExtensions)
                      ?? (mode == .allowList ? legacy : []),
                  unwanted: try values.decodeIfPresent([String].self, forKey: .unwanted) ?? [])
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(mode, forKey: .mode)
        try values.encode(blockedExtensions, forKey: .blockedExtensions)
        try values.encode(allowedExtensions, forKey: .allowedExtensions)
        try values.encode(mode == .allowList ? allowedExtensions : blockedExtensions, forKey: .extensions)
        try values.encodeIfPresent(unwanted, forKey: .unwanted)
    }

    public static func parse(_ text: String) -> [String] {
        let tokens = text.lowercased().split { $0 == "," || $0 == ";" || $0.isWhitespace }
        var seen = Set<String>()
        return tokens.compactMap { token in
            let value = String(token.drop(while: { $0 == "." }))
            guard !value.isEmpty, value.count <= 32,
                  value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "+") }),
                  seen.insert(value).inserted else { return nil }
            return value
        }
    }

    public static func parseUnwanted(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.lowercased().split(separator: ",").compactMap { token in
            let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.utf8.count <= 256, !value.hasPrefix("/"),
                  !value.contains("\\"), !value.split(separator: "/").contains(".."),
                  value.rangeOfCharacter(from: .controlCharacters) == nil,
                  seen.insert(value).inserted else { return nil }
            return value
        }
    }

    public var isValid: Bool {
        let patterns = unwanted ?? []
        let listsAreValid = [blockedExtensions, allowedExtensions].allSatisfy {
            $0.count <= 128 && $0 == Self.parse($0.joined(separator: ","))
        }
        return listsAreValid
            && (mode != .blockList || !blockedExtensions.isEmpty)
            && (mode != .allowList || !allowedExtensions.isEmpty)
            && patterns.count <= 128 && patterns == Self.parseUnwanted(patterns.joined(separator: ","))
    }

    fileprivate var hasRules: Bool { mode != .off || unwanted?.isEmpty == false }

    fileprivate func keeps(_ file: URL, relativePath: String) -> Bool {
        let ext = file.pathExtension.lowercased()
        if (mode == .blockList && blockedExtensions.contains(ext))
            || (mode == .allowList && !allowedExtensions.contains(ext)) { return false }
        let name = file.lastPathComponent.lowercased()
        let path = relativePath.lowercased()
        return !(unwanted ?? []).contains { pattern in
            if pattern.contains("/") { return fnmatch(pattern, path, 0) == 0 }
            return pattern == ext || fnmatch(pattern, name, 0) == 0
        }
    }
}

enum DirectArchiveExtraction {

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

    private static func generatedOutputFolder(for job: DirectDownloadJob, replacesDots: Bool) -> URL {
        let originalName = job.output.lastPathComponent
        let name = replacesDots ? originalName.replacingOccurrences(of: ".", with: " ") : originalName
        let folder = job.destination.appendingPathComponent(name, isDirectory: true)
        return folder.path == job.downloadOutput.path
            ? job.destination.appendingPathComponent(name + " (Fertig)", isDirectory: true)
            : folder
    }

    static func finishedFolder(for job: DirectDownloadJob, replacesDots: Bool = false) throws -> URL {
        let category = job.destination
        let fallback = generatedOutputFolder(for: job, replacesDots: replacesDots)
        if job.usesExactDestination == true { return category }
        guard let title = mediaTitle(for: job) else { return fallback }
        guard !folderKey(title).isEmpty else { return fallback }
        var preferredNames = [title]
        if (job.mediaKind ?? job.category) == CategoryRecognition.Kind.series.rawValue,
           let shorter = seriesTitleWithoutReleaseYear(title) {
            preferredNames.insert(shorter, at: 0)
        }

        let fm = FileManager.default
        try fm.createDirectory(at: category, withIntermediateDirectories: true)
        let directories = try fm.contentsOfDirectory(
            at: category, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
        )
        for name in preferredNames {
            let key = folderKey(name)
            let matches = try directories.filter { url in
                guard folderKey(url.lastPathComponent) == key else { return false }
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return values.isDirectory == true && values.isSymbolicLink != true
            }
            if let exact = matches.first(where: { $0.lastPathComponent == name }) { return exact }
            guard matches.count <= 1 else {
                throw RelayError.message("Several existing folders match this title.")
            }
            if let existing = matches.first { return existing }
        }
        if (job.mediaKind ?? job.category) == CategoryRecognition.Kind.series.rawValue,
           let existing = try matchingExpandedSeriesFolder(for: title, among: directories) {
            return existing
        }
        return category.appendingPathComponent(title, isDirectory: true)
    }

    /// Reuse a folder when equivalent episode titles include or omit an extra
    /// leading credit/name. Require an exact suffix, the same year, at least two
    /// title words, and at least two extra leading words to avoid short/common
    /// suffixes collapsing unrelated series into one folder.
    private static func matchingExpandedSeriesFolder(for title: String, among directories: [URL]) throws -> URL? {
        let titleWords = folderKey(title).split(separator: " ")
        guard titleWords.count >= 3,
              let year = titleWords.last,
              year.count == 4,
              year.allSatisfy(\.isNumber),
              Int(year).map({ (1900...Calendar(identifier: .gregorian).component(.year, from: .now) + 1).contains($0) }) == true
        else { return nil }

        let matches = try directories.filter { url in
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { return false }
            let folderWords = folderKey(url.lastPathComponent).split(separator: " ")
            guard folderWords.count >= 3, folderWords.last == year else { return false }
            let shorter = titleWords.count < folderWords.count ? titleWords : folderWords
            let longer = titleWords.count < folderWords.count ? folderWords : titleWords
            guard longer.count - shorter.count >= 2 else { return false }
            return longer.suffix(shorter.count).elementsEqual(shorter)
        }
        guard matches.count <= 1 else {
            throw RelayError.message("Several existing folders match this title.")
        }
        return matches.first
    }

    private static func seriesTitleWithoutReleaseYear(_ title: String) -> String? {
        guard let suffix = title.range(of: #" +(?:\((?:19|20)[0-9]{2}\)|(?:19|20)[0-9]{2})$"#,
                                       options: .regularExpression),
              let year = Int(title[suffix].filter(\.isNumber)),
              year <= Calendar(identifier: .gregorian).component(.year, from: .now) + 1 else { return nil }
        let shorter = String(title[..<suffix.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        return folderKey(shorter).isEmpty ? nil : shorter
    }

    private static func mediaTitle(for job: DirectDownloadJob, kind: CategoryRecognition.Kind? = nil) -> String? {
        let marker: Range<String.Index>?
        switch kind ?? (job.mediaKind ?? job.category).flatMap(CategoryRecognition.Kind.init(rawValue:)) {
        case .series:
            marker = job.title.range(
                of: #"(?i)(?:^|[ ._-])(?:S[0-9]{1,3}(?:E[0-9]{1,4})*|[0-9]{1,2}x[0-9]{1,4}|Complete)(?=$|[^a-z0-9])"#,
                options: .regularExpression
            )
        case .movies:
            let metadata = job.title.range(
                of: #"(?i)(?:^|[ ._-])(?:German|DL|720p|1080p|2160p|4K|Blu[ ._-]?Ray|UHD[ ._-]?BD|WEB|HDR|Remux|Remastered)(?=$|[^a-z0-9])"#,
                options: .regularExpression
            )
            let prefix = job.title[..<(metadata?.lowerBound ?? job.title.endIndex)]
            marker = prefix.range(of: #"[ ._-]+(?:19|20)[0-9]{2}$"#, options: .regularExpression) ?? metadata
        default:
            return nil
        }
        return String(job.title[..<(marker?.lowerBound ?? job.title.endIndex)])
            .replacingOccurrences(of: #"[._/\\:]+|\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -"))
    }

    private static func folderKey(_ title: String) -> String {
        title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func finish(_ job: DirectDownloadJob, archives: [URL], tool: URL, unrar: URL? = nil,
                       preparedRAR: PreparedRARExtraction? = nil, password: String?,
                       keepNFO: Bool = false, extensionFilter: DownloadExtensionFilter = .init(),
                       replacesFolderDots: Bool = false, sorting: DownloadSorting = .init(), onPhase: DirectDownloadEngine.ProcessingProgress? = nil) async throws -> DirectDownloadEngine.Completion {
        let fm = FileManager.default
        let rawPath = (job.downloadWorkspace ?? job.downloadOutput).resolvingSymlinksInPath().path
        func isOutsideRawFiles(_ destination: URL) -> Bool {
            let path = destination.resolvingSymlinksInPath().path
            return path != rawPath && !path.hasPrefix(rawPath + "/")
        }
        try fm.createDirectory(at: job.destination, withIntermediateDirectories: true)
        let inputs = try fm.contentsOfDirectory(at: job.downloadOutput, includingPropertiesForKeys: [.fileSizeKey])
        let downloadVolume = job.downloadOutput.deletingLastPathComponent()
        let extractsOnDownloadVolume = !archives.isEmpty
            && canStageOnDownloadVolume(downloadVolume, insteadOf: job.destination, inputs: inputs)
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
                        try await DirectRARExtraction.extract(archive, to: target, tool: unrar, password: password)
                    }
                } else {
                    guard fm.isExecutableFile(atPath: tool.path) else {
                        throw RelayError.message("7-Zip is missing from this build of NZBPort Downloader.")
                    }
                    try await extract(archive, to: target, tool: tool, password: password, keepNFO: keepNFO)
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
                                       onPhase: DirectDownloadEngine.ProcessingProgress?) async throws
        -> DirectDownloadEngine.Completion {
        let fm = FileManager.default
        let inputs = try fm.contentsOfDirectory(at: job.downloadOutput,
                                                includingPropertiesForKeys: [.fileSizeKey])
        try fm.createDirectory(at: job.destination, withIntermediateDirectories: true)
        let staging = try prepareStaging(in: job.destination, label: "publishing", job: job)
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
        await onPhase?(.checkingDestination)
        try applyPublication(publicationPlan(payload, at: destination))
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

    private static func canStageOnDownloadVolume(_ download: URL, insteadOf destination: URL, inputs: [URL]) -> Bool {
        let fm = FileManager.default
        guard let localDevice = try? fm.attributesOfItem(atPath: download.path)[.systemNumber] as? NSNumber,
              let destinationDevice = try? fm.attributesOfItem(atPath: destination.path)[.systemNumber] as? NSNumber,
              localDevice != destinationDevice,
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

    private static func nameMedia(in staging: URL, job: DirectDownloadJob, title: String) throws {
        guard let category = (job.mediaKind ?? job.category).flatMap(CategoryRecognition.Kind.init(rawValue:)),
              category == .series || category == .movies else { return }

        let fm = FileManager.default
        let (files, videos) = try mediaFiles(in: staging, job: job, title: title)
        for video in videos {
            let stem = video.deletingPathExtension().lastPathComponent
            let name: String
            if category == .series {
                let fromFile = episode(in: stem)
                let fromJob = videos.count == 1 ? episode(in: job.title) : nil
                guard let number = fromFile?.number ?? fromJob?.number else { continue }
                let episodeTitle = fromFile?.title ?? fromJob?.title
                name = "\(title) - \(number) -" + (episodeTitle.map { " " + $0 } ?? "")
            } else {
                guard videos.count == 1 else { continue }
                name = title
            }
            for file in mediaGroup(for: video, files: files) {
                let renamed = staging.appendingPathComponent(name).appendingPathExtension(file.pathExtension)
                if file.path != renamed.path { try fm.moveItem(at: file, to: renamed) }
            }
        }
    }

    private static func mediaFiles(in staging: URL, job: DirectDownloadJob, title: String) throws -> (files: [URL], videos: [URL]) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        let releaseKey = folderKey(job.title)
        for folder in try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: keys)
            where folderKey(folder.lastPathComponent) == releaseKey {
            let item = try folder.resourceValues(forKeys: Set(keys))
            if item.isDirectory == true, item.isSymbolicLink != true {
                try applyPublication(publicationPlan(folder, at: staging))
                try fm.removeItem(at: folder)
            }
        }
        let files = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: keys)
        let extensions: Set<String> = ["avi", "m2ts", "m4v", "mkv", "mov", "mp4", "mpeg", "mpg", "ts", "webm", "wmv"]
        let videos = try files.filter { file in
            guard extensions.contains(file.pathExtension.lowercased()) else { return false }
            let stemKey = folderKey(file.deletingPathExtension().lastPathComponent)
            if stemKey != folderKey(title), stemKey == "sample" || stemKey.hasSuffix(" sample") { return false }
            let item = try file.resourceValues(forKeys: Set(keys))
            return item.isRegularFile == true && item.isSymbolicLink != true
        }
        return (files, videos)
    }

    private static func mediaGroup(for video: URL, files: [URL]) -> [URL] {
        let stem = folderKey(video.deletingPathExtension().lastPathComponent)
        let sidecars: Set<String> = ["ass", "nfo", "srt", "ssa", "sub", "vtt"]
        return files.filter { file in
            file == video || (sidecars.contains(file.pathExtension.lowercased())
                && folderKey(file.deletingPathExtension().lastPathComponent) == stem)
        }
    }

    private static func sortMedia(in staging: URL, into output: URL, job: DirectDownloadJob,
                                  kind: CategoryRecognition.Kind, rule: DownloadSorting.Rule,
                                  replacesFolderDots: Bool) throws -> URL? {
        guard let title = mediaTitle(for: job, kind: kind), !title.isEmpty else { return nil }
        let (files, videos) = try mediaFiles(in: staging, job: job, title: title)
        guard !videos.isEmpty, kind == .series || videos.count == 1 else { return nil }
        let year = job.title.range(of: #"(?<![0-9])(?:19|20)[0-9]{2}(?![0-9])"#, options: [.regularExpression, .backwards])
            .map { String(job.title[$0]) }
        var moves: [(source: URL, components: [String])] = []
        for video in videos {
            let sourceEpisode = episode(in: video.deletingPathExtension().lastPathComponent)
            let fallbackEpisode = videos.count == 1 ? episode(in: job.title) : nil
            let details = sourceEpisode ?? fallbackEpisode
            if kind == .series && details == nil { return nil }
            let resolutionPattern = #"(?i)(?<![a-z0-9])(?:[0-9]{3,4}[pi]|[48]k)(?![a-z0-9])"#
            let label = video.deletingPathExtension().lastPathComponent
            let resolution = label.range(of: resolutionPattern, options: .regularExpression).map { String(label[$0]) }
                ?? job.title.range(of: resolutionPattern, options: .regularExpression).map { String(job.title[$0]) }
            var values = ["%title": title, "%year": year ?? "", "%en": sourceEpisode?.title ?? fallbackEpisode?.title ?? "",
                          "%dn": job.title, "%r": resolution ?? ""]
            if let year, let decade = Int(year).map({ $0 / 10 * 10 }) {
                values["%0decade"] = String(decade)
                values["%decade"] = String(format: "%02d", decade % 100)
            }
            if let details {
                values["%s"] = String(details.season)
                values["%0s"] = String(format: "%02d", details.season)
                values["%e"] = details.episodes.map { String($0) }.joined(separator: "E")
                values["%0e"] = details.episodes.map { String(format: "%02d", $0) }.joined(separator: "E")
            }
            for file in mediaGroup(for: video, files: files) {
                values["%ext"] = file.pathExtension
                values["%fn"] = file.deletingPathExtension().lastPathComponent
                guard let path = DownloadSorting.render(rule, values: values, replacesFolderDots: replacesFolderDots) else { return nil }
                moves.append((file, path))
            }
        }
        let names = moves.map { $0.components.joined(separator: "/").precomposedStringWithCanonicalMapping.lowercased() }
        guard Set(names).count == names.count, Set(moves.map(\.source)).count == moves.count else {
            throw RelayError.message("The sorting template would give multiple files the same name.")
        }
        let common = moves.dropFirst().reduce(Array(moves[0].components.dropLast())) { prefix, move in
            zip(prefix, move.components.dropLast()).prefix(while: { $0.0 == $0.1 }).map { $0.0 }
        }
        let fm = FileManager.default
        func url(_ path: [String], in parent: URL) -> URL {
            path.reduce(parent) { $0.appendingPathComponent($1) }
        }
        for move in moves {
            try Task.checkCancellation()
            let destination = url(move.components, in: output)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: move.source, to: destination)
        }
        let sortedSources = Set(moves.map(\.source))
        let extraFolder = common.isEmpty ? [generatedOutputFolder(for: job, replacesDots: replacesFolderDots).lastPathComponent] : common
        let extras = files.filter { !sortedSources.contains($0) }
        if !extras.isEmpty {
            let folder = url(extraFolder, in: output)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for extra in extras {
                try Task.checkCancellation()
                try fm.moveItem(at: extra, to: folder.appendingPathComponent(extra.lastPathComponent))
            }
        }
        return url(common, in: job.destination)
    }

    private static func episode(in label: String) -> (number: String, title: String?, season: Int, episodes: [Int])? {
        let pattern = #"(?i)(?:^|[ ._-])(?:S([0-9]{1,3})(E[0-9]{1,4}(?:E[0-9]{1,4})*)|([0-9]{1,2})x([0-9]{1,4}))(?=$|[^a-z0-9])"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
              let whole = Range(match.range, in: label) else { return nil }
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: label).map { String(label[$0]) }
        }
        guard let season = (group(1) ?? group(3)).flatMap(Int.init),
              let episodes = group(2) ?? group(4) else { return nil }
        let episodeNumbers = episodes.uppercased().split(separator: "E").compactMap { Int($0) }
        let number = String(format: "S%02d", season)
            + episodeNumbers.map { String(format: "E%02d", $0) }.joined()
        let suffix = label[whole.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " ._-"))
        let metadata = #"(?i)(?:^|[ ._-])(?:German|English|Multi(?:[0-9]+)?|DL|UHD|[0-9]{3,4}p|HDR(?:10(?:Plus)?)?|DV|AMZN|NF|WEB(?:Rip)?|Blu[ ._-]?Ray|HDTV|PROPER|REPACK|[hx]26[45]|HEVC|AAC|EAC3)(?=$|[^a-z0-9])"#
        let end = suffix.range(of: metadata, options: .regularExpression)?.lowerBound ?? suffix.endIndex
        let title = String(suffix[..<end]).replacingOccurrences(of: #"[._/\\:]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        return (number, title.isEmpty ? nil : title, season, episodeNumbers)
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
        try await runProcess(process)
        guard process.terminationStatus == 0 else {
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
