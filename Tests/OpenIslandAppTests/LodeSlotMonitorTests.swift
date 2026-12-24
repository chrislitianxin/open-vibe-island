import Foundation
import OpenIslandCore
import Testing
@testable import OpenIslandApp

struct LodeSlotMonitorTests {
    private func fakeLode(_ body: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lode-\(UUID().uuidString)")
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private static let status = #"""
    {"0": {"services": {"frontend": {"port": 3001, "listening": true}}},
     "1": {"services": {"frontend": {"port": 3101, "listening": true}}},
     "2": {"services": {"frontend": {"port": 3201, "listening": false}}}}
    """#

    private func take(_ url: String?, phase: String = "recording") throws -> LodeRecording {
        let address = url.map { "\"\($0)\"" } ?? "null"
        return try JSONDecoder().decode(LodeRecording.self, from: Data(#"{"name":"n","session":"s","url":\#(address),"raw":"\#(address.hashValue)","video":"v","pid":null,"phase":"\#(phase)","startedAt":1,"updatedAt":1}"#.utf8))
    }

    @Test
    func readsStatusAndNamesEachFailure() throws {
        let good = try fakeLode("[ \"$*\" = 'status --json' ] && cat <<'J'\n\(Self.status)\nJ")
        let failing = try fakeLode("exit 3")
        let garbled = try fakeLode("echo hello")
        let slow = try fakeLode("exec sleep 5")
        defer { for url in [good, failing, garbled, slow] { try? FileManager.default.removeItem(at: url) } }

        #expect(try LodeSlotMonitor.readStatus(executable: good).get().map(\.state) == [.up, .down])
        #expect(LodeSlotMonitor.readStatus(executable: failing) == .failure(.init(message: "lode status exited 3")))
        #expect(LodeSlotMonitor.readStatus(executable: garbled) == .failure(.init(message: "lode status printed no slot list")))
        #expect(LodeSlotMonitor.readStatus(executable: slow, timeout: 0.3) == .failure(.init(message: "lode status did not answer in 0 s")))
    }

    @Test
    @MainActor
    func withoutLodeTheTabStaysHidden() {
        let monitor = LodeSlotMonitor(findExecutable: { nil })
        monitor.start()
        #expect(!monitor.isAvailable)
        #expect(monitor.summary == nil)
    }

    @Test
    func aPidThatIsNotFFmpegIsNotARecorder() {
        #expect(!LodeSlotMonitor.isRecorderAlive(ProcessInfo.processInfo.processIdentifier))
        #expect(!LodeSlotMonitor.isRecorderAlive(-1))
    }

    @Test
    @MainActor
    func summaryCountsRunningSlotsAndNamesTheRecordedOnes() throws {
        let slots = try #require(LodeSlot.parse(statusJSON: Data(Self.status.utf8)))
        let down = slots.filter { !$0.isRunning }
        #expect(LodeSlotSummary(slots: down, recordings: []) == nil)
        #expect(LodeSlotSummary(slots: down, recordings: [try take("http://localhost:3101", phase: "ready")]) == nil)

        let up = try #require(LodeSlotSummary(slots: slots, recordings: []))
        #expect(up.slotText == "S 1/2")
        #expect(!up.isRecording)

        let recording = try #require(LodeSlotSummary(slots: slots, recordings: [
            try take("http://localhost:3201"), try take("http://localhost:3101"), try take("http://localhost:9999"),
        ]))
        #expect(recording.recordingText == "1,2")

        let outside = try #require(LodeSlotSummary(slots: down, recordings: [try take(nil)]))
        #expect(outside.slotText == nil)
        #expect(outside.isRecording)
        #expect(outside.recordingText.isEmpty)
    }

    @Test
    @MainActor
    func takesOutsideEverySlotAreListedApart() throws {
        let slots = try #require(LodeSlot.parse(statusJSON: Data(Self.status.utf8)))
        let groups = LodeSlotsView.group([try take("http://localhost:3101/a"), try take("http://localhost:9999")], slots: slots)
        #expect(groups.bySlot.mapValues(\.count) == [1: 1])
        #expect(groups.other.map(\.url) == ["http://localhost:9999"])
    }

    @Test
    @MainActor
    func theClosedPillWidensForSlotsOnlyOnAnExternalDisplay() throws {
        let slots = try #require(LodeSlot.parse(statusJSON: Data(Self.status.utf8)))
        let summary = try #require(LodeSlotSummary(slots: slots, recordings: [try take("http://localhost:3101")]))
        func width(_ layout: V6ClosedLayout, _ summary: LodeSlotSummary?) -> CGFloat {
            V6ClosedPill(mode: .idle, label: nil, rightSlot: .count(3), slots: summary, layout: layout, physicalNotchWidth: 200).resolvedWidth
        }
        #expect(width(.macbook, summary) == width(.macbook, nil))
        #expect(width(.external, summary) > width(.external, nil) + V6LodeSlotsView.intrinsicWidth(of: summary) - 1)
    }
}
