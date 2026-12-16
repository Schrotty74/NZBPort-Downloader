import Foundation

public struct NZBFile: Sendable, Identifiable {
    public let id: UUID
    public let title: String
    public let data: Data
    public internal(set) var searchProvider: String?

    public init(url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 16 * 1024 * 1024 else {
            throw RelayError.message("Choose an NZB file smaller than 16 MiB.")
        }
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        try self.init(validating: bytes, filename: url.lastPathComponent)
    }

    public init(data: Data, filename: String, requiresFiles: Bool = false) throws {
        try self.init(validating: data, filename: filename, requiresFiles: requiresFiles)
    }

    public static func download(from url: URL) async throws -> NZBFile {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        return try await download(from: url, session: session)
    }

    static func download(from url: URL, session: URLSession) async throws -> NZBFile {
        guard isHTTPSDownloadURL(url) else {
            throw RelayError.message("Enter an NZBlnk or a direct HTTPS link to an NZB file.")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("application/x-nzb, application/xml, text/xml, */*;q=0.1", forHTTPHeaderField: "Accept")
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request, delegate: NZBDownloadRedirectDelegate())
        } catch {
            try Task.checkCancellation()
            throw RelayError.message("Could not retrieve the NZB file from the link.")
        }
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else {
            throw RelayError.message("The service did not return an HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw RelayError.message("Could not retrieve the NZB file from the link (HTTP \(http.statusCode)).")
        }
        let limit = 16 * 1024 * 1024
        guard http.expectedContentLength <= limit else {
            throw RelayError.message("Choose an NZB file smaller than 16 MiB.")
        }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > limit { break }
            }
        } catch {
            try Task.checkCancellation()
            throw RelayError.message("Could not retrieve the NZB file from the link.")
        }
        try Task.checkCancellation()
        guard data.count <= limit else {
            throw RelayError.message("Choose an NZB file smaller than 16 MiB.")
        }
        let filename = [http.suggestedFilename, http.url?.lastPathComponent, url.lastPathComponent]
            .compactMap { $0 }
            .first { $0.lowercased().hasSuffix(".nzb") } ?? "Download.nzb"
        let file = try NZBFile(data: data, filename: filename, requiresFiles: true)
        _ = try DirectNZB(data: file.data)
        return file
    }

    fileprivate static func isHTTPSDownloadURL(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return parts.scheme?.lowercased() == "https" && parts.host?.isEmpty == false
            && parts.user == nil && parts.password == nil && parts.fragment == nil
    }

    private init(validating data: Data, filename: String, requiresFiles: Bool = false) throws {
        guard data.count <= 16 * 1024 * 1024 else { throw RelayError.message("Choose an NZB file smaller than 16 MiB.") }
        let safeName = URL(fileURLWithPath: filename).lastPathComponent
        guard !safeName.isEmpty, !safeName.contains("\r"), !safeName.contains("\n"), !safeName.contains("\""), !safeName.contains("\\"), safeName.lowercased().hasSuffix(".nzb") else {
            throw RelayError.message("Choose a valid .nzb file.")
        }
        guard !Self.containsEntityDeclaration(data) else { throw RelayError.message("The NZB file is invalid.") }
        let parser = XMLParser(data: data)
        let validator = NZBXMLValidator()
        parser.delegate = validator
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), validator.rootIsNZB, !requiresFiles || validator.hasFile else { throw RelayError.message("The NZB file is invalid.") }
        self.id = UUID(); self.title = String(safeName.dropLast(4)); self.data = data
    }

    private static func containsEntityDeclaration(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        let text: String
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16) ?? ""
        } else if bytes.starts(with: [0x00, 0x3C, 0x00]) {
            text = String(decoding: stride(from: 0, to: bytes.count - bytes.count % 2, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }, as: UTF16.self)
        } else if bytes.starts(with: [0x3C, 0x00]) {
            text = String(decoding: stride(from: 0, to: bytes.count - bytes.count % 2, by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 }, as: UTF16.self)
        } else {
            text = String(decoding: data, as: UTF8.self)
        }
        let withoutComments = text.replacingOccurrences(of: #"(?s)<!--.*?-->"#, with: "", options: .regularExpression)
        let withoutCDATA = withoutComments.replacingOccurrences(of: #"(?s)<!\[CDATA\[.*?\]\]>"#, with: "", options: .regularExpression)
        return withoutCDATA.contains("<!ENTITY")
    }
}

private final class NZBXMLValidator: NSObject, XMLParserDelegate {
    private(set) var rootIsNZB = false
    private(set) var hasFile = false
    private var sawRootElement = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String : String] = [:]) {
        if sawRootElement {
            if elementName == "file" || elementName.hasSuffix(":file") { hasFile = true }
            return
        }
        sawRootElement = true
        rootIsNZB = elementName == "nzb" || elementName.hasSuffix(":nzb")
        if !rootIsNZB { parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
        parser.abortParsing()
    }
}

private final class NZBDownloadRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(NZBFile.isHTTPSDownloadURL) == true ? request : nil)
    }
}
