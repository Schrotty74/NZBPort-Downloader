import Foundation

enum DirectPAR2 {
    static let packetMagic = Data("PAR2\0PKT".utf8)
    static let mainPacketType = Data("PAR 2.0\0Main\0\0\0\0".utf8)
    static let fileDescPacketType = Data("PAR 2.0\0FileDesc".utf8)
    static let checksumPacketType = Data("PAR 2.0\0IFSC\0\0\0\0".utf8)
    static let recoverySlicePacketType = Data("PAR 2.0\0RecvSlic".utf8)

    static func normalizedKey(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let start = data.startIndex + offset
        var value: UInt32 = 0
        for index in 0..<4 { value |= UInt32(data[start + index]) << (index * 8) }
        return value
    }

    static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        let start = data.startIndex + offset
        var value: UInt64 = 0
        for index in 0..<8 { value |= UInt64(data[start + index]) << (index * 8) }
        return value
    }

    static func safeFilename(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".."
            && name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil
    }

    static func setName(_ filename: String) -> String {
        normalizedKey(filename)
            .replacingOccurrences(of: #"\.vol[0-9]+\+[0-9]+\.par2$"#, with: ".par2", options: .regularExpression)
    }

    static func repair(in staging: URL, tool: URL, required: Set<String> = [], fragments: [URL] = [],
                       requiresRecovery: Bool = false, continuingRepair: Bool = false,
                       expectedSets: Set<String> = [], verifyOnly: Bool = false) async throws {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        let originals = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: keys)
        let allowedNames = Set((originals.map(\.lastPathComponent) + Array(required) + Array(DirectDeobfuscation.par2DeclaredFilenames(in: staging))).map(normalizedKey))
        for name in required where !continuingRepair && fm.fileExists(atPath: staging.appendingPathComponent(name).path) {
            throw RelayError.message("The download includes an invalid or duplicate filename.")
        }
        let parity = try originals.filter { file in
            guard file.pathExtension.lowercased() == "par2" else { return false }
            let values = try file.resourceValues(forKeys: Set(keys))
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
        guard !parity.isEmpty else {
            if requiresRecovery || !required.isEmpty || !expectedSets.isEmpty {
                throw IncompleteUsenetDownload.unavailableRecovery
            }
            return
        }
        guard fm.isExecutableFile(atPath: tool.path) else {
            throw RelayError.message("The PAR2 helper is missing from this build of NZBPort Downloader.")
        }
        let groups = Dictionary(grouping: parity) { setName($0.lastPathComponent) }
        guard expectedSets.isSubset(of: groups.keys) else {
            throw IncompleteUsenetDownload.unavailableRecovery
        }
        for (name, group) in groups.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            guard let index = group.first(where: { normalizedKey($0.lastPathComponent) == name })
                ?? group.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first else { continue }
            let process = try DirectArchiveExtraction.sandboxedProcess(tool: tool, target: staging) { output in
                let base = URL(fileURLWithPath: output, isDirectory: true)
                let indexPath = base.appendingPathComponent(index.lastPathComponent).path
                let partialPaths = fragments.map {
                    base.appendingPathComponent($0.deletingLastPathComponent().lastPathComponent)
                        .appendingPathComponent($0.lastPathComponent).path
                }
                return [verifyOnly ? "v" : "r", "-q", "-m128", "-t2", "-B\(output)", "--", indexPath] + partialPaths
            }
            try await DirectArchiveExtraction.runProcess(process)
            guard process.terminationStatus == 0 else {
                throw IncompleteUsenetDownload.insufficientRecovery
            }
        }
        guard !verifyOnly else { return }
        for name in required {
            let item = staging.appendingPathComponent(name)
            guard let values = try? item.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, values.isSymbolicLink != true else {
                throw IncompleteUsenetDownload.insufficientRecovery
            }
        }
        // Keep only downloaded files and expected repairs, without the helper's backup copies.
        for item in try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
        where !allowedNames.contains(normalizedKey(item.lastPathComponent)) {
            try fm.removeItem(at: item)
        }
    }
}
