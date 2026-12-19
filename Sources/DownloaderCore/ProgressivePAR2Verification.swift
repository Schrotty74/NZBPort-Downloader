import Foundation

/// Checks only PAR2 slices fully covered by received article ranges. The final
/// PAR2 helper still verifies or repairs the assembled files before publication.
actor ProgressivePAR2Verification {
    private struct Progress {
        var receiptCount = 0
        var slices = IndexSet()
    }

    private let manifest: DirectNZB
    private let writer: DirectWriteStorage
    private let indexFiles: [Int]
    private var progress: [Int: Progress] = [:]
    private var confirmed = Set<Int>()
    private var rejected = Set<Int>()
    private var unavailable = false

    init(manifest: DirectNZB, writer: DirectWriteStorage, indexFiles: [Int]) {
        self.manifest = manifest
        self.writer = writer
        self.indexFiles = indexFiles
    }

    func confirmation(for file: Int) -> Bool? {
        if unavailable || rejected.contains(file) { return false }
        return confirmed.contains(file) ? true : nil
    }

    func verifiedSliceCount(for file: Int) -> Int { progress[file]?.slices.count ?? 0 }

    func run() async {
        do {
            let files = try await loadIndexFiles()
            let payload = manifest.files.indices.filter { !manifest.files[$0].isPAR2 }
            while !Task.isCancelled, await !writer.downloadFailed {
                for index in payload where !confirmed.contains(index) && !rejected.contains(index) {
                    try Task.checkCancellation()
                    if let input = await writer.verificationInput(file: index, after: progress[index]?.receiptCount ?? 0) {
                        try verify(input, for: index, metadata: files)
                    }
                }
                if confirmed.count + rejected.count == payload.count { break }
                if await writer.downloadFinished { break }
                try await Task.sleep(for: .milliseconds(150))
            }
        } catch { unavailable = true }
    }

    private func loadIndexFiles() async throws -> [String: ProgressivePAR2Index.File] {
        var pending = Set(indexFiles)
        var files: [String: ProgressivePAR2Index.File] = [:]
        var ambiguous = Set<String>()
        while !pending.isEmpty {
            try Task.checkCancellation()
            for index in pending {
                guard let input = await writer.verificationInput(file: index, after: 0),
                      input.receiptCount == manifest.files[index].segments.count else { continue }
                // Large or unsupported indexes can still use the normal PAR2 helper after download.
                guard input.size > 0, input.size <= 16 * 1024 * 1024, !input.hasOverlap,
                      input.ranges == [0..<input.size],
                      let data = try? Data(contentsOf: input.url), Int64(data.count) == input.size,
                      let table = ProgressivePAR2Index(data: data) else { throw IncompleteUsenetDownload.unavailableRecovery }
                for (name, entry) in table.files {
                    if files.updateValue(entry, forKey: name) != nil { ambiguous.insert(name) }
                }
                pending.remove(index)
            }
            if pending.isEmpty { break }
            if await writer.downloadFinished { throw IncompleteUsenetDownload.unavailableRecovery }
            if await writer.downloadFailed { throw IncompleteUsenetDownload.unavailableRecovery }
            try await Task.sleep(for: .milliseconds(150))
        }
        for name in ambiguous { files.removeValue(forKey: name) }
        return files
    }

    private func verify(_ input: DirectWriteStorage.VerificationInput, for index: Int,
                        metadata: [String: ProgressivePAR2Index.File]) throws {
        let file = manifest.files[index]
        var current = progress[index] ?? Progress()
        let finalReceipt = input.receiptCount == file.segments.count
        let name = file.suggestedFilename ?? file.outputFilename(from: input.encodedName)
        guard !input.hasOverlap, let expected = metadata[name], input.size == expected.size else {
            if input.hasOverlap || finalReceipt { rejected.insert(index) }
            progress[index] = Progress(receiptCount: input.receiptCount)
            return
        }

        let sliceSize = Int64(expected.sliceSize)
        var covered = IndexSet()
        for range in input.ranges {
            let first = Int(range.lowerBound / sliceSize + (range.lowerBound % sliceSize == 0 ? 0 : 1))
            let end = range.upperBound == input.size ? expected.sliceCount : Int(range.upperBound / sliceSize)
            if first < end { covered.insert(integersIn: first..<end) }
        }
        let unchecked = covered.subtracting(current.slices)
        if !unchecked.isEmpty {
            let handle = try FileHandle(forReadingFrom: input.url)
            defer { try? handle.close() }
            for slice in unchecked {
                try Task.checkCancellation()
                let offset = Int64(slice) * sliceSize
                let count = Int(min(sliceSize, input.size - offset))
                try handle.seek(toOffset: UInt64(offset))
                guard let bytes = try handle.read(upToCount: count), bytes.count == count,
                      expected.matches(bytes, slice: slice) else {
                    rejected.insert(index)
                    return
                }
            }
            current.slices.formUnion(unchecked)
        }
        current.receiptCount = input.receiptCount
        progress[index] = current
        if finalReceipt {
            if current.slices.count == expected.sliceCount { confirmed.insert(index) }
            else { rejected.insert(index) }
        }
    }
}
