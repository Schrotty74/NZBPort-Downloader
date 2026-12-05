import Foundation
import Testing
@testable import DownloaderCore

@Test(arguments: [
    "http://www.newzbin.com/DTD/2003/nzb",
    "https://www.newzbin.com/DTD/2003/nzb"
])
func directNZBOrdersSegmentsAndIgnoresMetadata(_ namespace: String) throws {
    let xml = """
    <?xml version="1.0"?>
    <!DOCTYPE nzb PUBLIC "-//newzBin//DTD NZB 1.1//EN" "https://example.invalid/nzb.dtd">
    <nzb xmlns="\(namespace)">
        <head><meta type="title">Synthetic</meta></head>
        <file subject="Test">
            <groups><group>alt.example</group></groups>
            <segments>
                <segment bytes="123" number="2">&lt;second@example.invalid&gt;</segment>
                <segment bytes="456" number="1"><![CDATA[first@example.invalid]]></segment>
            </segments>
        </file>
    </nzb>
    """
    let utf16 = try #require(xml.data(using: .utf16))
    for data in [Data(xml.utf8), utf16] {
        let manifest = try DirectNZB(data: data)
        let file = try #require(manifest.files.first)
        #expect(manifest.files.count == 1)
        #expect(file.segments.map(\.number) == [1, 2])
        #expect(file.segments.map(\.messageID) == ["first@example.invalid", "second@example.invalid"])
        #expect(file.declaredBytes == 579)
    }
}

@Test func directNZBDeclaredBytesAreOptionalAndOverflowSafe() throws {
    func parse(_ byteAttributes: [String?]) throws -> DirectNZB.File {
        let segments = byteAttributes.enumerated().map { index, bytes in
            let size = bytes.map { " bytes=\"\($0)\"" } ?? ""
            return "<segment number=\"\(index + 1)\"\(size)>article\(index)@invalid</segment>"
        }.joined()
        let xml = "<nzb><file subject='&quot;sample.mkv&quot;'><segments>\(segments)</segments></file></nzb>"
        return try #require(DirectNZB(data: Data(xml.utf8)).files.first)
    }

    #expect(try parse(["12", "30"]).declaredBytes == 42)
    #expect(try parse(["12", nil]).declaredBytes == nil)
    #expect(try parse(["12", "invalid"]).declaredBytes == nil)
    #expect(try parse([String(Int64.max), "1"]).declaredBytes == nil)
}

@Test(arguments: [
    #"<nzb><file><segments><segment number="1">first</segment><segment number="1">second</segment></segments></file></nzb>"#,
    #"<nzb><file><segments><segment number="1">same</segment><segment number="2">&lt;same&gt;</segment></segments></file></nzb>"#,
    #"<nzb><file><segments><segment number="1">first</segment><segment number="3">third</segment></segments></file></nzb>"#,
    #"<nzb><file><segments><segment number="1">first&#10;second</segment></segments></file></nzb>"#,
    #"<nzb><file><segments><segment number="1" xmlns="https://example.invalid">first</segment></segments></file></nzb>"#,
    #"<nzb><head><file><segments><segment number="1">first</segment></segments></file></head></nzb>"#,
    #"<!DOCTYPE nzb [<!ENTITY alias "example">]><nzb><file><segments><segment number="1">&alias;</segment></segments></file></nzb>"#
])
func directNZBRejectsInvalidManifest(_ xml: String) throws {
    #expect(throws: RelayError.self) { try DirectNZB(data: Data(xml.utf8)) }
    let utf16 = try #require(xml.data(using: .utf16))
    #expect(throws: RelayError.self) { try DirectNZB(data: utf16) }
}

@Test func yEncDecodesRawOctetsAndEscapes() throws {
    let encoded = Data([42, 0xFF, 61, 64, 61, 74, 61, 77, 61, 125])
    let lines = [Data("preamble".utf8), Data("=ybegin line=128 size=6 name=synthetic file.bin".utf8),
                 encoded, Data("=yend size=6".utf8), Data("postamble".utf8)]
    let part = try YEncPart.decode(lines)
    #expect(part.filename == "synthetic file.bin")
    #expect(part.offset == 0)
    #expect(part.totalSize == 6)
    #expect(part.data == Data([0, 213, 214, 224, 227, 19]))
}

@Test func yEncValidatesPartCRCAndKeepsWholeFileCRC() throws {
    let lines = [
        Data("=ybegin part=2 total=2 line=128 size=9 name=synthetic.bin".utf8),
        Data("=ypart begin=6 end=9".utf8),
        Data("6789".utf8.map { $0 &+ 42 }),
        Data("=yend size=4 part=2 pcrc32=9dbabf87 crc32=cbf43926".utf8)
    ]
    let part = try YEncPart.decode(lines)
    #expect(part.partNumber == 2)
    #expect(part.offset == 5)
    #expect(part.totalSize == 9)
    #expect(part.fullCRC32 == 0xcbf4_3926)
    #expect(part.data == Data("6789".utf8))
}

@Test func yEncAcceptsLinesWrappedBeforeEscaping() throws {
    let payload = Data([61, 64, 61, 74, 61, 77, 61, 125])
    let header = Data("=ybegin line=4 size=4 name=example.bin".utf8)
    let trailer = Data("=yend size=4 crc32=7a740808".utf8)
    #expect(try YEncPart.decode([header, payload, trailer]).data == Data([214, 224, 227, 19]))
    #expect(throws: RelayError.self) {
        try YEncPart.decode([Data("=ybegin line=3 size=4 name=example.bin".utf8), payload, trailer])
    }
    #expect(throws: RelayError.self) {
        try YEncPart.decode([header, payload, Data("=yend size=4 crc32=00000000".utf8)])
    }
}

@Test(arguments: ["../x", #"dir\x"#, "dir/x", "disk:x", ".", "..", " "])
func yEncRejectsUnsafeFilenames(_ name: String) {
    let lines = ["=ybegin line=128 size=0 name=\(name)", "=yend size=0"].map { Data($0.utf8) }
    #expect(throws: RelayError.self) { try YEncPart.decode(lines) }
}

@Test(arguments: [
    ["=ybegin line=128 size=1 name=x", "A"],
    ["=ybegin line=128 size=1 name=x", "=", "=yend size=1"],
    ["=ybegin line=128 size=2 name=x", "A", "=yend size=2"],
    ["=ybegin line=128 size=1 name=x", "A", "=yend size=1 crc32=00000000"],
    ["=ybegin line=128 size=1 name=x", "A", "=yend size=1 crc32=+1234567"],
    ["=ybegin part=2 line=128 size=10 name=x", "=ypart begin=10 end=11", "AA", "=yend size=2 part=2"],
    ["=ybegin part=2 line=128 size=10 name=x", "=ypart begin=8 end=8", "A", "=yend size=1 part=1"]
])
func yEncRejectsCorruptArticles(_ lines: [String]) {
    #expect(throws: RelayError.self) { try YEncPart.decode(lines.map { Data($0.utf8) }) }
}

@Test func yEncUsesHeaderPartNumberWhenTrailerOmitsIt() throws {
    let payload = Data("6789".utf8.map { $0 &+ 42 })
    let start = [
        Data("=ybegin part=2 total=2 line=128 size=9 name=synthetic.bin".utf8),
        Data("=ypart begin=6 end=9".utf8),
        payload
    ]
    let part = try YEncPart.decode(start + [Data("=yend size=4 pcrc32=9dbabf87".utf8)])
    #expect(part.partNumber == 2 && part.offset == 5 && part.data == Data("6789".utf8))
    #expect(throws: RelayError.self) {
        try YEncPart.decode(start + [Data("=yend size=4 part=1 pcrc32=9dbabf87".utf8)])
    }
    #expect(throws: RelayError.self) {
        try YEncPart.decode(start + [Data("=yend size=4 pcrc32=00000000".utf8)])
    }
}
