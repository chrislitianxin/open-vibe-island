import Foundation
import Testing
@testable import OpenIslandCore

struct DeskFileTests {
    /// Trimmed from a real desk.json (1 Dec 2026) with questions, titles,
    /// names and links replaced. `futureField` stands for fields a later
    /// producer adds.
    static let fixture = """
    {
      "schema": 1,
      "at": "2026-12-01T05:18:06.844516Z",
      "questions": [
        {"hours": 2.5, "kind": "info", "question": "Question 1?", "title": "Session 1", "transcriptId": "00000000-1111-4000-8000-000000000000", "sessionId": "local_00000000-0000-4000-8000-000000000000", "link": "claude://claude.ai/epitaxy/local_00000000-0000-4000-8000-000000000000", "project": "Project 1"},
        {"hours": 3.0, "kind": "go_ahead", "question": "Question 2?", "title": "Session 2", "transcriptId": "00000001-1111-4000-8000-000000000000", "sessionId": "local_00000001-0000-4000-8000-000000000000", "link": "claude://claude.ai/epitaxy/local_00000001-0000-4000-8000-000000000000", "project": "Project 2"},
        {"hours": 5.9, "kind": "outward", "question": "Question 3?", "title": "CLI session", "transcriptId": "00000002-1111-4000-8000-000000000000"}
      ],
      "projects": [
        {"id": "cg-0", "name": "Project 1", "total": 30, "done": 0, "waiting": 6, "running": 0, "idle": 24, "prs": {"merged": 13, "open": 2, "needsYou": 1}},
        {"id": "cg-1", "name": "Project 2", "total": 113, "done": 3, "waiting": 5, "running": 3, "idle": 102}
      ],
      "prs": [
        {"ref": "repo#100", "url": "https://github.com/example/repo/pull/100", "title": "PR title 1", "action": "Merge", "idle": 11.4, "canMerge": true},
        {"ref": "repo#101", "url": "https://github.com/example/repo/pull/101", "title": "PR title 2", "action": "Merge", "idle": 0.5, "canMerge": true},
        {"ref": "repo#102", "url": "https://github.com/example/repo/pull/102", "title": "PR title 3", "action": "Resolve conflict", "idle": 5.4, "canMerge": false}
      ],
      "inReview": 7,
      "reviews": [
        {"ref": "repo#200", "url": "https://github.com/example/repo/pull/200", "title": "Review title 1", "author": "author1", "age": 0.2},
        {"ref": "repo#201", "url": "https://github.com/example/repo/pull/201", "title": "Review title 2", "author": "author2", "age": 0.5}
      ],
      "reviewsMore": 32,
      "stale": [
        {"key": "KEY-1", "count": 20, "repos": ["repo"], "idle": 33.0, "urls": ["https://github.com/example/repo/pull/300"]},
        {"key": "KEY-2", "count": 13, "repos": ["repo"], "idle": 26.4, "urls": ["https://github.com/example/repo/pull/301"]}
      ],
      "staleTotal": 95,
      "running": [
        {"title": "Running session", "sessionId": "local_0000000a-0000-4000-8000-000000000000", "cliSessionId": "0000000a-2222-4000-8000-000000000000", "link": "claude://claude.ai/epitaxy/local_0000000a-0000-4000-8000-000000000000"}
      ],
      "errors": [],
      "probe": {"sessions": "ok", "ask_stats": "ok", "prs": "ok"},
      "futureField": {"nested": [1, 2, 3]}
    }
    """

    @Test
    func decodesSchemaOneFixture() throws {
        guard case let .loaded(desk) = DeskFileLoader.decode(Data(Self.fixture.utf8)) else {
            Issue.record("fixture did not load")
            return
        }
        #expect(desk.schema == 1)
        #expect(desk.questions.count == 3)
        #expect(desk.questions[0].sessionId == "local_00000000-0000-4000-8000-000000000000")
        #expect(desk.questions[0].project == "Project 1")
        #expect(desk.questions[2].sessionId == nil)
        #expect(desk.questions[2].link == nil)
        #expect(desk.projects.map(\.total) == [30, 113])
        #expect(desk.projects[0].prs == DeskFile.PullRequestCounts(merged: 13, open: 2, needsYou: 1))
        #expect(desk.projects[1].prs == nil)
        #expect(desk.prs.map(\.action) == ["Merge", "Merge", "Resolve conflict"])
        #expect(desk.reviewsOwed == 34)
        #expect(desk.staleTotal == 95)
        #expect(desk.running.count == 1)
        #expect(desk.errors.isEmpty)
    }

    @Test
    func parsesMicrosecondTimestamp() throws {
        let date = try #require(DeskFile.parseTimestamp("2026-12-01T05:18:06.844516Z"))
        #expect(abs(date.timeIntervalSince1970 - 1_796_102_286.844) < 0.01)
        #expect(DeskFile.parseTimestamp("2026-12-01T05:18:06Z") != nil)
        #expect(DeskFile.parseTimestamp("2026-12-01T05:18:06.844516+00:00") != nil)
        #expect(DeskFile.parseTimestamp("not a date") == nil)
    }

    @Test
    func missingListsDecodeAsEmpty() {
        guard case let .loaded(desk) = DeskFileLoader.decode(Data(#"{"schema": 1, "at": "2026-12-01T05:18:06Z"}"#.utf8)) else {
            Issue.record("minimal file did not load")
            return
        }
        #expect(desk.questions.isEmpty)
        #expect(desk.reviewsOwed == 0)
        #expect(desk.builtAt != nil)
    }

    @Test
    func otherSchemaIsUnsupported() {
        #expect(DeskFileLoader.decode(Data(#"{"schema": 2, "questions": "changed shape"}"#.utf8)) == .unsupportedSchema(2))
    }

    @Test
    func garbageIsUnreadable() {
        guard case .unreadable = DeskFileLoader.decode(Data("not json".utf8)) else {
            Issue.record("expected unreadable")
            return
        }
    }

    @Test
    func missingFileIsMissing() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-island-desk-\(UUID().uuidString)/desk.json")
        #expect(DeskFileLoader.load(from: url) == .missing)
    }

    @Test
    func loadsFileFromDisk() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-island-desk-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("desk.json")
        try Self.fixture.write(to: url, atomically: true, encoding: .utf8)
        guard case let .loaded(desk) = DeskFileLoader.load(from: url) else {
            Issue.record("file did not load")
            return
        }
        #expect(desk.prs.count == 3)
    }

    @Test
    func rankAndPromoteAreOptional() throws {
        let json = #"""
        {"schema": 1, "at": "2026-12-08T12:00:00Z",
         "projects": [{"id": "a", "name": "Ranked", "total": 1, "done": 0, "waiting": 0, "running": 0, "idle": 1, "rank": 0},
                      {"id": "b", "name": "Parked", "total": 1, "done": 0, "waiting": 0, "running": 0, "idle": 1}],
         "myPrs": [{"ref": "w#1", "url": "https://github.com/o/w/pull/1", "title": "A", "stage": "draft", "promote": true},
                   {"ref": "w#2", "url": "https://github.com/o/w/pull/2", "title": "B", "stage": "draft"}]}
        """#
        guard case let .loaded(desk) = DeskFileLoader.decode(Data(json.utf8)) else {
            Issue.record("file did not load")
            return
        }
        #expect(desk.projects.map(\.rank) == [0, nil])
        #expect(desk.myPrs.map(\.promote) == [true, nil])
    }
}
