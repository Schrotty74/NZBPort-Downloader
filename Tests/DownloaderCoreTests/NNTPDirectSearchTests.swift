import Foundation
import Testing
@testable import DownloaderCore

@Test func uploadDateSupportsNZBlnkAndPostDetails() throws {
    let day = try NZBLink("nzblnk:?h=example&g=alt.binaries.example&d=04.12.2026")
    let timestamp = try NZBLink(postDetails: """
        Gruppe: a.b.example
        Header: example
        Upload-Datum: 1796342400
        """)
    #expect(day.uploadDate?.date == Date(timeIntervalSince1970: 1796342400))
    #expect(timestamp.uploadDate?.date == day.uploadDate?.date)
    #expect(timestamp.uploadDate?.hasTime == true)
    #expect(day.uploadDate?.hasTime == false)
    try NNTPDirectSearch.validateInput(day)
    try NNTPDirectSearch.validateInput(timestamp)
    #expect(throws: RelayError.self) {
        try NNTPDirectSearch.validateInput(NZBLink("nzblnk:?h=example&g=alt.binaries.example&d=31.11.2026"))
    }
    #expect(throws: RelayError.self) {
        try NNTPDirectSearch.validateInput(NZBLink("nzblnk:?h=example&g=bad%0D%0Agroup&d=04.12.2026"))
    }
    #expect(throws: RelayError.self) {
        try NNTPDirectSearch.validateInput(NZBLink("nzblnk:?h=example&d=04.12.2026"))
    }
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func directSearchPassesDateAndBudgetToHelperAndTriesNextServer(dated: Bool) async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }

    let helper = root.appendingPathComponent("helper")
    let nzb = Data("""
        <nzb>
          <file subject='"example.txt" yEnc'><segments><segment number="1" bytes="3">part@example.invalid</segment></segments></file>
        </nzb>
        """.utf8).base64EncodedString()
    let dateCheck = dated
        ? #"case "$request" in *\"start\":1796299200*) ;; *) exit 2 ;; esac"#
        : #"case "$request" in *\"start\":*|*\"end\":*) exit 2 ;; esac"#
    let script = """
        #!/bin/sh
        request=$(/bin/cat)
        \(dateCheck)
        \(dated ? #"case "$request" in *'"focus":1796342400'*) ;; *) exit 2 ;; esac"# : "")
        case "$request" in *'"groups":["alt.binaries.example"]'*) ;; *) exit 2 ;; esac
        case "$request" in *'"tls":true'*) ;; *) exit 2 ;; esac
        case "$request" in
            *'"host":"first.invalid"'*)
                case "$request" in *'"connections":1'*) ;; *) exit 2 ;; esac
                printf '%s' '{"status":"serverError"}' ;;
            *'"host":"second.invalid"'*)
                case "$request" in *'"connections":5'*) ;; *) exit 2 ;; esac
                printf '%s' '{"status":"found","nzb":"\(nzb)"}' ;;
            *) exit 2 ;;
        esac
        """
    try Data(script.utf8).write(to: helper)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)

    let first = try NNTPServer(host: "first.invalid")
    let second = try NNTPServer(host: "second.invalid")
    let servers: [DirectDownloadEngine.ServerPool] = [.init(server: first, connections: 2), .init(server: second, connections: 5)]
    let budget = DownloadConnectionBudget(serverLimits: [2, 5])
    let download = try await budget.acquire(serverIndex: 0, isLookahead: false, generation: 0)
    let link = try NZBLink("nzblnk:?h=example&t=Test%20Release&p=a%26b&g=alt.binaries.example&g=a.b.example"
                           + (dated ? "&d=1796342400" : ""))
    let file = try await NNTPDirectSearch.find(link, servers: servers, budget: budget, helper: helper)
    let manifest = try DirectNZB(data: file.data)
    #expect(file.title == "Test Release")
    #expect(manifest.archivePassword == "a&b")
    #expect(manifest.files.first?.suggestedFilename == "example.txt")
    let firstFree = try await budget.acquireAvailable(serverIndex: 0, upTo: 5)
    let secondFree = try await budget.acquireAvailable(serverIndex: 1, upTo: 5)
    #expect(firstFree.count == 1)
    #expect(secondFree.count == 5)
    for lease in firstFree + secondFree + [download] { await lease.release() }
}

@Test(.timeLimit(.minutes(1)))
func cancellingDirectSearchStopsHelperBeforeReleasingItsConnection() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }

    let started = root.appendingPathComponent("started")
    let helper = root.appendingPathComponent("helper")
    let script = """
        #!/bin/sh
        /bin/cat >/dev/null
        printf '%s' "$$" > "\(started.path)"
        exec /bin/sleep 120
        """
    try Data(script.utf8).write(to: helper)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)

    let server = try NNTPServer(host: "example.invalid")
    let budget = DownloadConnectionBudget(serverLimits: [1])
    let link = try NZBLink("nzblnk:?h=example&g=alt.binaries.example")
    let task = Task {
        try await NNTPDirectSearch.find(link, servers: [.init(server: server, connections: 1)],
                                        budget: budget, helper: helper)
    }
    defer { task.cancel() }
    var pid: Int32?
    for _ in 0..<100 {
        pid = (try? String(contentsOf: started, encoding: .utf8)).flatMap(Int32.init)
        if pid != nil { break }
        try await Task.sleep(for: .milliseconds(20))
    }
    let processID = try #require(pid)
    let held = try await budget.acquireAvailable(serverIndex: 0, upTo: 1)
    #expect(held.isEmpty)
    for lease in held { await lease.release() }
    let nextDownload = Task {
        let lease = try await budget.acquire(serverIndex: 0, isLookahead: false, generation: 0)
        let processStillAlive = kill(processID, 0) == 0
        await lease.release()
        return processStillAlive
    }
    defer { nextDownload.cancel() }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(try await nextDownload.value == false)
}

@Test(.timeLimit(.minutes(2)))
func directSearchAcceptsHelperResultAfter90Seconds() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }

    let helper = root.appendingPathComponent("helper")
    let nzb = Data("""
        <nzb>
          <file subject='"example.txt" yEnc'><segments><segment number="1" bytes="3">part@example.invalid</segment></segments></file>
        </nzb>
        """.utf8).base64EncodedString()
    let script = """
        #!/bin/sh
        /bin/cat >/dev/null
        /bin/sleep 92
        printf '%s' '{"status":"found","nzb":"\(nzb)"}'
        """
    try Data(script.utf8).write(to: helper)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)

    let server = try NNTPServer(host: "example.invalid")
    let budget = DownloadConnectionBudget(serverLimits: [1])
    let link = try NZBLink("nzblnk:?h=example&g=alt.binaries.example")
    let start = ContinuousClock.now
    let file = try await NNTPDirectSearch.find(link, servers: [.init(server: server, connections: 1)],
                                               budget: budget, helper: helper)
    #expect(start.duration(to: .now) > .seconds(90))
    #expect(try DirectNZB(data: file.data).files.first?.suggestedFilename == "example.txt")
}
