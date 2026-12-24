import Foundation
import Testing
@testable import OpenIslandCore

struct LodeSlotsTests {
    static func status(
        _ number: Int,
        listening: Set<String> = [],
        started: [String]? = ["gateway", "py-gpt"],
        session: Bool = false,
        web: (path: String, branch: String)? = nil,
        pygpt: (path: String, branch: String)? = nil
    ) -> String {
        let ports = ["frontend": 3001, "gateway": 4000, "internal-mcp": 4009, "py-gpt": 8080].mapValues { $0 + number * 100 }
        let services = ports.map { #""\#($0)": {"port": \#($1), "listening": \#(listening.contains($0))}"# }
        func binding(_ value: (path: String, branch: String)?) -> String {
            value.map { #"{"path": "\#($0.path)", "branch": "\#($0.branch)"}"# } ?? "null"
        }
        let lastUp = started.map { #"{"services": [\#($0.map { "\"\($0)\"" }.joined(separator: ","))]}"# } ?? "null"
        return #"""
        "\#(number)": {"services": {\#(services.joined(separator: ","))}, "session": \#(session),
          "bindings": {"web": \#(binding(web)), "pygpt": \#(binding(pygpt))},
          "last_up": \#(lastUp), "last_used": 1797867834}
        """#
    }

    static func parse(_ entries: String...) -> [LodeSlot] {
        LodeSlot.parse(statusJSON: Data("{\(entries.joined(separator: ","))}".utf8)) ?? []
    }

    @Test
    func stateComesFromTheServicesTheLastUpStarted() {
        let slots = Self.parse(
            Self.status(0, listening: ["gateway"]),
            Self.status(4),
            Self.status(3, session: true),
            Self.status(2, listening: ["gateway"], session: true),
            Self.status(1, listening: ["gateway", "py-gpt"], session: true)
        )
        #expect(slots.map(\.number) == [1, 2, 3, 4])
        #expect(slots.map(\.state) == [.up, .partial, .stopped, .down])
        #expect(slots[1].services.map(\.name) == ["frontend", "gateway", "internal-mcp", "py-gpt"])
        #expect(slots[1].services.map(\.state) == [.elsewhere, .listening, .elsewhere, .stopped])
        #expect(slots[0].lastUsed == Date(timeIntervalSince1970: 1_797_867_834))
    }

    @Test
    func theBackendAndWorkersCountWhenTheLastUpStartedThem() throws {
        func slot(_ started: String, worker: Bool, backendUp: Bool, session: Bool = true) throws -> LodeSlot {
            let json = #"{"1": {"services": {"py-gpt": {"port": 8180, "listening": true}}, "session": \#(session), "backend": {"url": "http://localhost:3105"}, "temporal": {"workers": {"memory-worker": \#(worker)}}, "last_up": {"services": [\#(started)]}}}"#
            let slots = try #require(LodeSlot.parse(statusJSON: Data(json.utf8)) { $0 == 3105 && backendUp })
            return try #require(slots.first)
        }
        let all = #""py-gpt", "backend", "memory-worker""#
        let up = try slot(all, worker: true, backendUp: true)
        #expect(up.state == .up)
        #expect(up.services.map(\.name) == ["py-gpt", "backend", "memory-worker"])
        #expect(up.services.map(\.port) == [8180, 3105, nil])
        #expect(try slot(all, worker: false, backendUp: true).state == .partial)
        #expect(try slot(all, worker: true, backendUp: false).state == .partial)
        #expect(try slot(all, worker: true, backendUp: true, session: false).services.last?.state == .stopped)
        #expect(try slot(#""py-gpt""#, worker: false, backendUp: false).services.map(\.name) == ["py-gpt"])
    }

    @Test
    func onlyAListeningFrontendHasAnAddress() {
        let slots = Self.parse(Self.status(5, listening: ["frontend"]), Self.status(6, listening: ["gateway"]))
        #expect(slots.map(\.frontendURL?.absoluteString) == ["http://localhost:3501", nil])
    }

    @Test
    func detachedAndMissingBranchesAreNil() {
        let slots = Self.parse(Self.status(2, web: ("/w/a", "HEAD"), pygpt: ("/w/b", "?")), Self.status(3, web: ("/w/c", "x")))
        #expect(slots[0].web == .init(path: "/w/a", branch: nil))
        #expect(slots[0].pyGPT == .init(path: "/w/b", branch: nil))
        #expect(slots[1].web?.branch == "x")
        #expect(slots[1].pyGPT == nil)
        let blank = Self.parse(Self.status(4, web: ("", "x"), pygpt: ("/w/d", "")))
        #expect(blank[0].web == nil)
        #expect(blank[0].pyGPT == .init(path: "/w/d", branch: nil))
    }

    @Test
    func aSlotThatDoesNotParseIsSkippedAndOtherOutputIsRefused() {
        #expect(Self.parse(#""1": {"services": 4}"#, Self.status(2)).map(\.number) == [2])
        #expect(LodeSlot.parse(statusJSON: Data("lode: no slots".utf8)) == nil)
        #expect(LodeSlot.parse(statusJSON: Data("[]".utf8)) == nil)
        #expect(LodeSlot.parse(statusJSON: Data(#"{"error": "x"}"#.utf8)) == nil)
        #expect(LodeSlot.parse(statusJSON: Data("{}".utf8)) == [])
    }

    private func session(_ id: String, in folder: String?, updatedAt: Double = 0) -> AgentSession {
        AgentSession(
            id: id, title: id, tool: .claudeCode, phase: .running, summary: "",
            updatedAt: Date(timeIntervalSince1970: updatedAt),
            jumpTarget: JumpTarget(terminalApp: "Ghostty", workspaceName: "w", paneTitle: "p", workingDirectory: folder)
        )
    }

    @Test
    func ownersWorkInsideTheSlotsWorktrees() {
        let slots = Self.parse(
            Self.status(1, web: ("/dev/web", "main"), pygpt: ("/dev/py", "main")),
            Self.status(2, web: ("/dev/web/.claude/worktrees/a", "a")),
            Self.status(3, web: ("/dev/web/nested", "n"))
        )
        let owners = LodeSlotOwner.sessions([
            session("root", in: "/dev/web", updatedAt: 1),
            session("inside", in: "/dev/web/frontend", updatedAt: 3),
            session("py", in: "/dev/py", updatedAt: 2),
            session("nested", in: "/dev/web/.claude/worktrees/a/frontend"),
            session("unbound", in: "/dev/web/.claude/worktrees/b"),
            session("deep", in: "/dev/web/nested/src"),
            session("sibling", in: "/dev/web-other"),
            session("nowhere", in: nil),
        ], in: slots)
        #expect(owners.mapValues { $0.map(\.id) } == [1: ["inside", "py", "root"], 2: ["nested"], 3: ["deep"]])
    }

    private func take(_ phase: String, url: String? = nil, pid: Int? = 7, updatedAt: Double = 1000) throws -> LodeRecording {
        let fields: [String: Any?] = [
            "schema": 1, "name": "n", "session": "s", "url": url, "raw": "/r.mp4", "video": "/v.mp4",
            "pid": pid, "phase": phase, "startedAt": 900, "updatedAt": updatedAt,
        ]
        let data = try JSONSerialization.data(withJSONObject: fields.mapValues { $0 ?? NSNull() })
        return try JSONDecoder().decode(LodeRecording.self, from: data)
    }

    @Test
    func takesExpire() throws {
        func current(_ take: LodeRecording, after seconds: Double, alive: Bool = false) -> Bool {
            take.isCurrent(now: Date(timeIntervalSince1970: 1000 + seconds)) { _ in alive }
        }
        #expect(current(try take("recording"), after: 9000, alive: true))
        #expect(!current(try take("recording"), after: 1))
        #expect(current(try take("recording", pid: nil), after: 3599))
        #expect(!current(try take("recording", pid: nil), after: 3601))
        #expect(current(try take("processing"), after: 1799))
        #expect(!current(try take("processing"), after: 1801))
        for phase in ["stopped", "ready", "failed"] {
            #expect(current(try take(phase), after: 599))
            #expect(!current(try take(phase), after: 601))
        }
    }

    @Test
    func aTakeBelongsToTheSlotThatServesItsPort() throws {
        let slots = Self.parse(Self.status(1), Self.status(5))
        #expect(try take("recording", url: "http://localhost:3501/ivy").slotNumber(in: slots) == 5)
        #expect(try take("recording", url: "http://localhost:8871/").slotNumber(in: slots) == nil)
        #expect(try take("recording", url: "https://app.example.com/").slotNumber(in: slots) == nil)
        #expect(try take("recording").slotNumber(in: slots) == nil)
    }

    @Test
    func loadReadsTheFolderNewestFirstAndSkipsBadFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lode-takes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(LodeRecording.load(from: folder, now: .now, isRecorderAlive: { _ in true }).isEmpty)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func write(_ file: String, started: Int, phase: String = "recording") throws {
            try Data(#"{"name":"\#(file)","session":"s","raw":"\#(file)","video":"v","pid":1,"phase":"\#(phase)","startedAt":\#(started),"updatedAt":\#(started)}"#.utf8)
                .write(to: folder.appendingPathComponent(file))
        }
        try write("1.json", started: 1)
        try write("2.json", started: 2)
        try write("3.json", started: 3, phase: "someday")
        try write(".4.json", started: 4)
        try write("6.tmp", started: 6)
        try write("7.json", started: 7, phase: "ready")
        try Data("{".utf8).write(to: folder.appendingPathComponent("5.json"))
        #expect(LodeRecording.load(from: folder, now: .now, isRecorderAlive: { _ in true }).map(\.name) == ["2.json", "1.json"])
    }
}
