import AppKit
import CoreGraphics
import Foundation
import OpenIslandCore

enum NotchStatus: Equatable {
    case closed
    case opened
    case popping
}

enum NotchOpenReason: Equatable {
    case click
    case hover
    case notification
    case boot
}

enum TrackedEventIngress {
    case bridge
    case rollout
}

// MARK: - v6 island preferences

/// What the closed island renders in the right slot. Chosen in the
/// Personalization tab; the pill layout only varies by content width.
enum IslandRightSlot: String, CaseIterable, Identifiable, Sendable {
    case count   // "×N" badge
    case agents  // colored dot stack, one per active agent tool
    case none    // pill collapses — useful if you just want the bars

    var id: String { rawValue }
}

/// What the closed island renders in the center label (external displays
/// only — on MacBook the physical notch covers this space so we suppress
/// the label regardless).
enum IslandCenterLabel: String, CaseIterable, Identifiable, Sendable {
    case sessionName  // e.g. "open-island"
    case agentAction  // e.g. "Claude · editing"
    case off

    var id: String { rawValue }
}

// MARK: - v8 island preferences

enum IslandAppearanceDisplayProfile: String, CaseIterable, Identifiable, Sendable {
    case notch
    case topBar

    var id: String { rawValue }
}

struct IslandAppearancePreferences: Equatable, Sendable {
    var rightSlot: IslandRightSlot = .count
    var centerLabel: IslandCenterLabel = .agentAction
    var usageDisplay: IslandUsageDisplay = .compact
    var sessionStateIndicator: IslandSessionStateIndicator = .pixel
    var sessionGroup: IslandSessionGroup = .none
    var sessionSort: IslandSessionSort = .attention
    var completedStaleThreshold: IslandCompletedStaleThreshold = .fiveMinutes
}

enum IslandUsageDisplay: String, CaseIterable, Identifiable, Sendable {
    case hidden
    case compact

    var id: String { rawValue }
}

enum IslandSessionStateIndicator: String, CaseIterable, Identifiable, Sendable {
    case pixel
    case animatedDot
    case bar
    case glyph
    case tint

    var id: String { rawValue }

    func timelineInterval(presence: IslandSessionPresence, isActionable: Bool) -> TimeInterval? {
        guard self == .animatedDot else { return nil }
        return presence == .running || isActionable ? 1.0 / 15.0 : nil
    }
}

enum IslandPanelTab: String, Sendable {
    case sessions
    case desk
    case reviews
    case pullRequests = "prs"
    case week
    case slots
}

enum IslandSessionGroup: String, CaseIterable, Identifiable, Sendable {
    case none
    case state
    case agent
    case project
    case sidebar

    var id: String { rawValue }
}

enum IslandSessionSort: String, CaseIterable, Identifiable, Sendable {
    case attention
    case lastUpdate

    var id: String { rawValue }
}

enum IslandCompletedStaleThreshold: String, CaseIterable, Identifiable, Sendable {
    case twoMinutes
    case fiveMinutes
    case tenMinutes
    case twentyMinutes
    case never

    var id: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .twoMinutes:    return 2 * 60
        case .fiveMinutes:   return 5 * 60
        case .tenMinutes:    return 10 * 60
        case .twentyMinutes: return 20 * 60
        case .never:         return .infinity
        }
    }
}

struct IslandSessionSection: Identifiable {
    let id: String
    let title: String
    let sessions: [AgentSession]
    /// Shows only its header until the user expands it.
    var isFolded = false
    /// Nesting level of a session started from another one in the list; absent for a top-level row.
    var depths: [String: Int] = [:]
    /// How many sessions in the list were started from this one.
    var childCounts: [String: Int] = [:]

    /// Moves each session that has a listed parent to sit under it, in the parent's section.
    static func nested(_ sections: [IslandSessionSection], parentOf: [String: String]) -> [IslandSessionSection] {
        let all = sections.flatMap(\.sessions)
        let ids = Set(all.map(\.id))
        var children: [String: [AgentSession]] = [:]
        var isChild = Set<String>()
        for session in all {
            guard let parent = parentOf[session.id], parent != session.id, ids.contains(parent) else { continue }
            var ancestor = parentOf[parent], hops = 0, loops = false
            while let current = ancestor, hops < 16 {
                if current == session.id { loops = true; break }
                ancestor = parentOf[current]
                hops += 1
            }
            if loops { continue }
            children[parent, default: []].append(session)
            isChild.insert(session.id)
        }
        guard !isChild.isEmpty else { return sections }
        return sections.compactMap { section in
            var rows: [AgentSession] = []
            var depths: [String: Int] = [:]
            var counts: [String: Int] = [:]
            func add(_ session: AgentSession, depth: Int) {
                rows.append(session)
                if depth > 0 { depths[session.id] = depth }
                let kids = children[session.id] ?? []
                if !kids.isEmpty { counts[session.id] = kids.count }
                for kid in kids { add(kid, depth: depth + 1) }
            }
            for session in section.sessions where !isChild.contains(session.id) { add(session, depth: 0) }
            guard !rows.isEmpty else { return nil }
            return IslandSessionSection(id: section.id, title: section.title, sessions: rows, isFolded: section.isFolded, depths: depths, childCounts: counts)
        }
    }
}
