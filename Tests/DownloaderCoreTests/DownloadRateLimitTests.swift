import DownloaderCore
import Foundation
import Testing

@Test func rateLimitPacesArticlesAndReleasesWaitersWhenRemoved() async throws {
    let limit = DownloadRateLimit()
    await limit.set(bytesPerSecond: 1_000_000)
    let clock = ContinuousClock()
    let paced = try await clock.measure {
        try await limit.consume(200_000)
        try await limit.consume(200_000)
    }
    #expect(paced >= .milliseconds(390))

    await limit.set(bytesPerSecond: 1)
    let waiting = Task { try await limit.consume(1_000_000) }
    try await Task.sleep(for: .milliseconds(100))
    await limit.set(bytesPerSecond: nil)
    let released = try await clock.measure { try await waiting.value }
    #expect(released < .seconds(2))
}
