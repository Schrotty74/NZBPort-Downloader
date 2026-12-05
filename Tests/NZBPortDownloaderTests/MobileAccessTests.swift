import Foundation
import DownloaderCore
import Testing
@testable import NZBPortDownloader

@MainActor @Test func mobileAccessAuthenticatesAndSharesTheMacQueueOverHTTP() async throws {
    let name = "NZBPortDownloader.MobileTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }
    let fileData = Data(#"<nzb><file><segments><segment number="1">example@invalid</segment></segments></file></nzb>"#.utf8)
    var settings = UsenetSettings()
    settings.destination = root.appendingPathComponent("Downloads")
    settings.addsDownloadsPaused = true
    defaults.set(try JSONEncoder().encode(settings), forKey: UsenetSettings.storageKey)
    let model = DirectDownloadsModel(defaults: defaults, directory: root) { link in
        try NZBFile(data: fileData, filename: "\(link.title).nzb")
    }

    let code = UUID().uuidString
    let (ports, ready) = AsyncStream<UInt16>.makeStream()
    let server = try LocalHTTPServer(port: 0, code: code, loopbackOnly: true, onState: { state, port in
        switch state {
        case .ready:
            if let port { ready.yield(port) }
            ready.finish()
        case .failed, .cancelled: ready.finish()
        default: break
        }
    }, onRequest: { await MobileDownloadsAPI.handle($0, downloads: model) })
    defer { Task { await server.stop() } }
    let startTimeout = Task {
        try? await Task.sleep(for: .seconds(5))
        ready.finish()
    }
    await server.start()
    var iterator = ports.makeAsyncIterator()
    let port = try #require(await iterator.next())
    startTimeout.cancel()

    let base = try #require(URL(string: "http://127.0.0.1:\(port)"))
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    func request(_ path: String, data: Data? = nil, type: String? = nil,
                 authorized: Bool = true) async throws -> (Int, Data, HTTPURLResponse) {
        let url = try #require(URL(string: path, relativeTo: base)?.absoluteURL)
        var request = URLRequest(url: url, timeoutInterval: 5)
        if let data {
            request.httpMethod = "POST"
            request.httpBody = data
        }
        if let type { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        if authorized { request.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization") }
        let (body, response) = try await session.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        return (http.statusCode, body, http)
    }

    let page = try await request("/", authorized: false)
    #expect(page.0 == 200)
    let html = String(decoding: page.1, as: UTF8.self)
    #expect(html.contains("/api/jobs"))
    #expect(html.contains("<p class=\"eyebrow\">NZBPort Downloader</p>"))
    #expect(page.2.value(forHTTPHeaderField: "Cache-Control") == "no-store")
    let shortcut = try await request("/shortcut", authorized: false)
    #expect(shortcut.0 == 200)
    #expect(shortcut.1.starts(with: Data("AEA1".utf8)))
    #expect(shortcut.2.value(forHTTPHeaderField: "Content-Disposition")?.contains("NZBPort-Downloader.shortcut") == true)

    #expect(try await request("/api/state", authorized: false).0 == 401)

    let ambiguous = try JSONEncoder().encode(["link": "nzblnk:?h=ambiguous&t=Unclassified"])
    #expect(try await request("/api/jobs", data: ambiguous, type: "application/json").0 == 422)
    #expect(model.categorySelection == nil && model.jobs.isEmpty)
    let link = try JSONEncoder().encode(["link": "nzblnk:?h=fixture&t=Example.S01E02"])
    #expect(try await request("/api/jobs", data: link, type: "application/json", authorized: false).0 == 401)
    #expect(try await request("/api/jobs", data: link, type: "application/json").0 == 201)
    #expect(try await request("/api/jobs", data: link, type: "application/json").0 == 409)
    let job = try #require(model.jobs.first)
    #expect(job.category == "series" && job.state == .paused)

    #expect(try await request("/api/jobs?filename=Example+%2B+File.nzb&category=default",
                              data: fileData, type: "application/octet-stream").0 == 201)
    #expect(model.jobs.last?.title == "Example + File" && model.jobs.last?.category == nil)
    #expect(model.jobs.last?.destination == settings.destination)

    let state = try await request("/api/state")
    #expect(state.0 == 200)
    #expect(String(decoding: state.1, as: UTF8.self).contains("Example + File"))
    #expect(try await request("/api/jobs/\(job.id)/resume", data: Data()).0 == 200)
    #expect(model.jobs.first?.state == .queued)
    #expect(try await request("/api/jobs/\(job.id)/pause", data: Data()).0 == 200)
    #expect(model.jobs.first?.state == .paused)
    #expect(try await request("/api/queue/pause", data: Data()).0 == 200)
    #expect(model.settings.queuePaused)
    #expect(try await request("/api/queue/resume", data: Data()).0 == 200)
    #expect(!model.settings.queuePaused)

    let invalid = Data("<nzb/>".utf8)
    #expect(try await request("/api/jobs?filename=Empty.nzb&category=default",
                              data: invalid, type: "application/octet-stream").0 == 422)
    let saved = DirectDownloadsModel(defaults: defaults, directory: root)
    #expect(saved.jobs.map(\.id) == model.jobs.map(\.id))
}
