import Darwin
import Foundation
import Observation
import OpenIslandCore

/// Polls `lode status --json` and reads the take files demo-recording writes.
/// Stays empty when `lode` is not installed.
@MainActor
@Observable
final class LodeSlotMonitor {
    static let openInterval: TimeInterval = 15
    static let closedInterval: TimeInterval = 60
    nonisolated static let statusTimeout: TimeInterval = 20
    /// Past this without a good read, the last slot list is dropped.
    static let staleAfter: TimeInterval = 5 * 60

    private(set) var slots: [LodeSlot] = []
    private(set) var recordings: [LodeRecording] = []
    private(set) var executable: URL?
    private(set) var lastError: String?
    private(set) var hasLoaded = false

    var isAvailable: Bool { executable != nil }

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var isPanelOpen: () -> Bool = { false }
    @ObservationIgnored private let findExecutable: () -> URL?
    @ObservationIgnored private let recordingsDirectory: URL
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var recordingsWatcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var lastRefresh = Date.distantPast
    @ObservationIgnored private var lastSuccess = Date.distantPast

    init(
        findExecutable: @escaping () -> URL? = { LodeSlotMonitor.locateExecutable() },
        recordingsDirectory: URL = LodeRecording.defaultDirectory
    ) {
        self.findExecutable = findExecutable
        self.recordingsDirectory = recordingsDirectory
    }

    var summary: LodeSlotSummary? {
        LodeSlotSummary(slots: slots, recordings: recordings)
    }

    func start() {
        guard timer == nil else { return }
        executable = findExecutable()
        guard isAvailable else { return }
        let timer = Timer(timeInterval: Self.openInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        recordingsWatcher?.cancel()
        recordingsWatcher = nil
        executable = nil
        slots = []
        recordings = []
        lastError = nil
        hasLoaded = false
    }

    private func tick() {
        reloadRecordings()
        let interval = isPanelOpen() ? Self.openInterval : Self.closedInterval
        if Date.now.timeIntervalSince(lastRefresh) >= interval - 1 { refresh() }
    }

    func refresh() {
        guard let executable, !isRefreshing else { return }
        isRefreshing = true
        lastRefresh = .now
        reloadRecordings()
        Task.detached(priority: .utility) {
            let result = Self.readStatus(executable: executable)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isRefreshing = false
                guard self.isAvailable else { return }
                self.apply(result)
            }
        }
    }

    func apply(_ result: Result<[LodeSlot], StatusError>, now: Date = .now) {
        var changed = !hasLoaded
        hasLoaded = true
        switch result {
        case let .success(loaded):
            lastSuccess = now
            if slots != loaded { slots = loaded; changed = true }
            if lastError != nil { lastError = nil; changed = true }
        case let .failure(error):
            if lastError != error.message { lastError = error.message; changed = true }
            if !slots.isEmpty, now.timeIntervalSince(lastSuccess) > Self.staleAfter { slots = []; changed = true }
        }
        if changed { onChange?() }
    }

    func reloadRecordings() {
        watchRecordings()
        let loaded = LodeRecording.load(from: recordingsDirectory, now: .now, isRecorderAlive: Self.isRecorderAlive)
        guard loaded != recordings else { return }
        recordings = loaded
        onChange?()
    }

    /// `video.py` renames each state file into place, so the folder is watched. The folder
    /// does not exist before the first take, so this is retried on every tick.
    private func watchRecordings() {
        guard recordingsWatcher == nil else { return }
        let descriptor = open(recordingsDirectory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self, weak source] in
            let isGone = source.map { !$0.data.isDisjoint(with: [.rename, .delete]) } ?? true
            MainActor.assumeIsolated {
                if isGone {
                    self?.recordingsWatcher?.cancel()
                    self?.recordingsWatcher = nil
                }
                self?.reloadRecordings()
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        recordingsWatcher = source
    }

    // MARK: - Processes

    struct StatusError: Error, Equatable { var message: String }

    /// The name check keeps a reused pid from showing an old take as live.
    nonisolated static func isRecorderAlive(_ pid: Int32) -> Bool {
        var buffer = [CChar](repeating: 0, count: Int(MAXCOMLEN) * 2 + 1)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        return String(cString: buffer) == "ffmpeg"
    }

    nonisolated static func isListening(on port: Int) -> Bool {
        guard let port = in_port_t(exactly: port) else { return false }
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        if connected { return true }
        guard errno == EINPROGRESS else { return false }
        var waiting = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
        guard poll(&waiting, 1, 500) == 1 else { return false }
        var failure: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        return getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &failure, &length) == 0 && failure == 0
    }

    nonisolated static func searchPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return (environment["PATH"] ?? "").split(separator: ":").map(String.init) + [
            "\(home)/bin",
            "\(home)/.local/bin",
            "\(home)/.local/share/mise/shims",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ]
    }

    nonisolated static func locateExecutable() -> URL? {
        searchPath()
            .map { URL(fileURLWithPath: $0).appendingPathComponent("lode") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    nonisolated static func readStatus(
        executable: URL,
        timeout: TimeInterval = statusTimeout
    ) -> Result<[LodeSlot], StatusError> {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["status", "--json"]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchPath().joined(separator: ":")
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        do {
            try process.run()
        } catch {
            return .failure(StatusError(message: "lode did not start: \(error.localizedDescription)"))
        }
        let deadline = DispatchWorkItem { process.terminate() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        if process.terminationReason == .uncaughtSignal {
            return .failure(StatusError(message: "lode status did not answer in \(Int(timeout)) s"))
        }
        guard process.terminationStatus == 0 else {
            struct Failure: Decodable { var error: String? }
            let reason = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            return .failure(StatusError(message: reason ?? "lode status exited \(process.terminationStatus)"))
        }
        guard let slots = LodeSlot.parse(statusJSON: data, isListening: isListening) else {
            return .failure(StatusError(message: "lode status printed no slot list"))
        }
        return .success(slots)
    }
}

/// What the closed island says about the slots. nil when no slot runs and nothing records.
struct LodeSlotSummary: Equatable, Hashable {
    var running: Int
    var total: Int
    var isRecording: Bool
    /// Slots being recorded; empty for a take of a page outside every slot.
    var recordingSlots: [Int]

    init?(slots: [LodeSlot], recordings: [LodeRecording]) {
        let live = recordings.filter { $0.phase == .recording }
        running = slots.filter(\.isRunning).count
        total = slots.count
        isRecording = !live.isEmpty
        recordingSlots = Set(live.compactMap { $0.slotNumber(in: slots) }).sorted()
        guard running > 0 || isRecording else { return nil }
    }

    var slotText: String? { running > 0 ? "S \(running)/\(total)" : nil }
    var recordingText: String { recordingSlots.map(String.init).joined(separator: ",") }
}
