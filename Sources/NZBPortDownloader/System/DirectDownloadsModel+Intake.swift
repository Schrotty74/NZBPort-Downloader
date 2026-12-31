import AppKit
import CryptoKit
import Observation
import os
import DownloaderCore
import UniformTypeIdentifiers

@MainActor
extension DirectDownloadsModel {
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
            let file = try await fetchLink(url)
            try Task.checkCancellation()
            guard canUseQueue else { return false }
            return queueIntake(DirectIntake(source: .file(file), background: false))
        } catch {
            if !Task.isCancelled { reportIntakeError(error, background: false) }
            return false
        }
    }

    /// A pasted web link: with the saved key if it is a keyless indexer link, otherwise as given.
    func fetchLink(_ url: URL) async throws -> NZBFile {
        if let file = try await settings.indexers.fetchWebLink(url) { return file }
        return try await downloadNZB(url)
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
    func queueIntake(_ intake: DirectIntake) -> Bool {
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

    func processNextIntake() {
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

    func beginIntake(_ intake: DirectIntake) {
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

    func reportIntakeError(_ error: Error, background: Bool) {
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

    // shortcut: parses on the main actor, once per finished job; move off-main if large NZBs stall the UI.
    func declaredSize(for id: UUID) -> Int64? {
        guard let files = try? DirectNZB(data: store.manifestData(for: id)).files else { return nil }
        let sizes = files.compactMap(\.declaredBytes)
        return sizes.count == files.count ? sizes.reduce(0, +) : nil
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
        if cancellable {
            canCancelDirectSearch = true
            directSearchProgresses = [:]
        }
        defer {
            if cancellable {
                canCancelDirectSearch = false
                directSearchProgresses = [:]
            }
            activeDirectSearches -= 1
            if activeJob == nil, activeDirectSearches == 0 { serverBatch = nil }
        }
        let onProgress: (@Sendable (NNTPDirectSearch.Progress) -> Void)?
        if cancellable {
            onProgress = { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self, self.canCancelDirectSearch else { return }
                    self.directSearchProgresses[progress.serverIndex] = progress
                }
            }
        } else {
            onProgress = nil
        }
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/nntp-direct-search")
        return try await NNTPDirectSearch.find(link, servers: batch.servers, budget: batch.budget,
                                               helper: helper,
                                               parallelServers: settings.indexers.parallelDirectSearch,
                                               onProgress: onProgress)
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
                    do { _ = try await Task.detached { [trashFile] in try source.moveToTrash(ifUnchanged: bytes, using: trashFile) }.value }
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

    /// Loads a download from the history again. A failed job that is still in the queue continues instead.
    func downloadAgain(_ entry: DownloadHistoryEntry, nzb: Data?) -> Bool {
        guard canUseQueue else { return false }
        if jobs.contains(where: { $0.id == entry.id && $0.state != .finished }) {
            requestStart(entry.id)
            return true
        }
        guard let nzb, let original = entry.job else { return false }
        var job = DirectDownloadJob(title: original.title, destination: original.destination)
        job.category = original.category
        job.categoryName = original.categoryName
        job.mediaKind = original.mediaKind
        job.usesExactDestination = original.usesExactDestination
        job.searchTitle = original.searchTitle
        job.searchProvider = original.searchProvider
        job.searchHeader = original.searchHeader
        job.searchGroups = original.searchGroups
        job.priority = original.priority
        job.processingMode = original.processingMode
        job.archivePassword = original.archivePassword
        job.downloadDestination = settings.destination
        job.usesDownloadWorkspace = true
        job.usesDirectWrite = true
        job.startsAutomatically = !settings.addsDownloadsPaused
        if settings.addsDownloadsPaused { job.state = .paused }
        do {
            try store.saveManifest(nzb, for: job)
            try persist(jobs + [job])
        } catch {
            try? store.clearCache(for: job.id)
            notice = Notice(error: error)
            return false
        }
        startNextAutomaticJob()
        return true
    }

    func enqueue(_ file: NZBFile, destination: URL, category: DirectCategory?,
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

}
