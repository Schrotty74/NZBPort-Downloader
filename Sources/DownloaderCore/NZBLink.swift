import Foundation

/// NZBlnk URI data. Protocol source: https://nzblnk.info/
public struct NZBLink: Equatable, Sendable, Identifiable {
    public let id = UUID()
    public let header: String
    public let title: String
    let hasTitle: Bool
    public let password: String?
    public let groups: [String]
    let uploadDate: NZBUploadDate?
    let hasUploadDateParameter: Bool

    public init(_ raw: String) throws {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.utf8.count <= 32_768,
              let uri = URLComponents(string: input),
              uri.scheme?.caseInsensitiveCompare("nzblnk") == .orderedSame,
              uri.host == nil || uri.host == "",
              uri.path.isEmpty, uri.fragment == nil,
              let query = uri.percentEncodedQuery else {
            throw RelayError.message("The link must be an NZBlnk address with a search identifier.")
        }
        var parameters = [String: [String]]()
        for field in query.split(separator: "&") {
            let pair = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            func decode(_ part: Substring) throws -> String {
                guard let text = String(part).replacingOccurrences(of: "+", with: " ").removingPercentEncoding else {
                    throw RelayError.message("The NZBlnk link contains invalid character encoding.")
                }
                return text
            }
            let name = try decode(pair[0])
            let value = try decode(pair.count == 2 ? pair[1] : "")
            parameters[name, default: []].append(value)
        }
        func single(_ name: String) throws -> String? {
            let values = parameters[name] ?? []
            guard Set(values).count <= 1 else {
                throw RelayError.message("The NZBlnk link contains conflicting values for \(name).")
            }
            return values.first.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let search = try single("h"), !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RelayError.message("The NZBlnk link is missing the search identifier (h).")
        }
        header = search
        // Compatibility with existing links that omit the specification's title.
        let suppliedTitle = try single("t")
        title = suppliedTitle ?? search
        hasTitle = suppliedTitle != nil
        password = try single("p")
        groups = (parameters["g"] ?? []).filter { !$0.isEmpty }
        let dates = Set((parameters["d"] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        hasUploadDateParameter = dates.contains(where: { !$0.isEmpty })
        uploadDate = dates.count == 1 ? dates.first.flatMap(NZBUploadDate.init) : nil
    }

    /// Converts the plain-text details of a Usenet post to the same input used by NZBlnk imports.
    public init(postDetails input: String) throws {
        let invalid = RelayError.message("Paste a Usenet post with a header and at least one group.")
        guard input.utf8.count <= 16_384 else { throw invalid }
        var groups: [String] = []
        var fields: [String: String] = [:]
        var pendingKey: String?
        for line in input.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            let pair = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let key: String
            let value: String
            if let label = pair.first, let recognized = Self.postDetailsKey(for: label) {
                key = recognized
                value = pair.count == 2 ? pair[1].trimmingCharacters(in: .whitespaces) : ""
                pendingKey = value.isEmpty ? key : nil
            } else if let pending = pendingKey {
                key = pending
                value = text
                pendingKey = nil
            } else {
                continue
            }
            guard !value.isEmpty else { continue }
            if key == "g" {
                groups += value.split { $0 == "," || $0 == "|" }.map { $0.trimmingCharacters(in: .whitespaces) }
            } else {
                guard fields[key] == nil || fields[key] == value,
                      value.rangeOfCharacter(from: .controlCharacters) == nil else { throw invalid }
                fields[key] = value
            }
        }
        if let title = fields["t"] {
            let base = title.lowercased().hasSuffix(".nzb") ? String(title.dropLast(4)) : title
            if base.hasSuffix("}}"), let opening = base.range(of: "{{", options: .backwards) {
                let password = String(base[opening.upperBound..<base.index(base.endIndex, offsetBy: -2)])
                let name = base[..<opening.lowerBound].trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, !password.isEmpty {
                    fields["t"] = name
                    if fields["p"] == nil { fields["p"] = password }
                }
            }
        }
        let groupCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.+_-")
        guard fields["h"] != nil, (1...32).contains(groups.count),
              groups.allSatisfy({ (1...255).contains($0.utf8.count) && $0.unicodeScalars.allSatisfy(groupCharacters.contains) })
        else { throw invalid }

        var uri = URLComponents()
        uri.scheme = "nzblnk"
        uri.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            + groups.map { URLQueryItem(name: "g", value: $0) }
        uri.percentEncodedQuery = uri.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let link = uri.string else { throw invalid }
        try self.init(link)
    }

    private static func postDetailsKey(for label: Substring) -> String? {
        let cleaned = label.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "*"))).lowercased()
        switch cleaned {
        case "group", "groups", "group(s)", "gruppe", "gruppen": return "g"
        case "header", "subject", "betreff": return "h"
        case "passwort", "password": return "p"
        case "date", "datum", "upload date", "upload-datum", "uploaddatum": return "d"
        case "release", "release-name", "release name", "title", "titel",
             "dateiname für sabnzbd und newsleecher", "filename for sabnzbd and newsleecher": return "t"
        default: return nil
        }
    }
}
