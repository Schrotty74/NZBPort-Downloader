import Foundation

/// Follows the public BinSearch form; no embedded browser or JavaScript.
actor WebNZBSearch: NZBSearchProvider {
    let transport: any HTTPTransport

    nonisolated var name: String { "BinSearch" }

    init(transport: any HTTPTransport) {
        self.transport = transport
    }

    func resolve(_ link: NZBLink) async throws -> URL {
        let origin = URL(string: "https://www.binsearch.info/")!
        var search = URLComponents(url: origin.appendingPathComponent("search"), resolvingAgainstBaseURL: false)!
        search.queryItems = [URLQueryItem(name: "q", value: link.header), URLQueryItem(name: "max", value: "25")]
        var request = URLRequest(url: search.url!)
        request.timeoutInterval = 15
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let response: HTTPResult
        do { response = try await transport.perform(request) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw RelayError.message("The search service is unavailable.") }
        try Task.checkCancellation()
        guard (200..<300).contains(response.status) else {
            throw RelayError.message("The search service returned HTTP \(response.status).")
        }
        guard response.data.count <= 2 * 1024 * 1024 else {
            throw RelayError.message("The search response exceeds the supported size.")
        }
        let tags = SearchHTML.tags(in: String(decoding: response.data, as: UTF8.self))
        guard let result = binsearchDownload(tags, origin: origin) else { throw RelayError.message("No download link was found in the search response.") }
        return result
    }

    private func binsearchDownload(_ tags: [SearchHTML.Tag], origin: URL) -> URL? {
        var action: URL?
        var fields: [URLQueryItem] = []
        var hasSelection = false

        func downloadURL() -> URL? {
            guard let action, hasSelection else { return nil }
            var url = URLComponents(url: action, resolvingAgainstBaseURL: false)!
            url.queryItems = (url.queryItems ?? []) + fields
            return url.url
        }

        for tag in tags {
            if tag.name == "form" {
                if tag.isClosing {
                    if let result = downloadURL() { return result }
                    action = nil
                } else {
                    action = nil; fields = []; hasSelection = false
                    let method = tag.attributes["method"]?.lowercased() ?? "get"
                    if method == "get", let target = tag.attributes["action"],
                       let url = URL(string: target, relativeTo: origin)?.absoluteURL,
                       url.scheme == "https", url.host == origin.host,
                       url.user == nil, url.password == nil,
                       url.path == "/nzb" || url.path == "/nzb/" {
                        action = url
                    }
                }
            } else if action != nil, !tag.isClosing, tag.name == "input",
                      let name = tag.attributes["name"], !name.isEmpty,
                      tag.attributes["disabled"] == nil {
                switch tag.attributes["type"]?.lowercased() ?? "text" {
                case "hidden": fields.append(URLQueryItem(name: name, value: tag.attributes["value"] ?? ""))
                case "checkbox":
                    if !hasSelection {
                        fields.append(URLQueryItem(name: name, value: tag.attributes["value"] ?? "on"))
                        hasSelection = true
                    }
                default: break
                }
            }
        }
        return downloadURL()
    }
}
