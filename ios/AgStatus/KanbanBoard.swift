//
//  KanbanBoard.swift
//  AgStatus
//
//  The iPad's kanban board as views: the three headings fixed above the cards,
//  with what an empty column says, and the headings VoiceOver reads in their
//  place, which stand among the cards. The cards are placed and moved by
//  KanbanMotion.swift, and BoardView puts the board together. The rules are in
//  docs/design/ipad-kanban.md.
//

import SwiftUI

/// How many cards in progress are silent at a time, asked of the board as it
/// was last drawn.
///
/// A card goes stale on the clock alone, with no update to draw the board
/// again, so a heading asks this every half minute. It is a question and not
/// a list of times, which every report would change, running the heading for
/// each. Always equal, as two `BoardAction`s of one name are: every pass's
/// asks the same thing, so the one a heading holds answers as the newest would.
struct SilentCards: Equatable {
    let count: (Date) -> Int

    static func == (lhs: SilentCards, rhs: SilentCards) -> Bool { true }

    /// How often a heading asks, which is as often as a card looks at its own
    /// clock (`SessionCardView`).
    static let clock: TimeInterval = 30
}

/// A column's count, kept true between updates: In progress's asks how many
/// of its cards have gone silent on a clock of its own. No other column's
/// count depends on the time.
private struct TimedCount<Content: View>: View {
    let count: LaneCount
    let silent: SilentCards
    @ViewBuilder let content: (LaneCount) -> Content

    var body: some View {
        if count.lane == .inProgress {
            TimelineView(.periodic(from: .now, by: SilentCards.clock)) { context in
                content(count.with(silent: silent.count(context.date)))
            }
        } else {
            content(count)
        }
    }
}

// MARK: - The headings

/// A column's heading: its title, what it counts, which of its cards cannot
/// be read without scrolling, and the rule its column hangs from. Under the
/// rule, what the column says while it is empty.
///
/// Fixed above the scroll, so it stays whatever is scrolled. That puts all
/// three before every card, where VoiceOver would read them, so they are
/// hidden from it: the headings it reads stand in the columns
/// (`SpokenHeading`).
///
/// Neutral, always. The Needs you column is the alarm, and a red heading over
/// red cards would be a second one. With cards in it, its count takes the
/// title's size, weight and ink, to be read across a desk. With none, on a
/// board that can know that, the title steps back to tertiary: the brightest
/// words over an empty alarm column must not be "Needs you".
///
/// Handed only what it draws and made with `.equatable()`, as `ProjectLabel`
/// is. It reads its column's edge counts itself (`CardSight`), so a card
/// scrolled past an edge runs this and not the board.
struct ColumnHeading: View, Equatable {
    @Environment(\.colorSchemeContrast) private var contrast

    let count: LaneCount
    /// One column's width.
    let width: CGFloat
    /// Whether the board can say that a column is empty: the stream is live,
    /// or the demo runs. While it reconnects an empty column means nothing.
    let known: Bool
    /// Whether a new count is drawn rolling to its value: the cards' own rule
    /// (`MoveGate`).
    let rolls: Bool
    let silent: SilentCards
    let sight: CardSight

    static func == (lhs: ColumnHeading, rhs: ColumnHeading) -> Bool {
        lhs.count == rhs.count && lhs.width == rhs.width && lhs.known == rhs.known && lhs.rolls == rhs.rolls
            && lhs.silent == rhs.silent && lhs.sight === rhs.sight
    }

    /// From the limits to the headings.
    static let top: CGFloat = 13
    /// From a heading's line to its rule.
    private static let ruleGap: CGFloat = 5
    /// In from the column's edge, where a card's corner has rounded away: a
    /// project's label stands as far in.
    private static let inset: CGFloat = 2

    private var lane: Lane { count.lane }
    private var isEmpty: Bool { known && count.cards == 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.ruleGap) {
            TimedCount(count: count, silent: silent) { line($0) }
            Rectangle()
                .fill(contrast == .increased ? Self.increasedRule : Theme.hairlineStrong)
                .frame(height: 1)
        }
        .frame(width: width)
        // Hung from the rule with no height of its own, so it takes no room
        // and stays put when the board scrolls. The cards are drawn after the
        // headings, so one in flight passes over it.
        .overlay(alignment: .bottomLeading) {
            if isEmpty {
                emptyLine
                    .fixedSize()
                    .frame(height: 0, alignment: .top)
            }
        }
        // Its words change in place, whatever animation an update arrives
        // in; only a count rolls, with an animation of its own. The group
        // keeps the heading in step with the board around it, which can move
        // it: a limits panel that grows, say.
        .transaction { $0.animation = nil }
        .geometryGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The heading's one line. When it is tight, the cards that are named
    /// and not counted go first, then the edge note. The title is never cut.
    private func line(_ count: LaneCount) -> some View {
        let note = sight[lane].note
        return ViewThatFits(in: .horizontal) {
            row(count, named: count.named, note: note)
            row(count, named: nil, note: note)
            row(count, named: nil, note: nil)
        }
        .lineLimit(1)
        .padding(.horizontal, Self.inset)
    }

    /// A flexible frame holds the title and the note apart, not a Spacer:
    /// that, beside a fixed figure, once had the board's root stack measure
    /// everything again on every update (`NeedsYouBar.endingInVerb`).
    private func row(_ count: LaneCount, named: String?, note: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                Text(lane.title)
                    .font(Self.titleFont)
                    .foregroundStyle(lane == .needsYou && isEmpty ? Theme.textTertiary : Theme.textPrimary)
                figures(count, named: named)
            }
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            if let note {
                Text(note)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize()
                    .padding(.leading, Theme.Space.xs)
            }
        }
    }

    /// "6", "6 · 1 no update", or "1 no update" where that is every card.
    @ViewBuilder
    private func figures(_ count: LaneCount, named: String?) -> some View {
        let counts = count.counted > 0
        if counts || named != nil {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if counts {
                    Text("\(count.counted)")
                        .font(lane == .needsYou ? Self.titleFont : .caption)
                        .foregroundStyle(lane == .needsYou ? Theme.textPrimary : Theme.textTertiary)
                        .contentTransition(.numericText(value: Double(count.counted)))
                        // The count's own, so it rolls and nothing beside it
                        // moves; and only for the board's news, never for a
                        // card gone silent on the clock (`LaneCount.rollsOn`).
                        .animation(rolls ? Self.roll : nil, value: count.rollsOn)
                }
                if let named {
                    Text(counts ? " · \(named)" : named)
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .monospacedDigit()
        }
    }

    private var emptyLine: some View {
        Text(lane.emptyLine)
            .font(.subheadline)
            .foregroundStyle(Theme.textTertiary)
            .padding(.leading, Self.inset)
            .padding(.top, Theme.Space.sm)
    }

    /// 16pt at the default text size.
    private static let titleFont = Font.callout.weight(.semibold)

    private static let roll = Animation.smooth(duration: KanbanMotion.roll)

    /// oklch(58% 0.012 155), what the web's emphatic hairline goes to under
    /// the same setting (`--ink-700`, public/tokens.css): 4.5:1 on the
    /// ground, where the standard rule is 1.9:1. It keeps its step above the
    /// cards' own raised edges.
    private static let increasedRule = Color(red: 0x75 / 255, green: 0x7C / 255, blue: 0x77 / 255)
}

/// A column's heading as VoiceOver reads it: the first thing in its column,
/// in the empty lead above its first card (`CardColumns`).
///
/// The Needs you heading also says what is blocked, in the bar's words, and
/// offers to bring the next blocked card, as a press of the bar does. The
/// bar is gone while every blocked card can be read, and this is there
/// whether it is or not.
///
/// Handed only what it says and made with `.equatable()`, as the heading it
/// stands in for is.
struct SpokenHeading: View, Equatable {
    let count: LaneCount
    /// `ColumnHeading.known`.
    let known: Bool
    /// What the bar says, for the Needs you heading; nil for the others, and
    /// while nothing is blocked.
    let alarm: NeedsYou.Face?
    let silent: SilentCards
    let onShow: BoardAction<Void>

    var body: some View {
        TimedCount(count: count, silent: silent) { count in
            Color.clear
                .accessibilityElement()
                .accessibilityLabel(count.spoken(known: known, alarm: alarm))
                .accessibilityAddTraits(.isHeader)
                .accessibilityActions {
                    if alarm != nil {
                        Button("Show next blocked") { onShow(()) }
                    }
                }
        }
    }
}
