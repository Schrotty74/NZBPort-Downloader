import Foundation
import DownloaderCore
import Testing
@testable import NZBPortDownloader

private func feed(_ address: String, required: String = "") -> RSSFeed {
    var feed = RSSFeed()
    feed.name = "Test"
    feed.address = address
    feed.requiredWords = required
    return feed
}

@Test func rssRulesProtectAccountAndQueue() throws {
    #expect(feed("https://example.invalid/rss?t=-2&r=x").isCart)
    #expect(feed("https://nzbfinder.ws/rss/cart?api_token=x").problem == nil)
    #expect(feed("https://nzbfinder.ws/rss/full-feed", required: "a").problem == .nzbFinderOnlyCart)
    #expect(feed("https://example.invalid/rss?t=0").problem == .requiredWords)
    #expect(feed("http://example.invalid/rss?t=-2").problem == .address)
    #expect(feed("https://treasure-maps.com/rss?t=-2").provider == "Treasure Maps")
    #expect(feed("https://api.nzbfinder.ws/rss/cart").provider == "NZBFinder")
    #expect(feed("https://videothek.io/rss").provider == "Videothek.io")
    #expect(feed("https://example.invalid/rss").provider == "example.invalid")
    let all = feed("https://example.invalid/rss?t=4030", required: "*")
    #expect(all.problem == nil)
    #expect(all.matches("App without any dot"))
    // A dot only matches dotted release names.
    let everything = feed("https://example.invalid/rss?t=4030", required: ".")
    #expect(everything.problem == nil)
    #expect(everything.matches("Some.App.v1.macOS"))
    for (query, kind) in [("t=2045", RSSFeed.Kind.movies), ("t=5045", .series), ("t=4030", .mac), ("t=4055", .games),
                          ("t=3000,3010", .music), ("t=-2", .cart), ("t=-3", .series), ("q=x", .other)] {
        #expect(feed("https://example.invalid/rss?\(query)").kind == kind)
    }
    #expect(feed("https://newzbay.cc/rss?t=4035").kind == .games)
    #expect(feed("https://treasure-maps.com/rss?t=4035").kind == .pc)
    var filtered = feed("https://example.invalid/rss", required: "show, 1080p")
    filtered.excludedWords = "german"
    #expect(filtered.matches("Show.S01E01.1080p"))
    #expect(!filtered.matches("Show.S01E01.720p"))
    #expect(!filtered.matches("Show.S01E01.GERMAN.1080p"))
    let xml = """
    <rss><channel><item><title>A</title><guid>1</guid>\
    <enclosure url="https://example.invalid/a.nzb" type="application/x-nzb"/></item>\
    <item><title>B</title><link>https://example.invalid/b.nzb</link></item>\
    <item><title>C</title><link>http://example.invalid/c.nzb</link></item></channel></rss>
    """
    #expect(try RSSFeed.items(in: Data(xml.utf8)).map(\.title) == ["A", "B"])
}

@Test func rssPeriodUsesTheFeedDate() throws {
    let xml = "<rss><channel><item><title>A</title><link>https://example.invalid/a</link>"
        + "<pubDate>Thu, 24 Dec 2026 12:00:00 +0000</pubDate></item></channel></rss>"
    let item = try #require(try RSSFeed.items(in: Data(xml.utf8)).first)
    let now = try Date("2026-12-26T12:00:00Z", strategy: .iso8601)
    #expect(item.published != nil)
    #expect(!item.isRecent(days: 1, now: now))
    #expect(item.isRecent(days: 3, now: now))
    #expect(item.isRecent(days: 0, now: now))
}

@MainActor @Test func rssCheckSkipsOldEntriesAndAddsNewMatchesPaused() async throws {
    let token = UUID().uuidString
    let suite = "NZBPortDownloader.RSSTests.\(token)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(token, isDirectory: true)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    var settings = UsenetSettings()
    settings.destination = root.appendingPathComponent("Downloads")
    var subscription = feed("https://example.invalid/rss", required: "show")
    // Off unless chosen for normal feeds, on for the cart; stored subscriptions lack the field.
    #expect(!subscription.addsMatches)
    #expect(feed("https://example.invalid/rss?t=-2").addsMatches)
    let stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(subscription)) as? [String: Any]
    #expect(stored?["queuesMatches"] == nil)
    subscription.queuesMatches = true
    settings.rssFeeds = [subscription]
    defaults.set(try JSONEncoder().encode(settings), forKey: UsenetSettings.storageKey)
    let model = DirectDownloadsModel(defaults: defaults, directory: root.appendingPathComponent("Queue"))

    func item(_ title: String) -> RSSFeed.Item {
        .init(title: title, download: URL(string: "https://example.invalid/get")!, guid: title)
    }
    let old = [item("Show.S01E01.\(token)")]
    let new = old + [item("Show.S01E02.\(token)"), item("Other.S01E01.\(token)")]
    let nzb = Data("<nzb><file><segments><segment number='1'>a@invalid</segment></segments></file></nzb>".utf8)
    let loadNZB: @Sendable (URL) async throws -> NZBFile = { _ in
        try NZBFile(directDownloadData: nzb, filename: "Download.nzb")
    }
    func check(_ items: [RSSFeed.Item], after seconds: TimeInterval,
               feed subscription: RSSFeed) async {
        // A fresh monitor each time also proves that the seen list survives a restart.
        let monitor = RSSFeedMonitor(defaults: defaults, loadFeed: { _ in items }, loadNZB: loadNZB)
        await monitor.check(subscription, downloads: model, now: Date(timeIntervalSince1970: seconds))
    }
    await check(old, after: 1_000, feed: subscription)
    #expect(model.jobs.isEmpty)
    await check(new, after: 1_060, feed: subscription) // below the minimum interval
    #expect(model.jobs.isEmpty)
    await check(new, after: 2_000, feed: subscription)
    #expect(model.jobs.map(\.title) == ["Show.S01E02.\(token)"])
    #expect(model.jobs.first?.state == .paused)
    await check(new, after: 3_000, feed: subscription)
    #expect(model.jobs.count == 1)

    // An entry skipped by the first check can still be picked by hand.
    let monitor = RSSFeedMonitor(defaults: defaults, loadFeed: { _ in new }, loadNZB: loadNZB)
    await monitor.check(subscription, downloads: model, now: Date(timeIntervalSince1970: 4_000))
    let matches = try #require(monitor.matches(for: subscription))
    #expect(matches.map(\.title) == ["Show.S01E01.\(token)", "Show.S01E02.\(token)"])
    let restarted = RSSFeedMonitor(defaults: defaults, loadFeed: { _ in [] }, loadNZB: loadNZB)
    #expect(restarted.matches(for: subscription) == matches)
    await monitor.add(matches[0], from: subscription, downloads: model)
    await monitor.add(matches[0], from: subscription, downloads: model)
    #expect(model.jobs.count == 2)
    #expect(model.jobs.allSatisfy { $0.state == .paused })

    // A hidden finished job alone does not count once the history is empty.
    #expect(model.hasRelease(titled: matches[0].title))
    for index in model.jobs.indices { model.jobs[index].state = .finished }
    #expect(!model.hasRelease(titled: matches[0].title))
}

@MainActor @Test func rssKeepsDroppedEntriesForSevenDays() async throws {
    let token = UUID().uuidString
    let suite = "NZBPortDownloader.RSSCollect.\(token)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(token, isDirectory: true)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    let subscription = feed("https://example.invalid/rss", required: "show")
    let start = Date(timeIntervalSince1970: 1_000_000)
    func titles(fetching title: String, afterDays days: Double) async -> [String] {
        let now = start.addingTimeInterval(days * 86_400)
        let item = RSSFeed.Item(title: title, download: URL(string: "https://example.invalid/get")!,
                                guid: title, published: now)
        // Skipping downloads is enough here: collecting does not depend on them.
        let monitor = RSSFeedMonitor(defaults: defaults, loadFeed: { _ in [item] },
                                     loadNZB: { _ in throw CancellationError() })
        await monitor.check(subscription, downloads: model, now: now)
        return monitor.matches(for: subscription)?.map(\.title) ?? []
    }
    #expect(await titles(fetching: "show.a", afterDays: 0) == ["show.a"])
    #expect(await titles(fetching: "show.b", afterDays: 2) == ["show.b", "show.a"])
    #expect(await titles(fetching: "show.c", afterDays: 8) == ["show.c", "show.b"])
}
