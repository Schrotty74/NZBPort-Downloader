import AppKit
import CryptoKit
import Observation
import os
import DownloaderCore
import UniformTypeIdentifiers

@MainActor @Observable
final class DirectDownloadsModel {
    static let identifier = "io.github.Schrotty74.NZBPortDownloader"

    var settings: UsenetSettings
    var jobs: [DirectDownloadJob] = []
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

    var transfers: [UUID: Transfer] = [:]
    var followNZBOptions: [UUID: [DirectDownloadEngine.FollowNZBOption]] = [:]
    var runningOrder: [UUID] = []
    var activeJob: UUID? { runningOrder.first }
    /// Jobs that ended since the queue last became idle.
    var endedInRun = 0
    /// Share of the running queue that is done, or nil while nothing runs. Every job counts the same.
    var queueProgress: Double? {
        guard !transfers.isEmpty else { return nil }
        let waiting = jobs.count { $0.state == .queued && $0.startsAutomatically == true && transfers[$0.id] == nil }
        let running = transfers.values.reduce(0.0) {
            $0 + ($1.totalSegments > 0 ? Double($1.presentSegments) / Double($1.totalSegments) : 0)
        }
        return (Double(endedInRun) + running) / Double(endedInRun + transfers.count + waiting)
    }
    /// Received bytes per server since its counter was last reset.
    var serverUsage: [UUID: Int64] = [:]
    @ObservationIgnored let usageRecorder = ServerUsageRecorder()
    @ObservationIgnored var speedScheduleTask: Task<Void, Never>?
    var removingJob: UUID?
    var downloadBytesPerSecond: Int64? {
        let speeds = transfers.values.compactMap(\.speed)
        return speeds.isEmpty ? nil : speeds.reduce(0, +)
    }
    var canUseQueue = true
    var isResetting = false
    var notice: Notice?
    var showsOnboarding = false
    var settingsPage: DownloaderPanel?
    static let onboardingKey = "hasFinishedInitialSetup"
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

    var duplicateImport: DuplicateImport?
    var duplicateIntake: DirectIntake? { duplicateImport?.intake }
    @ObservationIgnored var watchedImports: Set<String> = []
    @ObservationIgnored var recentIntakes: [SHA256.Digest: Date] = [:]
    var pendingIntakes: [DirectIntake] = []
    var currentIntake: DirectIntake?
    var chosenPriority = DirectDownloadJob.Priority.normal
    var handlerRegistered = false
    @ObservationIgnored var onInteractionRequired: (() -> Void)?
    @ObservationIgnored var onTerminalJob: ((DirectDownloadJob) -> Void)?
    @ObservationIgnored var completedReleaseTitles: () -> [String] = { [] }
    @ObservationIgnored var onSettingsChanged: (() -> Void)?
    var resolvingLink = false
    var importingDirectNZB = false
    var canCancelDirectSearch = false
    var directSearchProgresses: [Int: NNTPDirectSearch.Progress] = [:]
    @ObservationIgnored var linkTask: Task<Void, Never>?
    @ObservationIgnored var downloadNZB: @Sendable (URL) async throws -> NZBFile = { try await NZBFile.download(from: $0) }
    @ObservationIgnored var trashFile = WatchedNZBSource.systemTrash
    @ObservationIgnored let resolveLink: (@Sendable (NZBLink) async throws -> NZBFile)?

    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let store: DirectDownloadStore
    @ObservationIgnored var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var directUnpackSlots: Set<UUID> = []
    @ObservationIgnored let destinationPublicationGate = DestinationPublicationGate()
    @ObservationIgnored var processingWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    @ObservationIgnored var serverBatch: (servers: [DirectDownloadEngine.ServerPool], budget: DownloadConnectionBudget)?
    @ObservationIgnored var activeDirectSearches = 0
    @ObservationIgnored var canStartLookahead = false
    @ObservationIgnored var sleepAssertion: (any NSObjectProtocol)?
    /// Jobs that were stopped for lack of space; resuming one of them by hand skips the check.
    @ObservationIgnored var lowSpaceJobs: Set<UUID> = []
    @ObservationIgnored var ignoresLowSpace: Set<UUID> = []
    @ObservationIgnored var diskSpaceShortage: @Sendable (DirectDownloadStore, DirectDownloadJob) -> InsufficientDiskSpace? = {
        try? $0.diskSpaceShortage(for: $1)
    }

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
        serverUsage = Self.savedServerUsage(in: defaults)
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
        applySpeedLimit()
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


    @discardableResult
    func changeSettings(_ change: (inout UsenetSettings) -> Void) -> Bool {
        guard !isResetting else { return false }
        var next = settings
        change(&next)
        do {
            defaults.set(try JSONEncoder().encode(next), forKey: UsenetSettings.storageKey)
            settings = next
            applySpeedLimit()
            updateSleepPrevention()
            notice = nil
            onSettingsChanged?()
            return true
        } catch {
            notice = Notice(error: error)
            return false
        }
    }


    func chooseDirectory(startingAt initial: URL, onSelect: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = initial
        panel.begin { result in
            if result == .OK, let url = panel.url { onSelect(url) }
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
                return L("Dateien werden geprüft …")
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


    func persist(_ next: [DirectDownloadJob], watchedImportKey: String? = nil) throws {
        guard !isResetting else { throw RelayError.message("A full app reset is in progress.") }
        var receipts = watchedImports
        if let watchedImportKey { receipts.insert(watchedImportKey) }
        try store.saveQueue(next, watchedImports: receipts)
        watchedImports = receipts
        jobs = next
    }

    func save(_ job: DirectDownloadJob) throws {
        try persist(jobs.map { $0.id == job.id ? job : $0 })
    }

    func reserveDirectUnpackSlot(for id: UUID) -> Bool {
        guard transfers[id]?.isPausing == false,
              directUnpackSlots.count < settings.directUnpackLimit else { return false }
        return directUnpackSlots.insert(id).inserted
    }

    func shouldWaitForProcessingTurn(for id: UUID, canDeliverPreparedRAR: Bool) -> Bool {
        activeJob != id && !canDeliverPreparedRAR
    }

    func updateDirectUnpack(_ active: Bool, for id: UUID) {
        if !active { directUnpackSlots.remove(id) }
        transfers[id]?.isDirectUnpacking = active
    }

    func updateProcessingPhase(_ phase: DirectDownloadEngine.ProcessingPhase?, for id: UUID) {
        transfers[id]?.processingPhase = phase
    }

    func updateProgress(id: UUID, completed: Int, total: Int, bytes: Int64,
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

    func measureTransfer(for id: UUID, fileActivity: DirectDownloadEngine.FileActivity) async {
        // Average over the last five seconds; articles finish in bursts.
        var samples = [(bytes: Int64(0), time: ProcessInfo.processInfo.systemUptime)]
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(1)) }
            catch { return }
            guard !Task.isCancelled, let transfer = transfers[id] else { return }
            collectServerUsage()
            let now = ProcessInfo.processInfo.systemUptime
            let bytes = transfer.downloadedBytes
            let files = fileActivity.snapshot
            if files != transfer.files { transfers[id]?.files = files }
            samples.append((bytes, now))
            if samples.count > 6 { samples.removeFirst() }
            if let first = samples.first, transfer.totalSegments > 0, transfer.completedSegments < transfer.totalSegments {
                transfers[id]?.speed = Int64(Double(bytes - first.bytes) / (now - first.time))
            }
        }
    }
}
