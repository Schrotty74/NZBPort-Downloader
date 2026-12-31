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
        try NZBExport.file(data: fileData, title: link.title, password: link.password)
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
    #expect(page.2.value(forHTTPHeaderField: "Content-Security-Policy")?.contains("img-src 'self'") == true)
    let iconPath = LocalHTTPServer.websiteIconPath
    let touchPath = LocalHTTPServer.appleTouchIconPath
    let faviconPath = LocalHTTPServer.faviconPath
    #expect(html.contains("<link rel=\"icon\" type=\"image/png\" sizes=\"180x180\" href=\"\(iconPath)\">"))
    #expect(html.contains("<link rel=\"apple-touch-icon\" sizes=\"180x180\" href=\"\(touchPath)\">"))
    #expect(html.contains("<link rel=\"icon\" type=\"image/x-icon\" sizes=\"32x32\" href=\"\(faviconPath)\">"))
    let icon = try await request(iconPath, authorized: false)
    #expect(icon.0 == 200)
    #expect(icon.2.value(forHTTPHeaderField: "Content-Type") == "image/png")
    #expect(icon.1.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))
    #expect(icon.1 == MobileDownloadPage.icon)
    let touchIcon = try await request(touchPath, authorized: false)
    #expect(touchIcon.0 == 200)
    #expect(touchIcon.2.value(forHTTPHeaderField: "Content-Type") == "image/png")
    #expect(touchIcon.1 == icon.1)
    let favicon = try await request(faviconPath, authorized: false)
    #expect(favicon.0 == 200)
    #expect(favicon.2.value(forHTTPHeaderField: "Content-Type") == "image/x-icon")
    #expect(favicon.2.value(forHTTPHeaderField: "Cache-Control") == "public, max-age=3600")
    #expect(favicon.1.starts(with: [0, 0, 1, 0, 1, 0]))
    #expect(favicon.1 == MobileDownloadPage.favicon)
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
    model.downloadNZB = { url in
        guard url.host() == "nzb.example" else { throw URLError(.badURL) }
        return try NZBFile(directDownloadData: Data("""
            <nzb><file subject="&quot;a.bin&quot;"><groups><group>a.b</group></groups>
            <segments><segment bytes="1" number="1">a@b</segment></segments></file></nzb>
            """.utf8), filename: "Https.nzb")
    }
    let https = Data(#"{"link":" https://nzb.example/Https.nzb ","category":"default"}"#.utf8)
    #expect(try await request("/api/jobs", data: https, type: "application/json").0 == 201)
    let added = try #require(model.jobs.first { $0.title == "Https" })
    #expect(try await request("/api/jobs/\(added.id)/remove", data: Data()).0 == 200)
    let broken = Data(#"{"link":"https://other.example/x.nzb","category":"default"}"#.utf8)
    #expect(try await request("/api/jobs", data: broken, type: "application/json").0 == 422)
    let job = try #require(model.jobs.first)
    #expect(job.category == "series" && job.state == .paused)
    let autoState = try await request("/api/state")
    let autoQueue = try #require(JSONSerialization.jsonObject(with: autoState.1) as? [String: Any])
    let autoRows = try #require(autoQueue["jobs"] as? [[String: Any]])
    let autoRow = try #require(autoRows.first)
    #expect(autoRow["categoryID"] as? String == "series")
    #expect(autoRow["categoryName"] as? String == CategoryRecognition.Kind.series.title)
    #expect(autoRow["canChangeCategory"] as? Bool == true)

    #expect(html.contains("/api/queue/speed"))
    #expect(autoQueue["speedPercent"] == nil)
    let speed = Data(#"{"percent":40}"#.utf8)
    #expect(try await request("/api/queue/speed", data: speed, type: "application/json", authorized: false).0 == 401)
    #expect(try await request("/api/queue/speed", data: speed, type: "application/json").0 == 409)
    model.setSetting(\.lineSpeed, to: 10)
    #expect(try await request("/api/queue/speed", data: Data(#"{"percent":45}"#.utf8), type: "application/json").0 == 400)
    #expect(try await request("/api/queue/speed", data: speed, type: "application/json").0 == 200)
    #expect(model.settings.speedLimitPercent == 40)
    let speedState = try await request("/api/state")
    let speedQueue = try #require(JSONSerialization.jsonObject(with: speedState.1) as? [String: Any])
    #expect(speedQueue["speedPercent"] as? Int == 40)
    model.setSetting(\.lineSpeed, to: 0)

    #expect(autoRow["processingMode"] as? String == "standard")
    #expect(autoRow["canChangeProcessing"] as? Bool == true)
    let processing = "/api/jobs/\(job.id)/processing"
    let downloadOnly = Data(#"{"mode":"downloadOnly"}"#.utf8)
    #expect(try await request(processing, data: downloadOnly, type: "application/json", authorized: false).0 == 401)
    #expect(try await request(processing, data: Data(#"{"mode":"unknown"}"#.utf8), type: "application/json").0 == 400)
    #expect(model.jobs.first?.effectiveProcessingMode == .standard)
    #expect(try await request(processing, data: downloadOnly, type: "application/json").0 == 200)
    #expect(model.jobs.first?.effectiveProcessingMode == .downloadOnly)
    #expect(model.jobs.first?.state == .paused)
    let processingState = try await request("/api/state")
    #expect(String(decoding: processingState.1, as: UTF8.self).contains(#""processingMode":"downloadOnly""#))
    #expect(DirectDownloadsModel(defaults: defaults, directory: root).jobs.first?.effectiveProcessingMode == .downloadOnly)

    let route = "/api/jobs/\(job.id)/category"
    let movies = Data(#"{"category":"movies"}"#.utf8)
    #expect(try await request(route, data: movies, type: "application/json", authorized: false).0 == 401)
    #expect(model.jobs.first?.category == "series")
    #expect(try await request(route, data: Data(#"{"category":"unknown"}"#.utf8), type: "application/json").0 == 422)
    #expect(try await request(route, data: movies, type: "application/json").0 == 200)
    #expect(model.jobs.first?.destination == settings.folder(for: .movies))
    #expect(model.jobs.first?.state == .paused)
    let moviesState = try await request("/api/state")
    #expect(String(decoding: moviesState.1, as: UTF8.self).contains(#""categoryID":"movies""#))
    #expect(!String(decoding: moviesState.1, as: UTF8.self).contains(root.path))

    #expect(model.addCategory("Familienserien"))
    let custom = try #require(model.settings.customCategories.first)
    let customBody = try JSONEncoder().encode(["category": custom.id])
    #expect(try await request(route, data: customBody, type: "application/json").0 == 200)
    #expect(model.jobs.first?.categoryName == custom.name)
    let reopened = DirectDownloadsModel(defaults: defaults, directory: root)
    #expect(reopened.jobs.first?.category == custom.id)
    #expect(reopened.jobs.first?.destination == settings.folder(for: custom))
    #expect(try await request(route, data: Data(#"{"category":"default"}"#.utf8), type: "application/json").0 == 200)
    #expect(model.jobs.first?.category == nil)
    #expect(model.jobs.first?.destination == settings.destination)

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

    let remainingJob = try #require(model.jobs.last)
    let partial = job.downloadOutput.appendingPathComponent("partial.tmp")
    try FileManager.default.createDirectory(at: job.downloadOutput, withIntermediateDirectories: true)
    try fileData.write(to: partial)
    let unrelated = root.appendingPathComponent("keep.txt")
    try fileData.write(to: unrelated)
    let removePath = "/api/jobs/\(job.id)/remove"
    #expect(try await request(removePath, data: Data(), authorized: false).0 == 401)
    #expect(FileManager.default.fileExists(atPath: partial.path))
    #expect(try await request(removePath, data: Data()).0 == 200)
    #expect(!FileManager.default.fileExists(atPath: partial.path))
    #expect(FileManager.default.fileExists(atPath: unrelated.path))
    #expect(model.jobs.map(\.id) == [remainingJob.id])
    let afterRemoval = DirectDownloadsModel(defaults: defaults, directory: root)
    #expect(afterRemoval.jobs.map(\.id) == [remainingJob.id])
    #expect(try await request(removePath, data: Data()).0 == 404)

    let preference = "/api/queue/follow-up-preference"
    let noAsk = Data(#"{"ask":false}"#.utf8)
    #expect(try await request(preference, data: noAsk, authorized: false).0 == 401)
    #expect(model.settings.asksAboutMultipleFollowUpNZBs)
    #expect(try await request(preference, data: Data("{}".utf8)).0 == 400)
    #expect(try await request(preference, data: noAsk).0 == 200)
    let automaticState = try await request("/api/state")
    let automaticQueue = try #require(JSONSerialization.jsonObject(with: automaticState.1) as? [String: Any])
    #expect(automaticQueue["asksAboutMultipleFollowUpNZBs"] as? Bool == false)
    #expect(!DirectDownloadsModel(defaults: defaults, directory: root).settings.asksAboutMultipleFollowUpNZBs)
    #expect(try await request(preference, data: Data(#"{"ask":true}"#.utf8)).0 == 200)

    let fm = FileManager.default
    try fm.createDirectory(at: remainingJob.downloadOutput, withIntermediateDirectories: true)
    let firstNZB = Data(#"<nzb><file><segments><segment number="1">first@example.invalid</segment></segments></file></nzb>"#.utf8)
    let secondNZB = Data(#"<nzb><file><segments><segment number="1">second@example.invalid</segment></segments></file></nzb>"#.utf8)
    try firstNZB.write(to: remainingJob.downloadOutput.appendingPathComponent("first.nzb"))
    try secondNZB.write(to: remainingJob.downloadOutput.appendingPathComponent("second.nzb"))
    #expect(model.saveServer(UsenetServerProfile(host: "127.0.0.1", port: "1")))
    #expect(try await request("/api/jobs/\(remainingJob.id)/resume", data: Data()).0 == 200)
    let deadline = ContinuousClock.now + .seconds(2)
    while model.transfers[remainingJob.id] != nil, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(try await request("/api/queue/pause", data: Data()).0 == 200)

    let waiting = try await request("/api/state")
    let waitingQueue = try #require(JSONSerialization.jsonObject(with: waiting.1) as? [String: Any])
    let waitingRows = try #require(waitingQueue["jobs"] as? [[String: Any]])
    let waitingRow = try #require(waitingRows.first)
    let choices = try #require(waitingRow["followUpNZBs"] as? [[String: String]])
    #expect(choices.compactMap { $0["name"] } == ["first.nzb", "second.nzb"])
    #expect(choices.allSatisfy { Set($0.keys) == ["id", "name"] })
    #expect(waitingRow["canResume"] as? Bool == false)
    let followUp = "/api/jobs/\(remainingJob.id)/follow-up"
    let all = Data(#"{"selection":"all"}"#.utf8)
    #expect(try await request(followUp, data: all, authorized: false).0 == 401)
    #expect(try await request(followUp, data: Data(#"{"selection":"unknown"}"#.utf8)).0 == 422)
    #expect(try await request(followUp, data: all).0 == 200)
    #expect(model.jobs.map(\.title) == ["first", "second"])
    #expect(model.jobs.allSatisfy { $0.state == .queued })
    #expect(try await request(followUp, data: all).0 == 404)

    model.setSetting(\.addsDownloadsPaused, to: false)
    let block = try JSONEncoder().encode(["link": """
        Group(s)
        alt.binaries.test | alt.binaries.fixture
        Header
        fixture-block
        Dateiname für SABnzbd und Newsleecher
        Fixture Transfer{{http-test-pass}}
        """])
    #expect(try await request("/api/jobs", data: block, type: "application/json").0 == 201)
    let imported = try #require(model.jobs.last)
    #expect(imported.title == "Fixture Transfer" && imported.state == .paused && imported.category == nil)
    let titlePath = "/api/jobs/\(imported.id)/title"
    let newName = Data(#"{"title":"Web Test.2024.1080p"}"#.utf8)
    #expect(try await request(titlePath, data: newName, type: "application/json", authorized: false).0 == 401)
    #expect(try await request(titlePath, data: Data(#"{"title":"../bad"}"#.utf8), type: "application/json").0 == 400)
    #expect(try await request(titlePath, data: newName, type: "application/json").0 == 200)
    let renamed = try #require(DirectDownloadsModel(defaults: defaults, directory: root).jobs.last)
    #expect(renamed.title == "Web Test.2024.1080p")
    #expect(renamed.downloadOutput == imported.downloadOutput)
    let savedManifest = try DirectDownloadStore(root: root).manifestData(for: renamed.id)
    #expect(String(decoding: savedManifest, as: UTF8.self).contains(#"<meta type="password">http-test-pass</meta>"#))

    for entry in model.jobs {
        #expect(try await request("/api/jobs/\(entry.id)/remove", data: Data()).0 == 200)
    }
    #expect(model.jobs.isEmpty)
    let duplicate = try await request("/api/jobs", data: block, type: "application/json")
    #expect(duplicate.0 == 409)
    let conflict = try JSONSerialization.jsonObject(with: duplicate.1) as? [String: String]
    #expect(conflict?["code"] == "duplicateImport")
    #expect(model.jobs.isEmpty)
    var confirmed = try #require(JSONSerialization.jsonObject(with: block) as? [String: Any])
    confirmed["allowDuplicate"] = true
    let repeated = try JSONSerialization.data(withJSONObject: confirmed)
    #expect(try await request("/api/jobs", data: repeated, type: "application/json", authorized: false).0 == 401)
    #expect(try await request("/api/jobs", data: repeated, type: "application/json").0 == 201)
    #expect(model.jobs.count == 1 && model.jobs.first?.state == .paused)

    let fileRoute = "/api/jobs?filename=Duplicate.nzb&category=default"
    #expect(try await request(fileRoute, data: fileData, type: "application/octet-stream").0 == 409)
    #expect(try await request(fileRoute + "&allowDuplicate=true", data: fileData, type: "application/octet-stream").0 == 201)
}

@MainActor @Test func webImportOffersToAddARecognizedResolutionVariantAnyway() async throws {
    let name = "NZBPortDownloader.MobileVariants.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    model.setSetting(\.addsDownloadsPaused, to: true)
    func request(_ title: String, id: String, allowDuplicate: Bool = false) async -> LocalHTTPResponse {
        let xml = "<nzb><file><segments><segment number='1'>\(id)@example.invalid</segment></segments></file></nzb>"
        let target = "/api/jobs?category=default&filename=\(title).nzb" + (allowDuplicate ? "&allowDuplicate=true" : "")
        return await MobileDownloadsAPI.handle(
            LocalHTTPRequest(method: "POST", target: target, headers: ["content-type": "application/x-nzb"],
                             body: Data(xml.utf8)), downloads: model)
    }
    let original = "Example.Series.S01E02.720p.WEB.H264"
    let variant = "Example.Series.S01E02.2160p.WEB.H265"
    #expect(await request(original, id: "original").status == .created)
    let response = await request(variant, id: "variant")
    #expect(response.status == .conflict)
    let details = try #require(JSONSerialization.jsonObject(with: response.body) as? [String: String])
    #expect(details["code"] == "duplicateImport")
    #expect(details["message"]?.contains(original) == true)
    #expect(model.jobs.count == 1)
    #expect(await request(variant, id: "variant", allowDuplicate: true).status == .created)
    #expect(model.jobs.count == 2)
}
