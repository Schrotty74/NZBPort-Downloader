import DownloaderCore
import Foundation
import Observation

@MainActor @Observable
final class RSSFeedMonitor {
    struct State: Codable, Equatable {
        var address = ""
        var seen: [String]?
        // Kept across restarts so matches show without polling again. Links carry the API key, like the address.
        var items: [RSSFeed.Item]?
        var lastCheck: Date?
        var error: String?
    }

    static let storageKey = "rssFeedState"
    /// Indexers ban clients that poll more often, also via "check now" and app restarts.
    static let minimumInterval: TimeInterval = 10 * 60
    private static let downloadsPerCheck = 5

    private(set) var states: [UUID: State]
    private(set) var checking: Set<UUID> = []
    private(set) var adding: Set<String> = []
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let loadFeed: @Sendable (URL) async throws -> [RSSFeed.Item]
    @ObservationIgnored private let loadNZB: @Sendable (URL) async throws -> NZBFile

    init(defaults: UserDefaults = .standard,
         loadFeed: @escaping @Sendable (URL) async throws -> [RSSFeed.Item] = { try await RSSFeed.load(from: $0) },
         loadNZB: @escaping @Sendable (URL) async throws -> NZBFile = { try await NZBFile.download(from: $0) }) {
        self.defaults = defaults
        self.loadFeed = loadFeed
        self.loadNZB = loadNZB
        states = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([UUID: State].self, from: $0) } ?? [:]
    }

    func start(downloads: DirectDownloadsModel) {
        guard loop == nil else { return }
        loop = Task { [weak self, weak downloads] in
            while !Task.isCancelled {
                guard let self, let downloads else { return }
                self.forget(except: downloads.settings.rssFeeds)
                for feed in downloads.settings.rssFeeds where feed.enabled {
                    await self.check(feed, downloads: downloads)
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func check(_ feed: RSSFeed, downloads: DirectDownloadsModel,
               minimumAge: TimeInterval = RSSFeedMonitor.minimumInterval, now: Date = .now) async {
        guard downloads.canUseQueue, !downloads.isResetting, feed.problem == nil, let url = feed.url,
              !checking.contains(feed.id) else { return }
        var state = states[feed.id] ?? State()
        if let last = state.lastCheck, now.timeIntervalSince(last) < minimumAge { return }
        // A new address is a new subscription: its current entries must not be downloaded.
        if state.address != feed.address { state = State(address: feed.address, lastCheck: state.lastCheck) }
        checking.insert(feed.id)
        defer { checking.remove(feed.id) }
        state.lastCheck = now
        state.error = nil
        save(state, for: feed.id)
        do {
            let items = try await loadFeed(url)
            state.items = Self.collect(items, keeping: state.items ?? [], now: now)
            guard var seen = state.seen else {
                state.seen = items.map(\.key)
                save(state, for: feed.id)
                return
            }
            var known = Set(seen)
            var downloaded = 0
            for item in items where !known.contains(item.key) {
                if feed.addsMatches, feed.matches(item.title), !downloads.hasRelease(titled: item.title) {
                    guard downloaded < Self.downloadsPerCheck else { continue }
                    downloaded += 1
                    do {
                        let file = try await loadNZB(item.download)
                        // The feed may have been changed or removed while downloading.
                        guard downloads.settings.rssFeeds.contains(feed), !downloads.isResetting else { return }
                        try downloads.addFeedFile(file, titled: item.title, from: feed)
                    } catch {
                        state.error = error.localizedDescription
                        continue // stays unseen and is retried next time
                    }
                }
                seen.append(item.key)
                known.insert(item.key)
                state.seen = Array(seen.suffix(2_000))
                save(state, for: feed.id)
            }
        } catch {
            state.error = error.localizedDescription
        }
        save(state, for: feed.id)
    }

    /// Matching collected entries; nil until this address has been fetched.
    func matches(for feed: RSSFeed) -> [RSSFeed.Item]? {
        guard let state = states[feed.id], state.address == feed.address else { return nil }
        return state.items?.filter { feed.matches($0.title) }
    }

    /// Deleted subscriptions must not leave their keyed links behind.
    /// Entries hold download links with keys, so removed subscriptions are dropped at once.
    func forget(except feeds: [RSSFeed]) {
        let ids = Set(feeds.map(\.id))
        guard states.keys.contains(where: { !ids.contains($0) }) else { return }
        states = states.filter { ids.contains($0.key) }
        persist()
    }

    /// Adds a hand-picked entry, always paused.
    func add(_ item: RSSFeed.Item, from feed: RSSFeed, downloads: DirectDownloadsModel) async {
        guard downloads.canUseQueue, !downloads.isResetting, adding.insert(item.key).inserted else { return }
        defer { adding.remove(item.key) }
        do {
            let file = try await loadNZB(item.download)
            guard !downloads.isResetting, !downloads.hasRelease(titled: item.title) else { return }
            try downloads.addFeedFile(file, titled: item.title, from: feed, paused: true)
            states[feed.id]?.error = nil
        } catch {
            states[feed.id]?.error = error.localizedDescription
        }
    }

    /// Busy feeds only reach back a day or two, so entries that dropped out are kept for seven days.
    private static func collect(_ fresh: [RSSFeed.Item], keeping old: [RSSFeed.Item], now: Date) -> [RSSFeed.Item] {
        let current = Set(fresh.map(\.key))
        let older = old.filter { !current.contains($0.key) && $0.published != nil && $0.isRecent(days: 7, now: now) }
        // shortcut: capped so preferences stay small; move to a file if weekly volume exceeds this.
        return Array((fresh + older).prefix(2_000))
    }

    private func save(_ state: State, for id: UUID) {
        states[id] = state
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(states) { defaults.set(data, forKey: Self.storageKey) }
    }
}

extension DirectDownloadsModel {
    func hasRelease(titled title: String) -> Bool { releaseMatcher()(title) }

    /// Parses queue and history once, so a long list does not repeat that for every entry.
    func releaseMatcher() -> (String) -> Bool {
        // Finished jobs are hidden from the list; like the normal import, only the history remembers them.
        let titles = jobs.filter { $0.state != .failed && $0.state != .finished }.map { $0.searchTitle ?? $0.title } + completedReleaseTitles()
        let names = Set(titles.map { $0.lowercased() })
        let identities = Set(titles.compactMap { MediaReleaseIdentity(title: $0) })
        return { title in
            names.contains(title.lowercased()) || MediaReleaseIdentity(title: title).map(identities.contains) == true
        }
    }

    func addFeedFile(_ file: NZBFile, titled title: String, from feed: RSSFeed, paused forcePaused: Bool = false) throws {
        let named = try NZBFile(directDownloadData: file.data, filename: NZBExport.filename(title: title))
        let categoryID = feed.categoryID
            ?? (settings.automaticallyCategorizes ? settings.suggestedCategory(for: named.title) : nil)
        let category = settings.visibleCategories.first { $0.id == categoryID }
        let paused = forcePaused || !feed.isCart || settings.addsDownloadsPaused
        try enqueue(named, destination: category.map { settings.folder(for: $0) } ?? settings.destination,
                    category: category, priority: .normal, paused: paused, source: .file(named))
        if !paused { startNextAutomaticJob() }
    }
}
