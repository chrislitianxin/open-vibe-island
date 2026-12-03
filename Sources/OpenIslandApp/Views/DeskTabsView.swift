import OpenIslandCore
import SwiftUI

/// The My PRs tab: every open PR of yours as a pipeline, from draft to merged
/// this week. Only the Fix and Merge columns need you.
struct MyPRsPanelView: View {
    static let maxHeight: CGFloat = 720
    static let cardsPerColumn = 4

    enum Stage: String, CaseIterable {
        case draft, waiting, fix, merge, merged

        var needsYou: Bool { self == .fix || self == .merge }
    }

    /// Fix and Merge PRs need you, and so does a PR nobody has been asked to review.
    nonisolated static func needsYou(_ pr: DeskFile.MyPullRequest) -> Bool {
        Stage(rawValue: pr.stage)?.needsYou == true || pr.action == "Request review"
    }

    var store: DeskStore
    var lang: LanguageManager
    var sideInset: CGFloat
    var onOpen: (URL) -> Void

    private var offset: CGFloat { IslandTextScale.offset }

    var body: some View {
        ScrollView(.vertical) {
            if case let .loaded(desk) = store.result {
                VStack(alignment: .leading, spacing: 0) {
                    DeskTabNotice(store: store, desk: desk, lang: lang, sideInset: sideInset)
                    content(desk)
                }
                .padding(.bottom, 10)
            } else {
                DeskTabNotice(store: store, desk: nil, lang: lang, sideInset: sideInset)
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: Self.maxHeight)
    }

    private func content(_ desk: DeskFile) -> some View {
        Self.noReviewerLabel = lang.t("desk.reason.requestReview")
        let groups = Self.columns(desk)
        let open = desk.myPrs.count
        let needsYou = desk.myPrs.filter(Self.needsYou).count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(lang.t("myprs.open", open))
                    .font(.system(size: 13.5 + offset, weight: .semibold))
                    .foregroundStyle(V6Palette.paper)
                Text(lang.t("myprs.summary", needsYou, desk.merged.count))
                    .font(.system(size: 11.5 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                Spacer(minLength: 0)
            }
            stageBar(groups)
            HStack(alignment: .top, spacing: 12) {
                ForEach(Stage.allCases, id: \.self) { stage in
                    column(stage, rows: groups[stage, default: []])
                }
            }
        }
        .padding(.horizontal, sideInset)
        .padding(.top, 10)
    }

    private func stageBar(_ groups: [Stage: [Card]]) -> some View {
        let counts = Stage.allCases.map { (stage: $0, count: groups[$0, default: []].count) }.filter { $0.count > 0 }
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
        .frame(height: 8)
        .clipShape(Capsule())
    }

    private func column(_ stage: Stage, rows: [Card]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(lang.t("myprs.stage.\(stage.rawValue)"))
                    .font(.system(size: 12 + offset, weight: .semibold))
                    .foregroundStyle(stage.needsYou ? IslandDesignPalette.Status.waitingForAnswer
                        : stage == .merged ? IslandDesignPalette.Status.completed : V6Palette.paper)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(rows.count)")
                    .font(.system(size: 11.5 + offset).monospacedDigit())
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
            }
            Rectangle().fill(V6Palette.paper.opacity(0.1)).frame(height: 1)
            ForEach(rows.prefix(Self.cardsPerColumn)) { card in
                cardView(card, stage: stage)
            }
            if rows.count > Self.cardsPerColumn {
                Text(lang.t("myprs.more", rows.count - Self.cardsPerColumn))
                    .font(.system(size: 11.5 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func cardView(_ card: Card, stage: Stage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(card.title)
                .font(.system(size: 12.5 + offset))
                .foregroundStyle(stage == .merged ? V6Palette.paper.opacity(0.72) : V6Palette.paper)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Text(card.detail)
                    .font(.system(size: 11 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let action = card.action, action.verb.startsSession == false || DeskPanelView.canStartClaudeSessions {
                    Button { onOpen(action.url) } label: {
                        Text(lang.t(action.verb == .merge ? "desk.pr.merge" : action.verb == .open ? "desk.verb.open" : "desk.verb.fix"))
                            .font(.system(size: 11.5 + offset, weight: .medium))
                            .foregroundStyle(V6Palette.paper)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(V6Palette.paper.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(9)
        .background(
            card.needsYou ? IslandDesignPalette.Status.waitingForAnswer.opacity(0.07) : V6Palette.paper.opacity(stage == .merged ? 0 : 0.05),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(card.needsYou ? IslandDesignPalette.Status.waitingForAnswer.opacity(0.3) : V6Palette.paper.opacity(0.08), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { if let url = card.url { onOpen(url) } }
    }

    struct Card: Identifiable, Equatable {
        var id: String
        var title: String
        var detail: String
        var url: URL?
        var action: DeskItem.Action?
        var needsYou = false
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

    /// Cards per column. Open PRs keep `desk.py`'s order; Fix and Merge cards carry their button.
    /// Set by the view from the app language before `columns` runs.
    nonisolated(unsafe) static var noReviewerLabel = "no reviewer yet"

    static func columns(_ desk: DeskFile) -> [Stage: [Card]] {
        var groups: [Stage: [Card]] = [:]
        for pr in desk.myPrs {
            guard let stage = Stage(rawValue: pr.stage) else { continue }
            let needsYou = needsYou(pr)
            let action = needsYou
                ? DeskPanelView.pullRequestPrimary(DeskItem.PullRequestAction(rawAction: pr.action ?? ""), url: pr.url)
                : nil
            let detail = DeskPanelView.joined([
                pr.ref,
                pr.action == "Request review" ? noReviewerLabel : pr.age.map { DeskPanelView.compactAge(hours: $0 * 24) },
            ])
            groups[stage, default: []].append(
                Card(id: pr.url, title: pr.title, detail: detail, url: URL(string: pr.url),
                     action: stage.needsYou && action?.verb == .open ? nil : action, needsYou: needsYou)
            )
        }
        groups[.merged] = desk.merged.map {
            Card(id: $0.url, title: $0.title, detail: $0.ref, url: URL(string: $0.url), action: nil)
        }
        return groups
    }

    static func estimatedHeight(for result: DeskLoadResult) -> CGFloat {
        let line = IslandTextScale.lineGrowth
        guard case let .loaded(desk) = result else { return 80 }
        let tallest = columns(desk).values.map { min($0.count, cardsPerColumn) }.max() ?? 0
        let more = columns(desk).values.contains { $0.count > cardsPerColumn } ? 22 + line : 0
        let body = 60 + 2 * line + 34 + line + CGFloat(tallest) * (78 + 3 * line) + more + 24 + noticeHeight(desk)
        return min(body, maxHeight)
    }
}

/// The Reviews tab: people waiting on your review, by where your review stands.
struct ReviewsPanelView: View {
    static let maxHeight: CGFloat = 720
    /// The wait bar fills over two days, then turns amber.
    static let fullWaitHours: Double = 48

    enum Group: CaseIterable { case ready, reviewing, notStarted }

    var store: DeskStore
    var lang: LanguageManager
    var sideInset: CGFloat
    var onOpen: (URL) -> Void
    var onReply: (String, String) -> Void

    private var offset: CGFloat { IslandTextScale.offset }

    var body: some View {
        ScrollView(.vertical) {
            if case let .loaded(desk) = store.result {
                VStack(alignment: .leading, spacing: 0) {
                    DeskTabNotice(store: store, desk: desk, lang: lang, sideInset: sideInset)
                    content(desk)
                }
                .padding(.bottom, 10)
            } else {
                DeskTabNotice(store: store, desk: nil, lang: lang, sideInset: sideInset)
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: Self.maxHeight)
    }

    private func content(_ desk: DeskFile) -> some View {
        let open = Self.openSessions(desk)
        let groups = Self.groups(desk.reviews, openSessions: open)
        let ages = desk.reviews.compactMap { $0.age.map { $0 * 24 } }
        return VStack(alignment: .leading, spacing: 4) {
            Text(lang.t("reviews.waiting", desk.reviews.count))
                .font(.system(size: 13.5 + offset, weight: .semibold))
                .foregroundStyle(V6Palette.paper)
            Text(DeskPanelView.joined([
                ages.max().map { lang.t("reviews.longest", DeskPanelView.compactAge(hours: $0)) },
                Self.median(ages).map { lang.t("reviews.median", DeskPanelView.compactAge(hours: $0)) },
                desk.reviewsMore > 0 ? lang.t("desk.footer.moreReviews", desk.reviewsMore) : nil,
            ]))
            .font(.system(size: 11.5 + offset))
            .foregroundStyle(V6Palette.paper.opacity(0.6))
            .padding(.bottom, 4)
            ForEach(Group.allCases, id: \.self) { group in
                let reviews = groups[group, default: []]
                if !reviews.isEmpty {
                    groupHeader(group, count: reviews.count)
                    ForEach(reviews, id: \.url) { review in
                        row(review, group: group, choices: Self.readyChoices(review, openSessions: open) ?? [],
                            isFirst: group == .ready && review.url == reviews.first?.url)
                    }
                }
            }
        }
        .padding(.horizontal, sideInset)
        .padding(.top, 10)
    }

    private func groupHeader(_ group: Group, count: Int) -> some View {
        let title = switch group {
        case .ready: lang.t("reviews.group.ready")
        case .reviewing: lang.t("reviews.group.reviewing")
        case .notStarted: lang.t("reviews.group.notStarted")
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 12.5 + offset, weight: .semibold))
                .foregroundStyle(V6Palette.paper)
            Text("\(count)")
                .font(.system(size: 12 + offset, weight: .semibold).monospacedDigit())
                .foregroundStyle(group == .ready ? IslandDesignPalette.Status.waitingForAnswer : V6Palette.paper.opacity(0.6))
        }
        .padding(.top, 10)
    }

    private func row(_ review: DeskFile.Review, group: Group, choices: [String], isFirst: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(Self.initials(review.author))
                .font(.system(size: 11 + offset, weight: .semibold))
                .foregroundStyle(V6Palette.paper.opacity(0.85))
                .frame(width: 28 + offset, height: 28 + offset)
                .background(V6Palette.paper.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(review.session?.question ?? review.title)
                    .font(.system(size: 13.5 + offset))
                    .foregroundStyle(V6Palette.paper)
                    .lineLimit(1)
                (Text(review.ref).font(.system(size: 11.5 + offset, design: .monospaced))
                    + Text(" · " + DeskPanelView.joined([group == .ready ? review.title : nil, review.author])))
                    .font(.system(size: 11.5 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .lineLimit(1)
                if group == .ready, let sessionId = review.session?.sessionId, !choices.isEmpty {
                    DeskChoiceButtons(choices: choices, emphasizeFirst: isFirst) { onReply($0, sessionId) }
                        .padding(.top, 6)
                }
            }
            Spacer(minLength: 8)
            waitBar(review, group: group)
            if group == .notStarted, let url = DeskPanelView.reviewSessionURL(for: review), DeskPanelView.canStartClaudeSessions {
                Button { onOpen(url) } label: {
                    Text(lang.t("desk.review.start"))
                        .font(.system(size: 12.5 + offset, weight: .medium))
                        .foregroundStyle(V6Palette.paper)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(V6Palette.paper.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture { if let url = URL(string: review.url) { onOpen(url) } }
    }

    private func waitBar(_ review: DeskFile.Review, group: Group) -> some View {
        let hours = (review.age ?? 0) * 24
        let fill = group == .reviewing ? 1 : Self.waitFraction(hours: hours)
        let overdue = group != .reviewing && hours >= Self.fullWaitHours
        return HStack(spacing: 8) {
            GeometryReader { geometry in
                Capsule()
                    .fill(overdue ? IslandDesignPalette.Status.waitingForAnswer : V6Palette.paper.opacity(group == .reviewing ? 0.85 : 0.55))
                    .frame(width: geometry.size.width * fill)
            }
            .frame(width: 90, height: 4)
            .background(V6Palette.paper.opacity(0.1), in: Capsule())
            Text(group == .reviewing ? lang.t("reviews.running") : DeskPanelView.compactAge(hours: hours))
                .font(.system(size: 11.5 + offset).monospacedDigit())
                .foregroundStyle(overdue ? IslandDesignPalette.Status.waitingForAnswer : V6Palette.paper.opacity(0.72))
                .frame(minWidth: 44, alignment: .leading)
        }
        .padding(.top, 8)
    }

    /// A review is ready only while its session's question is still open in this desk.json.
    static func readyChoices(_ review: DeskFile.Review, openSessions: Set<String>) -> [String]? {
        guard let session = review.session, let id = session.sessionId, openSessions.contains(id) else { return nil }
        return Array((session.choices ?? []).filter { !$0.isEmpty }.prefix(3))
    }

    static func openSessions(_ desk: DeskFile) -> Set<String> {
        Set(desk.questions.compactMap(\.sessionId))
    }

    static func groups(_ reviews: [DeskFile.Review], openSessions: Set<String>) -> [Group: [DeskFile.Review]] {
        var groups: [Group: [DeskFile.Review]] = [:]
        for review in reviews {
            let group: Group = readyChoices(review, openSessions: openSessions) != nil
                ? .ready : review.running == true ? .reviewing : .notStarted
            groups[group, default: []].append(review)
        }
        groups[.notStarted]?.sort { ($0.age ?? 0) > ($1.age ?? 0) }
        return groups
    }

    static func waitFraction(hours: Double) -> CGFloat {
        guard hours.isFinite, hours > 0 else { return 0 }
        return CGFloat(min(1, hours / fullWaitHours))
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted.count.isMultiple(of: 2)
            ? (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
            : sorted[sorted.count / 2]
    }

    static func initials(_ login: String?) -> String {
        guard let login, !login.isEmpty else { return "?" }
        let letters = login.filter(\.isLetter)
        return String((letters.isEmpty ? login : letters).prefix(2)).uppercased()
    }

    static func estimatedHeight(for result: DeskLoadResult) -> CGFloat {
        let line = IslandTextScale.lineGrowth
        guard case let .loaded(desk) = result else { return 80 }
        let open = openSessions(desk)
        let groups = groups(desk.reviews, openSessions: open)
        var body: CGFloat = 50 + 2 * line + noticeHeight(desk)
        for (group, reviews) in groups where !reviews.isEmpty {
            body += 32 + line + CGFloat(reviews.count) * (50 + 2 * line)
            if group == .ready {
                body += CGFloat(reviews.filter { readyChoices($0, openSessions: open)?.isEmpty == false }.count) * (30 + line)
            }
        }
        return min(body + 16, maxHeight)
    }
}

/// The load problem, producer error or stale-data notice the Desk shows, for the My PRs and Reviews tabs.
struct DeskTabNotice: View {
    var store: DeskStore
    var desk: DeskFile?
    var lang: LanguageManager
    var sideInset: CGFloat

    var body: some View {
        if let text = Self.text(result: store.result, producerError: store.lastProducerError, lang: lang) {
            Text(text)
                .font(.system(size: 12 + IslandTextScale.offset, weight: .medium))
                .foregroundStyle(desk == nil ? V6Palette.paper.opacity(0.6) : IslandDesignPalette.Status.waitingForApproval)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, sideInset)
                .padding(.top, 10)
        }
    }

    static func text(result: DeskLoadResult, producerError: String?, lang: LanguageManager) -> String? {
        switch result {
        case .missing: return lang.t("desk.missing")
        case let .unsupportedSchema(schema): return lang.t("desk.unsupportedSchema", schema)
        case let .unreadable(reason): return lang.t("desk.unreadable", reason)
        case let .loaded(desk):
            let errors = desk.errors + (producerError.map { [$0] } ?? [])
            return errors.isEmpty ? nil : lang.t("desk.tabs.staleData", errors.joined(separator: " · "))
        }
    }
}

/// Space a tab reserves for the producer-error notice.
func noticeHeight(_ desk: DeskFile) -> CGFloat {
    desk.errors.isEmpty ? 0 : 40 + 2 * IslandTextScale.lineGrowth
}
