import Foundation
import Testing
@testable import NZBPortDownloader

@MainActor @Test func directUnpackAdmitsOtherDownloadsAndReusesFreedSlots() throws {
    let suite = "NZBPortDownloader.DirectUnpackTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let model = DirectDownloadsModel(defaults: defaults, directory: root)
    let first = UUID(), second = UUID(), third = UUID(), fourth = UUID()
    model.runningOrder = [first, second, third, fourth]
    for id in model.runningOrder { model.transfers[id] = .init() }

    #expect(model.activeJob == first)
    #expect(model.reserveDirectUnpackSlot(for: first))
    model.updateDirectUnpack(true, for: first)
    #expect(model.reserveDirectUnpackSlot(for: second))
    #expect(model.transfers[second]?.isDirectUnpacking == false)
    model.updateDirectUnpack(true, for: second)
    #expect(model.transfers[first]?.isDirectUnpacking == true)
    #expect(model.transfers[second]?.isDirectUnpacking == true)
    #expect(model.reserveDirectUnpackSlot(for: third))
    #expect(!model.reserveDirectUnpackSlot(for: fourth))

    model.updateDirectUnpack(false, for: third)
    model.transfers[fourth]?.isPausing = true
    #expect(!model.reserveDirectUnpackSlot(for: fourth))
    model.transfers[fourth]?.isPausing = false
    #expect(model.reserveDirectUnpackSlot(for: fourth))

    model.settings.directUnpackLimit = 1
    model.updateDirectUnpack(false, for: first)
    model.updateDirectUnpack(false, for: second)
    #expect(!model.reserveDirectUnpackSlot(for: first))
    model.updateDirectUnpack(false, for: fourth)
    #expect(model.reserveDirectUnpackSlot(for: first))

    model.runningOrder = [first, second]
    #expect(!model.shouldWaitForProcessingTurn(for: first, canDeliverPreparedRAR: false))
    #expect(model.shouldWaitForProcessingTurn(for: second, canDeliverPreparedRAR: false))
    #expect(!model.shouldWaitForProcessingTurn(for: second, canDeliverPreparedRAR: true))
}
