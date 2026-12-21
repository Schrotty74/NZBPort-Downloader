import CryptoKit
import Foundation
import Testing
@testable import DownloaderCore

private func makePAR2Packet(setID: Data, type: String, body: Data) -> Data {
    var payload = Data()
    payload.append(setID)
    var typeBytes = Data(type.utf8)
    while typeBytes.count < 16 { typeBytes.append(0) }
    payload.append(typeBytes.prefix(16))
    payload.append(body)
    while payload.count % 4 != 0 { payload.append(0) }

    let totalLength = UInt64(32 + payload.count)
    let md5 = Data(Insecure.MD5.hash(data: payload))

    var packet = Data("PAR2\0PKT".utf8)
    for shift in stride(from: 0, to: 64, by: 8) {
        packet.append(UInt8((totalLength >> shift) & 0xFF))
    }
    packet.append(md5)
    packet.append(payload)
    return packet
}

private func makeFileDescPacket(setID: Data, name: String, data: Data) -> Data {
    let hashFull = Data(Insecure.MD5.hash(data: data))
    let hash16k = Data(Insecure.MD5.hash(data: data.prefix(16_384)))
    var fileIDInput = hash16k
    let size = UInt64(data.count)
    for shift in stride(from: 0, to: 64, by: 8) {
        fileIDInput.append(UInt8((size >> shift) & 0xFF))
    }
    let nameData = Data(name.utf8)
    fileIDInput.append(nameData)
    let fileID = Data(Insecure.MD5.hash(data: fileIDInput))

    var body = Data()
    body.append(fileID)
    body.append(hashFull)
    body.append(hash16k)
    for shift in stride(from: 0, to: 64, by: 8) {
        body.append(UInt8((size >> shift) & 0xFF))
    }
    body.append(nameData)
    return makePAR2Packet(setID: setID, type: "PAR 2.0\0FileDesc", body: body)
}

private func makeRecoverySlicePacket(setID: Data, exponent: UInt32, sliceBytes: Data) -> Data {
    var body = Data()
    for shift in stride(from: 0, to: 32, by: 8) {
        body.append(UInt8((exponent >> shift) & 0xFF))
    }
    body.append(sliceBytes)
    return makePAR2Packet(setID: setID, type: "PAR 2.0\0RecvSlic", body: body)
}

private func makeTempDir() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("deobf-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

@Test func deobfuscatesPAR2IndexAndRecoveryVolumesIntoSingleSet() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let setID = Data((0..<16).map { UInt8($0 + 1) })
    let payload = Data("hello world mkv".utf8)
    let indexPacket = makeFileDescPacket(setID: setID, name: "movie.mkv", data: payload)
    let vol1Packet = indexPacket + makeRecoverySlicePacket(setID: setID, exponent: 0, sliceBytes: Data(repeating: 0xAA, count: 16))
    let vol2Packet = indexPacket + makeRecoverySlicePacket(setID: setID, exponent: 2, sliceBytes: Data(repeating: 0xBB, count: 16))
        + makeRecoverySlicePacket(setID: setID, exponent: 3, sliceBytes: Data(repeating: 0xCC, count: 16))

    try indexPacket.write(to: dir.appendingPathComponent("aaaa1111"))
    try vol1Packet.write(to: dir.appendingPathComponent("bbbb2222"))
    try vol2Packet.write(to: dir.appendingPathComponent("cccc3333"))
    try payload.write(to: dir.appendingPathComponent("dddd4444"))

    try DirectDeobfuscation.deobfuscateWithPAR2(in: dir)

    let names = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        .map(\.lastPathComponent).sorted()
    let par2Names = names.filter { $0.hasSuffix(".par2") }
    #expect(par2Names.count == 3)
    #expect(Set(par2Names.map(DirectPAR2.setName)).count == 1)
    #expect(names.contains("movie.mkv"))
}

@Test func deobfuscatesPayloadFilesSharing16KPrefixUsingFullMD5() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let prefix = Data(repeating: 0x42, count: 20_000)
    var dataA = prefix
    dataA.append(0x01)
    var dataB = prefix
    dataB.append(0x02)

    let setID = Data((0..<16).map { UInt8($0 + 0x20) })
    let par2 = makeFileDescPacket(setID: setID, name: "alpha.mkv", data: dataA)
        + makeFileDescPacket(setID: setID, name: "beta.mkv", data: dataB)

    try par2.write(to: dir.appendingPathComponent("index_obf"))
    try dataA.write(to: dir.appendingPathComponent("file_one"))
    try dataB.write(to: dir.appendingPathComponent("file_two"))

    try DirectDeobfuscation.deobfuscateWithPAR2(in: dir)

    let names = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        .map(\.lastPathComponent)
    #expect(names.contains("alpha.mkv"))
    #expect(names.contains("beta.mkv"))
    #expect(try Data(contentsOf: dir.appendingPathComponent("alpha.mkv")) == dataA)
    #expect(try Data(contentsOf: dir.appendingPathComponent("beta.mkv")) == dataB)
}

@Test func rejectsUnsafeFileDescNames() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let setID = Data((0..<16).map { UInt8($0 + 0x30) })
    let payload = Data("safe".utf8)
    let par2 = makeFileDescPacket(setID: setID, name: "../evil.mkv", data: payload)
        + makeFileDescPacket(setID: setID, name: "sub/evil.mkv", data: payload)
        + makeFileDescPacket(setID: setID, name: ".hidden.mkv", data: payload)

    try par2.write(to: dir.appendingPathComponent("par_obf"))
    try payload.write(to: dir.appendingPathComponent("data_obf"))

    try DirectDeobfuscation.deobfuscateWithPAR2(in: dir)

    let names = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        .map(\.lastPathComponent)
    #expect(names.contains("data_obf"))
    #expect(!names.contains(".hidden.mkv"))
    #expect(DirectDeobfuscation.par2DeclaredFilenames(in: dir).isEmpty)
}

@Test func deobfuscateByContentHandlesVideoSingleRARAndPreservesKnownFiles() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let mkvData = Data([0x1A, 0x45, 0xDF, 0xA3, 0x01, 0x00, 0x00, 0x00] + Array(repeating: 0x00, count: 64))
    let mp4Data = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D] + Array(repeating: 0x00, count: 32))
    let rar5Data = Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00] + Array(repeating: 0x00, count: 32))

    // Single MKV should use release title.
    try mkvData.write(to: dir.appendingPathComponent("9f8e7d6c"))
    try rar5Data.write(to: dir.appendingPathComponent("1a2b3c4d"))
    try Data("info".utf8).write(to: dir.appendingPathComponent("release.nfo"))
    try Data("subs".utf8).write(to: dir.appendingPathComponent("release.srt"))

    try DirectDeobfuscation.deobfuscateByContent(in: dir, title: "Example.Movie.2026")

    var names = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        .map(\.lastPathComponent)
    #expect(names.contains("Example.Movie.2026.mkv"))
    #expect(names.contains("1a2b3c4d.rar"))
    #expect(names.contains("release.nfo"))
    #expect(names.contains("release.srt"))

    // Multiple obfuscated RAR volumes must NOT be renamed.
    let multiDir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: multiDir) }
    try rar5Data.write(to: multiDir.appendingPathComponent("part_a"))
    try rar5Data.write(to: multiDir.appendingPathComponent("part_b"))
    try mp4Data.write(to: multiDir.appendingPathComponent("clip_x"))

    try DirectDeobfuscation.deobfuscateByContent(in: multiDir, title: "Clip.2026")

    names = try FileManager.default.contentsOfDirectory(at: multiDir, includingPropertiesForKeys: nil)
        .map(\.lastPathComponent)
    #expect(names.contains("part_a"))
    #expect(names.contains("part_b"))
    #expect(names.contains("Clip.2026.mp4"))
}

@Test func engineFinishDeobfuscatesStandardAndSkipsDownloadOnly() async throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }

    let nzb = Data("<nzb><file subject='obf'><segments><segment number='1'>a@example</segment></segments></file></nzb>".utf8)
    let file = try NZBFile(data: nzb, filename: "Obfuscated.Film.2026.nzb")
    let store = DirectDownloadStore(root: root.appendingPathComponent("store"))
    let engine = DirectDownloadEngine(store: store)
    let destination = root.appendingPathComponent("Finished", isDirectory: true)
    let workspace = root.appendingPathComponent("Work", isDirectory: true)
    var job = DirectDownloadJob(title: file.title, destination: destination)
    job.downloadDestination = workspace
    job.usesDownloadWorkspace = true
    try store.saveManifest(nzb, for: job)

    let fm = FileManager.default
    try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)

    let mkvData = Data([0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x86, 0x81, 0x01] + Array(repeating: 0x05, count: 128))
    let setID = Data((0..<16).map { UInt8($0 + 0x50) })
    let par2 = makeFileDescPacket(setID: setID, name: "cryptic_inner_name", data: mkvData)
    try par2.write(to: job.downloadOutput.appendingPathComponent("f00112233"))
    try mkvData.write(to: job.downloadOutput.appendingPathComponent("deadbeef"))

    let fakeTool = root.appendingPathComponent("unused-tool")
    let completion = try await engine.finish(job, using: fakeTool)
    guard case .files(let folder) = completion else {
        Issue.record("Expected .files completion")
        return
    }
    let outputNames = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .map(\.lastPathComponent)
    #expect(outputNames == ["Obfuscated.Film.2026.mkv"])

    // Verify downloadOnly leaves obfuscated names untouched.
    var downloadOnlyJob = DirectDownloadJob(
        title: file.title,
        destination: root.appendingPathComponent("DownloadOnly", isDirectory: true)
    )
    downloadOnlyJob.downloadDestination = root.appendingPathComponent("WorkOnly", isDirectory: true)
    downloadOnlyJob.usesDownloadWorkspace = true
    downloadOnlyJob.processingMode = .downloadOnly
    try store.saveManifest(nzb, for: downloadOnlyJob)
    try fm.createDirectory(at: downloadOnlyJob.downloadOutput, withIntermediateDirectories: true)
    try par2.write(to: downloadOnlyJob.downloadOutput.appendingPathComponent("f00112233"))
    try mkvData.write(to: downloadOnlyJob.downloadOutput.appendingPathComponent("deadbeef"))

    let onlyCompletion = try await engine.finish(downloadOnlyJob, using: fakeTool)
    guard case .files(let onlyFolder) = onlyCompletion else {
        Issue.record("Expected .files completion for downloadOnly")
        return
    }
    let onlyNames = try fm.contentsOfDirectory(at: onlyFolder, includingPropertiesForKeys: nil)
        .map(\.lastPathComponent).sorted()
    #expect(onlyNames == ["deadbeef", "f00112233"])
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"] != nil))
func deobfuscatedRealPAR2SetVerifiesWithPAR2Helper() async throws {
    let helpers = try #require(ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"])
    let par2Tool = URL(fileURLWithPath: helpers).appendingPathComponent("par2")
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let mkvData = Data([0x1A, 0x45, 0xDF, 0xA3] + (0..<2048).map { UInt8($0 % 251) })
    let originalMKV = dir.appendingPathComponent("real_movie.mkv")
    try mkvData.write(to: originalMKV)

    let process = Process()
    process.executableURL = par2Tool
    process.currentDirectoryURL = dir
    process.arguments = ["c", "-q", "-s256", "-c4", "real_movie.par2", "real_movie.mkv"]
    process.standardOutput = FileHandle.nullDevice
    try await DirectArchiveExtraction.runProcess(process)
    try #require(process.terminationStatus == 0)

    let fm = FileManager.default
    let created = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
    for (index, file) in created.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).enumerated() {
        try fm.moveItem(at: file, to: dir.appendingPathComponent("obf_\(index)"))
    }

    try DirectDeobfuscation.deobfuscateWithPAR2(in: dir)
    let names = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).map(\.lastPathComponent)
    #expect(names.contains("real_movie.mkv"))
    #expect(names.contains(where: { $0.hasSuffix(".par2") }))

    try await DirectPAR2.repair(in: dir, tool: par2Tool, verifyOnly: true)
}
