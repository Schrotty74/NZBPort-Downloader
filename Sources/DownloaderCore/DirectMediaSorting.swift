import Foundation

extension DirectArchiveExtraction {
    static func generatedOutputFolder(for job: DirectDownloadJob, replacesDots: Bool) -> URL {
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

    static func mediaTitle(for job: DirectDownloadJob, kind: CategoryRecognition.Kind? = nil) -> String? {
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

    static func nameMedia(in staging: URL, job: DirectDownloadJob, title: String) throws {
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
        if (job.mediaKind ?? job.category) == CategoryRecognition.Kind.series.rawValue {
            try flattenEpisodeFolders(in: staging)
        }
        let files = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: keys)
        let videos = try files.filter { file in
            guard Self.videoExtensions.contains(file.pathExtension.lowercased()) else { return false }
            let stemKey = folderKey(file.deletingPathExtension().lastPathComponent)
            if stemKey != folderKey(title), stemKey == "sample" || stemKey.hasSuffix(" sample") { return false }
            let item = try file.resourceValues(forKeys: Set(keys))
            return item.isRegularFile == true && item.isSymbolicLink != true
        }
        return (files, videos)
    }

    private static func flattenEpisodeFolders(in staging: URL) throws {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        let entries = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: Array(keys))
        var groups: [(folder: URL, episode: String, files: [URL])] = []
        for folder in entries {
            try Task.checkCancellation()
            let item = try folder.resourceValues(forKeys: keys)
            guard item.isDirectory == true, item.isSymbolicLink != true,
                  let number = episode(in: folder.lastPathComponent)?.number else { continue }
            let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
            let videos = try files.filter { file in
                guard videoExtensions.contains(file.pathExtension.lowercased()) else { return false }
                let values = try file.resourceValues(forKeys: keys)
                return values.isRegularFile == true && values.isSymbolicLink != true
            }
            guard videos.count == 1, let video = videos.first else { continue }
            let label = video.deletingPathExtension().lastPathComponent
            guard episode(in: label)?.number == number, !folderKey(label).hasSuffix(" sample") else { continue }
            let group = mediaGroup(for: video, files: files)
            guard try group.allSatisfy({ file in
                let values = try file.resourceValues(forKeys: keys)
                return values.isRegularFile == true && values.isSymbolicLink != true
            }) else { continue }
            groups.append((folder, number, group))
        }
        let numbers = Set(groups.map(\.episode))
        guard numbers.count > 1, numbers.count == groups.count else { return }
        var names = Set(entries.map { DirectPAR2.normalizedKey($0.lastPathComponent) })
        guard groups.flatMap(\.files).allSatisfy({
            names.insert(DirectPAR2.normalizedKey($0.lastPathComponent)).inserted
        }) else { return }
        for group in groups {
            for file in group.files {
                try Task.checkCancellation()
                try fm.moveItem(at: file, to: staging.appendingPathComponent(file.lastPathComponent))
            }
            if try fm.contentsOfDirectory(atPath: group.folder.path).isEmpty {
                try fm.removeItem(at: group.folder)
            }
        }
    }

    private static func mediaGroup(for video: URL, files: [URL]) -> [URL] {
        let stem = folderKey(video.deletingPathExtension().lastPathComponent)
        let sidecars: Set<String> = ["ass", "nfo", "srt", "ssa", "sub", "vtt"]
        return files.filter { file in
            file == video || (sidecars.contains(file.pathExtension.lowercased())
                && folderKey(file.deletingPathExtension().lastPathComponent) == stem)
        }
    }

    static func sortMedia(in staging: URL, into output: URL, job: DirectDownloadJob,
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
        let names = moves.map { DirectPAR2.normalizedKey($0.components.joined(separator: "/")) }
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
}
