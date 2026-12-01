import Foundation
import Testing
@testable import OpenIslandApp

struct ClaudeDesktopSidebarTests {
    @Test
    func questionIsTheLastSentenceOfTheRecapPart() {
        let report = "Recorded a 14 s demo. The comment needs your OK. Post the demo video as a comment on web#21812? ⏎ The demo is recorded."
        #expect(
            ClaudeDesktopSidebarParser.waitingQuestion(fromTurnReport: report)
                == "Post the demo video as a comment on web#21812?"
        )
    }

    @Test
    func turnWithoutQuestionIsNotWaiting() {
        let report = "Merged the base and fixed CI. ⏎ Is anything else needed? Probably not."
        #expect(ClaudeDesktopSidebarParser.waitingQuestion(fromTurnReport: report) == nil)
        #expect(ClaudeDesktopSidebarParser.waitingQuestion(fromTurnReport: nil) == nil)
        #expect(ClaudeDesktopSidebarParser.waitingQuestion(fromTurnReport: "") == nil)
    }

    @Test
    func questionAfterAnEarlierQuestionKeepsOnlyTheLast() {
        let report = "Which K? Two options remain. K = 3 or K = 4?"
        #expect(ClaudeDesktopSidebarParser.waitingQuestion(fromTurnReport: report) == "K = 3 or K = 4?")
    }

    @Test
    func groupScopeReadsGroupsInOrderAndStripsTheCodePrefix() throws {
        let config = """
        {"preferences":{"epitaxyPrefs":{"dframe-group-scopes":{
          "acct/org":{
            "groups":[{"id":"g1","name":"Gen UI","mode":"code"},{"id":"g2","name":"Chat","mode":"chat"},{"id":"g3","name":"Ivy components","mode":"code"}],
            "assignments":{"code:local_a":"g1","code:local_b":"g3"},
            "order":{}
          },
          "acct/other":{"groups":[{"id":"g1","name":"Old name","mode":"code"}],"assignments":{}}
        }}}}
        """
        let scope = try #require(ClaudeDesktopSidebarParser.parseGroupScope(configData: Data(config.utf8), scopeKey: "acct/org"))
        #expect(scope.groups.map(\.name) == ["Gen UI", "Ivy components"])
        #expect(scope.assignments == ["local_a": "g1", "local_b": "g3"])
    }

    @Test
    func groupScopeAcceptsJSONEncodedStrings() throws {
        let config = """
        {"preferences":{"epitaxyPrefs":{"dframe-group-scopes":{
          "acct/org":{"groups":"[{\\"id\\":\\"g1\\",\\"name\\":\\"Gen UI\\"}]","assignments":"{\\"code:local_a\\":\\"g1\\"}"}
        }}}}
        """
        let scope = try #require(ClaudeDesktopSidebarParser.parseGroupScope(configData: Data(config.utf8), scopeKey: "acct/org"))
        #expect(scope.groups.map(\.id) == ["g1"])
        #expect(scope.assignments == ["local_a": "g1"])
    }

    @Test
    func spawnedSessionTakesItsParentsGroup() {
        let parents = ["local_child": "local_parent", "local_parent": "local_root"]
        let assignments = ["local_root": "g1"]
        #expect(
            ClaudeDesktopSidebarParser.resolveGroupID(
                desktopSessionID: "local_child",
                assignments: assignments,
                parentOf: { parents[$0] }
            ) == "g1"
        )
        #expect(
            ClaudeDesktopSidebarParser.resolveGroupID(
                desktopSessionID: "local_orphan",
                assignments: assignments,
                parentOf: { _ in nil }
            ) == nil
        )
    }

    @Test
    func parentCycleStops() {
        let parents = ["local_a": "local_b", "local_b": "local_a"]
        #expect(
            ClaudeDesktopSidebarParser.resolveGroupID(
                desktopSessionID: "local_a",
                assignments: [:],
                parentOf: { parents[$0] }
            ) == nil
        )
    }

    @Test
    func openPullRequestPrefersOwnOpenPR() throws {
        let data = Data("""
        {"sessionId":"local_a","prs":[
          {"prNumber":5181,"repo":"StackAdapt/py-gpt-service","state":"MERGED","own":true},
          {"prNumber":7,"repo":"StackAdapt/web","state":"OPEN","own":false},
          {"prNumber":21819,"repo":"StackAdapt/web","state":"OPEN","own":true}
        ]}
        """.utf8)
        let record = try #require(ClaudeDesktopSidebarParser.parseRecord(data))
        #expect(ClaudeDesktopSidebarParser.openPullRequest(in: record)?.label == "web#21819")
    }

    @Test
    func loaderResolvesTitleGroupQuestionAndPR() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("desktop-sidebar-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = root.appendingPathComponent("claude-code-sessions/acct/org", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)

        try Data("""
        {"sessionId":"local_parent","cliSessionId":"cli-parent","title":"Reporting components"}
        """.utf8).write(to: sessions.appendingPathComponent("local_parent.json"))
        try Data("""
        {"sessionId":"local_child","cliSessionId":"cli-child","title":"IPA-159: table colour scale",
         "spawnedFrom":{"sessionId":"local_parent"},
         "prs":[{"prNumber":21812,"repo":"StackAdapt/web","state":"OPEN","own":true}],
         "lastTurnReport":"The demo is recorded. Post the demo video on web#21812? ⏎ Done.",
         "lastTurnEdgeAt":1796079321487}
        """.utf8).write(to: sessions.appendingPathComponent("local_child.json"))

        let config = root.appendingPathComponent("claude_desktop_config.json")
        try Data("""
        {"preferences":{"epitaxyPrefs":{"dframe-group-scopes":{"acct/org":{
          "groups":[{"id":"g-ivy","name":"Ivy components","mode":"code"}],
          "assignments":{"code:local_parent":"g-ivy"}
        }}}}}
        """.utf8).write(to: config)

        let loader = ClaudeDesktopSidebarLoader(
            sessionsRoot: root.appendingPathComponent("claude-code-sessions", isDirectory: true),
            configURL: config
        )
        let snapshot = loader.load(tracked: [AgentSessionLookupKey(candidateIDs: ["cli-child"])])

        let info = try #require(snapshot.sessionsByCLIID["cli-child"])
        #expect(info.desktopSessionID == "local_child")
        #expect(info.title == "IPA-159: table colour scale")
        #expect(info.groupID == "g-ivy")
        #expect(info.waitingQuestion == "Post the demo video on web#21812?")
        #expect(info.openPullRequest?.label == "web#21812")
        #expect(abs((info.lastTurnEndedAt?.timeIntervalSince1970 ?? 0) - 1_796_079_321.487) < 0.001)
        #expect(snapshot.groups.map(\.name) == ["Ivy components"])
    }

    @Test
    func compactAgeBuckets() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(AppModel.compactAge(since: now.addingTimeInterval(-30), now: now) == "1m")
        #expect(AppModel.compactAge(since: now.addingTimeInterval(-45 * 60), now: now) == "45m")
        #expect(AppModel.compactAge(since: now.addingTimeInterval(-26 * 3600), now: now) == "26h")
        #expect(AppModel.compactAge(since: now.addingTimeInterval(-81 * 3600), now: now) == "3d")
    }

    @Test
    func blockedSummaryWinsOverTheTurnReport() throws {
        let blocked = try #require(ClaudeDesktopSidebarParser.parseRecord(Data("""
        {"sessionId":"local_a","lastTurnReport":"All done.","postTurnSummary":{"status_category":"blocked","needs_action":"OK to post the demo comment on web#21812"}}
        """.utf8)))
        #expect(ClaudeDesktopSidebarParser.waitingQuestion(for: blocked) == "OK to post the demo comment on web#21812")

        let completed = try #require(ClaudeDesktopSidebarParser.parseRecord(Data("""
        {"sessionId":"local_b","lastTurnReport":"Ship it?","postTurnSummary":{"status_category":"completed","needs_action":""}}
        """.utf8)))
        #expect(ClaudeDesktopSidebarParser.waitingQuestion(for: completed) == nil)

        let noSummary = try #require(ClaudeDesktopSidebarParser.parseRecord(Data("""
        {"sessionId":"local_c","lastTurnReport":"Built it. Ship it?"}
        """.utf8)))
        #expect(ClaudeDesktopSidebarParser.waitingQuestion(for: noSummary) == "Ship it?")
    }

    @Test
    func questionParserHandlesCJKClosersAndAbbreviations() {
        #expect(ClaudeDesktopSidebarParser.waitingQuestion(fromTurnReport: "已录好。要发布吗？") == "要发布吗？")
        #expect(ClaudeDesktopSidebarParser.waitingQuestion(fromTurnReport: "Done. Post it on \"web\"?\"") == "Post it on \"web\"?")
        #expect(ClaudeDesktopSidebarParser.waitingQuestion(fromTurnReport: "Done. Should I use a flag, e.g. --dry-run?") == "Should I use a flag, e.g. --dry-run?")
        #expect(ClaudeDesktopSidebarParser.waitingQuestion(fromTurnReport: "Done. Merge it? 🙂") == "Merge it?")
    }

    @Test
    func archivingDropsAnAlreadyCachedRecord() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("desktop-sidebar-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = root.appendingPathComponent("claude-code-sessions/acct/org", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let record = sessions.appendingPathComponent("local_a.json")
        try Data(#"{"cliSessionId":"cli-a","sessionId":"local_a","title":"A"}"#.utf8).write(to: record)

        let loader = ClaudeDesktopSidebarLoader(
            sessionsRoot: root.appendingPathComponent("claude-code-sessions", isDirectory: true),
            configURL: root.appendingPathComponent("missing.json")
        )
        let key = AgentSessionLookupKey(candidateIDs: ["cli-a"])
        #expect(loader.load(tracked: [key]).sessionsByCLIID["cli-a"]?.title == "A")

        try Data(#"{"cliSessionId":"cli-a","sessionId":"local_a","title":"A","isArchived":true}"#.utf8).write(to: record)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(5)], ofItemAtPath: record.path)
        #expect(loader.load(tracked: [key]).sessionsByCLIID["cli-a"] == nil)
    }

    @Test
    func compactAgeCapsAHugeAge() {
        #expect(AppModel.compactAge(since: .distantPast, now: Date(timeIntervalSince1970: 1_000_000)) == "999d")
    }
}
