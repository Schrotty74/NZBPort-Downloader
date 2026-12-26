import AppKit
import Darwin
import Observation
import DownloaderCore

@MainActor @Observable
final class WatchedNZBFolderMonitor {
    static let bookmarkPreferenceKey = "watchedDownloadFolder"
    static let pendingPathPreference = "pendingWatchedDownloadFolderPath"

    private(set) var folder: URL?
    @ObservationIgnored var onFiles: (([WatchedNZBFile]) -> Void)?
    @ObservationIgnored var onError: ((any Error) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var task: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var backupPath: String? { folder?.path ?? defaults.string(forKey: Self.pendingPathPreference) }

    func restore() {
        guard let bookmark = defaults.data(forKey: Self.bookmarkPreferenceKey) else { return }
        var stale = false
        let url = (try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                            relativeTo: nil, bookmarkDataIsStale: &stale))
            ?? (try? URL(resolvingBookmarkData: bookmark, options: .withoutUI,
                          relativeTo: nil, bookmarkDataIsStale: &stale))
        guard let url else { onError?(Self.accessError); return }
        if stale, let refreshed = try? Self.makeBookmark(for: url) {
            defaults.set(refreshed, forKey: Self.bookmarkPreferenceKey)
        }
        start(url)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        let suggested = defaults.string(forKey: Self.pendingPathPreference)
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        panel.directoryURL = folder ?? suggested ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.message = "Wähle den Ordner, in dem fertige NZB-Dateien gespeichert werden."
        panel.begin { [weak self] result in
            guard result == .OK, let self, let url = panel.url else { return }
            do {
                self.defaults.set(try Self.makeBookmark(for: url), forKey: Self.bookmarkPreferenceKey)
                self.defaults.removeObject(forKey: Self.pendingPathPreference)
                self.start(url)
            } catch { self.onError?(error) }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        folder = nil
        defaults.removeObject(forKey: Self.bookmarkPreferenceKey)
        defaults.removeObject(forKey: Self.pendingPathPreference)
    }

    /// A JSON backup may restore a path, but never a sandbox permission grant.
    /// The user must choose that folder again before monitoring resumes.
    @discardableResult
    func restoreBackupPath(_ path: String?) -> Bool {
        if let path, folder?.standardizedFileURL.path == URL(fileURLWithPath: path).standardizedFileURL.path {
            return false
        }
        task?.cancel()
        task = nil
        folder = nil
        defaults.removeObject(forKey: Self.bookmarkPreferenceKey)
        if let path { defaults.set(path, forKey: Self.pendingPathPreference) }
        else { defaults.removeObject(forKey: Self.pendingPathPreference) }
        return path != nil
    }

    private func start(_ url: URL) {
        task?.cancel()
        folder = url
        task = Task.detached(priority: .utility) { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                var scanner = try WatchedNZBFolderScanner(folder: url)
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(2))
                    let files = try scanner.poll()
                    if !files.isEmpty { await self?.report(files) }
                }
            } catch { await self?.reportFailure(error) }
        }
    }

    private func report(_ files: [WatchedNZBFile]) {
        guard !Task.isCancelled else { return }
        onFiles?(files)
    }

    private func reportFailure(_ error: any Error) {
        guard !Task.isCancelled else { return }
        folder = nil
        task = nil
        onError?(error)
    }

    private static func makeBookmark(for url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try (try? url.bookmarkData(options: .withSecurityScope)) ?? url.bookmarkData(options: .minimalBookmark)
    }

    private static var accessError: NSError {
        NSError(domain: "NZBPortDownloader.WatchedFolder", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Wähle den Downloadordner erneut aus, um die Überwachung zu starten."])
    }
}

struct WatchedNZBFile: Sendable {
    let file: NZBFile
    let source: WatchedNZBSource
}

/// Carries enough identity to offer safe, post-success cleanup. Scanning itself
/// never removes or moves any file from the watched folder.
struct WatchedNZBSource: Sendable {
    let folder: URL
    let url: URL
    let device: dev_t
    let inode: ino_t

    @discardableResult
    func moveToTrash(ifUnchanged expected: Data, using trash: @Sendable (URL) throws -> URL? = Self.systemTrash) throws -> URL? {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        guard let current = try Self.read(url, size: expected.count),
              current.device == device, current.inode == inode, current.bytes == expected else {
            throw CocoaError(.fileWriteUnknown)
        }
        return try trash(url)
    }

    static let systemTrash: @Sendable (URL) throws -> URL? = { url in
        var trashed: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
        return trashed as URL?
    }

    fileprivate static func read(_ url: URL, size: Int) throws -> (bytes: Data, device: dev_t, inode: ino_t)? {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == size, let bytes = try handle.read(upToCount: size + 1), bytes.count == size else { return nil }
        return (bytes, info.st_dev, info.st_ino)
    }
}

struct WatchedNZBFolderScanner {
    private struct Stamp: Equatable {
        let size: Int
        let modified: Date?
        let created: Date?
    }

    private let folder: URL
    private var handled: [URL: Stamp]
    private var previous: [URL: Stamp]

    init(folder: URL) throws {
        self.folder = folder
        handled = [:]
        previous = try Self.snapshot(folder)
    }

    mutating func poll() throws -> [WatchedNZBFile] {
        let current = try Self.snapshot(folder)
        handled = handled.filter { current[$0.key] != nil }
        defer { previous = current }
        var accepted: [WatchedNZBFile] = []
        var remaining = 64 * 1024 * 1024
        for (url, stamp) in current.sorted(by: { $0.key.lastPathComponent < $1.key.lastPathComponent }) {
            guard previous[url] == stamp, handled[url] != stamp,
                  stamp.size <= remaining, accepted.count < 50,
                  let read = try? WatchedNZBSource.read(url, size: stamp.size),
                  Self.stamp(url) == stamp else { continue }
            handled[url] = stamp
            guard let file = try? NZBFile(directDownloadData: read.bytes, filename: url.lastPathComponent) else { continue }
            remaining -= read.bytes.count
            accepted.append(WatchedNZBFile(file: file, source: WatchedNZBSource(
                folder: folder, url: url, device: read.device, inode: read.inode
            )))
        }
        return accepted
    }

    private static let resourceKeys: Set<URLResourceKey> = [
        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey
    ]

    private static func snapshot(_ folder: URL) throws -> [URL: Stamp] {
        let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                  options: .skipsHiddenFiles)
        var result: [URL: Stamp] = [:]
        for url in entries where url.pathExtension.lowercased() == "nzb" {
            if let value = stamp(url) { result[url] = value }
        }
        return result
    }

    private static func stamp(_ url: URL) -> Stamp? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        guard let values = try? fresh.resourceValues(forKeys: resourceKeys),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, (1...16 * 1024 * 1024).contains(size) else { return nil }
        return Stamp(size: size, modified: values.contentModificationDate, created: values.creationDate)
    }
}
