import DownloaderCore
import Foundation
import os

/// Collects received bytes from the download connections until the model picks them up.
final class ServerUsageRecorder: Sendable {
    private let pending = OSAllocatedUnfairLock<[UUID: Int64]>(initialState: [:])

    func add(_ bytes: Int, server: UUID) { pending.withLock { $0[server, default: 0] += Int64(bytes) } }

    func drain() -> [UUID: Int64] {
        pending.withLock { values in
            defer { values = [:] }
            return values
        }
    }
}

extension DirectDownloadsModel {
    static let serverUsageKey = "directServerUsage"

    static func savedServerUsage(in defaults: UserDefaults) -> [UUID: Int64] {
        let saved = defaults.dictionary(forKey: serverUsageKey) as? [String: Int64] ?? [:]
        return Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } })
    }

    func collectServerUsage() {
        let received = usageRecorder.drain()
        if !received.isEmpty { serverUsage.merge(received, uniquingKeysWith: +) }
    }

    func saveServerUsage() {
        collectServerUsage()
        let values = Dictionary(uniqueKeysWithValues: serverUsage.map { ($0.key.uuidString, $0.value) })
        if values.isEmpty { defaults.removeObject(forKey: Self.serverUsageKey) }
        else { defaults.set(values, forKey: Self.serverUsageKey) }
    }

    /// Without an id, all counters start over.
    func resetServerUsage(_ id: UUID? = nil) {
        collectServerUsage()
        if let id { serverUsage[id] = nil } else { serverUsage = [:] }
        saveServerUsage()
    }
}
