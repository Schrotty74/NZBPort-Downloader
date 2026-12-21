import Foundation

public struct DownloadExtensionFilter: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable { case off, blockList, allowList }

    public var mode: Mode
    public var blockedExtensions: [String]
    public var allowedExtensions: [String]
    public var unwanted: [String]?

    public init(mode: Mode = .off, extensions: [String] = [], unwanted: [String] = []) {
        self.init(mode: mode, blockedExtensions: mode == .allowList ? [] : extensions,
                  allowedExtensions: mode == .allowList ? extensions : [], unwanted: unwanted)
    }

    public init(mode: Mode, blockedExtensions: [String], allowedExtensions: [String], unwanted: [String] = []) {
        self.mode = mode
        self.blockedExtensions = blockedExtensions
        self.allowedExtensions = allowedExtensions
        self.unwanted = unwanted.isEmpty ? nil : unwanted
    }

    private enum CodingKeys: String, CodingKey { case mode, extensions, blockedExtensions, allowedExtensions, unwanted }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let mode = try values.decode(Mode.self, forKey: .mode)
        let legacy = try values.decodeIfPresent([String].self, forKey: .extensions) ?? []
        self.init(mode: mode,
                  blockedExtensions: try values.decodeIfPresent([String].self, forKey: .blockedExtensions)
                      ?? (mode == .allowList ? [] : legacy),
                  allowedExtensions: try values.decodeIfPresent([String].self, forKey: .allowedExtensions)
                      ?? (mode == .allowList ? legacy : []),
                  unwanted: try values.decodeIfPresent([String].self, forKey: .unwanted) ?? [])
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(mode, forKey: .mode)
        try values.encode(blockedExtensions, forKey: .blockedExtensions)
        try values.encode(allowedExtensions, forKey: .allowedExtensions)
        try values.encode(mode == .allowList ? allowedExtensions : blockedExtensions, forKey: .extensions)
        try values.encodeIfPresent(unwanted, forKey: .unwanted)
    }

    public static func parse(_ text: String) -> [String] {
        let tokens = text.lowercased().split { $0 == "," || $0 == ";" || $0.isWhitespace }
        var seen = Set<String>()
        return tokens.compactMap { token in
            let value = String(token.drop(while: { $0 == "." }))
            guard !value.isEmpty, value.count <= 32,
                  value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "+") }),
                  seen.insert(value).inserted else { return nil }
            return value
        }
    }

    public static func parseUnwanted(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.lowercased().split(separator: ",").compactMap { token in
            let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.utf8.count <= 256, !value.hasPrefix("/"),
                  !value.contains("\\"), !value.split(separator: "/").contains(".."),
                  value.rangeOfCharacter(from: .controlCharacters) == nil,
                  seen.insert(value).inserted else { return nil }
            return value
        }
    }

    public var isValid: Bool {
        let patterns = unwanted ?? []
        let listsAreValid = [blockedExtensions, allowedExtensions].allSatisfy {
            $0.count <= 128 && $0 == Self.parse($0.joined(separator: ","))
        }
        return listsAreValid
            && (mode != .blockList || !blockedExtensions.isEmpty)
            && (mode != .allowList || !allowedExtensions.isEmpty)
            && patterns.count <= 128 && patterns == Self.parseUnwanted(patterns.joined(separator: ","))
    }

    var hasRules: Bool { mode != .off || unwanted?.isEmpty == false }

    func keeps(_ file: URL, relativePath: String) -> Bool {
        let ext = file.pathExtension.lowercased()
        if (mode == .blockList && blockedExtensions.contains(ext))
            || (mode == .allowList && !allowedExtensions.contains(ext)) { return false }
        let name = file.lastPathComponent.lowercased()
        let path = relativePath.lowercased()
        return !(unwanted ?? []).contains { pattern in
            if pattern.contains("/") { return fnmatch(pattern, path, 0) == 0 }
            return pattern == ext || fnmatch(pattern, name, 0) == 0
        }
    }
}
