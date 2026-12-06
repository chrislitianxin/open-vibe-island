import Foundation
import OpenIslandCore

/// The unified Desk's columns, derived from `desk.json`, the project filter and the sort.
struct DeskBoard: Equatable {
    enum Sort: String, CaseIterable {
        /// Ranked projects in rank order, then the rest; oldest first inside each.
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

    var ranked: [ProjectRow] { projects.filter { $0.rank != nil } }
    var unranked: [ProjectRow] { projects.filter { $0.rank == nil } }
    var pullRequestCount: Int { merge.count + fix.count + other.count }

    init(_ desk: DeskFile, filter: String? = nil, sort: Sort = .rankedOldest) {
        let items = DeskPanelView.needsYouItems(desk)
        total = items.count

        var needs: [String: Int] = [:]
        for item in items where item.kind != .review {
            if let project = item.project { needs[project, default: 0] += 1 }
        }
        let rows = desk.projects
            .map { project in
                ProjectRow(
                    name: project.name,
                    rank: project.rank,
                    merged: max(0, project.prs?.merged ?? 0),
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

        let rank = Dictionary(rows.compactMap { row in row.rank.map { (row.name, $0) } }, uniquingKeysWith: { first, _ in first })
        questions = shown.enumerated()
            .filter { $0.element.kind == .question }
            .sorted { lhs, rhs in
                if sort == .rankedOldest {
                    let l = lhs.element.project.flatMap { rank[$0] } ?? Int.max
                    let r = rhs.element.project.flatMap { rank[$0] } ?? Int.max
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
        var id: String { name ?? "" }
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
            let lines = lane.days.reversed().flatMap { $0 }.map { "- \($0.title) (\($0.ref))" }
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
