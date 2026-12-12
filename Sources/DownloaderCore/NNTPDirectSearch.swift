import Darwin
import Foundation

struct NZBUploadDate: Equatable, Sendable {
    let date: Date
    let hasTime: Bool

    init?(_ raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.utf8.count == 10, value.utf8.allSatisfy({ (48...57).contains($0) }),
           let timestamp = TimeInterval(value) {
            date = Date(timeIntervalSince1970: timestamp)
            hasTime = true
            return
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "dd.MM.yyyy"
        guard let day = formatter.date(from: value), formatter.string(from: day) == value else { return nil }
        date = day
        hasTime = false
    }

    var searchWindow: ClosedRange<Date> {
        date.addingTimeInterval(-12 * 3_600)...date.addingTimeInterval((hasTime ? 12 : 36) * 3_600)
    }
}

public enum NNTPDirectSearch {
    private static let groupCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.+_-")
    private static let maximumResponseBytes = 24 * 1024 * 1024

    public static func validateInput(_ link: NZBLink) throws {
        guard !groups(for: link).isEmpty else {
            throw RelayError.message("Direct search requires a valid newsgroup.")
        }
        if link.hasUploadDateParameter, link.uploadDate == nil {
            throw RelayError.message("The upload date is invalid. Use DD.MM.YYYY or a 10-digit Unix timestamp.")
        }
    }

    public static func find(_ link: NZBLink, servers: [DirectDownloadEngine.ServerPool],
                            budget: DownloadConnectionBudget, helper: URL) async throws -> NZBFile {
        try validateInput(link)
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { throw SearchError.missingHelper }

        var failure: SearchError = .noCompleteMatch
        for (index, pool) in servers.enumerated() {
            guard let server = pool.configuredServer else { continue }
            let result: Result<NZBFile, any Error>
            do {
                let data = try await withThrowingTaskGroup(of: Data.self) { tasks in
                    tasks.addTask {
                        try await search(link, server: server, index: index, connections: pool.connections,
                                         budget: budget, helper: helper)
                    }
                    tasks.addTask {
                        try await Task.sleep(for: .seconds(90))
                        throw SearchError.timedOut
                    }
                    defer { tasks.cancelAll() }
                    guard let reply = try await tasks.next() else { throw SearchError.serverError }
                    return reply
                }
                let response = try JSONDecoder().decode(Response.self, from: data)
                if let error = SearchError(rawValue: response.status) { throw error }
                guard response.status == "found", let nzb = response.nzb else { throw SearchError.serverError }
                let file = try NZBExport.file(data: nzb, title: link.title, password: link.password)
                _ = try DirectNZB(data: file.data)
                result = .success(file)
            } catch {
                result = .failure(error)
            }
            try Task.checkCancellation()
            switch result {
            case .success(let file): return file
            case .failure(let error as SearchError) where error == .ambiguous: throw error
            case .failure(let error):
                let next = error as? SearchError ?? .serverError
                if next != .noCompleteMatch { failure = next }
            }
        }
        throw failure
    }

    private static func search(_ link: NZBLink, server: NNTPServer, index: Int, connections: Int,
                               budget: DownloadConnectionBudget, helper: URL) async throws -> Data {
        var leases = [try await budget.acquire(serverIndex: index, isLookahead: false, generation: 0)]
        let result: Result<Data, any Error>
        do {
            leases += try await budget.acquireAvailable(serverIndex: index, upTo: connections - 1)
            result = .success(try await run(helper: helper,
                request: Request(server: server, link: link, connections: leases.count)))
        } catch {
            result = .failure(error)
        }
        // The subprocess must exit before these connection slots can be reused.
        for lease in leases { await lease.release() }
        return try result.get()
    }

    private static func run(helper: URL, request: Request) async throws -> Data {
        let requestData = try JSONEncoder().encode(request)
        let input = Pipe()
        let output = Pipe()
        let process = Process()
        process.executableURL = helper
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        defer {
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
        }
        try Task.checkCancellation()
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw SearchError.serverError
        }
        try process.run()
        let read = Task.detached(priority: .utility) {
            let handle = output.fileHandleForReading
            var data = Data()
            while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
                guard chunk.count <= maximumResponseBytes - data.count else {
                    try? handle.close()
                    throw SearchError.serverError
                }
                data.append(chunk)
            }
            return data
        }
        do {
            try input.fileHandleForWriting.write(contentsOf: requestData)
            try input.fileHandleForWriting.close()
            while process.isRunning { try await Task.sleep(for: .milliseconds(100)) }
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else { throw SearchError.serverError }
            return try await read.value
        } catch {
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
            _ = await read.result
            throw error
        }
    }

    static func groups(for link: NZBLink) -> [String] {
        var seen = Set<String>()
        return link.groups.prefix(32).compactMap { name in
            let lower = name.lowercased()
            let group = lower.hasPrefix("a.b.") ? "alt.binaries." + lower.dropFirst(4) : lower
            guard (1...255).contains(group.utf8.count),
                  group.unicodeScalars.allSatisfy(groupCharacters.contains),
                  seen.insert(group).inserted else { return nil }
            return group
        }
    }

    private struct Request: Encodable, Sendable {
        let host: String
        let port: UInt16
        let tls = true
        let username: String
        let password: String
        let groups: [String]
        let header: String
        let start: Int64?
        let end: Int64?
        let focus: Int64?
        let connections: Int

        init(server: NNTPServer, link: NZBLink, connections: Int) {
            host = server.host
            port = server.port
            username = server.username
            password = server.password
            groups = NNTPDirectSearch.groups(for: link)
            header = link.header
            start = link.uploadDate.map { Int64($0.searchWindow.lowerBound.timeIntervalSince1970) }
            end = link.uploadDate.map { Int64($0.searchWindow.upperBound.timeIntervalSince1970) }
            focus = link.uploadDate.flatMap { $0.hasTime ? Int64($0.date.timeIntervalSince1970) : nil }
            self.connections = connections
        }
    }

    private struct Response: Decodable {
        let status: String
        let nzb: Data?
    }

    enum SearchError: String, Error, LocalizedError {
        case noCompleteMatch, ambiguous, timedOut, limitReached, recentRangeExhausted, serverError, missingHelper

        var errorDescription: String? {
            let message: String.LocalizationValue = switch self {
            case .noCompleteMatch: "Direct search found no complete upload."
            case .ambiguous: "Direct search found more than one matching upload."
            case .timedOut: "The direct search did not finish within 90 seconds for a Usenet server."
            case .limitReached: "The direct search reached the limit of article numbers it can check."
            case .recentRangeExhausted: "Direct search found no complete upload among the newest articles. An upload date can help find older uploads."
            case .serverError: "Direct search could not read article overviews from the Usenet server."
            case .missingHelper: "The direct search helper is missing from this build of NZBPort Downloader."
            }
            return Localization.string(message, table: "Errors")
        }
    }
}
