import Foundation
import Observation

/// A sidebar group (section) the user created in Claude Desktop's Code tab.
struct ClaudeDesktopGroup: Equatable, Identifiable, Sendable {
    var id: String
    var name: String
}

struct ClaudeDesktopPullRequest: Equatable, Sendable {
    var repo: String
    var number: Int
    var url: String?

    /// "web#21819" for "StackAdapt/web".
    var label: String {
        let name = repo.split(separator: "/").last.map(String.init) ?? repo
        return "\(name)#\(number)"
    }
}

/// What Claude Desktop knows about one of its Code sessions.
struct ClaudeDesktopSessionInfo: Equatable, Sendable {
    var desktopSessionID: String
    var title: String?
    var groupID: String?
    var openPullRequest: ClaudeDesktopPullRequest?
    /// The question the last turn ended on, when it ended on one.
    var waitingQuestion: String?
    var lastTurnEndedAt: Date?
}

struct ClaudeDesktopSidebarSnapshot: Equatable, Sendable {
    /// Groups in sidebar order.
    var groups: [ClaudeDesktopGroup] = []
    /// Keyed by the Claude Code CLI session id that hooks report.
    var sessionsByCLIID: [String: ClaudeDesktopSessionInfo] = [:]

    func info(for session: AgentSessionLookupKey) -> ClaudeDesktopSessionInfo? {
        for id in session.candidateIDs {
            if let info = sessionsByCLIID[id] { return info }
        }
        return nil
    }

    func group(id: String?) -> ClaudeDesktopGroup? {
        guard let id else { return nil }
        return groups.first { $0.id == id }
    }
}

/// The ids a tracked session may be known by in Desktop's records.
struct AgentSessionLookupKey: Hashable, Sendable {
    var candidateIDs: [String]
}

/// Pure parsing of Claude Desktop's private files. Every field is optional:
/// the files are not a public format, and a missing or renamed field must
/// degrade to "no Desktop data" rather than fail.
enum ClaudeDesktopSidebarParser {
    struct Record: Decodable, Equatable {
        struct PullRequest: Decodable, Equatable {
            var prNumber: Int?
            var repo: String?
            var state: String?
            var url: String?
            var own: Bool?
        }

        struct SpawnedFrom: Decodable, Equatable {
            var sessionId: String?
        }

        var sessionId: String
        var cliSessionId: String?
        var lastAssistantCliSessionId: String?
        var title: String?
        var isArchived: Bool?
        var prs: [PullRequest]?
        var lastTurnReport: String?
        var lastTurnEdgeAt: Double?
        var spawnedFrom: SpawnedFrom?
    }

    struct GroupScope: Equatable {
        var groups: [ClaudeDesktopGroup] = []
        /// Desktop session id ("local_…") to group id.
        var assignments: [String: String] = [:]
    }

    static func parseRecord(_ data: Data) -> Record? {
        try? JSONDecoder().decode(Record.self, from: data)
    }

    /// Reads `preferences.epitaxyPrefs["dframe-group-scopes"][scopeKey]` from
    /// `claude_desktop_config.json`. `scopeKey` is "<account>/<org>".
    static func parseGroupScope(configData: Data, scopeKey: String) -> GroupScope? {
        guard let root = try? JSONSerialization.jsonObject(with: configData) as? [String: Any],
              let prefs = (root["preferences"] as? [String: Any])?["epitaxyPrefs"] as? [String: Any],
              let scopes = prefs["dframe-group-scopes"] as? [String: Any],
              let scope = jsonObject(scopes[scopeKey]) else {
            return nil
        }

        let groups: [ClaudeDesktopGroup] = (jsonArray(scope["groups"]) ?? []).compactMap { item in
            guard let group = item as? [String: Any],
                  let id = group["id"] as? String,
                  let name = group["name"] as? String else { return nil }
            if let mode = group["mode"] as? String, mode != "code" { return nil }
            return ClaudeDesktopGroup(id: id, name: name)
        }

        var assignments: [String: String] = [:]
        for (key, value) in jsonObject(scope["assignments"]) ?? [:] {
            guard let groupID = value as? String else { continue }
            let sessionID = key.hasPrefix("code:") ? String(key.dropFirst("code:".count)) : key
            assignments[sessionID] = groupID
        }
        return GroupScope(groups: groups, assignments: assignments)
    }

    /// `lastTurnReport` is the turn's recap with its question appended, then
    /// " ⏎ " and the closing message. The turn waits on the user when that
    /// first part ends with a question; the question is its last sentence.
    static func waitingQuestion(fromTurnReport report: String?) -> String? {
        guard let report else { return nil }
        let head = report.components(separatedBy: "⏎").first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard head.hasSuffix("?") else { return nil }

        var question = head
        for terminator in [". ", "! ", "? ", ".\n", "!\n", "?\n"] {
            if let range = question.dropLast().range(of: terminator, options: .backwards) {
                question = String(question[range.upperBound...])
            }
        }
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A session started from another one has no assignment of its own and
    /// sits in the group of the session that started it.
    static func resolveGroupID(
        desktopSessionID: String,
        assignments: [String: String],
        parentOf: (String) -> String?
    ) -> String? {
        var current = desktopSessionID
        var visited: Set<String> = []
        while visited.insert(current).inserted, visited.count <= 8 {
            if let groupID = assignments[current] { return groupID }
            guard let parent = parentOf(current) else { return nil }
            current = parent
        }
        return nil
    }

    static func openPullRequest(in record: Record) -> ClaudeDesktopPullRequest? {
        let open = (record.prs ?? []).filter { ($0.state ?? "OPEN").uppercased() == "OPEN" }
        let preferred = open.first { $0.own == true } ?? open.first
        guard let preferred, let number = preferred.prNumber, let repo = preferred.repo else { return nil }
        return ClaudeDesktopPullRequest(repo: repo, number: number, url: preferred.url)
    }

    private static func jsonObject(_ value: Any?) -> [String: Any]? {
        if let dict = value as? [String: Any] { return dict }
        if let string = value as? String, let data = string.data(using: .utf8) {
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        return nil
    }

    private static func jsonArray(_ value: Any?) -> [Any]? {
        if let array = value as? [Any] { return array }
        if let string = value as? String, let data = string.data(using: .utf8) {
            return (try? JSONSerialization.jsonObject(with: data)) as? [Any]
        }
        return nil
    }
}

/// Loads Desktop data for the sessions the island tracks. Session records
/// average ~0.5 MB and there are thousands, so it never scans them all: it
/// finds each tracked session's record once, caches the path, and re-reads a
/// record only when its modification date changes. Runs on its own queue.
final class ClaudeDesktopSidebarLoader: @unchecked Sendable {
    private struct CachedRecord {
        var url: URL
        var modified: Date
        var record: ClaudeDesktopSidebarParser.Record
    }

    private let sessionsRoot: URL
    private let configURL: URL
    private let fileManager = FileManager.default
    private var recordsByCLIID: [String: CachedRecord] = [:]
    private var recordsByDesktopID: [String: CachedRecord] = [:]
    private var missedAt: [String: Date] = [:]
    private var configModified: Date?
    private var scopeKey: String?
    private var groupScope = ClaudeDesktopSidebarParser.GroupScope()

    private static let missRetryInterval: TimeInterval = 120
    private static let searchWindow: TimeInterval = 3 * 24 * 60 * 60

    init(
        sessionsRoot: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true),
        configURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
    ) {
        self.sessionsRoot = sessionsRoot
        self.configURL = configURL
    }

    func load(tracked keys: [AgentSessionLookupKey], now: Date = .now) -> ClaudeDesktopSidebarSnapshot {
        var infos: [String: ClaudeDesktopSessionInfo] = [:]
        var latestScope: (key: String, modified: Date)?

        for key in keys {
            guard let cached = cachedRecord(for: key, now: now) else { continue }
            let scope = Self.scopeKey(for: cached.url)
            if latestScope == nil || cached.modified > latestScope!.modified {
                latestScope = (scope, cached.modified)
            }
            for id in key.candidateIDs {
                infos[id] = sessionInfo(for: cached)
            }
        }

        refreshGroupScope(scopeKey: latestScope?.key)
        for (id, info) in infos {
            var resolved = info
            resolved.groupID = ClaudeDesktopSidebarParser.resolveGroupID(
                desktopSessionID: info.desktopSessionID,
                assignments: groupScope.assignments,
                parentOf: { [weak self] in self?.parentDesktopID(of: $0) }
            )
            infos[id] = resolved
        }

        return ClaudeDesktopSidebarSnapshot(groups: groupScope.groups, sessionsByCLIID: infos)
    }

    private func sessionInfo(for cached: CachedRecord) -> ClaudeDesktopSessionInfo {
        let record = cached.record
        let title = record.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ClaudeDesktopSessionInfo(
            desktopSessionID: record.sessionId,
            title: (title?.isEmpty ?? true) ? nil : title,
            groupID: nil,
            openPullRequest: ClaudeDesktopSidebarParser.openPullRequest(in: record),
            waitingQuestion: ClaudeDesktopSidebarParser.waitingQuestion(fromTurnReport: record.lastTurnReport),
            lastTurnEndedAt: record.lastTurnEdgeAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        )
    }

    private func cachedRecord(for key: AgentSessionLookupKey, now: Date) -> CachedRecord? {
        for id in key.candidateIDs {
            if let cached = recordsByCLIID[id] {
                return refreshed(cached, cliIDs: key.candidateIDs)
            }
        }
        let missKey = key.candidateIDs.joined(separator: "|")
        if let missed = missedAt[missKey], now.timeIntervalSince(missed) < Self.missRetryInterval {
            return nil
        }
        guard let found = search(for: key.candidateIDs, now: now) else {
            missedAt[missKey] = now
            return nil
        }
        missedAt[missKey] = nil
        for id in key.candidateIDs { recordsByCLIID[id] = found }
        recordsByDesktopID[found.record.sessionId] = found
        return found
    }

    private func refreshed(_ cached: CachedRecord, cliIDs: [String]) -> CachedRecord? {
        guard let modified = modificationDate(cached.url) else {
            for id in cliIDs { recordsByCLIID[id] = nil }
            return nil
        }
        guard modified != cached.modified,
              let data = try? Data(contentsOf: cached.url),
              let record = ClaudeDesktopSidebarParser.parseRecord(data) else {
            return cached
        }
        let updated = CachedRecord(url: cached.url, modified: modified, record: record)
        for id in cliIDs { recordsByCLIID[id] = updated }
        recordsByDesktopID[record.sessionId] = updated
        return updated
    }

    private func search(for cliIDs: [String], now: Date) -> CachedRecord? {
        let needles = cliIDs.filter { !$0.isEmpty }.map { Data($0.utf8) }
        guard !needles.isEmpty else { return nil }

        for (url, modified) in recordFiles(modifiedAfter: now.addingTimeInterval(-Self.searchWindow)) {
            guard let data = try? Data(contentsOf: url),
                  needles.contains(where: { data.range(of: $0) != nil }),
                  let record = ClaudeDesktopSidebarParser.parseRecord(data),
                  record.isArchived != true,
                  cliIDs.contains(where: { $0 == record.cliSessionId || $0 == record.lastAssistantCliSessionId })
            else { continue }
            return CachedRecord(url: url, modified: modified, record: record)
        }
        return nil
    }

    private func parentDesktopID(of desktopID: String) -> String? {
        if let cached = recordsByDesktopID[desktopID] {
            return cached.record.spawnedFrom?.sessionId
        }
        guard let scopeKey else { return nil }
        let url = sessionsRoot
            .appendingPathComponent(scopeKey, isDirectory: true)
            .appendingPathComponent("\(desktopID).json")
        guard let modified = modificationDate(url),
              let data = try? Data(contentsOf: url),
              let record = ClaudeDesktopSidebarParser.parseRecord(data) else { return nil }
        recordsByDesktopID[desktopID] = CachedRecord(url: url, modified: modified, record: record)
        return record.spawnedFrom?.sessionId
    }

    private func refreshGroupScope(scopeKey newScopeKey: String?) {
        guard let newScopeKey else { return }
        let modified = modificationDate(configURL)
        guard newScopeKey != scopeKey || modified != configModified else { return }
        scopeKey = newScopeKey
        configModified = modified
        guard let data = try? Data(contentsOf: configURL),
              let scope = ClaudeDesktopSidebarParser.parseGroupScope(configData: data, scopeKey: newScopeKey) else {
            return
        }
        groupScope = scope
    }

    private func recordFiles(modifiedAfter cutoff: Date) -> [(URL, Date)] {
        var files: [(URL, Date)] = []
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        for account in (try? fileManager.contentsOfDirectory(at: sessionsRoot, includingPropertiesForKeys: nil)) ?? [] {
            for org in (try? fileManager.contentsOfDirectory(at: account, includingPropertiesForKeys: nil)) ?? [] {
                let entries = (try? fileManager.contentsOfDirectory(at: org, includingPropertiesForKeys: keys)) ?? []
                for entry in entries where entry.lastPathComponent.hasPrefix("local_") && entry.pathExtension == "json" {
                    let modified = (try? entry.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
                    if modified >= cutoff { files.append((entry, modified)) }
                }
            }
        }
        return files.sorted { $0.1 > $1.1 }
    }

    private func modificationDate(_ url: URL) -> Date? {
        (try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// "<account>/<org>" from ".../claude-code-sessions/<account>/<org>/local_x.json".
    static func scopeKey(for recordURL: URL) -> String {
        let org = recordURL.deletingLastPathComponent()
        return "\(org.deletingLastPathComponent().lastPathComponent)/\(org.lastPathComponent)"
    }
}

/// Polls Claude Desktop's files and publishes a snapshot for the island.
/// Desktop rewrites its config about once a second, so a short poll keeps
/// new, renamed and reordered groups in step with the sidebar.
@MainActor
@Observable
final class ClaudeDesktopSidebarStore {
    private(set) var snapshot = ClaudeDesktopSidebarSnapshot()

    @ObservationIgnored private let loader: ClaudeDesktopSidebarLoader
    @ObservationIgnored private let queue = DispatchQueue(label: "app.openisland.desktop-sidebar", qos: .utility)
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored var trackedSessions: () -> [AgentSessionLookupKey] = { [] }
    @ObservationIgnored var onChange: () -> Void = {}

    init(loader: ClaudeDesktopSidebarLoader = ClaudeDesktopSidebarLoader()) {
        self.loader = loader
    }

    func start(interval: TimeInterval = 3) {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        guard !isLoading else { return }
        let keys = trackedSessions()
        guard !keys.isEmpty else {
            if snapshot != ClaudeDesktopSidebarSnapshot() { snapshot = ClaudeDesktopSidebarSnapshot() }
            return
        }
        isLoading = true
        let loader = loader
        queue.async { [weak self] in
            let next = loader.load(tracked: keys)
            Task { @MainActor in
                guard let self else { return }
                self.isLoading = false
                if next != self.snapshot {
                    self.snapshot = next
                    self.onChange()
                }
            }
        }
    }
}
