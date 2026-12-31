import Foundation
import DownloaderCore

enum ArchiveExtractionMode: String, Codable, CaseIterable {
    case sevenZip
    case unrar
    case unrarDirect

    var usesUnRAR: Bool { self != .sevenZip }
    var usesDirectUnpack: Bool { self == .unrarDirect }
    var extractor: Self { usesUnRAR ? .unrar : .sevenZip }
}

struct UsenetServerProfile: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var host = ""
    var port = "563"
    var username = ""
    var password = ""
    var enabled = true
    private var connectionLimit: Int?
    private var reserve: Bool?

    /// Reserve servers only supply articles that the other servers are missing.
    var isReserve: Bool {
        get { reserve ?? false }
        set { reserve = newValue }
    }

    var connections: Int {
        get { min(max(connectionLimit ?? 4, 1), 15) }
        set { connectionLimit = min(max(newValue, 1), 15) }
    }

    init(host: String = "", port: String = "563", username: String = "", password: String = "") {
        self.host = host
        self.port = port
        self.username = username
        self.password = password
    }

    var title: String {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? host : label
    }

    func connection() throws -> NNTPServer {
        guard let port = UInt16(port), port > 0 else {
            throw RelayError.message("Enter a valid NNTP port.")
        }
        return try NNTPServer(host: host, port: port, username: username, password: password)
    }
}

struct UsenetSettings: Codable {
    static let storageKey = "directUsenetSettings"
    var servers: [UsenetServerProfile] = []
    var categoryFolders: [String: URL] = [:]
    var standardCategories = DirectCategory.builtIn
    var customCategories: [DirectCategory] = []
    var hiddenCategories: Set<String> = []
    var categoryFavorites: [String] = []
    var categoryRules: [CategoryRecognition.Rule] = []
    var categoryMappings: [String: String] = ["series": "series", "movies": "movies", "games": "games"]
    var queuePaused = false
    var resumeAfterQueuePause: UUID?
    var automaticallyCategorizes = true
    var allowsCorrectedReleases = true
    var addsDownloadsPaused = false
    var asksAboutMultipleFollowUpNZBs = true
    var keepsNFOFiles = false
    var trashesImportedNZBs = false
    var archiveExtractionMode: ArchiveExtractionMode = .sevenZip
    var directUnpackLimit = 3
    /// Line speed in MB/s as entered by the user; 0 means not set.
    var lineSpeed = 0.0
    var speedLimitPercent = 100
    var speedSchedule = SpeedSchedule()
    var keepsMacAwake = true
    /// Tried in this order if an archive needs a password that neither the job nor its NZB provides.
    var archivePasswords: [String] = []
    var onlyPostProcessesVerifiedJobs = true
    var verifiesPAR2DuringDownload = false
    var alwaysDownloadsPAR2 = false
    var checksAvailabilityBeforeDownload = false
    var extensionFilter = DownloadExtensionFilter()
    var replacesFolderDots = false
    var sorting = DownloadSorting()
    var indexers = DirectIndexerSettings()
    var rssFeeds: [RSSFeed] = []

    var categories: [DirectCategory] { standardCategories + customCategories }
    var visibleCategories: [DirectCategory] {
        let visible = categories.filter { !hiddenCategories.contains($0.id) }
        return categoryFavorites.compactMap { id in visible.first { $0.id == id } }
            + visible.filter { !categoryFavorites.contains($0.id) }
    }

    var visibleFavorites: [String] {
        categoryFavorites.filter { id in !hiddenCategories.contains(id) && categories.contains { $0.id == id } }
    }

    func folder(for category: DirectCategory) -> URL {
        categoryFolders[category.id] ?? destination.appendingPathComponent(category.name, isDirectory: true)
    }

    func folder(for category: CategoryRecognition.Kind) -> URL {
        standardCategories.first(where: { $0.id == category.rawValue }).map { folder(for: $0) } ?? destination
    }

    func displayCategory(for job: DirectDownloadJob) -> String? {
        categories.first(where: { $0.id == job.category })?.title
            ?? job.categoryName ?? job.category.flatMap(CategoryRecognition.Kind.init(rawValue:))?.title
    }

    func suggestedCategory(for title: String) -> String? {
        var recognition = CategoryRecognition()
        recognition.rules = categoryRules
        for kind in CategoryRecognition.Kind.allCases { recognition[kind] = categoryMappings[kind.rawValue] }
        return recognition.suggestion(for: title, availableCategories: visibleCategories.map(\.id))
    }
    static let defaultDestination = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NZBPort Downloader", isDirectory: true)
    var destination = UsenetSettings.defaultDestination

    var customDestination: URL? {
        destination.standardizedFileURL == Self.defaultDestination.standardizedFileURL ? nil : destination
    }

    init() {}

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        destination = try values.decodeIfPresent(URL.self, forKey: .destination) ?? destination
        categoryFolders = try values.decodeIfPresent([String: URL].self, forKey: .categoryFolders) ?? [:]
        standardCategories = try values.decodeIfPresent([DirectCategory].self, forKey: .standardCategories) ?? standardCategories
        customCategories = try values.decodeIfPresent([DirectCategory].self, forKey: .customCategories) ?? []
        hiddenCategories = try values.decodeIfPresent(Set<String>.self, forKey: .hiddenCategories) ?? []
        categoryFavorites = try values.decodeIfPresent([String].self, forKey: .categoryFavorites) ?? []
        categoryRules = try values.decodeIfPresent([CategoryRecognition.Rule].self, forKey: .categoryRules) ?? []
        categoryMappings = try values.decodeIfPresent([String: String].self, forKey: .categoryMappings) ?? categoryMappings
        queuePaused = try values.decodeIfPresent(Bool.self, forKey: .queuePaused) ?? false
        resumeAfterQueuePause = try values.decodeIfPresent(UUID.self, forKey: .resumeAfterQueuePause)
        automaticallyCategorizes = try values.decodeIfPresent(Bool.self, forKey: .automaticallyCategorizes) ?? true
        allowsCorrectedReleases = try values.decodeIfPresent(Bool.self, forKey: .allowsCorrectedReleases) ?? true
        addsDownloadsPaused = try values.decodeIfPresent(Bool.self, forKey: .addsDownloadsPaused) ?? false
        asksAboutMultipleFollowUpNZBs = try values.decodeIfPresent(Bool.self, forKey: .asksAboutMultipleFollowUpNZBs) ?? true
        keepsNFOFiles = try values.decodeIfPresent(Bool.self, forKey: .keepsNFOFiles) ?? false
        trashesImportedNZBs = try values.decodeIfPresent(Bool.self, forKey: .trashesImportedNZBs) ?? false
        archiveExtractionMode = try values.decodeIfPresent(ArchiveExtractionMode.self, forKey: .archiveExtractionMode) ?? .sevenZip
        directUnpackLimit = max(1, try values.decodeIfPresent(Int.self, forKey: .directUnpackLimit) ?? directUnpackLimit)
        lineSpeed = max(0, try values.decodeIfPresent(Double.self, forKey: .lineSpeed) ?? 0)
        speedLimitPercent = min(max(try values.decodeIfPresent(Int.self, forKey: .speedLimitPercent) ?? 100, 10), 100)
        speedSchedule = try values.decodeIfPresent(SpeedSchedule.self, forKey: .speedSchedule) ?? .init()
        keepsMacAwake = try values.decodeIfPresent(Bool.self, forKey: .keepsMacAwake) ?? true
        archivePasswords = try values.decodeIfPresent([String].self, forKey: .archivePasswords) ?? []
        onlyPostProcessesVerifiedJobs = try values.decodeIfPresent(Bool.self, forKey: .onlyPostProcessesVerifiedJobs) ?? true
        verifiesPAR2DuringDownload = try values.decodeIfPresent(Bool.self, forKey: .verifiesPAR2DuringDownload) ?? false
        alwaysDownloadsPAR2 = try values.decodeIfPresent(Bool.self, forKey: .alwaysDownloadsPAR2) ?? false
        checksAvailabilityBeforeDownload = try values.decodeIfPresent(Bool.self, forKey: .checksAvailabilityBeforeDownload) ?? false
        extensionFilter = try values.decodeIfPresent(DownloadExtensionFilter.self, forKey: .extensionFilter) ?? .init()
        replacesFolderDots = try values.decodeIfPresent(Bool.self, forKey: .replacesFolderDots) ?? false
        sorting = try values.decodeIfPresent(DownloadSorting.self, forKey: .sorting) ?? .init()
        indexers = try values.decodeIfPresent(DirectIndexerSettings.self, forKey: .indexers) ?? .init()
        rssFeeds = try values.decodeIfPresent([RSSFeed].self, forKey: .rssFeeds) ?? []
        if let profiles = try values.decodeIfPresent([UsenetServerProfile].self, forKey: .servers) {
            servers = profiles
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            let host = try legacy.decodeIfPresent(String.self, forKey: .host) ?? ""
            if !host.isEmpty {
                servers = [UsenetServerProfile(host: host,
                    port: try legacy.decodeIfPresent(String.self, forKey: .port) ?? "563",
                    username: try legacy.decodeIfPresent(String.self, forKey: .username) ?? "",
                    password: try legacy.decodeIfPresent(String.self, forKey: .password) ?? "")]
            }
        }
    }

    private enum CodingKeys: String, CodingKey { case servers, destination, categoryFolders, automaticallyCategorizes, allowsCorrectedReleases, addsDownloadsPaused, keepsNFOFiles, trashesImportedNZBs, archiveExtractionMode, onlyPostProcessesVerifiedJobs, alwaysDownloadsPAR2, checksAvailabilityBeforeDownload, extensionFilter, replacesFolderDots, sorting, indexers, rssFeeds
        case verifiesPAR2DuringDownload, directUnpackLimit, lineSpeed, speedLimitPercent, speedSchedule, keepsMacAwake, archivePasswords
        case standardCategories, customCategories, hiddenCategories, categoryFavorites, categoryRules, categoryMappings, queuePaused, resumeAfterQueuePause, asksAboutMultipleFollowUpNZBs }
    private enum LegacyKeys: String, CodingKey { case host, port, username, password }
}


extension CategoryRecognition.Kind {
    var folderName: String {
        switch self {
        case .series: "Serien"
        case .movies: "Filme"
        case .games: "Spiele"
        case .misc: "Sonstiges"
        }
    }

    var title: String {
        switch self {
        case .series: L("Serien")
        case .movies: L("Filme")
        case .games: L("Spiele")
        case .misc: L("Sonstiges")
        }
    }
}

struct DirectIndexerSettings: Codable, Equatable {
    var preferences = IndexerPreferences()
    var apiKeys: [String: String] = [:]
    var easynewsUsername = ""
    var easynewsPassword = ""
    var parallelDirectSearch = false

    private enum CodingKeys: String, CodingKey {
        case preferences, apiKeys, easynewsUsername, easynewsPassword, parallelDirectSearch
    }

    private enum LegacyCodingKeys: String, CodingKey { case directSearchEnabled }

    init() {}

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        preferences = try values.decodeIfPresent(IndexerPreferences.self, forKey: .preferences) ?? .init()
        apiKeys = try values.decodeIfPresent([String: String].self, forKey: .apiKeys) ?? [:]
        easynewsUsername = try values.decodeIfPresent(String.self, forKey: .easynewsUsername) ?? ""
        easynewsPassword = try values.decodeIfPresent(String.self, forKey: .easynewsPassword) ?? ""
        parallelDirectSearch = try values.decodeIfPresent(Bool.self, forKey: .parallelDirectSearch) ?? false
        let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
        if let enabled = try legacy.decodeIfPresent(Bool.self, forKey: .directSearchEnabled) {
            preferences.setEnabled(enabled, for: .directSearch)
        }
    }

    static func needsAPIKey(_ indexer: IndexerPreferences.Indexer) -> Bool {
        NewznabClient.Service.allCases.contains { $0.indexer == indexer }
    }

    func hasCredentials(for indexer: IndexerPreferences.Indexer) -> Bool {
        if indexer == .easynews {
            return !easynewsUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !easynewsPassword.isEmpty
        }
        return !Self.needsAPIKey(indexer)
            || !apiKeys[indexer.rawValue, default: ""].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    mutating func configureForOnboarding(_ selected: Set<IndexerPreferences.Indexer>,
                                         keepingSavedCredentials saved: Self) {
        for indexer in preferences.order where indexer != .directSearch {
            preferences.setEnabled(selected.contains(indexer), for: indexer)
            if !selected.contains(indexer) {
                apiKeys[indexer.rawValue] = saved.apiKeys[indexer.rawValue]
            }
        }
        if !selected.contains(.easynews) {
            easynewsUsername = saved.easynewsUsername
            easynewsPassword = saved.easynewsPassword
        }
    }

    /// NZB behind a keyless website link of an indexer with a saved key, otherwise nil. A pasted link
    /// is not a search, so indexers switched off for searching count too.
    func fetchWebLink(_ url: URL) async throws -> NZBFile? {
        for service in NewznabClient.Service.allCases {
            guard let key = apiKeys[service.indexer.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty else { continue }
            if let file = try await NewznabClient(apiKey: key, service: service).fetchWebLink(url) { return file }
        }
        return nil
    }

    func resolver(directSearch: NZBResolver.DirectSearch?) -> NZBResolver {
        let clients = NewznabClient.Service.allCases.compactMap { service -> NewznabClient? in
            guard let key = apiKeys[service.indexer.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty else { return nil }
            return NewznabClient(apiKey: key, service: service)
        }
        let easynews = EasynewsClient(username: easynewsUsername.trimmingCharacters(in: .whitespacesAndNewlines),
                                      password: easynewsPassword)
        return NZBResolver(newznabClients: clients, preferences: preferences, easynews: easynews,
                           directSearch: directSearch)
    }
}
