import Foundation
import Testing
@testable import DownloaderCore

private func manifest(_ files: [(String, Int64)]) throws -> DirectNZB {
    let xml = files.enumerated().map { index, file in
        "<file subject='&quot;\(file.0)&quot;'><segments><segment bytes='\(file.1)' number='1'>a\(index)@invalid</segment></segments></file>"
    }
    return try DirectNZB(data: Data(("<nzb>" + xml.joined() + "</nzb>").utf8))
}

private func job(_ destination: String = "/nonexistent/target") -> DirectDownloadJob {
    var job = DirectDownloadJob(title: "Fixture", destination: URL(fileURLWithPath: destination))
    job.downloadDestination = URL(fileURLWithPath: "/nonexistent/raw")
    job.usesDownloadWorkspace = true
    return job
}

@Test func archivesNeedRoomForTheDownloadAndTheUnpackedFiles() throws {
    func shortage(_ name: String, free: Int64, mode: DirectDownloadJob.ProcessingMode = .standard) throws -> InsufficientDiskSpace? {
        var job = job()
        job.processingMode = mode
        let files = try manifest([(name, 1_000_000), ("film.vol0+1.par2", 9_000_000)])
        return DownloadDiskSpace.shortage(for: job, manifest: files) { _ in .init(id: 1, name: "Disk", available: free) }
    }
    #expect(try shortage("film.rar", free: 1_900_000) == InsufficientDiskSpace(needed: 1_940_000, available: 1_900_000, volume: "Disk"))
    #expect(try shortage("film.rar", free: 1_950_000) == nil)
    #expect(try shortage("film.mkv", free: 1_000_000) == nil)
    #expect(try shortage("film.rar", free: 1_000_000, mode: .downloadOnly) == nil)
    #expect(try shortage("film.mkv", free: 900_000) != nil)
}

@Test func separateDisksAreCheckedSeparatelyAndUnknownSizesNeverBlock() throws {
    let files = try manifest([("film.rar", 1_000_000)])
    func shortage(raw: Int64, target: Int64) -> InsufficientDiskSpace? {
        DownloadDiskSpace.shortage(for: job(), manifest: files) { url in
            url.path.contains("/raw/") ? .init(id: 1, name: "Raw", available: raw) : .init(id: 2, name: "Target", available: target)
        }
    }
    #expect(shortage(raw: 1_000_000, target: 1_000_000) == nil)
    #expect(shortage(raw: 900_000, target: 1_000_000)?.volume == "Raw")
    #expect(shortage(raw: 1_000_000, target: 900_000)?.volume == "Target")
    #expect(DownloadDiskSpace.shortage(for: job(), manifest: files) { _ in nil } == nil)
    let unsized = try DirectNZB(data: Data("<nzb><file><segments><segment number='1'>a@invalid</segment></segments></file></nzb>".utf8))
    #expect(DownloadDiskSpace.shortage(for: job(), manifest: unsized) { _ in .init(id: 1, name: "Disk", available: 0) } == nil)
}

@Test func volumeLookupUsesTheNearestFolderAndIgnoresUnmountedDisks() throws {
    let temporary = FileManager.default.temporaryDirectory
    let found = try #require(DownloadDiskSpace.volume(for: temporary.appendingPathComponent("missing/deeper")))
    #expect(found.available > 0)
    #expect(DownloadDiskSpace.volume(for: URL(fileURLWithPath: "/Volumes/NZBPort-not-mounted/Movies")) == nil)
}
