import Foundation

public struct InsufficientDiskSpace: LocalizedError, Equatable {
    public let needed: Int64
    public let available: Int64
    public let volume: String

    public var errorDescription: String? {
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        return Localization.string(
            "Not enough free space on \(volume): about \(size(needed)) needed, \(size(available)) available. Free up space, or choose Resume to download anyway.",
            table: "Errors")
    }
}

/// Estimates the space a download still needs from the sizes in its NZB.
/// Nothing is reported if the NZB has no sizes or a volume cannot be read.
enum DownloadDiskSpace {
    struct Volume {
        let id: Int
        let name: String
        let available: Int64
    }

    static func shortage(for job: DirectDownloadJob, manifest: DirectNZB,
                         volume: (URL) -> Volume? = volume(for:)) -> InsufficientDiskSpace? {
        let payload = manifest.files.filter { !$0.isPAR2 }
        let size = payload.reduce(Int64(0)) { sum, file in
            let (next, overflow) = sum.addingReportingOverflow(max(0, file.declaredBytes ?? 0))
            return overflow ? .max : next
        }
        // NZB sizes include about 3 % of yEnc overhead.
        let bytes = Int64(Double(min(size, .max / 4)) * 0.97)
        guard bytes > 0 else { return nil }
        let workspace = job.downloadWorkspace ?? job.downloadOutput
        let isLoaded = FileManager.default.fileExists(atPath: job.downloadOutput.path)
        let download = isLoaded ? 0 : max(0, bytes - allocatedBytes(in: workspace))
        let archives = #"(?i)\.(?:rar|r[0-9]{2,3}|zip|z[0-9]{2,3}|7z|7z\.[0-9]+|zip\.[0-9]+)$"#
        let unpacks = job.effectiveProcessingMode == .standard && payload.contains {
            $0.suggestedFilename?.range(of: archives, options: .regularExpression) != nil
        }
        guard let source = volume(workspace), let target = volume(job.destination) else { return nil }
        if source.id == target.id {
            // Files that are not unpacked are cloned or moved and need no second copy.
            return check(download + (unpacks ? bytes : 0), on: source)
        }
        return check(download, on: source) ?? check(bytes, on: target)
    }

    private static func check(_ needed: Int64, on volume: Volume) -> InsufficientDiskSpace? {
        needed > volume.available
            ? InsufficientDiskSpace(needed: needed, available: volume.available, volume: volume.name) : nil
    }

    private static func allocatedBytes(in folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: Set(keys)))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    static func volume(for folder: URL) -> Volume? {
        let fm = FileManager.default
        var existing = folder.standardizedFileURL
        while !fm.fileExists(atPath: existing.path), existing.path != "/" { existing.deleteLastPathComponent() }
        // An unmounted disk leaves only /Volumes, which would report the startup disk.
        guard existing.path != "/Volumes",
              let id = (try? fm.attributesOfItem(atPath: existing.path))?[.systemNumber] as? NSNumber,
              let values = try? existing.resourceValues(forKeys: [
                  .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedNameKey
              ]) else { return nil }
        // The second value counts purgeable space but is 0 on some external and network disks.
        let available = max(Int64(values.volumeAvailableCapacity ?? 0), values.volumeAvailableCapacityForImportantUsage ?? 0)
        guard available > 0 || values.volumeAvailableCapacity != nil else { return nil }
        return Volume(id: id.intValue, name: values.volumeLocalizedName ?? existing.path, available: available)
    }
}

extension DirectDownloadStore {
    public func diskSpaceShortage(for job: DirectDownloadJob) throws -> InsufficientDiskSpace? {
        DownloadDiskSpace.shortage(for: job, manifest: try DirectNZB(data: manifestData(for: job.id)))
    }
}
