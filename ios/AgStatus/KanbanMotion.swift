//
//  KanbanMotion.swift
//  AgStatus
//
//  How cards stand and move on the iPad's kanban board: one Layout over one
//  flat list of cards, and the modifiers that carry a card from one column to
//  another as one solid piece. Each non-obvious modifier has its reason beside
//  it; docs/design/ipad-kanban.md has the summary. Only the kanban uses this.
//

import SwiftUI

private struct CardSlotKey: LayoutValueKey {
    static let defaultValue = CardSlot()
}

// MARK: - The columns

/// Every card on the board in one container, in as many columns as `count`.
///
/// One Layout over one flat ForEach, not a stack per column: a card that
/// changes column then keeps its identity, its state and its place in the
/// view tree, and what changes is only where this puts it. A ForEach per
/// column makes it a different view, which fades out here and in there.
struct CardColumns: Layout {
    let count: Int
    /// One column's width (`BoardArrangement.track`).
    let track: CGFloat
    /// Between two columns.
    let columnGap: CGFloat
    /// Between two cards, less the lead each card carries above itself.
    let cardGap: CGFloat
    /// `ColumnPlaces.generation`…
    let generation: Int
    /// …and the same number on its way there. It is animated by whatever
    /// moves the cards, so it is short of `generation` exactly while they fly,
    /// and equal to it the rest of the time.
    private var step: Double

    init(count: Int, track: CGFloat, columnGap: CGFloat, cardGap: CGFloat, generation: Int) {
        self.count = max(1, count)
        self.track = track
        self.columnGap = columnGap
        self.cardGap = cardGap
        self.generation = generation
        step = Double(generation)
    }

    var animatableData: Double {
        get { step }
        set { step = newValue }
    }

    /// The height to report, easing from what is showing to what is needed
    /// while cards fly, on the very curve they fly on.
    ///
    /// The cards' positions are animated; a Layout's size is not. When the
    /// tallest column lost a card the content was shorter at once, and a
    /// board scrolled to its end was pulled back by the difference in one
    /// frame: every card jumped 103pt down, and the ones under the gap slid
    /// back up. Eased together, the cards under the gap do not move on screen
    /// at all. Nothing else is cached: `MeasuredOnce` already answers a
    /// card's size without measuring it, and caching sizes here as well
    /// changed no measurement.
    struct Cache {
        fileprivate var track: CGFloat = -1
        fileprivate var generation = -1
        fileprivate var target: CGFloat = -1
        fileprivate var from: CGFloat = 0
        fileprivate var fromStep = 0.0
        fileprivate var shown: CGFloat = 0
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    /// Kept: what is showing outlives the cards that have changed. (The
    /// default makes a new cache, and the height would never ease.)
    func updateCache(_ cache: inout Cache, subviews: Subviews) {}

    private func eased(_ height: CGFloat, _ cache: inout Cache) -> CGFloat {
        if cache.track != track {
            // The first pass, or a board re-cut to a new width: drawn.
            cache = Cache(track: track, generation: generation, target: height,
                          from: height, fromStep: step, shown: height)
        } else if height != cache.target || generation != cache.generation {
            // From whatever is showing, at rest or mid-flight.
            cache.from = cache.shown
            cache.fromStep = step
            cache.target = height
            cache.generation = generation
        }
        // No span — a message that added a line, or Reduce Motion — is drawn.
        let span = Double(generation) - cache.fromStep
        let progress = span > 0 ? min(1, max(0, (step - cache.fromStep) / span)) : 1
        cache.shown = cache.from + (cache.target - cache.from) * progress
        return cache.shown
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        var heights = Array(repeating: CGFloat(0), count: count)
        let offer = ProposedViewSize(width: track, height: nil)
        for subview in subviews {
            let slot = subview[CardSlotKey.self]
            let column = min(slot.column, count - 1)
            heights[column] += subview.sizeThatFits(offer).height + (slot.rank == 0 ? 0 : cardGap)
        }
        return CGSize(width: CGFloat(count) * track + CGFloat(count - 1) * columnGap,
                      height: eased(heights.max() ?? 0, &cache))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var y = Array(repeating: bounds.minY, count: count)
        let offer = ProposedViewSize(width: track, height: nil)
        // By rank, not by position in the ForEach, which is the store's order
        // and never changes when a card moves. Each slot is read ONCE: a read
        // is about a third of a microsecond, nothing once a card. Read in the
        // comparator instead, fifty cards cost 7% more instructions on a
        // message and 32% more on a move.
        let slots = subviews.map { $0[CardSlotKey.self] }
        for index in slots.indices.sorted(by: { slots[$0].rank < slots[$1].rank }) {
            let subview = subviews[index]
            let column = min(slots[index].column, count - 1)
            let height = subview.sizeThatFits(offer).height
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(column) * (track + columnGap), y: y[column]),
                          anchor: .topLeading,
                          proposal: ProposedViewSize(width: track, height: height))
            y[column] += height + cardGap
        }
    }
}

// MARK: - The movement

/// Set on an update in which the board moves cards, where the move is
/// animated; read inside each card.
private struct MovesCardsKey: TransactionKey {
    static let defaultValue = false
}

private extension Transaction {
    var movesCards: Bool {
        get { self[MovesCardsKey.self] }
        set { self[MovesCardsKey.self] = newValue }
    }
}

/// `.motion(_:value:)` for the columns: it yields to Reduce Motion, and also
/// marks the update, which `.animation(_:value:)` cannot.
private struct CardMoves: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let generation: Int

    func body(content: Content) -> some View {
        content.transaction(value: generation) { transaction in
            transaction.animation = reduceMotion ? nil : Self.animation
            transaction.movesCards = true
        }
    }

    /// No bounce. `.snappy`, which the board uses elsewhere, has one: over a
    /// 391pt column change it went 2pt past the column and took a quarter of
    /// a second to come back. This is `.snappy`'s own pace without it.
    static let animation = Animation.smooth(duration: 0.4)
}

extension View {
    /// On `CardColumns`: its cards move when the board's order changes, and
    /// at no other time. Nothing but the columns goes inside it: a heading's
    /// count in here would cross-fade.
    func movesCards(when generation: Int) -> some View {
        modifier(CardMoves(generation: generation))
    }

    /// On each card in `CardColumns`: it travels as one piece, and stands in
    /// `slot`. `lead` is the air it carries above itself for a jump.
    func travels(to slot: CardSlot, lift: Double, lead: CGFloat, id: JumpTarget) -> some View {
        self
            // INSIDE the group: the card's own contents take no part in a
            // move. Its words, tint, badge and height all change in the same
            // update as its column; animated, the old and new message are
            // drawn over each other (the group alone does not stop that).
            //
            // Asked of the mark, not of anything the card knows. Keyed on
            // the card's own slot, the OTHER cards that update changed —
            // after a reconnect, or two events in one pass — cross-fade.
            // Done always, the reader's own tap on a subagent list is
            // stripped too: the card is full height at once and the cards
            // under it slide over its rows.
            .transaction { if $0.movesCards { $0.animation = nil } }
            .padding(.top, lead)
            // OUTSIDE the transaction: this is what moves. SwiftUI animates
            // the position of each text and shape by itself, from the
            // transaction it finds there; the group resolves the card's
            // position once, up here, where the animation still is. Without
            // the group the transaction above stops the whole move: every
            // card is in its new place in one frame.
            .geometryGroup()
            // Outside the lead, so a jump comes to rest that far below the
            // edge (`BoardView.cardStack`).
            .id(id)
            // One column at a time for VoiceOver, top to bottom. A flat
            // container has no columns to read, and left to itself it goes
            // across them, row by row. A container, so a card's Focus button
            // stays after its card.
            .accessibilityElement(children: .contain)
            .accessibilitySortPriority(-Double(slot.column * 1000 + slot.rank))
            // A card that leaves is simply gone and its gap closes. Faded, a
            // card dismissed in flight keeps flying, over the cards closing
            // up behind it, with its words over theirs. A new card may fade,
            // because it is under them (`ColumnPlaces.lift`).
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
            .layoutValue(key: CardSlotKey.self, value: slot)
            .zIndex(lift)
    }
}
