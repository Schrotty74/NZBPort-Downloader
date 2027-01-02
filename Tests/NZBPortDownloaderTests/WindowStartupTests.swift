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
    model.finishOnboarding()
    let host = NSHostingView(rootView: RelayRootView(
        model: model, appearance: AppearanceSettings(defaults: defaults),
        language: LanguageSettings(defaults: defaults), loginItem: LoginItemSettings(),
        watcher: WatchedNZBFolderMonitor(defaults: defaults),
        history: DownloadHistoryController(root: root, defaults: defaults),
        mobileAccess: MobileDownloadsAccess(defaults: defaults), feeds: RSSFeedMonitor(defaults: defaults), applyBackup: { _ in }, resetSettings: {}, openPanel: { _ in },
        goBack: {}, openHistory: {},
        openFileList: { _ in }, fitContent: { _ in }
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

@MainActor @Test(arguments: DownloaderPanel.allCases)
func settingsPagesUseTheMainWindowAndReserveRoomForNavigation(panel: DownloaderPanel) async throws {
    let name = "NZBPortDownloader.SettingsWindowTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }

    _ = NSApplication.shared.setActivationPolicy(.prohibited)
    let style: NSWindow.StyleMask = [.titled, .closable, .resizable]
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 410),
                          styleMask: style, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    model.finishOnboarding()
    model.settingsPage = panel
    var reportedOverflow: CGFloat?
    let host = NSHostingView(rootView: RelayRootView(
        model: model, appearance: AppearanceSettings(defaults: defaults),
        language: LanguageSettings(defaults: defaults), loginItem: LoginItemSettings(),
        watcher: WatchedNZBFolderMonitor(defaults: defaults),
        history: DownloadHistoryController(root: root, defaults: defaults),
        mobileAccess: MobileDownloadsAccess(defaults: defaults), feeds: RSSFeedMonitor(defaults: defaults),
        applyBackup: { _ in }, resetSettings: {}, openPanel: { model.settingsPage = $0 },
        goBack: { model.settingsPage = nil }, openHistory: {},
        openFileList: { _ in }, fitContent: { _ in },
        fitSettings: { page, overflow in if page == panel { reportedOverflow = overflow } }
    ))
    host.sizingOptions = []
    window.contentView = host
    defer { window.close() }
    let originalFrame = window.frame
    let originalMinimum = window.minSize
    let compactLayout = CompactPageWindowLayout(compacting: window, for: panel)
    host.layoutSubtreeIfNeeded()
    let scroll = try #require(scrollView(in: host))
    let viewport = host.convert(scroll.bounds, from: scroll)
    let navigationSpace = host.isFlipped ? viewport.minY - host.bounds.minY : host.bounds.maxY - viewport.maxY
    #expect(scroll.window === window)
    #expect(window.attachedSheet == nil)
    #expect(viewport.height > 100)
    #expect(navigationSpace >= 35)
    if panel == .categories || panel == .indexers {
        window.setContentSize(NSSize(width: 500, height: 300))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()

        let overflow = try #require(reportedOverflow)
        #expect(overflow > 10)
        let visible = NSRect(x: 0, y: 0, width: 900, height: 800)
        let shortFrame = window.frame
        let fitted = SettingsWindowFrame.adjusted(shortFrame, height: shortFrame.height + overflow, within: visible)
        #expect(fitted.height > shortFrame.height)
        window.setFrame(fitted, display: false)
        host.layoutSubtreeIfNeeded()
        let content = try #require(scroll.documentView)
        #expect(content.frame.height <= scroll.contentSize.height + 2)

        let limited = SettingsWindowFrame.adjusted(shortFrame, height: 1000, within: visible)
        #expect(limited.height == visible.height)
        #expect(limited.minY == visible.minY)
    }
    if let compactLayout {
        #expect(panel == .archiveExtraction || panel == .backup)
        #expect(window.frame.width < originalFrame.width)
        #expect(window.frame.height < (panel == .backup ? 295 : 225))
        #expect(window.frame.maxY == originalFrame.maxY)
        if panel == .backup {
            let document = try #require(scroll.documentView)
            #expect(document.frame.height <= scroll.contentSize.height + 1)
        }
        compactLayout.restore(window)
        #expect(window.frame == originalFrame)
        #expect(window.minSize == originalMinimum)
    }
}

@MainActor @Test func transferProgressSwitchesFromActivityToMeasuredProgress() throws {
    _ = NSApplication.shared.setActivationPolicy(.prohibited)
    var transfer = DirectDownloadsModel.Transfer()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 40),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }

    let host = NSHostingView(rootView: DownloadTransferProgressView(transfer: transfer))
    host.sizingOptions = []
    window.contentView = host

    func progressIndicator(in view: NSView) -> NSProgressIndicator? {
        if let indicator = view as? NSProgressIndicator { return indicator }
        return view.subviews.lazy.compactMap { progressIndicator(in: $0) }.first
    }

    host.layoutSubtreeIfNeeded()
    let waiting = try #require(progressIndicator(in: host))
    #expect(waiting.isIndeterminate)

    transfer.totalSegments = 36_141
    transfer.completedSegments = 3_989
    host.rootView = DownloadTransferProgressView(transfer: transfer)
    host.layoutSubtreeIfNeeded()
    let downloading = try #require(progressIndicator(in: host))
    #expect(downloading !== waiting)
    #expect(!downloading.isIndeterminate)
    #expect(abs(downloading.doubleValue / downloading.maxValue - 3_989.0 / 36_141) < 0.001)

    transfer.completedSegments = 18_000
    host.rootView = DownloadTransferProgressView(transfer: transfer)
    host.layoutSubtreeIfNeeded()
    let later = try #require(progressIndicator(in: host))
    #expect(!later.isIndeterminate)
    #expect(abs(later.doubleValue / later.maxValue - 18_000.0 / 36_141) < 0.001)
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

@MainActor @Test(arguments: [true, false])
func completionNotificationsFollowPermissionAndPersist(granted: Bool) async throws {
    let suite = "NZBPortDownloader.NotificationTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var requests = 0
    let controller = DownloadHistoryController(root: root, defaults: defaults) {
        requests += 1
        return granted
    }

    #expect(!controller.notificationsEnabled)
    #expect(requests == 0)
    await controller.setNotificationsEnabled(true)
    #expect(requests == 1)
    #expect(controller.notificationsEnabled == granted)
    #expect((controller.notificationMessage == nil) == granted)
    #expect(DownloadHistoryController(root: root, defaults: defaults).notificationsEnabled == granted)

    await controller.setNotificationsEnabled(false)
    #expect(requests == 1)
    #expect(!DownloadHistoryController(root: root, defaults: defaults).notificationsEnabled)
}

@MainActor @Test func launchAtLoginIsADirectSettingsMenuItem() throws {
    let settings = LoginItemSettings()
    let presenter = LoginItemMenu(settings: settings)
    let menu = NSMenu(title: L("Einstellungen"))
    presenter.addItems(to: menu)
    try #require(menu.items.count == 2)

    let toggle = menu.items[0]
    #expect(toggle.title == L("Beim Anmelden starten"))
    #expect(toggle.submenu == nil)
    #expect(toggle.action != nil)
    #expect(toggle.state == (settings.needsApproval ? .mixed : (settings.requested ? .on : .off)))
    #expect(menu.items[1].isHidden == !settings.needsApproval)
}

@MainActor @Test func systemAppearanceClearsManualOverridesForAppWindows() {
    let app = NSApplication.shared
    _ = app.setActivationPolicy(.prohibited)
    let previous = app.appearance
    defer { app.appearance = previous }

    let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }

    let choices: [NSAppearance.Name] = [.aqua, .darkAqua]
    app.appearance = nil
    let system = app.effectiveAppearance.bestMatch(from: choices)
    #expect(system != nil)
    for (mode, expected) in [(AppAppearance.light, NSAppearance.Name.aqua), (.dark, .darkAqua)] {
        app.appearance = mode.native
        #expect(window.effectiveAppearance.bestMatch(from: choices) == expected)
        app.appearance = AppAppearance.system.native
        #expect(app.appearance == nil)
        #expect(window.effectiveAppearance.bestMatch(from: choices) == system)
    }
}

@MainActor @Test func onboardingFitsItsFormAndKeepsLongFormsScrollable() async throws {
    let name = "NZBPortDownloader.WindowTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }

    _ = NSApplication.shared.setActivationPolicy(.prohibited)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 440),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }

    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    func addServers(_ indices: Range<Int>) throws {
        for index in indices {
            try #require(model.saveServer(UsenetServerProfile(host: "server\(index).invalid")))
        }
    }
    try addServers(0..<2)
    let host = NSHostingView(rootView: DownloaderOnboardingView(model: model, appearance: AppearanceSettings(defaults: defaults)))
    host.sizingOptions = []
    window.contentView = host

    func layout() async throws -> NSScrollView {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()
        return try #require(scrollView(in: host))
    }

    let shortForm = try await layout()
    let shortDocument = try #require(shortForm.documentView)
    let shortHeight = shortForm.contentSize.height
    #expect(abs(shortDocument.frame.height - shortHeight) < 2)

    try addServers(2..<65)
    let longForm = try await layout()
    let longDocument = try #require(longForm.documentView)
    #expect(longForm.contentSize.height > shortHeight)
    #expect(longDocument.frame.height > longForm.contentSize.height)
    let viewport = host.convert(longForm.bounds, from: longForm)
    #expect(abs(host.bounds.maxX - viewport.maxX) < 2)

    var indexers = DirectIndexerSettings()
    for provider in IndexerPreferences.Indexer.allCases where DirectIndexerSettings.needsAPIKey(provider) {
        indexers.apiKeys[provider.rawValue] = "fixture"
    }
    indexers.easynewsUsername = "fixture"
    indexers.easynewsPassword = "fixture"
    try #require(model.saveIndexers(indexers))

    window.setContentSize(NSSize(width: 520, height: 560))
    func show(_ step: DownloaderOnboardingView.Step) async throws -> NSHostingView<DownloaderOnboardingView> {
        let page = NSHostingView(rootView: DownloaderOnboardingView(
            model: model, appearance: AppearanceSettings(defaults: defaults), initialStep: step
        ))
        window.contentView = page
        page.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        page.layoutSubtreeIfNeeded()
        return page
    }

    let indexerPage = try await show(.indexers)
    let indexerScroll = try #require(scrollView(in: indexerPage))
    let indexerDocument = try #require(indexerScroll.documentView)
    let indexerViewport = indexerPage.convert(indexerScroll.bounds, from: indexerScroll)
    #expect(indexerDocument.frame.height > indexerViewport.height)
    #expect(indexerViewport.minY > 50)
    #expect(indexerPage.bounds.maxY - indexerViewport.maxY > 50)

    let appearancePage = try await show(.appearance)
    #expect((150...280).contains(appearancePage.fittingSize.height))
    #expect(scrollView(in: appearancePage) == nil)

    var reportedHeights: [CGFloat?] = []
    let mainWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    mainWindow.isReleasedWhenClosed = false
    defer { mainWindow.close() }
    let mainView = NSHostingView(rootView: RelayRootView(
        model: model, appearance: AppearanceSettings(defaults: defaults), language: LanguageSettings(defaults: defaults),
        loginItem: LoginItemSettings(), watcher: WatchedNZBFolderMonitor(defaults: defaults),
        history: DownloadHistoryController(root: root, defaults: defaults),
        mobileAccess: MobileDownloadsAccess(defaults: defaults), feeds: RSSFeedMonitor(defaults: defaults), applyBackup: { _ in }, resetSettings: {},
        openPanel: { _ in }, goBack: {}, openHistory: {}, openFileList: { _ in }, fitContent: { _ in },
        fitOnboarding: { reportedHeights.append($0) }
    ))
    mainView.sizingOptions = []
    mainWindow.contentView = mainView
    try #require(model.showsOnboarding)
    mainView.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(50))
    mainView.layoutSubtreeIfNeeded()
    #expect(mainWindow.attachedSheet == nil)
    #expect(mainWindow.styleMask.contains(.closable))
    #expect(reportedHeights.contains { $0 != nil })

    model.finishOnboarding()
    try await Task.sleep(for: .milliseconds(50))
    mainView.layoutSubtreeIfNeeded()
    #expect(reportedHeights.contains { $0 == nil })

}

@MainActor @Test func sortingHelpKeepsItsScrollerWithinTheRightEdge() throws {
    _ = NSApplication.shared.setActivationPolicy(.prohibited)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 470, height: 400),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }

    let host = NSHostingView(rootView: SortingPlaceholderHelp())
    host.sizingOptions = []
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    let scroll = try #require(scrollView(in: host))
    let scroller = try #require(scroll.verticalScroller)
    let document = try #require(scroll.documentView)
    #expect(scroll.scrollerStyle == .legacy)
    #expect(!scroll.autohidesScrollers && !scroller.isHidden)
    #expect(document.frame.height > scroll.contentSize.height)
    let content = try #require(document.subviews.first)
    #expect(document.isFlipped)
    #expect(content.frame == document.bounds)
    #expect(abs(content.frame.width - scroll.contentSize.width) < 1)
    #expect(scroll.contentView.bounds.minX == 0)
    let top = document.isFlipped ? 0 : document.frame.height - scroll.contentSize.height
    #expect(abs(scroll.contentView.bounds.minY - top) < 1)
    let scrollerFrame = host.convert(scroller.bounds, from: scroller)
    #expect(scrollerFrame.width > 0)
    #expect(abs(scrollerFrame.maxX - host.bounds.maxX) < 2)
}

@MainActor @Test func windowOptionsUseUniformNativeMenuItemsAndTooltips() throws {
    let submenu = NSMenu()
    let submenuItem = NSMenuItem(title: "Existing", action: nil, keyEquivalent: "")
    submenuItem.toolTip = "Already set"
    submenu.addItem(submenuItem)
    let options = WindowOptionsEntry.allCases

    let menu = WindowOptionsEntry.makeMenu(settings: submenu, target: nil, action: nil, tooltips: true)
    let items = menu.items.filter { !$0.isSeparatorItem }
    #expect(items.map(\.title) == options.map(\.title))
    #expect(items.compactMap(\.toolTip) == options.map(\.tooltip))
    #expect(items.allSatisfy { $0.image != nil && $0.indentationLevel == 0 })
    if #available(macOS 27, *) {
        #expect(items.allSatisfy { $0.preferredImageVisibility == .visible })
    }
    let settings = try #require(items.first { $0.submenu === submenu })
    #expect(settings.title == WindowOptionsEntry.settings.title)
    #expect(submenuItem.toolTip == "Already set")

    let quietMenu = WindowOptionsEntry.makeMenu(settings: NSMenu(), target: nil, action: nil, tooltips: false)
    #expect(quietMenu.items.allSatisfy { $0.toolTip == nil })
}

@MainActor @Test func hostedSettingsMenuGroupsCheckboxesAndSetsSectionSymbols() throws {
    _ = NSApplication.shared.setActivationPolicy(.prohibited)
    let suite = "NZBPortDownloader.SettingsMenu.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }

    let menu = NSHostingMenu(rootView: DownloaderSettingsMenu(
        model: DirectDownloadsModel(defaults: defaults, directory: root),
        watcher: WatchedNZBFolderMonitor(defaults: defaults),
        history: DownloadHistoryController(root: root, defaults: defaults),
        appearance: AppearanceSettings(defaults: defaults),
        language: LanguageSettings(defaults: defaults),
        loginItem: LoginItemSettings(),
        open: { _ in }
    ))
    menu.update()
    let switchItem = try #require(menu.items.first { $0.title == L("Schalter") })
    let switchMenu = try #require(switchItem.submenu)
    switchMenu.update()
    let toggles = [
        L("Neue Downloads pausiert hinzufügen"), L("Korrigierte Releases zulassen"),
        L("Bei mehreren Folge-NZBs nachfragen"), L("Punkte in Ordnernamen ersetzen"),
        L("Mitteilungen bei Abschluss und Fehler"), L("Beim Anmelden starten"), L("Mac beim Laden wach halten"),
        L("Übernommene NZB-Dateien in den Papierkorb legen"), L("Tooltips anzeigen")
    ]
    #expect(Set(toggles).isSubset(of: switchMenu.items.map(\.title)))
    #expect(Set(toggles).isDisjoint(with: menu.items.map(\.title)))
    DownloaderSettingsMenu.applySymbols(to: menu)
    #expect(menu.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.image != nil })
    if #available(macOS 27, *) {
        #expect(switchItem.preferredImageVisibility == .visible)
    }
}

@MainActor @Test func downloadFileListFitsMeasuredFilenamesAndTheLastColumn() async throws {
    _ = NSApplication.shared.setActivationPolicy(.prohibited)
    let suite = "NZBPortDownloader.FileListSize.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let screen = try #require(NSScreen.main)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let store = DirectDownloadStore(root: root)
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    let filename = "Example.Release.2026.German.ML.EAC3.2160p.DV.HDR.WEB.H265-Group.vol127+075.par2"
    let job = DirectDownloadJob(title: "Example", destination: root)
    try store.saveManifest(Data("""
        <nzb><file subject='&quot;\(filename)&quot; yEnc'>
        <segments><segment number='1' bytes='1024'>a@example.invalid</segment></segments>
        </file></nzb>
        """.utf8), for: job)
    model.inspectedJob = job
    let window = DownloadFileListView(
        model: model, appearance: AppearanceSettings(defaults: defaults), language: LanguageSettings(defaults: defaults)
    ).makeWindow()
    defer { window.close() }
    let host = try #require(window.contentView)

    for _ in 0..<20 {
        host.layoutSubtreeIfNeeded()
        if scrollView(in: host)?.documentView is NSTableView { break }
        try await Task.sleep(for: .milliseconds(20))
    }
    host.layoutSubtreeIfNeeded()
    let scroll = try #require(scrollView(in: host))
    let table = try #require(scroll.documentView as? NSTableView)
    let nameWidth = FileListSizing.measuredFilename([filename])
    let expected = FileListSizing.preferredWidth(for: nameWidth, on: screen.visibleFrame.width)
    #expect(abs(window.frame.width - expected) <= 1)
    #expect(table.numberOfColumns == 5)
    let short = FileListSizing.measuredFilename(["short.mkv"])
    #expect(FileListSizing.preferredWidth(for: short, on: 1600)
            < FileListSizing.preferredWidth(for: nameWidth, on: 1600))
    #expect(table.frame.width <= scroll.contentView.bounds.width + 1)
    #expect(table.rect(ofColumn: 4).maxX <= scroll.contentView.bounds.width + 1)
    if expected >= FileListSizing.fixedWidth + nameWidth {
        #expect(table.tableColumns[0].width >= nameWidth - 1)
    }

    window.setContentSize(NSSize(width: min(660, screen.visibleFrame.width - 24), height: 520))
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(50))
    host.layoutSubtreeIfNeeded()
    #expect(table.rect(ofColumn: 4).maxX <= scroll.contentView.bounds.width + 1)
}

@Test(arguments: [
    (AppLanguage.german, "NZBPort-Downloader-Handbuch-DE.pdf", "Handbuch öffnen", "Usenet-Suchdienst"),
    (.english, "NZBPort-Downloader-User-Guide-EN.pdf", "Open User Guide", "Usenet search service")
])
func downloadGuideAndServiceLabelsUseTheAppLanguage(language: AppLanguage, filename: String,
                                                     guideTitle: String, easynewsLabel: String) {
    let guide = language.userGuideURL
    #expect(guide.host == "github.com")
    #expect(guide.path == "/Schrotty74/NZBPort-Downloader/blob/main/docs/\(filename)")
    #expect(Localization.string("Handbuch öffnen", language: language) == guideTitle)
    #expect(Localization.string("Usenet-Suchdienst", language: language) == easynewsLabel)
    #expect(Localization.string("Indexer", language: language) == "Indexer")
}

@MainActor @Test func transparentBackgroundUpdatesVisualEffectState() throws {
    func effectView(in view: NSView) -> NSVisualEffectView? {
        if let effect = view as? NSVisualEffectView { return effect }
        return view.subviews.lazy.compactMap { effectView(in: $0) }.first
    }

    let host = NSHostingView(rootView: RelayBackground(style: .translucent, colorTheme: .standard))
    host.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
    host.layoutSubtreeIfNeeded()
    let effect = try #require(effectView(in: host))
    #expect(effect.state == .active)

    host.rootView = RelayBackground(style: .system, colorTheme: .standard)
    host.layoutSubtreeIfNeeded()
    #expect(effectView(in: host) === effect)
    #expect(effect.state == .followsWindowActiveState)

    host.rootView = RelayBackground(style: .opaque, colorTheme: .standard)
    host.layoutSubtreeIfNeeded()
    #expect(effectView(in: host) == nil)

    host.rootView = RelayBackground(style: .translucent, colorTheme: .standard)
    host.layoutSubtreeIfNeeded()
    #expect(effectView(in: host)?.state == .active)
}

@MainActor @Test func transparencyOnlyChangesTheTransparentBackground() throws {
    func effects(_ style: NZBPortDownloader.BackgroundStyle, _ transparency: Double) -> [NSVisualEffectView] {
        func collect(_ view: NSView) -> [NSVisualEffectView] {
            (view as? NSVisualEffectView).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        let host = NSHostingView(rootView: RelayBackground(style: style, colorTheme: .standard, transparency: transparency))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        host.layoutSubtreeIfNeeded()
        return collect(host)
    }

    let middle = effects(.translucent, 0.5)
    #expect(middle.map(\.material) == [.sidebar])
    #expect(middle.first?.alphaValue == 1)
    let clear = effects(.translucent, 0.75)
    #expect(Set(clear.map(\.material)) == [.hudWindow, .sidebar])
    #expect(clear.first { $0.material == .sidebar }?.alphaValue == 0.5)
    #expect(effects(.system, 1).map(\.alphaValue) == [1])
    #expect(effects(.opaque, 1).isEmpty)
}

@MainActor @Test func transparencyIsStoredBackedUpAndKeptByOlderBackups() throws {
    let suite = "NZBPortDownloader.Transparency.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let appearance = AppearanceSettings(defaults: defaults)
    #expect(appearance.transparency == 0.5)
    appearance.background = .translucent
    appearance.transparency = 0.8
    #expect(AppearanceSettings(defaults: defaults).transparency == 0.8)

    let backup = DownloaderSettingsBackup(settings: UsenetSettings(), defaults: defaults,
                                          launchAtLogin: false, watchedFolderPath: nil)
    var older = try DownloaderSettingsBackup.decode(backup.encoded())
    older.backgroundTransparency = nil
    appearance.transparency = 0.2
    try DownloaderSettingsBackup.decode(older.encoded()).writePreferences(to: defaults)
    #expect(AppearanceSettings.transparency(in: defaults) == 0.2)
    try DownloaderSettingsBackup.decode(backup.encoded()).writePreferences(to: defaults)
    #expect(AppearanceSettings.transparency(in: defaults) == 0.8)
    DownloaderSettingsBackup.standard().writePreferences(to: defaults)
    #expect(AppearanceSettings.transparency(in: defaults) == 0.5)
    defaults.set(7.0, forKey: AppearanceSettings.transparencyKey)
    #expect(AppearanceSettings.transparency(in: defaults) == 1)
}

@MainActor @Test func transparencyMenuItemNeedsTheTransparentBackground() throws {
    let suite = "NZBPortDownloader.TransparencyMenu.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let appearance = AppearanceSettings(defaults: defaults)
    var opened = false
    let menu = AppearanceMenu(settings: appearance) { opened = true }
    let item = try #require(menu.makeItem().submenu?.items.first { $0.title == L("Transparenz …") })
    #expect(!menu.validateMenuItem(item))
    appearance.background = .translucent
    #expect(menu.validateMenuItem(item))
    _ = (item.target as? NSObject)?.perform(item.action)
    #expect(opened)
}
