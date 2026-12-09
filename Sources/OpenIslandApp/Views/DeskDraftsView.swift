import OpenIslandCore
import SwiftUI

/// The Drafts tab: drafts whose promote summary is written, every draft by
/// age, and the stale groups. Promote and Triage start a Claude Code session;
/// the app itself changes no PR.
struct DeskDraftsView: View {
    static let maxHeight: CGFloat = 640
    static let shownPerBucket = 8
    static let shownStaleGroups = 6

    var store: DeskStore
    var lang: LanguageManager
    var sideInset: CGFloat
    var onOpen: (URL) -> Void

    /// The age bar the user picked; until then the oldest bar with a draft is listed.
    @State private var picked: Int?

    private var offset: CGFloat { IslandTextScale.offset }
    private var amber: Color { IslandDesignPalette.Status.waitingForAnswer }

    var body: some View {
        GeometryReader { geometry in
            if case let .loaded(desk) = store.result {
                VStack(alignment: .leading, spacing: 0) {
                    DeskTabNotice(store: store, desk: desk, lang: lang, sideInset: sideInset)
                    content(desk, wide: geometry.size.width >= 760)
                        .padding(.horizontal, sideInset)
                        .padding(.top, 8)
                        .padding(.bottom, 10)
                }
            } else {
                DeskTabNotice(store: store, desk: nil, lang: lang, sideInset: sideInset)
            }
        }
    }

    @ViewBuilder
    private func content(_ desk: DeskFile, wide: Bool) -> some View {
        let drafts = DeskDrafts.drafts(desk)
        let ready = DeskDrafts.ready(desk)
        if wide {
            HStack(alignment: .top, spacing: 28) {
                scroll { readySection(ready) }
                scroll {
                    ageSection(drafts)
                    staleSection(desk)
                }
            }
        } else {
            scroll {
                readySection(ready)
                divider.padding(.vertical, 10)
                ageSection(drafts)
                staleSection(desk)
            }
        }
    }

    private func scroll(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    private var divider: some View {
        Rectangle().fill(V6Palette.paper.opacity(0.08)).frame(height: 1)
    }

    private func title(_ text: String, count: Int, accent: Bool) -> some View {
        (Text(text).foregroundColor(V6Palette.paper)
            + (count > 0 ? Text("  \(count)").foregroundColor(accent ? amber : V6Palette.paper.opacity(0.6)) : Text("")))
            .font(.system(size: 13.5 + offset, weight: .semibold).monospacedDigit())
            .lineLimit(1)
            .frame(height: 26 + IslandTextScale.lineGrowth)
            .padding(.bottom, 4)
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12 + offset))
            .foregroundStyle(V6Palette.paper.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
    }

    // MARK: - Ready to promote

    @ViewBuilder
    private func readySection(_ ready: [DeskFile.MyPullRequest]) -> some View {
        title(lang.t("drafts.ready.title"), count: ready.count, accent: true)
        if ready.isEmpty {
            quiet(lang.t("drafts.ready.none"))
        }
        ForEach(ready, id: \.url) { draft in
            DeskDraftRow(
                draft: draft,
                lang: lang,
                primary: DeskPanelView.canStartClaudeSessions
                    ? Self.promoteSessionURL(prURL: draft.url).map { (lang.t("drafts.promote"), $0) }
                    : nil,
                secondary: Self.diffURL(prURL: draft.url).map { (lang.t("drafts.readDiff"), $0) },
                onOpen: onOpen
            )
        }
    }

    // MARK: - By age

    @ViewBuilder
    private func ageSection(_ drafts: [DeskFile.MyPullRequest]) -> some View {
        let buckets = DeskDrafts.buckets(drafts)
        let top = max(1, buckets.map(\.drafts.count).max() ?? 1)
        let bucket = Self.listedBucket(buckets, picked: picked)
        title(lang.t("drafts.age.title", drafts.count), count: 0, accent: false)
        if drafts.isEmpty {
            quiet(lang.t("drafts.age.none"))
        } else {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(buckets) { entry in
                    bar(entry, top: top, isSelected: bucket == entry.id)
                }
            }
            if let selected = buckets.first(where: { $0.id == bucket }), !selected.drafts.isEmpty {
                let rows = selected.drafts.sorted { ($0.age ?? 0) > ($1.age ?? 0) }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows.prefix(Self.shownPerBucket), id: \.url) { draft in
                        DeskDraftRow(
                            draft: draft,
                            lang: lang,
                            primary: nil,
                            secondary: URL(string: draft.url).map { (lang.t("desk.verb.open"), $0) },
                            onOpen: onOpen
                        )
                    }
                    if rows.count > Self.shownPerBucket {
                        quiet(lang.t("drafts.more", rows.count - Self.shownPerBucket))
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    private func bar(_ entry: DeskDrafts.Bucket, top: Int, isSelected: Bool) -> some View {
        let old = entry.below == nil || (entry.below ?? 0) > 14
        return Button {
            picked = entry.id
        } label: {
            VStack(spacing: 4) {
                Text("\(entry.drafts.count)")
                    .font(.system(size: 11.5 + offset, weight: .medium).monospacedDigit())
                    .foregroundStyle(V6Palette.paper.opacity(entry.drafts.isEmpty ? 0.4 : 0.85))
                RoundedRectangle(cornerRadius: 3)
                    .fill(old && !entry.drafts.isEmpty ? amber.opacity(isSelected ? 0.95 : 0.7) : V6Palette.paper.opacity(isSelected ? 0.6 : 0.28))
                    .frame(height: entry.drafts.isEmpty ? 2 : max(4, 64 * CGFloat(entry.drafts.count) / CGFloat(top)))
                Text(Self.bucketLabel(entry, lang: lang))
                    .font(.system(size: 10.5 + offset).monospacedDigit())
                    .foregroundStyle(V6Palette.paper.opacity(isSelected ? 0.9 : 0.6))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(entry.drafts.isEmpty)
        .accessibilityLabel("\(Self.bucketLabel(entry, lang: lang)): \(entry.drafts.count)")
    }

    // MARK: - Stale

    @ViewBuilder
    private func staleSection(_ desk: DeskFile) -> some View {
        if !desk.stale.isEmpty {
            divider.padding(.vertical, 10)
            title(lang.t("drafts.stale.title"), count: desk.staleTotal, accent: false)
            ForEach(desk.stale.prefix(Self.shownStaleGroups), id: \.key) { group in
                staleRow(group)
            }
            if desk.stale.count > Self.shownStaleGroups, let url = DeskPanelView.staleSearchURL {
                Button { onOpen(url) } label: {
                    Text(lang.t("drafts.stale.all", desk.stale.count - Self.shownStaleGroups))
                        .font(.system(size: 11.5 + offset))
                        .foregroundStyle(V6Palette.paper.opacity(0.72))
                        .underline()
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
    }

    private func staleRow(_ group: DeskFile.StaleGroup) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.key)
                    .font(.system(size: 12.5 + offset, design: group.key.contains("-") ? .monospaced : .default))
                    .foregroundStyle(V6Palette.paper)
                    .lineLimit(1)
                Text(DeskPanelView.joined([
                    lang.t("drafts.stale.count", group.count),
                    group.idle.map { lang.t("drafts.stale.idle", DeskPanelView.compactAge(hours: $0 * 24)) },
                    group.repos.map { $0.prefix(3).joined(separator: ", ") + ($0.count > 3 ? " +\($0.count - 3)" : "") },
                ]))
                .font(.system(size: 11 + offset))
                .foregroundStyle(V6Palette.paper.opacity(0.6))
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if DeskPanelView.canStartClaudeSessions, let url = Self.triageSessionURL(prURLs: group.urls ?? []) {
                DeskQuietButton(title: lang.t("drafts.triage")) { onOpen(url) }
            }
        }
        .padding(.vertical, 5)
    }

    // MARK: - Model

    static func listedBucket(_ buckets: [DeskDrafts.Bucket], picked: Int?) -> Int? {
        if let picked, buckets.contains(where: { $0.id == picked && !$0.drafts.isEmpty }) { return picked }
        return buckets.last { !$0.drafts.isEmpty }?.id
    }

    static func bucketLabel(_ bucket: DeskDrafts.Bucket, lang: LanguageManager) -> String {
        let lower = bucket.id == 0 ? 0 : Int(DeskDrafts.bounds[bucket.id - 1] ?? 0)
        guard let below = bucket.below else { return lang.t("drafts.age.over", lower) }
        return lower == 0 ? lang.t("drafts.age.under", Int(below)) : lang.t("drafts.age.range", lower, Int(below))
    }

    static func diffURL(prURL: String) -> URL? {
        DeskPanelView.gitHubPullRequestURL(prURL).flatMap { URL(string: $0 + "/files") }
    }

    /// A new Claude Code session that marks the draft ready once its promote summary still holds.
    static func promoteSessionURL(prURL: String) -> URL? {
        guard let url = DeskPanelView.gitHubPullRequestURL(prURL) else { return nil }
        let parts = url.split(separator: "/")
        guard parts.count >= 3, let number = parts.last else { return nil }
        let repo = parts[parts.count - 3]
        return DeskPanelView.claudeSessionURL(
            prompt: "Promote the draft \(url). Read its promote summary at ~/.claude/agent-desk/promote/\(repo)-\(number).md, "
                + "check that the summary still matches the diff and that the checks pass, then mark the PR ready for review. "
                + "If anything does not hold, list it and stop."
        )
    }

    /// A new Claude Code session that sorts a stale group into close, finish or keep. It changes nothing.
    static func triageSessionURL(prURLs: [String]) -> URL? {
        let urls = prURLs.compactMap(DeskPanelView.gitHubPullRequestURL)
        guard !urls.isEmpty else { return nil }
        return DeskPanelView.claudeSessionURL(
            prompt: "Triage these stale PRs of mine. For each, say close, finish or keep, with one line of reason. "
                + "Do not close, comment on or change any of them.\n" + urls.joined(separator: "\n")
        )
    }

    static func estimatedHeight(for result: DeskLoadResult, width: CGFloat) -> CGFloat {
        let line = IslandTextScale.lineGrowth
        guard case let .loaded(desk) = result else { return 60 }
        let heading = 30 + line
        let row = 44 + 2 * line
        let ready = heading + max(30 + line, CGFloat(DeskDrafts.ready(desk).count) * row)
        var right = heading + 64 + 40 + 2 * line + CGFloat(shownPerBucket) * row + 30
        if !desk.stale.isEmpty {
            right += 21 + heading + CGFloat(min(desk.stale.count, shownStaleGroups)) * row + 24
        }
        let body = width >= 760 ? max(ready, right) : ready + 21 + right
        return noticeHeight(desk) + 18 + min(body, maxHeight)
    }
}

private struct DeskDraftRow: View {
    let draft: DeskFile.MyPullRequest
    let lang: LanguageManager
    let primary: (String, URL)?
    let secondary: (String, URL)?
    let onOpen: (URL) -> Void

    @State private var isHovering = false

    private var offset: CGFloat { IslandTextScale.offset }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.title)
                    .font(.system(size: 12.5 + offset))
                    .foregroundStyle(V6Palette.paper)
                    .lineLimit(1)
                    .truncationMode(.tail)
                (Text(draft.ref).font(.system(size: 11 + offset, design: .monospaced))
                    + Text(rest.isEmpty ? "" : " · " + rest))
                    .font(.system(size: 11 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let secondary {
                Button { onOpen(secondary.1) } label: {
                    Text(secondary.0)
                        .font(.system(size: 11.5 + offset, weight: .medium))
                        .foregroundStyle(V6Palette.paper.opacity(0.72))
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(.plain)
            }
            if let primary {
                DeskQuietButton(title: primary.0) { onOpen(primary.1) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(V6Palette.paper.opacity(isHovering ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, -8)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture {
            if let url = URL(string: draft.url) { onOpen(url) }
        }
    }

    private var rest: String {
        DeskPanelView.joined([
            draft.project,
            draft.age.map { lang.t("drafts.row.age", DeskPanelView.compactAge(hours: $0 * 24)) },
            draft.ci.flatMap { $0 == "fail" ? lang.t("desk.reason.fixChecks") : nil },
        ])
    }
}

struct DeskQuietButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12 + IslandTextScale.offset, weight: .medium))
                .foregroundStyle(V6Palette.paper)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(V6Palette.paper.opacity(0.1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
