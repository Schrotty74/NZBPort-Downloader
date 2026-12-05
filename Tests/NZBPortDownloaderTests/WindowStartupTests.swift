import AppKit
import DownloaderCore
import SwiftUI
import Testing
@testable import NZBPortDownloader

@MainActor @Test func compactWindowReservesRoomForHeaderAndFooter() throws {
    let name = "NZBPortDownloader.WindowTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }

    _ = NSApplication.shared.setActivationPolicy(.prohibited)
    let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: RelayTheme.windowSize),
                          styleMask: style, backing: .buffered, defer: false)
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = false
    window.isReleasedWhenClosed = false
    window.minSize = RelayTheme.minimumWindowSize
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    let host = NSHostingView(rootView: RelayRootView(
        model: model, appearance: AppearanceSettings(defaults: defaults),
        language: LanguageSettings(defaults: defaults), loginItem: LoginItemSettings(),
        watcher: WatchedNZBFolderMonitor(defaults: defaults),
        history: DownloadHistoryController(root: root, defaults: defaults),
        mobileAccess: MobileDownloadsAccess(defaults: defaults),
        applyBackup: { _ in }, openHistory: {}, openFileList: { _ in }, fitContent: { _ in }
    ))
    host.sizingOptions = []
    window.contentView = host

    for height: CGFloat in [window.frame.height, RelayTheme.minimumWindowSize.height, 258, 540] {
        window.setFrame(NSRect(x: 0, y: 0, width: 500, height: height), display: false)
        host.layoutSubtreeIfNeeded()
        let scroll = try #require(scrollView(in: host))
        let viewport = host.convert(scroll.bounds, from: scroll)
        let leadingSpace = viewport.minY - host.bounds.minY
        let trailingSpace = host.bounds.maxY - viewport.maxY
        let topSpace = host.isFlipped ? leadingSpace : trailingSpace
        let bottomSpace = host.isFlipped ? trailingSpace : leadingSpace
        #expect(bottomSpace >= 18, "Footer is outside the visible content at height \(height).")
        #expect(topSpace >= 40, "Header is outside the visible content at height \(height).")
        #expect(viewport.height > 0)
    }
}

@MainActor @Test func historyWindowResizesItsScrollArea() throws {
    let name = "NZBPortDownloader.HistoryWindowTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }

    _ = NSApplication.shared.setActivationPolicy(.prohibited)
    let history = DownloadHistoryController(root: root, defaults: defaults)
    for number in 1...10 {
        var job = DirectDownloadJob(title: "Download \(number)", destination: root)
        job.state = .finished
        history.recordTerminal(job)
    }
    let window = DownloadHistoryView(controller: history, appearance: AppearanceSettings(defaults: defaults),
                                     language: LanguageSettings(defaults: defaults)).makeWindow()
    let host = try #require(window.contentView)
    #expect(window.styleMask.contains(.resizable))
    #expect(host.bounds.height >= 400)

    func resize(width: CGFloat, height: CGFloat) throws -> NSSize {
        window.setContentSize(NSSize(width: width, height: height))
        host.layoutSubtreeIfNeeded()
        let scroll = try #require(scrollView(in: host))
        let viewport = host.convert(scroll.bounds, from: scroll)
        #expect(viewport.height <= host.bounds.height - 44)
        #expect(viewport.height > 100)
        return viewport.size
    }

    let small = try resize(width: 440, height: 250)
    let large = try resize(width: 780, height: 540)
    #expect(large.width > small.width)
    #expect(large.height > small.height)
}

@MainActor @Test func changingDownloadTextKeepsCompactRowsTheSameHeight() {
    _ = NSApplication.shared.setActivationPolicy(.prohibited)

    func height<Content: View>(_ width: CGFloat, of view: Content) -> CGFloat {
        NSHostingView(rootView: view.frame(width: width)).fittingSize.height
    }

    let shortStatus = height(126, of: DownloadJobStatus(text: "Lädt …", isTransferring: true).font(.caption))
    let longStatus = height(126, of: DownloadJobStatus(
        text: "9.999 von 27.662 Teilen geladen · 118,2 MB/s · Direct Unpack", isTransferring: true
    ).font(.caption))
    let idleStatus = height(126, of: DownloadJobStatus(text: "Pausiert", isTransferring: false).font(.caption))
    #expect(abs(shortStatus - longStatus) < 0.5)
    #expect(shortStatus > idleStatus)

    let estimates = ["", "9 MB übrig · ≈ 1 Min.", "99,9 TB übrig · ≈ 100.000 Min."]
    let queueHeights = estimates.map { estimate in
        height(400, of: DownloadQueueControls(isPaused: false, canResumeAll: true, estimate: estimate,
                                              togglePause: {}, resumeAll: {}).relayGlassControls())
    }
    #expect(queueHeights.allSatisfy { abs($0 - queueHeights[0]) < 0.5 })
}

@MainActor @Test func clearedHistoryStaysEmptyAfterLoadingAndPreservesDownloads() throws {
    let name = "NZBPortDownloader.HistoryTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }

    var job = DirectDownloadJob(title: "Finished download", destination: root)
    job.state = .finished
    try FileManager.default.createDirectory(at: job.output, withIntermediateDirectories: true)
    let file = job.output.appendingPathComponent("download.txt")
    let contents = Data("downloaded contents".utf8)
    try contents.write(to: file)

    let history = DownloadHistoryController(root: root, defaults: defaults)
    history.restoreExistingJobs([job])
    #expect(history.entries.map(\.id) == [job.id])
    try history.clearHistory()
    #expect(history.entries.isEmpty)

    let reloaded = DownloadHistoryController(root: root, defaults: defaults)
    reloaded.restoreExistingJobs([job])
    #expect(reloaded.entries.isEmpty)
    #expect(try Data(contentsOf: file) == contents)

    var next = DirectDownloadJob(title: "Later download", destination: root)
    next.state = .finished
    reloaded.recordTerminal(next)
    #expect(reloaded.entries.map(\.id) == [next.id])
}

@MainActor
private func scrollView(in view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
}
