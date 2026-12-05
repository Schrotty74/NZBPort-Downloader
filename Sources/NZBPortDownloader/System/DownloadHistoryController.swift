import AppKit
import Foundation
import Observation
import SwiftUI
import UserNotifications
import DownloaderCore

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
    @ObservationIgnored private var needsLegacyImport: Bool
    @ObservationIgnored private let defaults: UserDefaults
    private let notificationPreferenceKey = "downloaderCompletionNotificationsEnabled"

    init(root: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let supportRoot = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.Schrotty74.NZBPortDownloader", isDirectory: true)
        historyURL = supportRoot.appendingPathComponent("DownloadHistory.json")
        notificationsEnabled = defaults.bool(forKey: notificationPreferenceKey)
        let saved = try? JSONDecoder().decode([DownloadHistoryEntry].self, from: Data(contentsOf: historyURL))
        needsLegacyImport = saved == nil
        entries = Array((saved ?? []).sorted { $0.date > $1.date }.prefix(10))
    }

    func restoreExistingJobs(_ jobs: [DirectDownloadJob]) {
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
        window.appearance = appearance.mode.native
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
                Spacer()
                Button(L("Verlauf leeren …"), systemImage: "trash") { confirmsClear = true }
                    .disabled(controller.entries.isEmpty)
            }
            .padding(16)
        }
        .environment(\.locale, Localization.locale)
        .environment(\.colorTheme, appearance.theme)
        .tint(appearance.theme.accent)
        .background { RelayBackground(style: appearance.background) }
        .preferredColorScheme(appearance.mode.colorScheme)
        .id(language.effectiveLanguage)
        .alert(L("Downloadverlauf leeren?"), isPresented: $confirmsClear) {
            Button(L("Abbrechen"), role: .cancel) {}
            Button(L("Verlauf leeren"), role: .destructive) {
                do {
                    try controller.clearHistory()
                    clearFailed = false
                } catch {
                    clearFailed = true
                }
            }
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
