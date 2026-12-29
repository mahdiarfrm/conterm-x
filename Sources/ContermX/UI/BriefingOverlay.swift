import SwiftUI

/// The "while you were away" card: everything the app noticed during an
/// absence, in one read, ordered by what deserves the eye first. Dismissing
/// marks it read — this is a summary, not an inbox, and it does not come
/// back for the same events.
struct BriefingOverlay: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var briefing = Briefing.shared

    var body: some View {
        BriefingCard(width: Theme.ui(560)) {
            VStack(spacing: 0) {
                header
                content
            }
        }
    }

    // MARK: Header

    private var header: some View {
        DropHeader(title: "While You Were Away", onClose: dismiss) {
            if !subtitle.isEmpty { DropContext(subtitle) }
        }
    }

    private var subtitle: String {
        let n = briefing.pending.count
        return [briefing.awaySpan >= 60 ? awayLabel : nil,
                n > 0 ? "\(n) thing\(n == 1 ? "" : "s") happened" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var awayLabel: String {
        let s = briefing.awaySpan
        if s < 3600 { return "\(Int(s / 60))m away" }
        if s < 86400 { return "\(Int(s / 3600))h away" }
        return "\(Int(s / 86400))d away"
    }

    private func dismiss() {
        Briefing.shared.markSeen()
        state.closeBriefing()
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        let groups = briefing.grouped
        let work = briefing.outstandingWork
        if groups.isEmpty && work.isEmpty {
            DropStatement(symbol: "moon.stars", title: "All quiet",
                          message: "No agents finished, nothing failed, nothing changed.")
        } else {
            DropBody(maxHeight: 480) {
                ForEach(Array(groups.enumerated()), id: \.element.kind) { i, group in
                    band(group.kind, group.events, order: i)
                }
                if !work.isEmpty { workBand(work, order: groups.count) }
            }
        }
    }

    private func band(_ kind: Briefing.Kind, _ events: [Briefing.Event],
                      order: Int) -> some View {
        DropSection(label: kind.label, count: events.count, order: order) {
            DropWell {
                ForEach(events) { event in
                    DropRow { eventRow(event, kind: kind) }
                }
            }
        }
    }

    private func eventRow(_ event: Briefing.Event, kind: Briefing.Kind) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Group {
                if let tool = event.tool.flatMap(AgentTool.init(rawValue:)) { AgentMark(tool: tool, size: 16) }
                else { Image(systemName: kind.glyph).font(.system(size: 13, weight: .medium)).foregroundStyle(color(kind)) }
            }
            .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(Drop.display(13, .medium))
                    .lineLimit(1)
                Text(event.message)
                    .font(Drop.display(12, .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(Self.relative.localizedString(for: event.at, relativeTo: Date()))
                .font(Drop.display(11, .regular))
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    /// What the agents left behind, read live. The events say an agent
    /// finished; this says whether its work is still sitting uncommitted.
    private func workBand(_ work: [WorktreeWatch.Snapshot], order: Int) -> some View {
        DropSection(label: "Unreviewed changes", count: work.count, order: order) {
            DropWell {
                ForEach(work, id: \.root) { snap in
                    DropRow(action: { state.closeBriefing(); state.review(snap.root) }) {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.triangle.pull")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text((snap.root as NSString).lastPathComponent)
                                    .font(Drop.display(13, .medium))
                                Text("\(snap.branch) · \(snap.summary)")
                                    .font(Drop.display(12, .regular))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func color(_ kind: Briefing.Kind) -> Color {
        switch kind {
        case .alert:   return Drop.bad
        case .plan:    return Drop.warn
        default:       return .secondary
        }
    }

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()
}
