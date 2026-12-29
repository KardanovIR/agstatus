//
//  LimitsPanel.swift
//  AgStatus
//
//  The agents' plan limits on the iPad's kanban board: one panel across all
//  three columns, one row per agent. The rules are in docs/design/ipad-kanban.md.
//

import SwiftUI

/// Every agent's limits in one panel, a row each, above the kanban's columns.
///
/// One surface and not a head per agent. Two heads side by side over three
/// columns would read as the headings of two of them. One under the other,
/// they took 58pt more than this does on an 11-inch iPad in landscape and 73
/// more in portrait. Its rows say what a head says and do what a head does:
/// who the agent is, how many sessions it has, every limit, and a press that
/// opens its thirty days of usage.
///
/// Handed only what it draws and made with `.equatable()`, as `HeadRows` is:
/// a hook event that changes none of it does not run it.
struct LimitsPanel: View {
    let heads: [AgentSummary]
    /// The board's width inside its gutters.
    let width: CGFloat
    /// The Dynamic Type factor: 1 at the default text size.
    let scale: CGFloat
    let now: Date

    /// A hundred points as the count's text grows, for the block that names
    /// an agent. Not `scale`, which is a title's growth: small text grows
    /// half as fast again, and a block scaled as a title had no room for
    /// "10 sessions" at the largest size, on a board with plenty.
    @ScaledMetric(relativeTo: .caption) private var textMetric: CGFloat = 100

    /// How far the first row stands from the panel's top edge and the last
    /// from its foot, over the air every row has.
    private static let inset: CGFloat = 3

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.head, style: .continuous)
        let grid = LimitsGrid(windows: heads.map(\.windows.count), width: width, scale: scale,
                              textScale: textMetric / 100)
        VStack(spacing: 0) {
            ForEach(heads) { head in
                LimitsRow(group: head,
                          grid: grid,
                          top: head.id == heads.first?.id ? Self.inset : 0,
                          bottom: head.id == heads.last?.id ? Self.inset : 0,
                          now: now)
                    .overlay(alignment: .top) {
                        // Two rows are two buttons, and nothing else says
                        // where one ends. Laid over where they meet, so it
                        // adds no height, and out of the way of a press.
                        if head.id != heads.first?.id {
                            Rectangle()
                                .fill(Theme.cardBorder)
                                .frame(height: 1)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
            }
        }
        .frame(width: width)
        .background(shape.fill(Theme.card))
        // A pressed row's surface runs to the panel's edge, and is cut to its
        // corners.
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.cardBorder).allowsHitTesting(false))
        // What `HeadRows` calls the same rows.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Plan limits")
    }
}

extension LimitsPanel: Equatable {
    /// Equal when it would be drawn the same: everything it is handed. The
    /// text size reaches it through its own metric, whatever this says.
    static func == (lhs: LimitsPanel, rhs: LimitsPanel) -> Bool {
        lhs.heads == rhs.heads && lhs.width == rhs.width && lhs.scale == rhs.scale && lhs.now == rhs.now
    }
}

/// How the panel lays its meters out, the same in every row, so that every
/// agent's bars start and end at the same places and two of them can be
/// compared at a glance.
///
/// Arithmetic on a width the board has measured, as `HeadForm` is and for
/// its reasons.
private struct LimitsGrid {
    /// The block at the left, which names the agent.
    let identity: CGFloat
    /// Between that block and the first meter, and between two meters.
    let gap: CGFloat
    /// How many meters stand side by side, and how wide each one is.
    let tracks: Int
    let track: CGFloat
    /// The value under its label rather than beside it (`LimitMeter`).
    let stacked: Bool

    /// The least a meter may be with its value beside its label, and at all.
    private static let besideMin: CGFloat = 290
    private static let trackMin = HeadForm.stripTrackMin

    /// `windows` is how many limits each agent reports. `scale` is the Dynamic
    /// Type factor, 1 at the default size, and `textScale` the same for the
    /// text that names the agents.
    ///
    /// As many tracks as the agent with the most limits has, while each
    /// track is at least `trackMin`. Past that the limits wrap inside their
    /// row: onto as few lines as there is room for, in as few tracks as
    /// those lines need. Six limits are then three over three, whose tracks
    /// can hold a value beside its label, and not five over one, whose
    /// cannot. An agent whose limits fit on one line keeps them on one.
    init(windows: [Int], width: CGFloat, scale: CGFloat, textScale: CGFloat) {
        let inner = max(0, width - 2 * HeadForm.padding)
        // Never less than at the default size. Below it the metric goes on
        // shrinking after the letters have stopped.
        let textScale = max(1, textScale)
        let beside = (identity: 170 * textScale, gap: CGFloat(24))
        let under = (identity: 158 * textScale, gap: CGFloat(20))

        func lines(_ count: Int, _ tracks: Int) -> Int { (count + tracks - 1) / tracks }
        let room = (inner - under.identity) / (Self.trackMin * scale + under.gap)
        let most = max(1, windows.max() ?? 1)
        let fit = min(most, max(1, Int(room.rounded(.down))))
        tracks = (1...fit).first { tracks in
            windows.allSatisfy { lines($0, tracks) == lines($0, fit) }
        } ?? fit

        let besideTrack = (inner - beside.identity) / CGFloat(tracks) - beside.gap
        stacked = besideTrack < Self.besideMin * scale
        identity = stacked ? under.identity : beside.identity
        gap = stacked ? under.gap : beside.gap
        track = max(0, (inner - identity) / CGFloat(tracks) - gap)
    }
}

/// One agent's row: who it is, how many sessions it has and its limits, all
/// over the surface that opens its usage.
private struct LimitsRow: View {
    @Environment(\.openUsage) private var openUsage
    let group: AgentSummary
    let grid: LimitsGrid
    /// The panel's own inset, in its first row and its last. Inside the row,
    /// so that it is part of the button.
    let top: CGFloat
    let bottom: CGFloat
    let now: Date

    var body: some View {
        HStack(spacing: 0) {
            // The line may run on into the gap, up to 8pt from the meters:
            // "10 sessions" and the chevron after it need 10pt more than the
            // narrower block has.
            line
                .frame(width: grid.identity + grid.gap - Theme.Space.xs, alignment: .leading)
                .padding(.trailing, Theme.Space.xs)
            limits
        }
        // The surface underneath is the row's one control, and everything
        // over it is closed to touches. It is not a button round the content
        // for the reason a head's is not (`AgentHead`): each meter is an
        // element VoiceOver reads on its own.
        .allowsHitTesting(false)
        .padding(.horizontal, HeadForm.padding)
        // 15pt of air in every row. Less of it is over the meters than under
        // them, because they start with a line of small capitals, which has
        // 3pt of its own above its letters, and end with a bar, which has
        // none: the hairline then stands midway between two rows' ink.
        .padding(.top, 7.5 - rise + top)
        .padding(.bottom, 7.5 + rise + bottom)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background { surface }
        // Read as one agent: who it is, then its limits.
        .accessibilityElement(children: .contain)
    }

    /// How far a row of meters stands above the middle of its air. A
    /// sentence in their place stands in the middle.
    private var rise: CGFloat { group.windows.isEmpty ? 0 : 1.5 }

    private var surface: some View {
        Button {
            openUsage(group.source)
        } label: {
            Color.clear
        }
        .buttonStyle(LimitsRowStyle())
        // A head's own words, in its order (`AgentHead`).
        .accessibilityLabel(group.summary)
        .accessibilityHint("Shows 30 days of usage")
        .accessibilitySortPriority(1)
        .accessibilityInputLabels(["\(group.name) usage", group.name])
    }

    /// The agent's mark and name, its count where it fits whole, and the
    /// chevron that says the row opens, as a head's line gives them.
    private var line: some View {
        HStack(spacing: 0) {
            AgentIdentity(source: group.source)
                .layoutPriority(1)
            if group.sessions > 0 {
                ViewThatFits(in: .horizontal) {
                    count.padding(.leading, Theme.Space.xs)
                    FitsAsNothing()
                }
            }
            Spacer(minLength: 0)
            UsageChevron()
        }
        .accessibilityHidden(true)
    }

    private var count: some View {
        Text(group.sessionCount)
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(Theme.textTertiary)
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder
    private var limits: some View {
        if group.windows.isEmpty {
            Text("No plan limits reported")
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(group.windows.rows(of: grid.tracks), id: \.first?.id) { row in
                    HStack(alignment: .top, spacing: grid.gap) {
                        ForEach(row) { window in
                            LimitMeter(sourceName: group.name, window: window, now: now, stacked: grid.stacked)
                                .frame(width: grid.track, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}

/// A row's surface, and the whole of its tap target. The panel is drawn under
/// it, so at rest it draws nothing. Under a finger it lifts to the raised
/// surface, as a head does, and only the pressed agent's row does.
private struct LimitsRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(configuration.isPressed ? Theme.raised : Color.clear)
            .contentShape(Rectangle())
    }
}
