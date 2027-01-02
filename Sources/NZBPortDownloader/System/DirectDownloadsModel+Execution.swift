import AppKit
import CryptoKit
import Observation
import os
import DownloaderCore
import UniformTypeIdentifiers

@MainActor
extension DirectDownloadsModel {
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

    /// The visible queue. Finished jobs stay in `jobs` but are not listed.
    var pendingJobs: [DirectDownloadJob] { jobs.filter { $0.state != .finished } }

    /// Jobs with the same priority start in this order.
    func moveJob(_ id: UUID, by offset: Int) {
        let pending = pendingJobs
        guard canUseQueue, let position = pending.firstIndex(where: { $0.id == id }),
              pending.indices.contains(position + offset),
              let from = jobs.firstIndex(where: { $0.id == id }),
              let to = jobs.firstIndex(where: { $0.id == pending[position + offset].id }) else { return }
        var next = jobs
        next.swapAt(from, to)
        do { try persist(next) } catch { notice = Notice(error: error) }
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
        if lowSpaceJobs.remove(id) != nil { ignoresLowSpace.insert(id) }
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
        chooseDirectory(startingAt: job.destination) { [weak self] url in
            self?.changeDestination(of: job.id, to: url)
        }
    }

    func changeDestination(of id: UUID, _ change: (inout DirectDownloadJob) -> Void) -> Bool {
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

    func currentServerBatch() throws -> (servers: [DirectDownloadEngine.ServerPool], budget: DownloadConnectionBudget) {
        if let serverBatch { return serverBatch }
        let servers = try settings.servers.filter(\.enabled).map { profile in
            let id = profile.id
            return DirectDownloadEngine.ServerPool(server: try profile.connection(), connections: profile.connections,
                                                   isReserve: profile.isReserve) { [usageRecorder] bytes in
                usageRecorder.add(bytes, server: id)
            }
        }
        guard !servers.isEmpty else { throw RelayError.message("Enable at least one Usenet server.") }
        return (servers, DownloadConnectionBudget(serverLimits: servers.map(\.connections)))
    }

    func start(_ id: UUID) {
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
                job.needsArchivePassword = nil
                try save(job)
            }
            serverBatch = batch
            runningOrder.append(id)
            transfers[id] = Transfer()
            updateSleepPrevention()
            let checksSpace = ignoresLowSpace.remove(id) == nil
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
                    if checksSpace { try await waitForDiskSpace(for: job) }
                    // The job ahead may have finished while this one waited for space.
                    let isLookahead = isLookahead && activeJob != id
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
                                mayStartDirectUnpack: { await self.reserveDirectUnpackSlot(for: id) },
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
                    let canDeliverEarly = engine.canDeliverPreparedRAR(job, preparedRAR: preparedRAR, unrar: unrar)
                    if shouldWaitForProcessingTurn(for: id, canDeliverPreparedRAR: canDeliverEarly) {
                        transfers[id]?.isWaitingForProcessing = true
                        await waitForProcessingTurn(id)
                    }
                    try Task.checkCancellation()
                    transfers[id]?.isWaitingForProcessing = false
                    transfers[id]?.processingPhase = .preparing
                    await allowLookahead(after: id, generation: generation, budget: batch.budget)
                    try Task.checkCancellation()
                    let result = try await engine.finish(job, using: helpers.appendingPathComponent("7zz"),
                                                         unrar: unrar, preparedRAR: preparedRAR,
                                                         otherPasswords: settings.archivePasswords, keepNFO: settings.keepsNFOFiles,
                                                         par2: par2, extensionFilter: settings.extensionFilter,
                                                         replacesFolderDots: settings.replacesFolderDots, sorting: settings.sorting,
                                                         destinationGate: destinationPublicationGate) { phase in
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
                } catch let error as InsufficientDiskSpace {
                    guard !Task.isCancelled else { return }
                    lowSpaceJobs.insert(id)
                    job.error = error.localizedDescription
                    job.startsAutomatically = false
                    do { try save(job) } catch { notice = Notice(error: error) }
                } catch {
                    guard !Task.isCancelled else { return }
                    notice = Notice(error: error)
                    job.needsArchivePassword = error is ArchivePasswordRequired ? true : nil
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

    func allowLookahead(after id: UUID, generation: UInt64, budget: DownloadConnectionBudget) async {
        guard activeJob == id, transfers[id]?.isPausing == false, !canStartLookahead else { return }
        if generation != 0 { await budget.promoteLookahead(generation: generation) }
        guard activeJob == id, transfers[id]?.isPausing == false else { return }
        canStartLookahead = true
        startNextAutomaticJob()
    }

    func endTransfer(_ id: UUID) {
        if activeJob == id { canStartLookahead = false }
        if let state = jobs.first(where: { $0.id == id })?.state, state == .finished || state == .failed { endedInRun += 1 }
        runningOrder.removeAll { $0 == id }
        transfers[id] = nil
        tasks[id] = nil
        if let activeJob {
            processingWaiters.removeValue(forKey: activeJob)?.resume()
        } else if activeDirectSearches == 0 {
            serverBatch = nil
        }
        startNextAutomaticJob()
        if transfers.isEmpty { endedInRun = 0 }
        saveServerUsage()
        updateSleepPrevention()
    }

    /// Keeps the Mac, not the display, awake while downloads run.
    func updateSleepPrevention() {
        let isNeeded = settings.keepsMacAwake && !transfers.isEmpty
        if isNeeded, sleepAssertion == nil {
            sleepAssertion = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled,
                                                                   reason: "Usenet downloads are running")
        } else if !isNeeded, let assertion = sleepAssertion {
            ProcessInfo.processInfo.endActivity(assertion)
            sleepAssertion = nil
        }
    }

    private func waitForDiskSpace(for job: DirectDownloadJob) async throws {
        while true {
            let isNext = activeJob == job.id
            let shortage = await Task.detached(priority: .userInitiated) { [store, diskSpaceShortage] in
                diskSpaceShortage(store, job)
            }.value
            try Task.checkCancellation()
            guard let shortage else { return }
            // The job ahead frees its raw files when it is done, so only then is the result final.
            if isNext { throw shortage }
            try await Task.sleep(for: .seconds(2))
        }
    }

    /// An empty password removes the entered one. A failed job continues with the new password.
    @discardableResult
    func setArchivePassword(_ password: String, for id: UUID) -> Bool {
        guard password.rangeOfCharacter(from: .controlCharacters) == nil,
              var job = jobs.first(where: { $0.id == id }), canChangeDestination(of: job) else { return false }
        job.archivePassword = password.isEmpty ? nil : password
        do { try save(job) } catch {
            notice = Notice(error: error)
            return false
        }
        if job.state == .failed, !password.isEmpty { requestStart(id) }
        return true
    }

    func waitForProcessingTurn(_ id: UUID) async {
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

}
