import AppKit
import OpenIslandCore
import SwiftUI

/// Read-only view of `desk.json`. A row opens its session or PR. Review, Merge
/// and Address start a new Claude Code session with a prompt for that PR; the
/// app itself never merges, closes or replies.
struct DeskPanelView: View {
    static let maxHeight: CGFloat = 560
    static let collapsedQuestionCount = 8

    var store: DeskStore
    var lang: LanguageManager
    var sideInset: CGFloat
    var onOpen: (URL) -> Void

    @State private var showsAllQuestions = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(spacing: 0) {
                header(now: context.date)
                ScrollView(.vertical) {
                    content(now: context.date)
                        .padding(.bottom, 8)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Self.maxHeight)
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Header

    private func header(now: Date) -> some View {
        HStack(spacing: 8) {
            Text(lang.t("island.panelTab.desk").uppercased())
                .font(.system(size: 12.5 + IslandTextScale.offset, weight: .semibold, design: .monospaced))
                .tracking(1.4)
                .foregroundStyle(V6Palette.paper.opacity(0.55))

            if let desk = store.desk {
                let builtAt = desk.builtAt
                let isStale = builtAt.map { now.timeIntervalSince($0) > DeskStore.staleAfter } ?? true
                if let builtAt {
                    Text(lang.t("desk.updated", builtAt.formatted(
                        date: Calendar.current.isDate(builtAt, inSameDayAs: now) ? .omitted : .abbreviated,
                        time: .shortened
                    )))
                    .font(.system(size: 12.5 + IslandTextScale.offset, weight: .medium, design: .monospaced))
                    .foregroundStyle(V6Palette.paper.opacity(0.4))
                }
                if isStale {
                    Text(lang.t("desk.stale"))
                        .font(.system(size: 12.5 + IslandTextScale.offset, weight: .semibold, design: .monospaced))
                        .foregroundStyle(IslandDesignPalette.Status.approvalAccent)
                }
            }

            Spacer(minLength: 0)

            if store.isRefreshing {
                ProgressView()
                    .controlSize(.mini)
                    .tint(.white.opacity(0.6))
            }
        }
        .padding(.horizontal, sideInset)
        .frame(height: 36)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.white.opacity(0.055)).frame(height: 1)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func content(now: Date) -> some View {
        switch store.result {
        case .missing:
            notice(lang.t("desk.missing"))
            producerErrorNotice
        case let .unsupportedSchema(schema):
            notice(lang.t("desk.unsupportedSchema", schema))
            producerErrorNotice
        case let .unreadable(reason):
            notice(lang.t("desk.unreadable", reason))
            producerErrorNotice
        case let .loaded(desk):
            VStack(alignment: .leading, spacing: 0) {
                counts(desk)
                errorsBox(desk.errors + (store.lastProducerError.map { [$0] } ?? []))
                projectSection(desk.projects)
                waitingSection(desk.questions)
                pullRequestSection(desk.prs)
                reviewSection(desk)
            }
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14 + IslandTextScale.offset, weight: .medium))
            .foregroundStyle(.white.opacity(0.55))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, sideInset)
            .padding(.vertical, 16)
    }

    @ViewBuilder
    private var producerErrorNotice: some View {
        if let error = store.lastProducerError {
            errorsBox([error])
        }
    }

    private func counts(_ desk: DeskFile) -> some View {
        HStack(spacing: 6) {
            countTile(desk.questions.count, lang.t("desk.count.waiting"), tint: IslandDesignPalette.Status.waitingForAnswer)
            countTile(desk.prs.count, lang.t("desk.count.prs"), tint: IslandDesignPalette.Status.completed)
            countTile(desk.reviewsOwed, lang.t("desk.count.reviews"), tint: IslandDesignPalette.Status.running)
            countTile(desk.staleTotal, lang.t("desk.count.stale"), tint: IslandDesignPalette.Status.idle)
        }
        .padding(.horizontal, sideInset)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private func countTile(_ count: Int, _ label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(count)")
                .font(.system(size: 19 + IslandTextScale.offset, weight: .bold, design: .monospaced))
                .foregroundStyle(count > 0 ? tint : V6Palette.paper.opacity(0.35))
            Text(label)
                .font(.system(size: 12 + IslandTextScale.offset, weight: .medium))
                .foregroundStyle(V6Palette.paper.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private func errorsBox(_ errors: [String]) -> some View {
        if !errors.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                    Text(error)
                        .font(.system(size: 13 + IslandTextScale.offset, weight: .medium))
                        .foregroundStyle(IslandDesignPalette.Status.waitingForApproval)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                IslandDesignPalette.Status.waitingForApproval.opacity(0.1),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .padding(.horizontal, sideInset)
            .padding(.top, 6)
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func waitingSection(_ questions: [DeskFile.Question]) -> some View {
        if !questions.isEmpty {
            sectionHeader(lang.t("desk.section.waiting"), count: questions.count, tint: IslandDesignPalette.Status.waitingForAnswer)
            let shown = showsAllQuestions ? questions : Array(questions.prefix(Self.collapsedQuestionCount))
            ForEach(Array(shown.enumerated()), id: \.offset) { _, question in
                DeskRow(url: Self.sessionURL(for: question), sideInset: sideInset, onOpen: onOpen) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(question.question)
                            .font(.system(size: 13.5 + IslandTextScale.offset, weight: .medium))
                            .foregroundStyle(IslandDesignPalette.Status.waitingForAnswer)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(Self.joined([
                            Self.compactAge(hours: question.hours),
                            question.project,
                            question.title,
                        ]))
                        .font(.system(size: 12.5 + IslandTextScale.offset, weight: .medium, design: .monospaced))
                        .foregroundStyle(V6Palette.paper.opacity(0.42))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    }
                }
            }
            if questions.count > Self.collapsedQuestionCount {
                Button {
                    showsAllQuestions.toggle()
                } label: {
                    Text(showsAllQuestions ? lang.t("desk.showFewer") : lang.t("desk.showAll", questions.count))
                        .font(.system(size: 12.5 + IslandTextScale.offset, weight: .medium))
                        .foregroundStyle(V6Palette.paper.opacity(0.45))
                        .padding(.horizontal, sideInset)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func pullRequestSection(_ prs: [DeskFile.PullRequest]) -> some View {
        if !prs.isEmpty {
            sectionHeader(lang.t("desk.section.prs"), count: prs.count, tint: IslandDesignPalette.Status.completed)
            ForEach(Array(prs.enumerated()), id: \.offset) { _, pr in
                DeskRow(url: URL(string: pr.url), sideInset: sideInset, onOpen: onOpen) {
                    HStack(spacing: 8) {
                        badge(pr.action, tint: Self.actionTint(pr.action))
                        Text(pr.title)
                            .font(.system(size: 13.5 + IslandTextScale.offset, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 6)
                        refLabel(pr.ref)
                        sessionButton(lang.t("desk.pr.merge"), Self.mergeSessionURL(for: pr), tint: IslandDesignPalette.Status.completed)
                        sessionButton(lang.t("desk.pr.address"), Self.addressSessionURL(for: pr), tint: IslandDesignPalette.Status.waitingForAnswer)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func reviewSection(_ desk: DeskFile) -> some View {
        if !desk.reviews.isEmpty {
            sectionHeader(lang.t("desk.section.reviews"), count: desk.reviewsOwed, tint: IslandDesignPalette.Status.running)
            ForEach(Array(desk.reviews.enumerated()), id: \.offset) { _, review in
                DeskRow(url: URL(string: review.url), sideInset: sideInset, onOpen: onOpen) {
                    HStack(spacing: 8) {
                        Text(review.title)
                            .font(.system(size: 13.5 + IslandTextScale.offset, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 6)
                        Text(Self.joined([review.author, review.age.map { Self.compactAge(hours: $0 * 24) }]))
                            .font(.system(size: 12.5 + IslandTextScale.offset, weight: .medium, design: .monospaced))
                            .foregroundStyle(V6Palette.paper.opacity(0.4))
                            .lineLimit(1)
                        refLabel(review.ref)
                        sessionButton(lang.t("desk.review.start"), Self.reviewSessionURL(for: review), tint: IslandDesignPalette.Status.running)
                    }
                }
            }
            if desk.reviewsMore > 0 {
                Text(lang.t("desk.reviews.more", desk.reviewsMore))
                    .font(.system(size: 12.5 + IslandTextScale.offset, weight: .medium))
                    .foregroundStyle(V6Palette.paper.opacity(0.36))
                    .padding(.horizontal, sideInset)
                    .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder
    private func projectSection(_ projects: [DeskFile.Project]) -> some View {
        if !projects.isEmpty {
            sectionHeader(lang.t("desk.section.projects"), count: projects.count, tint: V6Palette.paper.opacity(0.5))
            ForEach(Array(projects.enumerated()), id: \.offset) { _, project in
                if let prs = project.prs {
                    projectPullRequestRow(project.name, prs)
                } else {
                    projectSessionRow(project)
                }
            }
        }
    }

    private func projectPullRequestRow(_ name: String, _ prs: DeskFile.PullRequestCounts) -> some View {
        let fractions = Self.pullRequestBarFractions(prs)
        return HStack(spacing: 10) {
            Text(name)
                .font(.system(size: 13.5 + IslandTextScale.offset, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
                .frame(width: 160, alignment: .leading)
            (Text(lang.t("desk.project.prs", prs.merged, prs.open))
                .foregroundColor(V6Palette.paper.opacity(0.72))
                + (prs.needsYou > 0
                    ? Text(" · " + lang.t("desk.project.needsYou", prs.needsYou))
                        .foregroundColor(IslandDesignPalette.Status.waitingForAnswer)
                    : Text("")))
                .font(.system(size: 12.5 + IslandTextScale.offset, weight: .medium, design: .monospaced))
                .lineLimit(1)
            Spacer(minLength: 4)
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    Rectangle().fill(IslandDesignPalette.Status.completed)
                        .frame(width: geometry.size.width * fractions.merged)
                    Rectangle().fill(IslandDesignPalette.Status.waitingForAnswer)
                        .frame(width: geometry.size.width * fractions.needsYou)
                    Spacer(minLength: 0)
                }
            }
            .frame(width: 56, height: 5)
            .background(V6Palette.paper.opacity(0.12))
            .clipShape(Capsule())
        }
        .padding(.horizontal, sideInset)
        .padding(.vertical, 6)
    }

    /// Shares of the bar: merged PRs, then open PRs that wait on you, out of merged plus open.
    static func pullRequestBarFractions(_ prs: DeskFile.PullRequestCounts) -> (merged: CGFloat, needsYou: CGFloat) {
        let total = max(0, prs.merged) + max(0, prs.open)
        guard total > 0 else { return (0, 0) }
        let needsYou = min(max(0, prs.needsYou), max(0, prs.open))
        return (CGFloat(max(0, prs.merged)) / CGFloat(total), CGFloat(needsYou) / CGFloat(total))
    }

    private func projectSessionRow(_ project: DeskFile.Project) -> some View {
                HStack(spacing: 8) {
                    Text(project.name)
                        .font(.system(size: 13.5 + IslandTextScale.offset, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                    Text(lang.t("desk.project.archived", project.done, project.total))
                        .font(.system(size: 12.5 + IslandTextScale.offset, weight: .medium, design: .monospaced))
                        .foregroundStyle(V6Palette.paper.opacity(0.4))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    projectCount(project.waiting, lang.t("desk.project.waiting"), tint: IslandDesignPalette.Status.waitingForAnswer)
                    projectCount(project.running, lang.t("desk.project.running"), tint: IslandDesignPalette.Status.running)
                    projectCount(project.idle, lang.t("desk.project.idle"), tint: IslandDesignPalette.Status.idle)
                }
                .padding(.horizontal, sideInset)
                .padding(.vertical, 6)
    }

    private func projectCount(_ count: Int, _ label: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(count > 0 ? tint : V6Palette.paper.opacity(0.2)).frame(width: 5, height: 5)
            Text("\(count) \(label)")
                .font(.system(size: 12.5 + IslandTextScale.offset, weight: .medium, design: .monospaced))
                .foregroundStyle(V6Palette.paper.opacity(count > 0 ? 0.6 : 0.3))
        }
        .fixedSize()
    }

    private func sectionHeader(_ title: String, count: Int, tint: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(title.uppercased())
                .font(.system(size: 12.5 + IslandTextScale.offset, weight: .semibold, design: .monospaced))
                .tracking(0.4)
                .foregroundStyle(V6Palette.paper.opacity(0.7))
            Text("\(count)")
                .font(.system(size: 12.5 + IslandTextScale.offset, weight: .medium, design: .monospaced))
                .foregroundStyle(V6Palette.paper.opacity(0.4))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, sideInset)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func badge(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.system(size: 12 + IslandTextScale.offset, weight: .semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    @ViewBuilder
    private func sessionButton(_ title: String, _ url: URL?, tint: Color) -> some View {
        if let url, Self.canStartClaudeSessions {
            Button { onOpen(url) } label: { badge(title, tint: tint) }
                .buttonStyle(.plain)
        }
    }

    private func refLabel(_ ref: String) -> some View {
        Text(ref)
            .font(.system(size: 12.5 + IslandTextScale.offset, weight: .medium, design: .monospaced))
            .foregroundStyle(V6Palette.paper.opacity(0.45))
            .lineLimit(1)
            .fixedSize()
    }

    // MARK: - Helpers

    /// Rough height for the panel window, which is sized before SwiftUI lays
    /// out. Matches the paddings above; the list scrolls past `maxHeight`.
    static func estimatedHeight(for result: DeskLoadResult, producerError: String?) -> CGFloat {
        let line = IslandTextScale.lineGrowth
        let header: CGFloat = 40 + line
        let producerErrorHeight: CGFloat = producerError == nil ? 0 : 50
        guard case let .loaded(desk) = result else {
            let noticeHeight: CGFloat = if case .unreadable = result { 120 } else { 60 }
            return header + noticeHeight + producerErrorHeight
        }
        var body: CGFloat = 68 + 2 * line
        let errorCount = desk.errors.count + (producerError == nil ? 0 : 1)
        if errorCount > 0 { body += 14 + CGFloat(errorCount) * (36 + 2 * line) }
        let sectionHeader: CGFloat = 35 + line
        if !desk.questions.isEmpty {
            let rows = min(desk.questions.count, collapsedQuestionCount)
            body += sectionHeader + CGFloat(rows) * (62 + 2 * line) + (desk.questions.count > rows ? 25 : 0)
        }
        if !desk.prs.isEmpty { body += sectionHeader + CGFloat(desk.prs.count) * (33 + line) }
        if !desk.reviews.isEmpty {
            body += sectionHeader + CGFloat(desk.reviews.count) * (33 + line) + (desk.reviewsMore > 0 ? 25 : 0)
        }
        if !desk.projects.isEmpty { body += sectionHeader + CGFloat(desk.projects.count) * (31 + line) }
        return header + min(body + 8, maxHeight)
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
        gitHubPullRequestURL(pr.url).flatMap {
            claudeSessionURL(prompt: "Merge \($0) if it is approved, its checks pass and it has no conflicts. "
                + "If anything blocks the merge, list what blocks it and stop.")
        }
    }

    /// A new Claude Code session running `/address-pr-feedback` on the PR.
    static func addressSessionURL(for pr: DeskFile.PullRequest) -> URL? {
        gitHubPullRequestURL(pr.url).flatMap { claudeSessionURL(prompt: "/address-pr-feedback \($0)") }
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

    private static func joined(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func actionTint(_ action: String) -> Color {
        switch action {
        case "Merge": IslandDesignPalette.Status.completed
        case "Fix CI", "Resolve conflict": IslandDesignPalette.Status.waitingForApproval
        case "Address review": IslandDesignPalette.Status.waitingForAnswer
        default: IslandDesignPalette.Status.running
        }
    }
}

private struct DeskRow<Content: View>: View {
    let url: URL?
    let sideInset: CGFloat
    let onOpen: (URL) -> Void
    @ViewBuilder let content: () -> Content

    @State private var isHovering = false

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.white.opacity(isHovering && url != nil ? 0.07 : 0))
            )
            .padding(.horizontal, max(0, sideInset - 10))
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .onTapGesture {
                if let url { onOpen(url) }
            }
    }
}
