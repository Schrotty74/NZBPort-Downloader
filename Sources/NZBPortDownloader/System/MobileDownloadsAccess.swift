import Foundation
import Network
import Observation
import DownloaderCore
import SystemConfiguration

@MainActor @Observable
final class MobileDownloadsAccess {
    struct Address: Hashable {
        let url: String
        let interfaceName: String
    }

    struct Configuration: Codable, Equatable, Sendable {
        let enabled: Bool
        let port: UInt16
        let accessCode: String

        var isValid: Bool {
            guard port >= 1024 else { return false }
            if accessCode.isEmpty { return !enabled }
            return accessCode.utf8.count == 32 && accessCode.utf8.allSatisfy {
                (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
            }
        }
    }

    static let defaultPort: UInt16 = 8765
    private static let portKey = "mobileDownloadsPort"
    private static let enabledKey = "mobileDownloadsEnabled"
    private static let codeKey = "mobileDownloadsAccessCode"

    private(set) var enabled: Bool
    private(set) var code: String
    private(set) var port: UInt16
    private(set) var ready = false
    private(set) var error: String?
    private(set) var addresses: [Address] = []
    var configuration: Configuration {
        Configuration(enabled: enabled, port: port, accessCode: code)
    }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var server: LocalHTTPServer?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pendingStop: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Self.enabledKey)
        code = defaults.string(forKey: Self.codeKey) ?? ""
        let savedPort = defaults.integer(forKey: Self.portKey)
        port = savedPort >= 1024 ? (UInt16(exactly: savedPort) ?? Self.defaultPort) : Self.defaultPort
    }

    func startIfEnabled(downloads: DirectDownloadsModel) {
        if enabled, server == nil { begin(downloads: downloads) }
    }

    func restoreConfiguration(_ restored: Configuration?, downloads: DirectDownloadsModel) {
        guard let restored, restored != configuration else { return }
        stop()
        enabled = restored.enabled
        port = restored.port
        code = restored.accessCode
        defaults.set(enabled, forKey: Self.enabledKey)
        defaults.set(Int(port), forKey: Self.portKey)
        defaults.set(code, forKey: Self.codeKey)
        startIfEnabled(downloads: downloads)
    }

    func setEnabled(_ value: Bool, port newPort: UInt16? = nil, downloads: DirectDownloadsModel) {
        guard enabled != value else { return }
        if value, let newPort, newPort >= 1024 {
            port = newPort
            defaults.set(Int(newPort), forKey: Self.portKey)
        }
        enabled = value
        defaults.set(value, forKey: Self.enabledKey)
        if value {
            begin(downloads: downloads)
        } else {
            stop()
        }
    }

    private func begin(downloads: DirectDownloadsModel) {
        if code.isEmpty {
            code = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
            defaults.set(code, forKey: Self.codeKey)
        }
        generation += 1
        let run = generation
        error = nil
        do {
            let server = try LocalHTTPServer(port: port, code: code, onState: { [weak self] state, _ in
                Task { @MainActor in
                    guard let self, self.generation == run else { return }
                    switch state {
                    case .ready:
                        self.ready = true
                        self.error = nil
                        self.refreshAddresses()
                    case .failed, .waiting:
                        self.ready = false
                        self.error = L("Handy-Zugriff konnte nicht gestartet werden. Wähle bei Bedarf einen anderen Port.")
                    default:
                        self.ready = false
                    }
                }
            }, onRequest: { [weak downloads] request in
                guard let downloads else { return .message(.unavailable, "NZBPort Downloader is unavailable.") }
                return await MobileDownloadsAPI.handle(request, downloads: downloads)
            })
            self.server = server
            let lastStop = pendingStop
            Task {
                await lastStop?.value
                await server.start()
            }
        } catch {
            self.error = L("Handy-Zugriff konnte nicht gestartet werden. Wähle bei Bedarf einen anderen Port.")
        }
    }

    func stop() {
        generation += 1
        ready = false
        error = nil
        addresses = []
        if let server {
            self.server = nil
            let lastStop = pendingStop
            pendingStop = Task {
                await lastStop?.value
                await server.stop()
            }
        }
    }

    func refreshAddresses() {
        guard ready else { return }
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let interfaces else { return }
        defer { freeifaddrs(interfaces) }
        var interfaceNames: [String: String] = [:]
        for interface in (SCNetworkInterfaceCopyAll() as NSArray as? [SCNetworkInterface]) ?? [] {
            guard let name = SCNetworkInterfaceGetBSDName(interface).map({ $0 as String }) else { continue }
            let type = SCNetworkInterfaceGetInterfaceType(interface)
            if type == kSCNetworkInterfaceTypeIEEE80211 {
                interfaceNames[name] = L("WLAN")
            } else if type == kSCNetworkInterfaceTypeEthernet {
                interfaceNames[name] = "Ethernet"
            } else {
                interfaceNames[name] = SCNetworkInterfaceGetLocalizedDisplayName(interface).map { $0 as String }
            }
        }
        var found: Set<Address> = []
        for entry in sequence(first: interfaces, next: { $0.pointee.ifa_next }) {
            let interface = entry.pointee
            guard let address = interface.ifa_addr, address.pointee.sa_family == AF_INET,
                  interface.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  interface.ifa_flags & UInt32(IFF_LOOPBACK | IFF_POINTOPOINT) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                                     nil, 0, NI_NUMERICHOST)
            if status == 0 {
                let name = String(cString: interface.ifa_name)
                let ip = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                found.insert(Address(url: "http://\(ip):\(port)", interfaceName: interfaceNames[name] ?? name))
            }
        }
        addresses = found.sorted { ($0.interfaceName, $0.url) < ($1.interfaceName, $1.url) }
    }
}

@MainActor
enum MobileDownloadsAPI {
    private struct Queue: Encodable {
        let jobs: [Row]
        let categories: [Category]
        let queuePaused: Bool
        let asksAboutMultipleFollowUpNZBs: Bool
        /// Nil while no line speed is set on the Mac.
        let speedPercent: Int?
        let speedScheduleEnd: String?
    }

    private struct Row: Encodable {
        let id: UUID
        let title: String
        let status: String
        let progress: Double?
        let categoryID: String?
        let categoryName: String?
        let hasCustomDestination: Bool
        let canChangeCategory: Bool
        let processingMode: DirectDownloadJob.ProcessingMode
        let canChangeProcessing: Bool
        let canPause: Bool
        let canResume: Bool
        let canRemove: Bool
        let followUpNZBs: [FollowUpNZB]?
    }

    private struct FollowUpNZB: Encodable {
        let id: UUID
        let name: String
    }

    private struct TitleInput: Decodable {
        let title: String
    }

    private struct ProcessingChoice: Decodable {
        let mode: DirectDownloadJob.ProcessingMode
    }

    private struct FollowUpChoice: Decodable {
        let selection: String
    }

    private struct SpeedInput: Decodable {
        let percent: Int
    }

    private struct FollowUpPreference: Decodable {
        let ask: Bool
    }

    private struct Category: Encodable {
        let id: String
        let title: String
    }

    private struct LinkInput: Decodable {
        let link: String
        let category: String?
        let allowDuplicate: Bool?
    }

    private struct CategoryInput: Decodable {
        let category: String
    }

    static func handle(_ request: LocalHTTPRequest, downloads: DirectDownloadsModel) async -> LocalHTTPResponse {
        guard var url = URLComponents(string: request.target) else {
            return .message(.badRequest, L("Ungültige Anfrage."))
        }
        // URLSearchParams sends spaces as plus signs, while a literal plus is percent-encoded.
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        switch (request.method, url.path) {
        case ("GET", "/"):
            guard let page = MobileDownloadPage.data else {
                return .message(.unavailable, L("Die Weboberfläche konnte nicht geladen werden."))
            }
            return LocalHTTPResponse(status: .ok, contentType: "text/html; charset=utf-8", body: page)
        case ("GET", LocalHTTPServer.websiteIconPath), ("GET", LocalHTTPServer.appleTouchIconPath):
            return iconResponse(MobileDownloadPage.icon, type: "image/png")
        case ("GET", LocalHTTPServer.faviconPath):
            return iconResponse(MobileDownloadPage.favicon, type: "image/x-icon")
        case ("GET", "/shortcut"):
            guard let shortcut = MobileDownloadPage.shortcut else {
                return .message(.notFound, L("Die Kurzbefehldatei ist nicht verfügbar."))
            }
            return LocalHTTPResponse(status: .ok, contentType: "application/octet-stream", body: shortcut,
                                     attachmentName: "NZBPort-Downloader.shortcut")
        case ("GET", "/api/state"):
            let rows = downloads.jobs.filter { $0.state != .finished }.map { row(for: $0, downloads: downloads) }
            let categories = downloads.settings.visibleCategories.map { Category(id: $0.id, title: $0.title) }
            return .json(.ok, Queue(jobs: rows, categories: categories, queuePaused: downloads.settings.queuePaused,
                                    asksAboutMultipleFollowUpNZBs: downloads.settings.asksAboutMultipleFollowUpNZBs,
                                    speedPercent: downloads.settings.lineSpeed > 0 ? downloads.settings.activeSpeedPercent() : nil,
                                    speedScheduleEnd: downloads.speedScheduleEnd))
        case ("POST", "/api/jobs"):
            return await importJob(request, query: url.queryItems ?? [], downloads: downloads)
        case ("POST", "/api/queue/pause"), ("POST", "/api/queue/resume"):
            let paused = url.path.hasSuffix("/pause")
            downloads.setQueuePaused(paused)
            guard downloads.settings.queuePaused == paused else {
                return .message(.internalError, L("Die Warteschlange konnte nicht geändert werden."))
            }
            return .message(.ok, paused ? L("Warteschlange pausiert") : L("Warteschlange fortgesetzt"))
        case ("POST", "/api/queue/speed"):
            guard request.body.count <= 1024,
                  let input = try? JSONDecoder().decode(SpeedInput.self, from: request.body),
                  UsenetSettings.speedSteps.contains(input.percent) else {
                return .message(.badRequest, L("Ungültige Anfrage."))
            }
            guard downloads.setActiveSpeedPercent(input.percent) else {
                return .message(.conflict, L("Trage zuerst am Mac die Leitungsgeschwindigkeit ein."))
            }
            return .message(.ok, L("Einstellung gespeichert."))
        case ("POST", "/api/queue/follow-up-preference"):
            guard request.body.count <= 1024,
                  let input = try? JSONDecoder().decode(FollowUpPreference.self, from: request.body) else {
                return .message(.badRequest, L("Ungültige Anfrage."))
            }
            guard downloads.setSetting(\.asksAboutMultipleFollowUpNZBs, to: input.ask) else {
                return .message(.internalError, L("Die Einstellung konnte nicht gespeichert werden."))
            }
            return .message(.ok, L("Einstellung gespeichert."))
        case ("POST", let path) where path.hasPrefix("/api/jobs/"):
            return await changeJob(path, request: request, downloads: downloads)
        default:
            return .message(.notFound, L("Die angeforderte Seite existiert nicht."))
        }
    }

    private static func iconResponse(_ icon: Data?, type: String) -> LocalHTTPResponse {
        guard let icon else { return .message(.notFound, L("Die angeforderte Seite existiert nicht.")) }
        return LocalHTTPResponse(status: .ok, contentType: type, body: icon, cacheControl: "public, max-age=3600")
    }

    private static func row(for job: DirectDownloadJob, downloads: DirectDownloadsModel) -> Row {
        let transfer = downloads.transfers[job.id]
        let progress = transfer.flatMap {
            $0.totalSegments > 0 && $0.processingPhase == nil
                ? Double($0.presentSegments) / Double($0.totalSegments) : nil
        }
        let scheduled = job.state == .queued && job.startsAutomatically == true
        let followUps = downloads.followNZBOptions[job.id]
        let canEdit = downloads.canChangeDestination(of: job)
        return Row(id: job.id, title: job.title, status: downloads.status(for: job), progress: progress,
                   categoryID: job.category,
                   categoryName: downloads.settings.displayCategory(for: job),
                   hasCustomDestination: job.usesExactDestination == true,
                   canChangeCategory: canEdit,
                   processingMode: job.effectiveProcessingMode,
                   canChangeProcessing: canEdit,
                   canPause: downloads.removingJob != job.id && (transfer.map { !$0.isPausing } ?? scheduled),
                   canResume: downloads.removingJob == nil && transfer == nil && !scheduled && followUps == nil,
                   canRemove: downloads.canRemoveDownload(job),
                   followUpNZBs: downloads.removingJob == nil ? followUps?.map { .init(id: $0.id, name: $0.name) } : nil)
    }

    private static func changeJob(_ path: String, request: LocalHTTPRequest,
                                  downloads: DirectDownloadsModel) async -> LocalHTTPResponse {
        let parts = path.split(separator: "/")
        guard parts.count == 4, let id = UUID(uuidString: String(parts[2])),
              let job = downloads.jobs.first(where: { $0.id == id && $0.state != .finished }) else {
            return .message(.notFound, L("Der Auftrag ist nicht mehr in der Warteschlange."))
        }
        let row = row(for: job, downloads: downloads)
        switch parts[3] {
        case "pause" where row.canPause:
            if downloads.transfers[id] != nil {
                downloads.pause(id)
            } else {
                downloads.pauseScheduledDownload(id)
                guard downloads.jobs.first(where: { $0.id == id })?.state == .paused else {
                    return .message(.internalError, L("Der Auftrag konnte nicht geändert werden."))
                }
            }
        case "resume" where row.canResume:
            downloads.requestStart(id)
            let current = downloads.jobs.first { $0.id == id }
            guard downloads.transfers[id] != nil || (current?.state == .queued && current?.startsAutomatically == true) else {
                return .message(.internalError, L("Der Auftrag konnte nicht geändert werden."))
            }
        case "category" where row.canChangeCategory:
            return changeCategory(of: id, body: request.body, downloads: downloads)
        case "title" where row.canChangeCategory:
            guard request.body.count <= 4096,
                  let input = try? JSONDecoder().decode(TitleInput.self, from: request.body),
                  DirectDownloadJob.validatedTitle(input.title) != nil else {
                return .message(.badRequest, L("Gib einen gültigen Auftragsnamen ein."))
            }
            guard downloads.renameDownload(id, to: input.title) else {
                return .message(.internalError, L("Der Auftrag konnte nicht geändert werden."))
            }
        case "processing" where row.canChangeProcessing:
            guard request.body.count <= 1024,
                  let input = try? JSONDecoder().decode(ProcessingChoice.self, from: request.body) else {
                return .message(.badRequest, L("Ungültige Anfrage."))
            }
            if input.mode != job.effectiveProcessingMode {
                downloads.setProcessingMode(input.mode, for: id)
                guard downloads.jobs.first(where: { $0.id == id })?.effectiveProcessingMode == input.mode else {
                    return .message(.internalError, L("Der Auftrag konnte nicht geändert werden."))
                }
            }
        case "follow-up" where row.followUpNZBs != nil:
            guard request.body.count <= 1024,
                  let input = try? JSONDecoder().decode(FollowUpChoice.self, from: request.body) else {
                return .message(.badRequest, L("Ungültige Anfrage."))
            }
            let optionID = UUID(uuidString: input.selection)
            guard input.selection == "all" || row.followUpNZBs?.contains(where: { $0.id == optionID }) == true else {
                return .message(.unprocessable, L("Die gewählte Folge-NZB ist nicht verfügbar."))
            }
            guard await downloads.chooseFollowNZBs(for: id, optionID: optionID) else {
                return .message(.conflict, L("Der Auftrag konnte nicht geändert werden."))
            }
            return .message(.ok, L("Auftrag geändert."))
        case "remove" where row.canRemove:
            guard await downloads.removeDownload(id) else {
                return .message(.conflict, L("Der Auftrag konnte nicht entfernt werden."))
            }
            return .message(.ok, L("Auftrag entfernt."))
        case "pause", "resume", "category", "title", "processing", "follow-up", "remove":
            return .message(.conflict, L("Der Auftrag lässt sich momentan nicht ändern."))
        default:
            return .message(.notFound, L("Die angeforderte Seite existiert nicht."))
        }
        return .message(.ok, L("Auftrag geändert."))
    }

    private static func changeCategory(of id: UUID, body: Data, downloads: DirectDownloadsModel) -> LocalHTTPResponse {
        guard body.count <= 1024, let input = try? JSONDecoder().decode(CategoryInput.self, from: body) else {
            return .message(.badRequest, L("Wähle eine Kategorie auf der Weboberfläche."))
        }
        let category = downloads.settings.visibleCategories.first { $0.id == input.category }
        guard input.category == "default" || category != nil else {
            return .message(.unprocessable, L("Die gewählte Kategorie ist nicht verfügbar."))
        }
        guard downloads.changeDestination(of: id, to: category) else {
            return .message(.internalError, L("Der Auftrag konnte nicht geändert werden."))
        }
        return .message(.ok, L("Auftrag geändert."))
    }

    private static func importJob(_ request: LocalHTTPRequest, query: [URLQueryItem],
                                  downloads: DirectDownloadsModel) async -> LocalHTTPResponse {
        let contentType = request.headers["content-type"]?.split(separator: ";").first?
            .trimmingCharacters(in: .whitespaces).lowercased()
        let source: DirectIntake.Source
        let category: String?
        let isPostDetails: Bool
        let allowDuplicate: Bool
        switch contentType {
        case "application/json":
            guard request.body.count <= 16_384, let input = try? JSONDecoder().decode(LinkInput.self, from: request.body) else {
                return .message(.unprocessable, L("Füge einen NZBlnk oder Usenet-Angaben mit Header und Gruppe ein."))
            }
            let text = input.link.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: text), url.scheme?.lowercased() == "https", url.host() != nil {
                do { source = .file(try await downloads.fetchLink(url)) }
                catch { return .message(.unprocessable, error.localizedDescription) }
                isPostDetails = false
            } else {
                let link = try? NZBLink(input.link)
                guard let parsed = link ?? (try? NZBLink(postDetails: input.link)) else {
                    return .message(.unprocessable, L("Füge einen NZBlnk oder Usenet-Angaben mit Header und Gruppe ein."))
                }
                source = .link(parsed)
                isPostDetails = link == nil
            }
            category = input.category
            allowDuplicate = input.allowDuplicate == true
        case "application/octet-stream", "application/x-nzb", "application/xml", "text/xml":
            isPostDetails = false
            allowDuplicate = query.contains { $0.name == "allowDuplicate" && $0.value == "true" }
            guard let filename = query.first(where: { $0.name == "filename" })?.value,
                  filename.utf8.count <= 255 else {
                return .message(.badRequest, L("Wähle eine NZB-Datei."))
            }
            let data = request.body
            do {
                let file = try await Task.detached {
                    try NZBFile(directDownloadData: data, filename: filename)
                }.value
                source = .file(file)
                category = query.first { $0.name == "category" }?.value
            } catch {
                return .message(.unprocessable, L("Die NZB-Datei ist ungültig."))
            }
        default:
            return .message(.unsupported, L("Sende einen NZBlnk oder eine NZB-Datei."))
        }

        do {
            try await downloads.importFromMobile(source, categoryID: category,
                                                 isPostDetails: isPostDetails, allowDuplicate: allowDuplicate)
            return .message(.created, isPostDetails ? L("Auftrag pausiert hinzugefügt.") : L("Auftrag hinzugefügt."))
        } catch DirectDownloadsModel.MobileImportProblem.categoryRequired {
            return .message(.unprocessable, L("Wähle eine Kategorie auf der Weboberfläche."))
        } catch DirectDownloadsModel.MobileImportProblem.invalidCategory {
            return .message(.unprocessable, L("Die gewählte Kategorie ist nicht verfügbar."))
        } catch DirectDownloadsModel.MobileImportProblem.duplicate(let reason) {
            return .json(.conflict, ["code": "duplicateImport", "message": reason.message])
        } catch DirectDownloadsModel.MobileImportProblem.busy {
            return .message(.conflict, L("Schließe zuerst den laufenden Import ab."))
        } catch DirectDownloadsModel.MobileImportProblem.unavailable {
            return .message(.unavailable, L("Die Warteschlange ist nicht verfügbar."))
        } catch {
            return .message(.unprocessable, L("Der Auftrag konnte nicht importiert werden."))
        }
    }
}
