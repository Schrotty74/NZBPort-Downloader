import Foundation

/// Shares physical NNTP connection limits between download runs that use the same server snapshot.
/// Pass the same budget and identically ordered server pools to runs in an active pair.
public actor DownloadConnectionBudget {
    public struct Lease: Sendable {
        private let budget: DownloadConnectionBudget
        private let id: UUID

        fileprivate init(budget: DownloadConnectionBudget, id: UUID) {
            self.budget = budget
            self.id = id
        }

        /// Releases this permit once. Call only after closing the associated NNTP source.
        public func release() async { await budget.release(id) }
    }

    private struct Waiter {
        let id: UUID
        let serverIndex: Int
        let generation: UInt64
        let isLookahead: Bool
        let continuation: CheckedContinuation<Lease, any Error>
    }

    private let limits: [Int]
    private var active: [UUID: Int] = [:]
    private var counts: [Int]
    private var waiters: [Waiter] = []
    private var lastGeneration: UInt64 = 0
    private var promotedThroughGeneration: UInt64 = 0

    /// `serverLimits` must match the order and capacities of the shared immutable `ServerPool` snapshot.
    public init(serverLimits: [Int]) {
        self.limits = serverLimits.map { min(max($0, 1), 15) }
        self.counts = Array(repeating: 0, count: serverLimits.count)
    }

    /// Allocates a monotonically increasing identity for a speculative follow-up run.
    public func beginLookaheadGeneration() -> UInt64 {
        lastGeneration &+= 1
        return lastGeneration
    }

    /// Promotes this speculative run to primary priority. Later generations remain speculative.
    public func promoteLookahead(generation: UInt64) {
        promotedThroughGeneration = max(promotedThroughGeneration, generation)
        for serverIndex in limits.indices { drain(serverIndex: serverIndex) }
    }

    func acquire(serverIndex: Int, isLookahead: Bool, generation: UInt64) async throws -> Lease {
        guard limits.indices.contains(serverIndex) else { throw BudgetError.invalidServerIndex }
        try Task.checkCancellation()
        let id = UUID()
        if counts[serverIndex] < limits[serverIndex],
           !hasPrimaryWaiter(serverIndex: serverIndex) {
            return grant(id: id, serverIndex: serverIndex)
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters.append(Waiter(id: id, serverIndex: serverIndex, generation: generation,
                                      isLookahead: isLookahead, continuation: continuation))
                drain(serverIndex: serverIndex)
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    func acquireAvailable(serverIndex: Int, upTo maximum: Int) throws -> [Lease] {
        try Task.checkCancellation()
        guard limits.indices.contains(serverIndex) else { throw BudgetError.invalidServerIndex }
        guard !hasPrimaryWaiter(serverIndex: serverIndex) else { return [] }
        let count = min(maximum, limits[serverIndex] - counts[serverIndex])
        guard count > 0 else { return [] }
        return (0..<count).map { _ in grant(id: UUID(), serverIndex: serverIndex) }
    }

    func shouldYieldLookahead(serverIndex: Int, generation: UInt64) -> Bool {
        guard limits.indices.contains(serverIndex), isSpeculative(generation: generation, isLookahead: true) else {
            return false
        }
        return hasPrimaryWaiter(serverIndex: serverIndex)
    }

    private func isSpeculative(generation: UInt64, isLookahead: Bool) -> Bool {
        isLookahead && generation > promotedThroughGeneration
    }

    private func isPrimary(_ waiter: Waiter) -> Bool {
        !isSpeculative(generation: waiter.generation, isLookahead: waiter.isLookahead)
    }

    private func hasPrimaryWaiter(serverIndex: Int) -> Bool {
        waiters.contains { $0.serverIndex == serverIndex && isPrimary($0) }
    }

    private func grant(id: UUID, serverIndex: Int) -> Lease {
        counts[serverIndex] += 1
        active[id] = serverIndex
        return Lease(budget: self, id: id)
    }

    private func release(_ id: UUID) {
        guard let serverIndex = active.removeValue(forKey: id) else { return }
        counts[serverIndex] -= 1
        drain(serverIndex: serverIndex)
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
        drain(serverIndex: waiter.serverIndex)
    }

    private func drain(serverIndex: Int) {
        guard counts[serverIndex] < limits[serverIndex] else { return }
        let eligible = waiters.indices.filter { waiters[$0].serverIndex == serverIndex }
        guard let selected = eligible.min(by: {
            let leftPrimary = isPrimary(waiters[$0])
            let rightPrimary = isPrimary(waiters[$1])
            if leftPrimary != rightPrimary { return leftPrimary }
            return $0 < $1
        }) else { return }
        let waiter = waiters.remove(at: selected)
        waiter.continuation.resume(returning: grant(id: waiter.id, serverIndex: serverIndex))
        drain(serverIndex: serverIndex)
    }

    private enum BudgetError: Error { case invalidServerIndex }
}
