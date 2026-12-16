import Foundation
import Testing
@testable import DownloaderCore

@Test func directNZBDownloadUsesResponseFilenameAndValidatesTheBody() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [DirectNZBURLProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }

    let url = try #require(URL(string: "https://files.example.invalid/getnzb/example?r=fixture"))
    let file = try await NZBFile.download(from: url, session: session)
    #expect(file.title == "Example Release")
    #expect(try DirectNZB(data: file.data).files.first?.suggestedFilename == "example.bin")

    for path in ["html", "expired", "oversize"] {
        let rejected = try #require(URL(string: "https://files.example.invalid/\(path)"))
        await #expect(throws: RelayError.self) { try await NZBFile.download(from: rejected, session: session) }
    }
}

private final class DirectNZBURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let status: Int = url.path == "/expired" ? 403 : 200
        var headers = ["Content-Disposition": "attachment; filename=\"Example Release.nzb\""]
        if url.path == "/oversize" { headers["Content-Length"] = String(17 * 1024 * 1024) }
        let xml = #"<nzb><file subject='"example.bin" yEnc'><segments><segment number="1">fixture@example.invalid</segment></segments></file></nzb>"#
        let body = url.path.hasPrefix("/getnzb/") && url.query == "r=fixture" ? xml : "<html>Not an NZB</html>"
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
