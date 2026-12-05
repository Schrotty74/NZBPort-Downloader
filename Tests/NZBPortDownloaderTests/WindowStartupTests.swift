import AppKit
import SwiftUI
import Testing
@testable import NZBRelay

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
        applyBackup: { _ in }, fitContent: { _ in }
    ))
    host.sizingOptions = []
    window.contentView = host

    func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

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
