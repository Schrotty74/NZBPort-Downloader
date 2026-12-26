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

    init(job: DirectDownloadJob, date: Date = .now, size: Int64? = nil) {
        self.size = size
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

/// Keeps the ten most recent terminal downloads in the Downloader's own support folder.
@MainActor @Observable
final class DownloadHistoryController {
    private(set) var entries: [DownloadHistoryEntry]
    private(set) var notificationsEnabled: Bool
    private(set) var notificationMessage: String?
    private(set) var requestingNotificationPermission = false

    @ObservationIgnored var downloadSize: (UUID) -> Int64? = { _ in nil }
    @ObservationIgnored private let historyURL: URL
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
        notificationsEnabled = defaults.bool(forKey: notificationPreferenceKey)
        let saved = try? JSONDecoder().decode([DownloadHistoryEntry].self, from: Data(contentsOf: historyURL))
        needsLegacyImport = saved == nil
        entries = Array((saved ?? []).sorted { $0.date > $1.date }.prefix(10))
    }

    func restoreExistingJobs(_ jobs: [DirectDownloadJob]) {
        defer { fillMissingSizes() }
        guard needsLegacyImport, entries.isEmpty else { return }
        let terminal = jobs.filter { $0.state == .finished || $0.state == .failed }
        entries = terminal.reversed().prefix(10).map { job in
            let modified = (try? job.output.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return DownloadHistoryEntry(job: job, date: modified ?? .distantPast)
        }
        if !entries.isEmpty { saveHistory() }
    }

    func recordTerminal(_ job: DirectDownloadJob) {
        guard job.state == .finished || job.state == .failed else { return }
        let entry = DownloadHistoryEntry(job: job, size: downloadSize(job.id))
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(10))
        saveHistory()
        postNotification(for: entry)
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
        entries.filter { $0.state == .finished }.flatMap { entry in
            [entry.originalReleaseTitle, entry.title].compactMap { $0 }
        }
    }

    func reloadPreference() {
        notificationsEnabled = defaults.bool(forKey: notificationPreferenceKey)
    }

    func clearHistory() throws {
        try writeHistory([])
        entries.removeAll()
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
    @State private var clearFailed = false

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
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(controller.entries) { entry in
                            historyRow(entry)
                            if entry.id != controller.entries.last?.id { Divider() }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            Divider()
            HStack {
                if clearFailed {
                    Text(L("Verlauf konnte nicht geleert werden.")).foregroundStyle(.secondary)
                }
                if controller.totalSize > 0 {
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
        .background { RelayBackground(style: appearance.background) }
        .id(language.effectiveLanguage)
        .alert(L("Downloadverlauf leeren?"), isPresented: $confirmsClear) {
            Button(L("Abbrechen"), role: .cancel) {}
                .appTooltip(L("Abbrechen"))
            Button(L("Verlauf leeren"), role: .destructive) {
                do {
                    try controller.clearHistory()
                    clearFailed = false
                } catch {
                    clearFailed = true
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
    }
}
