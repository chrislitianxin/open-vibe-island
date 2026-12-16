import Foundation
import Testing
@testable import OpenIslandApp
import OpenIslandCore

@MainActor
struct NeedsReplyPopupTests {
    private func completedSession() -> AgentSession {
        AgentSession(
            id: "session-1",
            title: "Claude · open-island",
            tool: .claudeCode,
            origin: .live,
            attachmentState: .attached,
            phase: .completed,
            summary: "Done",
            updatedAt: .now
        )
    }

    @Test
    func closingQuestionIsTheLastLineWhenItAsks() {
        let message = "Tests pass, 606 of 606.\n\nPush the branch and open the draft PR?\n"
        #expect(AppModel.closingQuestion(in: message) == "Push the branch and open the draft PR?")
    }

    @Test
    func aQuestionAboveTheLastLineDoesNotCount() {
        #expect(AppModel.closingQuestion(in: "Should this ship?\n\nI shipped it.") == nil)
        #expect(AppModel.closingQuestion(in: nil) == nil)
        #expect(AppModel.closingQuestion(in: "  \n") == nil)
        #expect(AppModel.closingQuestion(in: "Ship it?\n   \n") == "Ship it?")
        #expect(AppModel.closingQuestion(in: "Fixed the bug in `foo?`") == nil)
        #expect(AppModel.closingQuestion(in: "?") == nil)
    }

    @Test
    func completedCardStaysOpenWhileTheSessionWaitsOnTheUser() {
        let surface = IslandSurface.sessionList(actionableSessionID: "session-1")
        let session = completedSession()
        #expect(surface.autoDismissesWhenPresentedAsNotification(session: session))
        #expect(!surface.autoDismissesWhenPresentedAsNotification(session: session, isWaitingOnUser: true))
    }

    @Test
    func unsubmittedGhosttyReplyPressesNoKey() {
        let target = JumpTarget(
            terminalApp: "Ghostty",
            workspaceName: "open-island",
            paneTitle: "claude ~/open-island",
            terminalSessionID: "ghostty-1"
        )
        let typed = TerminalTextSender.ghosttySendScript(text: "Keep going", target: target, submit: false)
        let sent = TerminalTextSender.ghosttySendScript(text: "Keep going", target: target, submit: true)
        #expect(typed.contains("input text \"Keep going\""))
        #expect(!typed.contains("send key \"enter\""))
        #expect(sent.contains("send key \"enter\""))
    }

    @Test
    func finishedTurnIsUnreadUntilOpenedOrRunningAgain() {
        let model = AppModel()
        func send(_ event: AgentEvent) { model.applyTrackedEvent(event, updateLastActionMessage: false) }
        send(.sessionStarted(SessionStarted(sessionID: "s", title: "Test", tool: .codex, summary: "", timestamp: .now)))
        send(.sessionCompleted(SessionCompleted(sessionID: "s", summary: "Done", timestamp: .now)))
        #expect(model.isUnread(model.state.session(id: "s")!))

        model.markRead("s")
        #expect(!model.isUnread(model.state.session(id: "s")!))

        send(.sessionCompleted(SessionCompleted(sessionID: "s", summary: "Done", timestamp: .now)))
        #expect(model.unreadSessionIDs.isEmpty)
    }
}
