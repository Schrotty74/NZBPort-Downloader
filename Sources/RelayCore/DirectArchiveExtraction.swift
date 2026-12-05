import Foundation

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

    static func finishedFolder(for job: DirectDownloadJob) throws -> URL {
        let category = job.destination
        let fallback = job.output.path == job.downloadOutput.path
            ? category.appendingPathComponent(job.output.lastPathComponent + " (Fertig)", isDirectory: true)
            : job.output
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
        return category.appendingPathComponent(title, isDirectory: true)
    }

    private static func seriesTitleWithoutReleaseYear(_ title: String) -> String? {
        guard let suffix = title.range(of: #" +(?:\((?:19|20)[0-9]{2}\)|(?:19|20)[0-9]{2})$"#,
                                       options: .regularExpression),
              let year = Int(title[suffix].filter(\.isNumber)),
              year <= Calendar(identifier: .gregorian).component(.year, from: .now) + 1 else { return nil }
        let shorter = String(title[..<suffix.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        return folderKey(shorter).isEmpty ? nil : shorter
    }

    private static func mediaTitle(for job: DirectDownloadJob) -> String? {
        let marker: Range<String.Index>?
        switch (job.mediaKind ?? job.category).flatMap(CategoryRecognition.Kind.init(rawValue:)) {
        case .series:
            marker = job.title.range(
                of: #"(?i)(?:^|[ ._-])(?:S[0-9]{1,3}(?:E[0-9]{1,4})?|[0-9]{1,2}x[0-9]{1,4}|Complete)(?=$|[^a-z0-9])"#,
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
                       keepNFO: Bool = false, onPhase: DirectDownloadEngine.ProcessingProgress? = nil) async throws -> DirectDownloadEngine.Completion {
        let fm = FileManager.default
        let destination = try finishedFolder(for: job)
        let rawPath = (job.downloadWorkspace ?? job.downloadOutput).resolvingSymlinksInPath().path
        let outputPath = destination.resolvingSymlinksInPath().path
        guard outputPath != rawPath, !outputPath.hasPrefix(rawPath + "/") else {
            throw RelayError.message("The extraction destination is already occupied.")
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
        if let nested = try containedNZB(in: staging, title: job.title, password: password) {
            return .followNZB(nested)
        }
        let mediaName = job.usesExactDestination == true ? (mediaTitle(for: job) ?? job.title) : destination.lastPathComponent
        try nameMedia(in: staging, job: job, title: mediaName)
        await onPhase?(.checkingDestination)
        let moves = try publicationPlan(staging, at: destination)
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

    static func containedNZB(in folder: URL, title: String, password: String?) throws -> NZBFile? {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let tree = fm.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return nil
        }
        let auxiliary: Set<String> = ["nfo", "sfv", "srr", "md5", "txt", "par", "par2"]
        var manifests: [URL] = []
        for case let file as URL in tree {
            try Task.checkCancellation()
            let flags = try file.resourceValues(forKeys: Set(keys))
            if flags.isDirectory == true, flags.isSymbolicLink != true { continue }
            guard flags.isRegularFile == true, flags.isSymbolicLink != true else { return nil }
            let ext = file.pathExtension.lowercased()
            if ext == "nzb" {
                manifests.append(file)
            } else if !auxiliary.contains(ext) {
                return nil
            }
        }
        guard !manifests.isEmpty else { return nil }
        guard manifests.count == 1, let manifest = manifests.first else {
            throw RelayError.message("The download contains several NZB files. Select the intended NZB instead.")
        }
        let source = try NZBFile(url: manifest)
        let contents = try DirectNZB(data: source.data)
        return try NZBExport.file(data: source.data, title: title,
                                  password: contents.archivePassword == nil ? password : nil)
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
            let sidecars: Set<String> = ["ass", "nfo", "srt", "ssa", "sub", "vtt"]
            for file in files where file == video || (
                sidecars.contains(file.pathExtension.lowercased())
                    && folderKey(file.deletingPathExtension().lastPathComponent) == folderKey(stem)
            ) {
                let renamed = staging.appendingPathComponent(name).appendingPathExtension(file.pathExtension)
                if file.path != renamed.path { try fm.moveItem(at: file, to: renamed) }
            }
        }
    }

    private static func episode(in label: String) -> (number: String, title: String?)? {
        let pattern = #"(?i)(?:^|[ ._-])(?:S([0-9]{1,3})(E[0-9]{1,4}(?:E[0-9]{1,4})*)|([0-9]{1,2})x([0-9]{1,4}))(?=$|[^a-z0-9])"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
              let whole = Range(match.range, in: label) else { return nil }
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: label).map { String(label[$0]) }
        }
        guard let season = (group(1) ?? group(3)).flatMap(Int.init),
              let episodes = group(2) ?? group(4) else { return nil }
        let number = String(format: "S%02d", season)
            + episodes.uppercased().split(separator: "E").compactMap { Int($0) }
                .map { String(format: "E%02d", $0) }.joined()
        let suffix = label[whole.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " ._-"))
        let metadata = #"(?i)(?:^|[ ._-])(?:German|English|Multi(?:[0-9]+)?|DL|UHD|[0-9]{3,4}p|HDR(?:10(?:Plus)?)?|DV|AMZN|NF|WEB(?:Rip)?|Blu[ ._-]?Ray|HDTV|PROPER|REPACK|[hx]26[45]|HEVC|AAC|EAC3)(?=$|[^a-z0-9])"#
        let end = suffix.range(of: metadata, options: .regularExpression)?.lowerBound ?? suffix.endIndex
        let title = String(suffix[..<end]).replacingOccurrences(of: #"[._/\\:]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        return (number, title.isEmpty ? nil : title)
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
        guard password?.utf8.contains(where: { $0 == 0 || $0 == 10 || $0 == 13 }) != true else {
            throw RelayError.message("The archive password contains an unsupported line break or control character.")
        }
        let process = try sandboxedProcess(tool: tool, target: target) { output in
            ["x", "-y", "-bd", "-spd", "-aou", "-o\(output)"]
                + (keepNFO ? [] : ["-ssc-", "-xr!*.nfo"]) + ["--", archive.path]
        }
        let terminalInput = Pipe()
        if let password {
            try terminalInput.fileHandleForWriting.write(contentsOf: Data((password + "\n").utf8))
        }
        try terminalInput.fileHandleForWriting.close()
        process.standardInput = terminalInput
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
        guard process.terminationStatus == 0 else {
            throw RelayError.message("The archive could not be extracted. The downloaded files were kept.")
        }
    }
}
