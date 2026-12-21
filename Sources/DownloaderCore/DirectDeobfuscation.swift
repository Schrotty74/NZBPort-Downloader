import CryptoKit
import Foundation

/// Restores readable filenames for obfuscated Usenet downloads using PAR2 metadata and file signatures.
enum DirectDeobfuscation {
    struct FileDescription: Sendable, Equatable {
        let name: String
        let size: Int64
        let hash16k: Data
        let hashFull: Data
    }

    struct PAR2FileInfo: Sendable {
        let setID: Data
        let recoverySliceCount: Int
        let minExponent: UInt32?
        let descriptions: [FileDescription]
    }

    private static let par2Magic = Data("PAR2\0PKT".utf8)
    private static let fileDescType = Data("PAR 2.0\0FileDesc".utf8)
    private static let recoverySliceType = Data("PAR 2.0\0RecvSlic".utf8)
    private static let maxPackets = 100_000
    private static let maxFileDescPacketLength: UInt64 = 4_096
    private static let hashChunkSize = 1_048_576
    private static let maxNZBSize: Int64 = 16 * 1_048_576

    private static let knownExtensions: Set<String> = [
        // Video
        "avi", "m2ts", "m4v", "mkv", "mov", "mp4", "mpeg", "mpg", "ts", "webm", "wmv", "iso",
        // Audio
        "aac", "ac3", "dts", "flac", "m4a", "mp3", "ogg", "opus", "wav",
        // Archives
        "rar", "zip", "7z", "tar", "gz", "bz2", "xz",
        // Auxiliary / Metadata
        "ass", "idx", "nfo", "nzb", "par", "par2", "pdf", "sfv", "srr", "srt", "ssa", "sub", "txt", "vtt",
        "jpg", "jpeg", "png", "webp"
    ]

    private static let videoExtensions: Set<String> = [
        "avi", "m2ts", "m4v", "mkv", "mov", "mp4", "mpeg", "mpg", "ts", "webm", "wmv"
    ]

    private static let singleArchiveExtensions: Set<String> = ["rar", "7z", "zip"]

    static func inspectPAR2File(_ url: URL) -> PAR2FileInfo? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let rawSize = values.fileSize, rawSize >= 64 else {
            return nil
        }
        let fileSize = UInt64(rawSize)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let leading = try? handle.read(upToCount: 8), leading == par2Magic else { return nil }

        var offset: UInt64 = 0
        var packetCount = 0
        var setID: Data?
        var recoverySliceCount = 0
        var minExponent: UInt32?
        var descriptions: [FileDescription] = []

        while offset < fileSize, packetCount < maxPackets {
            guard fileSize - offset >= 64 else { break }
            do {
                try handle.seek(toOffset: offset)
                guard let header = try handle.read(upToCount: 64), header.count == 64 else { return nil }
                guard header.subdata(in: 0..<8) == par2Magic else {
                    return packetCount == 0 ? nil : PAR2FileInfo(
                        setID: setID!,
                        recoverySliceCount: recoverySliceCount,
                        minExponent: minExponent,
                        descriptions: descriptions
                    )
                }
                let length = readUInt64LE(header, at: 8)
                guard length >= 64, length % 4 == 0, length <= fileSize - offset else {
                    return packetCount == 0 ? nil : PAR2FileInfo(
                        setID: setID!,
                        recoverySliceCount: recoverySliceCount,
                        minExponent: minExponent,
                        descriptions: descriptions
                    )
                }
                let packetMD5 = header.subdata(in: 16..<32)
                let currentSetID = header.subdata(in: 32..<48)
                if let existingSetID = setID {
                    guard existingSetID == currentSetID else { return nil }
                } else {
                    setID = currentSetID
                }
                let packetType = header.subdata(in: 48..<64)
                let bodyLength = length - 64

                if packetCount == 0 {
                    // Verify MD5 of the first packet to confirm genuine PAR2 data.
                    let payloadMD5 = try md5Range(handle: handle, start: offset + 32, length: length - 32)
                    guard payloadMD5 == packetMD5 else { return nil }
                }

                if packetType == fileDescType, bodyLength > 56, length <= maxFileDescPacketLength {
                    if packetCount > 0 {
                        let payloadMD5 = try md5Range(handle: handle, start: offset + 32, length: length - 32)
                        guard payloadMD5 == packetMD5 else {
                            offset += length
                            packetCount += 1
                            continue
                        }
                    }
                    try handle.seek(toOffset: offset + 64)
                    if let body = try handle.read(upToCount: Int(bodyLength)), body.count == Int(bodyLength) {
                        let hashFull = body.subdata(in: 16..<32)
                        let hash16k = body.subdata(in: 32..<48)
                        let sizeRaw = readUInt64LE(body, at: 48)
                        if sizeRaw <= UInt64(Int64.max) {
                            var nameData = body.subdata(in: 56..<body.count)
                            while nameData.last == 0 { nameData.removeLast() }
                            if let name = String(data: nameData, encoding: .utf8),
                               DirectPAR2.safeFilename(name),
                               !name.hasPrefix("."),
                               name.utf8.count <= 255 {
                                descriptions.append(FileDescription(
                                    name: name,
                                    size: Int64(sizeRaw),
                                    hash16k: hash16k,
                                    hashFull: hashFull
                                ))
                            }
                        }
                    }
                } else if packetType == recoverySliceType, bodyLength >= 4 {
                    recoverySliceCount += 1
                    try handle.seek(toOffset: offset + 64)
                    if let expData = try handle.read(upToCount: 4), expData.count == 4 {
                        let exponent = readUInt32LE(expData, at: 0)
                        if let current = minExponent {
                            minExponent = min(current, exponent)
                        } else {
                            minExponent = exponent
                        }
                    }
                }

                offset += length
                packetCount += 1
            } catch {
                return packetCount == 0 ? nil : setID.map {
                    PAR2FileInfo(
                        setID: $0,
                        recoverySliceCount: recoverySliceCount,
                        minExponent: minExponent,
                        descriptions: descriptions
                    )
                }
            }
        }

        guard packetCount > 0, let setID else { return nil }
        return PAR2FileInfo(
            setID: setID,
            recoverySliceCount: recoverySliceCount,
            minExponent: minExponent,
            descriptions: descriptions
        )
    }

    static func par2DeclaredFilenames(in directory: URL) -> Set<String> {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let items = try? fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        ) else { return [] }
        var names = Set<String>()
        for item in items where item.pathExtension.lowercased() == "par2" {
            guard let info = inspectPAR2File(item) else { continue }
            for desc in info.descriptions {
                names.insert(desc.name)
            }
        }
        return names
    }

    static func deobfuscateWithPAR2(in directory: URL) throws {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let items = try fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )
        let files = items.filter { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
        guard !files.isEmpty else { return }

        var occupiedNames = Set(files.map { normalizedKey($0.lastPathComponent) })
        var par2Groups: [Data: [(url: URL, info: PAR2FileInfo)]] = [:]
        var allDescriptions: [FileDescription] = []
        var seenDescriptions = Set<String>()
        var nonPAR2Files: [URL] = []

        for file in files {
            try Task.checkCancellation()
            if let info = inspectPAR2File(file) {
                par2Groups[info.setID, default: []].append((file, info))
                for desc in info.descriptions {
                    let key = "\(normalizedKey(desc.name))|\(desc.size)|\(desc.hash16k.base64EncodedString())|\(desc.hashFull.base64EncodedString())"
                    if seenDescriptions.insert(key).inserted {
                        allDescriptions.append(desc)
                    }
                }
            } else {
                nonPAR2Files.append(file)
            }
        }

        guard !par2Groups.isEmpty else { return }

        // 1. Rename obfuscated PAR2 files so PAR2 tools and cleanup recognize them.
        for (setID, entries) in par2Groups.sorted(by: { $0.key.lexicographicallyPrecedes($1.key) }) {
            let obfuscated = entries.filter { $0.url.pathExtension.lowercased() != "par2" }
            guard !obfuscated.isEmpty else { continue }

            let baseName: String
            if let existing = entries.first(where: { $0.url.pathExtension.lowercased() == "par2" }) {
                baseName = par2BaseStem(existing.url.lastPathComponent)
            } else {
                let hex = setID.prefix(4).map { String(format: "%02x", $0) }.joined()
                baseName = "par2-\(hex)"
            }

            let sorted = obfuscated.sorted { lhs, rhs in
                let leftIsIndex = lhs.info.recoverySliceCount == 0
                let rightIsIndex = rhs.info.recoverySliceCount == 0
                if leftIsIndex != rightIsIndex { return leftIsIndex }
                let leftExp = lhs.info.minExponent ?? .max
                let rightExp = rhs.info.minExponent ?? .max
                if leftExp != rightExp { return leftExp < rightExp }
                return lhs.url.lastPathComponent < rhs.url.lastPathComponent
            }

            var nextVolumeOffset = 0
            for entry in sorted {
                try Task.checkCancellation()
                let candidateName: String
                if entry.info.recoverySliceCount == 0 {
                    let indexName = "\(baseName).par2"
                    if !occupiedNames.contains(normalizedKey(indexName)) {
                        candidateName = indexName
                    } else {
                        var vol = 0
                        while occupiedNames.contains(normalizedKey("\(baseName).vol\(vol)+0.par2")) {
                            vol += 1
                        }
                        candidateName = "\(baseName).vol\(vol)+0.par2"
                    }
                } else {
                    let count = entry.info.recoverySliceCount
                    var offset = entry.info.minExponent.map(Int.init) ?? nextVolumeOffset
                    while occupiedNames.contains(normalizedKey("\(baseName).vol\(offset)+\(count).par2")) {
                        offset += 1
                    }
                    nextVolumeOffset = max(nextVolumeOffset, offset + count)
                    candidateName = "\(baseName).vol\(offset)+\(count).par2"
                }

                let target = directory.appendingPathComponent(candidateName)
                let oldKey = normalizedKey(entry.url.lastPathComponent)
                try fm.moveItem(at: entry.url, to: target)
                occupiedNames.remove(oldKey)
                occupiedNames.insert(normalizedKey(candidateName))
            }
        }

        // 2. Rename obfuscated payload files using PAR2 FileDesc metadata.
        let unmatchedDescriptions = allDescriptions.filter { !occupiedNames.contains(normalizedKey($0.name)) }
        guard !unmatchedDescriptions.isEmpty, !nonPAR2Files.isEmpty else { return }

        struct FileKey: Hashable {
            let size: Int64
            let hash16k: Data
        }

        var descriptionsByKey: [FileKey: [FileDescription]] = [:]
        for desc in unmatchedDescriptions {
            descriptionsByKey[FileKey(size: desc.size, hash16k: desc.hash16k), default: []].append(desc)
        }

        var candidatesByKey: [FileKey: [URL]] = [:]
        for file in nonPAR2Files {
            try Task.checkCancellation()
            guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { continue }
            let fileSize = Int64(size)
            // Skip files whose size does not match any unmatched FileDesc.
            guard unmatchedDescriptions.contains(where: { $0.size == fileSize }) else { continue }
            guard let hash16k = try? computeMD5(of: file, limit: 16_384) else { continue }
            let key = FileKey(size: fileSize, hash16k: hash16k)
            if descriptionsByKey[key] != nil {
                candidatesByKey[key, default: []].append(file)
            }
        }

        var usedDescriptionNames = Set<String>()
        for (key, candidateFiles) in candidatesByKey {
            guard let matchingDescriptions = descriptionsByKey[key] else { continue }
            if candidateFiles.count == 1 && matchingDescriptions.count == 1 {
                let file = candidateFiles[0]
                let desc = matchingDescriptions[0]
                let targetKey = normalizedKey(desc.name)
                if !occupiedNames.contains(targetKey), usedDescriptionNames.insert(targetKey).inserted {
                    try Task.checkCancellation()
                    let target = directory.appendingPathComponent(desc.name)
                    let oldKey = normalizedKey(file.lastPathComponent)
                    try fm.moveItem(at: file, to: target)
                    occupiedNames.remove(oldKey)
                    occupiedNames.insert(targetKey)
                }
            } else {
                // Disambiguate using full-file MD5.
                for file in candidateFiles {
                    try Task.checkCancellation()
                    let fullHash = try computeMD5(of: file, limit: nil)
                    guard let desc = matchingDescriptions.first(where: { $0.hashFull == fullHash }) else { continue }
                    let targetKey = normalizedKey(desc.name)
                    if !occupiedNames.contains(targetKey), usedDescriptionNames.insert(targetKey).inserted {
                        let target = directory.appendingPathComponent(desc.name)
                        let oldKey = normalizedKey(file.lastPathComponent)
                        try fm.moveItem(at: file, to: target)
                        occupiedNames.remove(oldKey)
                        occupiedNames.insert(targetKey)
                    }
                }
            }
        }
    }

    static func deobfuscateByContent(in directory: URL, title: String) throws {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let items = try fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )
        let files = items.filter { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
        guard !files.isEmpty else { return }

        var occupiedNames = Set(files.map { normalizedKey($0.lastPathComponent) })
        let hasExistingVideo = files.contains { videoExtensions.contains($0.pathExtension.lowercased()) }

        var detected: [(url: URL, ext: String)] = []
        for file in files {
            try Task.checkCancellation()
            guard !hasKnownExtension(file.lastPathComponent) else { continue }
            let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            guard let ext = detectExtension(of: file, size: size) else { continue }
            detected.append((file, ext))
        }
        guard !detected.isEmpty else { return }

        // Only rename detected single-file archives when there is exactly one candidate of that type.
        let archiveCounts = Dictionary(grouping: detected.filter { singleArchiveExtensions.contains($0.ext) }, by: \.ext)
            .mapValues(\.count)
        let eligible = detected.filter { item in
            if singleArchiveExtensions.contains(item.ext) {
                return archiveCounts[item.ext] == 1
            }
            return true
        }

        let detectedVideos = eligible.filter { videoExtensions.contains($0.ext) }
        let sanitizedTitle = sanitizeTitle(title)

        for item in eligible {
            try Task.checkCancellation()
            let currentName = item.url.lastPathComponent
            let newName: String
            if videoExtensions.contains(item.ext),
               detectedVideos.count == 1,
               !hasExistingVideo,
               !sanitizedTitle.isEmpty,
               !occupiedNames.contains(normalizedKey("\(sanitizedTitle).\(item.ext)")) {
                newName = "\(sanitizedTitle).\(item.ext)"
            } else {
                let stem = item.url.pathExtension.isEmpty ? currentName : item.url.deletingPathExtension().lastPathComponent
                let preferred = "\(stem).\(item.ext)"
                if !occupiedNames.contains(normalizedKey(preferred)) {
                    newName = preferred
                } else {
                    newName = "\(currentName).\(item.ext)"
                }
            }
            guard !occupiedNames.contains(normalizedKey(newName)) else { continue }
            let target = directory.appendingPathComponent(newName)
            let oldKey = normalizedKey(currentName)
            try fm.moveItem(at: item.url, to: target)
            occupiedNames.remove(oldKey)
            occupiedNames.insert(normalizedKey(newName))
        }
    }

    private static func hasKnownExtension(_ filename: String) -> Bool {
        let lower = filename.lowercased()
        let ext = URL(fileURLWithPath: lower).pathExtension
        if knownExtensions.contains(ext) { return true }
        if lower.range(of: #"\.(?:r|z)[0-9]{2,3}$"#, options: .regularExpression) != nil { return true }
        if lower.range(of: #"\.(?:7z|zip)\.[0-9]+$"#, options: .regularExpression) != nil { return true }
        return false
    }

    private static func detectExtension(of url: URL, size: Int64) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let readCount = size <= maxNZBSize ? 512 : 64
        guard let data = try? handle.read(upToCount: readCount), data.count >= 4 else { return nil }
        let bytes = [UInt8](data)

        // Skip PAR2 files (handled by deobfuscateWithPAR2).
        if bytes.count >= 8, Data(bytes.prefix(8)) == par2Magic { return nil }

        // EBML (MKV / WebM)
        if bytes.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) {
            let header = Data(bytes.prefix(64))
            return header.range(of: Data("webm".utf8)) != nil ? "webm" : "mkv"
        }

        // ISO BMFF (MP4 / MOV / M4V)
        if bytes.count >= 12, bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 {
            let brand = String(bytes: bytes[8..<12], encoding: .ascii)
            if brand == "qt  " { return "mov" }
            if brand == "M4V " { return "m4v" }
            return "mp4"
        }

        // RIFF AVI
        if bytes.count >= 12,
           bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x41, bytes[9] == 0x56, bytes[10] == 0x49, bytes[11] == 0x20 {
            return "avi"
        }

        // RAR5 / RAR4
        if bytes.starts(with: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00])
            || bytes.starts(with: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]) {
            return "rar"
        }

        // 7-Zip
        if bytes.starts(with: [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) {
            return "7z"
        }

        // ZIP
        if bytes.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            return "zip"
        }

        // NZB XML
        if size <= maxNZBSize,
           let prefix = String(data: data, encoding: .utf8),
           prefix.lowercased().contains("<nzb") {
            return "nzb"
        }

        return nil
    }

    private static func sanitizeTitle(_ title: String) -> String {
        let disallowed = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let cleaned = title.components(separatedBy: disallowed).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .drop(while: { $0 == "." })
        var result = String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        while result.utf8.count > 240 {
            result.removeLast()
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return DirectPAR2.safeFilename(result) && !result.hasPrefix(".") ? result : ""
    }

    private static func par2BaseStem(_ filename: String) -> String {
        let stripped = filename.replacingOccurrences(
            of: #"(?i)\.vol[0-9]+\+[0-9]+\.par2$"#, with: "", options: .regularExpression
        )
        if stripped != filename { return stripped }
        return filename.replacingOccurrences(of: #"(?i)\.par2$"#, with: "", options: .regularExpression)
    }

    private static func normalizedKey(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func computeMD5(of url: URL, limit: Int?) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = Insecure.MD5()
        if let limit {
            if let chunk = try handle.read(upToCount: limit), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
        } else {
            while true {
                try Task.checkCancellation()
                guard let chunk = try handle.read(upToCount: hashChunkSize), !chunk.isEmpty else { break }
                hasher.update(data: chunk)
            }
        }
        return Data(hasher.finalize())
    }

    private static func md5Range(handle: FileHandle, start: UInt64, length: UInt64) throws -> Data {
        try handle.seek(toOffset: start)
        var hasher = Insecure.MD5()
        var remaining = length
        while remaining > 0 {
            let toRead = Int(min(remaining, UInt64(hashChunkSize)))
            guard let chunk = try handle.read(upToCount: toRead), !chunk.isEmpty else {
                throw RelayError.message("Unexpected end of file while reading PAR2 packet.")
            }
            hasher.update(data: chunk)
            remaining -= UInt64(chunk.count)
        }
        return Data(hasher.finalize())
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let start = data.startIndex + offset
        var value: UInt32 = 0
        for index in 0..<4 {
            value |= UInt32(data[start + index]) << (index * 8)
        }
        return value
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        let start = data.startIndex + offset
        var value: UInt64 = 0
        for index in 0..<8 {
            value |= UInt64(data[start + index]) << (index * 8)
        }
        return value
    }
}
