import CryptoKit
import Foundation

/// One subscribed NZB RSS feed. The URL usually carries the user's API key: never log or show it in errors.
public struct RSSFeed: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name = ""
    public var address = ""
    /// Comma separated. All of these must appear in a title.
    public var requiredWords = ""
    /// Comma separated. None of these may appear in a title.
    public var excludedWords = ""
    public var categoryID: String?
    public var enabled = true
    /// Optional so that subscriptions saved earlier still decode; see `addsMatches`.
    public var queuesMatches: Bool?

    /// Whether new matches go into the download list on their own. Unless chosen, only the cart does.
    public var addsMatches: Bool { queuesMatches ?? isCart }

    public init() {}

    public var url: URL? {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", parts.host?.isEmpty == false,
              parts.user == nil, parts.password == nil, parts.fragment == nil else { return nil }
        return parts.url
    }

    /// The indexer cart holds hand-picked releases, so only this feed may start downloads on its own.
    public var isCart: Bool {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return parts.path.lowercased().hasSuffix("/rss/cart")
            || parts.queryItems?.contains(URLQueryItem(name: "t", value: "-2")) == true
    }

    /// Indexer name for grouping, falling back to the host for unknown services.
    public var provider: String {
        guard let host = url?.host()?.lowercased() else { return "?" }
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let labels = host.split(separator: ".")
        let domain = plain(String(labels.dropLast().last ?? ""))
        return IndexerPreferences.Indexer.allCases.map(\.rawValue)
            .first { plain($0) == domain || plain($0) == plain(host) } ?? host
    }

    public enum Kind: CaseIterable, Sendable { case cart, movies, series, music, mac, games, pc, console, books, other }

    /// Derived from the Newznab category in the address (`t=`), only used to suggest filter words.
    public var kind: Kind {
        if isCart { return .cart }
        let value = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == "t" }?.value
        switch value.flatMap({ Int($0.prefix { $0 != "," }) }) {
        case -4: return .movies
        case -3: return .series
        case 4030: return .mac
        case 4050, 4055: return .games
        // NewzBay uses 4035 for Mac games; elsewhere it is Linux.
        case 4035 where provider == "NewzBay": return .games
        case let code?:
            switch code / 1000 {
            case 1: return .console
            case 2: return .movies
            case 3: return .music
            case 4: return .pc
            case 5: return .series
            case 7: return .books
            default: return .other
            }
        case nil: return .other
        }
    }

    public enum Problem: Sendable { case address, nzbFinderOnlyCart, requiredWords }

    public var problem: Problem? {
        guard let host = url?.host()?.lowercased() else { return .address }
        // NZBFinder bans accounts whose downloader pulls any other feed.
        if (host == "nzbfinder.ws" || host.hasSuffix(".nzbfinder.ws")) && !isCart { return .nzbFinderOnlyCart }
        if !isCart && Self.words(requiredWords).isEmpty { return .requiredWords }
        return nil
    }

    public func matches(_ title: String) -> Bool {
        let title = title.lowercased()
        // "*" stands for "everything"; it still counts as a deliberate required word.
        return Self.words(requiredWords).allSatisfy { $0 == "*" || title.contains($0) }
            && !Self.words(excludedWords).contains(where: title.contains)
    }

    private static func words(_ list: String) -> [String] {
        list.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    public struct Item: Codable, Sendable, Equatable {
        public let title: String
        public let download: URL
        /// Hashed because GUIDs and links can contain the API key.
        public let key: String
        public let published: Date?

        /// `days` counts calendar days including today; 0 means no limit. Undated entries always show.
        public func isRecent(days: Int, now: Date = .now, calendar: Calendar = .current) -> Bool {
            guard days > 0, let published,
                  let start = calendar.date(byAdding: .day, value: 1 - days, to: calendar.startOfDay(for: now)) else { return true }
            return published >= start
        }

        public init(title: String, download: URL, guid: String, published: Date? = nil) {
            self.published = published
            self.title = title
            self.download = download
            key = SHA256.hash(data: Data(guid.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    public static func items(in data: Data) throws -> [Item] {
        let parsed = NewznabRSSParser.parse(data)
        if parsed.apiError { throw RelayError.message("The RSS feed rejected the request. Check the address and API key.") }
        guard parsed.validXML else { throw RelayError.message("The address did not return an RSS feed.") }
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return parsed.items.compactMap { item in
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let link = item.link.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, let download = item.enclosure ?? URL(string: link),
                  download.scheme?.lowercased() == "https" else { return nil }
            let guid = item.guid.trimmingCharacters(in: .whitespacesAndNewlines)
            return Item(title: title, download: download, guid: guid.isEmpty ? title : guid,
                        published: dates.date(from: item.pubDate.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
    }

    public static func load(from url: URL) async throws -> [Item] {
        let configuration = URLSessionConfiguration.ephemeralPrivate()
        configuration.timeoutIntervalForResource = 60
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue("application/rss+xml, application/xml, text/xml", forHTTPHeaderField: "Accept")
        request.setValue(NewznabClient.userAgent, forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request, delegate: NZBDownloadRedirectDelegate()) }
        catch {
            try Task.checkCancellation()
            throw RelayError.message("Could not retrieve the RSS feed.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 429 { throw RelayError.message("The search service rate limit was reached. Wait a while, then try again.") }
        guard (200..<300).contains(status), data.count <= 5 * 1024 * 1024 else {
            throw RelayError.message("Could not retrieve the RSS feed.")
        }
        return try items(in: data)
    }
}
