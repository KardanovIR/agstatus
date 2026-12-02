//
//  KanbanMotion.swift
//  AgStatus
//
//  How cards stand and move on the iPad's kanban board: one Layout over one
//  flat list of cards, the modifiers that carry a card from one column to
//  another as one solid piece, the one rule for which changes move
//  (`MoveGate`), what waits for cards in flight (`CardFlights`), and what the
//  Layout's places say about which cards can be read (`CardSight`). Each
//  non-obvious modifier has its reason beside it; docs/design/ipad-kanban.md
//  has the summary. Only the kanban uses this.
//

import Observation
import QuartzCore
import SwiftUI

private struct CardSlotKey: LayoutValueKey {
    static let defaultValue = CardSlot()
}

// MARK: - The columns

/// Every card on the board in one container, in the board's three columns,
/// and at the head of each the heading VoiceOver reads before its cards.
///
/// One Layout over one flat ForEach, not a stack per column: a card that
/// changes column then keeps its identity, its state and its place in the
/// view tree, and what changes is only where this puts it. A ForEach per
/// column makes it a different view, which fades out here and in there.
///
/// The headings take no room. Each is laid in the lead its column's first
/// card carries above itself, which is empty, and a column with no cards
/// still has one.
struct CardColumns: Layout {
    /// One column's width (`Lane.column`).
    let track: CGFloat
    /// Between two columns.
    let columnGap: CGFloat
    /// Between two cards, less the lead each card carries above itself…
    let cardGap: CGFloat
    /// …which is this much.
    let lead: CGFloat
    /// Told where every card is put.
    let sight: CardSight
    /// `ColumnPlaces.generation`…
    let generation: Int
    /// …and the same number on its way there. It is animated by whatever
    /// moves the cards, so it is short of `generation` exactly while they fly,
    /// and equal to it the rest of the time.
    private var step: Double

    private static let count = Lane.allCases.count

    init(track: CGFloat, columnGap: CGFloat, cardGap: CGFloat, lead: CGFloat, sight: CardSight,
         generation: Int) {
        self.track = track
        self.columnGap = columnGap
        self.cardGap = cardGap
        self.lead = lead
        self.sight = sight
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
        // No span — a message that added a line, or a change drawn at once —
        // is drawn.
        let span = Double(generation) - cache.fromStep
        let progress = span > 0 ? min(1, max(0, (step - cache.fromStep) / span)) : 1
        cache.shown = cache.from + (cache.target - cache.from) * progress
        return cache.shown
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        var heights = Array(repeating: CGFloat(0), count: Self.count)
        let offer = ProposedViewSize(width: track, height: nil)
        for subview in subviews {
            let slot = subview[CardSlotKey.self]
            guard !slot.isHead else { continue }
            heights[slot.column] += subview.sizeThatFits(offer).height + (slot.rank == 0 ? 0 : cardGap)
        }
        return CGSize(width: CGFloat(Self.count) * track + CGFloat(Self.count - 1) * columnGap,
                      height: eased(heights.max() ?? 0, &cache))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var y = Array(repeating: bounds.minY, count: Self.count)
        var tops = Array(repeating: [CGFloat](), count: Self.count)
        let offer = ProposedViewSize(width: track, height: nil)
        // By rank, not by position in the ForEach, which is the store's order
        // and never changes when a card moves. Each slot is read ONCE: a read
        // is about a third of a microsecond, nothing once a card. Read in the
        // comparator instead, fifty cards cost 7% more instructions on a
        // message and 32% more on a move.
        let slots = subviews.map { $0[CardSlotKey.self] }
        for index in slots.indices.sorted(by: { slots[$0].rank < slots[$1].rank }) {
            let subview = subviews[index]
            let column = slots[index].column
            let x = bounds.minX + CGFloat(column) * (track + columnGap)
            if slots[index].isHead {
                subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                              proposal: ProposedViewSize(width: track, height: lead))
                continue
            }
            let height = subview.sizeThatFits(offer).height
            subview.place(at: CGPoint(x: x, y: y[column]), anchor: .topLeading,
                          proposal: ProposedViewSize(width: track, height: height))
            tops[column].append(y[column] - bounds.minY + lead)
            y[column] += height + cardGap
        }
        sight.place(tops, in: track)
    }
}

// MARK: - Which changes move

/// The one rule for what the kanban draws moving: a live change, in front of
/// a reader who has not asked for less motion. Everything else is drawn at
/// once, cards and headings alike.
///
/// A gate is how one pass of the board stands. The board keeps the one it
/// last drew with (in onChange, after the pass that changed it), and what a
/// pass changes may move only if its own gate and that one agree:
/// - the board is in front of the reader in both, so nothing that happened
///   while another screen or a sheet covered it, the app was away or the
///   stream was down is played back on the way in. A launch has no earlier
///   gate, and a reconnect brings its cards and the live stream in one update;
/// - no list has moved a card between the two (`SessionStore.listMoves`): a
///   pull to refresh, or a card put back, arrives on a live stream and is
///   still the board catching up. A frame that lands in the same update is
///   drawn with it;
/// - the board has the same shape in both: turned, resized or in another
///   text size, every card is re-cut, and that is drawn (`settles`).
struct MoveGate<Shape: Equatable>: Equatable {
    /// Whether the board is in front of the reader, on a live stream or in
    /// the demo (`BoardView.shownInFront`).
    let inFront: Bool
    /// `SessionStore.listMoves` as this pass was drawn.
    let lists: Int
    /// `BoardPlan.Shape`.
    let shape: Shape
    /// Reduce Motion is on.
    let still: Bool

    /// Whether what this pass changes is live: news to the reader, seen as it
    /// happens. `last` is the gate the board was last drawn with.
    func isLive(since last: MoveGate?) -> Bool {
        guard let last else { return false }
        return inFront && last.inFront && lists == last.lists && shape == last.shape
    }

    /// Whether it is drawn moving.
    func moves(since last: MoveGate?) -> Bool {
        isLive(since: last) && !still
    }
}

// MARK: - Cards in flight

/// When cards are in flight.
///
/// The board says when cards set off and how long they take. Two things ask
/// whether any are still flying, each at the moment it matters: a tap on
/// Focus or Resume, which would bring the wrong window forward if the card
/// under the finger is on its way somewhere else, and the store, which holds
/// back what the stream says until the cards have landed (`HeldFrames`).
///
/// A time and not a flag, so nothing has to run when a flight ends, and not
/// observed, so a flight redraws nothing.
@MainActor
final class CardFlights {
    /// When the last card to set off lands, by `now`.
    private(set) var landing: TimeInterval = 0

    /// The clock that flights are timed by, which animations run on too.
    static var now: TimeInterval { CACurrentMediaTime() }

    /// Cards have set off, and the last of them lands in `seconds`.
    func setOff(for seconds: TimeInterval) {
        landing = max(landing, Self.now + seconds)
    }

    /// Whether anything is in flight, as of now.
    var inFlight: Bool { Self.now < landing }
}

private struct CardFlightsKey: EnvironmentKey {
    static let defaultValue: CardFlights? = nil
}

extension EnvironmentValues {
    /// The kanban's cards in flight; nil off the kanban, where no card flies.
    var cardFlights: CardFlights? {
        get { self[CardFlightsKey.self] }
        set { self[CardFlightsKey.self] = newValue }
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

/// `.animation(_:value:)` for the columns: it moves only what the gate lets
/// move, tells `flights` that cards have set off, and marks the update, which
/// `.animation(_:value:)` cannot. With the gate closed it takes off whatever
/// animation the update came in, so the change is drawn.
private struct CardMoves: ViewModifier {
    let generation: Int
    let moves: Bool
    let flights: CardFlights

    func body(content: Content) -> some View {
        content
            .transaction(value: generation) { transaction in
                transaction.animation = moves ? Self.animation : nil
                transaction.movesCards = moves
            }
            .onChange(of: generation) {
                if moves { flights.setOff(for: Self.settles) }
            }
    }

    /// No bounce. `.snappy`, which the board uses elsewhere, has one: over a
    /// 391pt column change it went 2pt past the column and took a quarter of
    /// a second to come back. This is `.snappy`'s own pace without it.
    static let animation = Animation.smooth(duration: 0.4)

    /// How long until the last card is at rest. A spring's duration is not
    /// how long it takes: over 391pt this one is within a point at 0.52 s and
    /// still at 0.58.
    static let settles: TimeInterval = 0.6
}

extension View {
    /// On `CardColumns`: its cards move when the board's order changes, if
    /// this pass may move anything (`MoveGate`), and at no other time.
    /// Nothing but the columns goes inside it: a heading's count in here
    /// would cross-fade.
    func movesCards(when generation: Int, moves: Bool, flights: CardFlights) -> some View {
        modifier(CardMoves(generation: generation, moves: moves, flights: flights))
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
            .accessibilitySortPriority(slot.readingPriority)
            // A card that leaves is simply gone and its gap closes. Faded, a
            // card dismissed in flight keeps flying, over the cards closing
            // up behind it, with its words over theirs. A new card may fade,
            // because it is under them (`ColumnPlaces.lift`).
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
            .layoutValue(key: CardSlotKey.self, value: slot)
            .zIndex(lift)
    }

    /// On the heading VoiceOver reads for `lane`, in `CardColumns`: it stands
    /// at the head of its column and is read before the column's cards.
    func heads(_ lane: Lane) -> some View {
        let slot = CardSlot.head(of: lane)
        return self
            .accessibilitySortPriority(slot.readingPriority)
            .layoutValue(key: CardSlotKey.self, value: slot)
    }
}

// MARK: - What can be read

/// Which cards the reader can see: how many in each column cannot be read
/// without scrolling, and which of the blocked ones (`HiddenCards`).
///
/// From two things, neither observed. `CardColumns` writes down where it has
/// put each card, as `DrawnSide` does for the stacked board (`CardTops`), and
/// one observer on the columns brings what the scroll view shows of them
/// (`look`). Only the counts are observed, each written only when it changes:
/// a heading reads its own column's and the board the blocked cards', so a
/// card scrolled past an edge runs one heading, the board only when it is a
/// blocked one, and a hook event that moves nothing runs neither.
///
/// The observer alone would miss a card that grows or changes place with no
/// scroll, which need not change the columns' own size. So a layout that puts
/// any card somewhere new has it all counted again, once it is over. The
/// first count waits for that too: at launch the board is laid out once under
/// a navigation bar 52pt taller than it is drawn under, and a blocked card
/// counted in that window could bring the needs-you bar out and send it away.
///
/// What is written down is behind a lock: SwiftUI may call a Layout and an
/// observer's transform off the main thread. The counts are the main thread's.
@Observable
final class CardSight: @unchecked Sendable {
    /// What the observer compares: the counts, and which layout they are of.
    /// A layout's own recount does not go through the observer, so without
    /// the second a scroll back to where the last scroll ended would compare
    /// equal and leave that recount standing.
    struct Reading: Equatable, Sendable {
        let hidden: HiddenCards?
        let layout: Int
    }

    /// How the board was cut when its cards were counted: how wide its
    /// columns were, and where their names stood. It changes when the board
    /// is turned or resized, or its text is another size.
    struct Cut: Hashable, Sendable {
        let track: CGFloat
        let line: Span
    }

    /// The blocked cards that cannot be read, and the cut they were counted
    /// in: one value, so that nothing sees the new count with the old cut.
    struct Blocks: Equatable, Sendable {
        let hidden: HiddenCards.Edges
        let cut: Cut
    }

    private struct Drawn {
        var tops: [[CGFloat]] = []
        /// One more each time a card is put somewhere new.
        var layout = 0
        var track: CGFloat = 0
        var window: Span?
        var line = Span(top: 0, bottom: 0)
        var band: CGFloat = 0
        /// A recount is on its way…
        var settling = false
        /// …and one has been made.
        var settled = false

        var hidden: HiddenCards? {
            guard settled, let window, !tops.isEmpty else { return nil }
            return HiddenCards(tops: tops, line: line, window: window, band: band)
        }
    }

    /// Nil until the cards have been laid out and looked at: off the kanban,
    /// and as it first appears.
    private(set) var blocks: Blocks?
    private var needsYou = HiddenCards.Edges()
    private var inProgress = HiddenCards.Edges()
    private var done = HiddenCards.Edges()

    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var drawn = Drawn()

    /// A column's cards that cannot be read.
    subscript(lane: Lane) -> HiddenCards.Edges {
        switch lane {
        case .needsYou: needsYou
        case .inProgress: inProgress
        case .done: done
        }
    }

    /// Writes down where `CardColumns` has put each column's cards: their top
    /// edges, measured from the top of the columns, each `track` wide.
    func place(_ tops: [[CGFloat]], in track: CGFloat) {
        let recounts = lock.withLock {
            guard tops != drawn.tops || track != drawn.track else { return false }
            drawn.tops = tops
            drawn.track = track
            drawn.layout += 1
            guard !drawn.settling else { return false }
            drawn.settling = true
            return true
        }
        guard recounts else { return }
        // Once layout is over: it may not change what the board observes.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.withLock {
                self.drawn.settling = false
                self.drawn.settled = true
            }
            self.recount()
        }
    }

    /// What the observer makes of the scroll view's `window`, in the columns'
    /// own coordinates (`HiddenCards.init` says what the other two are).
    func look(at window: CGRect?, line: Span, band: CGFloat) -> Reading {
        lock.withLock {
            drawn.window = window.map { Span(top: $0.minY, bottom: $0.maxY) }
            drawn.line = line
            drawn.band = band
            return Reading(hidden: drawn.hidden, layout: drawn.layout)
        }
    }

    /// Counts again from what is written down now, and changes only what has
    /// changed. Main thread only.
    func recount() {
        let drawn = lock.withLock { self.drawn }
        guard let hidden = drawn.hidden else { return }
        let blocks = Blocks(hidden: hidden.blocked, cut: Cut(track: drawn.track, line: drawn.line))
        if self.blocks != blocks { self.blocks = blocks }
        let columns = hidden.columns
        if needsYou != columns[Lane.needsYou.rawValue] { needsYou = columns[Lane.needsYou.rawValue] }
        if inProgress != columns[Lane.inProgress.rawValue] { inProgress = columns[Lane.inProgress.rawValue] }
        if done != columns[Lane.done.rawValue] { done = columns[Lane.done.rawValue] }
    }

    /// The columns have gone, and with them everything known about their
    /// cards: the next ones are looked at afresh. Main thread only.
    func forget() {
        lock.withLock { drawn = Drawn() }
        blocks = nil
        needsYou = HiddenCards.Edges()
        inProgress = HiddenCards.Edges()
        done = HiddenCards.Edges()
    }
}
