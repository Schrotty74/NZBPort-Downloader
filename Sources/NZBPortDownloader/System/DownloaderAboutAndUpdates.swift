import AppKit
import Foundation
import Observation
import DownloaderCore
import SwiftUI

enum DownloaderAppLinks {
    static let project = ReleaseUpdates.projectURL
    static var version: String {
        Bundle.main.infoDictionary?["NZBPortDownloaderReleaseVersion"] as? String
            ?? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? "0.1.0"
    }
    static let homepage = URL(string: "https://schrotty74.github.io/Portfolio/")!
}

struct DownloaderAboutView: View {
    @State private var updateChecker = DownloaderUpdateChecker()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("NZBPort Downloader").font(.title2.bold())
            Text("Version \(DownloaderAppLinks.version)").foregroundStyle(.secondary)
            Link(DownloadHistoryController.localized("Projekt auf GitHub", "Project on GitHub"), destination: DownloaderAppLinks.project)
                .appTooltip(L("Projekt auf GitHub"))
            Link(DownloadHistoryController.localized("Portfolio / Homepage", "Portfolio / Homepage"), destination: DownloaderAppLinks.homepage)
                .appTooltip(L("Portfolio / Homepage"))
            Divider()
            DownloaderUpdateCheckView(checker: updateChecker)
        }
        .padding()
        .frame(minWidth: 380, alignment: .leading)
    }
}

struct DownloaderUpdateCheckView: View {
    @Bindable var checker: DownloaderUpdateChecker

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(DownloadHistoryController.localized("Updates", "Updates")).font(.headline)
            Toggle(DownloadHistoryController.localized("Vorabversionen einbeziehen", "Include prereleases"), isOn: $checker.includePrereleases)
                .appTooltip(L("Vorabversionen einbeziehen"))
            Button {
                Task { await checker.check() }
            } label: {
                if checker.checking {
                    ProgressView().controlSize(.small)
                } else {
                    Text(DownloadHistoryController.localized("Nach Updates suchen …", "Check for updates …"))
                }
            }
            .appTooltip(L("Nach Updates suchen …"))
            .disabled(checker.checking)
            if let message = checker.message { Text(message).font(.callout).foregroundStyle(.secondary) }
            if let update = checker.availableUpdate {
                Link(DownloadHistoryController.localized("Version \(update.version) auf GitHub öffnen", "Open version \(update.version) on GitHub"), destination: update.url)
                    .appTooltip(L("Version \(update.version) auf GitHub öffnen"))
            }
            Text(DownloadHistoryController.localized(
                "Es werden nur GitHub-Releases mit einem eigenen NZBPort-Downloader-Paket berücksichtigt.",
                "Only GitHub releases with a dedicated NZBPort Downloader package are considered."
            )).font(.caption).foregroundStyle(.tertiary)
        }
    }
}

@MainActor @Observable
final class DownloaderUpdateChecker {
    private(set) var checking = false
    private(set) var availableUpdate: ReleaseUpdate?
    private(set) var message: String?
    var includePrereleases: Bool {
        didSet { UserDefaults.standard.set(includePrereleases, forKey: Self.prereleasePreferenceKey) }
    }

    private static let prereleasePreferenceKey = "downloaderIncludePrereleases"
    private let currentVersion: String
    private let releases = ReleaseUpdates()

    init(currentVersion: String? = nil) {
        self.currentVersion = currentVersion ?? DownloaderAppLinks.version
        includePrereleases = UserDefaults.standard.bool(forKey: Self.prereleasePreferenceKey)
    }

    func check() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        availableUpdate = nil
        message = nil

        do {
            if let newest = try await releases.latest(currentVersion: currentVersion, includePrereleases: includePrereleases) {
                availableUpdate = newest
                message = DownloadHistoryController.localized("Ein Downloader-Update ist verfügbar.", "A Downloader update is available.")
            } else {
                message = DownloadHistoryController.localized("Kein separates NZBPort-Downloader-Update veröffentlicht.", "No separate NZBPort Downloader update is published.")
            }
        } catch {
            message = DownloadHistoryController.localized("Update-Suche fehlgeschlagen.", "Could not check for updates.")
        }
    }
}
