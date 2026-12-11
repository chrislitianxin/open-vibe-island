import Foundation

/// `~/.claude/agent-desk/desk.json`, written by the agent-desk producer
/// (`desk.py`). Only schema 1 is understood. Fields the producer adds later are
/// ignored; fields it may leave out are optional.
public struct DeskFile: Codable, Equatable, Sendable {
    public static let supportedSchema = 1

    public struct Question: Codable, Equatable, Sendable {
        public var hours: Double
        public var kind: String?
        public var question: String
        public var title: String?
        public var transcriptId: String?
        public var sessionId: String?
        public var link: String?
        public var project: String?
        /// Reply labels the session offered with the question; the first is its recommendation.
        public var choices: [String]?
    }

    public struct Project: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var total: Int
        public var done: Int
        public var waiting: Int
        public var running: Int
        public var idle: Int
        public var prs: PullRequestCounts?
        /// Place in this cycle's ranking, 0 first; nil for a project that is not ranked.
        public var rank: Int?
    }

    /// Your PRs from the project's sessions: merged in the last 7 days, open with an
    /// update in 14 days, and open ones waiting on you (a subset of `open`).
    public struct PullRequestCounts: Codable, Equatable, Sendable {
        public var merged: Int
        public var open: Int
        public var needsYou: Int

        public init(merged: Int, open: Int, needsYou: Int) {
            self.merged = merged
            self.open = open
            self.needsYou = needsYou
        }
    }

    public struct PullRequest: Codable, Equatable, Sendable {
        public var ref: String
        public var url: String
        public var title: String
        public var action: String
        public var idle: Double?
        public var canMerge: Bool?
    }

    public struct Review: Codable, Equatable, Sendable {
        public var ref: String
        public var url: String
        public var title: String
        public var author: String?
        public var age: Double?
        /// The review session's open question about this PR, when one is waiting.
        public var session: ReviewSession?
        /// A running session is reviewing this PR.
        public var running: Bool?
        public var review: ReviewResult?
        /// Your review was asked for again after an earlier one.
        public var again: Bool?
        /// Why the PR is not worth reviewing yet: "draft" or "checks".
        public var notReady: String?
    }

    /// A PR you already reviewed, and whose move it is now.
    public struct TrackedReview: Codable, Equatable, Sendable {
        public var ref: String
        public var url: String
        public var title: String
        public var author: String?
        /// rereview, replied, pending, changes_requested, commented, approved, merged or closed.
        public var status: String
        /// When you last reviewed it.
        public var at: String?
        public var closedAt: String?
        /// For rereview: "requested" or "commits".
        public var why: String?
        /// For replied: your open threads the author answered.
        public var replies: Int?
        /// For approved: conflict, checks, changes or approvals.
        public var blocker: String?
    }

    /// The last pr-review pass on a PR.
    public struct ReviewResult: Codable, Equatable, Sendable {
        public struct Comment: Codable, Equatable, Sendable {
            public var file: String
            public var line: String?
            public var claim: String
        }

        public var at: String?
        /// Comments the pass drafted and has not posted.
        public var drafted: Int?
        public var posted: Int?
        public var comments: [Comment]?
        /// The PR has commits the pass did not see.
        public var stale: Bool?
    }

    public struct ReviewSession: Codable, Equatable, Sendable {
        public var question: String
        public var choices: [String]?
        public var sessionId: String?
    }

    /// One of your open PRs. `stage` is draft, waiting, fix or merge.
    public struct MyPullRequest: Codable, Equatable, Sendable {
        public var ref: String
        public var url: String
        public var title: String
        public var stage: String
        public var action: String?
        public var idle: Double?
        public var age: Double?
        public var ci: String?
        public var requested: Int?
        public var project: String?
        /// A draft whose promote summary is written.
        public var promote: Bool?
        public var review: ReviewResult?
    }

    public struct MergedPullRequest: Codable, Equatable, Sendable {
        public var ref: String
        public var url: String
        public var title: String
        public var mergedAt: String?
        public var project: String?
    }

    public struct StaleGroup: Codable, Equatable, Sendable {
        public var key: String
        public var count: Int
        public var repos: [String]?
        public var idle: Double?
        public var urls: [String]?
    }

    public struct RunningSession: Codable, Equatable, Sendable {
        public var title: String?
        public var sessionId: String?
        public var cliSessionId: String?
        public var link: String?
    }

    public var schema: Int
    public var at: String
    public var questions: [Question]
    public var projects: [Project]
    public var prs: [PullRequest]
    public var inReview: Int
    public var reviews: [Review]
    public var reviewsMore: Int
    public var stale: [StaleGroup]
    public var staleTotal: Int
    public var running: [RunningSession]
    public var errors: [String]
    public var myPrs: [MyPullRequest]
    public var merged: [MergedPullRequest]
    public var tracked: [TrackedReview]

    public var builtAt: Date? { Self.parseTimestamp(at) }

    public var reviewsOwed: Int { reviews.count + reviewsMore }

    enum CodingKeys: String, CodingKey {
        case schema, at, questions, projects, prs, inReview, reviews, reviewsMore
        case stale, staleTotal, running, errors, myPrs, merged, tracked
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decode(Int.self, forKey: .schema)
        at = try c.decodeIfPresent(String.self, forKey: .at) ?? ""
        questions = try c.decodeIfPresent([Question].self, forKey: .questions) ?? []
        projects = try c.decodeIfPresent([Project].self, forKey: .projects) ?? []
        prs = try c.decodeIfPresent([PullRequest].self, forKey: .prs) ?? []
        inReview = try c.decodeIfPresent(Int.self, forKey: .inReview) ?? 0
        reviews = try c.decodeIfPresent([Review].self, forKey: .reviews) ?? []
        reviewsMore = try c.decodeIfPresent(Int.self, forKey: .reviewsMore) ?? 0
        stale = try c.decodeIfPresent([StaleGroup].self, forKey: .stale) ?? []
        staleTotal = try c.decodeIfPresent(Int.self, forKey: .staleTotal) ?? 0
        running = try c.decodeIfPresent([RunningSession].self, forKey: .running) ?? []
        errors = try c.decodeIfPresent([String].self, forKey: .errors) ?? []
        myPrs = try c.decodeIfPresent([MyPullRequest].self, forKey: .myPrs) ?? []
        merged = try c.decodeIfPresent([MergedPullRequest].self, forKey: .merged) ?? []
        tracked = try c.decodeIfPresent([TrackedReview].self, forKey: .tracked) ?? []
    }

    /// `desk.py` writes `datetime.isoformat()` in UTC, which carries six
    /// fractional digits; `ISO8601DateFormatter` accepts at most three.
    public static func parseTimestamp(_ value: String) -> Date? {
        var text = value
        if let dot = text.firstIndex(of: "."),
           let zone = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            let digits = text[text.index(after: dot)..<zone]
            if digits.count > 3 {
                text.replaceSubrange(text.index(after: dot)..<zone, with: digits.prefix(3))
            }
        }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }
}

public enum DeskLoadResult: Equatable, Sendable {
    case missing
    case unsupportedSchema(Int)
    case unreadable(String)
    case loaded(DeskFile)
}

public enum DeskFileLoader {
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/agent-desk/desk.json")
    }

    public static func load(from url: URL = defaultURL) -> DeskLoadResult {
        guard let data = try? Data(contentsOf: url) else {
            return FileManager.default.fileExists(atPath: url.path)
                ? .unreadable("cannot read \(url.lastPathComponent)")
                : .missing
        }
        return decode(data)
    }

    public static func decode(_ data: Data) -> DeskLoadResult {
        struct SchemaProbe: Decodable { var schema: Int }
        let decoder = JSONDecoder()
        do {
            let probe = try decoder.decode(SchemaProbe.self, from: data)
            guard probe.schema == DeskFile.supportedSchema else {
                return .unsupportedSchema(probe.schema)
            }
            return .loaded(try decoder.decode(DeskFile.self, from: data))
        } catch {
            return .unreadable(String(describing: error))
        }
    }
}
