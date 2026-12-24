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
        let explained = try fakeLode(#"echo '{"ok": false, "exit_code": 1, "error": "run lode init"}'; exit 1"#)
        #expect(LodeSlotMonitor.readStatus(executable: explained) == .failure(.init(message: "run lode init")))
        defer { for url in [good, failing, garbled, slow, explained] { try? FileManager.default.removeItem(at: url) } }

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
    @MainActor
    func slotsAreDroppedAfterFiveMinutesWithoutAGoodRead() throws {
        let slots = try #require(LodeSlot.parse(statusJSON: Data(Self.status.utf8)))
        let monitor = LodeSlotMonitor(findExecutable: { nil })
        let start = Date(timeIntervalSince1970: 1000)
        monitor.apply(.success(slots), now: start)
        monitor.apply(.failure(.init(message: "x")), now: start + 299)
        #expect(monitor.summary?.slotText == "S 1/2")
        monitor.apply(.failure(.init(message: "x")), now: start + 301)
        #expect(monitor.slots.isEmpty)
        #expect(monitor.lastError == "x")
    }

    @Test
    func onlyAnOpenPortIsListening() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = bind(descriptor, $0, length)
                _ = getsockname(descriptor, $0, &length)
            }
        }
        let port = Int(UInt16(bigEndian: address.sin_port))
        #expect(!LodeSlotMonitor.isListening(on: port))
        listen(descriptor, 16)
        #expect(LodeSlotMonitor.isListening(on: port))
        #expect(!LodeSlotMonitor.isListening(on: 70000))

        let lode = try fakeLode(#"echo '{"1": {"services": {}, "backend": {"url": "http://localhost:\#(port)"}, "last_up": {"services": ["backend"]}}}'"#)
        defer { try? FileManager.default.removeItem(at: lode) }
        #expect(try LodeSlotMonitor.readStatus(executable: lode).get().map(\.state) == [.up])
    }

    @Test
    func aPidThatIsNotFFmpegIsNotARecorder() {
        #expect(!LodeSlotMonitor.isRecorderAlive(ProcessInfo.processInfo.processIdentifier))
        #expect(!LodeSlotMonitor.isRecorderAlive(-1))
    }

    @Test
    func aRunningFFmpegIsARecorder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let binary = folder.appendingPathComponent("ffmpeg")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: binary)
        let signing = try Process.run(URL(fileURLWithPath: "/usr/bin/codesign"), arguments: ["-f", "-s", "-", binary.path])
        signing.waitUntilExit()
        let process = Process()
        process.executableURL = binary
        process.arguments = ["30"]
        try process.run()
        defer { process.terminate() }
        #expect(LodeSlotMonitor.isRecorderAlive(process.processIdentifier))
    }

    @Test
    @MainActor
    func aRowIsNamedByBranchThenFolderThenPyGPT() throws {
        let json = #"{"1":{"services":{},"bindings":{"web":{"path":"/w/a","branch":"HEAD"}}},"2":{"services":{},"bindings":{"pygpt":{"path":"/p/b","branch":"x"}}}}"#
        let slots = try #require(LodeSlot.parse(statusJSON: Data(json.utf8)))
        #expect(slots.map(LodeSlotsView.title) == ["a", "x"])
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test
    @MainActor
    func aGoodReadClearsTheErrorAndAStoppedMonitorStaysEmpty() async throws {
        let lode = try fakeLode("[ -e \"$0.ok\" ] || exit 3\ncat <<'J'\n\(Self.status)\nJ")
        let flag = URL(fileURLWithPath: lode.path + ".ok")
        defer { for url in [lode, flag] { try? FileManager.default.removeItem(at: url) } }
        let monitor = LodeSlotMonitor(findExecutable: { lode }, recordingsDirectory: flag)
        monitor.start()
        try await waitUntil { monitor.lastError != nil }
        #expect(monitor.lastError == "lode status exited 3")
        try Data().write(to: flag)
        monitor.refresh()
        try await waitUntil { !monitor.slots.isEmpty }
        #expect(monitor.slots.count == 2)
        #expect(monitor.lastError == nil)
        monitor.refresh()
        monitor.stop()
        try await Task.sleep(for: .milliseconds(500))
        #expect(monitor.slots.isEmpty)
        #expect(!monitor.hasLoaded)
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

        let row = LodeSlotsView.group([
            try take("http://localhost:3101/a", phase: "ready"), try take("http://localhost:3101/b", phase: "failed"),
            try take("http://localhost:3101/c"),
        ], slots: slots)
        #expect(row.bySlot[1]?.map(\.phase) == [.recording, .ready, .failed])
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
