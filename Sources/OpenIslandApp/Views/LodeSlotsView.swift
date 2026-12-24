import AppKit
import OpenIslandCore
import SwiftUI

/// The Slots tab: which branch each lode slot runs, whose session it is, and what is being recorded.
struct LodeSlotsView: View {
    static let maxHeight: CGFloat = 700
    static let rowGap: CGFloat = 6
    static var headingHeight: CGFloat { 24 + IslandTextScale.lineGrowth }
    static var rowHeight: CGFloat { 58 + 2 * IslandTextScale.lineGrowth }
    static var takeHeight: CGFloat { 36 + IslandTextScale.lineGrowth }

    var monitor: LodeSlotMonitor
    var owners: [Int: [AgentSession]]
    var lang: LanguageManager
    var sideInset: CGFloat
    var onOpen: (URL) -> Void
    var onJump: (AgentSession) -> Void

    private static var recordingTint: Color { V6LodeSlotsView.recordingTint }

    private var offset: CGFloat { IslandTextScale.offset }
    private var quiet: Color { V6Palette.paper.opacity(0.6) }

    var body: some View {
        let groups = Self.group(monitor.recordings, slots: monitor.slots)
        VStack(alignment: .leading, spacing: 0) {
            heading.frame(height: Self.headingHeight, alignment: .top)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Self.rowGap) {
                    ForEach(monitor.slots) { slot in
                        row(slot, takes: groups.bySlot[slot.number] ?? [], sessions: owners[slot.number] ?? [])
                    }
                    if !groups.other.isEmpty {
                        Text(lang.t("slots.offSlot"))
                            .font(.system(size: 12 + offset, weight: .semibold))
                            .foregroundStyle(quiet)
                            .frame(height: Self.headingHeight, alignment: .bottomLeading)
                        ForEach(groups.other) { offSlotTake($0) }
                    }
                }
                .padding(.bottom, DeskPanelView.fadeHeight)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .mask(DeskPanelView.bottomFade)
        }
        .padding(.horizontal, sideInset)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { monitor.refresh() }
    }

    private var heading: some View {
        HStack(spacing: 8) {
            if monitor.lastError == nil || !monitor.slots.isEmpty {
                Text(monitor.hasLoaded
                    ? lang.t("slots.summary", monitor.slots.filter(\.isRunning).count, monitor.slots.count)
                    : lang.t("slots.loading"))
                    .foregroundStyle(V6Palette.paper)
            }
            Spacer(minLength: 8)
            if let error = monitor.lastError {
                Text(error)
                    .foregroundStyle(IslandDesignPalette.Status.waitingForAnswer)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(error)
            }
        }
        .font(.system(size: 12 + offset, weight: .semibold))
    }

    private func row(_ slot: LodeSlot, takes: [LodeRecording], sessions: [AgentSession]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let isRecording = takes.contains { $0.phase == .recording }
        return HStack(spacing: 10) {
            Text("\(slot.number)")
                .font(.system(size: 14 + offset, weight: .semibold).monospacedDigit())
                .foregroundStyle(slot.isRunning ? V6Palette.paper : quiet)
                .frame(width: 18 + offset)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(Self.title(slot) ?? lang.t("slots.unbound"))
                        .font(.system(size: 13 + offset, weight: .medium))
                        .foregroundStyle(slot.isRunning ? V6Palette.paper : quiet)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help([slot.web?.path, slot.pyGPT?.path].compactMap { $0 }.joined(separator: "\n"))
                    Spacer(minLength: 6)
                    ForEach(takes.prefix(2)) { takeChip($0) }
                    if let url = slot.frontendURL, let port = url.port {
                        button(lang.t("slots.open", port)) { onOpen(url) }
                    }
                    if slot.isRunning {
                        button(lang.t("slots.logs")) { Self.revealLogs(slot.number) }
                    }
                }
                HStack(spacing: 10) {
                    stateLabel(slot)
                    if slot.isRunning || slot.state == .stopped {
                        ForEach(slot.services, id: \.name) { serviceDot($0) }
                    }
                    if let branch = Self.name(slot.pyGPT), slot.web != nil {
                        Text(branch.hasPrefix("py-gpt") ? branch : "py-gpt \(branch)")
                            .foregroundStyle(quiet)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 6)
                    if let session = sessions.first { ownerButton(session, more: sessions.count - 1) }
                }
                .font(.system(size: 11.5 + offset))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Self.rowHeight)
        .background(isRecording ? Self.recordingTint.opacity(0.08) : V6Palette.paper.opacity(slot.isRunning ? 0.06 : 0.02), in: shape)
        .overlay(shape.stroke(isRecording ? Self.recordingTint.opacity(0.4) : V6Palette.paper.opacity(0.08), lineWidth: 1))
        .contextMenu {
            Button(lang.t("slots.copyDown", slot.number)) { Self.copy("lode down \(slot.number)") }
            if let path = slot.web?.path { Button(lang.t("slots.copyWebPath")) { Self.copy(path) } }
            if let path = slot.pyGPT?.path { Button(lang.t("slots.copyPyGPTPath")) { Self.copy(path) } }
            Button(lang.t("slots.logs")) { Self.revealLogs(slot.number) }
        }
    }

    private func stateLabel(_ slot: LodeSlot) -> some View {
        let (key, tint): (String, Color) = switch slot.state {
        case .up: ("slots.state.up", IslandDesignPalette.Status.completed)
        case .partial: ("slots.state.partial", IslandDesignPalette.Status.waitingForAnswer)
        case .stopped: ("slots.state.stopped", quiet)
        case .down: ("slots.state.down", quiet)
        }
        let used = slot.state == .down
            ? slot.lastUsed.map { lang.t("slots.lastUsed", DeskPanelView.compactAge(hours: Date.now.timeIntervalSince($0) / 3600)) }
            : nil
        return Text(DeskPanelView.joined([lang.t(key), used])).foregroundStyle(tint).fixedSize()
    }

    private func serviceDot(_ service: LodeSlot.Service) -> some View {
        HStack(spacing: 4) {
            Group {
                switch service.state {
                case .listening: Circle().fill(IslandDesignPalette.Status.completed)
                case .stopped: Circle().fill(IslandDesignPalette.Status.waitingForAnswer)
                case .elsewhere: Circle().strokeBorder(V6Palette.paper.opacity(0.4), lineWidth: 1)
                }
            }
            .frame(width: 6, height: 6)
            Text(Self.shortName(service.name)).foregroundStyle(quiet).fixedSize()
        }
        .help(lang.t("slots.service.\(service.state.rawValue)", service.name + (service.port.map { " :\($0)" } ?? "")))
    }

    private func ownerButton(_ session: AgentSession, more: Int) -> some View {
        Button { onJump(session) } label: {
            HStack(spacing: 4) {
                Text(session.title).lineLimit(1).truncationMode(.tail)
                if more > 0 { Text("+\(more)").fixedSize() }
                Image(systemName: "arrow.up.right").font(.system(size: 9 + offset, weight: .semibold))
            }
            .foregroundStyle(IslandDesignPalette.Status.running)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(session.title)
    }

    @ViewBuilder
    private func takeChip(_ take: LodeRecording) -> some View {
        switch take.phase {
        case .recording:
            HStack(spacing: 5) {
                Circle().fill(Self.recordingTint).frame(width: 7, height: 7)
                Text("REC")
                Text(take.started, style: .timer).monospacedDigit()
            }
            .font(.system(size: 11.5 + offset, weight: .semibold))
            .foregroundStyle(Self.recordingTint)
            .fixedSize()
            .help(take.name)
        case .processing:
            chipText(lang.t("slots.take.processing"), take: take)
        case .failed:
            chipText(lang.t("slots.take.failed"), take: take)
        case .stopped:
            button(lang.t("slots.take.stopped")) { Self.reveal(take.raw) }.help(take.name)
        case .ready:
            button(lang.t("slots.take.ready")) { Self.reveal(take.video) }.help(take.name)
        }
    }

    private func chipText(_ text: String, take: LodeRecording) -> some View {
        Text(text)
            .font(.system(size: 11.5 + offset, weight: .medium))
            .foregroundStyle(take.phase == .failed ? Self.recordingTint : quiet)
            .fixedSize()
            .help(take.name)
    }

    private func offSlotTake(_ take: LodeRecording) -> some View {
        HStack(spacing: 8) {
            Text(take.name)
                .font(.system(size: 12.5 + offset))
                .foregroundStyle(V6Palette.paper)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(Self.address(take.url) ?? take.session)
                .font(.system(size: 11.5 + offset))
                .foregroundStyle(quiet)
                .lineLimit(1)
            Spacer(minLength: 6)
            takeChip(take)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.takeHeight)
        .background(V6Palette.paper.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5 + offset, weight: .medium))
                .foregroundStyle(V6Palette.paper)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(V6Palette.paper.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Model

    static func group(_ takes: [LodeRecording], slots: [LodeSlot]) -> (bySlot: [Int: [LodeRecording]], other: [LodeRecording]) {
        var bySlot: [Int: [LodeRecording]] = [:]
        var other: [LodeRecording] = []
        for take in takes {
            if let number = take.slotNumber(in: slots) {
                bySlot[number, default: []].append(take)
            } else {
                other.append(take)
            }
        }
        return (bySlot.mapValues { $0.filter { $0.phase == .recording } + $0.filter { $0.phase != .recording } }, other)
    }

    static func title(_ slot: LodeSlot) -> String? { name(slot.web) ?? name(slot.pyGPT) }

    static func name(_ binding: LodeSlot.Binding?) -> String? {
        binding.map { $0.branch ?? URL(fileURLWithPath: $0.path).lastPathComponent }
    }

    static func shortName(_ service: String) -> String {
        switch service {
        case "frontend": "fe"
        case "gateway": "gw"
        case "internal-mcp": "mcp"
        case "py-gpt": "gpt"
        case "backend": "be"
        case "memory-worker": "worker"
        default: service
        }
    }

    private static func address(_ url: String?) -> String? {
        guard let parsed = url.flatMap(URL.init(string:)), let host = parsed.host() else { return nil }
        return parsed.port.map { "\(host):\($0)" } ?? host
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private static func revealLogs(_ slot: Int) {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".lode/logs")
        let logs = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("slot\(slot)-") }
        if logs.isEmpty {
            NSWorkspace.shared.open(folder)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(logs)
        }
    }

    static func estimatedHeight(slots: [LodeSlot], recordings: [LodeRecording]) -> CGFloat {
        let other = CGFloat(group(recordings, slots: slots).other.count)
        let rows = CGFloat(slots.count) * (rowHeight + rowGap)
        let takes = other == 0 ? 0 : headingHeight + rowGap + other * (takeHeight + rowGap)
        return min(8 + headingHeight + rows + takes + DeskPanelView.fadeHeight, maxHeight)
    }
}
