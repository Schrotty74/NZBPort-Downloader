import AppKit
import Foundation
import Observation
import SwiftUI
import UserNotifications
import DownloaderCore

struct DownloadHistoryEntry: Codable, Identifiable, Sendable {
    let id: UUID
    let title: String
    let originalReleaseTitle: String?
    let category: String?
    let state: DirectDownloadJob.State
    let date: Date
    let outputPath: String
    let error: String?
    /// Declared NZB size; nil for entries whose NZB is unknown.
    var size: Int64?
    /// The original job and whether its NZB is stored, for loading it again; nil in older entries.
    let job: DirectDownloadJob?
    var hasNZB: Bool?

    init(job: DirectDownloadJob, date: Date = .now, size: Int64? = nil) {
        self.size = size
        self.job = job
        id = job.id
        title = job.title
        originalReleaseTitle = job.searchTitle == job.title ? nil : job.searchTitle
        category = job.categoryName ?? job.category.flatMap(CategoryRecognition.Kind.init(rawValue:))?.title
        state = job.state
        self.date = job.completedAt ?? date
        outputPath = job.state == .finished ? job.output.path : job.downloadOutput.path
        error = job.error
    }
}

/// Keeps the most recent terminal downloads and their NZB files in the Downloader's own support folder.
@MainActor @Observable
final class DownloadHistoryController {
    private(set) var entries: [DownloadHistoryEntry]
    private(set) var notificationsEnabled: Bool
    private(set) var notificationMessage: String?
    private(set) var requestingNotificationPermission = false

    static let limit = 100
    /// Older entries are listed but do not trigger duplicate warnings or block RSS downloads.
    private static let duplicateCheckLimit = 10

    @ObservationIgnored var nzbData: (UUID) -> Data? = { _ in nil }
    @ObservationIgnored var isQueued: (UUID) -> Bool = { _ in false }
    @ObservationIgnored var addDownload: (DownloadHistoryEntry, Data?) -> Bool = { _, _ in false }
    @ObservationIgnored var downloadSize: (UUID) -> Int64? = { _ in nil }
    @ObservationIgnored private let historyURL: URL
    @ObservationIgnored private let nzbFolder: URL
    @ObservationIgnored private var needsLegacyImport: Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let requestNotificationPermission: () async throws -> Bool
    private let notificationPreferenceKey = "downloaderCompletionNotificationsEnabled"

    init(root: URL? = nil, defaults: UserDefaults = .standard,
         requestNotificationPermission: @escaping () async throws -> Bool = {
             try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
         }) {
        self.defaults = defaults
        self.requestNotificationPermission = requestNotificationPermission
        let supportRoot = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.Schrotty74.NZBPortDownloader", isDirectory: true)
        historyURL = supportRoot.appendingPathComponent("DownloadHistory.json")
        nzbFolder = supportRoot.appendingPathComponent("HistoryNZB", isDirectory: true)
        notificationsEnabled = defaults.bool(forKey: notificationPreferenceKey)
        let saved = try? JSONDecoder().decode([DownloadHistoryEntry].self, from: Data(contentsOf: historyURL))
        needsLegacyImport = saved == nil
        entries = Array((saved ?? []).sorted { $0.date > $1.date }.prefix(Self.limit))
    }

    func restoreExistingJobs(_ jobs: [DirectDownloadJob]) {
        defer { fillMissingSizes() }
        guard needsLegacyImport, entries.isEmpty else { return }
        let terminal = jobs.filter { $0.state == .finished || $0.state == .failed }
        entries = terminal.reversed().prefix(Self.limit).map { job in
            let modified = (try? job.output.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return DownloadHistoryEntry(job: job, date: modified ?? .distantPast)
        }
        if !entries.isEmpty { saveHistory() }
    }

    func recordTerminal(_ job: DirectDownloadJob) {
        guard job.state == .finished || job.state == .failed else { return }
        var entry = DownloadHistoryEntry(job: job, size: downloadSize(job.id))
        entry.hasNZB = storeNZB(for: job.id)
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        for dropped in entries.dropFirst(Self.limit) { try? FileManager.default.removeItem(at: nzbURL(dropped.id)) }
        entries = Array(entries.prefix(Self.limit))
        saveHistory()
        postNotification(for: entry)
    }

    private func nzbURL(_ id: UUID) -> URL { nzbFolder.appendingPathComponent(id.uuidString + ".nzb.lzfse") }

    private func storeNZB(for id: UUID) -> Bool {
        guard let data = nzbData(id) else { return false }
        do {
            try FileManager.default.createDirectory(at: nzbFolder, withIntermediateDirectories: true)
            try (data as NSData).compressed(using: .lzfse).write(to: nzbURL(id), options: .atomic)
            return true
        } catch { return false }
    }

    func canDownloadAgain(_ entry: DownloadHistoryEntry) -> Bool {
        (entry.hasNZB == true && entry.job != nil) || isQueued(entry.id)
    }

    func downloadAgain(_ entry: DownloadHistoryEntry) -> Bool {
        let stored = try? NSData(contentsOf: nzbURL(entry.id)).decompressed(using: .lzfse) as Data
        return addDownload(entry, stored)
    }

    func entries(matching search: String) -> [DownloadHistoryEntry] {
        let words = search.split(whereSeparator: { $0.isWhitespace || $0 == "." }).map(String.init)
        return entries.filter { entry in
            let text = [entry.title, entry.originalReleaseTitle, entry.category].compactMap { $0 }.joined(separator: " ")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }

    var totalSize: Int64 {
        entries.filter { $0.state == .finished }.compactMap(\.size).reduce(0, +)
    }

    var hasUnknownSizes: Bool {
        entries.contains { $0.state == .finished && $0.size == nil }
    }

    static func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal)
    }

    private func fillMissingSizes() {
        var changed = false
        for index in entries.indices where entries[index].size == nil {
            entries[index].size = downloadSize(entries[index].id)
            changed = changed || entries[index].size != nil
        }
        if changed { saveHistory() }
    }

    var completedReleaseTitles: [String] {
        entries.prefix(Self.duplicateCheckLimit).filter { $0.state == .finished }.flatMap { entry in
            [entry.originalReleaseTitle, entry.title].compactMap { $0 }
        }
    }

    func reloadPreference() {
        notificationsEnabled = defaults.bool(forKey: notificationPreferenceKey)
    }

    func clearHistory() throws {
        try writeHistory([])
        entries.removeAll()
        do { try FileManager.default.removeItem(at: nzbFolder) }
        catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }

    private func saveHistory() {
        do {
            try writeHistory(entries)
        } catch {
            notificationMessage = Self.localized("Verlauf konnte nicht gespeichert werden.", "Could not save download history.")
        }
    }

    private func writeHistory(_ history: [DownloadHistoryEntry]) throws {
        try FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(history)
        try data.write(to: historyURL, options: .atomic)
        needsLegacyImport = false
    }

    /// Call only from an explicit user action. No notification permission is requested at launch.
    func setNotificationsEnabled(_ enabled: Bool) async {
        guard !requestingNotificationPermission, enabled != notificationsEnabled else { return }
        if !enabled {
            notificationsEnabled = false
            defaults.set(false, forKey: notificationPreferenceKey)
            notificationMessage = nil
            return
        }

        requestingNotificationPermission = true
        defer { requestingNotificationPermission = false }
        do {
            let granted = try await requestNotificationPermission()
            guard granted else {
                notificationsEnabled = false
                defaults.set(false, forKey: notificationPreferenceKey)
                notificationMessage = Self.localized("Mitteilungen wurden in macOS nicht erlaubt.", "Notifications were not allowed in macOS.")
                return
            }
            notificationsEnabled = true
            defaults.set(true, forKey: notificationPreferenceKey)
            notificationMessage = nil
        } catch {
            notificationsEnabled = false
            defaults.set(false, forKey: notificationPreferenceKey)
            notificationMessage = Self.localized("Mitteilungen konnten nicht aktiviert werden.", "Could not enable notifications.")
        }
    }

    private func postNotification(for entry: DownloadHistoryEntry) {
        guard notificationsEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = entry.state == .finished
            ? Self.localized("Download abgeschlossen", "Download completed")
            : Self.localized("Download fehlgeschlagen", "Download failed")
        content.body = entry.title
        content.sound = .default
        let request = UNNotificationRequest(identifier: entry.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor in
                self?.notificationMessage = Self.localized("Mitteilung konnte nicht angezeigt werden.", "Could not show notification.")
            }
        }
    }

    static func localized(_ german: String, _ english: String) -> String {
        Localization.language == .german ? german : english
    }
}

struct DownloadHistoryView: View {
    let controller: DownloadHistoryController
    let appearance: AppearanceSettings
    let language: LanguageSettings
    @State private var confirmsClear = false
    @State private var message: String?
    @State private var search = ""
    @State private var reloaded: Set<UUID> = []

    func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 440),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = L("Downloadverlauf")
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 440, height: 250)
        let host = NSHostingView(rootView: self)
        host.sizingOptions = []
        window.contentView = host
        window.center()
        return window
    }

    var body: some View {
        VStack(spacing: 0) {
            if controller.entries.isEmpty {
                ContentUnavailableView(L("Der Downloadverlauf ist leer."), systemImage: "clock")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let entries = controller.entries(matching: search)
                TextField(L("Verlauf durchsuchen"), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                Divider()
                if entries.isEmpty {
                    ContentUnavailableView.search(text: search)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(entries) { entry in
                                historyRow(entry)
                                if entry.id != entries.last?.id { Divider() }
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
            }
            Divider()
            HStack {
                if let message {
                    Text(message).foregroundStyle(.secondary).lineLimit(2)
                } else if controller.totalSize > 0 {
                    Text("\(L("Gesamt (NZB-Größe)")): \(DownloadHistoryController.formatted(controller.totalSize))"
                         + (controller.hasUnknownSizes ? " (\(L("unvollständig")))" : ""))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                relayDestructiveButton { confirmsClear = true } label: {
                    Label(L("Verlauf leeren …"), systemImage: "trash")
                }
                .disabled(controller.entries.isEmpty)
                .appTooltip(L("Verlauf leeren …"))
            }
            .padding(16)
        }
        .environment(\.locale, Localization.locale)
        .environment(\.colorTheme, appearance.theme)
        .tint(appearance.theme.accent)
        .background {
            RelayBackground(style: appearance.background, colorTheme: appearance.theme, transparency: appearance.transparency)
        }
        .id(language.effectiveLanguage)
        .alert(L("Downloadverlauf leeren?"), isPresented: $confirmsClear) {
            Button(L("Abbrechen"), role: .cancel) {}
                .appTooltip(L("Abbrechen"))
            Button(L("Verlauf leeren"), role: .destructive) {
                do {
                    try controller.clearHistory()
                    message = nil
                } catch {
                    message = L("Verlauf konnte nicht geleert werden.")
                }
            }
            .appTooltip(L("Verlauf leeren"))
        } message: {
            Text(L("Alle Einträge werden aus dem Verlauf entfernt. Heruntergeladene Dateien bleiben erhalten."))
        }
    }

    private func historyRow(_ entry: DownloadHistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.title)
                    .fontWeight(.semibold)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(entry.state == .finished ? L("Fertig") : L("Fehlgeschlagen"))
                    .foregroundStyle(entry.state == .finished ? Color.secondary : Color.red)
                    .fixedSize(horizontal: true, vertical: false)
                actions(for: entry).labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            HStack {
                Text(entry.category ?? L("Standardordner"))
                if let size = entry.size {
                    Text("·")
                    Text(DownloadHistoryController.formatted(size))
                }
                if entry.date != .distantPast {
                    Text("·")
                    Text(entry.date, style: .relative)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            Text(entry.outputPath)
                .font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let error = entry.error, entry.state == .failed {
                Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)
            }
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
        .contextMenu { actions(for: entry) }
    }

    @ViewBuilder private func actions(for entry: DownloadHistoryEntry) -> some View {
        let canReload = controller.canDownloadAgain(entry)
        Button(L("Im Finder zeigen"), systemImage: "folder") { showInFinder(entry) }
            .appTooltip(L("Im Finder zeigen"))
        Button(L("Erneut laden"), systemImage: "arrow.clockwise") { downloadAgain(entry) }
            .disabled(!canReload || reloaded.contains(entry.id))
            .appTooltip(canReload ? L("Erneut laden") : L("Für diesen Eintrag ist keine NZB-Datei gespeichert."))
    }

    private func showInFinder(_ entry: DownloadHistoryEntry) {
        guard FileManager.default.fileExists(atPath: entry.outputPath) else {
            message = L("Der Ordner ist nicht mehr vorhanden oder das Laufwerk ist nicht verbunden.")
            return
        }
        message = nil
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.outputPath)])
    }

    private func downloadAgain(_ entry: DownloadHistoryEntry) {
        if controller.downloadAgain(entry) {
            reloaded.insert(entry.id)
            message = L("„\(entry.title)“ ist wieder in der Warteschlange.")
        } else {
            message = L("Der Auftrag konnte nicht erneut hinzugefügt werden.")
        }
    }
}
