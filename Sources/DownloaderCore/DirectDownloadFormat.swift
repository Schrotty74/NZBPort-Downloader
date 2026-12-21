import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct DirectNZB: Sendable {
    public struct File: Sendable {
        public struct Segment: Sendable {
            public let number: Int
            public let messageID: String
            let declaredBytes: Int64?

            init(number: Int, messageID: String, declaredBytes: Int64? = nil) {
                self.number = number
                self.messageID = messageID
                self.declaredBytes = declaredBytes
            }
        }

        public let segments: [Segment]
        public let suggestedFilename: String?
        public let declaredBytes: Int64?
        var isPAR2: Bool { suggestedFilename?.lowercased().hasSuffix(".par2") == true }
        var isPAR2Volume: Bool {
            suggestedFilename?.range(of: #"(?i)\.vol[0-9]+\+[0-9]+\.par2$"#, options: .regularExpression) != nil
        }

        init(segments: [Segment], suggestedFilename: String?, declaredBytes: Int64? = nil) {
            self.segments = segments
            self.suggestedFilename = suggestedFilename
            self.declaredBytes = declaredBytes
        }

        func outputFilename(from encodedName: String, namesVary: Bool = false, useNZBParityName: Bool = false) -> String {
            // PAR2 tools find the other volumes by name. Their yEnc names can be obfuscated independently.
            if (useNZBParityName && isPAR2) || namesVary || URL(fileURLWithPath: encodedName).pathExtension.isEmpty {
                return suggestedFilename ?? encodedName
            }
            return encodedName
        }
    }

    public let files: [File]
    let archivePassword: String?
    public var directUnpackVolumeCount: Int { DirectRARExtraction.plan(for: self).count }

    var payloadFilenames: [String]? {
        let payload = files.filter { !$0.isPAR2 }
        let names = payload.compactMap { $0.suggestedFilename.map(DirectPAR2.normalizedKey) }
        return !names.isEmpty && names.count == payload.count ? names.sorted() : nil
    }

    func hasSameArticles(as manifest: DirectNZB) -> Bool {
        Set(files.flatMap { $0.segments.map(\.messageID) })
            == Set(manifest.files.flatMap { $0.segments.map(\.messageID) })
    }

    public init(data: Data) throws {
        guard data.count <= 16 * 1024 * 1024, Self.xmlText(data) != nil,
              !Self.containsEntityDeclaration(data) else {
            throw RelayError.message("The NZB file is invalid.")
        }
        let parser = XMLParser(data: data)
        let reader = DirectNZBReader()
        parser.delegate = reader
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), reader.valid, !reader.files.isEmpty else {
            throw RelayError.message("The NZB file is invalid.")
        }
        files = reader.files
        archivePassword = reader.archivePassword
    }

    static func validateStructure(_ data: Data, requiresFiles: Bool) -> Bool {
        guard data.count <= 16 * 1024 * 1024, !containsEntityDeclaration(data) else { return false }
        let parser = XMLParser(data: data)
        let reader = DirectNZBReader(strict: false)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        return parser.parse() && reader.rootIsNZB && (!requiresFiles || reader.hasFile)
    }

    static func containsEntityDeclaration(_ data: Data) -> Bool {
        let text: String
        if let decoded = xmlText(data) {
            text = decoded
        } else {
            let bytes = [UInt8](data)
            if bytes.starts(with: [0x00, 0x3C, 0x00]) {
                text = String(decoding: stride(from: 0, to: bytes.count - bytes.count % 2, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }, as: UTF16.self)
            } else if bytes.starts(with: [0x3C, 0x00]) {
                text = String(decoding: stride(from: 0, to: bytes.count - bytes.count % 2, by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 }, as: UTF16.self)
            } else {
                text = String(decoding: data, as: UTF8.self)
            }
        }
        let withoutComments = text.replacingOccurrences(of: #"(?s)<!--.*?-->"#, with: "", options: .regularExpression)
        let withoutCDATA = withoutComments.replacingOccurrences(of: #"(?s)<!\[CDATA\[.*?\]\]>"#, with: "", options: .regularExpression)
        return withoutCDATA.contains("<!ENTITY")
    }

    private static func xmlText(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        if data.starts(with: [0, 0x3C]) { return String(data: data, encoding: .utf16BigEndian) }
        if data.starts(with: [0x3C, 0]) { return String(data: data, encoding: .utf16LittleEndian) }
        // Keep the entity scan and XML parser on ASCII-compatible input after the UTF-16 cases.
        let body = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data[...]
        guard !body.contains(0),
              body.drop(while: { [9, 10, 13, 32].contains($0) }).first == 60 else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }
}

private final class DirectNZBReader: NSObject, XMLParserDelegate {
    private static let filePath = ["nzb", "file"]
    private static let segmentsPath = ["nzb", "file", "segments"]
    private static let segmentPath = ["nzb", "file", "segments", "segment"]
    private let strict: Bool
    private var sawRootElement = false
    private(set) var rootIsNZB = false
    private(set) var hasFile = false
    private(set) var valid = true
    private(set) var files: [DirectNZB.File] = []
    private var path: [String] = []
    private var segments: [DirectNZB.File.Segment] = []
    private var messageIDs: Set<String> = []
    private var sawSegments = false
    private var suggestedFilename: String?
    private var declaredBytes: Int64 = 0
    private var hasValidDeclaredBytes = true
    private var segmentNumber: Int?
    private var segmentBytes: Int64?
    private var segmentText = ""
    private var passwordText: String?
    private(set) var archivePassword: String?

    init(strict: Bool = true) {
        self.strict = strict
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes attributeDict: [String: String]
    ) {
        if !strict {
            if sawRootElement {
                if elementName == "file" || elementName.hasSuffix(":file") { hasFile = true }
                return
            }
            sawRootElement = true
            rootIsNZB = elementName == "nzb" || elementName.hasSuffix(":nzb")
            if !rootIsNZB { reject(parser) }
            return
        }
        guard path.count < 16, segmentNumber == nil else {
            reject(parser)
            return
        }
        let namespace = namespaceURI ?? ""
        let isNZB = namespace.isEmpty
            || namespace == "http://www.newzbin.com/DTD/2003/nzb"
            || namespace == "https://www.newzbin.com/DTD/2003/nzb"
        path.append(isNZB ? elementName : "")
        if path.count == 1, path != ["nzb"] {
            reject(parser)
        } else if path == Self.filePath {
            suggestedFilename = Self.filename(in: attributeDict["subject"])
            declaredBytes = 0
            hasValidDeclaredBytes = true
        } else if path == Self.segmentsPath {
            if sawSegments { reject(parser) }
            sawSegments = true
        } else if path == ["nzb", "head", "meta"], attributeDict["type"] == "password" {
            passwordText = ""
        } else if path == Self.segmentPath {
            guard let text = attributeDict["number"], let number = positiveDecimal(text, as: Int.self) else {
                reject(parser)
                return
            }
            if let bytes = attributeDict["bytes"] {
                if hasValidDeclaredBytes {
                    if let size = Self.nonnegativeByteCount(bytes) {
                        let (sum, overflow) = declaredBytes.addingReportingOverflow(size)
                        if overflow {
                            hasValidDeclaredBytes = false
                        } else {
                            declaredBytes = sum
                        }
                    } else {
                        hasValidDeclaredBytes = false
                    }
                }
            } else {
                hasValidDeclaredBytes = false
            }
            segmentBytes = attributeDict["bytes"].flatMap(Self.nonnegativeByteCount)
            segmentNumber = number
            segmentText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if let password = passwordText {
            guard string.utf8.count <= 1024 - password.utf8.count else {
                reject(parser)
                return
            }
            passwordText = password + string
        }
        guard segmentNumber != nil else { return }
        guard string.utf8.count <= 1024 - segmentText.utf8.count else {
            reject(parser)
            return
        }
        segmentText += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard segmentNumber != nil || passwordText != nil else { return }
        guard let text = String(data: CDATABlock, encoding: .utf8) else {
            reject(parser)
            return
        }
        self.parser(parser, foundCharacters: text)
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
    ) {
        guard strict else { return }
        if let number = segmentNumber {
            var messageID = segmentText.trimmingCharacters(in: .whitespacesAndNewlines)
            if messageID.first == "<", messageID.last == ">" {
                messageID = String(messageID.dropFirst().dropLast())
            }
            guard (1...248).contains(messageID.utf8.count),
                  messageID.utf8.allSatisfy({ (33...126).contains($0) && $0 != 60 && $0 != 62 }),
                  messageIDs.insert(messageID).inserted else {
                reject(parser)
                return
            }
            segments.append(.init(number: number, messageID: messageID, declaredBytes: segmentBytes))
            segmentNumber = nil
            segmentBytes = nil
        } else if path == ["nzb", "head", "meta"], let passwordText {
            archivePassword = passwordText.isEmpty ? nil : passwordText
            self.passwordText = nil
        } else if path == Self.filePath {
            segments.sort { $0.number < $1.number }
            guard !segments.isEmpty, segments.enumerated().allSatisfy({ $0.element.number == $0.offset + 1 }) else {
                reject(parser)
                return
            }
            files.append(.init(segments: segments, suggestedFilename: suggestedFilename,
                               declaredBytes: hasValidDeclaredBytes ? declaredBytes : nil))
            suggestedFilename = nil
            declaredBytes = 0
            hasValidDeclaredBytes = true
            segments.removeAll()
            sawSegments = false
        }
        _ = path.popLast()
    }

    private static func filename(in subject: String?) -> String? {
        guard let subject else { return nil }
        let fields = subject.split(separator: "\"",
                                   omittingEmptySubsequences: false)
        let candidates = fields.enumerated().compactMap { index, field -> String? in
            guard index % 2 == 1, index < fields.count - 1 else { return nil }
            let name = String(field).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 255,
                  name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil,
                  !URL(fileURLWithPath: name).pathExtension.isEmpty else { return nil }
            return name
        }
        let unique = Set(candidates)
        return unique.count == 1 ? unique.first : nil
    }

    private static func nonnegativeByteCount(_ text: String) -> Int64? {
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int64(text)
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        reject(parser)
    }

    func parser(
        _ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?
    ) {
        reject(parser)
    }

    private func reject(_ parser: XMLParser) {
        valid = false
        parser.abortParsing()
    }
}

public struct YEncPart: Sendable {
    public let filename: String
    public let offset: Int64
    public let totalSize: Int64
    public let partNumber: Int?
    public let fullCRC32: UInt32?
    public let data: Data

    public static func decode(_ lines: [Data]) throws -> Self {
        guard let beginIndex = lines.firstIndex(where: { $0.starts(with: "=ybegin ".utf8) }),
              let header = controlLine(lines[beginIndex], prefix: "=ybegin "),
              let filenameField = header.range(of: " name=") else { throw invalid }
        let filename = header[filenameField.upperBound...].trimmingCharacters(in: .whitespaces)
        let headerFields = try fields(header[..<filenameField.lowerBound])
        guard !filename.isEmpty, filename != ".", filename != "..",
              filename.utf8.count <= 255,
              filename.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil,
              let totalSize = number("size", in: headerFields),
              let lineLength = number("line", in: headerFields), lineLength > 0, lineLength < Int64.max else {
            throw invalid
        }

        let partNumber = try optionalPart("part", in: headerFields)
        let totalParts = try optionalPart("total", in: headerFields)
        var index = beginIndex + 1
        var offset: Int64 = 0
        var expectedSize = totalSize
        if let partNumber {
            guard totalParts.map({ partNumber <= $0 }) ?? true,
                  index < lines.count, let range = controlLine(lines[index], prefix: "=ypart ") else { throw invalid }
            let rangeFields = try fields(range[...])
            guard let start = number("begin", in: rangeFields), let end = number("end", in: rangeFields),
                  start > 0, end >= start, end <= totalSize else { throw invalid }
            offset = start - 1
            expectedSize = end - offset
            index += 1
        } else if totalParts != nil {
            throw invalid
        }

        var decoded = Data()
        while index < lines.count {
            let line = lines[index]
            if let footer = controlLine(line, prefix: "=yend ") {
                let footerFields = try fields(footer[...])
                let footerPart = try optionalPart("part", in: footerFields)
                let footerTotal = try optionalPart("total", in: footerFields)
                // Some posters put the part number only in the header.
                guard footerPart == nil || footerPart == partNumber, footerTotal == nil || footerTotal == totalParts,
                      number("size", in: footerFields) == expectedSize, decoded.count == expectedSize else {
                    throw invalid
                }
                let partCRC = try crc("pcrc32", in: footerFields)
                let fullCRC = try crc("crc32", in: footerFields)
                let applicableFullCRC = decoded.count == totalSize ? fullCRC : nil
                if partCRC != nil || applicableFullCRC != nil {
                    let actualCRC = ~YEncCRC32.update(decoded, state: UInt32.max)
                    guard partCRC.map({ $0 == actualCRC }) ?? true,
                          applicableFullCRC.map({ $0 == actualCRC }) ?? true else {
                        throw RelayError.message("The yEnc checksum does not match.")
                    }
                }
                return Self(filename: filename, offset: offset, totalSize: totalSize, partNumber: partNumber,
                            fullCRC32: fullCRC, data: decoded)
            }
            // Some posters wrap before escaping; each escape then adds one wire byte.
            let lineStart = decoded.count
            var escaped = false
            for byte in line {
                guard byte != 0, byte != 10, byte != 13 else { throw invalid }
                if !escaped, byte == 61 {
                    escaped = true
                    continue
                }
                guard decoded.count - lineStart < lineLength, decoded.count < expectedSize else { throw invalid }
                decoded.append(escaped ? byte &- 64 &- 42 : byte &- 42)
                escaped = false
            }
            guard !escaped else { throw invalid }
            index += 1
        }
        throw invalid
    }

    private static var invalid: RelayError { .message("The yEnc article is invalid or incomplete.") }

    private static func controlLine(_ data: Data, prefix: String) -> String? {
        guard data.starts(with: prefix.utf8) else { return nil }
        let rest = data.dropFirst(prefix.utf8.count)
        return String(data: rest, encoding: .utf8) ?? String(data: rest, encoding: .isoLatin1)
    }

    private static func fields(_ line: Substring) throws -> [Substring: Substring] {
        var result: [Substring: Substring] = [:]
        for field in line.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            let pair = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty, result[pair[0]] == nil else {
                throw invalid
            }
            result[pair[0]] = pair[1]
        }
        return result
    }

    private static func number(_ key: Substring, in fields: [Substring: Substring]) -> Int64? {
        guard let text = fields[key], text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int64(text)
    }

    private static func optionalPart(_ key: Substring, in fields: [Substring: Substring]) throws -> Int? {
        guard let text = fields[key] else { return nil }
        guard let part = positiveDecimal(text, as: Int.self) else { throw invalid }
        return part
    }

    private static func crc(_ key: Substring, in fields: [Substring: Substring]) throws -> UInt32? {
        guard let text = fields[key] else { return nil }
        guard (1...8).contains(text.utf8.count), text.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }), let checksum = UInt32(text, radix: 16) else { throw invalid }
        return checksum
    }
}

enum YEncCRC32 {
    private static let table: [UInt32] = (0..<256).map { byte in
        var remainder = UInt32(byte)
        for _ in 0..<8 {
            remainder = (remainder >> 1) ^ (remainder & 1 == 0 ? 0 : 0xEDB8_8320)
        }
        return remainder
    }

    static func update(_ data: Data, state: UInt32) -> UInt32 {
        var remainder = state
        for byte in data {
            remainder = (remainder >> 8) ^ table[Int((remainder ^ UInt32(byte)) & 0xFF)]
        }
        return remainder
    }
}

private func positiveDecimal<T: FixedWidthInteger>(_ text: some StringProtocol, as: T.Type) -> T? {
    guard text.utf8.allSatisfy({ (48...57).contains($0) }), let number = T(text), number > 0 else {
        return nil
    }
    return number
}
