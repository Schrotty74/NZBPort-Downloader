import Foundation
import Testing
@testable import DownloaderCore

private actor LinkTransport: HTTPTransport {
    private(set) var urls: [URL] = []
    private var filename: String?
    func send(filename: String) { self.filename = filename }
    private var status = 200
    func send(status: Int) { self.status = status }
    func perform(_ request: URLRequest) async throws -> HTTPResult {
        urls.append(request.url!)
        let nzb = "<nzb><file><segments><segment number='1'>a@invalid</segment></segments></file></nzb>"
        return HTTPResult(data: Data(nzb.utf8), status: status, filename: filename)
    }
}

@Test func keylessIndexerLinkIsFetchedThroughTheAPIWithTheSavedKey() async throws {
    let transport = LinkTransport()
    let client = NewznabClient(apiKey: "secret", service: .newzBay, transport: transport)
    let id = String(repeating: "a", count: 32)
    let file = try await client.fetchWebLink(URL(string: "https://newzbay.cc/getnzb/\(id)/Some.Release")!)
    #expect(file != nil)
    let sent = try #require(await transport.urls.first)
    #expect(sent.host == "newzbay.cc" && sent.path == "/api")
    #expect(sent.query == "t=get&id=\(id)&apikey=secret")
    // Keys never leave for other hosts, and links that bring their own key stay untouched.
    for other in ["https://example.invalid/getnzb/\(id)", "https://newzbay.cc.example.invalid/getnzb/\(id)",
                  "http://newzbay.cc/getnzb/\(id)", "https://newzbay.cc/getnzb/\(id)?i=1&r=x",
                  "https://newzbay.cc/getnzb/short", "https://newzbay.cc/other/\(id)"] {
        #expect(try await client.fetchWebLink(URL(string: other)!) == nil)
    }
    #expect(await transport.urls.count == 1)

    let bare = URL(string: "https://newzbay.cc/getnzb/\(id)")!
    #expect(try await client.fetchWebLink(bare)?.title == id)
    await transport.send(filename: "Show.S01E11.1080p.nzb")
    #expect(try await client.fetchWebLink(bare)?.title == "Show.S01E11.1080p")

    await transport.send(filename: "")
    let named = URL(string: "https://newzbay.cc/getnzb/\(id)/Film.nzb")!
    #expect(try await client.fetchWebLink(named)?.title == "Film")

    await transport.send(status: 429)
    let error = await #expect(throws: (any Error).self) { try await client.fetchWebLink(bare) }
    #expect(error?.localizedDescription.contains("imit") == true)
}

@Test func treasureMapsDownloadMayOnlyRedirectToItsFileHost() {
    let source = URL(string: "https://treasure-maps.com/api?t=get&id=a&apikey=k")!
    func allowed(_ target: String) -> Bool {
        NewznabClient.allowsTreasureMapsRedirect(from: source, to: URL(string: target)!)
    }
    #expect(allowed("https://file.treasure-maps.com/getnzb?r=x&id=a"))
    #expect(!allowed("https://example.invalid/getnzb?r=x&id=a"))
    #expect(!allowed("http://file.treasure-maps.com/getnzb?r=x&id=a"))
    #expect(!allowed("https://file.treasure-maps.com/other?r=x&id=a"))
    #expect(!allowed("https://file.treasure-maps.com/getnzb?id=a"))
}
