import Foundation
import Testing
@testable import DownloaderCore

/// RAR 5 archive with film.txt; the password is "geheim".
private let encryptedRAR = "UmFyIRoHAQDFGjMyAwEAAK0ZeFhJAgMxMAQnpIMCopjapQABCGZpbG0udHh0MAEAAQUwMTIzNDU2Nzg5YWJjZGVmZmVkY2JhOTg3NjU0MzIxMFtP260G5yq/q1EAb/jBF7fp8ku+w/UKJSlr92pHQY6ucCy5vYCtIlRn/7YIxxGz+pjUvBdIiA/4c6VZJBmyOjUDBQAA"

@Test func passwordsAreTriedInOrderAndLeaveNoPartialFiles() async throws {
    let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: target) }
    var tried: [String?] = []
    let used = try await ArchivePasswords.unpack(to: target, passwords: [nil, "a", "b", "c"]) { password in
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
        tried.append(password)
        try Data().write(to: target.appendingPathComponent("partial"))
        if password != "b" { throw ArchivePasswordRequired() }
    }
    #expect(used == "b")
    #expect(tried == [nil, "a", "b"])
    // A damaged archive is reported at once instead of trying the whole list.
    var attempts = 0
    await #expect(throws: RelayError.self) {
        _ = try await ArchivePasswords.unpack(to: target, passwords: [nil, "a"]) { _ in
            attempts += 1
            throw RelayError.message("The archive could not be extracted. The downloaded files were kept.")
        }
    }
    #expect(attempts == 1)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"] != nil),
      arguments: ["7zz", "unrar", "zip"])
func encryptedArchivesUnpackWithTheJobOrListedPassword(_ kind: String) async throws {
    let helpers = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["NZBPORT_TEST_HELPERS"]))
    let tool = helpers.appendingPathComponent("7zz")
    let unrar = kind == "unrar" ? helpers.appendingPathComponent("unrar") : nil
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let store = DirectDownloadStore(root: root.appendingPathComponent("Queue"))
    let engine = DirectDownloadEngine(store: store)
    for (jobPassword, nzbPassword, list, works) in [
        (nil, nil, [], false), (nil, nil, ["falsch"], false), (nil, nil, ["falsch", "geheim"], true),
        ("geheim", "falsch", [], true), ("falsch", "geheim", [], true)
    ] as [(String?, String?, [String], Bool)] {
        let destination = root.appendingPathComponent(UUID().uuidString)
        var job = DirectDownloadJob(title: "Fixture", destination: destination)
        job.downloadDestination = root.appendingPathComponent("raw")
        job.archivePassword = jobPassword
        try fm.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
        if kind == "zip" {
            let input = root.appendingPathComponent("film.txt")
            try Data("Inhalt".utf8).write(to: input)
            let create = Process()
            create.executableURL = tool
            create.arguments = ["a", "-pgeheim", job.downloadOutput.appendingPathComponent("film.zip").path, input.path]
            create.standardOutput = FileHandle.nullDevice
            try await DirectArchiveExtraction.runProcess(create)
        } else {
            try #require(Data(base64Encoded: encryptedRAR)).write(to: job.downloadOutput.appendingPathComponent("film.rar"))
        }
        let head = nzbPassword.map { "<head><meta type='password'>\($0)</meta></head>" } ?? ""
        try store.saveManifest(Data("<nzb>\(head)<file><segments><segment number='1'>a@invalid</segment></segments></file></nzb>".utf8), for: job)
        if works {
            guard case .files(let folder) = try await engine.finish(job, using: tool, unrar: unrar, otherPasswords: list) else {
                Issue.record("Expected unpacked files"); return
            }
            #expect(try fm.subpathsOfDirectory(atPath: folder.path).contains { $0.hasSuffix(".txt") })
        } else {
            await #expect(throws: ArchivePasswordRequired.self) {
                _ = try await engine.finish(job, using: tool, unrar: unrar, otherPasswords: list)
            }
            #expect(fm.fileExists(atPath: job.downloadOutput.path))
        }
    }
}
