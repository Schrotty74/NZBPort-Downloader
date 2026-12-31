import Foundation

/// The archive is encrypted and none of the known passwords opened it.
public struct ArchivePasswordRequired: LocalizedError {
    public var errorDescription: String? {
        Localization.string("The archive is password protected and no known password fits. Enter the password to unpack it. The downloaded files were kept.",
                            table: "Errors")
    }
}

enum ArchivePasswords {
    /// Tries one password after another and returns the one that worked.
    static func unpack(to target: URL, passwords: [String?],
                       attempt: (String?) async throws -> Void) async throws -> String? {
        for password in passwords {
            do {
                try await attempt(password)
                return password
            } catch is ArchivePasswordRequired {
                let fm = FileManager.default
                for item in try fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil) {
                    try fm.removeItem(at: item)
                }
            }
        }
        throw ArchivePasswordRequired()
    }
}

/// Collects the messages of an extraction helper. They tell a wrong password from a damaged archive.
final class ExtractionLog {
    private let file: URL
    private let handle: FileHandle

    init(for process: Process) throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("nzbport-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: file)
        process.standardOutput = handle
        process.standardError = handle
    }

    func contains(anyOf phrases: [String]) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        return phrases.contains { data.range(of: Data($0.utf8)) != nil }
    }

    deinit {
        try? handle.close()
        try? FileManager.default.removeItem(at: file)
    }
}
