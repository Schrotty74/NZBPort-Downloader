import AppKit
import CryptoKit
import Observation
import os
import DownloaderCore
import UniformTypeIdentifiers

@MainActor @Observable
final class DirectDownloadsModel {
    static let identifier = "io.github.Schrotty74.NZBPortDownloader"

    private(set) var settings: UsenetSettings
    private(set) var jobs: [DirectDownloadJob] = []
    struct Transfer {
        var completedSegments = 0
        var pendingCacheChecks = 0
        var totalSegments = 0
        var downloadedBytes: Int64 = 0
        var speed: Int64?
        var cachedSegments = 0
        var lastProgressUpdate = 0.0
        var files: [Int: DirectDownloadEngine.FileActivity.FileProgress] = [:]
        var isPausing = false
        var isWaitingForProcessing = false
        var isLookingForAlternativeNZB = false
        var manifestRevision = 0
        var isDirectUnpacking = false
        var processingPhase: DirectDownloadEngine.ProcessingPhase?
        var presentSegments: Int { min(totalSegments, completedSegments + pendingCacheChecks) }
    }

    private(set) var transfers: [UUID: Transfer] = [:]
    private(set) var followNZBOptions: [UUID: [DirectDownloadEngine.FollowNZBOption]] = [:]
    private var runningOrder: [UUID] = []
    var activeJob: UUID? { runningOrder.first }
    private(set) var removingJob: UUID?
    var downloadBytesPerSecond: Int64? {
        let speeds = transfers.values.compactMap(\.speed)
        return speeds.isEmpty ? nil : speeds.reduce(0, +)
    }
    private(set) var canUseQueue = true
    private(set) var isResetting = false
    var notice: Notice?
    var showsOnboarding = false
    var settingsPage: DownloaderPanel?
    private static let onboardingKey = "hasFinishedInitialSetup"
    var inspectedJob: DirectDownloadJob?
    var categorySelection: DirectIntake?
    struct DuplicateImport {
        let intake: DirectIntake
        let reason: ImportDuplicateReason
    }

    enum ImportDuplicateReason {
        case recent
        case mediaVariant(String)

        var heading: String {
            switch self {
            case .recent: L("Download bereits hinzugefügt")
            case .mediaVariant: L("Mögliches Duplikat")
            }
        }

        var message: String {
            switch self {
            case .recent: L("Dieser Download wurde vor Kurzem hinzugefügt.")
            case .mediaVariant(let title):
                L("Derselbe Film oder dieselbe Folge ist bereits als „\(title)“ vorhanden.")
            }
        }
    }

    private(set) var duplicateImport: DuplicateImport?
    var duplicateIntake: DirectIntake? { duplicateImport?.intake }
    @ObservationIgnored private var watchedImports: Set<String> = []
    @ObservationIgnored private var recentIntakes: [SHA256.Digest: Date] = [:]
    var pendingIntakes: [DirectIntake] = []
    private(set) var currentIntake: DirectIntake?
    var chosenPriority = DirectDownloadJob.Priority.normal
    private(set) var handlerRegistered = false
    @ObservationIgnored var onInteractionRequired: (() -> Void)?
    @ObservationIgnored var onTerminalJob: ((DirectDownloadJob) -> Void)?
    @ObservationIgnored var completedReleaseTitles: () -> [String] = { [] }
    @ObservationIgnored var onSettingsChanged: (() -> Void)?
    private(set) var resolvingLink = false
    private(set) var importingDirectNZB = false
    private(set) var canCancelDirectSearch = false
    @ObservationIgnored private(set) var linkTask: Task<Void, Never>?
    @ObservationIgnored var downloadNZB: @Sendable (URL) async throws -> NZBFile = { try await NZBFile.download(from: $0) }
    @ObservationIgnored private let resolveLink: (@Sendable (NZBLink) async throws -> NZBFile)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let store: DirectDownloadStore
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var processingWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    @ObservationIgnored private var serverBatch: (servers: [DirectDownloadEngine.ServerPool], budget: DownloadConnectionBudget)?
    @ObservationIgnored private var activeDirectSearches = 0
    @ObservationIgnored private var canStartLookahead = false

    init(defaults: UserDefaults = .standard, directory: URL? = nil,
         resolveLink: (@Sendable (NZBLink) async throws -> NZBFile)? = nil) {
        self.defaults = defaults
        self.resolveLink = resolveLink
        let root = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Self.identifier, isDirectory: true)
        store = DirectDownloadStore(root: root)
        let saved = defaults.data(forKey: UsenetSettings.storageKey).flatMap {
            try? JSONDecoder().decode(UsenetSettings.self, from: $0)
        }
        settings = saved ?? UsenetSettings()
        do {
            let state = try store.loadQueueState()
            jobs = state.jobs
            watchedImports = state.watchedImports
        }
        catch {
            canUseQueue = false
            notice = Notice(error: error)
        }
        if defaults.object(forKey: Self.onboardingKey) == nil {
            let existingInstallation = saved != nil || !jobs.isEmpty || !canUseQueue
                || defaults.object(forKey: "NZBPortDownloader.MainWindow") != nil
                || defaults.object(forKey: "NSWindow Frame NZBPortDownloader.MainWindow") != nil
            defaults.set(existingInstallation, forKey: Self.onboardingKey)
        }
        showsOnboarding = !hasCompletedOnboarding
    }

    var hasCompletedOnboarding: Bool { defaults.bool(forKey: Self.onboardingKey) }

    func restartOnboarding(resetCompletion: Bool = false) {
        if resetCompletion { defaults.set(false, forKey: Self.onboardingKey) }
        settingsPage = nil
        showsOnboarding = true
    }

    func finishOnboarding() {
        defaults.set(true, forKey: Self.onboardingKey)
        showsOnboarding = false
    }

    var hasServer: Bool { settings.servers.contains(where: \.enabled) }
    var estimatedRemainingBytes: Int64? {
        guard let activeJob, let transfer = transfers[activeJob] else { return nil }
        let fetched = transfer.completedSegments - transfer.cachedSegments
        let remaining = transfer.totalSegments - transfer.presentSegments
        guard fetched > 0, remaining > 0 else { return nil }
        return Int64(Double(transfer.downloadedBytes) / Double(fetched) * Double(remaining))
    }

    var estimatedRemainingSeconds: Double? {
        guard let activeJob, let remaining = estimatedRemainingBytes,
              let speed = transfers[activeJob]?.speed, speed > 0 else { return nil }
        return Double(remaining) / Double(speed)
    }

    func saveServer(_ profile: UsenetServerProfile) -> Bool {
        do {
            _ = try profile.connection()
            return changeSettings { settings in
                if let index = settings.servers.firstIndex(where: { $0.id == profile.id }) {
                    settings.servers[index] = profile
                } else {
                    settings.servers.append(profile)
                }
            }
        } catch {
            notice = Notice(error: error)
            return false
        }
    }

    func setEnabled(_ enabled: Bool, for id: UUID) {
        changeSettings { settings in
            if let index = settings.servers.firstIndex(where: { $0.id == id }) {
                settings.servers[index].enabled = enabled
            }
        }
    }

    func removeServer(_ id: UUID) {
        changeSettings { $0.servers.removeAll { $0.id == id } }
    }

    func moveServer(_ id: UUID, by offset: Int) {
        changeSettings { settings in
            guard let index = settings.servers.firstIndex(where: { $0.id == id }),
                  settings.servers.indices.contains(index + offset) else { return }
            settings.servers.swapAt(index, index + offset)
        }
    }

    @discardableResult
    private func changeSettings(_ change: (inout UsenetSettings) -> Void) -> Bool {
        guard !isResetting else { return false }
        var next = settings
        change(&next)
        do {
            defaults.set(try JSONEncoder().encode(next), forKey: UsenetSettings.storageKey)
            settings = next
            notice = nil
            onSettingsChanged?()
            return true
        } catch {
            notice = Notice(error: error)
            return false
        }
    }

    func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = settings.destination
        panel.begin { [weak self] result in
            if result == .OK, let url = panel.url {
                self?.changeSettings { $0.destination = url }
            }
        }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "nzb") ?? .xml]
        panel.allowsMultipleSelection = true
        panel.begin { [weak self] result in
            if result == .OK { self?.add(panel.urls) }
        }
    }

    var canApplySettings: Bool { !isResetting && activeJob == nil && !resolvingLink && !importingDirectNZB && removingJob == nil }

    func resetDownloadData() async -> Bool {
        guard canApplySettings else { return false }
        let wasAvailable = canUseQueue
        isResetting = true
        canUseQueue = false
        defer { isResetting = false }

        do {
            try await Task.detached { [store, jobs] in
                try await store.resetDownloadData(for: jobs)
            }.value
            jobs.removeAll()
            followNZBOptions.removeAll()
            pendingIntakes.removeAll()
            recentIntakes.removeAll()
            watchedImports.removeAll()
            categorySelection = nil
            duplicateImport = nil
            inspectedJob = nil
            chosenPriority = .normal
            notice = nil
            canUseQueue = true
            return true
        } catch {
            notice = Notice(error: error)
            canUseQueue = wasAvailable
            return false
        }
    }

    func applySettings(_ replacement: UsenetSettings) -> Bool {
        guard canApplySettings else {
            notice = Notice(text: "Halte den aktiven Download vor dem Wiederherstellen an.", isError: true)
            return false
        }
        return changeSettings { $0 = replacement }
    }

    func add(_ urls: [URL], background: Bool = false) {
        guard canUseQueue else { return }
        for url in urls {
            if url.scheme?.lowercased() == "nzblnk" {
                addLink(url.absoluteString, background: background)
            } else if url.isFileURL, url.pathExtension.lowercased() == "nzb" {
                do { queueIntake(DirectIntake(source: .file(try NZBFile(url: url)), background: background)) }
                catch { reportIntakeError(error, background: background) }
            }
        }
    }

    func addWatched(_ inputs: [WatchedNZBFile]) {
        guard canUseQueue else { return }
        for input in inputs {
            var digest = SHA256()
            digest.update(data: Data(input.source.url.standardizedFileURL.path.utf8))
            digest.update(data: Data([0]))
            digest.update(data: input.file.data)
            let key = digest.finalize().map { String(format: "%02x", $0) }.joined()
            guard !watchedImports.contains(key) else { continue }
            queueIntake(DirectIntake(source: .file(input.file), watchedSource: input.source,
                                     watchedImportKey: key, background: true))
        }
    }

    func pasteLink(background: Bool = false) {
        guard let text = NSPasteboard.general.string(forType: .string) else {
            notice = Notice(text: "In der Zwischenablage liegt kein Text.", isError: true)
            if background { onInteractionRequired?() }
            return
        }
        addClipboardText(text, background: background)
    }

    func addClipboardText(_ input: String, background: Bool = false) {
        guard canUseQueue else { return }
        if input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("nzblnk:") {
            addLink(input, background: background)
        } else {
            do {
                let link = try NZBLink(postDetails: input)
                queueIntake(DirectIntake(source: .link(link), background: background, isPostDetails: true))
            } catch { reportIntakeError(error, background: background) }
        }
    }

    func submitLinkDraft(_ draft: String) async -> Bool {
        let input = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canUseQueue, !importingDirectNZB, !input.isEmpty else { return false }
        if input.lowercased().hasPrefix("nzblnk:") { return addLink(input) }
        guard let url = URL(string: input), url.scheme?.lowercased() == "https", url.host() != nil else {
            reportIntakeError(RelayError.message("Enter an NZBlnk or a direct HTTPS link to an NZB file."), background: false)
            return false
        }
        importingDirectNZB = true
        defer { importingDirectNZB = false }
        do {
            let file = try await downloadNZB(url)
            try Task.checkCancellation()
            guard canUseQueue else { return false }
            return queueIntake(DirectIntake(source: .file(file), background: false))
        } catch {
            if !Task.isCancelled { reportIntakeError(error, background: false) }
            return false
        }
    }

    @discardableResult
    func addLink(_ input: String, background: Bool = false) -> Bool {
        guard canUseQueue else { return false }
        do {
            return queueIntake(DirectIntake(source: .link(try NZBLink(input)), background: background))
        } catch {
            reportIntakeError(error, background: background)
            return false
        }
    }

    @discardableResult
    private func queueIntake(_ intake: DirectIntake) -> Bool {
        let buffered = pendingIntakes + [categorySelection, currentIntake, duplicateIntake].compactMap { $0 }
        let bytes = buffered.reduce(0) { $0 + byteCount($1) }
        guard bytes + byteCount(intake) <= 64 * 1024 * 1024 else {
            reportIntakeError(RelayError.message("The pending NZB files exceed 64 MiB."), background: intake.background)
            return false
        }
        pendingIntakes.append(intake)
        notice = nil
        processNextIntake()
        return true
    }

    private func byteCount(_ intake: DirectIntake) -> Int {
        if case .file(let file) = intake.source { return file.data.count }
        return 0
    }

    func removePendingIntake(_ id: UUID) {
        pendingIntakes.removeAll { $0.id == id }
    }

    private func processNextIntake() {
        guard !resolvingLink, categorySelection == nil, duplicateIntake == nil, !pendingIntakes.isEmpty else { return }
        while let key = pendingIntakes.first?.watchedImportKey, watchedImports.contains(key) {
            pendingIntakes.removeFirst()
        }
        guard !pendingIntakes.isEmpty else { return }
        let intake = pendingIntakes.removeFirst()
        if let reason = duplicateReason(for: intake) {
            duplicateImport = DuplicateImport(intake: intake, reason: reason)
            if intake.background { onInteractionRequired?() }
        } else {
            beginIntake(intake)
        }
    }

    private func duplicateReason(for intake: DirectIntake) -> ImportDuplicateReason? {
        recentIntakes = recentIntakes.filter { Date().timeIntervalSince($0.value) < 600 }
        if recentIntakes[intake.fingerprint] != nil { return .recent }
        guard let identity = MediaReleaseIdentity(title: intake.title) else { return nil }

        let allowsFirstCorrection = settings.allowsCorrectedReleases && MediaReleaseIdentity.isCorrection(intake.title)
        func matches(_ title: String) -> Bool {
            MediaReleaseIdentity(title: title) == identity
                && (!allowsFirstCorrection || MediaReleaseIdentity.isCorrection(title))
        }

        for job in jobs.reversed() where job.state != .failed && job.state != .finished {
            if let original = job.searchTitle, matches(original) { return .mediaVariant(original) }
            if matches(job.title) { return .mediaVariant(job.title) }
        }
        return completedReleaseTitles().first(where: matches).map(ImportDuplicateReason.mediaVariant)
    }

    func resolveDuplicate(_ intake: DirectIntake, add: Bool) {
        guard duplicateIntake?.id == intake.id else { return }
        duplicateImport = nil
        if add { beginIntake(intake) } else { processNextIntake() }
    }

    private func beginIntake(_ intake: DirectIntake) {
        chosenPriority = .normal
        if let category = suggestedDestination(for: intake) {
            resolve(intake, category: category)
        } else if settings.visibleCategories.isEmpty || intake.isPostDetails {
            resolve(intake, category: nil)
        } else {
            categorySelection = intake
            if intake.background { onInteractionRequired?() }
        }
    }

    private func suggestedDestination(for intake: DirectIntake) -> DirectCategory? {
        guard settings.automaticallyCategorizes, let suggestion = settings.suggestedCategory(for: intake.title) else { return nil }
        return settings.visibleCategories.first { $0.id == suggestion }
    }

    func selectCategory(_ category: DirectCategory, for intake: DirectIntake) {
        guard categorySelection?.id == intake.id, settings.visibleCategories.contains(category) else { return }
        categorySelection = nil
        resolve(intake, category: category)
    }

    func selectCategory(_ kind: CategoryRecognition.Kind, for intake: DirectIntake) {
        guard let category = settings.visibleCategories.first(where: { $0.id == kind.rawValue }) else { return }
        selectCategory(category, for: intake)
    }

    func selectStandardFolder(for intake: DirectIntake) {
        guard categorySelection?.id == intake.id else { return }
        categorySelection = nil
        resolve(intake, category: nil)
    }

    func cancelCategorySelection() {
        categorySelection = nil
        processNextIntake()
    }

    private func reportIntakeError(_ error: Error, background: Bool) {
        notice = Notice(error: error)
        if background { onInteractionRequired?() }
    }

    func refreshHandlerRegistration() {
        let handler = URL(string: "nzblnk:?h=registration-check").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
        handlerRegistered = handler?.resolvingSymlinksInPath().path == Bundle.main.bundleURL.resolvingSymlinksInPath().path
    }

    func saveNZB(for job: DirectDownloadJob) {
        do { chooseNZBExport(data: try store.manifestData(for: job.id), title: job.title) }
        catch { notice = Notice(error: error) }
    }

    func downloadManifest(for id: UUID) async throws -> DirectNZB {
        try await Task.detached(priority: .userInitiated) { [store] in
            try DirectNZB(data: store.manifestData(for: id))
        }.value
    }

    func saveNZB(for intake: DirectIntake) {
        Task {
            do {
                let file = try await nzb(for: intake)
                chooseNZBExport(data: file.data, title: file.title)
            } catch { reportIntakeError(error, background: false) }
        }
    }

    private func chooseNZBExport(data: Data, title: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "nzb") ?? .xml]
        panel.nameFieldStringValue = NZBExport.filename(title: title)
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic) }
            catch { self?.notice = Notice(error: error) }
        }
    }

    func saveIndexers(_ indexers: DirectIndexerSettings) -> Bool {
        changeSettings { $0.indexers = indexers }
    }

    func setAllowsCorrectedReleases(_ enabled: Bool) {
        changeSettings { $0.allowsCorrectedReleases = enabled }
    }

    func setAddsDownloadsPaused(_ paused: Bool) {
        changeSettings { $0.addsDownloadsPaused = paused }
    }

    @discardableResult
    func setAsksAboutMultipleFollowUpNZBs(_ value: Bool) -> Bool {
        changeSettings { $0.asksAboutMultipleFollowUpNZBs = value }
    }

    func setTrashesImportedNZBs(_ value: Bool) {
        changeSettings { $0.trashesImportedNZBs = value }
    }

    func setKeepsNFOFiles(_ value: Bool) {
        changeSettings { $0.keepsNFOFiles = value }
    }

    func setSorting(_ sorting: DownloadSorting) -> Bool {
        guard sorting.isValid else { return false }
        return changeSettings { $0.sorting = sorting }
    }

    func setReplacesFolderDots(_ value: Bool) {
        changeSettings { $0.replacesFolderDots = value }
    }

    func setExtensionFilter(_ filter: DownloadExtensionFilter) -> Bool {
        guard filter.isValid else { return false }
        return changeSettings { $0.extensionFilter = filter }
    }

    func setChecksAvailabilityBeforeDownload(_ enabled: Bool) {
        changeSettings { $0.checksAvailabilityBeforeDownload = enabled }
    }

    func setOnlyPostProcessesVerifiedJobs(_ enabled: Bool) {
        changeSettings { $0.onlyPostProcessesVerifiedJobs = enabled }
    }

    func setVerifiesPAR2DuringDownload(_ enabled: Bool) {
        changeSettings { $0.verifiesPAR2DuringDownload = enabled }
    }

    func setAlwaysDownloadsPAR2(_ enabled: Bool) {
        changeSettings { $0.alwaysDownloadsPAR2 = enabled }
    }

    func setArchiveExtractionMode(_ mode: ArchiveExtractionMode) {
        changeSettings { $0.archiveExtractionMode = mode }
    }

    func setAutomaticCategories(_ value: Bool) {
        changeSettings { $0.automaticallyCategorizes = value }
    }

    func setCategoryMapping(_ category: String, for kind: CategoryRecognition.Kind) {
        changeSettings { $0.categoryMappings[kind.rawValue] = category.isEmpty ? nil : category }
    }

    func setCategoryRules(_ rules: [CategoryRecognition.Rule]) {
        changeSettings { $0.categoryRules = rules }
    }

    func setCategoryHidden(_ hidden: Bool, for id: String) {
        changeSettings {
            if hidden, $0.visibleCategories.count > 1 { $0.hiddenCategories.insert(id) }
            else if !hidden { $0.hiddenCategories.remove(id) }
        }
    }

    func toggleFavorite(_ id: String) {
        changeSettings {
            if $0.categoryFavorites.contains(id) { $0.categoryFavorites.removeAll { $0 == id } }
            else { $0.categoryFavorites.append(id) }
        }
    }

    func moveFavorite(_ id: String, by offset: Int) {
        changeSettings {
            guard let index = $0.categoryFavorites.firstIndex(of: id),
                  $0.categoryFavorites.indices.contains(index + offset) else { return }
            $0.categoryFavorites.swapAt(index, index + offset)
        }
    }

    func addCategory(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validateCategoryName(name) else { return false }
        return changeSettings { $0.customCategories.append(DirectCategory(id: UUID().uuidString, name: name)) }
    }

    @discardableResult
    func renameCategory(_ category: DirectCategory, to name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validateCategoryName(name, excluding: category.id) else { return false }
        return changeSettings {
            let renamed = DirectCategory(id: category.id, name: name)
            if let index = $0.standardCategories.firstIndex(where: { $0.id == category.id }) {
                $0.standardCategories[index] = renamed
            } else if let index = $0.customCategories.firstIndex(where: { $0.id == category.id }) {
                $0.customCategories[index] = renamed
            }
        }
    }

    private func validateCategoryName(_ name: String, excluding id: String? = nil) -> Bool {
        guard DirectCategory.validName(name), !settings.categories.contains(where: {
            $0.id != id && ($0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
                || $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame)
        }) else {
            notice = Notice(text: "Wähle einen eindeutigen Kategorienamen ohne Pfadzeichen.", isError: true)
            return false
        }
        return true
    }

    func removeCategory(_ category: DirectCategory) {
        changeSettings {
            $0.standardCategories.removeAll { $0.id == category.id }
            $0.customCategories.removeAll { $0.id == category.id }
            $0.categoryFolders[category.id] = nil
            $0.categoryFavorites.removeAll { $0 == category.id }
            $0.hiddenCategories.remove(category.id)
            $0.categoryMappings = $0.categoryMappings.filter { $0.value != category.id }
            for index in $0.categoryRules.indices where $0.categoryRules[index].category == category.id {
                $0.categoryRules[index].category = nil
            }
            $0.sorting.series.categories.remove(category.id)
            $0.sorting.movies.categories.remove(category.id)
            if $0.sorting.series.categories.isEmpty { $0.sorting.series.enabled = false }
            if $0.sorting.movies.categories.isEmpty { $0.sorting.movies.enabled = false }
        }
    }

    func setFolder(_ url: URL, for category: CategoryRecognition.Kind) {
        setFolder(url, for: DirectCategory(id: category.rawValue, name: category.folderName))
    }

    func setFolder(_ url: URL, for category: DirectCategory) {
        guard url.isFileURL, settings.categories.contains(where: { $0.id == category.id }) else { return }
        changeSettings { $0.categoryFolders[category.id] = url }
    }

    func chooseCategoryFolder(_ category: DirectCategory) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = settings.folder(for: category)
        panel.begin { [weak self] result in
            if result == .OK, let url = panel.url { self?.setFolder(url, for: category) }
        }
    }

    private func nzb(for intake: DirectIntake, cancellable: Bool = false) async throws -> NZBFile {
        switch intake.source {
        case .file(let file): return file
        case .link(let link):
            if let resolveLink { return try await resolveLink(link) }
            return try await settings.indexers.resolver { link in
                try await self.searchUsenet(link, cancellable: cancellable)
            }.fileForDirectDownload(link)
        }
    }

    private func searchUsenet(_ link: NZBLink, cancellable: Bool) async throws -> NZBFile {
        try NNTPDirectSearch.validateInput(link)
        let batch = try currentServerBatch()
        serverBatch = batch
        activeDirectSearches += 1
        if cancellable { canCancelDirectSearch = true }
        defer {
            if cancellable { canCancelDirectSearch = false }
            activeDirectSearches -= 1
            if activeJob == nil, activeDirectSearches == 0 { serverBatch = nil }
        }
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/nntp-direct-search")
        return try await NNTPDirectSearch.find(link, servers: batch.servers, budget: batch.budget, helper: helper)
    }

    func cancelDirectSearch() {
        if canCancelDirectSearch { linkTask?.cancel() }
    }

    private func resolve(_ intake: DirectIntake, category: DirectCategory?) {
        let destination = category.map { settings.folder(for: $0) } ?? settings.destination
        let paused = intake.isPostDetails || settings.addsDownloadsPaused
        let priority = chosenPriority
        currentIntake = intake
        resolvingLink = true
        linkTask = Task {
            defer {
                linkTask = nil
                resolvingLink = false
                currentIntake = nil
                processNextIntake()
            }
            do {
                let file = try await nzb(for: intake, cancellable: true)
                try Task.checkCancellation()
                try enqueue(file, destination: destination, category: category, priority: priority, paused: paused,
                            source: intake.source, watchedImportKey: intake.watchedImportKey)
                recentIntakes[intake.fingerprint] = Date()
                if let source = intake.watchedSource, settings.trashesImportedNZBs {
                    let bytes = file.data
                    do { _ = try await Task.detached { try source.moveToTrash(ifUnchanged: bytes) }.value }
                    catch { notice = Notice(error: error) }
                }
                if !paused { startNextAutomaticJob() }
            } catch {
                if !Task.isCancelled { reportIntakeError(error, background: intake.background) }
            }
        }
    }

    enum MobileImportProblem: Error {
        case unavailable, busy, categoryRequired, invalidCategory
        case duplicate(ImportDuplicateReason)
    }

    func importFromMobile(_ source: DirectIntake.Source, categoryID: String?,
                          isPostDetails: Bool = false, allowDuplicate: Bool = false) async throws {
        guard canUseQueue else { throw MobileImportProblem.unavailable }
        guard !resolvingLink, categorySelection == nil, duplicateIntake == nil else {
            throw MobileImportProblem.busy
        }
        let intake = DirectIntake(source: source, isPostDetails: isPostDetails)
        let category: DirectCategory?
        if categoryID == "default" {
            category = nil
        } else if let categoryID {
            guard let selected = settings.visibleCategories.first(where: { $0.id == categoryID }) else {
                throw MobileImportProblem.invalidCategory
            }
            category = selected
        } else if let selected = suggestedDestination(for: intake) {
            category = selected
        } else if settings.visibleCategories.isEmpty || intake.isPostDetails {
            category = nil
        } else {
            throw MobileImportProblem.categoryRequired
        }
        let fingerprint = intake.fingerprint
        if !allowDuplicate, let reason = duplicateReason(for: intake) {
            throw MobileImportProblem.duplicate(reason)
        }
        let destination = category.map { settings.folder(for: $0) } ?? settings.destination
        let paused = intake.isPostDetails || settings.addsDownloadsPaused
        currentIntake = intake
        resolvingLink = true
        defer {
            resolvingLink = false
            currentIntake = nil
            processNextIntake()
        }
        let file = try await nzb(for: intake)
        try Task.checkCancellation()
        try enqueue(file, destination: destination, category: category, priority: .normal, paused: paused, source: intake.source)
        recentIntakes[fingerprint] = Date()
        if !paused { startNextAutomaticJob() }
    }

    private func enqueue(_ file: NZBFile, destination: URL, category: DirectCategory?,
                         priority: DirectDownloadJob.Priority, paused: Bool, source: DirectIntake.Source,
                         watchedImportKey: String? = nil) throws {
        var job = DirectDownloadJob(title: file.title, destination: destination)
        if let category {
            job.category = category.id
            job.categoryName = category.customTitle
            if category.kind == nil { job.mediaKind = CategoryRecognition.Kind.detect(in: file.title).rawValue }
        }
        job.searchTitle = file.title
        job.searchProvider = file.searchProvider
        if case .link(let link) = source {
            job.searchHeader = link.header
            job.searchGroups = link.groups
        }
        job.priority = priority
        job.downloadDestination = settings.destination
        job.usesDownloadWorkspace = true
        job.usesDirectWrite = true
        job.startsAutomatically = !paused
        if paused { job.state = .paused }
        do {
            try store.saveManifest(file.data, for: job)
            try persist(jobs + [job], watchedImportKey: watchedImportKey)
        } catch {
            try? store.clearCache(for: job.id)
            throw error
        }
    }

    func status(for job: DirectDownloadJob) -> String {
        if removingJob == job.id { return L("Wird entfernt …") }
        if let transfer = transfers[job.id] {
            if transfer.isPausing { return L("Wird pausiert …") }
            if transfer.isWaitingForProcessing { return L("Wartet auf Nachbearbeitung") }
            if transfer.isLookingForAlternativeNZB { return L("Andere Suchdienste werden nach einer vollständigen NZB durchsucht …") }
            switch transfer.processingPhase {
            case .checkingAvailability: return L("Artikelverfügbarkeit wird geprüft …")
            case .preparing: return L("Dateien werden vorbereitet …")
            case .repairing: return L("PAR2-Dateien werden geprüft und zur Reparatur verwendet …")
            case .extracting: return L("Dateien werden entpackt …")
            case .checkingDestination: return L("Zielordner wird geprüft …")
            case .copyingToDestination: return L("Dateien werden in den Zielordner kopiert …")
            case nil: break
            }
            if transfer.totalSegments == 0 { return L("Download wird vorbereitet …") }
            if transfer.isDirectUnpacking, transfer.completedSegments == transfer.totalSegments {
                return L("Dateien werden entpackt …")
            }
            if transfer.completedSegments == transfer.totalSegments {
                return job.usesDirectWrite == true ? L("Dateien werden geprüft …") : L("Dateien werden zusammengesetzt …")
            }
            if transfer.presentSegments == transfer.totalSegments, transfer.pendingCacheChecks > 0 {
                return L("Gespeicherte Teile werden geprüft …")
            }
            var progress = L("\(transfer.presentSegments) von \(transfer.totalSegments) Teilen geladen")
            if let rate = transfer.speed {
                progress += " · " + ByteCountFormatter.string(fromByteCount: rate, countStyle: .decimal) + "/s"
            }
            if transfer.isDirectUnpacking { progress += " · " + L("Direct Unpack") }
            return progress
        }
        if followNZBOptions[job.id] != nil { return L("Folge-NZB am Mac auswählen") }
        switch job.state {
        case .queued: return L("Wartet")
        case .paused: return L("Pausiert")
        case .failed: return L("Download fehlgeschlagen")
        case .finished: return L("Fertig")
        }
    }

    func startNextAutomaticJob() {
        guard hasServer, removingJob == nil, !settings.queuePaused,
              !transfers.values.contains(where: \.isPausing),
              runningOrder.isEmpty || (runningOrder.count == 1 && canStartLookahead) else { return }
        if runningOrder.isEmpty, let resume = settings.resumeAfterQueuePause {
            guard changeSettings({ $0.resumeAfterQueuePause = nil }) else { return }
            if jobs.contains(where: { $0.id == resume && $0.state == .paused }) {
                start(resume)
                return
            }
        }
        let waiting = jobs.filter { transfers[$0.id] == nil && $0.state == .queued && $0.startsAutomatically == true }
        if let next = waiting.max(by: { $0.effectivePriority.rawValue < $1.effectivePriority.rawValue }) {
            start(next.id)
        }
    }

    func setQueuePaused(_ paused: Bool) {
        guard settings.queuePaused != paused else { return }
        guard changeSettings({
            $0.queuePaused = paused
            if paused {
                $0.resumeAfterQueuePause = runningOrder.first {
                    $0 != removingJob && transfers[$0]?.isPausing == false
                }
            }
        }) else { return }
        if paused {
            let lookahead = Set(runningOrder.filter {
                $0 != settings.resumeAfterQueuePause && $0 != removingJob && transfers[$0]?.isPausing == false
            })
            if !lookahead.isEmpty { _ = scheduleDownloads(lookahead) }
            for id in runningOrder { pause(id) }
        } else {
            startNextAutomaticJob()
        }
    }

    func setPriority(_ priority: DirectDownloadJob.Priority, for id: UUID) {
        guard var job = jobs.first(where: { $0.id == id }), job.state != .finished else { return }
        job.priority = priority
        do { try save(job) } catch { notice = Notice(error: error) }
    }

    func setProcessingMode(_ mode: DirectDownloadJob.ProcessingMode, for id: UUID) {
        guard var job = jobs.first(where: { $0.id == id }), canChangeDestination(of: job) else { return }
        job.processingMode = mode
        do { try save(job) } catch { notice = Notice(error: error) }
    }

    var hasPausedDownloads: Bool {
        jobs.contains { transfers[$0.id] == nil && $0.state == .paused && followNZBOptions[$0.id] == nil }
    }

    func requestStart(_ id: UUID) {
        guard transfers[id] == nil, removingJob == nil, followNZBOptions[id] == nil else { return }
        if hasServer, !settings.queuePaused, activeJob == nil,
           settings.resumeAfterQueuePause == nil,
           !jobs.contains(where: { $0.id != id && $0.state == .queued && $0.startsAutomatically == true }) {
            start(id)
        } else if scheduleDownloads([id]) {
            startNextAutomaticJob()
        }
    }

    func resumeAllDownloads() {
        guard removingJob == nil else { return }
        let ids = Set(jobs.filter {
            transfers[$0.id] == nil && $0.state == .paused && followNZBOptions[$0.id] == nil
        }.map(\.id))
        guard scheduleDownloads(ids) else { return }
        if settings.queuePaused { setQueuePaused(false) }
        else { startNextAutomaticJob() }
    }

    private func scheduleDownloads(_ ids: Set<UUID>) -> Bool {
        guard canUseQueue, !ids.isEmpty else { return false }
        let updated = jobs.map { job in
            guard ids.contains(job.id), job.id != removingJob, job.state != .finished else { return job }
            var queued = job
            queued.state = .queued
            queued.startsAutomatically = true
            queued.error = nil
            return queued
        }
        do { try persist(updated); return true }
        catch { notice = Notice(error: error); return false }
    }

    func pauseScheduledDownload(_ id: UUID) {
        guard transfers[id] == nil, id != removingJob, var job = jobs.first(where: { $0.id == id }),
              job.state == .queued else { return }
        job.state = .paused
        job.startsAutomatically = false
        do { try save(job) } catch { notice = Notice(error: error) }
    }

    func canChangeDestination(of job: DirectDownloadJob) -> Bool {
        canUseQueue && transfers[job.id] == nil && removingJob != job.id && job.state != .finished
    }

    @discardableResult
    func renameDownload(_ id: UUID, to input: String) -> Bool {
        guard let name = DirectDownloadJob.validatedTitle(input),
              var job = jobs.first(where: { $0.id == id }), canChangeDestination(of: job) else { return false }
        guard job.title != name else { return true }
        job.rename(to: name)
        if let category = job.category, CategoryRecognition.Kind(rawValue: category) == nil {
            job.mediaKind = CategoryRecognition.Kind.detect(in: name).rawValue
        }
        do {
            try save(job)
            if inspectedJob?.id == id { inspectedJob = job }
            return true
        } catch {
            notice = Notice(error: error)
            return false
        }
    }

    @discardableResult
    func changeDestination(of id: UUID, to category: DirectCategory?) -> Bool {
        changeDestination(of: id) { job in
            job.destination = category.map { settings.folder(for: $0) } ?? settings.destination
            job.usesExactDestination = nil
            job.category = category?.id
            job.categoryName = category?.customTitle
            job.mediaKind = category.flatMap {
                $0.kind == nil ? CategoryRecognition.Kind.detect(in: job.title).rawValue : nil
            }
        }
    }

    func changeDestination(of id: UUID, to folder: URL) {
        guard folder.isFileURL else { return }
        _ = changeDestination(of: id) { job in
            job.destination = folder
            job.usesExactDestination = true
        }
    }

    func chooseDestination(for job: DirectDownloadJob) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = job.destination
        panel.begin { [weak self] result in
            if result == .OK, let url = panel.url { self?.changeDestination(of: job.id, to: url) }
        }
    }

    private func changeDestination(of id: UUID, _ change: (inout DirectDownloadJob) -> Void) -> Bool {
        guard var job = jobs.first(where: { $0.id == id }), canChangeDestination(of: job) else {
            notice = Notice(text: "Halte den Download an, bevor du das Ziel änderst.", isError: true)
            return false
        }
        if job.downloadDestination == nil, job.legacyDownloadDestination == nil,
           FileManager.default.fileExists(atPath: job.downloadOutput.path) {
            job.legacyDownloadDestination = job.destination
        }
        change(&job)
        do {
            try save(job)
            return true
        } catch {
            notice = Notice(error: error)
            return false
        }
    }

    private func currentServerBatch() throws -> (servers: [DirectDownloadEngine.ServerPool], budget: DownloadConnectionBudget) {
        if let serverBatch { return serverBatch }
        let servers = try settings.servers.filter(\.enabled).map { profile in
            DirectDownloadEngine.ServerPool(server: try profile.connection(), connections: profile.connections)
        }
        guard !servers.isEmpty else { throw RelayError.message("Enable at least one Usenet server.") }
        return (servers, DownloadConnectionBudget(serverLimits: servers.map(\.connections)))
    }

    private func start(_ id: UUID) {
        guard canUseQueue, !settings.queuePaused, transfers[id] == nil, removingJob == nil, followNZBOptions[id] == nil,
              var job = jobs.first(where: { $0.id == id }), job.state != .finished else { return }
        let isLookahead = activeJob != nil
        do {
            let batch = try currentServerBatch()
            var needsSave = job.state != .paused || job.error != nil
            if job.downloadDestination == nil, !FileManager.default.fileExists(atPath: job.downloadOutput.path) {
                job.downloadDestination = settings.destination
                needsSave = true
            }
            // A paused job with unchanged settings is already safe to resume after a quit.
            if needsSave {
                job.state = .paused
                job.error = nil
                try save(job)
            }
            serverBatch = batch
            runningOrder.append(id)
            transfers[id] = Transfer()
            notice = nil
            let engine = DirectDownloadEngine(store: store)
            let fileActivity = DirectDownloadEngine.FileActivity()
            let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true)
            let extractionMode = settings.archiveExtractionMode
            let unrar = extractionMode.usesUnRAR ? helpers.appendingPathComponent("unrar") : nil
            let directUnrar = extractionMode.usesDirectUnpack ? unrar : nil
            let par2 = helpers.appendingPathComponent("par2")
            let report: DirectDownloadEngine.Progress = { [weak self] completed, total, bytes, restored, pendingCache in
                await self?.updateProgress(id: id, completed: completed, total: total, bytes: bytes,
                                           restored: restored, pendingCache: pendingCache)
            }
            tasks[id] = Task {
                defer { endTransfer(id) }
                do {
                    let generation = isLookahead ? await batch.budget.beginLookaheadGeneration() : 0
                    try Task.checkCancellation()
                    let preparedRAR: PreparedRARExtraction?
                    do {
                        let meter = Task { await measureTransfer(for: id, fileActivity: fileActivity) }
                        defer {
                            meter.cancel()
                            transfers[id]?.speed = nil
                            transfers[id]?.files = fileActivity.snapshot
                        }
                        let runningJob = job
                        let onlyVerified = settings.onlyPostProcessesVerifiedJobs
                        let verifiesPAR2DuringDownload = settings.verifiesPAR2DuringDownload
                        let alwaysDownloadsPAR2 = settings.alwaysDownloadsPAR2
                        let checksAvailability = settings.checksAvailabilityBeforeDownload
                        let run: @Sendable () async throws -> PreparedRARExtraction? = {
                            try await engine.runForProcessing(
                                runningJob, servers: batch.servers, budget: batch.budget, isLookahead: isLookahead,
                                lookaheadGeneration: generation, unrar: directUnrar, par2: par2,
                                alwaysDownloadsPAR2: alwaysDownloadsPAR2,
                                checksAvailabilityBeforeDownload: checksAvailability,
                                onlyPostProcessesVerifiedJobs: onlyVerified,
                                verifiesPAR2DuringDownload: verifiesPAR2DuringDownload,
                                onAvailabilityCheck: { checking in
                                    await self.updateProcessingPhase(checking ? .checkingAvailability : nil, for: id)
                                },
                                mayStartDirectUnpack: { await self.activeJob == id },
                                onDirectUnpackActivity: { active in await self.updateDirectUnpack(active, for: id) },
                                onConnectionReleased: {
                                    await self.allowLookahead(after: id, generation: generation, budget: batch.budget)
                                }, onRepair: {
                                    await self.updateProcessingPhase(.repairing, for: id)
                                }, fileActivity: fileActivity, progress: report
                            ).preparedRAR
                        }
                        do { preparedRAR = try await run() }
                        catch let error as IncompleteUsenetDownload {
                            preparedRAR = try await findAndDownloadAlternative(
                                for: runningJob, after: error, activity: fileActivity, run: run)
                        }
                    }
                    defer { preparedRAR?.discard() }
                    try Task.checkCancellation()
                    if activeJob != id {
                        transfers[id]?.isWaitingForProcessing = true
                        await waitForProcessingTurn(id)
                    }
                    try Task.checkCancellation()
                    transfers[id]?.isWaitingForProcessing = false
                    transfers[id]?.processingPhase = .preparing
                    await allowLookahead(after: id, generation: generation, budget: batch.budget)
                    try Task.checkCancellation()
                    let result = try await engine.finish(job, using: helpers.appendingPathComponent("7zz"),
                                                         unrar: unrar, preparedRAR: preparedRAR, keepNFO: settings.keepsNFOFiles,
                                                         par2: par2, extensionFilter: settings.extensionFilter,
                                                         replacesFolderDots: settings.replacesFolderDots, sorting: settings.sorting) { phase in
                        await self.updateProcessingPhase(phase, for: id)
                    }
                    let output: URL
                    switch result {
                    case .files(let folder):
                        output = folder
                    case .followNZB(let file):
                        try await continueDownload(job, with: file)
                        return
                    case .chooseFollowNZB(let options):
                        if settings.asksAboutMultipleFollowUpNZBs {
                            followNZBOptions[id] = options
                        } else {
                            try await continueDownload(job, with: options)
                        }
                        return
                    }
                    job.publishedOutput = output
                    job.state = .finished
                    job.completedAt = Date()
                    try save(job)
                    onTerminalJob?(job)
                    let finished = job
                    do {
                        try await Task.detached(priority: .utility) { [store] in
                            try? store.clearCache(for: id)
                            try store.removeRawFiles(for: finished)
                        }.value
                    } catch {
                        notice = Notice(text: "Die Dateien wurden abgelegt. Die Rohdownloads konnten nicht gelöscht werden. \(error.localizedDescription)", isError: true)
                    }
                } catch is CancellationError {
                    if !Task.isCancelled {
                        notice = Notice(text: "Download unterbrochen. Du kannst ihn fortsetzen.", isError: false)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    notice = Notice(error: error)
                    if job.state != .finished {
                        job.state = .failed
                        job.error = error.localizedDescription
                        job.completedAt = Date()
                        do {
                            try save(job)
                            onTerminalJob?(job)
                        } catch { notice = Notice(error: error) }
                    }
                }
            }
        } catch { notice = Notice(error: error) }
    }

    private func findAndDownloadAlternative(
        for job: DirectDownloadJob, after failure: IncompleteUsenetDownload,
        activity: DirectDownloadEngine.FileActivity, run: @escaping @Sendable () async throws -> PreparedRARExtraction?
    ) async throws -> PreparedRARExtraction? {
        showAlternativeSearch(for: job.id)
        defer { transfers[job.id]?.isLookingForAlternativeNZB = false }
        let lookup = try store.alternateSearchLink(for: job)
        let resolver = settings.indexers.resolver(directSearch: nil)
        let prepared = OSAllocatedUnfairLock<PreparedRARExtraction?>(initialState: nil)
        do {
            _ = try await resolver.fileForDirectDownload(lookup, excluding: job.searchProvider) { file in
                try await self.beginAlternative(file, for: job, activity: activity)
                do {
                    let result = try await run()
                    prepared.withLock { $0 = result }
                } catch let error as IncompleteUsenetDownload {
                    await self.showAlternativeSearch(for: job.id)
                    throw error
                }
            }
        } catch {
            prepared.withLock { $0 }?.discard()
            try Task.checkCancellation()
            let suffix = Localization.string("No complete alternative NZB could be obtained from the other search services.",
                                             table: "Errors")
            throw RelayError.message("\(failure.localizedDescription) \(suffix)")
        }
        return prepared.withLock { $0 }
    }

    private func showAlternativeSearch(for id: UUID) {
        transfers[id]?.processingPhase = nil
        transfers[id]?.isLookingForAlternativeNZB = true
    }

    private func beginAlternative(_ file: NZBFile, for job: DirectDownloadJob,
                                  activity: DirectDownloadEngine.FileActivity) throws {
        try Task.checkCancellation()
        try store.useAlternateManifest(file, for: job)
        let wasPausing = transfers[job.id]?.isPausing ?? false
        let revision = (transfers[job.id]?.manifestRevision ?? 0) + 1
        transfers[job.id] = Transfer(isPausing: wasPausing, manifestRevision: revision)
        activity.reset()
    }

    @discardableResult
    func chooseFollowNZBs(for id: UUID, optionID: UUID? = nil) async -> Bool {
        guard removingJob == nil, transfers[id] == nil,
              let job = jobs.first(where: { $0.id == id }),
              let options = followNZBOptions[id] else { return false }
        let selected = options.filter { optionID == nil || $0.id == optionID }
        guard !selected.isEmpty else { return false }
        do {
            try await continueDownload(job, with: selected)
            startNextAutomaticJob()
            return true
        } catch {
            notice = Notice(error: error)
            return false
        }
    }

    private func continueDownload(_ job: DirectDownloadJob, with options: [DirectDownloadEngine.FollowNZBOption]) async throws {
        let entries = options.map { option in
            let title = options.count == 1 ? job.title
                : String(option.name.dropLast(4)).replacingOccurrences(of: "/", with: " - ")
            return (file: option.file, title: title)
        }
        try await continueDownload(job, with: entries)
    }

    func continueDownload(_ job: DirectDownloadJob, with file: NZBFile) async throws {
        try await continueDownload(job, with: [(file: file, title: job.title)])
    }

    private func continueDownload(_ job: DirectDownloadJob, with entries: [(file: NZBFile, title: String)]) async throws {
        try Task.checkCancellation()
        guard let index = jobs.firstIndex(where: { $0.id == job.id }) else { return }
        let depth = job.followedNZBs ?? 0
        let wrapper = try store.manifestData(for: job.id)
        guard depth < 3, entries.allSatisfy({ $0.file.data != wrapper }) else {
            throw RelayError.message("The download repeatedly returned another NZB file.")
        }
        let nextJobs = entries.map { entry in
            var next = DirectDownloadJob(title: entry.title, destination: job.destination)
            next.category = job.category
            next.usesExactDestination = job.usesExactDestination
            next.categoryName = job.categoryName
            next.mediaKind = job.mediaKind
            next.priority = job.priority
            next.processingMode = job.processingMode
            next.searchTitle = entries.count == 1 ? job.searchTitle : entry.title
            next.downloadDestination = job.downloadDestination ?? settings.destination
            next.usesDownloadWorkspace = true
            next.usesDirectWrite = true
            next.startsAutomatically = true
            next.followedNZBs = depth + 1
            return next
        }
        do {
            for (entry, next) in zip(entries, nextJobs) {
                try store.saveManifest(entry.file.data, for: next)
            }
            var queue = jobs
            queue.replaceSubrange(index...index, with: nextJobs)
            try persist(queue)
        } catch {
            for next in nextJobs { try? store.clearCache(for: next.id) }
            throw error
        }
        followNZBOptions[job.id] = nil
        if inspectedJob?.id == job.id { inspectedJob = nextJobs.first }
        do { try await store.discardUnfinishedFiles(for: job) }
        catch { notice = Notice(error: error) }
    }

    func canRemoveDownload(_ job: DirectDownloadJob) -> Bool {
        canUseQueue && removingJob == nil && job.state != .finished
    }

    @discardableResult
    func removeDownload(_ id: UUID) async -> Bool {
        guard let requested = jobs.first(where: { $0.id == id }), canRemoveDownload(requested) else {
            return false
        }
        removingJob = id
        notice = nil
        let running = tasks[id]
        running?.cancel()
        defer {
            removingJob = nil
            startNextAutomaticJob()
        }
        await running?.value
        guard let job = jobs.first(where: { $0.id == id }), job.state != .finished else { return false }
        do {
            try await store.discardUnfinishedFiles(for: job)
            try persist(jobs.filter { $0.id != id })
            followNZBOptions[id] = nil
            return true
        } catch {
            notice = Notice(error: error)
            return false
        }
    }

    func pause(_ id: UUID) {
        guard let task = tasks[id], transfers[id]?.isPausing == false else { return }
        transfers[id]?.isPausing = true
        task.cancel()
    }

    private func allowLookahead(after id: UUID, generation: UInt64, budget: DownloadConnectionBudget) async {
        guard activeJob == id, transfers[id]?.isPausing == false, !canStartLookahead else { return }
        if generation != 0 { await budget.promoteLookahead(generation: generation) }
        guard activeJob == id, transfers[id]?.isPausing == false else { return }
        canStartLookahead = true
        startNextAutomaticJob()
    }

    private func endTransfer(_ id: UUID) {
        if activeJob == id { canStartLookahead = false }
        runningOrder.removeAll { $0 == id }
        transfers[id] = nil
        tasks[id] = nil
        if let activeJob {
            processingWaiters.removeValue(forKey: activeJob)?.resume()
        } else if activeDirectSearches == 0 {
            serverBatch = nil
        }
        startNextAutomaticJob()
    }

    private func waitForProcessingTurn(_ id: UUID) async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if activeJob == id || Task.isCancelled {
                    continuation.resume()
                } else {
                    processingWaiters[id] = continuation
                }
            }
        } onCancel: { [weak self] in
            Task { @MainActor in
                self?.processingWaiters.removeValue(forKey: id)?.resume()
            }
        }
    }

    private func persist(_ next: [DirectDownloadJob], watchedImportKey: String? = nil) throws {
        guard !isResetting else { throw RelayError.message("A full app reset is in progress.") }
        var receipts = watchedImports
        if let watchedImportKey { receipts.insert(watchedImportKey) }
        try store.saveQueue(next, watchedImports: receipts)
        watchedImports = receipts
        jobs = next
    }

    private func save(_ job: DirectDownloadJob) throws {
        try persist(jobs.map { $0.id == job.id ? job : $0 })
    }

    private func updateDirectUnpack(_ active: Bool, for id: UUID) {
        transfers[id]?.isDirectUnpacking = active
    }

    private func updateProcessingPhase(_ phase: DirectDownloadEngine.ProcessingPhase?, for id: UUID) {
        transfers[id]?.processingPhase = phase
    }

    private func updateProgress(id: UUID, completed: Int, total: Int, bytes: Int64,
                                restored: Int, pendingCache: Int) {
        guard var transfer = transfers[id] else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard completed == total || transfer.totalSegments == 0 || now - transfer.lastProgressUpdate >= 0.2 else { return }
        transfer.lastProgressUpdate = now
        transfer.cachedSegments = max(transfer.cachedSegments, restored)
        transfer.completedSegments = max(transfer.completedSegments, completed)
        transfer.pendingCacheChecks = transfer.totalSegments == 0 ? pendingCache : min(transfer.pendingCacheChecks, pendingCache)
        transfer.totalSegments = total
        transfer.downloadedBytes = max(transfer.downloadedBytes, bytes)
        transfers[id] = transfer
    }

    private func measureTransfer(for id: UUID, fileActivity: DirectDownloadEngine.FileActivity) async {
        var previousBytes: Int64 = 0
        var previousTime = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(1)) }
            catch { return }
            guard !Task.isCancelled, let transfer = transfers[id] else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let bytes = transfer.downloadedBytes
            let files = fileActivity.snapshot
            if files != transfer.files { transfers[id]?.files = files }
            if bytes >= previousBytes, transfer.totalSegments > 0, transfer.completedSegments < transfer.totalSegments {
                transfers[id]?.speed = Int64(Double(bytes - previousBytes) / (now - previousTime))
            }
            previousBytes = bytes
            previousTime = now
        }
    }
}
