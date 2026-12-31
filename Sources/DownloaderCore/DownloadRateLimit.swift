import Foundation

/// One limit shared by all NNTP connections. Lanes wait after each article.
// shortcut: paces whole articles, so very low limits arrive in steps; pace the socket reads if that matters.
public actor DownloadRateLimit {
    public static let shared = DownloadRateLimit()
    private var bytesPerSecond: Double?
    private var nextFree = 0.0
    private var generation = 0

    public init() {}

    public func set(bytesPerSecond: Double?) {
        let value = bytesPerSecond.flatMap { $0 > 0 ? $0 : nil }
        guard value != self.bytesPerSecond else { return }
        self.bytesPerSecond = value
        nextFree = 0
        generation += 1
    }

    public func consume(_ bytes: Int) async throws {
        guard let bytesPerSecond else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let ready = max(now, nextFree) + Double(bytes) / bytesPerSecond
        nextFree = ready
        let reserved = generation
        // Short sleeps so that a changed limit releases waiting connections at once.
        while generation == reserved {
            let remaining = ready - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return }
            try await Task.sleep(for: .seconds(min(remaining, 0.2)))
        }
    }
}
