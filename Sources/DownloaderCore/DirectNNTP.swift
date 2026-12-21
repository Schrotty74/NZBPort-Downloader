import Foundation
import Network
import Security

public struct NNTPServer: Sendable {
    public let host: String
    public let port: UInt16
    public let username: String
    public let password: String

    public init(host: String, port: UInt16 = 563, username: String = "", password: String = "") throws {
        let normalizedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...253).contains(normalizedHost.utf8.count), port > 0,
              normalizedHost.utf8.allSatisfy({ byte in
                  (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                      || [45, 46, 58].contains(byte)
              }) else {
            throw DirectNNTPError.invalidServer
        }
        guard (username.isEmpty && password.isEmpty) || (!username.isEmpty && !password.isEmpty),
              username.utf8.count <= 450, password.utf8.count <= 450,
              !username.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !password.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw DirectNNTPError.invalidCredentials
        }
        self.host = normalizedHost
        self.port = port
        self.username = username
        self.password = password
    }
}

public protocol NNTPArticleSource: Sendable {
    func body(messageID: String) async throws -> [Data]
    func checkArticle(messageID: String) async throws
    func close() async
}

extension NNTPArticleSource {
    public func checkArticle(messageID: String) async throws {
        throw DirectNNTPError.serverRejected(500)
    }
}

/// One actor serializes commands over a single implicit-TLS NNTP connection.
/// Each returned article line is bounded to 1 MiB and the complete article to 64 MiB.
public actor DirectNNTP: NNTPArticleSource {
    private let server: NNTPServer
    private var connection: NWConnection?
    private var input = Data()
    private var readOffset = 0
    private var connected = false
    private var requesting = false
    private var usesHeadForAvailability = false
    private var closed = false

    public init(server: NNTPServer) { self.server = server }

    public func body(messageID: String) async throws -> [Data] {
        try Task.checkCancellation()
        guard !requesting else { throw DirectNNTPError.connectionBusy }
        requesting = true
        defer { requesting = false }
        let bareID = try Self.bareMessageID(messageID)
        try await ensureConnected()
        try await writeLine("BODY <\(bareID)>")
        let status = try await readResponse()
        guard status == 222 else { throw DirectNNTPError.serverRejected(status) }

        var lines: [Data] = []
        var total = 0
        while true {
            try Task.checkCancellation()
            var line = try await readLine()
            if line == Data(".".utf8) { break }
            if line.starts(with: Data("..".utf8)) { line.removeFirst() }
            total += line.count + 2
            guard line.count <= Self.maximumLineBytes, total <= Self.maximumArticleBytes,
                  lines.count < 600_000 else {
                await close()
                throw DirectNNTPError.articleTooLarge
            }
            lines.append(line)
        }
        return lines
    }

    public func checkArticle(messageID: String) async throws {
        try Task.checkCancellation()
        guard !requesting else { throw DirectNNTPError.connectionBusy }
        requesting = true
        defer { requesting = false }
        let bareID = try Self.bareMessageID(messageID)
        try await ensureConnected()
        if !usesHeadForAvailability {
            try await writeLine("STAT <\(bareID)>")
            let status = try await readResponse()
            if status == 223 { return }
            guard status == 500 || status == 501 else { throw DirectNNTPError.serverRejected(status) }
            usesHeadForAvailability = true
        }

        try await writeLine("HEAD <\(bareID)>")
        let status = try await readResponse()
        guard status == 221 else { throw DirectNNTPError.serverRejected(status) }
        var bytes = 0
        while true {
            try Task.checkCancellation()
            let line = try await readLine()
            if line == Data(".".utf8) { return }
            bytes += line.count + 2
            guard bytes <= Self.maximumLineBytes else {
                await close()
                throw DirectNNTPError.articleTooLarge
            }
        }
    }

    private static func bareMessageID(_ messageID: String) throws -> String {
        let identifier = messageID.trimmingCharacters(in: .whitespacesAndNewlines)
        let bareID = identifier.hasPrefix("<") && identifier.hasSuffix(">")
            ? String(identifier.dropFirst().dropLast()) : identifier
        guard (1...497).contains(bareID.utf8.count),
              bareID.utf8.allSatisfy({ (33...126).contains($0) && $0 != 60 && $0 != 62 }) else {
            throw DirectNNTPError.invalidMessageID
        }
        return bareID
    }

    public func close() async {
        closed = true
        connected = false
        input.removeAll(keepingCapacity: false)
        readOffset = 0
        connection?.cancel()
        connection = nil
    }

    private static let maximumLineBytes = 1_048_576
    private static let maximumArticleBytes = 64 * 1_048_576
    private static let timeout: TimeInterval = 30

    private func ensureConnected() async throws {
        guard !closed else { throw DirectNNTPError.closed }
        guard !connected else { return }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, server.host)
        let tcp = NWProtocolTCP.Options()
        let parameters = NWParameters(tls: tls, tcp: tcp)
        guard server.port > 0, let port = NWEndpoint.Port(rawValue: server.port) else { throw DirectNNTPError.invalidServer }
        let candidate = NWConnection(host: NWEndpoint.Host(server.host), port: port, using: parameters)
        connection = candidate
        let queue = DispatchQueue(label: "NZBPortDownloader.NNTP", qos: .utility)
        try await withTimeout(onTimeout: { candidate.cancel() }) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                candidate.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        candidate.stateUpdateHandler = nil
                        continuation.resume()
                    case .failed:
                        candidate.stateUpdateHandler = nil
                        continuation.resume(throwing: DirectNNTPError.connectionFailed)
                    case .cancelled:
                        candidate.stateUpdateHandler = nil
                        continuation.resume(throwing: CancellationError())
                    default: break
                    }
                }
                candidate.start(queue: queue)
            }
        }
        let greeting = try await readResponse()
        guard greeting == 200 || greeting == 201 else { throw DirectNNTPError.serverRejected(greeting) }
        if !server.username.isEmpty {
            try await writeLine("AUTHINFO USER \(server.username)")
            let userReply = try await readResponse()
            if userReply == 381 {
                try await writeLine("AUTHINFO PASS \(server.password)")
                let passwordReply = try await readResponse()
                guard passwordReply == 281 else { throw DirectNNTPError.authenticationFailed }
            } else if userReply != 281 {
                throw DirectNNTPError.authenticationFailed
            }
        }
        connected = true
    }

    private func writeLine(_ value: String) async throws {
        guard let connection else { throw DirectNNTPError.connectionFailed }
        let payload = Data((value + "\r\n").utf8)
        try await withTimeout(onTimeout: { connection.cancel() }) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.send(content: payload, completion: .contentProcessed { error in
                    if error == nil { continuation.resume() }
                    else { continuation.resume(throwing: DirectNNTPError.connectionFailed) }
                })
            }
        }
    }

    private func readResponse() async throws -> Int {
        let line = try await readLine()
        guard line.count >= 3, let code = Int(String(decoding: line.prefix(3), as: UTF8.self)) else {
            throw DirectNNTPError.invalidResponse
        }
        return code
    }

    private func readLine() async throws -> Data {
        while true {
            let start = input.startIndex + readOffset
            if let newline = input[start...].firstIndex(of: 10) {
                var end = newline
                if end > start && input[end - 1] == 13 { end -= 1 }
                let line = Data(input[start..<end])
                readOffset = newline - input.startIndex + 1
                if readOffset >= input.count {
                    input.removeAll(keepingCapacity: true)
                    readOffset = 0
                } else if readOffset >= 32_768 {
                    input.removeSubrange(..<(input.startIndex + readOffset))
                    readOffset = 0
                }
                guard line.count <= Self.maximumLineBytes else { throw DirectNNTPError.articleTooLarge }
                return line
            }
            guard input.count - readOffset <= Self.maximumLineBytes else { throw DirectNNTPError.articleTooLarge }
            guard let connection else { throw DirectNNTPError.connectionFailed }
            let chunk: Data = try await withTimeout(onTimeout: { connection.cancel() }) {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, complete, error in
                        if error != nil { continuation.resume(throwing: DirectNNTPError.connectionFailed) }
                        else if let data, !data.isEmpty { continuation.resume(returning: data) }
                        else if complete { continuation.resume(throwing: DirectNNTPError.connectionClosed) }
                        else { continuation.resume(throwing: DirectNNTPError.connectionFailed) }
                    }
                }
            }
            input.append(chunk)
        }
    }

    private func withTimeout<T: Sendable>(onTimeout: @escaping @Sendable () -> Void,
                                          _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: T.self) { group in
                group.addTask { try await operation() }
                group.addTask {
                    try await Task.sleep(for: .seconds(Self.timeout))
                    onTimeout()
                    throw DirectNNTPError.timedOut
                }
                guard let result = try await group.next() else { throw DirectNNTPError.connectionFailed }
                group.cancelAll()
                return result
            }
        } onCancel: {
            onTimeout()
        }
    }
}

enum DirectNNTPError: Error, LocalizedError, Sendable {
    case invalidServer, invalidCredentials, invalidMessageID, closed, connectionBusy, connectionFailed, connectionClosed
    case invalidResponse, authenticationFailed, articleTooLarge, timedOut
    case serverRejected(Int)

    var errorDescription: String? {
        switch self {
        case .invalidServer: "The NNTP server address or port is invalid."
        case .invalidCredentials: "The NNTP credentials are invalid."
        case .invalidMessageID: "The NNTP message ID is invalid."
        case .closed: "The NNTP connection is closed."
        case .connectionBusy: "The NNTP connection is busy."
        case .connectionFailed: "Could not connect to the NNTP server."
        case .connectionClosed: "The NNTP server closed the connection."
        case .invalidResponse: "The NNTP server returned an invalid response."
        case .authenticationFailed: "NNTP authentication failed."
        case .articleTooLarge: "The NNTP article exceeds the supported size limit."
        case .timedOut: "The NNTP operation timed out."
        case .serverRejected(let code): "The NNTP server rejected the request (\(code))."
        }
    }
}
