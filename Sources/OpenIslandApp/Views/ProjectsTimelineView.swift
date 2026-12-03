import OpenIslandCore
import SwiftUI

/// The Desk's Projects view: one lane per project across the last seven days.
/// Green dots are merges on the day they landed, bars run from when a PR
/// opened to now (amber when it needs you), and a ring at the now line means
/// an agent is running in that project.
struct ProjectsTimelineView: View {
    static let days = 7
    static let barsPerLane = 4
    static let nameColumnWidth: CGFloat = 210
    static let window = TimeInterval(days * 86_400)
    /// Dots on the top row, then one 8 pt row per bar.
    static let trackHeight: CGFloat = 14 + CGFloat(barsPerLane) * 8 + 2

    struct Mark: Equatable {
        var title: String
        var url: String
        /// Position in the window, 0 at its start and 1 at now.
        var x: Double
    }

    struct Span: Equatable {
        var title: String
        var url: String
        var start: Double
        var needsYou: Bool
    }

    struct Lane: Identifiable, Equatable {
        var id: String
        var name: String
        var merged: [Mark]
        var open: [Span]
        var openCount: Int
        var needsYouCount: Int
        var running: Int
        var isOther = false

        var isQuiet: Bool { merged.isEmpty && running == 0 }
    }

    var store: DeskStore
    var lang: LanguageManager
    var sideInset: CGFloat
    var onOpen: (URL) -> Void

    private var offset: CGFloat { IslandTextScale.offset }

    var body: some View {
        if let desk = store.desk {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                content(desk, now: context.date)
            }
        }
    }

    private func content(_ desk: DeskFile, now: Date) -> some View {
        let lanes = Self.lanes(desk, now: now)
        let merged = lanes.reduce(0) { $0 + $1.merged.count }
        let open = lanes.reduce(0) { $0 + $1.openCount }
        let running = lanes.reduce(0) { $0 + $1.running }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(lang.t("timeline.title", lanes.filter { !$0.isOther }.count))
                    .font(.system(size: 13.5 + offset, weight: .semibold))
                    .foregroundStyle(V6Palette.paper)
                Text(lang.t(running == 1 ? "timeline.summaryOneAgent" : "timeline.summary", merged, open, running))
                    .font(.system(size: 11.5 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                Spacer(minLength: 8)
                legend
            }
            .padding(.bottom, 8)
            dayLabels(now: now)
            ForEach(lanes) { lane in
                laneRow(lane)
            }
        }
        .padding(.horizontal, sideInset)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var legend: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) { Circle().fill(IslandDesignPalette.Status.completed).frame(width: 7, height: 7); Text(lang.t("timeline.legend.merged")) }
            HStack(spacing: 4) { Capsule().fill(V6Palette.paper.opacity(0.35)).frame(width: 14, height: 4); Text(lang.t("timeline.legend.open")) }
            HStack(spacing: 4) { Capsule().fill(IslandDesignPalette.Status.waitingForAnswer).frame(width: 14, height: 4); Text(lang.t("timeline.legend.needsYou")) }
            HStack(spacing: 4) { Circle().stroke(V6Palette.paper, lineWidth: 1.5).frame(width: 8, height: 8); Text(lang.t("timeline.legend.running")) }
        }
        .font(.system(size: 11 + offset))
        .foregroundStyle(V6Palette.paper.opacity(0.6))
    }

    private func dayLabels(now: Date) -> some View {
        HStack(spacing: 10) {
            Color.clear.frame(width: Self.nameColumnWidth, height: 1)
            GeometryReader { geometry in
                ForEach(Self.dayStarts(now: now), id: \.x) { day in
                    Text(day.label)
                        .font(.system(size: 10.5 + offset))
                        .foregroundStyle(V6Palette.paper.opacity(0.5))
                        .position(x: geometry.size.width * day.x + 12, y: 8)
                }
                Text(lang.t("timeline.now"))
                    .font(.system(size: 10.5 + offset, weight: .semibold))
                    .foregroundStyle(V6Palette.paper)
                    .position(x: geometry.size.width - 12, y: 8)
            }
            .frame(height: 16)
        }
    }

    private func laneRow(_ lane: Lane) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(lane.isOther ? lang.t("timeline.other") : lane.name)
                    .font(.system(size: 12.5 + offset, weight: .medium))
                    .foregroundStyle(V6Palette.paper)
                    .lineLimit(1)
                (Text(lang.t("timeline.lane", lane.merged.count, lane.openCount)).foregroundColor(V6Palette.paper.opacity(0.6))
                    + (lane.needsYouCount > 0
                        ? Text(" · " + lang.t("desk.project.needsYou", lane.needsYouCount)).foregroundColor(IslandDesignPalette.Status.waitingForAnswer)
                        : Text("")))
                    .font(.system(size: 11 + offset))
                    .lineLimit(1)
            }
            .frame(width: Self.nameColumnWidth, alignment: .leading)
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .topLeading) {
                    ForEach(Array(lane.open.enumerated()), id: \.offset) { index, span in
                        Capsule()
                            .fill(span.needsYou ? IslandDesignPalette.Status.waitingForAnswer : V6Palette.paper.opacity(0.35))
                            .frame(width: max(4, width * (1 - span.start)), height: 5)
                            .offset(x: width * span.start, y: 14 + CGFloat(index) * 8)
                            .help(span.title)
                            .onTapGesture { if let url = URL(string: span.url) { onOpen(url) } }
                    }
                    ForEach(Array(lane.merged.enumerated()), id: \.offset) { _, mark in
                        Circle()
                            .fill(IslandDesignPalette.Status.completed)
                            .frame(width: 8, height: 8)
                            .offset(x: max(0, min(width - 8, width * mark.x - 4)), y: 2)
                            .help(mark.title)
                            .onTapGesture { if let url = URL(string: mark.url) { onOpen(url) } }
                    }
                    if lane.running > 0 {
                        Circle()
                            .stroke(V6Palette.paper, lineWidth: 2)
                            .frame(width: 11, height: 11)
                            .offset(x: width - 11, y: 18)
                            .help(lang.t("timeline.runningHelp", lane.running))
                    }
                }
                .frame(width: width, alignment: .topLeading)
            }
            .frame(height: Self.trackHeight)
            .background(alignment: .trailing) {
                Rectangle().fill(V6Palette.paper.opacity(0.35)).frame(width: 1)
            }
        }
        .padding(.vertical, 6)
        .opacity(lane.isQuiet || lane.isOther ? 0.72 : 1)
        .overlay(alignment: .top) {
            Rectangle().fill(V6Palette.paper.opacity(0.07)).frame(height: 1)
        }
    }

    // MARK: - Model

    static func lanes(_ desk: DeskFile, now: Date) -> [Lane] {
        let start = now.addingTimeInterval(-window)
        func position(_ date: Date) -> Double { min(1, max(0, date.timeIntervalSince(start) / window)) }

        var marks: [String: [Mark]] = [:]
        for pr in desk.merged {
            guard let at = pr.mergedAt.flatMap(DeskFile.parseTimestamp), at >= start, at <= now else { continue }
            marks[pr.project ?? "", default: []].append(Mark(title: pr.title, url: pr.url, x: position(at)))
        }
        var spans: [String: [Span]] = [:]
        var openCounts: [String: Int] = [:]
        var needsYou: [String: Int] = [:]
        for pr in desk.myPrs {
            let key = pr.project ?? ""
            let opened = now.addingTimeInterval(-max(0, pr.age ?? 0) * 86_400)
            let needs = MyPRsPanelView.needsYou(pr)
            openCounts[key, default: 0] += 1
            if needs { needsYou[key, default: 0] += 1 }
            spans[key, default: []].append(Span(title: pr.title, url: pr.url, start: position(opened), needsYou: needs))
        }
        func shownSpans(_ key: String) -> [Span] {
            Array((spans[key] ?? [])
                .sorted { ($0.needsYou ? 0 : 1, -$0.start) < ($1.needsYou ? 0 : 1, -$1.start) }
                .prefix(barsPerLane)
                .sorted { $0.start < $1.start })
        }
        var lanes = desk.projects.map { project in
            Lane(id: project.id, name: project.name,
                 merged: (marks[project.name] ?? []).sorted { $0.x < $1.x },
                 open: shownSpans(project.name),
                 openCount: openCounts[project.name] ?? 0,
                 needsYouCount: needsYou[project.name] ?? 0,
                 running: project.running)
        }
        if openCounts[""] != nil || marks[""] != nil {
            lanes.append(Lane(id: "other", name: "", merged: (marks[""] ?? []).sorted { $0.x < $1.x },
                              open: shownSpans(""), openCount: openCounts[""] ?? 0,
                              needsYouCount: needsYou[""] ?? 0, running: 0, isOther: true))
        }
        return lanes
    }

    struct DayStart: Equatable {
        var x: Double
        var label: String
    }

    /// Midnight of each day in the window, as positions with short weekday names.
    static func dayStarts(now: Date, calendar: Calendar = .current) -> [DayStart] {
        let start = now.addingTimeInterval(-window)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        var result: [DayStart] = []
        var day = calendar.startOfDay(for: start)
        while day < now {
            if day >= start {
                result.append(DayStart(x: day.timeIntervalSince(start) / window, label: formatter.string(from: day)))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    static func estimatedHeight(for result: DeskLoadResult, now: Date = .now) -> CGFloat {
        let line = IslandTextScale.lineGrowth
        guard case let .loaded(desk) = result else { return 80 }
        let laneHeight = trackHeight + 12
        return 70 + 2 * line + CGFloat(lanes(desk, now: now).count) * (laneHeight + line)
    }
}
