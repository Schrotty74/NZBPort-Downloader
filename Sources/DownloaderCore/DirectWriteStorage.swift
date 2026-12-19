import Foundation
import zlib

/// Writes decoded articles to their final offsets, keeping only receipts for resumption.
actor DirectWriteStorage {
    struct VerificationInput: Sendable {
        let url: URL
        let size: Int64
        let receiptCount: Int
        let encodedName: String
        let ranges: [Range<Int64>]
        let hasOverlap: Bool
    }

    private struct Receipt: Codable {
        let filename: String
        let offset: Int64
        let totalSize: Int64
        let count: Int
        let crc: UInt32
        let fullCRC32: UInt32?
    }

    private let directory: URL
    private var publishedNames: [URL: Set<String>] = [:]
    private var receipts: [Int: [Int: Receipt]] = [:]
    private(set) var downloadFinished = false
    private(set) var downloadFailed = false

    init(directory: URL) { self.directory = directory }

    func restore(file: Int, number: Int) -> Bool {
        guard let data = try? Data(contentsOf: receiptURL(file, number)),
              let receipt = try? PropertyListDecoder().decode(Receipt.self, from: data),
              receipt.offset >= 0, receipt.totalSize >= receipt.offset,
              receipt.count > 0, receipt.count <= 64 * 1_048_576,
              Int64(receipt.count) <= receipt.totalSize - receipt.offset,
              let input = try? FileHandle(forReadingFrom: partialURL(file)) else { return false }
        defer { try? input.close() }
        do {
            try input.seek(toOffset: UInt64(receipt.offset))
            guard let bytes = try input.read(upToCount: receipt.count), bytes.count == receipt.count,
                  checksum(bytes) == receipt.crc else { return false }
            receipts[file, default: [:]][number] = receipt
            return true
        } catch { return false }
    }

    func write(_ part: YEncPart, file: Int, number: Int) throws {
        if let prior = receipts[file]?.values.first {
            guard part.totalSize == prior.totalSize else { throw Self.incomplete }
        }
        let url = partialURL(file)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path), !fm.createFile(atPath: url.path, contents: nil) {
            throw RelayError.message("Could not create the downloaded file.")
        }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw Self.incomplete }
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        try output.seek(toOffset: UInt64(part.offset))
        try output.write(contentsOf: part.data)

        let receipt = Receipt(filename: part.filename, offset: part.offset, totalSize: part.totalSize,
                              count: part.data.count, crc: checksum(part.data), fullCRC32: part.fullCRC32)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(receipt).write(to: receiptURL(file, number), options: .atomic)
        receipts[file, default: [:]][number] = receipt
    }

    func isComplete(file: Int, manifest: DirectNZB.File) -> Bool {
        receipts[file]?.count == manifest.segments.count
    }

    func verificationInput(file: Int, after previousCount: Int) -> VerificationInput? {
        guard let saved = receipts[file], saved.count > previousCount,
              let first = saved[1] ?? saved.values.first else { return nil }
        var ranges: [Range<Int64>] = []
        var hasOverlap = false
        for receipt in saved.values.sorted(by: { $0.offset < $1.offset }) {
            let end = receipt.offset + Int64(receipt.count)
            if let last = ranges.last, receipt.offset <= last.upperBound {
                hasOverlap = hasOverlap || receipt.offset < last.upperBound
                ranges[ranges.count - 1] = last.lowerBound..<max(last.upperBound, end)
            } else {
                ranges.append(receipt.offset..<end)
            }
        }
        return VerificationInput(url: partialURL(file), size: first.totalSize, receiptCount: saved.count,
                                 encodedName: first.filename, ranges: ranges, hasOverlap: hasOverlap)
    }

    func resetAssembly(in directory: URL) { publishedNames.removeValue(forKey: directory) }

    func markDownloadFinished() { downloadFinished = true }
    func markDownloadFailed() { downloadFailed = true }

    @discardableResult
    func complete(file: Int, manifest: DirectNZB.File, in staging: URL, copy: Bool = false,
                  useNZBParityName: Bool = false) throws -> URL {
        guard let saved = receipts[file], let first = saved[1] else { throw Self.incomplete }
        var offset: Int64 = 0
        var fullCRC: UInt32?
        var combinedCRC: uLong = 0
        var namesVary = false
        for part in manifest.segments {
            guard let item = saved[part.number], item.totalSize == first.totalSize, item.offset == offset, item.count > 0,
                  Int64(item.count) <= first.totalSize - offset else { throw Self.incomplete }
            if let crc = item.fullCRC32 {
                guard fullCRC == nil || fullCRC == crc else { throw Self.incomplete }
                fullCRC = crc
            }
            if item.filename != first.filename { namesVary = true }
            combinedCRC = crc32_combine(combinedCRC, uLong(item.crc), numericCast(item.count))
            offset += Int64(item.count)
        }
        guard offset == first.totalSize, fullCRC.map({ uLong($0) == combinedCRC }) ?? true else {
            throw Self.incomplete
        }

        let source = partialURL(file)
        let handle = try FileHandle(forUpdating: source)
        defer { try? handle.close() }
        guard try handle.seekToEnd() == UInt64(first.totalSize) else { throw Self.incomplete }
        try handle.synchronize()

        let fm = FileManager.default
        let name = manifest.outputFilename(from: first.filename, namesVary: namesVary,
                                           useNZBParityName: useNZBParityName)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"),
              publishedNames[staging, default: []].insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
            throw RelayError.message("The download includes an invalid or duplicate filename.")
        }
        let target = staging.appendingPathComponent(name)
        // Keep the original data so an interrupted finalization can safely retry.
        if copy {
            try fm.copyItem(at: source, to: target)
        } else {
            do { try fm.linkItem(at: source, to: target) }
            catch { try fm.copyItem(at: source, to: target) }
        }
        return target
    }

    func copyPartial(file: Int, manifest: DirectNZB.File, to target: URL) throws -> String? {
        guard let saved = receipts[file], let first = saved.min(by: { $0.key < $1.key })?.value else {
            return manifest.suggestedFilename
        }
        try FileManager.default.copyItem(at: partialURL(file), to: target)
        return manifest.outputFilename(from: first.filename, namesVary: saved.values.contains { $0.filename != first.filename })
    }

    private func partialURL(_ file: Int) -> URL {
        directory.appendingPathComponent("\(file).partial")
    }

    private func receiptURL(_ file: Int, _ number: Int) -> URL {
        directory.appendingPathComponent("\(file)-\(number).receipt")
    }

    private func checksum(_ bytes: Data) -> UInt32 {
        bytes.withUnsafeBytes { buffer in
            UInt32(crc32(0, buffer.bindMemory(to: UInt8.self).baseAddress, uInt(buffer.count)))
        }
    }

    private static let incomplete = RelayError.message("The downloaded segments are incomplete or inconsistent.")
}
