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
}
