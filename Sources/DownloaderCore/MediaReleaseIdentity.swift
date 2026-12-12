import Foundation

/// A conservative identity for comparing the same film or single TV episode
/// across release resolutions. Resolution and correction labels are omitted
/// from the identity so they can be used to find alternate/corrected releases.
public enum MediaReleaseIdentity: Equatable, Hashable, Sendable {
    case movie(title: String, year: Int)
    case episode(title: String, season: Int, episode: Int)

    private static let resolutionTokens: Set<String> = ["720p", "1080p", "2160p", "4320p", "4k"]
    private static let editionTokens: Set<String> = [
        "extended", "unrated", "theatrical", "remastered", "remaster", "imax", "3d",
        "directorscut", "collectorscut", "ultimatecut", "finalcut", "anniversaryedition"
    ]
    private static let correctionTokens: Set<String> = ["proper", "real", "repack"]
    public init?(title: String) {
        let tokens = Self.tokens(in: title)
        guard !tokens.isEmpty,
              tokens.contains(where: { Self.resolutionTokens.contains($0) }),
              CategoryRecognition.Kind.detect(in: title) != .games,
              !Self.containsEditionMarker(tokens) else { return nil }

        let correctionIndices = Self.correctionTagIndices(in: tokens)

        // A release may contain only one unambiguous single-episode marker.
        let episodeMarkers = tokens.enumerated().compactMap { index, token -> (Int, Int, Int)? in
            if let match = token.wholeMatch(of: /(?i)^s([0-9]{1,3})e([0-9]{1,3})$/),
               let season = Int(match.1), let episode = Int(match.2) {
                return (index, season, episode)
            }
            if let match = token.wholeMatch(of: /(?i)^([0-9]{1,2})x([0-9]{1,3})$/),
               let season = Int(match.1), let episode = Int(match.2) {
                return (index, season, episode)
            }
            return nil
        }

        if !episodeMarkers.isEmpty {
            guard episodeMarkers.count == 1,
                  !Self.hasMultiEpisodeMarker(in: title),
                  let marker = episodeMarkers.first else { return nil }
            let showTokens = tokens[..<marker.0].enumerated().compactMap { offset, token in
                correctionIndices.contains(offset) ? nil : token
            }
            let show = Self.normalized(showTokens)
            guard !show.isEmpty else { return nil }
            self = .episode(title: show, season: marker.1, episode: marker.2)
            return
        }

        // Season packs, ambiguous episode patterns, and other series markers
        // must never fall through and be treated as films.
        guard !tokens.contains(where: { $0.wholeMatch(of: /(?i)^s[0-9]{1,3}$/) != nil }),
              !Self.hasMultiEpisodeMarker(in: title) else { return nil }

        // Movies require an explicit release year immediately before the
        // technical release metadata. The last year token before resolution
        // keeps years that are part of a title (e.g. "Blade Runner 2049")
        // in the title while using the later production year for identity.
        guard let resolutionIndex = tokens.firstIndex(where: { Self.resolutionTokens.contains($0) }),
              let yearIndex = tokens[..<resolutionIndex].lastIndex(where: Self.isYearToken),
              let year = Int(tokens[yearIndex]),
              year <= Calendar(identifier: .gregorian).component(.year, from: .now) + 1 else { return nil }
        let movieTitleTokens = tokens[..<yearIndex].enumerated().compactMap { offset, token in
            correctionIndices.contains(offset) ? nil : token
        }
        let movieTitle = Self.normalized(movieTitleTokens)
        guard !movieTitle.isEmpty else { return nil }
        self = .movie(title: movieTitle, year: year)
    }

    /// Returns true for standalone correction labels, excluding ordinary title
    /// words such as “Real Madrid”.
    public static func isCorrection(_ title: String) -> Bool {
        let tokens = tokens(in: title)
        guard !tokens.isEmpty else { return false }
        return !correctionTagIndices(in: tokens).isEmpty
    }

    private static func tokens(in title: String) -> [String] {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }

    private static func normalized<S: Sequence>(_ tokens: S) -> String where S.Element == String {
        tokens.joined(separator: " ")
    }

    private static func isYearToken(_ token: String) -> Bool {
        token.wholeMatch(of: /^(?:19|20)[0-9]{2}$/) != nil
    }

    private static func isCorrectionToken(_ token: String) -> Bool {
        correctionTokens.contains(token) || token.wholeMatch(of: /(?i)^repack[0-9]+$/) != nil
    }

    private static func correctionTagIndices(in tokens: [String]) -> Set<Int> {
        let episodeMarker = tokens.firstIndex(where: { $0.wholeMatch(of: /(?i)^(?:s[0-9]{1,3}e[0-9]{1,3}|[0-9]{1,2}x[0-9]{1,3})$/) != nil })
        let yearMarker = tokens.lastIndex(where: isYearToken)
        let mediaMarker = [episodeMarker, yearMarker].compactMap { $0 }.max()
        guard let mediaMarker else { return [] }
        return Set(tokens.enumerated().compactMap { index, token in
            index > mediaMarker && isCorrectionToken(token) ? index : nil
        })
    }

    private static func containsEditionMarker(_ tokens: [String]) -> Bool {
        if tokens.contains(where: { editionTokens.contains($0) }) { return true }
        guard tokens.count > 1 else { return false }
        for index in 0..<(tokens.count - 1) {
            let pair = tokens[index] + " " + tokens[index + 1]
            if ["directors cut", "collectors cut", "ultimate cut", "anniversary edition"].contains(pair) {
                return true
            }
        }
        return false
    }

    private static func hasMultiEpisodeMarker(in title: String) -> Bool {
        let normalized = title.lowercased()
            .replacingOccurrences(of: #"[._\s]+"#, with: " ", options: .regularExpression)
        let patterns = [
            #"(?i)(?:^|[^a-z0-9])s[0-9]{1,3}e[0-9]{1,3}(?:e[0-9]{1,3}|\s*[-–]\s*e?[0-9]{1,3})(?=$|[^a-z0-9])"#,
            #"(?i)(?:^|[^a-z0-9])[0-9]{1,2}x[0-9]{1,3}\s*[-–]\s*[0-9]{1,3}(?=$|[^a-z0-9])"#
        ]
        return patterns.contains { normalized.range(of: $0, options: .regularExpression) != nil }
    }
}
