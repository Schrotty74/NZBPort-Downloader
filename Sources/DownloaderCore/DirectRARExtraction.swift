import Darwin
import Foundation

/// A provisional extraction kept private until the download and publication checks finish.
public struct PreparedRARExtraction: Sendable {
    let firstVolume: String
    let output: URL

    public func discard() {
        try? FileManager.default.removeItem(at: output.deletingLastPathComponent())
    }
}

enum DirectRARExtraction {
    struct Volume: Sendable {
        let fileIndex: Int
        let filename: String
        let number: Int
        let archiveName: String
        let isNumberedRAR: Bool
    }

    /// Only start early when the NZB identifies one complete, unambiguous numbered set.
    static func plan(for manifest: DirectNZB) -> [Volume] {
        var volumes: [Volume] = []
        for (index, file) in manifest.files.enumerated() {
            guard let name = file.suggestedFilename, let dot = name.lastIndex(of: ".") else { continue }
            let stem = name[..<dot]
            let suffix = name[name.index(after: dot)...].lowercased()
            if suffix == "rar" {
                if let marker = stem.range(of: ".part", options: [.caseInsensitive, .backwards]),
                   let number = Int(stem[marker.upperBound...]), number > 0 {
                    volumes.append(Volume(fileIndex: index, filename: name, number: number,
                                          archiveName: stem[..<marker.lowerBound].lowercased(), isNumberedRAR: true))
                } else {
                    volumes.append(Volume(fileIndex: index, filename: name, number: 1,
                                          archiveName: stem.lowercased(), isNumberedRAR: false))
                }
            } else if suffix.range(of: #"^r[0-9]{2,3}$"#, options: .regularExpression) != nil,
                      let number = Int(suffix.dropFirst()) {
                volumes.append(Volume(fileIndex: index, filename: name, number: number + 2,
                                      archiveName: stem.lowercased(), isNumberedRAR: false))
            }
        }
        guard volumes.count > 1, let first = volumes.first, !first.archiveName.isEmpty,
              volumes.allSatisfy({ $0.archiveName == first.archiveName && $0.isNumberedRAR == first.isNumberedRAR }) else { return [] }
        volumes.sort { $0.number < $1.number }
        return volumes.enumerated().allSatisfy { $0.element.number == $0.offset + 1 } ? volumes : []
    }

    static func prepare(volumes: [Volume], manifest: DirectNZB, writer: DirectWriteStorage, workspace: URL, tool: URL,
                        password: String?, mayStart: @Sendable () async -> Bool,
                        authorizeVolume: @Sendable (Int) async -> Bool? = { _ in true },
                        onStart: (@Sendable () async -> Void)?) async -> PreparedRARExtraction? {
        guard let first = volumes.first, FileManager.default.isExecutableFile(atPath: tool.path) else { return nil }
        let scratchPrefix = ".direct-unpack-"
        let scratch = workspace.appendingPathComponent(scratchPrefix + UUID().uuidString, isDirectory: true)
        let inputs = scratch.appendingPathComponent("inputs", isDirectory: true)
        let output = scratch.appendingPathComponent("output", isDirectory: true)
        let prepared = PreparedRARExtraction(firstVolume: first.filename, output: output)
        var succeeded = false
        defer { if !succeeded { prepared.discard() } }

        do {
            let fm = FileManager.default
            while true {
                if await writer.downloadFailed { return nil }
                let authorized = await authorizeVolume(first.fileIndex)
                if authorized == false { return nil }
                if await writer.isComplete(file: first.fileIndex, manifest: manifest.files[first.fileIndex]),
                   authorized == true, await mayStart() { break }
                if await writer.downloadFinished { return nil }
                try await Task.sleep(for: .milliseconds(150))
            }
            try Task.checkCancellation()
            for name in try fm.contentsOfDirectory(atPath: workspace.path) where name.hasPrefix(scratchPrefix) {
                try? fm.removeItem(at: workspace.appendingPathComponent(name))
            }
            try fm.createDirectory(at: scratch, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
            try fm.createDirectory(at: inputs, withIntermediateDirectories: false)
            try fm.createDirectory(at: output, withIntermediateDirectories: false)

            let firstURL = try await stage(first, manifest: manifest, writer: writer, in: inputs)
            let process = try UnRARProcess(tool: tool, archive: firstURL, target: output,
                                           password: password, pausesForVolumes: true)
            defer { process.stop() }
            await onStart?()
            var next = 1
            var stagedNext = false
            while process.isRunning {
                try Task.checkCancellation()
                if await writer.downloadFailed { return nil }
                while next < volumes.count, process.isRunning {
                    let volume = volumes[next]
                    if !stagedNext {
                        let authorized = await authorizeVolume(volume.fileIndex)
                        if authorized == false { return nil }
                        let file = manifest.files[volume.fileIndex]
                        guard authorized == true, await writer.isComplete(file: volume.fileIndex, manifest: file) else {
                            if await writer.downloadFinished { return nil }
                            break
                        }
                        _ = try await stage(volume, manifest: manifest, writer: writer, in: inputs)
                        stagedNext = true
                    }
                    // UnRAR consumes one reply before opening each subsequent volume in -vp mode.
                    guard try process.continueToNextVolume() else { break }
                    stagedNext = false
                    next += 1
                }
                if next == volumes.count { process.closeInput() }
                try await Task.sleep(for: .milliseconds(150))
            }
            guard next == volumes.count, process.didSucceed else { return nil }
            succeeded = true
            return prepared
        } catch { return nil }
    }

    private static func stage(_ volume: Volume, manifest: DirectNZB, writer: DirectWriteStorage, in inputs: URL) async throws -> URL {
        let archive = try await writer.complete(file: volume.fileIndex, manifest: manifest.files[volume.fileIndex], in: inputs)
        guard archive.lastPathComponent == volume.filename else {
            throw RelayError.message("The RAR volume name differs from the name in the NZB.")
        }
        return archive
    }

    static func extract(_ archive: URL, to target: URL, tool: URL, password: String?) async throws {
        let process = try UnRARProcess(tool: tool, archive: archive, target: target, password: password)
        defer { process.stop() }
        process.closeInput()
        while process.isRunning { try await Task.sleep(for: .milliseconds(150)) }
        try Task.checkCancellation()
        guard process.didSucceed else {
            if process.needsPassword { throw ArchivePasswordRequired() }
            throw RelayError.message("The RAR archive could not be extracted with UnRAR. The downloaded files were kept.")
        }
    }
}

private final class UnRARProcess {
    private let process: Process
    private let input = Pipe()
    private var inputClosed = false
    private let log: ExtractionLog?

    var isRunning: Bool { process.isRunning }
    var didSucceed: Bool { process.terminationStatus == 0 }
    /// Exit code 11 means a wrong password. Old RAR formats only report a checksum error in an encrypted file.
    var needsPassword: Bool {
        process.terminationStatus == 11 || log?.contains(anyOf: ["in the encrypted file", "wrong password"]) == true
    }

    init(tool: URL, archive: URL, target: URL, password: String?, pausesForVolumes: Bool = false) throws {
        guard FileManager.default.isExecutableFile(atPath: tool.path) else {
            throw RelayError.message("UnRAR is missing from this build of NZBPort Downloader.")
        }
        guard password?.utf8.contains(where: { $0 == 0 || $0 == 10 || $0 == 13 }) != true else {
            throw RelayError.message("The archive password contains an unsupported line break or control character.")
        }
        process = try DirectArchiveExtraction.sandboxedProcess(tool: tool, target: target) { output in
            ["x", "-cfg-", "-idp", "-c-", "-ai", "-ol-", "-or", password == nil ? "-p-" : "-p"]
                + (pausesForVolumes ? ["-vp"] : []) + [archive.path, output + "/"]
        }
        log = pausesForVolumes ? nil : try ExtractionLog(for: process)
        process.standardInput = input
        let fd = input.fileHandleForWriting.fileDescriptor
        guard fcntl(fd, F_SETNOSIGPIPE, 1) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            throw RelayError.message("Could not prepare UnRAR input.")
        }
        do {
            try process.run()
            if let password { try input.fileHandleForWriting.write(contentsOf: Data((password + "\n").utf8)) }
        } catch {
            stop()
            throw error
        }
    }

    func continueToNextVolume() throws -> Bool {
        let written = Data("C\n".utf8).withUnsafeBytes {
            Darwin.write(input.fileHandleForWriting.fileDescriptor, $0.baseAddress, $0.count)
        }
        if written == 2 { return true }
        if written == -1, errno == EAGAIN || errno == EINTR { return false }
        throw RelayError.message("Could not continue to the next RAR volume.")
    }

    func closeInput() {
        guard !inputClosed else { return }
        inputClosed = true
        try? input.fileHandleForWriting.close()
    }

    func stop() {
        closeInput()
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
    }
}
