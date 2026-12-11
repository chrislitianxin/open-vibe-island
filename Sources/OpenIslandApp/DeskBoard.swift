import Foundation
import OpenIslandCore

/// The unified Desk's columns, derived from `desk.json`, the project filter and the sort.
struct DeskBoard: Equatable {
    enum Sort: String, CaseIterable {
        /// Projects in the rail's order, then questions in no project; oldest first inside each.
        case rankedOldest
        case oldest
    }

    struct ProjectRow: Identifiable, Equatable {
        var name: String
        var rank: Int?
        var merged: Int
        var open: Int
        var needsYouPRs: Int
        /// Questions and PRs in this project that wait on the user.
        var needs: Int
        var running: Int

        var id: String { name }
        var otherOpen: Int { max(0, open - needsYouPRs) }
    }

    /// Projects with anything to show, ranked ones first in rank order.
    var projects: [ProjectRow]
    var questions: [DeskItem]
    var merge: [DeskItem]
    var fix: [DeskItem]
    var other: [DeskItem]
    /// Review requests, oldest first. A review belongs to no project, so the filter leaves them alone.
    var reviews: [DeskItem]
    /// Everything that needs the user, whatever the filter.
    var total: Int
    /// The project the columns are filtered to; nil when the filter names no project in the file.
    var filter: String?

    struct QuestionGroup: Identifiable, Equatable {
        var project: String?
        var items: [DeskItem]
        var id: String { project.map { "p:" + $0 } ?? "none" }
    }

    /// Questions as runs of one project, in the order `questions` has them.
    func questionGroups(limit: Int? = nil) -> [QuestionGroup] {
        var groups: [QuestionGroup] = []
        for item in limit.map({ Array(questions.prefix($0)) }) ?? questions {
            if let last = groups.indices.last, groups[last].project == item.project {
                groups[last].items.append(item)
            } else {
                groups.append(QuestionGroup(project: item.project, items: [item]))
            }
        }
        return groups
    }

    var ranked: [ProjectRow] { projects.filter { $0.rank != nil } }
    var unranked: [ProjectRow] { projects.filter { $0.rank == nil } }
    var pullRequestCount: Int { merge.count + fix.count + other.count }

    init(
        _ desk: DeskFile,
        filter: String? = nil,
        sort: Sort = .rankedOldest,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        let items = DeskPanelView.needsYouItems(desk)
        total = items.count

        // The file's own merged count reaches a day further back than the Week tab's seven
        // calendar days, so count from the merged list when the file has one.
        let days = DeskWeek.days(now: now, calendar: calendar)
        var mergedThisWeek: [String: Int] = [:]
        for pr in desk.merged where DeskWeek.dayIndex(of: pr, in: days, calendar: calendar) != nil {
            if let project = pr.project { mergedThisWeek[project, default: 0] += 1 }
        }

        var needs: [String: Int] = [:]
        for item in items where item.kind != .review {
            if let project = item.project { needs[project, default: 0] += 1 }
        }
        let rows = desk.projects
            .map { project in
                ProjectRow(
                    name: project.name,
                    rank: project.rank,
                    merged: desk.merged.isEmpty ? max(0, project.prs?.merged ?? 0) : mergedThisWeek[project.name] ?? 0,
                    open: max(0, project.prs?.open ?? 0),
                    needsYouPRs: max(0, min(project.prs?.needsYou ?? 0, project.prs?.open ?? 0)),
                    needs: needs[project.name] ?? 0,
                    running: max(0, project.running)
                )
            }
            .filter { $0.merged + $0.open + $0.needs + $0.running > 0 }
            .enumerated()
            .sorted { lhs, rhs in
                let l = lhs.element, r = rhs.element
                if (l.rank == nil) != (r.rank == nil) { return l.rank != nil }
                if let lr = l.rank, let rr = r.rank, lr != rr { return lr < rr }
                if l.needs != r.needs { return l.needs > r.needs }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
        projects = rows

        let active = filter.flatMap { name in rows.contains { $0.name == name } ? name : nil }
        self.filter = active
        let shown = active.map { name in items.filter { $0.kind == .review || $0.project == name } } ?? items

        let order = Dictionary(rows.enumerated().map { ($0.element.name, $0.offset) }, uniquingKeysWith: { first, _ in first })
        // A project with no row in the rail sorts after the rail's projects by name, then questions
        // in no project, so each project's questions stay one run.
        func place(_ item: DeskItem) -> (Int, String) {
            guard let project = item.project else { return (Int.max, "") }
            return (order[project] ?? Int.max - 1, project)
        }
        questions = shown.enumerated()
            .filter { $0.element.kind == .question }
            .sorted { lhs, rhs in
                if sort == .rankedOldest {
                    let l = place(lhs.element), r = place(rhs.element)
                    if l != r { return l < r }
                }
                let l = lhs.element.ageHours ?? 0, r = rhs.element.ageHours ?? 0
                if l != r { return l > r }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        let pulls = shown.filter { $0.kind == .pullRequest }
        merge = pulls.filter { $0.pullRequestAction == .merge }
        fix = pulls.filter { $0.pullRequestAction?.rank == 1 }
        other = pulls.filter { $0.pullRequestAction?.rank == 2 }
        reviews = shown.enumerated()
            .filter { $0.element.kind == .review }
            .sorted { lhs, rhs in
                let l = lhs.element.ageHours ?? 0, r = rhs.element.ageHours ?? 0
                return l != r ? l > r : lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

/// Merged PRs by day and project for the Week tab and the Desk's weekly count.
enum DeskWeek {
    static let days = 7

    struct Day: Identifiable, Equatable {
        var start: Date
        var isToday: Bool
        var id: Date { start }
    }

    struct Lane: Identifiable, Equatable {
        var name: String?
        /// One list per day, oldest day first.
        var days: [[DeskFile.MergedPullRequest]]
        var id: String { name.map { "p:" + $0 } ?? "none" }
        var count: Int { days.reduce(0) { $0 + $1.count } }
    }

    /// The last seven calendar days, oldest first, ending today.
    static func days(now: Date, calendar: Calendar = .current) -> [Day] {
        let today = calendar.startOfDay(for: now)
        return (0..<days).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: today).map { Day(start: $0, isToday: back == 0) }
        }
    }

    /// Index of the day a PR merged on, or nil when it is outside the week.
    static func dayIndex(of pr: DeskFile.MergedPullRequest, in days: [Day], calendar: Calendar = .current) -> Int? {
        guard let merged = pr.mergedAt.flatMap(DeskFile.parseTimestamp) else { return nil }
        let start = calendar.startOfDay(for: merged)
        return days.firstIndex { $0.start == start }
    }

    /// Merged PRs per day, oldest day first.
    static func counts(_ merged: [DeskFile.MergedPullRequest], now: Date, calendar: Calendar = .current) -> [Int] {
        let days = days(now: now, calendar: calendar)
        var counts = Array(repeating: 0, count: days.count)
        for pr in merged {
            if let index = dayIndex(of: pr, in: days, calendar: calendar) { counts[index] += 1 }
        }
        return counts
    }

    /// The seven days before the week, oldest first; nil when the file lists no merge from them.
    static func previousCounts(_ merged: [DeskFile.MergedPullRequest], now: Date, calendar: Calendar = .current) -> [Int]? {
        guard let before = calendar.date(byAdding: .day, value: -days, to: now) else { return nil }
        let counts = counts(merged, now: before, calendar: calendar)
        return counts.contains { $0 > 0 } ? counts : nil
    }

    /// Upper bounds in hours of the age buckets for what waits on the user; the last has none.
    static let ageBounds: [Double] = [24, 72, 168]
    /// The first bucket whose items have waited long enough to colour.
    static let oldBucket = 2

    static func ageBuckets(_ hours: [Double]) -> [Int] {
        var buckets = Array(repeating: 0, count: ageBounds.count + 1)
        for value in hours {
            buckets[ageBounds.firstIndex { value < $0 } ?? ageBounds.count] += 1
        }
        return buckets
    }

    /// Where the user's open PRs sit.
    struct Pipeline: Equatable {
        var drafts = 0
        var stale = 0
        var inReview = 0
        var blocked = 0
        var ready = 0

        init(_ desk: DeskFile) {
            for pr in desk.myPrs {
                switch pr.stage {
                case "draft": drafts += 1
                case "waiting": inReview += 1
                case "fix": blocked += 1
                case "merge": ready += 1
                default: break
                }
            }
            stale = desk.staleTotal
        }

        var top: Int { max(drafts, inReview, blocked, ready, 1) }
    }

    enum Headline: Equatable {
        case bottleneck(waiting: Int, shipped: Int)
        case shipped(shipped: Int, projects: Int, waiting: Int)
        case quiet(waiting: Int)

        init(shipped: Int, projects: Int, waiting: Int) {
            if shipped == 0 {
                self = .quiet(waiting: waiting)
            } else if waiting > shipped {
                self = .bottleneck(waiting: waiting, shipped: shipped)
            } else {
                self = .shipped(shipped: shipped, projects: projects, waiting: waiting)
            }
        }
    }

    /// One lane per project in `order`, then projects the file does not list, then PRs in no project.
    /// A lane with no merge this week is kept only for a project in `order`.
    static func lanes(
        _ merged: [DeskFile.MergedPullRequest],
        order: [String],
        now: Date,
        calendar: Calendar = .current
    ) -> [Lane] {
        let days = days(now: now, calendar: calendar)
        var byProject: [String?: [[DeskFile.MergedPullRequest]]] = [:]
        var extra: [String] = []
        for pr in merged {
            guard let index = dayIndex(of: pr, in: days, calendar: calendar) else { continue }
            if let name = pr.project, !order.contains(name), !extra.contains(name) { extra.append(name) }
            byProject[pr.project, default: Array(repeating: [], count: days.count)][index].append(pr)
        }
        let empty = Array(repeating: [DeskFile.MergedPullRequest](), count: days.count)
        var lanes = (order + extra).map { Lane(name: $0, days: byProject[$0] ?? empty) }
        if let loose = byProject[nil] { lanes.append(Lane(name: nil, days: loose)) }
        return lanes
    }

    /// The week's merged PRs as text for a standup note, grouped by project.
    static func standupText(_ lanes: [Lane], unassigned: String) -> String {
        lanes.filter { $0.count > 0 }.map { lane in
            let lines = lane.days.reversed().flatMap { $0 }.map { "- \($0.title.split(whereSeparator: \.isNewline).joined(separator: " ")) (\($0.ref))" }
            return ([lane.name ?? unassigned] + lines).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

/// Draft PRs by age for the Drafts tab.
enum DeskDrafts {
    struct Bucket: Identifiable, Equatable {
        var id: Int
        /// Upper age bound in days, exclusive; nil for the last bucket.
        var below: Double?
        var drafts: [DeskFile.MyPullRequest]
    }

    static let bounds: [Double?] = [1, 3, 7, 14, 30, nil]

    static func drafts(_ desk: DeskFile) -> [DeskFile.MyPullRequest] {
        desk.myPrs.filter { $0.stage == "draft" }
    }

    static func ready(_ desk: DeskFile) -> [DeskFile.MyPullRequest] {
        drafts(desk).filter { $0.promote == true }
    }

    /// Drafts by age, youngest bucket first; a draft with no age counts as the youngest.
    static func buckets(_ drafts: [DeskFile.MyPullRequest]) -> [Bucket] {
        var buckets = bounds.enumerated().map { Bucket(id: $0.offset, below: $0.element, drafts: []) }
        for draft in drafts {
            let age = draft.age.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 0
            let index = bounds.firstIndex { $0.map { age < $0 } ?? true } ?? bounds.count - 1
            buckets[index].drafts.append(draft)
        }
        return buckets
    }
}
