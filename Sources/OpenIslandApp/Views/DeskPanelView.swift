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
    static let groupQuestionCount = 4
    /// A wait this long turns its age amber.
    static let longWaitHours: Double = 48

    /// Three columns at the Double width, two at Wide, one list at Regular.
    enum Layout: Equatable {
        case columns, pair, stack

        init(width: CGFloat) {
            self = width >= 1000 ? .columns : (width >= 760 ? .pair : .stack)
        }
    }

    /// The three tabs this view draws from one `desk.json`.
    enum Mode: Equatable {
        case desk, reviews, pullRequests

        init(_ tab: IslandPanelTab) {
            self = switch tab {
            case .reviews: .reviews
            case .pullRequests: .pullRequests
            case .desk, .sessions, .week: .desk
            }
        }
    }

    var mode: Mode = .desk
    @State private var showsAllWaiting = false
    @State private var showsAllClosed = false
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
        switch mode {
        case .desk: deskBoard(board, desk: desk, now: now, layout: layout)
        case .reviews: reviewsBoard(board, desk: desk, now: now, layout: layout)
        case .pullRequests: pullRequestsBoard(board, desk: desk, now: now, layout: layout)
        }
    }

    private func deskBoard(_ board: DeskBoard, desk: DeskFile, now: Date, layout: Layout) -> some View {
        VStack(alignment: .leading, spacing: Self.stripGap) {
            strip(board, desk: desk, now: now)
            if layout == .stack || board.questions.isEmpty {
                scrolling {
                    VStack(alignment: .leading, spacing: 0) {
                        questionsHeading(board)
                        questionsCard(board, desk: desk, limit: showsAllQuestions ? nil : Self.stackedQuestionCount)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    questionsHeading(board)
                    HStack(alignment: .top, spacing: Self.columnGap) {
                        let columns = Self.questionColumns(board.questionGroups(), count: layout == .columns ? 3 : 2)
                        ForEach(Array(columns.enumerated()), id: \.offset) { _, groups in
                            scrolling {
                                DeskCard { questionGroupRows(groups, board: board) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Project groups dealt into columns in order, so each column holds about the same number of rows.
    static func questionColumns(_ groups: [DeskBoard.QuestionGroup], count: Int) -> [[DeskBoard.QuestionGroup]] {
        let weight: (DeskBoard.QuestionGroup) -> Int = { min($0.items.count, groupQuestionCount) + 1 }
        let target = Double(groups.reduce(0) { $0 + weight($1) }) / Double(max(1, count))
        var columns: [[DeskBoard.QuestionGroup]] = [[]]
        var filled = 0.0
        for group in groups {
            let size = Double(weight(group))
            if columns.count < count, !columns[columns.count - 1].isEmpty, filled + size / 2 > target {
                columns.append([])
                filled = 0
            }
            columns[columns.count - 1].append(group)
            filled += size
        }
        return columns.filter { !$0.isEmpty }
    }

    private func reviewsBoard(_ board: DeskBoard, desk: DeskFile, now: Date, layout: Layout) -> some View {
        let tracked = Self.trackedItems(desk, now: now)
        let mine = Self.yourMoveItems(board.reviews, tracked: tracked)
        let waiting = tracked.filter { $0.track?.group == .author }
        let closed = tracked.filter { $0.track?.group == .closed }
        let mineHeading = sectionHeading(lang.t("desk.reviews.yourMove"), detail: Self.joined([
            mine.isEmpty ? nil : "\(mine.count)",
            desk.reviewsMore > 0 ? lang.t("desk.footer.moreReviews", desk.reviewsMore) : nil,
        ]))
        let others = VStack(alignment: .leading, spacing: 0) {
            sectionHeading(lang.t("desk.reviews.author"), detail: waiting.isEmpty ? "" : "\(waiting.count)")
            cappedCard(waiting, shown: Self.shownWaiting, isOpen: $showsAllWaiting, empty: lang.t("desk.reviews.author.none"))
            sectionHeading(lang.t("desk.reviews.closed"), detail: closed.isEmpty ? "" : "\(closed.count)")
                .padding(.top, Self.sectionGap)
            cappedCard(closed, shown: Self.shownClosed, isOpen: $showsAllClosed, empty: lang.t("desk.reviews.closed.none"))
        }
        return Group {
            if layout == .stack {
                scrolling {
                    VStack(alignment: .leading, spacing: 0) {
                        mineHeading
                        reviewsCard(mine, empty: lang.t("desk.reviews.none"))
                        others.padding(.top, Self.sectionGap)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: Self.columnGap) {
                    column { mineHeading } rows: { reviewsCard(mine, empty: lang.t("desk.reviews.none")) }
                    scrolling { others }
                }
            }
        }
    }

    private func cappedCard(_ items: [DeskItem], shown: Int, isOpen: Binding<Bool>, empty: String) -> some View {
        DeskCard {
            if items.isEmpty {
                quiet(empty)
            }
            cardRows(isOpen.wrappedValue ? items : Array(items.prefix(shown)))
            if items.count > shown {
                Button { isOpen.wrappedValue.toggle() } label: {
                    Text(isOpen.wrappedValue ? lang.t("desk.reviews.fewer") : lang.t("desk.q.more", items.count - shown))
                        .font(.system(size: 12 + offset))
                        .foregroundStyle(V6Palette.paper.opacity(0.6))
                        .frame(maxWidth: .infinity, minHeight: Self.groupMoreHeight, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// A review whose last pass still matches the PR: what is left is to post it.
    static func isReviewed(_ item: DeskItem) -> Bool {
        item.result != nil && item.result?.stale != true && !item.reviewing
    }

    private func pullRequestsBoard(_ board: DeskBoard, desk: DeskFile, now: Date, layout: Layout) -> some View {
        let mine = scrolling {
            VStack(alignment: .leading, spacing: 0) {
                pullRequestsHeading(board, desk: desk)
                pullRequestsCard(board, desk: desk)
                inReviewHeading(desk).padding(.top, Self.sectionGap)
                inReviewCard(desk, project: board.filter)
                freshness(desk, now: now)
            }
        }
        let drafts = DeskDraftsView(store: store, lang: lang, sideInset: 0, onOpen: onOpen)
        return Group {
            if layout == .stack {
                VStack(alignment: .leading, spacing: Self.sectionGap) {
                    mine
                    drafts
                }
            } else {
                HStack(alignment: .top, spacing: Self.columnGap) {
                    mine
                    drafts
                }
            }
        }
    }

    private func column<Heading: View, Rows: View>(
        @ViewBuilder heading: () -> Heading,
        @ViewBuilder rows: () -> Rows
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading()
            scrolling { rows() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func scrolling<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.vertical) {
            content().padding(.bottom, Self.fadeHeight)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .mask(Self.bottomFade)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    static let stripGap: CGFloat = 16
    static let sectionGap: CGFloat = 16
    static var stripHeight: CGFloat { 54 + IslandTextScale.lineGrowth }
    static var mergedWidth: CGFloat { 210 + IslandTextScale.offset * 8 }
    static var headingHeight: CGFloat { 30 + IslandTextScale.lineGrowth }
    static let columnGap: CGFloat = 16
    static let fadeHeight: CGFloat = 22
    /// Fades the last rows of a scrolling column so a cut-off row reads as "more below".
    static var bottomFade: some View {
        VStack(spacing: 0) {
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: fadeHeight)
        }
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

    // MARK: - Projects strip

    private func strip(_ board: DeskBoard, desk: DeskFile, now: Date) -> some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    DeskProjectCell(
                        project: nil,
                        title: lang.t("desk.rail.all"),
                        detail: lang.t("desk.rail.projects", board.projects.count),
                        count: board.total - board.reviews.count,
                        isSelected: board.filter == nil,
                        help: ""
                    ) { filter = nil }
                    ForEach(board.projects) { row in
                        DeskProjectCell(
                            project: row,
                            title: row.name,
                            detail: "",
                            count: row.needs,
                            isSelected: board.filter == row.name,
                            help: projectDetail(row)
                        ) { filter = board.filter == row.name ? nil : row.name }
                    }
                }
                .padding(.trailing, 24)
            }
            .scrollIndicators(.hidden)
            .mask(
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 24)
                }
            )
            mergedThisWeek(desk, now: now)
        }
        .frame(height: Self.stripHeight)
    }

    /// A project's numbers, as its cell's tooltip.
    private func projectDetail(_ project: DeskBoard.ProjectRow) -> String {
        Self.joined([
            project.merged > 0 ? lang.t("desk.rail.merged", project.merged) : nil,
            project.otherOpen > 0 ? lang.t("desk.rail.open", project.otherOpen) : nil,
            project.needsYouPRs > 0 ? lang.t("desk.rail.needYou", project.needsYouPRs) : nil,
            project.running > 0 ? lang.t("desk.rail.running", project.running) : nil,
        ])
    }

    private func mergedThisWeek(_ desk: DeskFile, now: Date) -> some View {
        let counts = DeskWeek.counts(desk.merged, now: now)
        let total = counts.reduce(0, +)
        let top = max(counts.max() ?? 0, 1)
        let barHeight = Self.stripHeight - 24
        return Button { onShowTab(.week) } label: {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(lang.t("desk.rail.mergedWeek"))
                        .font(.system(size: 11 + offset))
                        .foregroundStyle(V6Palette.paper.opacity(0.6))
                        .lineLimit(1)
                    Text("\(total)")
                        .font(.system(size: 18 + offset, weight: .semibold).monospacedDigit())
                        .foregroundStyle(total > 0 ? green : V6Palette.paper.opacity(0.6))
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(counts.enumerated()), id: \.offset) { _, count in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(count > 0 ? green.opacity(0.8) : V6Palette.paper.opacity(0.16))
                            .frame(width: 7, height: count > 0 ? max(5, barHeight * CGFloat(count) / CGFloat(top)) : 2)
                    }
                }
                .frame(height: barHeight, alignment: .bottom)
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(width: Self.mergedWidth, height: Self.stripHeight)
            .background(V6Palette.paper.opacity(0.055), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(lang.t("desk.rail.mergedWeek.a11y", total))
    }

    // MARK: - Questions

    @ViewBuilder
    private func questionsCard(_ board: DeskBoard, desk: DeskFile, limit: Int? = nil) -> some View {
        DeskCard {
            questionRows(board, desk: desk, limit: limit)
            if let limit, board.questions.count > limit || showsAllQuestions {
                Rectangle().fill(V6Palette.paper.opacity(0.06)).frame(height: 1)
                Button { showsAllQuestions.toggle() } label: {
                    Text(showsAllQuestions ? lang.t("desk.showFewer") : lang.t("desk.showAll", board.questions.count))
                        .font(.system(size: 12 + offset, weight: .medium))
                        .foregroundStyle(V6Palette.paper.opacity(0.72))
                        .frame(height: 30 + IslandTextScale.lineGrowth)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func questionsHeading(_ board: DeskBoard) -> some View {
        ViewThatFits(in: .horizontal) {
            questionsHeadingRow(board, shortSort: false)
            questionsHeadingRow(board, shortSort: true)
        }
        .frame(height: Self.headingHeight)
    }

    private func questionsHeadingRow(_ board: DeskBoard, shortSort: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            columnTitle(lang.t("desk.q.title"), count: board.questions.count)
            if let name = board.filter {
                filterChip(name)
            }
            Spacer(minLength: 8)
            if board.questions.count > 1 {
                sortMenu(short: shortSort)
            }
        }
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
            questionGroupRows(board.questionGroups(limit: limit), board: board)
        }
    }

    private func questionGroupRows(_ groups: [DeskBoard.QuestionGroup], board: DeskBoard) -> some View {
        let grouped = Self.groupsQuestions(board, sort: sort)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(groups) { group in
                Group {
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
                    quietButton(lang.t("desk.caughtUp.promote")) { onShowTab(.pullRequests) }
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

    private func sectionHeading(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            columnTitle(title, count: 0)
            Text(detail)
                .font(.system(size: 11.5 + offset))
                .foregroundStyle(V6Palette.paper.opacity(0.6))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .frame(height: Self.headingHeight)
    }

    private func reviewsCard(_ items: [DeskItem], empty: String) -> some View {
        DeskCard {
            if items.isEmpty {
                quiet(empty)
            }
            cardRows(items)
        }
    }

    private func pullRequestsHeading(_ board: DeskBoard, desk: DeskFile) -> some View {
        sectionHeading(lang.t("desk.prs.needsYou"), detail: board.pullRequestCount > 0 ? "\(board.pullRequestCount)" : "")
    }

    private func pullRequestsCard(_ board: DeskBoard, desk: DeskFile) -> some View {
        let items = board.merge + board.fix + board.other + Self.draftItems(desk, project: board.filter)
        return DeskCard {
            if items.isEmpty {
                quiet(lang.t("desk.prs.none"))
            }
            cardRows(items)
        }
    }

    private func inReviewHeading(_ desk: DeskFile) -> some View {
        sectionHeading(lang.t("desk.prs.inReview"), detail: lang.t("desk.prs.inReview.detail"))
    }

    private func inReviewCard(_ desk: DeskFile, project: String?) -> some View {
        let items = Self.inReviewItems(desk, project: project)
        return DeskCard {
            if items.isEmpty {
                quiet(lang.t("desk.prs.inReview.none"))
            }
            cardRows(items)
        }
    }

    private func cardRows(_ items: [DeskItem]) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            if index > 0 {
                Rectangle().fill(V6Palette.paper.opacity(0.06)).frame(height: 1)
            }
            DeskCardRow(item: item, lang: lang, canStartSessions: Self.canStartClaudeSessions, onOpen: onOpen, onReply: onReply)
        }
    }

    /// When the file was written, and whether it is being rewritten or has gone stale.
    private func freshness(_ desk: DeskFile, now: Date) -> some View {
        HStack(spacing: 6) {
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
        .frame(height: Self.freshnessHeight)
        .padding(.leading, 2)
    }

    static var freshnessHeight: CGFloat { 26 + IslandTextScale.lineGrowth }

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
            let session = review.running == true ? nil : review.session
            let stale = review.review?.stale == true
            return DeskItem(
                id: "review-\(review.url)",
                kind: .review,
                title: review.title,
                meta: .review(ref: review.ref, author: review.author, hours: review.age.map { $0 * 24 }),
                primary: review.running == true || review.notReady != nil ? nil
                    : reviewSessionURL(for: review).map { .init(verb: stale || review.again == true ? .rereview : .review, url: $0) },
                more: (review.running == true || review.notReady != nil ? reviewSessionURL(for: review).map { [DeskItem.Action(verb: .review, url: $0)] } ?? [] : [])
                    + (URL(string: review.url).map { [.init(verb: .openOnGitHub, url: $0)] } ?? []),
                openURL: URL(string: review.url),
                choices: session?.sessionId == nil ? [] : Array(replyChoices(session?.choices).prefix(1)),
                sessionId: session?.sessionId,
                reviewing: review.running == true,
                author: review.author,
                result: review.review,
                track: review.notReady.map { .notReady($0) } ?? (review.again == true ? .rereview(requested: true) : .requested)
            )
        }
        return items
    }

    /// PRs you already reviewed, most recently reviewed or closed first.
    static func trackedItems(_ desk: DeskFile, now: Date = .now) -> [DeskItem] {
        let requested = Set(desk.reviews.map(\.url))
        return desk.tracked
            .filter { !requested.contains($0.url) }
            .sorted { ($0.closedAt ?? $0.at ?? "") > ($1.closedAt ?? $1.at ?? "") }
            .compactMap { review in
                guard let track = DeskItem.Track(review) else { return nil }
                let since = (review.closedAt ?? review.at).flatMap(DeskFile.parseTimestamp)
                let again = track == .pending ? nil : reviewSessionURL(prURL: review.url).map { DeskItem.Action(verb: .rereview, url: $0) }
                let github = URL(string: review.url).map { DeskItem.Action(verb: .openOnGitHub, url: $0) }
                let isYours = track.group == .yourMove
                return DeskItem(
                    id: "tracked-\(review.url)",
                    kind: .review,
                    title: review.title,
                    meta: .review(ref: review.ref, author: review.author, hours: since.map { max(0, now.timeIntervalSince($0) / 3600) }),
                    primary: isYours ? (again ?? github) : nil,
                    more: (isYours ? [] : [again].compactMap { $0 }) + [github].compactMap { $0 },
                    openURL: URL(string: review.url),
                    author: review.author,
                    track: track
                )
            }
    }

    /// The left column of the Reviews tab: what is left to post, then answers and re-reviews, then new requests.
    static func yourMoveItems(_ requested: [DeskItem], tracked: [DeskItem]) -> [DeskItem] {
        func rank(_ item: DeskItem) -> Int {
            if isReviewed(item) { return 0 }
            switch item.track {
            case .replied: return 1
            case .rereview, .pending: return 2
            case .notReady: return 4
            default: return 3
            }
        }
        return (requested + tracked.filter { $0.track?.group == .yourMove }).enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    static let shownWaiting = 8
    static let shownClosed = 5

    /// Recently touched drafts no review pass has seen. Every other draft is in the drafts half of the tab.
    static func draftItems(_ desk: DeskFile, project: String? = nil) -> [DeskItem] {
        desk.myPrs
            .filter { $0.stage == "draft" && (project == nil || $0.project == project) }
            .filter { $0.promote != true && $0.review == nil && ($0.idle ?? .infinity) <= unreviewedDraftDays }
            .sorted { ($0.idle ?? 0) < ($1.idle ?? 0) }
            .prefix(unreviewedDraftCount)
            .map { pr in
                ownItem(pr, .unreviewedDraft, reviewSessionURL(prURL: pr.url).map { .init(verb: .review, url: $0) })
            }
    }

    /// Your PRs that wait on reviewers, longest idle first.
    static func inReviewItems(_ desk: DeskFile, project: String? = nil) -> [DeskItem] {
        desk.myPrs
            .filter { $0.stage == "waiting" && (project == nil || $0.project == project) }
            .sorted { ($0.idle ?? 0) > ($1.idle ?? 0) }
            .map { ownItem($0, .inReview, nil) }
    }

    private static func ownItem(_ pr: DeskFile.MyPullRequest, _ reason: DeskItem.PullRequestAction, _ action: DeskItem.Action?) -> DeskItem {
        DeskItem(
            id: "own-\(pr.url)",
            kind: .pullRequest,
            title: pr.title,
            meta: .pullRequest(ref: pr.ref, reason: reason),
            primary: action,
            more: URL(string: pr.url).map { [.init(verb: .openOnGitHub, url: $0)] } ?? [],
            openURL: URL(string: pr.url),
            project: pr.project,
            idleDays: pr.idle
        )
    }

    static let unreviewedDraftDays: Double = 2
    static let unreviewedDraftCount = 3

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
        case .addressReview: addressSessionURL(prURL: url).map { .init(verb: .addressFeedback, url: $0) }
        case .requestReview, .unreviewedDraft, .inReview, .other: URL(string: url).map { .init(verb: .open, url: $0) }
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
        reviewSessionURL(prURL: review.url)
    }

    static func reviewSessionURL(prURL: String) -> URL? {
        gitHubPullRequestURL(prURL).flatMap { claudeSessionURL(prompt: "/pr-review \($0)") }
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
    static func estimatedHeight(for result: DeskLoadResult, producerError: String?, width: CGFloat, mode: Mode = .desk) -> CGFloat {
        let line = IslandTextScale.lineGrowth
        guard case let .loaded(desk) = result else {
            let noticeHeight: CGFloat = if case .unreadable = result { 120 } else { 60 }
            return noticeHeight + (producerError == nil ? 0 : 50)
        }
        let errorCount = desk.errors.count + (producerError == nil ? 0 : 1)
        let errors = errorsHeight(errorCount)
        let board = DeskBoard(desk)
        let layout = Layout(width: width)
        let empty = 30 + line
        func cardHeight(_ items: [DeskItem]) -> CGFloat {
            8 + (items.isEmpty ? empty : items.reduce(0) { $0 + DeskCardRow.rowHeight(for: $1) })
        }

        switch mode {
        case .desk:
            let row: (DeskItem) -> CGFloat = { item in
                17 + 17 + 2 * line + (item.choices.isEmpty && item.primary == nil ? 0 : 32 + line) + 1
            }
            func groupsHeight(_ groups: [DeskBoard.QuestionGroup]) -> CGFloat {
                groups.reduce(8) { total, group in
                    total + groupHeadingHeight + 6
                        + group.items.prefix(groupQuestionCount).reduce(0) { $0 + row($1) }
                        + (group.items.count > groupQuestionCount ? groupMoreHeight : 0)
                }
            }
            var questions = headingHeight
            if board.total == 0 {
                questions += 150 + 2 * line
            } else if board.questions.isEmpty {
                questions += empty + 8
            } else if layout == .stack {
                questions += groupsHeight(board.questionGroups(limit: stackedQuestionCount))
                if board.questions.count > stackedQuestionCount { questions += 31 + line }
            } else {
                let columns = questionColumns(board.questionGroups(), count: layout == .columns ? 3 : 2)
                questions += columns.map(groupsHeight).max() ?? 0
            }
            let top = stripHeight + stripGap
            return errors + 18 + top + min(questions + fadeHeight, boardMaxHeight - top)
        case .reviews:
            let tracked = trackedItems(desk)
            let mine = headingHeight + cardHeight(yourMoveItems(board.reviews, tracked: tracked))
            let waiting = tracked.filter { $0.track?.group == .author }
            let closed = tracked.filter { $0.track?.group == .closed }
            let others = headingHeight + cardHeight(Array(waiting.prefix(shownWaiting))) + (waiting.count > shownWaiting ? groupMoreHeight : 0)
                + sectionGap + headingHeight + cardHeight(Array(closed.prefix(shownClosed))) + (closed.count > shownClosed ? groupMoreHeight : 0)
            let body = layout == .stack ? mine + sectionGap + others : max(mine, others)
            return errors + 18 + min(body + fadeHeight, boardMaxHeight)
        case .pullRequests:
            let needs = board.merge + board.fix + board.other + draftItems(desk)
            let mine = headingHeight + cardHeight(needs) + sectionGap + headingHeight + cardHeight(inReviewItems(desk))
                + freshnessHeight + fadeHeight
            let drafts = DeskDraftsView.estimatedHeight(for: result, width: layout == .stack ? width : width / 2)
            let body = layout == .stack ? mine + sectionGap + drafts : max(mine, drafts)
            return errors + 18 + min(body, boardMaxHeight)
        }
    }
}

struct DeskItem: Identifiable, Equatable {
    enum Kind: Equatable { case question, pullRequest, review }

    enum Verb: Equatable {
        case answer, merge, fix, review, rereview, open, addressFeedback, openOnGitHub, openSession

        /// Starts a new Claude Code session, so it needs a `claude://` handler.
        var startsSession: Bool {
            switch self {
            case .merge, .fix, .review, .rereview, .addressFeedback: true
            case .answer, .open, .openOnGitHub, .openSession: false
            }
        }
    }

    enum PullRequestAction: Equatable {
        case merge, fixChecks, resolveConflict, addressReview, requestReview, unreviewedDraft, inReview, other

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
            case .requestReview, .unreviewedDraft, .inReview, .other: 2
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
    var author: String?
    /// The last review pass on the PR, for a review request.
    var result: DeskFile.ReviewResult?
    /// Where a review stands, on the Reviews tab.
    var track: Track?

    enum Track: Equatable {
        case requested
        case notReady(String)
        case rereview(requested: Bool)
        case replied(Int)
        case pending
        case changesRequested, commented
        case approved(blocker: String?)
        case merged, closed

        init?(_ review: DeskFile.TrackedReview) {
            switch review.status {
            case "rereview": self = .rereview(requested: review.why == "requested")
            case "replied": self = .replied(review.replies ?? 1)
            case "pending": self = .pending
            case "changes_requested": self = .changesRequested
            case "commented": self = .commented
            case "approved": self = .approved(blocker: review.blocker)
            case "merged": self = .merged
            case "closed": self = .closed
            default: return nil
            }
        }

        enum Group: Equatable { case yourMove, author, closed }

        var group: Group {
            switch self {
            case .requested, .notReady, .rereview, .replied, .pending: .yourMove
            case .changesRequested, .commented, .approved: .author
            case .merged, .closed: .closed
            }
        }
    }

    /// The verb that ends the row; it is the one drawn filled.
    var primaryFinishes: Bool {
        primary?.verb == .merge
    }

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
        case .rereview: lang.t("desk.review.again")
        case .open: lang.t("desk.verb.open")
        case .addressFeedback: lang.t("desk.menu.address")
        case .openOnGitHub: lang.t("desk.menu.openGitHub")
        case .openSession: lang.t("desk.menu.openSession")
        }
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

/// A session's own reply choices as pills. The first is the session's suggestion and is filled.
struct DeskChoiceButtons: View {
    let choices: [String]
    let onPick: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                DeskPill(title: choice, filled: index == 0) { onPick(choice) }
            }
        }
    }
}

/// Amber counts on the tab bar: questions, review requests, and your PRs that need you.
struct DeskTabBadges: Equatable {
    var desk = 0
    var reviews = 0
    var pullRequests = 0

    init() {}

    init(_ desk: DeskFile) {
        self.desk = desk.questions.count
        reviews = desk.reviews.filter { $0.notReady == nil }.count
            + desk.tracked.filter { DeskItem.Track($0)?.group == .yourMove }.count
        pullRequests = desk.prs.count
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
