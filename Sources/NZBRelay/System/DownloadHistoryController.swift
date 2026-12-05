import AppKit
import Foundation
import Observation
import SwiftUI
import UserNotifications
import RelayCore

struct DownloadHistoryEntry: Codable, Identifiable, Sendable {
    let id: UUID
    let title: String
    let category: String?
    let state: DirectDownloadJob.State
    let date: Date
    let outputPath: String
    let error: String?

    init(job: DirectDownloadJob, date: Date = .now) {
        id = job.id
        title = job.title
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

    @ObservationIgnored private let historyURL: URL
    @ObservationIgnored private let defaults: UserDefaults
    private let notificationPreferenceKey = "downloaderCompletionNotificationsEnabled"

    init(root: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let supportRoot = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.Schrotty74.NZBPortDownloader", isDirectory: true)
        historyURL = supportRoot.appendingPathComponent("DownloadHistory.json")
        notificationsEnabled = defaults.bool(forKey: notificationPreferenceKey)
        let saved = (try? JSONDecoder().decode([DownloadHistoryEntry].self, from: Data(contentsOf: historyURL))) ?? []
        entries = Array(saved.sorted { $0.date > $1.date }.prefix(10))
    }

    func restoreExistingJobs(_ jobs: [DirectDownloadJob]) {
        guard entries.isEmpty else { return }
        let terminal = jobs.filter { $0.state == .finished || $0.state == .failed }
        entries = terminal.reversed().prefix(10).map { job in
            let modified = (try? job.output.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return DownloadHistoryEntry(job: job, date: modified ?? .distantPast)
        }
        if !entries.isEmpty { saveHistory() }
    }

    func recordTerminal(_ job: DirectDownloadJob) {
        guard job.state == .finished || job.state == .failed else { return }
        let entry = DownloadHistoryEntry(job: job)
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(10))
        saveHistory()
        postNotification(for: entry)
    }

    func reloadPreference() {
        notificationsEnabled = defaults.bool(forKey: notificationPreferenceKey)
    }

    private func saveHistory() {
        do {
            try FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(entries)
            try data.write(to: historyURL, options: .atomic)
        } catch {
            notificationMessage = Self.localized("Verlauf konnte nicht gespeichert werden.", "Could not save download history.")
        }
    }

    /// Call only from an explicit user action. No notification permission is requested at launch.
    func requestAuthorizationAndEnable() async {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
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

    func disableNotifications() {
        notificationsEnabled = false
        defaults.set(false, forKey: notificationPreferenceKey)
        notificationMessage = nil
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
    let entries: [DownloadHistoryEntry]

    var body: some View {
        Group {
            if entries.isEmpty {
                Text(DownloadHistoryController.localized("Noch keine abgeschlossenen Downloads.", "No completed downloads yet."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(entries.prefix(10)), id: \.id) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.title).fontWeight(.semibold).lineLimit(2)
                            Spacer(minLength: 8)
                            Text(entry.state == .finished
                                 ? DownloadHistoryController.localized("Fertig", "Finished")
                                 : DownloadHistoryController.localized("Fehlgeschlagen", "Failed"))
                                .foregroundStyle(entry.state == .finished ? Color.secondary : Color.red)
                        }
                        HStack {
                            Text(entry.category ?? DownloadHistoryController.localized("Standardordner", "Default folder"))
                            if entry.date != .distantPast {
                                Text("·")
                                Text(entry.date, style: .relative)
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        Text(entry.outputPath).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(2)
                        if let error = entry.error, entry.state == .failed {
                            Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }
}

struct DownloadNotificationSettingsView: View {
    let controller: DownloadHistoryController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if controller.notificationsEnabled {
                Toggle(DownloadHistoryController.localized("Mitteilungen bei Abschluss und Fehler", "Notify on completion and failure"), isOn: Binding(
                    get: { controller.notificationsEnabled },
                    set: { if !$0 { controller.disableNotifications() } }
                ))
            } else {
                Button(DownloadHistoryController.localized("Mitteilungen bei Abschluss und Fehler aktivieren …", "Enable completion and failure notifications …")) {
                    Task { await controller.requestAuthorizationAndEnable() }
                }
            }
            Text(DownloadHistoryController.localized("Die macOS-Mitteilungsfreigabe wird erst nach Auswahl angefragt.", "macOS notification permission is requested only after you choose this option."))
                .font(.caption).foregroundStyle(.secondary)
            if let message = controller.notificationMessage {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
