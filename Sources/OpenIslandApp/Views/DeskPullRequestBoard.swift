import OpenIslandCore
import SwiftUI

/// Your PRs as a Kanban board, from draft to merged this week. Every column
/// scrolls on its own; Fix and Merge are the ones that need you.
struct DeskPullRequestBoard: View {
    enum Stage: String, CaseIterable {
        case draft, waiting, fix, merge, merged

        var needsYou: Bool { self == .fix || self == .merge }
    }

    struct Card: Identifiable, Equatable {
        var id: String
        var title: String
        var ref: String
        var ageHours: Double?
        var reason: DeskItem.PullRequestAction?
        var needsYou = false
        var action: DeskItem.Action?
        var menu: [DeskItem.Action] = []
        var url: URL?
    }

    var columns: [Stage: [Card]]
    var lang: LanguageManager
    /// Whether all five columns fit; otherwise they keep a readable width and scroll sideways.
    var fits: Bool
    var onOpen: (URL) -> Void

    static let narrowColumnWidth: CGFloat = 200
    static let columnGap: CGFloat = 12
    static let cardGap: CGFloat = 6
    static let stageBarHeight: CGFloat = 8
    static let stageBarGap: CGFloat = 10
    static var headingHeight: CGFloat { 26 + IslandTextScale.lineGrowth }
    static var cardHeight: CGFloat { 78 + 3 * IslandTextScale.lineGrowth }

    private var offset: CGFloat { IslandTextScale.offset }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.stageBarGap) {
            stageBar
            if fits {
                columnRow
            } else {
                ScrollView(.horizontal) { columnRow }
                    .scrollIndicators(.hidden)
            }
        }
    }

    private var columnRow: some View {
        HStack(alignment: .top, spacing: Self.columnGap) {
            ForEach(Stage.allCases, id: \.self) { stage in
                column(stage, cards: columns[stage] ?? [])
                    .frame(width: fits ? nil : Self.narrowColumnWidth)
                    .frame(maxWidth: fits ? .infinity : nil, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private var stageBar: some View {
        let counts = Stage.allCases.map { (stage: $0, count: columns[$0]?.count ?? 0) }.filter { $0.count > 0 }
        let total = max(1, counts.reduce(0) { $0 + $1.count })
        return GeometryReader { geometry in
            let usable = max(0, geometry.size.width - CGFloat(max(0, counts.count - 1)) * 2)
            HStack(spacing: 2) {
                ForEach(counts, id: \.stage) { entry in
                    Self.tint(entry.stage)
                        .frame(width: usable * CGFloat(entry.count) / CGFloat(total))
                }
            }
        }
        .frame(height: Self.stageBarHeight)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func column(_ stage: Stage, cards: [Card]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(lang.t("myprs.stage.\(stage.rawValue)"))
                    .font(.system(size: 12 + offset, weight: .semibold))
                    .foregroundStyle(stage.needsYou ? IslandDesignPalette.Status.waitingForAnswer
                        : stage == .merged ? IslandDesignPalette.Status.completed : V6Palette.paper)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(cards.count)")
                    .font(.system(size: 11.5 + offset).monospacedDigit())
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
            }
            .frame(height: Self.headingHeight - 7)
            Rectangle().fill(V6Palette.paper.opacity(0.1)).frame(height: 1).padding(.bottom, 6)
            ScrollView(.vertical) {
                LazyVStack(spacing: Self.cardGap) {
                    ForEach(cards) { card in
                        cardView(card, stage: stage)
                    }
                }
                .padding(.bottom, DeskPanelView.fadeHeight)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .mask(DeskPanelView.bottomFade)
        }
    }

    private func cardView(_ card: Card, stage: Stage) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let amber = IslandDesignPalette.Status.waitingForAnswer
        let canStart = DeskPanelView.canStartClaudeSessions
        return VStack(alignment: .leading, spacing: 6) {
            Text(card.title)
                .font(.system(size: 12.5 + offset))
                .foregroundStyle(V6Palette.paper.opacity(stage == .merged ? 0.72 : 1))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Text(DeskPanelView.joined([
                    card.ref,
                    card.reason.map { lang.t("myprs.reason.\($0)") }
                        ?? card.ageHours.map { DeskPanelView.compactAge(hours: $0) },
                ]))
                .font(.system(size: 11 + offset))
                .foregroundStyle(V6Palette.paper.opacity(0.6))
                .lineLimit(1)
                .truncationMode(.tail)
                Spacer(minLength: 4)
                if let action = card.action, canStart || !action.verb.startsSession {
                    Button { onOpen(action.url) } label: {
                        Text(action.verb == .addressFeedback ? lang.t("desk.verb.address") : action.verb.label(lang))
                            .font(.system(size: 11.5 + offset, weight: .medium))
                            .foregroundStyle(V6Palette.paper)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(V6Palette.paper.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(9)
        .background(card.needsYou ? amber.opacity(0.07) : V6Palette.paper.opacity(stage == .merged ? 0 : 0.05), in: shape)
        .overlay(shape.stroke(card.needsYou ? amber.opacity(0.3) : V6Palette.paper.opacity(0.08), lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { if let url = card.url { onOpen(url) } }
        .help(card.title)
        .contextMenu {
            ForEach(card.menu.filter { canStart || !$0.verb.startsSession }, id: \.url) { action in
                Button(action.verb.label(lang)) { onOpen(action.url) }
            }
        }
    }

    static func tint(_ stage: Stage) -> Color {
        switch stage {
        case .draft: V6Palette.paper.opacity(0.18)
        case .waiting: V6Palette.paper.opacity(0.4)
        case .fix: IslandDesignPalette.Status.waitingForAnswer.opacity(0.55)
        case .merge: IslandDesignPalette.Status.waitingForAnswer
        case .merged: IslandDesignPalette.Status.completed.opacity(0.8)
        }
    }

    // MARK: - Model

    /// A draft touched this recently that no pr-review pass has seen offers Review.
    static let unreviewedDraftDays: Double = 2

    /// Drafts put the ones ready to promote first, then the most recently touched. In review puts
    /// PRs with no reviewer first, then the longest wait. Merged covers the last seven calendar days.
    static func columns(
        _ desk: DeskFile,
        project: String? = nil,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [Stage: [Card]] {
        var groups: [Stage: [DeskFile.MyPullRequest]] = [:]
        for pr in desk.myPrs where project == nil || pr.project == project {
            guard let stage = Stage(rawValue: pr.stage), stage != .merged else { continue }
            groups[stage, default: []].append(pr)
        }
        groups[.draft]?.sort { lhs, rhs in
            if (lhs.promote == true) != (rhs.promote == true) { return lhs.promote == true }
            return (lhs.idle ?? .infinity) < (rhs.idle ?? .infinity)
        }
        groups[.waiting]?.sort { lhs, rhs in
            if lacksReviewer(lhs) != lacksReviewer(rhs) { return lacksReviewer(lhs) }
            return (lhs.idle ?? 0) > (rhs.idle ?? 0)
        }
        var columns: [Stage: [Card]] = [:]
        for (stage, prs) in groups { columns[stage] = prs.map { card($0, stage: stage) } }

        let days = DeskWeek.days(now: now, calendar: calendar)
        columns[.merged] = desk.merged
            .filter { (project == nil || $0.project == project) && DeskWeek.dayIndex(of: $0, in: days, calendar: calendar) != nil }
            .map { pr in (pr, pr.mergedAt.flatMap(DeskFile.parseTimestamp) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
            .map { pr, merged in
                Card(id: pr.url, title: pr.title, ref: pr.ref, ageHours: now.timeIntervalSince(merged) / 3600, url: URL(string: pr.url))
            }
        return columns
    }

    private static func lacksReviewer(_ pr: DeskFile.MyPullRequest) -> Bool {
        pr.stage == Stage.waiting.rawValue && pr.action == "Request review"
    }

    private static func card(_ pr: DeskFile.MyPullRequest, stage: Stage) -> Card {
        let reason = DeskItem.PullRequestAction(rawAction: pr.action ?? "")
        let lacksReviewer = lacksReviewer(pr)
        let action: DeskItem.Action? = switch stage {
        case .fix, .merge:
            reason == .other ? nil : DeskPanelView.pullRequestPrimary(reason, url: pr.url)
        case .waiting:
            lacksReviewer ? DeskPanelView.pullRequestPrimary(.requestReview, url: pr.url) : nil
        case .draft:
            if pr.promote == true {
                DeskDraftsView.promoteSessionURL(prURL: pr.url).map { .init(verb: .promote, url: $0) }
            } else if pr.review == nil, (pr.idle ?? .infinity) <= unreviewedDraftDays {
                DeskPanelView.reviewSessionURL(prURL: pr.url).map { .init(verb: .review, url: $0) }
            } else {
                nil
            }
        case .merged:
            nil
        }
        return Card(
            id: pr.url,
            title: pr.title,
            ref: pr.ref,
            ageHours: (stage == .draft || stage == .waiting ? pr.idle : pr.age).map { $0 * 24 },
            reason: lacksReviewer ? .requestReview : stage == .fix && reason != .other ? reason : nil,
            needsYou: stage.needsYou || lacksReviewer,
            action: action,
            menu: DeskPanelView.pullRequestMenu(reason, url: pr.url, primary: action),
            url: URL(string: pr.url)
        )
    }

    static func estimatedHeight(_ columns: [Stage: [Card]]) -> CGFloat {
        let tallest = CGFloat(columns.values.map(\.count).max() ?? 0)
        return stageBarHeight + stageBarGap + headingHeight + tallest * (cardHeight + cardGap) + DeskPanelView.fadeHeight
    }
}
