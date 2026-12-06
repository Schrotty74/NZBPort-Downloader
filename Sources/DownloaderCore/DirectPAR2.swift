import Foundation

enum DirectPAR2 {
    static func safeFilename(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".."
            && name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil
    }

    static func repair(in staging: URL, tool: URL, required: Set<String> = [], fragments: [URL] = [],
                       requiresRecovery: Bool = false) async throws {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        let originals = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: keys)
        func filenameKey(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }
        let allowedNames = Set((originals.map(\.lastPathComponent) + Array(required)).map(filenameKey))
        for name in required where fm.fileExists(atPath: staging.appendingPathComponent(name).path) {
            throw RelayError.message("The download includes an invalid or duplicate filename.")
        }
        let parity = try originals.filter { file in
            guard file.pathExtension.lowercased() == "par2" else { return false }
            let values = try file.resourceValues(forKeys: Set(keys))
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
        guard !parity.isEmpty else {
            if requiresRecovery || !required.isEmpty {
                throw RelayError.message("No PAR2 recovery files are available to repair this download.")
            }
            return
        }
        guard fm.isExecutableFile(atPath: tool.path) else {
            throw RelayError.message("The PAR2 helper is missing from this build of NZBPort Downloader.")
        }
        func setName(_ url: URL) -> String {
            url.deletingPathExtension().lastPathComponent.lowercased()
                .replacingOccurrences(of: #"\.vol[0-9]+\+[0-9]+$"#, with: "", options: .regularExpression)
        }
        let groups = Dictionary(grouping: parity, by: setName)
        for (name, group) in groups.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            guard let index = group.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == name })
                ?? group.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first else { continue }
            let process = try DirectArchiveExtraction.sandboxedProcess(tool: tool, target: staging) { output in
                let base = URL(fileURLWithPath: output, isDirectory: true)
                let indexPath = base.appendingPathComponent(index.lastPathComponent).path
                let partialPaths = fragments.map {
                    base.appendingPathComponent($0.deletingLastPathComponent().lastPathComponent)
                        .appendingPathComponent($0.lastPathComponent).path
                }
                return ["r", "-q", "-m128", "-t2", "-B\(output)", "--", indexPath] + partialPaths
            }
            try await DirectArchiveExtraction.runProcess(process)
            guard process.terminationStatus == 0 else {
                throw RelayError.message("The available PAR2 files could not repair this download.")
            }
        }
        for name in required {
            let item = staging.appendingPathComponent(name)
            guard let values = try? item.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, values.isSymbolicLink != true else {
                throw RelayError.message("The available PAR2 files could not repair this download.")
            }
        }
        // Keep only downloaded files and expected repairs, without the helper's backup copies.
        for item in try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
        where !allowedNames.contains(filenameKey(item.lastPathComponent)) {
            try fm.removeItem(at: item)
        }
    }
}
