import AppKit
import OpenIslandCore
import SwiftUI

/// View of `desk.json`: one list of what waits on the user, one verb per row,
/// then per-project PR progress. A verb opens the waiting session or starts a
/// new Claude Code session with a prompt for that PR; the app itself never
/// merges, closes or replies.
struct DeskPanelView: View {
    static let maxHeight: CGFloat = 720
    /// Questions shown before "Show all". PRs and reviews always show: hiding
    /// them behind a long run of questions would hide every Merge and Review.
    static let collapsedQuestionCount = 6
    static let projectColumns = 3

    var store: DeskStore
    var lang: LanguageManager
    var sideInset: CGFloat
    var onOpen: (URL) -> Void
    /// A reply and the Claude Desktop session it answers.
    var onReply: (String, String) -> Void = { _, _ in }
    var showsProjects = false
    var onShowProjects: (Bool) -> Void = { _ in }

    /// Height of `header(now:)` before text growth.
    static var headerHeight: CGFloat { 32 + IslandTextScale.lineGrowth }

    @State private var showsAllItems = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(spacing: 0) {
                header(now: context.date)
                ScrollView(.vertical) {
                    if showsProjects, case let .loaded(desk) = store.result {
                        VStack(alignment: .leading, spacing: 0) {
                            errorsBox(desk.errors + (store.lastProducerError.map { [$0] } ?? []))
                            ProjectsTimelineView(store: store, lang: lang, sideInset: sideInset, onOpen: onOpen)
                        }
                    } else {
                        content(now: context.date)
                            .padding(.bottom, 8)
                    }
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
            if let desk = store.desk {
                if let builtAt = desk.builtAt {
                    Text(lang.t("desk.updated", Self.relativeAge(builtAt, now: now)))
                        .font(.system(size: 12 + IslandTextScale.offset, weight: .regular))
                        .foregroundStyle(V6Palette.paper.opacity(0.6))
                }
                if desk.builtAt.map({ now.timeIntervalSince($0) > DeskStore.staleAfter }) ?? true {
                    Text(lang.t("desk.stale"))
                        .font(.system(size: 12 + IslandTextScale.offset, weight: .semibold))
                        .foregroundStyle(IslandDesignPalette.Status.waitingForAnswer)
                }
            }
            Spacer(minLength: 0)
            if store.isRefreshing {
                ProgressView()
                    .controlSize(.mini)
                    .tint(.white.opacity(0.6))
            }
            viewSwitch
        }
        .padding(.horizontal, sideInset)
        .frame(height: 28)
    }

    private var viewSwitch: some View {
        HStack(spacing: 2) {
            viewSwitchButton(lang.t("desk.view.needsYou"), selected: !showsProjects) { onShowProjects(false) }
            viewSwitchButton(lang.t("desk.view.projects"), selected: showsProjects) { onShowProjects(true) }
        }
        .padding(2)
        .background(V6Palette.paper.opacity(0.06), in: Capsule())
    }

    private func viewSwitchButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11 + IslandTextScale.offset, weight: .semibold))
                .foregroundStyle(V6Palette.paper.opacity(selected ? 0.9 : 0.5))
                .padding(.horizontal, 9)
                .padding(.vertical, 2)
                .background(V6Palette.paper.opacity(selected ? 0.12 : 0), in: Capsule())
        }
        .buttonStyle(.plain)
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
                errorsBox(desk.errors + (store.lastProducerError.map { [$0] } ?? []))
                needsYouSection(desk, hasErrors: !desk.errors.isEmpty || store.lastProducerError != nil)
                projectSection(desk.projects)
                footer(desk)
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

    @ViewBuilder
    private func errorsBox(_ errors: [String]) -> some View {
        if !errors.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                    Text(error)
                        .font(.system(size: 12 + IslandTextScale.offset, weight: .medium))
                        .foregroundStyle(IslandDesignPalette.Status.waitingForApproval)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                IslandDesignPalette.Status.waitingForApproval.opacity(0.1),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .padding(.horizontal, sideInset)
            .padding(.top, 6)
        }
    }

    // MARK: - Needs you

    @ViewBuilder
    private func needsYouSection(_ desk: DeskFile, hasErrors: Bool) -> some View {
        let items = Self.needsYouItems(desk)
        if items.isEmpty {
            if !hasErrors {
                caughtUp(desk)
            }
        } else {
            sectionTitle(lang.t("desk.section.needsYou"), count: items.count)
            let shown = showsAllItems ? items : Self.collapsed(items)
            ForEach(shown) { item in
                DeskItemRow(
                    item: item,
                    isNext: item.id == items.first?.id,
                    onReply: onReply,
                    sideInset: sideInset,
                    lang: lang,
                    canStartSessions: Self.canStartClaudeSessions,
                    onOpen: onOpen
                )
            }
            if Self.collapsed(items).count < items.count {
                Button {
                    showsAllItems.toggle()
                } label: {
                    Text(showsAllItems ? lang.t("desk.showFewer") : lang.t("desk.showAll", items.count))
                        .font(.system(size: 12 + IslandTextScale.offset, weight: .medium))
                        .foregroundStyle(V6Palette.paper.opacity(0.6))
                        .padding(.horizontal, sideInset)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func caughtUp(_ desk: DeskFile) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark")
                .font(.system(size: 15 + IslandTextScale.offset, weight: .bold))
                .foregroundStyle(IslandDesignPalette.Status.completed)
                .frame(width: 36 + IslandTextScale.offset * 2, height: 36 + IslandTextScale.offset * 2)
                .background(
                    IslandDesignPalette.Status.completed.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
            VStack(alignment: .leading, spacing: 3) {
                Text(lang.t("desk.caughtUp.title"))
                    .font(.system(size: 15 + IslandTextScale.offset, weight: .semibold))
                    .foregroundStyle(V6Palette.paper)
                Text(lang.t("desk.caughtUp.body", desk.running.count, desk.inReview))
                    .font(.system(size: 12 + IslandTextScale.offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, sideInset)
        .padding(.vertical, 16)
    }

    // MARK: - Projects

    @ViewBuilder
    private func projectSection(_ projects: [DeskFile.Project]) -> some View {
        if !projects.isEmpty {
            Rectangle()
                .fill(V6Palette.paper.opacity(0.1))
                .frame(height: 1)
                .padding(.horizontal, sideInset)
                .padding(.top, 10)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(lang.t("desk.section.projects"))
                    .font(.system(size: 13.5 + IslandTextScale.offset, weight: .semibold))
                    .foregroundStyle(V6Palette.paper)
                Text(lang.t("desk.projects.caption"))
                    .font(.system(size: 11.5 + IslandTextScale.offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, sideInset)
            .padding(.top, 12)
            .padding(.bottom, 10)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: Self.projectColumns),
                alignment: .leading,
                spacing: 14
            ) {
                ForEach(projects, id: \.id) { project in
                    projectCell(project)
                }
            }
            .padding(.horizontal, sideInset)
        }
    }

    private func projectCell(_ project: DeskFile.Project) -> some View {
        let merged = project.prs.map(Self.mergedFraction) ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(project.name)
                    .font(.system(size: 12.5 + IslandTextScale.offset, weight: .medium))
                    .foregroundStyle(V6Palette.paper)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                projectCount(project)
            }
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    Rectangle().fill(IslandDesignPalette.Status.completed)
                        .frame(width: geometry.size.width * merged)
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 4)
            .background(V6Palette.paper.opacity(0.1))
            .clipShape(Capsule())
        }
    }

    private func projectCount(_ project: DeskFile.Project) -> some View {
        let needsYou = project.prs?.needsYou ?? project.waiting
        let base: Text = if let prs = project.prs {
            Text("\(prs.merged) / \(prs.merged + prs.open)")
        } else {
            Text(lang.t("desk.project.sessions", project.total - project.done))
        }
        return (base.foregroundColor(V6Palette.paper.opacity(0.6))
            + (needsYou > 0
                ? Text(" · \(needsYou)").foregroundColor(IslandDesignPalette.Status.waitingForAnswer)
                : Text("")))
            .font(.system(size: 11.5 + IslandTextScale.offset).monospacedDigit())
            .lineLimit(1)
            .fixedSize()
    }

    // MARK: - Footer

    private func footer(_ desk: DeskFile) -> some View {
        HStack(spacing: 12) {
            if desk.staleTotal > 0, let url = Self.staleSearchURL {
                Button { onOpen(url) } label: {
                    Text(lang.t("desk.footer.stale", desk.staleTotal))
                        .foregroundStyle(V6Palette.paper.opacity(0.72))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            Text(Self.joined([
                desk.inReview > 0 ? lang.t("desk.footer.inReview", desk.inReview) : nil,
                desk.reviewsMore > 0 ? lang.t("desk.footer.moreReviews", desk.reviewsMore) : nil,
            ]))
            .foregroundStyle(V6Palette.paper.opacity(0.6))
            .lineLimit(1)
        }
        .font(.system(size: 12 + IslandTextScale.offset))
        .padding(.horizontal, sideInset)
        .padding(.top, 16)
    }

    private func sectionTitle(_ title: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 13.5 + IslandTextScale.offset, weight: .semibold))
                .foregroundStyle(V6Palette.paper)
            Text("\(count)")
                .font(.system(size: 13 + IslandTextScale.offset, weight: .semibold).monospacedDigit())
                .foregroundStyle(IslandDesignPalette.Status.waitingForAnswer)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, sideInset)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    // MARK: - Needs you model

    /// Everything waiting on the user, one verb each: blocked agents first,
    /// then PRs to merge, then PRs to fix, then PRs to open, then reviews.
    static func needsYouItems(_ desk: DeskFile) -> [DeskItem] {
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
                sessionId: question.sessionId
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
                openURL: URL(string: pr.url)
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
                primary: reviewSessionURL(for: review).map { .init(verb: .review, url: $0) },
                more: URL(string: review.url).map { [.init(verb: .openOnGitHub, url: $0)] } ?? [],
                openURL: URL(string: review.url)
            )
        }
        return items
    }

    static func collapsed(_ items: [DeskItem]) -> [DeskItem] {
        var questions = 0
        return items.filter { item in
            guard item.kind == .question else { return true }
            questions += 1
            return questions <= collapsedQuestionCount
        }
    }

    // MARK: - Helpers

    /// Height of the Projects view: the timeline, or the load notice when the file did not load.
    static func projectsHeight(for result: DeskLoadResult, producerError: String?) -> CGFloat {
        guard case let .loaded(desk) = result else {
            return estimatedHeight(for: result, producerError: producerError)
        }
        let errorCount = desk.errors.count + (producerError == nil ? 0 : 1)
        let errors = errorCount > 0 ? 14 + CGFloat(errorCount) * (36 + 2 * IslandTextScale.lineGrowth) : 0
        return headerHeight + min(errors + ProjectsTimelineView.estimatedHeight(for: result), maxHeight)
    }

    /// Rough height for the panel window, which is sized before SwiftUI lays
    /// out. Matches the paddings above; the list scrolls past `maxHeight`.
    static func estimatedHeight(for result: DeskLoadResult, producerError: String?) -> CGFloat {
        let line = IslandTextScale.lineGrowth
        let header = headerHeight
        let producerErrorHeight: CGFloat = producerError == nil ? 0 : 50
        guard case let .loaded(desk) = result else {
            let noticeHeight: CGFloat = if case .unreadable = result { 120 } else { 60 }
            return header + noticeHeight + producerErrorHeight
        }
        var body: CGFloat = 0
        let errorCount = desk.errors.count + (producerError == nil ? 0 : 1)
        if errorCount > 0 { body += 14 + CGFloat(errorCount) * (36 + 2 * line) }
        let items = needsYouItems(desk)
        if items.isEmpty {
            body += 70 + 2 * line
        } else {
            let shown = collapsed(items)
            let withChoices = shown.filter { !$0.choices.isEmpty }.count
            body += 36 + line + CGFloat(shown.count) * (56 + 2 * line) + CGFloat(withChoices) * (30 + line)
                + (items.count > shown.count ? 30 + line : 0)
        }
        if !desk.projects.isEmpty {
            let gridRows = (desk.projects.count + projectColumns - 1) / projectColumns
            body += 62 + line + CGFloat(gridRows) * (32 + line) + CGFloat(max(0, gridRows - 1)) * 14
        }
        body += 40 + line
        return header + min(body + 12, maxHeight)
    }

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

    /// The bar's filled share: merged PRs out of merged plus open.
    static func mergedFraction(_ prs: DeskFile.PullRequestCounts) -> CGFloat {
        let total = max(0, prs.merged) + max(0, prs.open)
        guard total > 0 else { return 0 }
        return CGFloat(max(0, prs.merged)) / CGFloat(total)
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

    func visiblePrimary(canStartSessions: Bool) -> Action? {
        primary.flatMap { canStartSessions || !$0.verb.startsSession ? $0 : nil }
    }

    func menuActions(canStartSessions: Bool) -> [Action] {
        more.filter { canStartSessions || !$0.verb.startsSession }
    }
}

private struct DeskItemRow: View {
    let item: DeskItem
    /// The first row, the next thing to do, is the only one with a filled amber button.
    let isNext: Bool
    let onReply: (String, String) -> Void
    let sideInset: CGFloat
    let lang: LanguageManager
    let canStartSessions: Bool
    let onOpen: (URL) -> Void

    @State private var isHovering = false

    private var offset: CGFloat { IslandTextScale.offset }

    var body: some View {
        HStack(spacing: 12) {
            kindTile
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13.5 + offset, weight: .regular))
                    .foregroundStyle(V6Palette.paper)
                    .lineLimit(1)
                    .truncationMode(.tail)
                metaText
                    .font(.system(size: 11.5 + offset))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let sessionId = item.sessionId, !item.choices.isEmpty {
                    DeskChoiceButtons(choices: item.choices, emphasizeFirst: isNext) { onReply($0, sessionId) }
                        .padding(.top, 6)
                }
            }
            Spacer(minLength: 8)
            if let primary = visiblePrimary {
                Button { onOpen(primary.url) } label: {
                    Text(label(for: primary.verb))
                        .font(.system(size: 12.5 + offset, weight: .medium))
                        .foregroundStyle(isNext ? Color(red: 0.17, green: 0.13, blue: 0.06) : V6Palette.paper)
                        .frame(minWidth: 52 + offset * 4)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            isNext
                                ? IslandDesignPalette.Status.waitingForAnswer
                                : V6Palette.paper.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }
            moreMenu
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(V6Palette.paper.opacity(isHovering ? 0.06 : 0))
        )
        .padding(.horizontal, max(0, sideInset - 10))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture {
            if let url = item.openURL { onOpen(url) }
        }
    }

    private var visiblePrimary: DeskItem.Action? { item.visiblePrimary(canStartSessions: canStartSessions) }

    private var menuActions: [DeskItem.Action] { item.menuActions(canStartSessions: canStartSessions) }

    /// Kept in the layout while hidden so the row never shifts when the pointer enters it.
    @ViewBuilder
    private var moreMenu: some View {
        let actions = menuActions
        Menu {
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                Button(label(for: action.verb)) { onOpen(action.url) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12 + offset, weight: .semibold))
                .foregroundStyle(V6Palette.paper.opacity(0.72))
                .frame(width: 26 + offset, height: 26 + offset)
                .background(V6Palette.paper.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .opacity(isHovering && !actions.isEmpty ? 1 : 0)
        .allowsHitTesting(isHovering && !actions.isEmpty)
        .accessibilityLabel(lang.t("desk.menu.more"))
    }

    private var kindTile: some View {
        let isWaiting = item.kind == .question
        let symbol = switch item.kind {
        case .question: "questionmark.bubble"
        case .pullRequest: "arrow.triangle.pull"
        case .review: "eye"
        }
        return Image(systemName: symbol)
            .font(.system(size: 12 + offset, weight: .semibold))
            .foregroundStyle(isWaiting ? IslandDesignPalette.Status.waitingForAnswer : V6Palette.paper.opacity(0.72))
            .frame(width: 26 + offset, height: 26 + offset)
            .background(
                (isWaiting ? IslandDesignPalette.Status.waitingForAnswer.opacity(0.14) : V6Palette.paper.opacity(0.07)),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
    }

    private var metaText: Text {
        switch item.meta {
        case let .question(project, session, hours):
            return Text(DeskPanelView.joined([project, session, lang.t("desk.meta.waiting", DeskPanelView.compactAge(hours: hours))]))
        case let .pullRequest(ref, reason):
            return Text(ref).font(.system(size: 11.5 + offset, design: .monospaced))
                + Text(" · " + reasonText(reason))
        case let .review(ref, author, hours):
            return Text(ref).font(.system(size: 11.5 + offset, design: .monospaced))
                + Text(" · " + DeskPanelView.joined([author, hours.map { DeskPanelView.compactAge(hours: $0) }]))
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

    private func label(for verb: DeskItem.Verb) -> String {
        switch verb {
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

/// A session's own reply choices as buttons. The first is its recommendation.
struct DeskChoiceButtons: View {
    let choices: [String]
    let emphasizeFirst: Bool
    let onPick: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                let filled = emphasizeFirst && index == 0
                Button { onPick(choice) } label: {
                    Text(choice)
                        .font(.system(size: 12 + IslandTextScale.offset, weight: .medium))
                        .foregroundStyle(filled ? Color(red: 0.17, green: 0.13, blue: 0.06) : V6Palette.paper)
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(
                            filled ? IslandDesignPalette.Status.waitingForAnswer : V6Palette.paper.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Amber counts on the tab bar: only what needs you.
struct DeskTabBadges: Equatable {
    var desk = 0
    var myPRs = 0
    var reviews = 0

    init() {}

    init(_ desk: DeskFile) {
        self.desk = DeskPanelView.needsYouItems(desk).count
        myPRs = desk.myPrs.filter(MyPRsPanelView.needsYou).count
        reviews = desk.reviews.count
    }
}
