import AppKit
import OpenIslandCore
import SwiftUI

/// The Week tab: one dot per PR merged in the last seven days, by project and
/// day, and the same PRs as a list to copy into a standup note.
struct DeskWeekView: View {
    static let maxHeight: CGFloat = 640

    var store: DeskStore
    var lang: LanguageManager
    var sideInset: CGFloat
    var onOpen: (URL) -> Void

    @State private var hovered: DeskFile.MergedPullRequest?
    @State private var copied = false

    private var offset: CGFloat { IslandTextScale.offset }
    private var green: Color { IslandDesignPalette.Status.completed }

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
        let lanes = Self.lanes(desk, now: now)
        let days = DeskWeek.days(now: now)
        let total = lanes.reduce(0) { $0 + $1.count }
        if total == 0 {
            Text(lang.t("week.none"))
                .font(.system(size: 12.5 + offset))
                .foregroundStyle(V6Palette.paper.opacity(0.6))
                .padding(.vertical, 20)
        } else if wide {
            HStack(alignment: .top, spacing: 28) {
                grid(lanes, days: days, total: total, wide: true)
                shipped(lanes, days: days, total: total)
                    .frame(width: 380 + offset * 10)
            }
        } else {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    grid(lanes, days: days, total: total, wide: false)
                    shippedHeading(lanes, total: total)
                    shippedRows(lanes, days: days)
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func heading(_ text: String, count: Int) -> some View {
        (Text(text).foregroundColor(V6Palette.paper) + Text("  \(count)").foregroundColor(green))
            .font(.system(size: 13.5 + offset, weight: .semibold).monospacedDigit())
            .lineLimit(1)
            .fixedSize()
    }

    // MARK: - Grid

    private func grid(_ lanes: [DeskWeek.Lane], days: [DeskWeek.Day], total: Int, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(lang.t("week.title"), count: total)
                .frame(height: 26 + IslandTextScale.lineGrowth)
                .padding(.bottom, 4)
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.nameWidth + offset * 6, height: 1)
                ForEach(days) { day in
                    Text(Self.dayLabel(day.start, short: !wide))
                        .font(.system(size: 11 + offset, weight: day.isToday ? .semibold : .regular))
                        .foregroundStyle(V6Palette.paper.opacity(day.isToday ? 0.9 : 0.6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.bottom, 4)
            ForEach(lanes) { lane in
                Rectangle().fill(V6Palette.paper.opacity(0.08)).frame(height: 1)
                HStack(alignment: .top, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(lane.name ?? lang.t("week.noProject"))
                            .font(.system(size: 12.5 + offset, weight: .medium))
                            .foregroundStyle(V6Palette.paper.opacity(lane.count > 0 ? 1 : 0.6))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 2)
                        Text("\(lane.count)")
                            .font(.system(size: 11.5 + offset).monospacedDigit())
                            .foregroundStyle(V6Palette.paper.opacity(0.6))
                            .padding(.trailing, 12)
                    }
                    .frame(width: Self.nameWidth + offset * 6, alignment: .leading)
                    ForEach(Array(lane.days.enumerated()), id: \.offset) { _, merged in
                        dots(merged)
                    }
                }
                .padding(.vertical, 7)
            }
            Rectangle().fill(V6Palette.paper.opacity(0.08)).frame(height: 1)
            Text(hovered.map { "\($0.title) · \($0.ref)" } ?? lang.t("week.hint"))
                .font(.system(size: 11.5 + offset))
                .foregroundStyle(V6Palette.paper.opacity(hovered == nil ? 0.6 : 0.9))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func dots(_ merged: [DeskFile.MergedPullRequest]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 10, maximum: 10), spacing: 3, alignment: .leading)], alignment: .leading, spacing: 3) {
            ForEach(merged, id: \.url) { pr in
                Circle()
                    .fill(green.opacity(hovered?.url == pr.url ? 1 : 0.75))
                    .frame(width: 10, height: 10)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { hovered = pr } else if hovered?.url == pr.url { hovered = nil }
                    }
                    .onTapGesture {
                        if let url = URL(string: pr.url) { onOpen(url) }
                    }
                    .help(pr.title)
                    .accessibilityLabel(pr.title)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 10, alignment: .topLeading)
        .padding(.trailing, 6)
    }

    // MARK: - Shipped

    private func shipped(_ lanes: [DeskWeek.Lane], days: [DeskWeek.Day], total: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            shippedHeading(lanes, total: total)
                .frame(height: 26 + IslandTextScale.lineGrowth)
                .padding(.bottom, 4)
            ScrollView(.vertical) {
                shippedRows(lanes, days: days)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func shippedHeading(_ lanes: [DeskWeek.Lane], total: Int) -> some View {
        HStack(spacing: 8) {
            heading(lang.t("week.shipped"), count: total)
            Spacer(minLength: 8)
            DeskQuietButton(title: lang.t(copied ? "week.copied" : "week.copy")) {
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

    private func shippedRows(_ lanes: [DeskWeek.Lane], days: [DeskWeek.Day]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(days.enumerated().reversed()), id: \.offset) { index, day in
                let rows = lanes.flatMap { lane in lane.days[index].map { (pr: $0, project: lane.name) } }
                if !rows.isEmpty {
                    Text("\(Self.dayLabel(day.start)) · \(rows.count)")
                        .font(.system(size: 11 + offset))
                        .foregroundStyle(V6Palette.paper.opacity(0.6))
                        .padding(.top, 8)
                        .padding(.bottom, 2)
                    ForEach(rows, id: \.pr.url) { row in
                        shippedRow(row.pr, project: row.project)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shippedRow(_ pr: DeskFile.MergedPullRequest, project: String?) -> some View {
        Button {
            if let url = URL(string: pr.url) { onOpen(url) }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(pr.title)
                    .font(.system(size: 12.5 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(hovered?.url == pr.url ? 1 : 0.9))
                    .lineLimit(1)
                    .truncationMode(.tail)
                (Text(pr.ref).font(.system(size: 11 + offset, design: .monospaced))
                    + Text(project.map { " · " + $0 } ?? ""))
                    .font(.system(size: 11 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = pr } else if hovered?.url == pr.url { hovered = nil }
        }
    }

    // MARK: - Model

    static let nameWidth: CGFloat = 170

    /// Lanes in the Desk rail's order. A project with no merge this week stays only when it is ranked.
    static func lanes(_ desk: DeskFile, now: Date, calendar: Calendar = .current) -> [DeskWeek.Lane] {
        let projects = DeskBoard(desk, now: now, calendar: calendar).projects
        let ranked = Set(projects.filter { $0.rank != nil }.map(\.name))
        return DeskWeek.lanes(desk.merged, order: projects.map(\.name), now: now, calendar: calendar)
            .filter { $0.count > 0 || $0.name.map(ranked.contains) == true }
    }

    static func dayLabel(_ date: Date, short: Bool = false) -> String {
        short ? date.formatted(.dateTime.weekday(.abbreviated)) : date.formatted(.dateTime.weekday(.abbreviated).day())
    }

    static func estimatedHeight(for result: DeskLoadResult, width: CGFloat, now: Date = .now) -> CGFloat {
        let line = IslandTextScale.lineGrowth
        guard case let .loaded(desk) = result else { return 60 }
        let lanes = lanes(desk, now: now)
        let total = lanes.reduce(0) { $0 + $1.count }
        guard total > 0 else { return noticeHeight(desk) + 70 + line }
        let grid = 30 + line + 22 + line + CGFloat(lanes.count) * (44 + line) + 34 + line
        let days = Set(lanes.flatMap { $0.days.enumerated().filter { !$0.element.isEmpty }.map(\.offset) }).count
        let list = 30 + line + CGFloat(days) * (26 + line) + CGFloat(total) * (40 + 2 * line)
        let body = width >= 1000 ? max(grid, list) : grid + 14 + list
        return noticeHeight(desk) + 18 + min(body, maxHeight)
    }
}
