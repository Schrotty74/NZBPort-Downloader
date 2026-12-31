import AppKit
import Observation

/// Draws the queue progress on the Dock icon while downloads run.
@MainActor
final class DockProgress {
    private let view = DockProgressView()
    private var shownPercent: Int?

    func observe(_ downloads: DirectDownloadsModel) {
        let progress = withObservationTracking { downloads.queueProgress } onChange: { [weak self, weak downloads] in
            Task { @MainActor in
                // Transfers change several times per second.
                try? await Task.sleep(for: .seconds(1))
                if let downloads { self?.observe(downloads) }
            }
        }
        show(progress.map { Int(($0 * 100).rounded(.down)) })
    }

    private func show(_ percent: Int?) {
        guard percent != shownPercent else { return }
        shownPercent = percent
        let tile = NSApplication.shared.dockTile
        view.fraction = CGFloat(percent ?? 0) / 100
        tile.contentView = percent == nil ? nil : view
        tile.display()
    }
}

final class DockProgressView: NSView {
    var fraction: CGFloat = 0

    override func draw(_ dirtyRect: NSRect) {
        NSApplication.shared.applicationIconImage?.draw(in: bounds)
        let height = bounds.height * 0.09
        let track = NSRect(x: bounds.width * 0.14, y: bounds.height * 0.16, width: bounds.width * 0.72, height: height)
        NSColor.black.withAlphaComponent(0.65).setFill()
        NSBezierPath(roundedRect: track, xRadius: height / 2, yRadius: height / 2).fill()
        let inner = track.insetBy(dx: height * 0.18, dy: height * 0.18)
        let fill = NSRect(x: inner.minX, y: inner.minY,
                          width: max(inner.height, inner.width * min(max(fraction, 0), 1)), height: inner.height)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: fill, xRadius: fill.height / 2, yRadius: fill.height / 2).fill()
    }
}
