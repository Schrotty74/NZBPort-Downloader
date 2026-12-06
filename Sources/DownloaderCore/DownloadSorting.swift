import Foundation

public struct DownloadSorting: Codable, Equatable, Sendable {
    public struct Rule: Codable, Equatable, Sendable {
        public var enabled = false
        public var template: String
        public var categories: Set<String>

        public init(template: String, categories: Set<String>) {
            self.template = template
            self.categories = categories
        }

        public var isValid: Bool {
            let path = template.components(separatedBy: "/")
            let tokens = Self.tokens(in: template)
            return template.utf8.count <= 512 && path.count <= 8 && template.hasSuffix(".%ext")
                && template.rangeOfCharacter(from: CharacterSet(charactersIn: "\\:").union(.controlCharacters)) == nil
                && path.allSatisfy { !Self.trimmed($0).isEmpty }
                && template.filter { $0 == "%" }.count == tokens.count
                && (!enabled || !categories.isEmpty)
        }

        fileprivate func rendered(_ values: [String: String], replacesFolderDots: Bool) -> [String]? {
            guard isValid else { return nil }
            let paths = template.components(separatedBy: "/")
            var result: [String] = []
            for (index, pattern) in paths.enumerated() {
                var component = pattern
                for token in Self.tokens(in: pattern).reversed() {
                    let (key, separator) = Self.format(for: token.value)
                    guard let raw = values[key], let range = Range(token.range, in: component),
                          !raw.isEmpty || key == "%en" else { return nil }
                    let safe = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters))
                        .joined(separator: "_")
                    let value = separator.map { safe.split(whereSeparator: \.isWhitespace).joined(separator: $0) } ?? safe
                    component.replaceSubrange(range, with: value)
                }
                if index == paths.count - 1 {
                    let suffix = "." + (values["%ext"] ?? "")
                    guard component.hasSuffix(suffix) else { return nil }
                    let stem = Self.trimmed(String(component.dropLast(suffix.count)))
                    guard !stem.isEmpty else { return nil }
                    component = stem + suffix
                } else {
                    if replacesFolderDots { component = component.replacingOccurrences(of: ".", with: " ") }
                    component = Self.trimmed(component)
                }
                guard !component.isEmpty, component.utf8.count <= 255, DirectPAR2.safeFilename(component) else { return nil }
                result.append(component)
            }
            return result
        }

        private static func trimmed(_ value: String) -> String {
            value.trimmingCharacters(in: CharacterSet(charactersIn: ". -_").union(.whitespacesAndNewlines))
        }

        private static func format(for token: String) -> (String, String?) {
            switch token {
            case "%sn", "%sN", "%t": ("%title", nil)
            case "%s.n", "%s.N", "%.t", "%.title": ("%title", ".")
            case "%s_n", "%s_N", "%_t", "%_title": ("%title", "_")
            case "%e.n": ("%en", ".")
            case "%e_n": ("%en", "_")
            case "%y": ("%year", nil)
            default: (token, nil)
            }
        }

        private static func tokens(in value: String) -> [(range: NSRange, value: String)] {
            let regex = /%(?:[._]title|s[._][nN]|e[._]n|[._]t|0decade|decade|title|year|ext|fn|dn|s[nN]|en|0s|0e|t|y|r|s|e)/
            return value.matches(of: regex).map { (NSRange($0.range, in: value), String($0.output)) }
        }
    }

    public static let defaultCategory = "default"
    public var series = Rule(template: "%sn/%sn - S%0sE%0e - %en.%ext", categories: ["series"])
    public var movies = Rule(template: "%title/%title.%ext", categories: ["movies"])

    public init() {}

    public var isValid: Bool { series.isValid && movies.isValid }

    func rule(for job: DirectDownloadJob) -> (CategoryRecognition.Kind, Rule)? {
        guard job.usesExactDestination != true else { return nil }
        let kind = (job.mediaKind ?? job.category).flatMap(CategoryRecognition.Kind.init(rawValue:))
            ?? CategoryRecognition.Kind.detect(in: job.title)
        let rule: Rule
        switch kind {
        case .series: rule = series
        case .movies: rule = movies
        default: return nil
        }
        guard rule.enabled, rule.categories.contains(job.category ?? Self.defaultCategory) else { return nil }
        return (kind, rule)
    }

    static func render(_ rule: Rule, values: [String: String], replacesFolderDots: Bool) -> [String]? {
        rule.rendered(values, replacesFolderDots: replacesFolderDots)
    }
}
