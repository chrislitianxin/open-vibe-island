import AppKit
import OpenIslandCore
import SwiftUI

/// The Week tab: five charts under one sentence. Shipped per day against last
/// week, where the open PRs sit, how long questions have waited, what waits
/// against what shipped per project, and when each project shipped.
struct DeskWeekView: View {
    static let maxHeight: CGFloat = 700
    static let shownProjects = 8

    var store: DeskStore
    var lang: LanguageManager
    var sideInset: CGFloat
    var onOpen: (URL) -> Void

    struct Cell: Equatable {
        var lane: String
        /// nil picks the lane's whole week.
        var day: Int?
    }

    @State private var picked: Cell?
    @State private var copied = false

    private var offset: CGFloat { IslandTextScale.offset }
    private var green: Color { IslandDesignPalette.Status.completed }
    private var amber: Color { IslandDesignPalette.Status.waitingForAnswer }
    private var quietText: Color { V6Palette.paper.opacity(0.6) }

    var body: some View {
        GeometryReader { geometry in
            if case let .loaded(desk) = store.result {
                TimelineView(.periodic(from: .now, by: 300)) { context in
                    VStack(alignment: .leading, spacing: 0) {
                        DeskTabNotice(store: store, desk: desk, lang: lang, sideInset: sideInset)
                        content(desk, now: context.date, wide: geometry.size.width >= 1000)
                            .padding(.horizontal, sideInset)
                            .padding(.top, 8)
                            .padding(.bottom, 10)
                    }
                }
            } else {
                DeskTabNotice(store: store, desk: nil, lang: lang, sideInset: sideInset)
            }
        }
    }

    @ViewBuilder
    private func content(_ desk: DeskFile, now: Date, wide: Bool) -> some View {
        let board = DeskBoard(desk, now: now)
        let lanes = Self.lanes(desk, now: now)
        let days = DeskWeek.days(now: now)
        let counts = DeskWeek.counts(desk.merged, now: now)
        let total = counts.reduce(0, +)
        VStack(alignment: .leading, spacing: Self.gap) {
            headline(board, lanes: lanes, total: total)
            if wide {
                HStack(alignment: .top, spacing: Self.gap) {
                    shippedCard(counts, previous: DeskWeek.previousCounts(desk.merged, now: now), days: days)
                        .frame(maxWidth: .infinity)
                    pipelineCard(DeskWeek.Pipeline(desk)).frame(maxWidth: .infinity)
                    ageCard(board).frame(maxWidth: .infinity)
                }
                .frame(height: Self.topHeight)
                HStack(alignment: .top, spacing: Self.gap) {
                    balanceCard(board).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    heatCard(lanes, days: days).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: Self.gap) {
                        shippedCard(counts, previous: DeskWeek.previousCounts(desk.merged, now: now), days: days)
                            .frame(height: Self.topHeight)
                        pipelineCard(DeskWeek.Pipeline(desk)).frame(height: Self.topHeight)
                        ageCard(board).frame(height: Self.topHeight)
                        balanceCard(board)
                        heatCard(lanes, days: days)
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    static let gap: CGFloat = 10
    static var topHeight: CGFloat { 180 + 3 * IslandTextScale.lineGrowth }
    static var headlineHeight: CGFloat { 30 + IslandTextScale.lineGrowth }
    static var rowHeight: CGFloat { 22 + IslandTextScale.lineGrowth }
    static var listRowHeight: CGFloat { 38 + 2 * IslandTextScale.lineGrowth }
    static let listRows: CGFloat = 3

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(V6Palette.paper.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13 + offset, weight: .semibold))
            .foregroundStyle(V6Palette.paper)
            .lineLimit(1)
    }

    private func caption(_ text: String, color: Color? = nil) -> some View {
        Text(text)
            .font(.system(size: 11 + offset))
            .foregroundStyle(color ?? quietText)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    // MARK: - Headline

    private func headline(_ board: DeskBoard, lanes: [DeskWeek.Lane], total: Int) -> some View {
        let shippedProjects = lanes.filter { $0.count > 0 && $0.name != nil }.count
        return HStack(spacing: 12) {
            Text(Self.headlineText(.init(shipped: total, projects: shippedProjects, waiting: board.total), lang: lang))
                .font(.system(size: 15 + offset, weight: .semibold))
                .foregroundStyle(V6Palette.paper)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            if total > 0 {
                DeskPill(title: lang.t(copied ? "week.copied" : "week.copy")) {
                    let text = DeskWeek.standupText(lanes, unassigned: lang.t("week.noProject"))
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                }
            }
        }
        .frame(height: Self.headlineHeight)
    }

    static func headlineText(_ headline: DeskWeek.Headline, lang: LanguageManager) -> String {
        switch headline {
        case let .bottleneck(waiting, shipped): lang.t("week.headline.bottleneck", waiting, shipped)
        case let .shipped(shipped, projects, waiting): lang.t("week.headline.shipped", shipped, projects, waiting)
        case let .quiet(waiting): lang.t("week.headline.quiet", waiting)
        }
    }

    // MARK: - Shipped per day

    private func shippedCard(_ counts: [Int], previous: [Int]?, days: [DeskWeek.Day]) -> some View {
        let total = counts.reduce(0, +)
        let top = max(counts.max() ?? 0, previous?.max() ?? 0, 1)
        return card {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                title(lang.t("week.shipped"))
                Spacer(minLength: 4)
                if previous != nil {
                    HStack(spacing: 4) {
                        Rectangle().fill(V6Palette.paper.opacity(0.7)).frame(width: 12, height: 1.5)
                        caption(lang.t("week.lastWeek"))
                    }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(total)")
                    .font(.system(size: 26 + offset, weight: .semibold).monospacedDigit())
                    .foregroundStyle(total > 0 ? green : quietText)
                if let previous {
                    caption(Self.trendText(total - previous.reduce(0, +), lang: lang))
                }
            }
            Spacer(minLength: 6)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(counts.enumerated()), id: \.offset) { index, count in
                    column(
                        count: count,
                        marker: previous?[index],
                        top: top,
                        label: Self.dayLabel(days[index].start, narrow: true),
                        color: green.opacity(0.85),
                        strong: days[index].isToday
                    )
                }
            }
        }
    }

    static func trendText(_ change: Int, lang: LanguageManager) -> String {
        if change > 0 { return lang.t("week.trend.up", change) }
        if change < 0 { return lang.t("week.trend.down", -change) }
        return lang.t("week.trend.same")
    }

    /// One bar with its count above and its label below; `marker` is a line at last week's height.
    private func column(count: Int, marker: Int?, top: Int, label: String, color: Color, strong: Bool = false, tint: Color? = nil) -> some View {
        let height = Self.barHeight
        return VStack(spacing: 3) {
            Text("\(count)")
                .font(.system(size: 11 + offset).monospacedDigit())
                .foregroundStyle(count > 0 ? (tint ?? V6Palette.paper.opacity(0.9)) : V6Palette.paper.opacity(0.35))
            ZStack(alignment: .bottom) {
                Color.clear
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(count > 0 ? color : V6Palette.paper.opacity(0.12))
                    .frame(height: count > 0 ? max(4, height * CGFloat(count) / CGFloat(top)) : 2)
                if let marker {
                    Rectangle()
                        .fill(V6Palette.paper.opacity(0.7))
                        .frame(height: 1.5)
                        .padding(.horizontal, -3)
                        .offset(y: -height * CGFloat(marker) / CGFloat(top))
                }
            }
            .frame(height: height)
            Text(label)
                .font(.system(size: 11 + offset, weight: strong ? .semibold : .regular))
                .foregroundStyle(strong ? V6Palette.paper : quietText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    static let barHeight: CGFloat = 64

    // MARK: - Pipeline

    private func pipelineCard(_ pipeline: DeskWeek.Pipeline) -> some View {
        card {
            title(lang.t("week.pipeline"))
            caption(lang.t("week.pipeline.detail"))
            Spacer(minLength: 4)
            stage(pipeline.drafts, top: pipeline.top, label: lang.t("week.pipeline.drafts", pipeline.stale), color: V6Palette.paper.opacity(0.35))
            stage(pipeline.inReview, top: pipeline.top, label: lang.t("week.pipeline.inReview"), color: IslandDesignPalette.Status.running)
            stage(pipeline.blocked, top: pipeline.top, label: lang.t("week.pipeline.blocked"), color: amber)
            stage(pipeline.ready, top: pipeline.top, label: lang.t("week.pipeline.ready"), color: green)
        }
    }

    private func stage(_ count: Int, top: Int, label: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Text("\(count)")
                .font(.system(size: 12.5 + offset, weight: .semibold).monospacedDigit())
                .foregroundStyle(count > 0 ? V6Palette.paper : quietText)
                .frame(width: 28 + offset * 2, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                GeometryReader { geometry in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(count > 0 ? color : V6Palette.paper.opacity(0.12))
                        .frame(width: count > 0 ? max(5, geometry.size.width * CGFloat(count) / CGFloat(top)) : 3)
                }
                .frame(height: 8)
                caption(label)
            }
        }
        .frame(height: Self.rowHeight + 6)
    }

    // MARK: - Waiting by age

    private func ageCard(_ board: DeskBoard) -> some View {
        let buckets = DeskWeek.ageBuckets(board.questions.compactMap(\.ageHours))
        let top = max(buckets.max() ?? 0, 1)
        let old = buckets[DeskWeek.oldBucket...].reduce(0, +)
        return card {
            title(lang.t("week.age.title"))
            caption(lang.t("week.age.detail", board.questions.count))
            Spacer(minLength: 6)
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(buckets.enumerated()), id: \.offset) { index, count in
                    let isOld = index >= DeskWeek.oldBucket
                    column(
                        count: count,
                        marker: nil,
                        top: top,
                        label: lang.t("week.age.bucket\(index)"),
                        color: isOld ? amber.opacity(0.9) : V6Palette.paper.opacity(0.35),
                        tint: isOld ? amber : nil
                    )
                }
            }
            caption(old > 0 ? lang.t("week.age.old", old) : lang.t("week.age.fresh"), color: old > 0 ? amber : nil)
                .padding(.top, 4)
        }
    }

    // MARK: - Waiting against shipped

    static func balanceRows(_ board: DeskBoard) -> [DeskBoard.ProjectRow] {
        Array(board.projects.filter { $0.merged + $0.needs > 0 }
            .sorted { ($0.merged, $0.needs) > ($1.merged, $1.needs) }
            .prefix(shownProjects))
    }

    private func balanceCard(_ board: DeskBoard) -> some View {
        let rows = Self.balanceRows(board)
        let top = max(rows.map { max($0.merged, $0.needs) }.max() ?? 0, 1)
        return card {
            HStack {
                title(lang.t("week.balance.waiting"))
                Spacer()
                title(lang.t("week.shipped"))
            }
            .padding(.bottom, 6)
            if rows.isEmpty {
                caption(lang.t("week.balance.none"))
            }
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    side(row.needs, top: top, color: amber, leading: false)
                    Text(row.name)
                        .font(.system(size: 12 + offset, weight: .medium))
                        .foregroundStyle(row.merged == 0 && row.needs > 0 ? amber : V6Palette.paper)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: Self.nameWidth + offset * 6)
                        .help(row.merged == 0 && row.needs > 0 ? lang.t("week.balance.stalled") : row.name)
                    side(row.merged, top: top, color: green.opacity(0.85), leading: true)
                }
                .frame(height: Self.rowHeight)
            }
        }
    }

    private func side(_ count: Int, top: Int, color: Color, leading: Bool) -> some View {
        let number = Text("\(count)")
            .font(.system(size: 11 + offset).monospacedDigit())
            .foregroundStyle(count > 0 ? V6Palette.paper.opacity(0.8) : V6Palette.paper.opacity(0.35))
            .frame(width: 20 + offset * 2, alignment: leading ? .leading : .trailing)
        let bar = GeometryReader { geometry in
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color)
                .frame(width: count > 0 ? max(4, geometry.size.width * CGFloat(count) / CGFloat(top)) : 0)
                .frame(maxWidth: .infinity, alignment: leading ? .leading : .trailing)
        }
        .frame(height: 10)
        return HStack(spacing: 6) {
            if leading { bar; number } else { number; bar }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Heatmap

    private func heatCard(_ lanes: [DeskWeek.Lane], days: [DeskWeek.Day]) -> some View {
        let shown = Array(lanes.prefix(Self.shownProjects))
        let top = max(shown.flatMap { $0.days.map(\.count) }.max() ?? 0, 1)
        let active = picked.flatMap { cell in shown.contains { $0.id == cell.lane } ? cell : nil }
        return card {
            title(lang.t("week.heat.title")).padding(.bottom, 6)
            HStack(spacing: 4) {
                Color.clear.frame(width: Self.nameWidth + offset * 6, height: 1)
                ForEach(days) { day in
                    Text(Self.dayLabel(day.start, narrow: true))
                        .font(.system(size: 11 + offset, weight: day.isToday ? .semibold : .regular))
                        .foregroundStyle(day.isToday ? V6Palette.paper : quietText)
                        .frame(maxWidth: .infinity)
                }
                Color.clear.frame(width: 24, height: 1)
            }
            ForEach(shown) { lane in
                HStack(spacing: 4) {
                    Button { picked = active == Cell(lane: lane.id, day: nil) ? nil : Cell(lane: lane.id, day: nil) } label: {
                        Text(lane.name ?? lang.t("week.noProject"))
                            .font(.system(size: 12 + offset, weight: .medium))
                            .foregroundStyle(V6Palette.paper.opacity(lane.count > 0 ? 1 : 0.6))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(width: Self.nameWidth + offset * 6, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    ForEach(Array(lane.days.enumerated()), id: \.offset) { index, merged in
                        let cell = Cell(lane: lane.id, day: index)
                        let isPicked = active == cell || active == Cell(lane: lane.id, day: nil)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(merged.isEmpty ? V6Palette.paper.opacity(0.06) : green.opacity(0.25 + 0.7 * Double(merged.count) / Double(top)))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(V6Palette.paper.opacity(isPicked && !merged.isEmpty ? 0.9 : 0), lineWidth: 1.5)
                            )
                            .frame(maxWidth: .infinity)
                            .frame(height: Self.rowHeight - 5)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if !merged.isEmpty { picked = active == cell ? nil : cell }
                            }
                            .help(merged.map(\.title).joined(separator: "\n"))
                            .accessibilityLabel("\(lane.name ?? lang.t("week.noProject")), \(Self.dayLabel(days[index].start)): \(merged.count)")
                    }
                    Text("\(lane.count)")
                        .font(.system(size: 11 + offset).monospacedDigit())
                        .foregroundStyle(quietText)
                        .frame(width: 24, alignment: .trailing)
                }
                .frame(height: Self.rowHeight)
            }
            shippedList(shown, days: days, cell: active)
        }
    }

    static func shipped(_ lanes: [DeskWeek.Lane], cell: Cell?) -> [(pr: DeskFile.MergedPullRequest, project: String?, day: Int)] {
        lanes.filter { cell == nil || $0.id == cell?.lane }
            .flatMap { lane in
                lane.days.enumerated()
                    .filter { cell?.day == nil || $0.offset == cell?.day }
                    .flatMap { day in day.element.map { (pr: $0, project: lane.name, day: day.offset) } }
            }
            .sorted { ($0.pr.mergedAt ?? "") > ($1.pr.mergedAt ?? "") }
    }

    private func shippedList(_ lanes: [DeskWeek.Lane], days: [DeskWeek.Day], cell: Cell?) -> some View {
        let rows = Self.shipped(lanes, cell: cell)
        let lane = cell.flatMap { cell in lanes.first { $0.id == cell.lane } }
        let heading = cell == nil
            ? lang.t("week.heat.latest")
            : DeskPanelView.joined([lane?.name ?? lang.t("week.noProject"), cell?.day.map { Self.dayLabel(days[$0].start) }, "\(rows.count)"])
        return VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(V6Palette.paper.opacity(0.08)).frame(height: 1).padding(.top, 8)
            HStack {
                caption(heading, color: V6Palette.paper.opacity(0.8))
                Spacer()
                if cell != nil {
                    Button { picked = nil } label: { caption(lang.t("week.heat.all")) }.buttonStyle(.plain)
                }
            }
            .frame(height: Self.rowHeight)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if rows.isEmpty {
                        caption(lang.t("week.none")).padding(.vertical, 6)
                    }
                    ForEach(rows, id: \.pr.url) { row in
                        Button {
                            if let url = URL(string: row.pr.url) { onOpen(url) }
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.pr.title)
                                    .font(.system(size: 12.5 + offset))
                                    .foregroundStyle(V6Palette.paper.opacity(0.92))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                caption(DeskPanelView.joined([row.pr.ref, row.project, Self.dayLabel(days[row.day].start)]))
                            }
                            .frame(maxWidth: .infinity, minHeight: Self.listRowHeight, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .frame(minHeight: Self.listRowHeight * Self.listRows)
        }
    }

    // MARK: - Model

    static let nameWidth: CGFloat = 132

    /// Lanes in the Desk strip's order. A project with no merge this week stays only when it is ranked.
    static func lanes(_ desk: DeskFile, now: Date, calendar: Calendar = .current) -> [DeskWeek.Lane] {
        let projects = DeskBoard(desk, now: now, calendar: calendar).projects
        let ranked = Set(projects.filter { $0.rank != nil }.map(\.name))
        return DeskWeek.lanes(desk.merged, order: projects.map(\.name), now: now, calendar: calendar)
            .filter { $0.count > 0 || $0.name.map(ranked.contains) == true }
    }

    static func dayLabel(_ date: Date, narrow: Bool = false) -> String {
        narrow ? date.formatted(.dateTime.weekday(.narrow)) : date.formatted(.dateTime.weekday(.abbreviated).day())
    }

    static func estimatedHeight(for result: DeskLoadResult, width: CGFloat, now: Date = .now) -> CGFloat {
        guard case let .loaded(desk) = result else { return 60 }
        let lanes = min(lanes(desk, now: now).count, shownProjects)
        let rows = balanceRows(DeskBoard(desk, now: now)).count
        let balance = 24 + 26 + max(1, CGFloat(rows)) * rowHeight
        let heat = 24 + 24 + rowHeight + CGFloat(lanes) * rowHeight + 9 + rowHeight + listRowHeight * listRows
        let body = width >= 1000
            ? headlineHeight + gap + topHeight + gap + max(balance, heat)
            : headlineHeight + gap + 3 * (topHeight + gap) + balance + gap + heat
        return noticeHeight(desk) + 18 + min(body + 30, maxHeight)
    }
}
