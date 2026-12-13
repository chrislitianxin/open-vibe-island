import OpenIslandCore
import SwiftUI

/// The Desk's rounded surface: a list of rows on a slightly lighter plane.
struct DeskCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(V6Palette.paper.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// A pill button. The filled one is the step that finishes its row.
struct DeskPill: View {
    let title: String
    var filled = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12 + IslandTextScale.offset, weight: .medium))
                .foregroundStyle(filled ? V6Palette.ink : V6Palette.paper)
                .lineLimit(1)
                .padding(.horizontal, 13)
                .frame(height: Self.height)
                .background(
                    filled ? V6Palette.paper.opacity(isHovering ? 1 : 0.92) : V6Palette.paper.opacity(isHovering ? 0.1 : 0),
                    in: shape
                )
                .overlay(shape.strokeBorder(V6Palette.paper.opacity(filled ? 0 : 0.26), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }

    static var height: CGFloat { 26 + IslandTextScale.lineGrowth }

    // A stroked Capsule draws a tick where each end cap meets the straight edge.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Self.height / 2 - 1.5, style: .continuous)
    }
}

struct DeskChip: View {
    enum Tone { case good, needs, quiet }

    let text: String
    let tone: Tone

    var body: some View {
        Text(text)
            .font(.system(size: 11 + IslandTextScale.offset, weight: .medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 1.5)
            .background(color.opacity(tone == .quiet ? 0.12 : 0.16), in: Capsule())
            .fixedSize()
    }

    private var color: Color {
        switch tone {
        case .good: IslandDesignPalette.Status.completed
        case .needs: IslandDesignPalette.Status.waitingForAnswer
        case .quiet: V6Palette.paper.opacity(0.72)
        }
    }
}

/// One project in the strip: its name, how much of it needs you, and its PRs as one bar.
struct DeskProjectCell: View {
    let project: DeskBoard.ProjectRow?
    let title: String
    let detail: String
    let count: Int
    let isSelected: Bool
    let help: String
    let action: () -> Void

    @State private var isHovering = false

    private var offset: CGFloat { IslandTextScale.offset }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12.5 + offset, weight: .medium))
                        .foregroundStyle(V6Palette.paper)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 12.5 + offset, weight: .semibold).monospacedDigit())
                            .foregroundStyle(IslandDesignPalette.Status.waitingForAnswer)
                    }
                }
                Spacer(minLength: 6)
                if let project {
                    bar(project)
                } else {
                    Text(detail)
                        .font(.system(size: 11 + offset))
                        .foregroundStyle(V6Palette.paper.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: Self.width, height: DeskPanelView.stripHeight, alignment: .topLeading)
            .background(
                V6Palette.paper.opacity(isSelected ? 0.15 : (isHovering ? 0.09 : 0.055)),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    static var width: CGFloat { 168 + IslandTextScale.offset * 8 }

    private func bar(_ project: DeskBoard.ProjectRow) -> some View {
        let parts: [(count: Int, color: Color)] = [
            (project.merged, IslandDesignPalette.Status.completed.opacity(0.85)),
            (project.otherOpen, V6Palette.paper.opacity(0.32)),
            (project.needsYouPRs, IslandDesignPalette.Status.waitingForAnswer),
        ].filter { $0.count > 0 }
        let total = max(1, parts.reduce(0) { $0 + $1.count })
        return GeometryReader { geometry in
            let gaps = CGFloat(max(0, parts.count - 1)) * 2
            HStack(spacing: 2) {
                if parts.isEmpty {
                    Capsule().fill(V6Palette.paper.opacity(0.12))
                }
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(part.color)
                        .frame(width: max(3, (geometry.size.width - gaps) * CGFloat(part.count) / CGFloat(total)))
                }
            }
        }
        .frame(height: 5)
        .clipShape(Capsule())
    }
}

/// A PR row in a card: who or what it is, one status line, one button.
struct DeskCardRow: View {
    let item: DeskItem
    let lang: LanguageManager
    let canStartSessions: Bool
    let onOpen: (URL) -> Void
    let onReply: (String, String) -> Void

    @State private var isHovering = false

    private var offset: CGFloat { IslandTextScale.offset }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                badge
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 13 + offset, weight: .medium))
                        .foregroundStyle(V6Palette.paper)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if let chip = Self.chip(for: item, lang: lang) {
                            DeskChip(text: chip.text, tone: chip.tone)
                        }
                        Text(Self.detail(for: item, lang: lang))
                            .font(.system(size: 11.5 + offset))
                            .foregroundStyle(V6Palette.paper.opacity(0.6))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            .padding(.vertical, 7)
            .frame(minHeight: Self.height)
            ForEach(Array(Self.comments(for: item).enumerated()), id: \.offset) { _, comment in
                (Text(comment.place).font(.system(size: 10.5 + offset, design: .monospaced))
                    .foregroundColor(V6Palette.paper.opacity(0.5))
                    + Text("  " + comment.claim).foregroundColor(V6Palette.paper.opacity(0.75)))
                    .font(.system(size: 11.5 + offset))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(height: Self.commentHeight, alignment: .leading)
                    .padding(.leading, Self.badgeSize + 12)
                    .help(comment.claim)
            }
            if !Self.comments(for: item).isEmpty {
                Spacer().frame(height: 8)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .opacity(isHovering ? 1 : 0.97)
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

    static var height: CGFloat { 52 + 2 * IslandTextScale.lineGrowth }
    static var commentHeight: CGFloat { 18 + IslandTextScale.lineGrowth }
    static let badgeSize: CGFloat = 28

    static func rowHeight(for item: DeskItem) -> CGFloat {
        let count = comments(for: item).count
        return height + 1 + (count > 0 ? CGFloat(count) * commentHeight + 8 : 0)
    }

    @ViewBuilder
    private var trailing: some View {
        if let sessionId = item.sessionId, let choice = item.choices.first {
            DeskPill(title: choice, filled: true) { onReply(choice, sessionId) }
                .frame(maxWidth: 170)
        } else if let primary = item.visiblePrimary(canStartSessions: canStartSessions) {
            DeskPill(title: primary.verb == .addressFeedback ? lang.t("desk.verb.address") : primary.verb.label(lang), filled: item.primaryFinishes) { onOpen(primary.url) }
        }
    }

    // MARK: - Badge

    @ViewBuilder
    private var badge: some View {
        let style = Self.badge(for: item)
        ZStack {
            Circle().fill(style.color.opacity(0.18))
            if let symbol = style.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(style.color)
            } else {
                Text(style.initials)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(style.color)
            }
        }
        .frame(width: Self.badgeSize, height: Self.badgeSize)
        .accessibilityHidden(true)
    }

    struct Badge: Equatable {
        var symbol: String?
        var initials = ""
        var color: Color
    }

    static let avatarTints: [Color] = [
        Color(red: 0.73, green: 0.69, blue: 0.94),
        Color(red: 0.50, green: 0.83, blue: 0.71),
        Color(red: 0.94, green: 0.64, blue: 0.53),
        Color(red: 0.93, green: 0.61, blue: 0.73),
        Color(red: 0.56, green: 0.75, blue: 0.93),
        Color(red: 0.83, green: 0.82, blue: 0.78),
    ]

    static func badge(for item: DeskItem) -> Badge {
        let green = IslandDesignPalette.Status.completed
        let amber = IslandDesignPalette.Status.waitingForAnswer
        let quiet = V6Palette.paper.opacity(0.75)
        switch item.pullRequestAction {
        case .merge: return Badge(symbol: "arrow.triangle.merge", color: green)
        case .fixChecks, .resolveConflict: return Badge(symbol: "exclamationmark.triangle", color: amber)
        case .addressReview: return Badge(symbol: "text.bubble", color: amber)
        case .unreviewedDraft: return Badge(symbol: "pencil", color: quiet)
        case .inReview: return Badge(symbol: "clock", color: quiet)
        case .requestReview, .other: return Badge(symbol: "arrow.up.right", color: quiet)
        case nil:
            let name = item.author ?? ""
            let seed = name.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 9973 }
            return Badge(initials: initials(name), color: avatarTints[seed % avatarTints.count])
        }
    }

    /// Two letters for a GitHub login: the first, and the first after a separator or the second.
    static func initials(_ login: String) -> String {
        let parts = login.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).filter { !$0.isEmpty }
        guard let first = parts.first else { return "?" }
        let second = parts.count > 1 ? parts[1].prefix(1) : first.dropFirst().prefix(1)
        return (first.prefix(1) + second).uppercased()
    }

    // MARK: - Status line

    static func chip(for item: DeskItem, lang: LanguageManager) -> (text: String, tone: DeskChip.Tone)? {
        guard item.kind == .review else { return nil }
        if item.reviewing { return (lang.t("desk.review.running"), .quiet) }
        if let result = item.result, result.stale != true {
            let drafted = result.drafted ?? 0
            return drafted > 0 ? (lang.t("desk.review.drafted", drafted), .needs) : (lang.t("desk.review.clean"), .good)
        }
        switch item.track {
        case .requested: return item.result?.stale == true ? (lang.t("desk.track.rereview"), .needs) : (lang.t("desk.track.requested"), .needs)
        case .notReady: return (lang.t("desk.track.notReady"), .quiet)
        case .rereview: return (lang.t("desk.track.rereview"), .needs)
        case .replied: return (lang.t("desk.track.replied"), .needs)
        case .pending: return (lang.t("desk.track.pending"), .needs)
        case .changesRequested: return (lang.t("desk.track.changes"), .quiet)
        case .commented: return (lang.t("desk.track.commented"), .quiet)
        case .approved: return (lang.t("desk.track.approved"), .good)
        case .merged: return (lang.t("desk.track.merged"), .good)
        case .closed: return (lang.t("desk.track.closed"), .quiet)
        case nil: return nil
        }
    }

    /// What the status chip does not say: why it is your move, what blocks the merge, or how long ago.
    static func trackNote(for item: DeskItem, lang: LanguageManager) -> String? {
        switch item.track {
        case let .notReady(why): lang.t(why == "draft" ? "desk.track.note.draft" : "desk.track.note.checks")
        case let .rereview(requested): lang.t(requested ? "desk.track.note.requested" : "desk.track.note.commits")
        case let .replied(count): lang.t("desk.track.note.replied", count)
        case .pending: lang.t("desk.track.note.pending")
        case let .approved(blocker):
            switch blocker {
            case "conflict": lang.t("desk.reason.conflict")
            case "checks": lang.t("desk.track.note.checks")
            case "changes": lang.t("desk.track.note.otherChanges")
            case "approvals": lang.t("desk.track.note.approvals")
            default: nil
            }
        case .requested, .changesRequested, .commented, .merged, .closed, nil: nil
        }
    }

    static func detail(for item: DeskItem, lang: LanguageManager) -> String {
        switch item.meta {
        case let .pullRequest(ref, reason):
            let idle = reason == .inReview ? item.idleDays.map { lang.t("desk.reason.idle", DeskPanelView.compactAge(hours: $0 * 24)) } : nil
            return DeskPanelView.joined([ref, reasonText(reason, lang: lang), idle])
        case let .review(ref, author, hours):
            let age = hours.map { DeskPanelView.compactAge(hours: $0) }
            let note = item.result?.stale == true && item.track == .requested
                ? lang.t("desk.review.newCommits")
                : trackNote(for: item, lang: lang)
            return DeskPanelView.joined(note.map { [$0, author, ref] } ?? [author, ref, age])
        case .question:
            return ""
        }
    }

    static func reasonText(_ reason: DeskItem.PullRequestAction, lang: LanguageManager) -> String {
        switch reason {
        case .merge: lang.t("desk.reason.merge")
        case .fixChecks: lang.t("desk.reason.fixChecks")
        case .resolveConflict: lang.t("desk.reason.conflict")
        case .addressReview: lang.t("desk.reason.address")
        case .requestReview: lang.t("desk.reason.requestReview")
        case .inReview: lang.t("desk.reason.inReview")
        case .unreviewedDraft: lang.t("desk.reason.unreviewedDraft")
        case .other: lang.t("desk.reason.other")
        }
    }

    /// The drafted comments of a review whose result still matches the PR.
    static func comments(for item: DeskItem) -> [(place: String, claim: String)] {
        guard item.kind == .review, !item.reviewing, let result = item.result, result.stale != true else { return [] }
        return (result.comments ?? []).prefix(3).map { comment in
            let file = comment.file.split(separator: "/").last.map(String.init) ?? comment.file
            let line = comment.line.flatMap { $0.isEmpty ? nil : ":" + $0 } ?? ""
            return (file + line, comment.claim)
        }
    }
}
