import AppKit
import DownloaderCore
import SwiftUI

@MainActor
enum FileListSizing {
    static let filenameFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    static let status: CGFloat = 115
    static let progress: CGFloat = 120
    static let size: CGFloat = 110
    static let segments: CGFloat = 75
    // SwiftUI's AppKit table adds horizontal insets to each column and at its edges.
    static let tableInsets: CGFloat = 112
    static let fixedWidth = status + progress + size + segments + tableInsets
    static let screenMargin: CGFloat = 24

    static func measuredFilename(_ names: [String]) -> CGFloat {
        let longest = names.lazy.map {
            ($0 as NSString).size(withAttributes: [.font: filenameFont]).width
        }.max() ?? 0
        return max(200, ceil(longest) + 10)
    }

    static func preferredWidth(for filenameWidth: CGFloat, on screen: CGFloat) -> CGFloat {
        min(fixedWidth + filenameWidth, max(1, screen - screenMargin))
    }

    static func filenameWidth(in viewport: CGFloat) -> CGFloat {
        max(40, floor(viewport - fixedWidth))
    }
}

final class DownloadFileListWindow: NSWindow {
    private var measuredFilename: CGFloat?

    func fitToFilenames(_ names: [String]) {
        measuredFilename = FileListSizing.measuredFilename(names)
        fitToLoadedColumns()
    }

    func fitToLoadedColumns() {
        guard let measuredFilename, !styleMask.contains(.fullScreen),
              let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let width = FileListSizing.preferredWidth(for: measuredFilename, on: visible.width)
        guard abs(frame.width - width) > 1 else { return }

        var resized = frame
        resized.size.width = width
        resized.origin.x = min(max(frame.midX - width / 2, visible.minX), visible.maxX - width)
        setFrame(resized, display: true)
    }
}

struct DownloadFileListView: View {
    let model: DirectDownloadsModel
    let appearance: AppearanceSettings
    let language: LanguageSettings
    var onFilenamesLoaded: ([String]) -> Void = { _ in }
    private typealias FileProgress = DirectDownloadEngine.FileActivity.FileProgress

    @State private var result: (id: UUID, rows: [Row]?, volumeCount: Int)?

    private struct Row: Identifiable {
        let id: Int
        let file: DirectNZB.File

        var title: String { file.suggestedFilename ?? L("Datei \(id + 1) ohne Namen") }
    }

    func makeWindow() -> DownloadFileListWindow {
        let visibleFrame = NSScreen.main?.visibleFrame ?? NSScreen.screens.first?.visibleFrame
        let width = min(980, max(1, (visibleFrame?.width ?? 1004) - 24))
        let height = min(520, max(1, (visibleFrame?.height ?? 544) - 24))
        let window = DownloadFileListWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = L("NZB-Dateiliste")
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: min(440, width), height: min(260, height))
        var view = self
        view.onFilenamesLoaded = { [weak window] names in window?.fitToFilenames(names) }
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        window.center()
        return window
    }

    var body: some View {
        let job = model.inspectedJob
        let manifestRevision = job.flatMap { model.transfers[$0.id]?.manifestRevision } ?? 0
        VStack(spacing: 0) {
            if let job, let result, result.id == job.id {
                if let rows = result.rows {
                    let transfer = model.transfers[job.id]
                    header(job: job, volumeCount: result.volumeCount, transfer: transfer)
                    Divider()
                    GeometryReader { geometry in
                        files(rows, transfer: transfer, filenameWidth: FileListSizing.filenameWidth(in: geometry.size.width))
                    }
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
        .background {
            RelayBackground(style: appearance.background, colorTheme: appearance.theme, transparency: appearance.transparency)
        }
        .id(language.effectiveLanguage)
        .task(id: job.map { "\($0.id)-\(manifestRevision)" }) {
            guard let job else { return }
            let manifest = try? await model.downloadManifest(for: job.id)
            guard !Task.isCancelled else { return }
            let rows = manifest?.files.enumerated().map { Row(id: $0.offset, file: $0.element) }
            if let rows { onFilenamesLoaded(rows.map(\.title)) }
            result = (job.id, rows, manifest?.directUnpackVolumeCount ?? 0)
        }
    }

    private func header(job: DirectDownloadJob, volumeCount: Int,
                        transfer: DirectDownloadsModel.Transfer?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(job.title)
                .font(.headline)
                .lineLimit(2)
                .appTooltip(job.title)
            if let depth = job.followedNZBs, depth > 0 {
                Text(L("Folge-NZB")).font(.caption).foregroundStyle(.secondary)
            }
            Text(volumeCount > 1
                 ? L("Mehrteiliges RAR-Archiv mit \(volumeCount) Teilen erkannt.")
                 : L("In dieser NZB ist kein eindeutiger mehrteiliger RAR-Satz erkennbar."))
                .font(.callout)
                .foregroundStyle(.secondary)
            if let transfer, transfer.processingPhase == nil, !transfer.isWaitingForProcessing, !transfer.isPausing {
                let active = transfer.files.values.filter { $0.activeConnections > 0 }
                let connections = active.reduce(0) { $0 + $1.activeConnections }
                Text(L("Aktive Dateien: \(active.count) · Aktive Verbindungen: \(connections)"))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            if transfer?.isDirectUnpacking == true {
                Label(L("Direct Unpack läuft"), systemImage: "archivebox")
                    .font(.callout)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private func files(_ rows: [Row], transfer: DirectDownloadsModel.Transfer?, filenameWidth: CGFloat) -> some View {
        Table(rows) {
            TableColumn(L("Dateiname")) { row in
                Text(row.title)
                    .font(.system(size: FileListSizing.filenameFont.pointSize))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .appTooltip(row.title)
            }
            .width(filenameWidth)
            TableColumn(L("Status")) { row in
                if let connections = transfer?.files[row.id]?.activeConnections, connections > 0 {
                    Label(L("Lädt (\(connections))"), systemImage: "arrow.down.circle.fill")
                        .foregroundStyle(appearance.theme.accent)
                        .accessibilityLabel(L("Aktive Verbindungen: \(connections)"))
                } else {
                    Text("–").foregroundStyle(.secondary)
                }
            }
            .width(FileListSizing.status)
            TableColumn(L("Fortschritt")) { row in
                if let transfer {
                    progress(transfer.files[row.id], total: row.file.segments.count)
                } else {
                    Text("–").foregroundStyle(.secondary)
                }
            }
            .width(FileListSizing.progress)
            TableColumn(L("NZB-Größe")) { row in
                if let bytes = row.file.declaredBytes {
                    Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal))
                } else {
                    Text(L("Unbekannt")).foregroundStyle(.secondary)
                }
            }
            .width(FileListSizing.size)
            TableColumn(L("Segmente")) { row in
                Text(row.file.segments.count, format: .number)
            }
            .width(FileListSizing.segments)
        }
        .scrollContentBackground(.hidden)
    }

    private func progress(_ file: FileProgress?, total: Int) -> some View {
        let fraction = total > 0 ? min(1, Double(file?.completedSegments ?? 0) / Double(total)) : 0
        let percent = (fraction * 100).rounded(.down) / 100
        return HStack(spacing: 6) {
            ProgressView(value: fraction)
                .labelsHidden()
                .accessibilityHidden(true)
            Text(percent, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit()
                .frame(minWidth: 42, alignment: .trailing)
        }
    }
}
