import AppKit

enum SettingsWindowFrame {
    static func adjusted(_ frame: NSRect, height: CGFloat, within visible: NSRect) -> NSRect {
        let height = min(ceil(height), visible.height)
        let origin = min(max(frame.maxY - height, visible.minY), visible.maxY - height)
        return NSRect(x: frame.minX, y: origin, width: frame.width, height: height)
    }
}

@MainActor
struct CompactPageWindowLayout {
    let panel: DownloaderPanel
    private let previousFrame: NSRect
    private let previousMinimumSize: NSSize

    init?(compacting window: NSWindow, for panel: DownloaderPanel) {
        guard let contentSize = panel.compactContentSize else { return nil }
        self.panel = panel
        previousFrame = window.frame
        previousMinimumSize = window.minSize
        window.contentMinSize = NSSize(width: 340, height: 135)
        let content = NSRect(origin: .zero, size: contentSize)
        let size = window.frameRect(forContentRect: content).size
        let frame = NSRect(x: previousFrame.minX, y: previousFrame.maxY - size.height,
                           width: size.width, height: size.height)
        window.setFrame(frame, display: true)
    }

    func restore(_ window: NSWindow) {
        window.setFrame(previousFrame, display: true)
        window.minSize = previousMinimumSize
    }
}

