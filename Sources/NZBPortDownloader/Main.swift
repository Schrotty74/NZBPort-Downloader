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
    let history = DownloadHistoryController()
    private var receivedExternalInput = false
    private var statusSummary: NSMenuItem?
    private var window: NSWindow?
    private var historyWindow: NSWindow?
    private var fileListWindow: NSWindow?
    private var desiredContentHeight: CGFloat = 0
    private var fitTask: Task<Void, Never>?
    private var resizedByUser = false
    private let mainWindowFrameName = "NZBPortDownloader.MainWindow"
    private var statusItem: NSStatusItem?
    private lazy var appearanceMenu = AppearanceMenu(settings: appearance)
    private lazy var languageMenu = LanguageMenu(settings: language)
    private lazy var loginItemMenu = LoginItemMenu(settings: loginItem)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launchEvent = NSAppleEventManager.shared().currentAppleEvent
        let launchedAtLogin = launchEvent?.eventID == kAEOpenApplication &&
            launchEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        buildMenu()
        buildStatusMenu()
        appearance.onModeChange = { [weak self] in
            guard let self else { return }
            self.window?.appearance = self.appearance.mode.native
            self.window?.backgroundColor = self.appearance.theme.windowColor
            self.historyWindow?.appearance = self.appearance.mode.native
            self.fileListWindow?.appearance = self.appearance.mode.native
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
        downloads.onInteractionRequired = { [weak self] in self?.showWindow() }
        history.restoreExistingJobs(downloads.jobs)
        UNUserNotificationCenter.current().delegate = self
        downloads.onTerminalJob = { [weak self] job in self?.history.recordTerminal(job) }
        watcher.onFiles = { [weak self] files in self?.downloads.addWatched(files) }
        watcher.onError = { [weak self] error in self?.downloads.notice = Notice(error: error) }
        downloads.refreshHandlerRegistration()
        watcher.restore()
        mobileAccess.startIfEnabled(downloads: downloads)
        downloads.startNextAutomaticJob()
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

    func applicationWillTerminate(_ notification: Notification) { mobileAccess.stop() }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    private func aboutItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Über NZBPort Downloader"), action: #selector(showAbout), keyEquivalent: "")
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
        return true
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
            window.appearance = appearance.mode.native
            window.isReleasedWhenClosed = false
            window.minSize = RelayTheme.minimumWindowSize
            let hostingView = NSHostingView(rootView: RelayRootView(
                model: downloads, appearance: appearance, language: language, loginItem: loginItem,
                watcher: watcher, history: history, mobileAccess: mobileAccess, applyBackup: { [weak self] in self?.applyBackup($0) },
                openHistory: { [weak self] in self?.openHistory() },
                openFileList: { [weak self] job in self?.openFileList(job) },
                fitContent: { [weak self] height in self?.scheduleWindowFit(height) }
            ))
            hostingView.sizingOptions = []
            window.contentView = hostingView
            resizedByUser = window.setFrameUsingName(mainWindowFrameName)
            if !resizedByUser { window.center() }
            window.delegate = self
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        fitWindowToContent()
        NSApplication.shared.activate(ignoringOtherApps: true)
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
        guard !resizedByUser, desiredContentHeight > 0,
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

    func windowWillStartLiveResize(_ notification: Notification) { resizedByUser = true }

    func windowDidEndLiveResize(_ notification: Notification) { saveMainWindowFrame() }

    func windowDidMove(_ notification: Notification) { saveMainWindowFrame() }

    private func saveMainWindowFrame() {
        guard resizedByUser, let window, window.isVisible, !window.inLiveResize,
              !window.isMiniaturized, !window.styleMask.contains(.fullScreen) else { return }
        window.saveFrame(usingName: mainWindowFrameName)
    }

    func windowWillClose(_ notification: Notification) {
        fitTask?.cancel()
        fitTask = nil
    }

    @objc private func openFiles() { showWindow(); downloads.chooseFiles() }
    @objc private func openCategories() {
        showWindow()
        downloads.showsCategories = true
    }

    @objc private func openIndexers() {
        showWindow()
        downloads.showsIndexers = true
    }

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
        downloads.inspectedJob = job
        if fileListWindow == nil {
            fileListWindow = DownloadFileListView(model: downloads, appearance: appearance, language: language).makeWindow()
        }
        fileListWindow?.deminiaturize(nil)
        fileListWindow?.makeKeyAndOrderFront(nil)
    }

    private func openPanel(_ panel: DownloaderPanel) {
        showWindow()
        downloads.panel = panel
    }

    private func applyBackup(_ backup: DownloaderSettingsBackup) {
        guard downloads.applySettings(backup.usenet) else { return }
        backup.writePreferences()
        history.reloadPreference()
        appearance.mode = backup.appearance
        appearance.theme = backup.colorTheme
        appearance.background = backup.backgroundStyle
        language.selection = backup.language
        mobileAccess.restoreConfiguration(backup.mobileAccess, downloads: downloads)
        let mustChooseFolder = watcher.restoreBackupPath(backup.watchedFolderPath)
        loginItem.setEnabled(backup.launchAtLogin)
        if mustChooseFolder, downloads.notice == nil {
            downloads.notice = Notice(text: "Wähle den überwachten NZB-Ordner erneut aus.", isError: false)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === statusItem?.menu { loginItem.refresh() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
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

    @objc private func openWindow() { showWindow() }

    private func buildStatusMenu() {
        let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(named: "BrandMark")
            image?.size = NSSize(width: 18, height: 18)
            image?.isTemplate = true
            button.image = image
            button.toolTip = "NZBPort Downloader"
            button.setAccessibilityLabel("NZBPort Downloader")
        }
        let menu = NSMenu()
        menu.delegate = self
        let summary = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        summary.isEnabled = false
        menu.addItem(summary)
        menu.addItem(.separator())
        statusSummary = summary
        for (title, icon, action) in [
            (L("NZBPort Downloader öffnen"), "macwindow", #selector(openWindow)),
            (L("NZB-Dateien öffnen …"), "doc.badge.plus", #selector(openFiles)),
            (L("NZBlnk aus Zwischenablage"), "doc.on.clipboard", #selector(pasteLink)),
            (L("Kategorien …"), "folder", #selector(openCategories)),
            (L("Suchdienste"), "magnifyingglass", #selector(openIndexers)),
            (L("Downloadverlauf"), "clock", #selector(openHistory))
        ] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let settings = NSMenuItem(title: L("Einstellungen"), action: nil, keyEquivalent: "")
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        settings.submenu = NSHostingMenu(rootView: DownloaderSettingsMenu(
            model: downloads, watcher: watcher, appearance: appearance, language: language, loginItem: loginItem
        ) { [weak self] in
            self?.openPanel($0)
        })
        menu.addItem(settings)
        menu.addItem(aboutItem())
        menu.addItem(.separator())
        menu.addItem(withTitle: L("NZBPort Downloader beenden"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
        menuNeedsUpdate(menu)
    }

    private func buildMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        menu.addItem(appItem)
        let appMenu = NSMenu()
        let settings = NSMenuItem(title: L("Einstellungen"), action: nil, keyEquivalent: "")
        let settingsMenu = NSMenu(title: settings.title)
        settingsMenu.addItem(languageMenu.makeItem())
        settingsMenu.addItem(loginItemMenu.makeItem())
        settingsMenu.addItem(appearanceMenu.makeItem())
        settings.submenu = settingsMenu
        appMenu.addItem(settings)
        appMenu.addItem(aboutItem())
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("NZBPort Downloader beenden"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let fileItem = NSMenuItem()
        menu.addItem(fileItem)
        let fileMenu = NSMenu(title: L("Ablage"))
        let open = NSMenuItem(title: L("NZB-Dateien öffnen …"), action: #selector(openFiles), keyEquivalent: "o")
        open.target = self
        fileMenu.addItem(open)
        fileMenu.addItem(withTitle: L("Fenster schließen"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        NSApplication.shared.mainMenu = menu
    }
}

@main
enum NZBPortDownloaderMain {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
