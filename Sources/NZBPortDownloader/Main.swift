import AppKit
import DownloaderCore
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    let downloads = DirectDownloadsModel()
    let appearance = AppearanceSettings()
    let language = LanguageSettings()
    let loginItem = LoginItemSettings()
    let watcher = WatchedNZBFolderMonitor()
    let mobileAccess = MobileDownloadsAccess()
    let feeds = RSSFeedMonitor()
    let history = DownloadHistoryController()
    private var receivedExternalInput = false
    private var statusSummary: NSMenuItem?
    private var speedMenuItem: NSMenuItem?
    private let dockProgress = DockProgress()
    private var window: NSWindow?
    private var historyWindow: NSWindow?
    private var fileListWindow: DownloadFileListWindow?
    private var compactWindowLayout: CompactPageWindowLayout?
    private var expandedSettingsFrame: (panel: DownloaderPanel, frame: NSRect)?
    private var onboardingWindowLayout: (frame: NSRect, minimum: NSSize)?
    private var desiredContentHeight: CGFloat = 0
    private var fitTask: Task<Void, Never>?
    private var resizedByUser = false
    private let mainWindowFrameName = "NZBPortDownloader.MainWindow"
    private var statusItem: NSStatusItem?
    private var showsAppTooltips = AppTooltips.isEnabled()
    private lazy var appearanceMenu = AppearanceMenu(settings: appearance) { [weak self] in self?.openPanel(.transparency) }
    private lazy var languageMenu = LanguageMenu(settings: language)
    private lazy var loginItemMenu = LoginItemMenu(settings: loginItem)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launchEvent = NSAppleEventManager.shared().currentAppleEvent
        let launchedAtLogin = launchEvent?.eventID == kAEOpenApplication &&
            launchEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        NSApp.appearance = appearance.mode.native
        buildMenu()
        buildStatusMenu()
        NotificationCenter.default.addObserver(
            self, selector: #selector(scheduleTooltipMenuRefresh), name: UserDefaults.didChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowMenuWillTrack(_:)), name: NSMenu.didBeginTrackingNotification, object: nil
        )
        appearance.onModeChange = { [weak self] in
            guard let self else { return }
            NSApp.appearance = self.appearance.mode.native
            self.window?.backgroundColor = self.appearance.theme.windowColor
        }
        language.onChange = { [weak self] in
            self?.buildMenu()
            self?.buildStatusMenu()
            self?.historyWindow?.title = L("Downloadverlauf")
            self?.fileListWindow?.title = L("NZB-Dateiliste")
        }
        loginItem.onError = { [weak self] error in
            self?.downloads.notice = Notice(text: "Autostart konnte nicht geändert werden: \(error.localizedDescription)", isError: true)
            self?.showWindow()
        }
        downloads.onInteractionRequired = { [weak self] in self?.openDownloadOverview() }
        history.downloadSize = { [weak downloads] in downloads?.declaredSize(for: $0) }
        history.nzbData = { [weak downloads] in try? downloads?.store.manifestData(for: $0) }
        history.isQueued = { [weak downloads] id in downloads?.jobs.contains { $0.id == id && $0.state != .finished } == true }
        history.addDownload = { [weak downloads] in downloads?.downloadAgain($0, nzb: $1) ?? false }
        history.restoreExistingJobs(downloads.jobs)
        dockProgress.observe(downloads)
        downloads.completedReleaseTitles = { [weak history] in history?.completedReleaseTitles ?? [] }
        UNUserNotificationCenter.current().delegate = self
        downloads.onTerminalJob = { [weak self] job in self?.history.recordTerminal(job) }
        watcher.onFiles = { [weak self] files in self?.downloads.addWatched(files) }
        watcher.onError = { [weak self] error in self?.downloads.notice = Notice(error: error) }
        downloads.refreshHandlerRegistration()
        watcher.restore()
        mobileAccess.startIfEnabled(downloads: downloads)
        downloads.startNextAutomaticJob()
        feeds.start(downloads: downloads)
        let eventID = launchEvent?.eventID
        let openingItems = eventID == UInt32(kAEOpenDocuments) || eventID == UInt32(kAEGetURL)
        if !launchedAtLogin, !openingItems {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.receivedExternalInput, self.window == nil else { return }
                self.showWindow()
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        loginItem.refresh()
        downloads.refreshHandlerRegistration()
        mobileAccess.refreshAddresses()
    }

    func applicationWillTerminate(_ notification: Notification) {
        mobileAccess.stop()
        downloads.saveServerUsage()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    private func aboutItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Über NZBPort Downloader"), action: #selector(showAbout), keyEquivalent: "")
        item.setAppMenuSymbol(WindowOptionsEntry.about.symbol)
        item.toolTip = AppTooltips.text(L("Zeigt Versionsinformationen und Updates."))
        item.target = self
        return item
    }

    @objc private func showAbout() {
        openPanel(.about)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let inputs = urls.filter {
            $0.scheme?.lowercased() == "nzblnk" || ($0.isFileURL && $0.pathExtension.lowercased() == "nzb")
        }
        guard !inputs.isEmpty else { return }
        receivedExternalInput = true
        downloads.add(inputs, background: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func showWindow() {
        if window == nil {
            let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
            var size = RelayTheme.windowSize
            if let visibleFrame = NSScreen.main?.visibleFrame {
                size.height = min(size.height, NSWindow.contentRect(forFrameRect: visibleFrame, styleMask: style).height)
            }
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
            window.title = "NZBPort Downloader"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = false
            window.isOpaque = false
            window.backgroundColor = appearance.theme.windowColor
            window.isReleasedWhenClosed = false
            let hostingView = NSHostingView(rootView: RelayRootView(
                model: downloads, appearance: appearance, language: language, loginItem: loginItem,
                watcher: watcher, history: history, mobileAccess: mobileAccess, feeds: feeds,
                applyBackup: { [weak self] in self?.applyBackup($0) },
                resetSettings: { [weak self] in self?.applyBackup(.standard(), startsOnboarding: true) },
                resetApp: { [weak self] in self?.resetApp() },
                openPanel: { [weak self] in self?.openPanel($0) },
                goBack: { [weak self] in self?.openDownloadOverview() },
                openHistory: { [weak self] in self?.openHistory() },
                openFileList: { [weak self] job in self?.openFileList(job) },
                fitContent: { [weak self] height in self?.scheduleWindowFit(height) },
                fitOnboarding: { [weak self] height in self?.scheduleOnboardingFit(height) },
                fitSettings: { [weak self] panel, overflow in self?.scheduleSettingsFit(panel, overflow: overflow) }
            ))
            hostingView.sizingOptions = []
            window.contentView = hostingView
            window.minSize = RelayTheme.minimumWindowSize
            resizedByUser = window.setFrameUsingName(mainWindowFrameName)
            if !resizedByUser { window.center() }
            window.delegate = self
            self.window = window
        }
        updateCompactWindowLayout()
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
        fitWindowToContent()
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func updateCompactWindowLayout() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        let panel = downloads.showsOnboarding ? nil : downloads.settingsPage
        if let expandedSettingsFrame, expandedSettingsFrame.panel != panel {
            window.setFrame(expandedSettingsFrame.frame, display: true)
            self.expandedSettingsFrame = nil
        }
        guard compactWindowLayout?.panel != panel else { return }
        compactWindowLayout?.restore(window)
        compactWindowLayout = panel.flatMap { CompactPageWindowLayout(compacting: window, for: $0) }
    }

    private func scheduleOnboardingFit(_ contentHeight: CGFloat?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, self.downloads.showsOnboarding == (contentHeight != nil) else { return }
            if let contentHeight {
                guard !window.styleMask.contains(.fullScreen), let screen = window.screen ?? NSScreen.main else { return }
                if self.onboardingWindowLayout == nil {
                    self.updateCompactWindowLayout()
                    self.onboardingWindowLayout = (window.frame, window.minSize)
                }
                var frame = window.frame
                let content = NSRect(x: 0, y: 0, width: frame.width, height: ceil(contentHeight))
                let visible = screen.visibleFrame
                let height = min(window.frameRect(forContentRect: content).height, visible.height)
                window.minSize.height = height
                guard abs(frame.height - height) >= 1 else { return }
                frame.origin.y = min(max(frame.maxY - height, visible.minY), visible.maxY - height)
                frame.size.height = height
                window.setFrame(frame, display: true)
            } else if let layout = self.onboardingWindowLayout {
                let minimum = NSSize(width: max(layout.minimum.width, RelayTheme.minimumWindowSize.width),
                                     height: max(layout.minimum.height, RelayTheme.minimumWindowSize.height))
                window.minSize = minimum
                if !window.styleMask.contains(.fullScreen) {
                    let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? layout.frame
                    let frame = SettingsWindowFrame.adjusted(layout.frame,
                        height: max(layout.frame.height, minimum.height), within: visible)
                    window.setFrame(frame, display: true)
                }
                self.onboardingWindowLayout = nil
                self.updateCompactWindowLayout()
                self.fitWindowToContent()
            }
        }
    }

    private func scheduleSettingsFit(_ panel: DownloaderPanel, overflow: CGFloat) {
        guard overflow.isFinite, let window else { return }
        let desiredHeight = window.frame.height + overflow
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.downloads.settingsPage == panel, !self.downloads.showsOnboarding,
                  !window.styleMask.contains(.fullScreen), let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
            let frame = SettingsWindowFrame.adjusted(window.frame, height: desiredHeight, within: visible)
            guard frame.height > window.frame.height + 1 else { return }
            if self.compactWindowLayout == nil && self.expandedSettingsFrame == nil {
                self.expandedSettingsFrame = (panel, window.frame)
            }
            window.setFrame(frame, display: true)
        }
    }

    private func scheduleWindowFit(_ height: CGFloat) {
        let rounded = ceil(height)
        guard rounded.isFinite, rounded > 0, rounded != desiredContentHeight else { return }
        desiredContentHeight = rounded
        guard !resizedByUser, fitTask == nil else { return }
        // AppKit frame changes can force layout; apply them after SwiftUI finishes this pass.
        fitTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) }
            catch { return }
            self?.fitTask = nil
            self?.fitWindowToContent()
        }
    }

    private func fitWindowToContent() {
        guard !downloads.showsOnboarding, downloads.settingsPage == nil, !resizedByUser, desiredContentHeight > 0,
              let window, window.isVisible, !window.isMiniaturized, !window.styleMask.contains(.fullScreen),
              let visibleFrame = window.screen?.visibleFrame else { return }
        var frame = window.frame
        let contentRect = NSRect(x: 0, y: 0, width: frame.width, height: ceil(desiredContentHeight))
        let desiredHeight = NSWindow.frameRect(forContentRect: contentRect, styleMask: window.styleMask).height
        let height = min(max(desiredHeight, window.minSize.height), visibleFrame.height)
        guard abs(height - frame.height) >= 2 else { return }
        let top = frame.maxY
        frame.size.height = height
        frame.origin.y = min(max(top - height, visibleFrame.minY), visibleFrame.maxY - height)
        window.setFrame(frame, display: true)
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        if !downloads.showsOnboarding && downloads.settingsPage?.compactContentSize == nil &&
            compactWindowLayout == nil && expandedSettingsFrame == nil {
            resizedByUser = true
        }
    }

    func windowDidEndLiveResize(_ notification: Notification) { saveMainWindowFrame() }

    func windowDidMove(_ notification: Notification) { saveMainWindowFrame() }

    func windowDidExitFullScreen(_ notification: Notification) { updateCompactWindowLayout() }

    private func saveMainWindowFrame() {
        guard !downloads.showsOnboarding, onboardingWindowLayout == nil,
              downloads.settingsPage?.compactContentSize == nil, compactWindowLayout == nil, expandedSettingsFrame == nil,
              resizedByUser, let window, window.isVisible, !window.inLiveResize,
              !window.isMiniaturized, !window.styleMask.contains(.fullScreen) else { return }
        window.saveFrame(usingName: mainWindowFrameName)
    }

    func windowWillClose(_ notification: Notification) {
        fitTask?.cancel()
        fitTask = nil
    }

    @objc private func openFiles() { openDownloadOverview(); downloads.chooseFiles() }
    @objc private func openCategories() { openPanel(.categories) }

    @objc private func openIndexers() { openPanel(.indexers) }

    @objc private func openFeeds() { openPanel(.rss) }

    @objc private func pasteLink() { downloads.pasteLink(background: true) }

    @objc private func openHistory() {
        if historyWindow == nil {
            historyWindow = DownloadHistoryView(controller: history, appearance: appearance, language: language).makeWindow()
        }
        historyWindow?.deminiaturize(nil)
        historyWindow?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func openFileList(_ job: DirectDownloadJob) {
        let reopensSameJob = downloads.inspectedJob?.id == job.id
        downloads.inspectedJob = job
        if fileListWindow == nil {
            fileListWindow = DownloadFileListView(model: downloads, appearance: appearance, language: language).makeWindow()
        }
        fileListWindow?.deminiaturize(nil)
        if reopensSameJob { fileListWindow?.fitToLoadedColumns() }
        fileListWindow?.makeKeyAndOrderFront(nil)
    }

    private func openPanel(_ panel: DownloaderPanel) {
        downloads.settingsPage = panel
        showWindow()
    }

    private func openDownloadOverview() {
        downloads.settingsPage = nil
        showWindow()
    }

    private func resetApp() {
        Task { [weak self] in
            guard let self, await self.downloads.resetDownloadData() else { return }
            do { try self.history.clearHistory() }
            catch {
                self.downloads.notice = Notice(error: error)
                return
            }
            if let identifier = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: identifier)
            }
            self.downloads.resetServerUsage()
            NSWindow.removeFrame(usingName: self.mainWindowFrameName)
            self.resizedByUser = false
            self.applyBackup(.standard(), startsOnboarding: true)
            if let window = self.window, !window.styleMask.contains(.fullScreen) {
                window.setContentSize(RelayTheme.windowSize)
                window.center()
            }
        }
    }

    private func applyBackup(_ backup: DownloaderSettingsBackup, startsOnboarding: Bool = false) {
        guard downloads.applySettings(backup.usenet) else { return }
        feeds.forget(except: downloads.settings.rssFeeds)
        backup.writePreferences()
        history.reloadPreference()
        appearance.mode = backup.appearance
        appearance.theme = backup.colorTheme
        appearance.background = backup.backgroundStyle
        appearance.transparency = AppearanceSettings.transparency(in: .standard)
        language.selection = backup.language
        mobileAccess.restoreConfiguration(backup.mobileAccess, downloads: downloads)
        let mustChooseFolder = watcher.restoreBackupPath(backup.watchedFolderPath)
        loginItem.setEnabled(backup.launchAtLogin)
        if mustChooseFolder, downloads.notice == nil {
            downloads.notice = Notice(text: "Wähle den überwachten NZB-Ordner erneut aus.", isError: false)
        }
        if startsOnboarding {
            downloads.restartOnboarding(resetCompletion: true)
            updateCompactWindowLayout()
        }
    }

    @objc private func windowMenuWillTrack(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        DownloaderSettingsMenu.applySymbols(to: menu)
        if let settings = menu.items.first(where: { $0.title == WindowOptionsEntry.settings.title })?.submenu {
            DownloaderSettingsMenu.applySymbols(to: settings)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === statusItem?.menu { loginItem.refresh() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        updateSpeedMenu()
        let count = downloads.jobs.filter { $0.state != .finished && $0.state != .failed }.count
            + downloads.pendingIntakes.count + (downloads.categorySelection == nil ? 0 : 1)
            + (downloads.currentIntake == nil ? 0 : 1) + (downloads.duplicateIntake == nil ? 0 : 1)
        if downloads.settings.queuePaused {
            statusSummary?.title = L("Warteschlange pausiert")
        } else if count == 0 {
            statusSummary?.title = L("Warteschlange leer")
        } else {
            let speed = ByteCountFormatter.string(fromByteCount: downloads.downloadBytesPerSecond ?? 0, countStyle: .decimal)
            statusSummary?.title = L("In der Warteschlange: \(count) · \(speed)/s")
        }
    }

    private func makeSpeedMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Geschwindigkeit"), action: nil, keyEquivalent: "")
        item.toolTip = AppTooltips.text(L("Begrenzt die Downloadgeschwindigkeit."))
        item.setAppMenuSymbol("speedometer")
        let menu = NSMenu(title: item.title)
        menu.autoenablesItems = false
        for percent in UsenetSettings.speedSteps {
            let entry = NSMenuItem(title: "\(percent) %", action: #selector(selectSpeed(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = percent
            menu.addItem(entry)
        }
        item.submenu = menu
        return item
    }

    private func updateSpeedMenu() {
        guard let item = speedMenuItem else { return }
        let available = downloads.settings.lineSpeed > 0
        let active = downloads.settings.activeSpeedPercent()
        item.title = if !available { L("Geschwindigkeit (Leitung nicht eingetragen)") }
            else if let end = downloads.speedScheduleEnd { L("Geschwindigkeit: \(active) % bis \(end)") }
            else { L("Geschwindigkeit: \(active) %") }
        for entry in item.submenu?.items ?? [] {
            entry.isEnabled = available
            entry.state = available && entry.tag == active ? .on : .off
        }
    }

    @objc private func selectSpeed(_ sender: NSMenuItem) { downloads.setActiveSpeedPercent(sender.tag) }

    @objc private func openWindow() { openDownloadOverview() }

    private func buildStatusMenu() {
        let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(named: "BrandMark")
            image?.size = NSSize(width: 18, height: 18)
            image?.isTemplate = true
            button.image = image
            button.toolTip = AppTooltips.text("NZBPort Downloader")
            button.setAccessibilityLabel("NZBPort Downloader")
        }
        let menu = NSMenu()
        menu.delegate = self
        let summary = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        summary.isEnabled = false
        menu.addItem(summary)
        menu.addItem(.separator())
        statusSummary = summary
        for (title, icon, action, help) in [
            (L("NZBPort Downloader öffnen"), "macwindow", #selector(openWindow),
             L("Öffnet die Downloadübersicht.")),
            (L("NZB-Dateien öffnen …"), "doc.badge.plus", #selector(openFiles),
             L("Wählt NZB-Dateien für den Import.")),
            (L("Aus Zwischenablage hinzufügen"), "doc.on.clipboard", #selector(pasteLink),
             L("Importiert einen NZBlnk oder kopierte Usenet-Angaben.")),
            (L("Kategorien …"), "folder", #selector(openCategories),
             L("Verwaltet Kategorien, Zielordner und Titelregeln.")),
            (L("Suchdienste"), "magnifyingglass", #selector(openIndexers),
             L("Legt fest, welche Dienste in welcher Reihenfolge suchen.")),
            (L("RSS-Abos"), "dot.radiowaves.up.forward", #selector(openFeeds),
             L("Verwaltet abonnierte RSS-Feeds deiner Indexer.")),
            (L("Downloadverlauf"), "clock", #selector(openHistory),
             L("Öffnet den Verlauf der Downloads."))
        ] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.toolTip = AppTooltips.text(help)
            entry.setAppMenuSymbol(icon)
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let speed = makeSpeedMenuItem()
        speedMenuItem = speed
        menu.addItem(speed)
        let settings = NSMenuItem(title: L("Einstellungen"), action: nil, keyEquivalent: "")
        settings.toolTip = AppTooltips.text(L("Öffnet die Einstellungen der App."))
        settings.setAppMenuSymbol(WindowOptionsEntry.settings.symbol)
        let settingsMenu = NSHostingMenu(rootView: DownloaderSettingsMenu(
            model: downloads, watcher: watcher, history: history,
            appearance: appearance, language: language, loginItem: loginItem
        ) { [weak self] in
            self?.openPanel($0)
        })
        DownloaderSettingsMenu.applySymbols(to: settingsMenu)
        settings.submenu = settingsMenu
        menu.addItem(settings)
        menu.addItem(aboutItem())
        menu.addItem(.separator())
        menu.addItem(withTitle: L("NZBPort Downloader beenden"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").toolTip = AppTooltips.text(L("Beendet NZBPort Downloader."))
        item.menu = menu
        statusItem = item
        menuNeedsUpdate(menu)
    }

    @objc private func toggleAppTooltips() {
        UserDefaults.standard.set(!AppTooltips.isEnabled(), forKey: AppTooltips.preferenceKey)
    }

    @objc nonisolated private func scheduleTooltipMenuRefresh() {
        Task { @MainActor [weak self] in self?.refreshTooltipMenus() }
    }

    private func refreshTooltipMenus() {
        let enabled = AppTooltips.isEnabled()
        guard enabled != showsAppTooltips else { return }
        showsAppTooltips = enabled
        buildMenu()
        buildStatusMenu()
    }

    private func buildMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        menu.addItem(appItem)
        let appMenu = NSMenu()
        let settings = NSMenuItem(title: L("Einstellungen"), action: nil, keyEquivalent: "")
        settings.toolTip = AppTooltips.text(L("Öffnet die Einstellungen der App."))
        let settingsMenu = NSMenu(title: settings.title)
        settings.setAppMenuSymbol(WindowOptionsEntry.settings.symbol)
        let switches = NSMenuItem(title: L("Schalter"), action: nil, keyEquivalent: "")
        switches.toolTip = AppTooltips.text(L("Schaltet einzelne App-Funktionen ein oder aus."))
        let switchMenu = NSMenu(title: switches.title)
        loginItemMenu.addItems(to: switchMenu)
        let tooltips = NSMenuItem(title: L("Tooltips anzeigen"), action: #selector(toggleAppTooltips), keyEquivalent: "")
        tooltips.target = self
        tooltips.state = AppTooltips.isEnabled() ? .on : .off
        tooltips.toolTip = AppTooltips.text(L("Zeigt Kurzhinweise, wenn der Mauszeiger über einer Schaltfläche steht."))
        switchMenu.addItem(tooltips)
        switches.submenu = switchMenu
        settingsMenu.addItem(switches)
        settingsMenu.addItem(languageMenu.makeItem())
        settingsMenu.addItem(appearanceMenu.makeItem())
        DownloaderSettingsMenu.applySymbols(to: settingsMenu)
        settings.submenu = settingsMenu
        appMenu.addItem(settings)
        appMenu.addItem(aboutItem())
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("NZBPort Downloader beenden"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").toolTip = AppTooltips.text(L("Beendet NZBPort Downloader."))
        appItem.submenu = appMenu

        let fileItem = NSMenuItem()
        menu.addItem(fileItem)
        let fileMenu = NSMenu(title: L("Ablage"))
        let open = NSMenuItem(title: L("NZB-Dateien öffnen …"), action: #selector(openFiles), keyEquivalent: "o")
        open.target = self
        open.toolTip = AppTooltips.text(L("Wählt NZB-Dateien für den Import."))
        fileMenu.addItem(open)
        fileMenu.addItem(withTitle: L("Fenster schließen"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
            .toolTip = AppTooltips.text(L("Schließt das aktive Fenster."))
        fileItem.submenu = fileMenu

        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: L("Hilfe"))
        let guide = NSMenuItem(title: L("Handbuch öffnen"), action: #selector(openUserGuide), keyEquivalent: "")
        guide.target = self
        guide.setAppMenuSymbol("book")
        helpMenu.addItem(guide)
        helpItem.submenu = helpMenu
        menu.addItem(helpItem)
        NSApplication.shared.mainMenu = menu
        NSApplication.shared.helpMenu = helpMenu
    }

    @objc private func openUserGuide() {
        NSWorkspace.shared.open(language.effectiveLanguage.userGuideURL)
    }
}

@main
enum NZBPortDownloaderMain {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
