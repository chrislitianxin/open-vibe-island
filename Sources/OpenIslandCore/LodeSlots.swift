import Foundation

/// One port-offset slot from `lode status --json`.
public struct LodeSlot: Equatable, Identifiable, Codable, Sendable {
    public struct Service: Equatable, Codable, Sendable {
        public enum State: String, Codable, Sendable {
            case listening
            /// The slot's last `lode up` started it and it no longer runs.
            case stopped
            /// The slot never started it, so slot 0 or staging serves it.
            case elsewhere
        }

        public var name: String
        /// nil for a worker, which listens on no port.
        public var port: Int?
        public var state: State
    }

    public struct Binding: Equatable, Codable, Sendable {
        public var path: String
        /// nil when the worktree is on a detached HEAD or its folder is gone.
        public var branch: String?
    }

    public enum State: Equatable, Sendable {
        case up, partial, stopped, down
    }

    public var number: Int
    public var services: [Service]
    public var web: Binding?
    public var pyGPT: Binding?
    /// The slot's tmux session is open.
    public var hasSession: Bool
    public var lastUsed: Date?

    public var id: Int { number }

    public var state: State {
        guard services.contains(where: { $0.state == .listening }) else { return hasSession ? .stopped : .down }
        return services.contains { $0.state == .stopped } ? .partial : .up
    }

    public var isRunning: Bool { state == .up || state == .partial }

    public var frontendURL: URL? {
        guard let port = services.first(where: { $0.name == "frontend" && $0.state == .listening })?.port else { return nil }
        return URL(string: "http://localhost:\(port)")
    }

    static let serviceOrder = ["frontend", "gateway", "internal-mcp", "py-gpt", "backend"]

    /// Slot 0 is the main stack, not a slot a branch is tested on, so it is left out.
    /// Returns nil when the output is not lode's status object. lode does not probe a slot's
    /// own backend proxy, so `isListening` does.
    public static func parse(statusJSON data: Data, isListening: (Int) -> Bool = { _ in false }) -> [LodeSlot]? {
        guard let object = try? JSONDecoder().decode([String: Lossy].self, from: data),
              object.isEmpty || object.keys.contains(where: { Int($0) != nil }) else { return nil }
        return object
            .compactMap { key, entry in
                Int(key).flatMap { number in number == 0 ? nil : entry.raw.map { LodeSlot(number: number, raw: $0, isListening: isListening) } }
            }
            .sorted { $0.number < $1.number }
    }

    private struct Lossy: Decodable {
        var raw: Raw?

        init(from decoder: Decoder) throws { raw = try? Raw(from: decoder) }
    }

    fileprivate struct Raw: Decodable {
        struct Service: Decodable {
            var port: Int
            var listening: Bool
        }

        struct Bindings: Decodable {
            struct Entry: Decodable {
                var path: String?
                var branch: String?
            }

            var web: Entry?
            var pygpt: Entry?
        }

        struct LastUp: Decodable { var services: [String]? }
        struct Backend: Decodable { var url: String? }
        struct Temporal: Decodable { var workers: [String: Bool]? }

        var services: [String: Service]
        var session: Bool?
        var bindings: Bindings?
        var last_up: LastUp?
        var last_used: Double?
        var backend: Backend?
        var temporal: Temporal?
    }
}

private extension LodeSlot {
    init(number: Int, raw: Raw, isListening: (Int) -> Bool) {
        let started = Set(raw.last_up?.services ?? [])
        self.number = number
        var probed: [(name: String, port: Int?, isUp: Bool)] = raw.services.map { ($0, $1.port, $1.listening) }
        if started.contains("backend"), let port = raw.backend?.url.flatMap(URL.init(string:))?.port {
            probed.append(("backend", port, isListening(port)))
        }
        for (name, isUp) in raw.temporal?.workers ?? [:] where started.contains(name) {
            // lode reads a ready file that outlives a killed worker.
            probed.append((name, nil, isUp && raw.session == true))
        }
        services = probed
            .map { Service(name: $0.name, port: $0.port, state: $0.isUp ? .listening : started.contains($0.name) ? .stopped : .elsewhere) }
            .sorted { Self.rank($0.name) < Self.rank($1.name) }
        web = Self.binding(raw.bindings?.web)
        pyGPT = Self.binding(raw.bindings?.pygpt)
        hasSession = raw.session ?? false
        lastUsed = raw.last_used.map(Date.init(timeIntervalSince1970:))
    }

    static func rank(_ name: String) -> (Int, String) {
        (serviceOrder.firstIndex(of: name) ?? serviceOrder.count, name)
    }

    static func binding(_ entry: Raw.Bindings.Entry?) -> Binding? {
        guard let path = entry?.path, !path.isEmpty else { return nil }
        let branch = entry?.branch.flatMap { ["", "HEAD", "?"].contains($0) ? nil : $0 }
        return Binding(path: path, branch: branch)
    }
}

/// One take, from the state file demo-recording's `video.py` writes.
public struct LodeRecording: Equatable, Identifiable, Codable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case recording, stopped, processing, ready, failed
    }

    public var name: String
    public var session: String
    public var url: String?
    public var raw: String
    public var video: String
    public var pid: Int32?
    public var phase: Phase
    public var startedAt: Double
    public var updatedAt: Double

    public var id: String { raw }
    public var started: Date { Date(timeIntervalSince1970: startedAt) }

    /// How long a finished take stays listed.
    public static let finishedLifetime: TimeInterval = 10 * 60
    /// A take processes in minutes; past this its worker died.
    public static let processingLifetime: TimeInterval = 30 * 60
    /// Applies only to a take whose recorder pid is unknown.
    public static let unknownRecorderLifetime: TimeInterval = 60 * 60

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".lode/recordings")
    }

    public func isCurrent(now: Date, isRecorderAlive: (Int32) -> Bool) -> Bool {
        let age = now.timeIntervalSince1970 - updatedAt
        switch phase {
        case .recording:
            return pid.map(isRecorderAlive) ?? (age < Self.unknownRecorderLifetime)
        case .processing:
            return age < Self.processingLifetime
        case .stopped, .ready, .failed:
            return age < Self.finishedLifetime
        }
    }

    /// The slot whose service the recorded page came from.
    public func slotNumber(in slots: [LodeSlot]) -> Int? {
        guard let port = url.flatMap(URL.init(string:))?.port else { return nil }
        return slots.first { $0.services.contains { $0.port == port } }?.number
    }

    public static func load(from directory: URL, now: Date, isRecorderAlive: (Int32) -> Bool) -> [LodeRecording] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".") }
            .compactMap { try? JSONDecoder().decode(LodeRecording.self, from: Data(contentsOf: $0)) }
            .filter { $0.isCurrent(now: now, isRecorderAlive: isRecorderAlive) }
            .sorted { $0.startedAt > $1.startedAt }
    }
}

public enum LodeSlotOwner {
    /// Live sessions working in a slot's web or py-gpt worktree, by slot number, most recent first.
    /// A session belongs to the deepest worktree that holds its folder.
    public static func sessions(_ sessions: [AgentSession], in slots: [LodeSlot]) -> [Int: [AgentSession]] {
        var owners: [Int: [AgentSession]] = [:]
        for session in sessions {
            guard let folder = session.jumpTarget?.workingDirectory else { continue }
            let matches = slots.flatMap { slot in
                [slot.web, slot.pyGPT].compactMap { $0?.path }
                    .filter { contains(folder, in: $0) }
                    .map { (number: slot.number, depth: $0.count) }
            }
            guard let deepest = matches.map(\.depth).max() else { continue }
            for number in Set(matches.filter { $0.depth == deepest }.map(\.number)) {
                owners[number, default: []].append(session)
            }
        }
        return owners.mapValues { $0.sorted { $0.updatedAt > $1.updatedAt } }
    }

    /// Worktrees Claude Code keeps inside a checkout are separate checkouts.
    static func contains(_ folder: String, in root: String) -> Bool {
        if folder == root { return true }
        guard folder.hasPrefix(root + "/") else { return false }
        return !folder.dropFirst(root.count).hasPrefix("/.claude/worktrees/")
    }
}
