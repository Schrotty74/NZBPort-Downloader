import CryptoKit
import Foundation

/// Checks received slices against the checksums in a PAR2 recovery set.
struct ProgressivePAR2Index: Sendable {
    struct File: Sendable {
        let size: Int64
        let sliceSize: Int
        let hashes: [Data]
        var sliceCount: Int { hashes.count }

        func matches(_ data: Data, slice: Int) -> Bool {
            guard hashes.indices.contains(slice) else { return false }
            let remaining = size - Int64(slice) * Int64(sliceSize)
            let count = Int(min(Int64(sliceSize), remaining))
            guard count > 0, data.count == count else { return false }
            var hash = Insecure.MD5()
            hash.update(data: data)
            if count < sliceSize {
                let zeros = Data(repeating: 0, count: min(65_536, sliceSize - count))
                var padding = sliceSize - count
                while padding > 0 {
                    let length = min(padding, zeros.count)
                    hash.update(data: zeros.prefix(length))
                    padding -= length
                }
            }
            return Data(hash.finalize()) == hashes[slice]
        }
    }

    let files: [String: File]

    init?(data: Data) {
        struct Description {
            let name: String
            let size: Int64
        }
        let magic = Data("PAR2\0PKT".utf8)
        let mainType = Data("PAR 2.0\0Main\0\0\0\0".utf8)
        let descriptionType = Data("PAR 2.0\0FileDesc".utf8)
        let checksumType = Data("PAR 2.0\0IFSC\0\0\0\0".utf8)
        func integer(_ offset: Int, bytes: Int) -> UInt64 {
            var value: UInt64 = 0
            for index in 0..<bytes { value |= UInt64(data[offset + index]) << (index * 8) }
            return value
        }
        var position = 0
        var setID: Data?
        var sliceSize: Int?
        var members: Set<Data> = []
        var descriptions: [Data: Description] = [:]
        var checksums: [Data: [Data]] = [:]
        while position < data.count {
            guard data.count - position >= 64, data.subdata(in: position..<(position + 8)) == magic else { return nil }
            let length = integer(position + 8, bytes: 8)
            guard length >= 64, length % 4 == 0, length <= UInt64(data.count - position) else { return nil }
            let end = position + Int(length)
            let packetHash = Data(Insecure.MD5.hash(data: data.subdata(in: (position + 32)..<end)))
            guard packetHash == data.subdata(in: (position + 16)..<(position + 32)) else { return nil }
            let currentSet = data.subdata(in: (position + 32)..<(position + 48))
            if let setID, setID != currentSet { return nil }
            setID = currentSet
            let type = data.subdata(in: (position + 48)..<(position + 64))
            let body = position + 64
            let bodySize = end - body
            if type == mainType {
                guard bodySize >= 12, (bodySize - 12) % 16 == 0 else { return nil }
                let block = integer(body, bytes: 8)
                let count = integer(body + 8, bytes: 4)
                guard block > 0, block <= 64 * 1_048_576, block % 4 == 0,
                      count <= UInt64((bodySize - 12) / 16) else { return nil }
                let ids = (0..<Int(count)).map { index in
                    data.subdata(in: (body + 12 + index * 16)..<(body + 28 + index * 16))
                }
                guard Set(ids).count == ids.count else { return nil }
                if let sliceSize, sliceSize != Int(block) || members != Set(ids) { return nil }
                sliceSize = Int(block)
                members = Set(ids)
            } else if type == descriptionType {
                guard bodySize > 56 else { return nil }
                let id = data.subdata(in: body..<(body + 16))
                let size = integer(body + 48, bytes: 8)
                guard size <= Int64.max else { return nil }
                var nameData = data.subdata(in: (body + 56)..<end)
                while nameData.last == 0 { nameData.removeLast() }
                guard let name = String(data: nameData, encoding: .utf8), DirectPAR2.safeFilename(name) else { return nil }
                if let prior = descriptions[id], prior.name != name || prior.size != Int64(size) { return nil }
                descriptions[id] = Description(name: name, size: Int64(size))
            } else if type == checksumType {
                guard bodySize >= 16, (bodySize - 16) % 20 == 0 else { return nil }
                let id = data.subdata(in: body..<(body + 16))
                let hashes = (0..<((bodySize - 16) / 20)).map { index in
                    data.subdata(in: (body + 16 + index * 20)..<(body + 32 + index * 20))
                }
                if let prior = checksums[id], prior != hashes { return nil }
                checksums[id] = hashes
            }
            position = end
        }
        guard let sliceSize, !members.isEmpty else { return nil }
        var result: [String: File] = [:]
        for id in members {
            guard let description = descriptions[id], let hashes = checksums[id] else { return nil }
            let expected = description.size / Int64(sliceSize) + (description.size % Int64(sliceSize) == 0 ? 0 : 1)
            guard expected == hashes.count, result[description.name] == nil else { return nil }
            result[description.name] = File(size: description.size, sliceSize: sliceSize, hashes: hashes)
        }
        files = result
    }
}
