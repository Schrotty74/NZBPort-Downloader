import Foundation
import CryptoKit
import DownloaderCore

struct DirectCategory: Codable, Equatable, Identifiable {
    let id: String
    let name: String

    var kind: CategoryRecognition.Kind? { .init(rawValue: id) }
    var customTitle: String? { kind?.folderName == name ? nil : name }
    var title: String { customTitle ?? kind?.title ?? name }

    static func validName(_ value: String) -> Bool {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name != "." && name != ".."
            && name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil
    }

    static var builtIn: [Self] {
        [CategoryRecognition.Kind.series, .movies, .games, .misc].map {
            Self(id: $0.rawValue, name: $0.folderName)
        }
    }
}

struct DirectIntake: Identifiable {
    enum Source {
        case link(NZBLink)
        case file(NZBFile)
    }

    let source: Source
    var watchedSource: WatchedNZBSource?
    var watchedImportKey: String?
    var background = false
    var isPostDetails = false
    var id: UUID {
        switch source {
        case .link(let link): link.id
        case .file(let file): file.id
        }
    }
    var fingerprint: SHA256.Digest {
        switch source {
        case .file(let file): SHA256.hash(data: file.data)
        case .link(let link): SHA256.hash(data: Data(
            (["link", link.header] + link.groups.sorted()).joined(separator: "\u{0}").utf8
        ))
        }
    }

    var title: String {
        switch source {
        case .link(let link): link.title
        case .file(let file): file.title
        }
    }
}
