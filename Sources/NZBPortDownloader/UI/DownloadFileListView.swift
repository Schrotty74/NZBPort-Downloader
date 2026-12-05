import AppKit
import DownloaderCore
import SwiftUI

struct DownloadFileListView: View {
    let model: DirectDownloadsModel
    let appearance: AppearanceSettings
    let language: LanguageSettings
    @State private var result: (id: UUID, manifest: DirectNZB?)?

    private struct Row: Identifiable {
        let id: Int
        let file: DirectNZB.File

        var title: String { file.suggestedFilename ?? L("Datei \(id + 1) ohne Namen") }
    }

    func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 440),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = L("NZB-Dateiliste")
        window.appearance = appearance.mode.native
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 440, height: 260)
        let host = NSHostingView(rootView: self)
        host.sizingOptions = []
        window.contentView = host
        window.center()
        return window
    }

    var body: some View {
        let job = model.inspectedJob
        VStack(spacing: 0) {
            if let job, let result, result.id == job.id {
                if let manifest = result.manifest {
                    header(job: job, manifest: manifest)
                    Divider()
                    files(manifest)
                } else {
                    ContentUnavailableView(L("NZB-Dateiliste nicht verfügbar"), systemImage: "doc.text.magnifyingglass")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ProgressView(L("NZB-Dateiliste wird geladen …"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .environment(\.locale, Localization.locale)
        .environment(\.colorTheme, appearance.theme)
        .tint(appearance.theme.accent)
        .background { RelayBackground(style: appearance.background) }
        .preferredColorScheme(appearance.mode.colorScheme)
        .id(language.effectiveLanguage)
        .task(id: job?.id) {
            guard let job else { return }
            let manifest = try? await model.downloadManifest(for: job.id)
            guard !Task.isCancelled else { return }
            result = (job.id, manifest)
        }
    }

    private func header(job: DirectDownloadJob, manifest: DirectNZB) -> some View {
        let volumeCount = manifest.directUnpackVolumeCount
        return VStack(alignment: .leading, spacing: 5) {
            Text(job.title)
                .font(.headline)
                .lineLimit(2)
                .help(job.title)
            if let depth = job.followedNZBs, depth > 0 {
                Text(L("Folge-NZB")).font(.caption).foregroundStyle(.secondary)
            }
            Text(volumeCount > 1
                 ? L("Mehrteiliges RAR-Archiv mit \(volumeCount) Teilen erkannt.")
                 : L("In dieser NZB ist kein eindeutiger mehrteiliger RAR-Satz erkennbar."))
                .font(.callout)
                .foregroundStyle(.secondary)
            if model.transfers[job.id]?.isDirectUnpacking == true {
                Label(L("Direct Unpack läuft"), systemImage: "archivebox")
                    .font(.callout)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private func files(_ manifest: DirectNZB) -> some View {
        let rows = manifest.files.enumerated().map { Row(id: $0.offset, file: $0.element) }
        return Table(rows) {
            TableColumn(L("Dateiname")) { row in
                Text(row.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(row.title)
            }
            .width(min: 200, ideal: 490)
            TableColumn(L("NZB-Größe")) { row in
                if let bytes = row.file.declaredBytes {
                    Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal))
                } else {
                    Text(L("Unbekannt")).foregroundStyle(.secondary)
                }
            }
            .width(min: 76, ideal: 110)
            TableColumn(L("Segmente")) { row in
                Text(row.file.segments.count, format: .number)
            }
            .width(min: 62, ideal: 75)
        }
        .scrollContentBackground(.hidden)
    }
}
