import Foundation
import Testing
@testable import OpenIslandApp
import OpenIslandCore

@MainActor
@Suite(.serialized)
struct ClaudeDesktopSectionsTests {
    init() {
        [
            "appearance.island.v8.sessionGroup",
            "appearance.island.v8.sessionSort",
            "appearance.island.v8.notch.sessionGroup",
            "appearance.island.v8.notch.sessionSort",
            "appearance.island.v8.topBar.sessionGroup",
            "appearance.island.v8.topBar.sessionSort",
            "claudeDesktop.parkedGroupIDs",
        ].forEach(UserDefaults.standard.removeObject(forKey:))
    }

    private func desktopSession(_ id: String, phase: SessionPhase, updatedAt: Date) -> AgentSession {
        var session = AgentSession(
            id: id,
            title: "Claude · \(id)",
            tool: .claudeCode,
            origin: .live,
            attachmentState: .attached,
            phase: phase,
            summary: "",
            updatedAt: updatedAt,
            jumpTarget: JumpTarget(
                terminalApp: "Claude.app",
                workspaceName: "IVY-5933-one-envelope",
                paneTitle: "",
                workingDirectory: "/tmp/IVY-5933-one-envelope",
                claudeSessionID: id
            )
        )
        session.isProcessAlive = true
        return session
    }

    private func info(
        _ id: String,
        group: String,
        question: String? = nil,
        waitedHours: Double = 0,
        now: Date
    ) -> ClaudeDesktopSessionInfo {
        ClaudeDesktopSessionInfo(
            desktopSessionID: "local_\(id)",
            title: "Title \(id)",
            groupID: group,
            openPullRequest: nil,
            waitingQuestion: question,
            lastTurnEndedAt: now.addingTimeInterval(-waitedHours * 3600)
        )
    }

    private func makeModel(now: Date) -> AppModel {
        let model = AppModel()
        model.state = SessionState(sessions: [
            desktopSession("running", phase: .running, updatedAt: now),
            desktopSession("waiting-new", phase: .completed, updatedAt: now),
            desktopSession("waiting-old", phase: .completed, updatedAt: now),
            desktopSession("done", phase: .completed, updatedAt: now),
            desktopSession("parked-waiting", phase: .completed, updatedAt: now),
        ])
        model.desktopSidebar.snapshot = ClaudeDesktopSidebarSnapshot(
            groups: [
                ClaudeDesktopGroup(id: "g-ivy", name: "Ivy components"),
                ClaudeDesktopGroup(id: "g-notes", name: "Ivy Notes"),
            ],
            sessionsByCLIID: [
                "running": info("running", group: "g-ivy", now: now),
                "waiting-new": info("waiting-new", group: "g-ivy", question: "Merge it?", waitedHours: 2, now: now),
                "waiting-old": info("waiting-old", group: "g-ivy", question: "Post it?", waitedHours: 30, now: now),
                "done": info("done", group: "g-ivy", now: now),
                "parked-waiting": info("parked-waiting", group: "g-notes", question: "Sign in?", waitedHours: 50, now: now),
            ]
        )
        model.islandSessionGroup = .sidebar
        return model
    }

    @Test
    func desktopSessionsInOneFolderAreNotFoldedIntoOneRow() {
        let model = makeModel(now: .now)
        #expect(model.surfacedSessions.count == 5)
    }

    @Test
    func sectionPutsWaitingFirstOldestFirstThenRunning() {
        let model = makeModel(now: .now)
        let ivy = model.islandSessionSections.first { $0.id == "sidebar-g-ivy" }
        #expect(ivy?.sessions.map(\.id) == ["waiting-old", "waiting-new", "running", "done"])
        #expect(ivy?.title == "Ivy components")
    }

    @Test
    func queueBehindAWaitingCardIsNewestFirstWithoutThatSession() {
        let model = makeModel(now: .now)
        let current = model.state.session(id: "waiting-new")!
        #expect(model.waitingSessions(otherThan: current).map(\.id) == ["waiting-old", "parked-waiting"])
        #expect(model.canQuickReply(to: current))
        #expect(!model.canQuickReply(to: model.state.session(id: "done")!))
    }

    @Test
    func parkedGroupFoldsAndStaysOutOfTheWaitingCount() {
        let model = makeModel(now: .now)
        let parkedSession = model.state.session(id: "parked-waiting")!
        #expect(model.waitingOnUserSessions.map(\.id) == ["parked-waiting", "waiting-old", "waiting-new"])

        model.parkedDesktopGroupIDs = ["g-notes"]
        #expect(model.isParked(parkedSession))
        #expect(model.waitingOnUserSessions.map(\.id) == ["waiting-old", "waiting-new"])
        let parked = model.islandSessionSections.last
        #expect(parked?.id == "sidebar-parked")
        #expect(parked?.isFolded == true)
        #expect(!model.islandListSessions.contains { $0.id == "parked-waiting" })

        model.toggleIslandSectionExpanded("sidebar-parked")
        #expect(model.islandListSessions.contains { $0.id == "parked-waiting" })
    }

    @Test
    func parkingOnlyAppliesUnderTheSidebarGrouping() {
        let model = makeModel(now: .now)
        model.parkedDesktopGroupIDs = ["g-notes"]
        model.islandSessionGroup = .project
        #expect(!model.isParked(model.state.session(id: "parked-waiting")!))
    }

    @Test
    func closedPillShowsWaitingCountAndOldestAge() {
        let model = makeModel(now: .now)
        model.islandRightSlot = .count
        #expect(model.islandClosedRightSlotContent() == .waiting(count: 3, oldestAge: "2d"))
    }

    @Test
    func allSessionsParkedStillLeavesTheParkedSection() {
        let model = makeModel(now: .now)
        model.parkedDesktopGroupIDs = ["g-ivy", "g-notes"]
        #expect(model.islandListSessions.isEmpty)
        #expect(model.islandSessionSections.map(\.id) == ["sidebar-parked"])
    }
}
