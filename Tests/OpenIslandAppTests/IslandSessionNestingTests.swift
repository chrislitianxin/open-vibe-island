import Foundation
import Testing
@testable import OpenIslandApp
import OpenIslandCore

struct IslandSessionNestingTests {
    private func session(_ id: String) -> AgentSession {
        AgentSession(id: id, title: id, tool: .claudeCode, origin: .live, attachmentState: .attached,
                     phase: .running, summary: "", updatedAt: Date(timeIntervalSince1970: 10_000))
    }

    @Test
    func aSessionStartedFromAnotherSitsUnderItInTheParentsSection() {
        let sections = [
            IslandSessionSection(id: "a", title: "A", sessions: [session("p"), session("x")]),
            IslandSessionSection(id: "b", title: "B", sessions: [session("c1"), session("g"), session("c2")], isFolded: true),
            IslandSessionSection(id: "c", title: "C", sessions: [session("orphan")]),
        ]
        let nested = IslandSessionSection.nested(sections, parentOf: ["c1": "p", "c2": "p", "g": "c1", "orphan": "gone"])
        #expect(nested.map(\.id) == ["a", "c"])
        #expect(nested[0].sessions.map(\.id) == ["p", "c1", "g", "c2", "x"])
        #expect(nested[0].depths == ["c1": 1, "g": 2, "c2": 1])
        #expect(nested[0].childCounts == ["p": 2, "c1": 1])
        #expect(nested[1].sessions.map(\.id) == ["orphan"])
        #expect(nested[1].depths.isEmpty)
    }

    @Test
    func aParentLoopLeavesTheListFlat() {
        let sections = [IslandSessionSection(id: "a", title: "A", sessions: [session("p"), session("q")])]
        let nested = IslandSessionSection.nested(sections, parentOf: ["p": "q", "q": "p", "x": "x"])
        #expect(nested[0].sessions.map(\.id) == ["p", "q"])
        #expect(nested[0].depths.isEmpty)
        #expect(IslandSessionSection.nested(sections, parentOf: [:])[0].sessions.count == 2)
    }
}
