import Foundation
import Network

struct LocalHTTPRequest: Sendable {
    let method: String
    let target: String
    let headers: [String: String]
    let body: Data
}

struct LocalHTTPResponse: Sendable {
    enum Status: String, Sendable {
        case ok = "200 OK"
        case created = "201 Created"
        case badRequest = "400 Bad Request"
        case unauthorized = "401 Unauthorized"
        case notFound = "404 Not Found"
        case conflict = "409 Conflict"
        case tooLarge = "413 Content Too Large"
        case unsupported = "415 Unsupported Media Type"
        case unprocessable = "422 Unprocessable Content"
        case unavailable = "503 Service Unavailable"
        case internalError = "500 Internal Server Error"
    }

    let status: Status
    let contentType: String
    let body: Data
    var attachmentName: String? = nil
    var cacheControl = "no-store"

    static func json(_ status: Status = .ok, _ value: some Encodable) -> Self {
        guard let body = try? JSONEncoder().encode(value) else {
            return Self(status: .internalError, contentType: "application/json",
                        body: Data(#"{"message":"Unable to encode response."}"#.utf8))
        }
        return Self(status: status, contentType: "application/json", body: body)
    }

    static func message(_ status: Status, _ text: String) -> Self {
        .json(status, ["message": text])
    }

    var header: Data {
        // Every connection carries one request. The page uses no external scripts or styles.
        var lines = [
            "HTTP/1.1 \(status.rawValue)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Connection: close",
            "Cache-Control: \(cacheControl)",
            "Referrer-Policy: no-referrer",
            "X-Content-Type-Options: nosniff",
            "Content-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'"
        ]
        if let attachmentName { lines.append("Content-Disposition: attachment; filename=\"\(attachmentName)\"") }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }
}

actor LocalHTTPServer {
    static let websiteIconPath = "/nzbport-downloader-icon.png"
    static let appleTouchIconPath = "/apple-touch-icon.png"
    static let faviconPath = "/favicon.ico"
    private static let publicAssetPaths: Set<Substring> = [
        "/", "/shortcut", Substring(websiteIconPath), Substring(appleTouchIconPath), Substring(faviconPath)
    ]
    private static let maximumHeaderBytes = 16 * 1024
    private static let maximumBodyBytes = 16 * 1024 * 1024
    private static let separator = Data("\r\n\r\n".utf8)

    private let listener: NWListener
    private let queue = DispatchQueue(label: "NZBPortDownloader.localHTTP")
    private let code: String
    private let onState: @Sendable (NWListener.State, UInt16?) -> Void
    private let onRequest: @Sendable (LocalHTTPRequest) async -> LocalHTTPResponse
    private var connections: [UUID: (NWConnection, Task<Void, Never>)] = [:]
    private var stopped = false

    init(port: UInt16, code: String, loopbackOnly: Bool = false,
         onState: @escaping @Sendable (NWListener.State, UInt16?) -> Void,
         onRequest: @escaping @Sendable (LocalHTTPRequest) async -> LocalHTTPResponse) throws {
        let parameters = NWParameters.tcp
        parameters.acceptLocalOnly = true
        if loopbackOnly {
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        }
        guard let port = NWEndpoint.Port(rawValue: port) else { throw Failure.malformed }
        listener = try NWListener(using: parameters, on: port)
        self.code = code
        self.onState = onState
        self.onRequest = onRequest
    }

    func start() {
        guard !stopped else { return }
        listener.stateUpdateHandler = { [weak listener, onState] state in
            onState(state, listener?.port?.rawValue)
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            Task { await self.accept(connection) }
        }
        listener.start(queue: queue)
    }

    func stop() {
        stopped = true
        listener.cancel()
        for (connection, task) in connections.values {
            task.cancel()
            connection.cancel()
        }
        connections.removeAll()
    }

    private func accept(_ connection: NWConnection) {
        guard !stopped, connections.count < 6 else { connection.cancel(); return }
        let id = UUID()
        connection.start(queue: queue)
        let task = Task { await serve(connection, id: id) }
        connections[id] = (connection, task)
    }

    private func serve(_ connection: NWConnection, id: UUID) async {
        defer {
            connection.cancel()
            connections[id] = nil
        }
        let timeout = Task {
            try? await Task.sleep(for: .seconds(25))
            if !Task.isCancelled { connection.cancel() }
        }
        defer { timeout.cancel() }

        let response: LocalHTTPResponse
        do {
            let request = try await request(from: connection)
            timeout.cancel()
            try Task.checkCancellation()
            response = await onRequest(request)
        } catch let error as Failure {
            response = error.response
        } catch {
            return
        }
        guard !Task.isCancelled else { return }
        let sendTimeout = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { connection.cancel() }
        }
        defer { sendTimeout.cancel() }
        try? await send(response.header + response.body, through: connection)
    }

    private func request(from connection: NWConnection) async throws -> LocalHTTPRequest {
        var buffer = Data()
        var boundary: Range<Data.Index>?
        repeat {
            buffer.append(try await receive(connection))
            // The token may cross the boundary between two receives.
            let searchStart = max(buffer.startIndex, buffer.endIndex - 65_536 - Self.separator.count + 1)
            boundary = buffer.range(of: Self.separator, in: searchStart..<buffer.endIndex)
            guard (boundary?.lowerBound ?? buffer.count) <= Self.maximumHeaderBytes else { throw Failure.tooLarge }
        } while boundary == nil

        guard let boundary, let headerText = String(data: buffer[..<boundary.lowerBound], encoding: .ascii) else {
            throw Failure.malformed
        }
        let lines = headerText.components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard start.count == 3, start[2] == "HTTP/1.1",
              start[0] == "GET" || start[0] == "POST", start[1].first == "/",
              !start[1].hasPrefix("//"), !start[1].contains("#"),
              start[1].utf8.allSatisfy({ (33...126).contains($0) }) else { throw Failure.malformed }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw Failure.malformed }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.utf8.allSatisfy({ byte in
                (97...122).contains(byte) || (48...57).contains(byte) || byte == 45
            }), value.utf8.allSatisfy({ (32...126).contains($0) || $0 == 9 }),
            headers.updateValue(value, forKey: name) == nil else { throw Failure.malformed }
        }
        guard let host = headers["host"], !host.isEmpty, headers["transfer-encoding"] == nil else {
            throw Failure.malformed
        }
        let lengthText = headers["content-length"] ?? "0"
        guard !lengthText.isEmpty, lengthText.utf8.allSatisfy({ (48...57).contains($0) }),
              let length = Int(lengthText), start[0] != "GET" || length == 0 else { throw Failure.malformed }
        guard length <= Self.maximumBodyBytes else { throw Failure.tooLarge }
        let isPublicAsset = start[0] == "GET" && Self.publicAssetPaths.contains(start[1])
        guard isPublicAsset || authenticated(headers["authorization"]) else { throw Failure.unauthorized }
        if let expectation = headers["expect"] {
            guard expectation.lowercased() == "100-continue", length > 0 else { throw Failure.malformed }
            try await send(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), through: connection)
        }

        var body = Data(buffer[boundary.upperBound...])
        while body.count < length {
            body.append(try await receive(connection))
        }
        guard body.count == length else { throw Failure.malformed }
        return LocalHTTPRequest(method: String(start[0]), target: String(start[1]), headers: headers, body: body)
    }

    private func authenticated(_ header: String?) -> Bool {
        guard let header, header.hasPrefix("Bearer ") else { return false }
        let supplied = header.dropFirst(7).utf8
        let expected = code.utf8
        guard supplied.count == expected.count else { return false }
        return zip(supplied, expected).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private func receive(_ connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, error in
                if let error { continuation.resume(throwing: error) }
                else if let data, !data.isEmpty { continuation.resume(returning: data) }
                else { continuation.resume(throwing: CancellationError()) }
            }
        }
    }

    private func send(_ data: Data, through connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }

    private enum Failure: Error {
        case malformed, tooLarge, unauthorized

        var response: LocalHTTPResponse {
            switch self {
            case .malformed: .message(.badRequest, "Invalid HTTP request.")
            case .tooLarge: .message(.tooLarge, "The request exceeds 16 MiB.")
            case .unauthorized: .message(.unauthorized, "The access code is missing or incorrect.")
            }
        }
    }
}
