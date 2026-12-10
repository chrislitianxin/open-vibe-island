import AppKit
import OpenIslandCore
import SwiftUI

/// The unified Desk: projects on the left, agent questions in the middle, your
/// PRs and review requests on the right. Picking a project filters the other
/// two columns. A verb opens the waiting session or starts a new Claude Code
/// session with a prompt for that PR; the app itself never merges, closes or
/// replies.
struct DeskPanelView: View {
    static let maxHeight: CGFloat = 720
    /// Tallest the columns get. Each scrolls on its own past this.
    static let boardMaxHeight: CGFloat = 640
    /// Questions the one-column layout shows before "Show all": a long run of
    /// them would push every Merge and Review off the first screen.
    static let stackedQuestionCount = 6
    /// Questions a project heading shows before its "more" row.
    static let groupQuestionCount = 3
    /// A wait this long turns its age amber.
    static let longWaitHours: Double = 48

    /// Three columns at the Double width, two at Wide, one list at Regular.
    enum Layout: Equatable {
        case columns, pair, stack

        init(width: CGFloat) {
            self = width >= 1000 ? .columns : (width >= 760 ? .pair : .stack)
        }
    }

    var store: DeskStore
    var lang: LanguageManager
    var sideInset: CGFloat
    var onOpen: (URL) -> Void
    /// A reply and the Claude Desktop session it answers.
    var onReply: (String, String) -> Void = { _, _ in }
    var onShowTab: (IslandPanelTab) -> Void = { _ in }

    @State private var filter: String?
    @State private var sort: DeskBoard.Sort = .rankedOldest
    @State private var expanded: String?
    @State private var showsAllQuestions = false
    @State private var openGroups: Set<String> = []

    private var offset: CGFloat { IslandTextScale.offset }
    private var amber: Color { IslandDesignPalette.Status.waitingForAnswer }
    private var green: Color { IslandDesignPalette.Status.completed }

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.periodic(from: .now, by: 30)) { context in
                content(now: context.date, layout: Layout(width: geometry.size.width))
            }
        }
    }

    @ViewBuilder
    private func content(now: Date, layout: Layout) -> some View {
        if case let .loaded(desk) = store.result {
            let board = DeskBoard(desk, filter: filter, sort: sort, now: now)
            VStack(alignment: .leading, spacing: 0) {
                errorsBox(desk.errors + (store.lastProducerError.map { [$0] } ?? []))
                boardView(board, desk: desk, now: now, layout: layout)
                    .padding(.horizontal, sideInset)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
            }
            // A filtered project that leaves the file must not filter again when it comes back.
            .onChange(of: board.filter, initial: true) { _, active in
                if active == nil { filter = nil }
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                DeskTabNotice(store: store, desk: nil, lang: lang, sideInset: sideInset)
                errorsBox(store.lastProducerError.map { [$0] } ?? [])
            }
        }
    }

    /// Producer errors, one line each; the full text is the tooltip.
    @ViewBuilder
    private func errorsBox(_ errors: [String]) -> some View {
        if !errors.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9.5 + offset))
                        Text(error.split(whereSeparator: \.isNewline).joined(separator: " "))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(.system(size: 11.5 + offset))
                    .foregroundStyle(IslandDesignPalette.Status.waitingForApproval.opacity(0.9))
                    .frame(height: Self.errorLineHeight)
                    .help(error)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, sideInset)
            .padding(.top, 6)
        }
    }

    static var errorLineHeight: CGFloat { 18 + IslandTextScale.lineGrowth }

    static func errorsHeight(_ count: Int) -> CGFloat {
        count > 0 ? 6 + CGFloat(count) * errorLineHeight + CGFloat(count - 1) * 2 : 0
    }

    // MARK: - Layouts

    @ViewBuilder
    private func boardView(_ board: DeskBoard, desk: DeskFile, now: Date, layout: Layout) -> some View {
        switch layout {
        case .columns:
            HStack(alignment: .top, spacing: Self.columnGap) {
                rail(board, desk: desk, now: now)
                    .frame(width: Self.railWidth)
                columnRule
                questionsColumn(board, desk: desk, showsMenu: false)
                columnRule
                rightColumn(board, desk: desk, now: now, twoLine: false)
                    .frame(width: Self.rightWidth(.columns))
            }
        case .pair:
            HStack(alignment: .top, spacing: Self.columnGap) {
                questionsColumn(board, desk: desk, showsMenu: true)
                columnRule
                rightColumn(board, desk: desk, now: now, twoLine: true)
                    .frame(width: Self.rightWidth(.pair))
            }
        case .stack:
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    questionsHeading(board, showsMenu: true)
                    questionRows(board, desk: desk, limit: showsAllQuestions ? nil : Self.stackedQuestionCount)
                    if board.questions.count > Self.stackedQuestionCount {
                        Button { showsAllQuestions.toggle() } label: {
                            Text(showsAllQuestions ? lang.t("desk.showFewer") : lang.t("desk.showAll", board.questions.count))
                                .font(.system(size: 12 + offset, weight: .medium))
                                .foregroundStyle(V6Palette.paper.opacity(0.72))
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                    divider.padding(.vertical, 10)
                    rightHeading(board, desk: desk, now: now)
                    rightRows(board, desk: desk, twoLine: false)
                    rightFooter(desk)
                }
                .padding(.bottom, Self.fadeHeight)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .mask(Self.bottomFade)
        }
    }

    static let columnGap: CGFloat = 20
    static let fadeHeight: CGFloat = 22
    static var railWidth: CGFloat { 200 + IslandTextScale.offset * 8 }

    static func rightWidth(_ layout: Layout) -> CGFloat {
        (layout == .columns ? 350 : 280) + IslandTextScale.offset * 10
    }

    /// Fades the last rows of a scrolling column so a cut-off row reads as "more below".
    static var bottomFade: some View {
        VStack(spacing: 0) {
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: fadeHeight)
        }
    }

    private var columnRule: some View {
        Rectangle().fill(V6Palette.paper.opacity(0.07)).frame(width: 1).frame(maxHeight: .infinity)
    }

    private var divider: some View {
        Rectangle().fill(V6Palette.paper.opacity(0.08)).frame(height: 1)
    }

    private func columnTitle(_ title: String, count: Int) -> some View {
        (Text(title).foregroundColor(V6Palette.paper)
            + (count > 0 ? Text("  \(count)").foregroundColor(amber) : Text("")))
            .font(.system(size: 13.5 + offset, weight: .semibold).monospacedDigit())
            .lineLimit(1)
            .fixedSize()
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12 + offset))
            .foregroundStyle(V6Palette.paper.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
    }

    private func groupLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11 + offset))
            .foregroundStyle(V6Palette.paper.opacity(0.6))
            .lineLimit(1)
            .padding(.top, 8)
            .padding(.bottom, 2)
    }

    // MARK: - Projects rail

    private func rail(_ board: DeskBoard, desk: DeskFile, now: Date) -> some View {
        let ranked = board.ranked
        let unranked = board.unranked
        return VStack(alignment: .leading, spacing: 0) {
            columnTitle(lang.t("desk.rail.title"), count: 0)
                .frame(height: 26 + IslandTextScale.lineGrowth)
                .padding(.bottom, 4)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    DeskRailRow(project: nil, title: lang.t("desk.rail.all"), count: board.total, isSelected: board.filter == nil, lang: lang) {
                        filter = nil
                    }
                    if !ranked.isEmpty {
                        groupLabel(lang.t("desk.rail.ranked"))
                    }
                    ForEach(ranked) { row in
                        DeskRailRow(project: row, title: row.name, count: row.needs, isSelected: board.filter == row.name, lang: lang) {
                            filter = board.filter == row.name ? nil : row.name
                        }
                    }
                    if !ranked.isEmpty, !unranked.isEmpty {
                        groupLabel(lang.t("desk.rail.unranked"))
                    }
                    ForEach(unranked) { row in
                        DeskRailRow(project: row, title: row.name, count: row.needs, isSelected: board.filter == row.name, lang: lang) {
                            filter = board.filter == row.name ? nil : row.name
                        }
                    }
                }
                .padding(.bottom, Self.fadeHeight)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .mask(Self.bottomFade)
            mergedThisWeek(desk, now: now)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func mergedThisWeek(_ desk: DeskFile, now: Date) -> some View {
        let counts = DeskWeek.counts(desk.merged, now: now)
        let total = counts.reduce(0, +)
        let top = max(counts.max() ?? 0, 1)
        return Button { onShowTab(.week) } label: {
            VStack(spacing: 8) {
                divider
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(lang.t("desk.rail.mergedWeek"))
                            .font(.system(size: 11 + offset))
                            .foregroundStyle(V6Palette.paper.opacity(0.6))
                        Text("\(total)")
                            .font(.system(size: 18 + offset, weight: .semibold).monospacedDigit())
                            .foregroundStyle(total > 0 ? green : V6Palette.paper.opacity(0.6))
                    }
                    Spacer(minLength: 8)
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(Array(counts.enumerated()), id: \.offset) { _, count in
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(count > 0 ? green.opacity(0.8) : V6Palette.paper.opacity(0.16))
                                .frame(width: 7, height: count > 0 ? max(5, 28 * CGFloat(count) / CGFloat(top)) : 2)
                        }
                    }
                    .frame(height: 28, alignment: .bottom)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(lang.t("desk.rail.mergedWeek.a11y", total))
    }

    // MARK: - Questions

    private func questionsColumn(_ board: DeskBoard, desk: DeskFile, showsMenu: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            questionsHeading(board, showsMenu: showsMenu)
            ScrollView(.vertical) {
                questionRows(board, desk: desk)
                    .padding(.bottom, Self.fadeHeight)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .mask(Self.bottomFade)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func questionsHeading(_ board: DeskBoard, showsMenu: Bool) -> some View {
        let showsLegend = !showsMenu && board.filter == nil && board.questions.contains { $0.choices.count > 1 }
        return ViewThatFits(in: .horizontal) {
            if showsLegend {
                questionsHeadingRow(board, showsMenu: showsMenu, showsLegend: true, shortSort: false)
            }
            questionsHeadingRow(board, showsMenu: showsMenu, showsLegend: false, shortSort: false)
            questionsHeadingRow(board, showsMenu: showsMenu, showsLegend: false, shortSort: true)
        }
        .frame(height: 26 + IslandTextScale.lineGrowth)
        .padding(.bottom, 4)
    }

    private func questionsHeadingRow(_ board: DeskBoard, showsMenu: Bool, showsLegend: Bool, shortSort: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            columnTitle(lang.t("desk.q.title"), count: board.questions.count)
            if showsMenu {
                projectMenu(board)
            } else if let name = board.filter {
                filterChip(name)
            } else if showsLegend {
                HStack(spacing: 4) {
                    Image(systemName: "sparkle").font(.system(size: 9 + offset, weight: .semibold))
                    Text(lang.t("desk.q.suggestion"))
                }
                .font(.system(size: 11 + offset))
                .foregroundStyle(V6Palette.paper.opacity(0.6))
                .fixedSize()
            }
            Spacer(minLength: 8)
            if board.questions.count > 1 {
                sortMenu(short: shortSort)
            }
        }
    }

    private func projectMenu(_ board: DeskBoard) -> some View {
        Menu {
            Button("\(lang.t("desk.rail.all"))  \(board.total)") { filter = nil }
            Divider()
            ForEach(board.projects) { row in
                Button("\(row.name)  \(row.needs)") { filter = row.name }
            }
        } label: {
            menuLabel(board.filter ?? lang.t("desk.rail.all"), filled: true)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func filterChip(_ name: String) -> some View {
        Button { filter = nil } label: {
            HStack(spacing: 5) {
                Text(name).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 8 + offset, weight: .bold))
            }
            .font(.system(size: 11 + offset, weight: .medium))
            .foregroundStyle(V6Palette.paper.opacity(0.85))
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(V6Palette.paper.opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(lang.t("desk.q.clearFilter", name))
    }

    private func sortMenu(short: Bool) -> some View {
        let suffix = short ? ".short" : ""
        return Menu {
            Button(lang.t("desk.sort.ranked")) { sort = .rankedOldest }
            Button(lang.t("desk.sort.oldest")) { sort = .oldest }
        } label: {
            menuLabel(lang.t((sort == .rankedOldest ? "desk.sort.ranked" : "desk.sort.oldest") + suffix), filled: false)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func menuLabel(_ text: String, filled: Bool) -> some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 7.5 + offset, weight: .bold))
        }
        .font(.system(size: 11 + offset, weight: filled ? .medium : .regular))
        .foregroundStyle(V6Palette.paper.opacity(filled ? 0.85 : 0.6))
        .padding(.horizontal, filled ? 9 : 0)
        .padding(.vertical, 3)
        .background(V6Palette.paper.opacity(filled ? 0.09 : 0), in: Capsule())
    }

    @ViewBuilder
    private func questionRows(_ board: DeskBoard, desk: DeskFile, limit: Int? = nil) -> some View {
        if board.total == 0 {
            caughtUp(desk)
        } else if board.questions.isEmpty {
            quiet(board.filter.map { lang.t("desk.q.noneInProject", $0) } ?? lang.t("desk.q.none"))
        } else {
            let grouped = Self.groupsQuestions(board, sort: sort)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(board.questionGroups(limit: limit)) { group in
                    if grouped {
                        questionGroupHeading(group, board: board)
                    }
                    let capped = grouped && !openGroups.contains(group.id) && group.items.count > Self.groupQuestionCount
                    let items = capped ? Array(group.items.prefix(Self.groupQuestionCount)) : group.items
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 || !grouped {
                            Rectangle().fill(V6Palette.paper.opacity(0.06)).frame(height: 1)
                        }
                        DeskQuestionRow(
                            item: item,
                            isExpanded: expanded == item.id,
                            showsProject: board.filter == nil && !grouped,
                            lang: lang,
                            onToggle: { expanded = expanded == item.id ? nil : item.id },
                            onReply: onReply,
                            onOpen: onOpen
                        )
                    }
                    if capped {
                        Button { openGroups.insert(group.id) } label: {
                            Text(lang.t("desk.q.more", group.items.count - Self.groupQuestionCount))
                                .font(.system(size: 11.5 + offset, weight: .medium))
                                .foregroundStyle(V6Palette.paper.opacity(0.6))
                                .frame(height: Self.groupMoreHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    static var groupMoreHeight: CGFloat { 24 + IslandTextScale.lineGrowth }

    /// Project headings show while the list is in project order and not already one project.
    static func groupsQuestions(_ board: DeskBoard, sort: DeskBoard.Sort) -> Bool {
        sort == .rankedOldest && board.filter == nil && board.questions.contains { $0.project != nil }
    }

    private func questionGroupHeading(_ group: DeskBoard.QuestionGroup, board: DeskBoard) -> some View {
        let waiting = board.questions.filter { $0.project == group.project }.count
        return Button {
            if let name = group.project { filter = name }
        } label: {
            HStack(spacing: 6) {
                Text(group.project ?? lang.t("desk.q.noProject"))
                    .font(.system(size: 11.5 + offset, weight: .semibold))
                    .foregroundStyle(V6Palette.paper.opacity(0.72))
                    .lineLimit(1)
                Text("\(waiting)")
                    .font(.system(size: 11 + offset).monospacedDigit())
                    .foregroundStyle(V6Palette.paper.opacity(0.5))
                Rectangle().fill(V6Palette.paper.opacity(0.08)).frame(height: 1)
            }
            .frame(height: Self.groupHeadingHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(group.project == nil)
        .padding(.top, 6)
    }

    static var groupHeadingHeight: CGFloat { 22 + IslandTextScale.lineGrowth }

    private func caughtUp(_ desk: DeskFile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(lang.t("desk.caughtUp.title"))
                .font(.system(size: 17 + offset, weight: .semibold))
                .foregroundStyle(V6Palette.paper)
            Text(lang.t("desk.caughtUp.body", desk.running.count, desk.inReview))
                .font(.system(size: 12.5 + offset))
                .foregroundStyle(V6Palette.paper.opacity(0.6))
            HStack(spacing: 8) {
                quietButton(lang.t("desk.caughtUp.sessions")) { onShowTab(.sessions) }
                if !DeskDrafts.ready(desk).isEmpty {
                    quietButton(lang.t("desk.caughtUp.promote")) { onShowTab(.drafts) }
                }
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 28)
    }

    private func quietButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5 + offset, weight: .medium))
                .foregroundStyle(V6Palette.paper)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(V6Palette.paper.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - PRs and reviews

    private func rightColumn(_ board: DeskBoard, desk: DeskFile, now: Date, twoLine: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            rightHeading(board, desk: desk, now: now)
            ScrollView(.vertical) {
                rightRows(board, desk: desk, twoLine: twoLine)
                    .padding(.bottom, Self.fadeHeight)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .mask(Self.bottomFade)
            rightFooter(desk)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func rightHeading(_ board: DeskBoard, desk: DeskFile, now: Date) -> some View {
        HStack(alignment: .center, spacing: 6) {
            columnTitle(lang.t("desk.prs.title"), count: board.pullRequestCount)
            Spacer(minLength: 6)
            if store.isRefreshing {
                ProgressView().controlSize(.mini).tint(.white.opacity(0.6))
            }
            if desk.builtAt.map({ now.timeIntervalSince($0) > DeskStore.staleAfter }) ?? true {
                Text(lang.t("desk.stale"))
                    .font(.system(size: 11 + offset, weight: .semibold))
                    .foregroundStyle(amber)
            }
            if let builtAt = desk.builtAt {
                Text(lang.t("desk.updated", Self.relativeAge(builtAt, now: now)))
                    .font(.system(size: 11 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .frame(height: 26 + IslandTextScale.lineGrowth)
        .padding(.bottom, 4)
    }

    private func rightRows(_ board: DeskBoard, desk: DeskFile, twoLine: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if board.pullRequestCount == 0 {
                quiet(desk.inReview > 0 ? lang.t("desk.prs.noneInReview", desk.inReview) : lang.t("desk.prs.none"))
            }
            pullRequestGroup(lang.t("desk.prs.merge"), board.merge, twoLine: twoLine)
            pullRequestGroup(lang.t("desk.prs.fix"), board.fix, twoLine: twoLine)
            pullRequestGroup(lang.t("desk.prs.other"), board.other, twoLine: twoLine)
            divider.padding(.vertical, 10)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                columnTitle(lang.t("desk.reviews.title"), count: board.reviews.count)
                if board.reviews.count > 1 {
                    Text(lang.t(board.filter == nil ? "desk.reviews.oldestFirst" : "desk.reviews.allProjects"))
                        .font(.system(size: 11 + offset))
                        .foregroundStyle(V6Palette.paper.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .padding(.bottom, 4)
            if board.reviews.isEmpty {
                quiet(lang.t("desk.reviews.none"))
            }
            ForEach(board.reviews) { item in
                actionRow(item, twoLine: twoLine)
            }
        }
    }

    @ViewBuilder
    private func pullRequestGroup(_ title: String, _ items: [DeskItem], twoLine: Bool) -> some View {
        if !items.isEmpty {
            groupLabel("\(title) · \(items.count)")
            ForEach(items) { item in
                actionRow(item, twoLine: twoLine)
            }
        }
    }

    private func actionRow(_ item: DeskItem, twoLine: Bool) -> some View {
        DeskActionRow(item: item, twoLine: twoLine, lang: lang, canStartSessions: Self.canStartClaudeSessions, onOpen: onOpen)
    }

    @ViewBuilder
    private func rightFooter(_ desk: DeskFile) -> some View {
        let text = Self.joined([
            desk.inReview > 0 ? lang.t("desk.footer.inReview", desk.inReview) : nil,
            desk.reviewsMore > 0 ? lang.t("desk.footer.moreReviews", desk.reviewsMore) : nil,
        ])
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                divider
                Text(text)
                    .font(.system(size: 11.5 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .lineLimit(1)
            }
            .padding(.top, 6)
        }
    }

    // MARK: - Needs you model

    /// Everything waiting on the user, one verb each: blocked agents first,
    /// then PRs to merge, then PRs to fix, then PRs to open, then reviews.
    static func needsYouItems(_ desk: DeskFile) -> [DeskItem] {
        let projectByURL = Dictionary(
            desk.myPrs.compactMap { pr in pr.project.map { (pr.url, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        var items: [DeskItem] = desk.questions.enumerated().map { index, question in
            let open = sessionURL(for: question)
            let choices = question.sessionId == nil ? [] : replyChoices(question.choices)
            return DeskItem(
                id: "q-\(index)-\(question.sessionId ?? question.transcriptId ?? "")",
                kind: .question,
                title: question.question,
                meta: .question(project: question.project, session: question.title, hours: question.hours),
                primary: choices.isEmpty ? open.map { DeskItem.Action(verb: .answer, url: $0) } : nil,
                more: choices.isEmpty ? [] : open.map { [DeskItem.Action(verb: .openSession, url: $0)] } ?? [],
                openURL: open,
                choices: choices,
                sessionId: question.sessionId,
                project: question.project,
                outward: question.kind == "outward"
            )
        }
        let prItems = desk.prs.compactMap { pr -> (rank: Int, item: DeskItem)? in
            let action = DeskItem.PullRequestAction(rawAction: pr.action)
            let primary = pullRequestPrimary(action, url: pr.url)
            let more = pullRequestMenu(action, url: pr.url, primary: primary)
            let item = DeskItem(
                id: "pr-\(pr.url)",
                kind: .pullRequest,
                title: pr.title,
                meta: .pullRequest(ref: pr.ref, reason: action),
                primary: primary,
                more: more,
                openURL: URL(string: pr.url),
                project: projectByURL[pr.url],
                idleDays: pr.idle
            )
            return (action.rank, item)
        }
        items += prItems.enumerated()
            .sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            .map(\.element.item)
        items += desk.reviews.map { review in
            DeskItem(
                id: "review-\(review.url)",
                kind: .review,
                title: review.title,
                meta: .review(ref: review.ref, author: review.author, hours: review.age.map { $0 * 24 }),
                primary: review.running == true ? nil : reviewSessionURL(for: review).map { .init(verb: .review, url: $0) },
                more: (review.running == true ? reviewSessionURL(for: review).map { [DeskItem.Action(verb: .review, url: $0)] } ?? [] : [])
                    + (URL(string: review.url).map { [.init(verb: .openOnGitHub, url: $0)] } ?? []),
                openURL: URL(string: review.url),
                reviewing: review.running == true
            )
        }
        return items
    }

    // MARK: - Helpers

    /// Your open PRs, least recently updated first: the stale ones lead.
    static let staleSearchURL = URL(string: "https://github.com/pulls?q=is%3Apr+is%3Aopen+author%3A%40me+sort%3Aupdated-asc")

    /// Reply labels as sent back to a session: no empties, at most three, and
    /// without an AskUserQuestion "(Recommended)" tag, which marks the first
    /// option for the reader and is not part of the answer.
    static func replyChoices(_ labels: [String]?) -> [String] {
        Array((labels ?? [])
            .map { $0.replacingOccurrences(of: #"\s*\((?i:recommended)\)\s*$"#, with: "", options: .regularExpression) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(3))
    }

    /// The one button for a PR with this `desk.py` action.
    static func pullRequestPrimary(_ action: DeskItem.PullRequestAction, url: String) -> DeskItem.Action? {
        switch action {
        case .merge: mergeSessionURL(prURL: url).map { .init(verb: .merge, url: $0) }
        case .fixChecks: fixChecksSessionURL(prURL: url).map { .init(verb: .fix, url: $0) }
        case .resolveConflict: resolveConflictSessionURL(prURL: url).map { .init(verb: .fix, url: $0) }
        case .addressReview: addressSessionURL(prURL: url).map { .init(verb: .fix, url: $0) }
        case .requestReview, .other: URL(string: url).map { .init(verb: .open, url: $0) }
        }
    }

    static func pullRequestMenu(_ action: DeskItem.PullRequestAction, url: String, primary: DeskItem.Action?) -> [DeskItem.Action] {
        var more: [DeskItem.Action] = []
        if action != .addressReview, let address = addressSessionURL(prURL: url) {
            more.append(.init(verb: .addressFeedback, url: address))
        }
        if primary?.verb != .open, let link = URL(string: url) {
            more.append(.init(verb: .openOnGitHub, url: link))
        }
        return more
    }

    /// A new Claude Code session that fixes the PR's failing checks.
    static func fixChecksSessionURL(prURL: String) -> URL? {
        gitHubPullRequestURL(prURL).flatMap {
            claudeSessionURL(prompt: "Fix the failing checks on \($0) and push the fix to its branch. "
                + "If no check is failing, list the checks still running and stop.")
        }
    }

    /// A new Claude Code session that resolves the PR's conflicts on its own branch.
    /// `/resolve-conflicts` ignores a PR argument and merges into whatever branch
    /// the session's folder has checked out, so the prompt names the steps.
    static func resolveConflictSessionURL(prURL: String) -> URL? {
        gitHubPullRequestURL(prURL).flatMap {
            claudeSessionURL(prompt: "Resolve the merge conflicts on \($0): check out its head branch in its own "
                + "worktree, merge its base branch into it, resolve the conflicts, run the tests and push.")
        }
    }

    /// Whether anything handles `claude://` links, so the session buttons can open.
    static let canStartClaudeSessions = URL(string: "claude://code/new")
        .flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } != nil

    /// A new Claude Code session running `/pr-review` on the PR.
    static func reviewSessionURL(for review: DeskFile.Review) -> URL? {
        gitHubPullRequestURL(review.url).flatMap { claudeSessionURL(prompt: "/pr-review \($0)") }
    }

    /// A new Claude Code session that merges the PR only when every merge condition holds.
    static func mergeSessionURL(for pr: DeskFile.PullRequest) -> URL? {
        mergeSessionURL(prURL: pr.url)
    }

    static func mergeSessionURL(prURL: String) -> URL? {
        gitHubPullRequestURL(prURL).flatMap {
            claudeSessionURL(prompt: "Merge \($0) if it is approved, its checks pass and it has no conflicts. "
                + "If anything blocks the merge, list what blocks it and stop.")
        }
    }

    /// A new Claude Code session running `/address-pr-feedback` on the PR.
    static func addressSessionURL(for pr: DeskFile.PullRequest) -> URL? {
        addressSessionURL(prURL: pr.url)
    }

    static func addressSessionURL(prURL: String) -> URL? {
        gitHubPullRequestURL(prURL).flatMap { claudeSessionURL(prompt: "/address-pr-feedback \($0)") }
    }

    /// The PR link rebuilt from its parts when it is exactly
    /// `https://github.com/<owner>/<repo>/pull/<number>`, so no other text from
    /// `desk.json` can reach a session prompt.
    static func gitHubPullRequestURL(_ raw: String) -> String? {
        guard let components = URLComponents(string: raw),
              components.scheme == "https",
              components.host == "github.com",
              components.user == nil, components.password == nil, components.port == nil,
              components.query == nil, components.fragment == nil
        else { return nil }
        let parts = components.path.split(separator: "/", omittingEmptySubsequences: false)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard parts.count == 5, parts[0].isEmpty, parts[3] == "pull",
              [parts[1], parts[2]].allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }),
              let number = Int(parts[4]), number > 0, String(number) == parts[4]
        else { return nil }
        let canonical = "https://github.com/\(parts[1])/\(parts[2])/pull/\(number)"
        return canonical == raw ? canonical : nil
    }

    /// Claude Desktop reads a new Code session's prompt from `q` on `claude://code/new`.
    static func claudeSessionURL(prompt: String) -> URL? {
        var components = URLComponents()
        components.scheme = "claude"
        components.host = "code"
        components.path = "/new"
        components.queryItems = [URLQueryItem(name: "q", value: prompt)]
        return components.url
    }

    /// Prefers the `claude://code/continue` link the terminal jump already
    /// uses for Claude Desktop, then the file's own `link`.
    static func sessionURL(for question: DeskFile.Question) -> URL? {
        if let sessionID = question.sessionId,
           let continueURL = ClaudeDesktopSessionLocator.continueURL(forDesktopSessionID: sessionID) {
            return URL(string: continueURL)
        }
        return question.link.flatMap(URL.init(string:))
    }

    static func compactAge(hours: Double) -> String {
        guard hours.isFinite else { return "?" }
        let minutes = max(0, hours * 60)
        if minutes < 1 { return "<1m" }
        if minutes < 60 { return "\(Int(minutes))m" }
        if hours < 10 { return String(format: "%.1fh", hours) }
        if hours < 48 { return String(format: "%.0fh", hours.rounded(.down)) }
        return String(format: "%.0fd", (hours / 24).rounded(.down))
    }

    static func relativeAge(_ date: Date, now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }

    static func joined(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: - Height

    /// Rough height for the panel window, which is sized before SwiftUI lays
    /// out. The columns scroll on their own past `boardMaxHeight`.
    static func estimatedHeight(for result: DeskLoadResult, producerError: String?, width: CGFloat) -> CGFloat {
        let line = IslandTextScale.lineGrowth
        guard case let .loaded(desk) = result else {
            let noticeHeight: CGFloat = if case .unreadable = result { 120 } else { 60 }
            return noticeHeight + (producerError == nil ? 0 : 50)
        }
        let errorCount = desk.errors.count + (producerError == nil ? 0 : 1)
        let errors = errorsHeight(errorCount)
        let board = DeskBoard(desk)
        let heading = 30 + line

        let layout = Layout(width: width)
        var questions = heading
        if board.total == 0 {
            questions += 150 + 2 * line
        } else if board.questions.isEmpty {
            questions += 30 + line
        } else {
            let shown = layout == .stack ? Array(board.questions.prefix(stackedQuestionCount)) : board.questions
            if shown.count < board.questions.count { questions += 30 + line }
            let row: (DeskItem) -> CGFloat = { item in
                17 + 17 + 2 * line + (item.choices.isEmpty && item.primary == nil ? 0 : 32 + line) + 1
            }
            if groupsQuestions(board, sort: .rankedOldest) {
                for group in board.questionGroups(limit: shown.count) {
                    questions += groupHeadingHeight + 6
                    questions += group.items.prefix(groupQuestionCount).reduce(0) { $0 + row($1) }
                    if group.items.count > groupQuestionCount { questions += groupMoreHeight }
                }
            } else {
                questions += shown.reduce(0) { $0 + row($1) }
            }
            questions += fadeHeight
        }

        let twoLine = layout == .pair
        let row = 44 + 2 * line + (twoLine ? 17 + line : 0)
        let groups = [board.merge, board.fix, board.other].filter { !$0.isEmpty }.count
        var right = heading
        right += board.pullRequestCount == 0 ? 30 + line : CGFloat(groups) * (24 + line) + CGFloat(board.pullRequestCount) * row
        right += 21 + 24 + line
        right += board.reviews.isEmpty ? 30 + line : CGFloat(board.reviews.count) * row
        if desk.inReview > 0 || desk.reviewsMore > 0 { right += 32 + line }
        right += fadeHeight

        var rail = heading + 34 + line
        rail += CGFloat(board.projects.count) * (36 + line)
        if !board.ranked.isEmpty { rail += 24 + line }
        if !board.ranked.isEmpty, !board.unranked.isEmpty { rail += 24 + line }
        rail += 62 + line + fadeHeight

        let body: CGFloat = switch layout {
        case .columns: max(rail, questions, right)
        case .pair: max(questions, right)
        case .stack: questions + 21 + right
        }
        return errors + 18 + min(body, boardMaxHeight)
    }
}

struct DeskItem: Identifiable, Equatable {
    enum Kind: Equatable { case question, pullRequest, review }

    enum Verb: Equatable {
        case answer, merge, fix, review, open, addressFeedback, openOnGitHub, openSession

        /// Starts a new Claude Code session, so it needs a `claude://` handler.
        var startsSession: Bool {
            switch self {
            case .merge, .fix, .review, .addressFeedback: true
            case .answer, .open, .openOnGitHub, .openSession: false
            }
        }
    }

    enum PullRequestAction: Equatable {
        case merge, fixChecks, resolveConflict, addressReview, requestReview, other

        /// `desk.py`'s action labels.
        init(rawAction: String) {
            switch rawAction {
            case "Merge": self = .merge
            case "Fix CI": self = .fixChecks
            case "Resolve conflict": self = .resolveConflict
            case "Address review": self = .addressReview
            case "Request review": self = .requestReview
            default: self = .other
            }
        }

        var rank: Int {
            switch self {
            case .merge: 0
            case .fixChecks, .resolveConflict, .addressReview: 1
            case .requestReview, .other: 2
            }
        }
    }

    enum Meta: Equatable {
        case question(project: String?, session: String?, hours: Double)
        case pullRequest(ref: String, reason: PullRequestAction)
        case review(ref: String, author: String?, hours: Double?)
    }

    struct Action: Equatable {
        var verb: Verb
        var url: URL
    }

    var id: String
    var kind: Kind
    var title: String
    var meta: Meta
    var primary: Action?
    var more: [Action]
    var openURL: URL?
    /// The session's own reply choices, sent back to it by `sessionId`.
    var choices: [String] = []
    var sessionId: String?
    var project: String?
    /// Answering makes the agent do something other people see.
    var outward = false
    var idleDays: Double?
    /// A running session looks to be reviewing this PR, so Review moves to the menu.
    var reviewing = false

    /// How long the item has waited, when the file says.
    var ageHours: Double? {
        let hours: Double? = switch meta {
        case let .question(_, _, hours): hours
        case let .review(_, _, hours): hours
        case .pullRequest: idleDays.map { $0 * 24 }
        }
        return hours.flatMap { $0.isFinite ? max(0, $0) : nil }
    }

    var pullRequestAction: PullRequestAction? {
        if case let .pullRequest(_, reason) = meta { reason } else { nil }
    }

    func visiblePrimary(canStartSessions: Bool) -> Action? {
        primary.flatMap { canStartSessions || !$0.verb.startsSession ? $0 : nil }
    }

    func menuActions(canStartSessions: Bool) -> [Action] {
        more.filter { canStartSessions || !$0.verb.startsSession }
    }
}

extension DeskItem.Verb {
    func label(_ lang: LanguageManager) -> String {
        switch self {
        case .answer: lang.t("desk.verb.answer")
        case .merge: lang.t("desk.pr.merge")
        case .fix: lang.t("desk.verb.fix")
        case .review: lang.t("desk.review.start")
        case .open: lang.t("desk.verb.open")
        case .addressFeedback: lang.t("desk.menu.address")
        case .openOnGitHub: lang.t("desk.menu.openGitHub")
        case .openSession: lang.t("desk.menu.openSession")
        }
    }
}

/// One project in the rail: its name, how much of it needs you, and its PRs as one bar.
private struct DeskRailRow: View {
    let project: DeskBoard.ProjectRow?
    let title: String
    let count: Int
    let isSelected: Bool
    let lang: LanguageManager
    let action: () -> Void

    @State private var isHovering = false

    private var offset: CGFloat { IslandTextScale.offset }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12.5 + offset, weight: .medium))
                        .foregroundStyle(V6Palette.paper)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 12 + offset, weight: .semibold).monospacedDigit())
                            .foregroundStyle(IslandDesignPalette.Status.waitingForAnswer)
                    }
                }
                if let project {
                    bar(project)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                V6Palette.paper.opacity(isSelected ? 0.1 : (isHovering ? 0.05 : 0)),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(detail)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The bar's numbers, as its tooltip.
    private var detail: String {
        guard let project else { return "" }
        return DeskPanelView.joined([
            project.merged > 0 ? lang.t("desk.rail.merged", project.merged) : nil,
            project.otherOpen > 0 ? lang.t("desk.rail.open", project.otherOpen) : nil,
            project.needsYouPRs > 0 ? lang.t("desk.rail.needYou", project.needsYouPRs) : nil,
            project.running > 0 ? lang.t("desk.rail.running", project.running) : nil,
        ])
    }

    private func bar(_ project: DeskBoard.ProjectRow) -> some View {
        let parts: [(count: Int, color: Color)] = [
            (project.merged, IslandDesignPalette.Status.completed),
            (project.otherOpen, V6Palette.paper.opacity(0.3)),
            (project.needsYouPRs, IslandDesignPalette.Status.waitingForAnswer),
        ].filter { $0.count > 0 }
        let total = max(1, parts.reduce(0) { $0 + $1.count })
        return GeometryReader { geometry in
            let usable = max(0, geometry.size.width - CGFloat(max(0, parts.count - 1)))
            HStack(spacing: 1) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    part.color.frame(width: usable * CGFloat(part.count) / CGFloat(total))
                }
            }
        }
        .frame(height: 4)
        .background(V6Palette.paper.opacity(parts.isEmpty ? 0.1 : 0))
        .clipShape(Capsule())
    }
}

/// An agent's question: the text, how long it has waited, and its reply choices.
private struct DeskQuestionRow: View {
    let item: DeskItem
    let isExpanded: Bool
    let showsProject: Bool
    let lang: LanguageManager
    let onToggle: () -> Void
    let onReply: (String, String) -> Void
    let onOpen: (URL) -> Void

    @State private var isHovering = false

    private var offset: CGFloat { IslandTextScale.offset }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 13.5 + offset))
                    .foregroundStyle(V6Palette.paper)
                    .lineLimit(isExpanded ? nil : 1)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if isExpanded, item.outward || !metaLine.isEmpty { HStack(spacing: 6) {
                    if item.outward {
                        Text("↗ " + lang.t("desk.q.outward"))
                            .font(.system(size: 10.5 + offset, weight: .medium))
                            .foregroundStyle(V6Palette.paper.opacity(0.8))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(V6Palette.paper.opacity(0.09), in: Capsule())
                    }
                    Text(metaLine)
                        .font(.system(size: 11.5 + offset))
                        .foregroundStyle(V6Palette.paper.opacity(0.5))
                        .lineLimit(1)
                        .truncationMode(.tail)
                } }
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let hours = item.ageHours {
                Text(DeskPanelView.compactAge(hours: hours))
                    .font(.system(size: 11.5 + offset).monospacedDigit())
                    .foregroundStyle(hours >= DeskPanelView.longWaitHours
                        ? IslandDesignPalette.Status.waitingForAnswer
                        : V6Palette.paper.opacity(0.6))
                    .frame(width: 34 + offset * 3, alignment: .trailing)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            V6Palette.paper.opacity(isExpanded ? 0.07 : (isHovering ? 0.04 : 0)),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .padding(.horizontal, -10)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture(perform: onToggle)
    }

    private var metaLine: String {
        guard case let .question(project, session, _) = item.meta else { return "" }
        return DeskPanelView.joined([showsProject ? project : nil, session])
    }

    @ViewBuilder
    private var actions: some View {
        if let sessionId = item.sessionId, !item.choices.isEmpty {
            HStack(spacing: 10) {
                DeskChoiceButtons(choices: item.choices) { onReply($0, sessionId) }
                if !isExpanded, item.outward {
                    Text("↗")
                        .font(.system(size: 11.5 + offset, weight: .medium))
                        .foregroundStyle(V6Palette.paper.opacity(0.5))
                        .help(lang.t("desk.q.outward"))
                        .accessibilityLabel(lang.t("desk.q.outward"))
                }
                if isExpanded, let url = item.openURL {
                    link(lang.t("desk.menu.openSession"), url: url)
                }
            }
            .padding(.top, 5)
        } else if let primary = item.primary {
            Button { onOpen(primary.url) } label: {
                Text(primary.verb.label(lang))
                    .font(.system(size: 12 + offset, weight: .medium))
                    .foregroundStyle(V6Palette.paper)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4)
                    .background(V6Palette.paper.opacity(0.1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 5)
        }
    }

    private func link(_ title: String, url: URL) -> some View {
        Button { onOpen(url) } label: {
            Text(title)
                .font(.system(size: 11.5 + offset, weight: .medium))
                .foregroundStyle(V6Palette.paper.opacity(0.72))
                .underline()
                .lineLimit(1)
                .fixedSize()
        }
        .buttonStyle(.plain)
    }
}

/// A PR of yours or a review request: title, ref and reason, one verb.
private struct DeskActionRow: View {
    let item: DeskItem
    let twoLine: Bool
    let lang: LanguageManager
    let canStartSessions: Bool
    let onOpen: (URL) -> Void

    @State private var isHovering = false

    private var offset: CGFloat { IslandTextScale.offset }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 12.5 + offset))
                    .foregroundStyle(V6Palette.paper)
                    .lineLimit(twoLine ? 2 : 1)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                metaText
                    .font(.system(size: 11 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let primary = item.visiblePrimary(canStartSessions: canStartSessions) {
                Button { onOpen(primary.url) } label: {
                    Text(primary.verb.label(lang))
                        .font(.system(size: 12 + offset, weight: .medium))
                        .foregroundStyle(V6Palette.paper)
                        .frame(minWidth: 44 + offset * 4)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(V6Palette.paper.opacity(0.1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            } else if item.reviewing {
                Text(lang.t("desk.review.running"))
                    .font(.system(size: 11.5 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            V6Palette.paper.opacity(isHovering ? 0.05 : 0),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .padding(.horizontal, -8)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .help(item.title)
        .onTapGesture {
            if let url = item.openURL { onOpen(url) }
        }
        .contextMenu {
            ForEach(Array(item.menuActions(canStartSessions: canStartSessions).enumerated()), id: \.offset) { _, action in
                Button(action.verb.label(lang)) { onOpen(action.url) }
            }
        }
    }

    private var metaText: Text {
        let mono = Font.system(size: 11 + offset, design: .monospaced)
        switch item.meta {
        case let .pullRequest(ref, reason):
            return reason == .merge ? Text(ref).font(mono) : Text(ref).font(mono) + Text(" · " + reasonText(reason))
        case let .review(ref, author, hours):
            let rest = DeskPanelView.joined([author, hours.map { DeskPanelView.compactAge(hours: $0) }])
            return Text(ref).font(mono) + Text(rest.isEmpty ? "" : " · " + rest)
        case .question:
            return Text("")
        }
    }

    private func reasonText(_ reason: DeskItem.PullRequestAction) -> String {
        switch reason {
        case .merge: lang.t("desk.reason.merge")
        case .fixChecks: lang.t("desk.reason.fixChecks")
        case .resolveConflict: lang.t("desk.reason.conflict")
        case .addressReview: lang.t("desk.reason.address")
        case .requestReview: lang.t("desk.reason.requestReview")
        case .other: lang.t("desk.reason.other")
        }
    }
}

/// A session's own reply choices as buttons of equal weight. The first is the
/// session's suggestion and carries a sparkle.
struct DeskChoiceButtons: View {
    let choices: [String]
    let onPick: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                Button { onPick(choice) } label: {
                    HStack(spacing: 4) {
                        if index == 0, choices.count > 1 {
                            Image(systemName: "sparkle")
                                .font(.system(size: 9 + IslandTextScale.offset, weight: .semibold))
                                .foregroundStyle(V6Palette.paper.opacity(0.72))
                        }
                        Text(choice).lineLimit(1)
                    }
                    .font(.system(size: 12 + IslandTextScale.offset, weight: .medium))
                    .foregroundStyle(V6Palette.paper)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4)
                    .background(V6Palette.paper.opacity(0.1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Amber counts on the tab bar: what needs you, and drafts ready to promote.
struct DeskTabBadges: Equatable {
    var desk = 0
    var drafts = 0

    init() {}

    init(_ desk: DeskFile) {
        self.desk = DeskPanelView.needsYouItems(desk).count
        drafts = DeskDrafts.ready(desk).count
    }
}

/// Why `desk.json` did not load, or the producer's errors over the last good data.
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
