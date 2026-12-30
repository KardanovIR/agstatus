//
//  KanbanMotion.swift
//  AgStatus
//
//  How cards stand and move on the iPad's kanban board: the numbers it moves
//  by (`KanbanMotion`), when each card sets off (`MoveCues`), one Layout over
//  one flat list of cards, the one rule for which changes move (`MoveGate`),
//  what waits for cards in flight (`CardFlights`), the modifiers that lift a
//  card, carry it to another column as one solid piece and set it down, and
//  what the Layout's places say about which cards can be read (`CardSight`).
//  Each non-obvious modifier has its reason beside it;
//  docs/design/ipad-kanban.md has the summary. Off the kanban, the phone's
//  list and the stacked board take from it a card's colours (`eases`), the
//  mark where a card stands (`marksEdge`) and how each pass draws a change
//  (`drawsCardChanges`, `drawsWhileAway`); docs/design/iphone-status-motion.md
//  has theirs. The rest is the kanban's alone.
//

#if DEBUG
import os
#endif
import Observation
import QuartzCore
import SwiftUI
import UIKit

// MARK: - The numbers

/// Everything about the movement that is a number, to be tuned here and
/// nowhere else. In seconds and points. A time runs from the update that
/// moves the cards, unless it says otherwise.
enum KanbanMotion {
    // The card that changes column. It is lifted, carried across and set down.

    /// How long it is carried.
    static let carry: TimeInterval = 0.80
    /// When it is within half a point of its place, however far it came. The
    /// rest of `carry` cannot be seen, and everything around it is at rest
    /// by then too.
    static let landed: TimeInterval = 0.72
    /// Cards that change column in one update set off this far apart…
    static let launchGap: TimeInterval = 0.07
    /// …one after another, up to this many. Any more go with the last.
    static let launches = 4

    /// How much larger it is when it is lifted, and how far its top edge has
    /// gone up. In the top row that edge is 8pt under the heading's rule,
    /// where the scroll view would cut the card off.
    static let growth: Double = 0.03
    static let rise: CGFloat = 6.5
    /// It takes `lift` to go up, and starts back down at `hold`, taking
    /// `setDown`, so that it is down as it lands.
    static let lift: TimeInterval = 0.20
    static let hold: TimeInterval = 0.30
    static let setDown: TimeInterval = 0.48
    /// A card going to Needs you is this far up already in the frame the
    /// update is drawn in, and goes on up from there at its fastest
    /// (`quickRise`). It opens as it goes, for its question and the button
    /// under it (`Unfolding`): some 75 to 95pt taller at the default text
    /// size, over the gap under it and the card below. Lifted from nothing,
    /// it lay there for some 60 ms in the simulator before its shadow showed,
    /// and read as the red card bumping into the one below.
    static let headStart: Double = 0.3

    /// Two shadows, as a thing held over a desk has: a close, tight one that
    /// draws its edge over a card of its own colour, and a wide, soft one
    /// under it that says how high it is.
    static let contactOpacity: Double = 0.5
    static let contactRadius: CGFloat = 2.5
    static let contactDrop: CGFloat = 1
    static let castOpacity: Double = 0.65
    static let castRadius: CGFloat = 17
    static let castDrop: CGFloat = 11

    /// The mark on its edge where it lands: when it starts to show, which is
    /// once the card has landed, and how long it takes to come and to go.
    static let mark: TimeInterval = 0.74
    static let markRise: TimeInterval = 0.10
    static let markFall: TimeInterval = 0.80
    static let markWidth: CGFloat = 1
    /// A card that sets off again takes this long to lose a mark it wears.
    static let markLoss: TimeInterval = 0.12
    /// Under Reduce Motion nothing else says where a card went, so the mark
    /// is there at once and stays this long.
    static let markHeld: TimeInterval = 3

    // The cards around it.

    /// How long they take, whether they part for a card that has come or
    /// close up after one that has gone.
    static let shift: TimeInterval = 0.56
    /// Where they part, each sets off a moment after the one above it, so
    /// that the gap between the two narrows on the way by this much, of 12,
    /// and no more. In points, because the gap narrows by as far as a card
    /// goes in that moment, and the taller the card that has come, the faster
    /// they go. With 10 ms between them, two cards that made room for one
    /// with its subagents open overlapped.
    static let squeeze: Double = 4.5
    /// The longest that moment is, and how long after the first card the
    /// last of them sets off, at most.
    static let ripple: TimeInterval = 0.012
    static let rippleLimit: TimeInterval = 0.15
    /// Where they close up, they wait this long for the card to clear, and
    /// go together (`MoveCues.closing`).
    static let clearance: TimeInterval = 0.12

    // A card that comes to the board, or leaves it.

    /// A new card waits for the cards above it to start clearing its place,
    /// then fades in as it settles into it, from a little smaller and a
    /// little higher.
    static let comeWait: TimeInterval = 0.10
    static let come: TimeInterval = 0.50
    static let comeScale: CGFloat = 0.95
    static let comeDrop: CGFloat = 10
    /// It fades in from next to nothing, not from nothing. Fainter than about
    /// this, a card is not drawn at all, and its contents were drawn in the
    /// frame in which it first got this far, about 200 ms after the update, as
    /// the cards around it parted: 16 to 24 ms of the main thread in the
    /// simulator, which held them still for a frame. From here it is drawn
    /// with the update, in whose frame nothing moves yet.
    static let comeOpacity: Double = 0.02
    /// A card that goes fades, and then its gap closes. In between, the board
    /// lets go of the card's views, and counts its cards again, each in a
    /// frame of its own, about 170 and 250 ms after the update, that took 11
    /// to 26 ms in the simulator. The gap waits for both, so that nothing is
    /// moving when they come.
    static let leave: TimeInterval = 0.12
    static let gapAfterLeave: TimeInterval = 0.25

    // Colour, and a heading's count.

    /// How long a card's surface and its edge take to go from one state's
    /// colour to the next one's.
    static let colour: TimeInterval = 0.40
    /// How long a heading's count takes to roll to a new one.
    static let roll: TimeInterval = 0.35

    /// How far along its way a card is, `u` of the time along: 0 to 1, at a
    /// speed that goes as u²(1 − u)⁴, up to `peak`. It starts from rest and
    /// gathers speed softly, so a slow first frame, which is the one the news
    /// is drawn in, costs it less than a point. Then it lands long and calm,
    /// and never goes past its place.
    ///
    /// A spring with no bounce cannot do all that. To have gone less than
    /// half its way at 200 ms it needs a delay, and then it sets off seven
    /// times as hard and still comes to rest at least 140 ms later.
    /// Interrupted, a delayed spring also stops, and starts again.
    static func glide(_ u: Double) -> Double {
        if u <= 0 { return 0 }
        if u >= 1 { return 1 }
        return u * u * u * (35 + u * (-105 + u * (126 + u * (-70 + u * 15))))
    }

    /// The highest speed on `glide`, for a move of 1pt in 1s.
    static let peak = 2.305

    /// The same at both ends, for things that only come up.
    static func ease(_ u: Double) -> Double {
        if u <= 0 { return 0 }
        if u >= 1 { return 1 }
        return u * u * u * (10 + u * (-15 + u * 6))
    }

    /// The rest of a lift that has a head start (`headStart`): at its
    /// fastest at once, and level at the top.
    static func quickRise(_ u: Double) -> Double {
        if u <= 0 { return 0 }
        if u >= 1 { return 1 }
        return 1 - (1 - u) * (1 - u) * (1 - u)
    }
}

/// A move on `KanbanMotion.glide`.
///
/// Interrupted, which happens only when something cannot wait for cards in
/// flight to land (`HeldFrames`), it is not replaced. SwiftUI has the new one
/// start from where the old one is, frame by frame, and take over as it goes,
/// and since every one starts from rest, a card that is turned round keeps its
/// speed and loses it smoothly.
private struct Glide: CustomAnimation {
    var after: TimeInterval = 0
    let duration: TimeInterval
    /// How many cards set off before it, in a ripple.
    var place = 0

    nonisolated func animate<V: VectorArithmetic>(value: V, time: TimeInterval,
                                                  context: inout AnimationContext<V>) -> V? {
        let u = (time - after - ripple(for: value.magnitudeSquared.squareRoot())) / duration
        return u < 1 ? value.scaled(by: KanbanMotion.glide(u)) : nil
    }

    /// How long after the first card this one sets off, to go `distance`
    /// (`KanbanMotion.squeeze`).
    private func ripple(for distance: Double) -> TimeInterval {
        guard place > 0, distance > 0 else { return 0 }
        let fastest = KanbanMotion.peak * distance / duration
        return min(Double(place) * min(KanbanMotion.squeeze / fastest, KanbanMotion.ripple), KanbanMotion.rippleLimit)
    }
}

/// Something that comes and goes: up from 0 to 1, and back down to 0. How
/// high a card is.
///
/// It animates a count that only ever goes up, one that is never drawn. The
/// count takes its new value at once, and until the pulse is over it has the
/// pulse's height added to it. So the count less its value is the height: in
/// the middle of a pulse, or between two, and exactly nothing at rest, with
/// nothing to lower it and no way to be left behind.
///
/// A pulse that begins during another is joined to it here. Left to itself,
/// SwiftUI takes the new one from where the count has got to, and lets it
/// take over, as it does for a move. But a pulse ends where it began, so the
/// first one would be gone in a frame: a card turned round would drop.
private struct Pulse: CustomAnimation {
    let after: TimeInterval
    /// How high it is from the start, before its rise
    /// (`KanbanMotion.headStart`).
    var headStart: Double = 0
    let rise: TimeInterval
    /// From the start of the rise to the start of the fall, so no less than
    /// `rise`.
    let hold: TimeInterval
    let fall: TimeInterval

    private struct Score: AnimationStateKey {
        struct Value {
            /// When this pulse began. Joined pulses keep the first one's
            /// clock, and every time here is on it.
            var began: TimeInterval = 0
            /// Those before it that are not over, and when they began.
            var earlier: [(pulse: Pulse, began: TimeInterval)] = []
        }
        static let defaultValue = Value()
    }

    /// Its own height; nil once it is over.
    private func height(_ time: TimeInterval) -> Double? {
        let t = time - after
        guard t < hold + fall else { return nil }
        let up = headStart > 0
            ? 1 - (1 - headStart) * (1 - KanbanMotion.quickRise(t / rise))
            : KanbanMotion.ease(t / rise)
        return up - KanbanMotion.glide((t - hold) / fall)
    }

    /// Its height and the others': never past 1, and the last one's end
    /// brings it down.
    private func height(_ time: TimeInterval, _ score: Score.Value) -> Double? {
        let own = height(time - score.began)
        var below = 1 - (own ?? 0)
        var isOver = own == nil
        for (pulse, began) in score.earlier {
            guard let height = pulse.height(time - began) else { continue }
            below *= 1 - height
            isOver = false
        }
        return isOver ? nil : 1 - below
    }

    nonisolated func animate<V: VectorArithmetic>(value: V, time: TimeInterval,
                                                  context: inout AnimationContext<V>) -> V? {
        let size = value.magnitudeSquared.squareRoot()
        guard size > 0, let height = height(time, context.state[Score.self]) else { return nil }
        // By its own size, so that this adds the height, 0 to 1, whatever the
        // count went up by.
        return value.scaled(by: 1 + height / size)
    }

    nonisolated func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval,
                                                      context: inout AnimationContext<V>) -> Bool {
        guard let previous = previous.base as? Pulse else { return false }
        var score = context.state[Score.self]
        score.earlier.removeAll { $0.pulse.height(time - $0.began) == nil }
        score.earlier.append((previous, score.began))
        score.began = time
        context.state[Score.self] = score
        return true
    }
}

// MARK: - Who sets off when

/// What each card does in one move of the board, and how long it waits first.
/// Worked out with the move and kept with it (`ColumnPlaces.cues`), so that
/// nothing has to be timed.
struct MoveCues: Equatable {
    enum Cue: Equatable {
        /// It changed column, or moved itself within one.
        case carried(after: TimeInterval)
        /// It makes room for one that has come, or closes a gap. `place` is
        /// how many cards set off before it, in a ripple.
        case shifting(after: TimeInterval, place: Int = 0)
        /// It is new to the board.
        case arriving

        fileprivate var animation: Animation {
            switch self {
            case .carried(let after): Animation(Glide(after: after, duration: KanbanMotion.carry))
            case .shifting(let after, let place):
                Animation(Glide(after: after, duration: KanbanMotion.shift, place: place))
            case .arriving: Animation(Glide(duration: KanbanMotion.shift))
            }
        }

        /// When the card sets off, if it is carried.
        fileprivate var launch: TimeInterval {
            if case .carried(let after) = self { after } else { 0 }
        }
    }

    /// The cards that are carried, part or are new. Every other card that
    /// moves is closing a gap.
    private var cues: [String: Cue] = [:]
    /// When the last card to be carried sets off.
    private var last: TimeInterval = 0
    /// When every gap starts to close, and the board's height with it
    /// (`CardColumns.Cache`).
    ///
    /// One wait for all of them, and no ripple. A reader who scrolls into the
    /// board's end while its tallest column closes up is held there by its
    /// height, so that the cards under the gap stay where they are on the
    /// screen. A card that set off later than the height, even by 25 ms, was
    /// carried down the screen first and then came back: by 13pt for the
    /// second card under a gap, and 26 for the third. A board already at its
    /// end as the change comes keeps its height instead (`BoardFoot`), and
    /// the column closes up as one piece.
    private(set) var closing: TimeInterval = 0

    /// Until every card in this move is at rest, or too near it to see.
    var settles: TimeInterval { last + KanbanMotion.landed }

    init() {}

    /// The move from `old` to `new`: the cards' ids, column by column, top to
    /// bottom. `within` are the cards that moved themselves within their
    /// column (`ColumnPlaces.movedWithin`), which are carried as the cards
    /// that change column are: they pass over the cards between, which make
    /// room for them as for any card that comes or goes.
    init(from old: [[String]], to new: [[String]], within: Set<String> = []) {
        var was: [String: Int] = [:]
        for (column, ids) in old.enumerated() {
            for id in ids { was[id] = column }
        }
        // The cards that are carried go one after another, in the order of
        // the columns they are going to. Needs you is the first.
        for (column, ids) in new.enumerated() {
            for id in ids where was[id] != nil && (was[id] != column || within.contains(id)) {
                let step = min(cues.count, KanbanMotion.launches - 1)
                last = Double(step) * KanbanMotion.launchGap
                cues[id] = .carried(after: last)
            }
        }
        let here = Set(new.joined())
        if !cues.isEmpty {
            closing = last + KanbanMotion.clearance
        } else if was.keys.contains(where: { !here.contains($0) }) {
            closing = KanbanMotion.gapAfterLeave
        }
        for (column, ids) in new.enumerated() {
            part(ids, in: column, was: was, before: column < old.count ? old[column] : [], within: within)
        }
    }

    /// Below each card that has come to a column, the cards make room for it,
    /// the top one first. One with a gap above it to close as well is left to
    /// close it, with the board's height. A card that moved within the column
    /// has left a gap where it was, and come to where it is.
    private mutating func part(_ ids: [String], in column: Int, was: [String: Int], before: [String],
                               within: Set<String>) {
        let stayed = Set(ids).subtracting(within)
        var closes: Set<String> = []
        var gap = false
        for id in before {
            if !stayed.contains(id) { gap = true } else if gap { closes.insert(id) }
        }
        var wait: TimeInterval?
        var place = 0
        for id in ids {
            if was[id] != column || within.contains(id) {
                if was[id] == nil { cues[id] = .arriving }
                wait = min(wait ?? .infinity, self[id].launch)
            } else if let wait, !closes.contains(id) {
                cues[id] = .shifting(after: wait, place: place)
                place += 1
            }
        }
    }

    subscript(id: String) -> Cue { cues[id] ?? .shifting(after: closing) }
}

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
    /// What the reader's window reaches of the columns, and the room kept for
    /// it at their foot.
    let foot: BoardFoot
    /// Whether what this pass changes is live (`MoveGate`): only then is room
    /// kept. A list, a reconnect or a board re-cut lets it go.
    let isLive: Bool
    /// `BoardFoot.releases`, handed in by `KanbanColumns`. Nothing reads it:
    /// changed, it has the columns laid out once more, which lets the room go
    /// once the reader has scrolled up past it, or to the top.
    fileprivate var releases = 0
    /// …and the same number on its way there. It is animated by whatever
    /// moves the cards, so it is short of `generation` exactly while they fly,
    /// and equal to it the rest of the time.
    private var step: Double

    private static let count = Lane.allCases.count

    init(track: CGFloat, columnGap: CGFloat, cardGap: CGFloat, lead: CGFloat, sight: CardSight,
         generation: Int, foot: BoardFoot, isLive: Bool) {
        self.track = track
        self.columnGap = columnGap
        self.cardGap = cardGap
        self.lead = lead
        self.sight = sight
        self.generation = generation
        self.foot = foot
        self.isLive = isLive
        step = Double(generation)
    }

    var animatableData: Double {
        get { step }
        set { step = newValue }
    }

    /// The height to report, easing from what is showing to what is needed
    /// while cards fly, on the very curve the gaps close on, and never less
    /// than the reader's window needs, while they are at the board's end.
    ///
    /// The cards' positions are animated; a Layout's size is not. When the
    /// tallest column lost a card the content was shorter at once, and a
    /// board scrolled to its end was pulled back by the difference in one
    /// frame: every card jumped 103pt down, and the ones under the gap slid
    /// back up. Eased, it was a slide instead: the other two columns, which
    /// had no news, went 119pt down the screen. So a change that would pull
    /// the window keeps the height the window reaches, and only the column
    /// that lost a card moves: its cards close up, into what is now room at
    /// the foot (`BoardFoot`). The easing still matters to a reader who
    /// scrolls into the end while it runs. Nothing else is cached:
    /// `MeasuredOnce` already answers a card's size without measuring it, and
    /// caching sizes here as well changed no measurement.
    struct Cache {
        fileprivate var track: CGFloat = -1
        fileprivate var generation = -1
        fileprivate var target: CGFloat = -1
        fileprivate var from: CGFloat = 0
        fileprivate var fromStep = 0.0
        fileprivate var shown: CGFloat = 0
        /// How fast it was changing, per step, as of the last pass.
        fileprivate var pace: CGFloat = 0
        /// Of a move that began in the middle of another: how far past where
        /// it is going its pace would have taken it, which it has to lose.
        fileprivate var excess: CGFloat = 0
        /// The least it reports: as far as the reader's window reached as the
        /// last live change began, while that is past where the columns end.
        fileprivate var floor: CGFloat = 0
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
            // As much as the reader's window reaches, so that the scroll view
            // has no reason to pull it back. Only for news: what is drawn at
            // once moves the cards anyway.
            cache.floor = isLive ? foot.reach(within: cache.shown) : 0
            // From whatever is showing, at rest or mid-flight. Mid-flight it
            // keeps its pace, as the cards do. Without it, a board scrolled
            // to its end, whose place on the screen is the height's to
            // decide, stopped in a single frame under cards that had not. But
            // it goes no further that way than the pace would take it in the
            // steps the move it cuts short had left, which near that move's
            // end is nothing, however steep the move is per step. Counted in
            // full, a change held for a landing, which comes in the last
            // moments of the move before, swung the height 9 to 19pt the
            // wrong way, and moved every card on a board scrolled to its end.
            let left = CGFloat(Double(generation) - step)
            let unfinished = CGFloat(max(0, Double(cache.generation) - step))
            // `excess * u * (1 - u)²` is never more than 4/27 of it.
            let most = 27 / 4 * abs(cache.pace) * unfinished
            cache.excess = min(max(cache.pace * left - (height - cache.shown), -most), most)
            cache.from = cache.shown
            cache.fromStep = step
            cache.target = height
            cache.generation = generation
        }
        // The room goes once the reader cannot see it: they have scrolled up
        // past it, or to the top, and the columns can end where their cards
        // do without the scroll view moving anything.
        if cache.floor > 0 && foot.leaves(cache.target) { cache.floor = 0 }
        // No span — a message that added a line, or a change drawn at once —
        // is drawn.
        let span = CGFloat(Double(generation) - cache.fromStep)
        let u = span > 0 ? min(1, max(0, CGFloat(step - cache.fromStep) / span)) : 1
        // Straight there. The excess is added on top of that, and lost on the
        // way: nothing at either end, as steep as itself at the start, and
        // level at the end.
        let way = cache.target - cache.from
        let eased = cache.from + way * u + cache.excess * u * (1 - u) * (1 - u)
        cache.shown = max(eased, cache.floor)
        cache.pace = span > 0 && eased > cache.floor ? (way + cache.excess * (1 - u) * (1 - 3 * u)) / span : 0
        foot.keep(room: cache.floor > cache.target, under: cache.target)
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

// MARK: - The foot of the board

/// What the reader's window reaches of the kanban's columns, and the room the
/// columns keep at their foot for it (`CardColumns.eased`).
///
/// A scroll view with less to show than it had pulls a reader at its end back
/// by the difference, and everything on the screen goes with it. So a change
/// that would do that keeps the columns as tall as the window reaches, and
/// what they lost is empty room at the foot, out of sight below the window
/// once the reader scrolls up past it. It goes then, or at the top: the
/// columns are laid out once more (`releases`), end where their cards do, and
/// nothing on the screen moves. It goes too with the next change drawn at
/// once, such as a list or a board re-cut, and with the kanban. A window that
/// ends above where the columns will end keeps nothing, and the board is as
/// it always was.
///
/// The window is written on every frame of a scroll, and the room on every
/// pass of the Layout, and neither is observed, so a scroll lays nothing out:
/// the one thing observed is `releases`, by `KanbanColumns` alone, and it
/// changes once, as the room can go. Behind a lock, as `CardSight` is:
/// SwiftUI may call a Layout and an observer's transform off the main thread.
@Observable
final class BoardFoot: @unchecked Sendable {
    /// One more each time the room can go.
    private(set) var releases = 0

    @ObservationIgnored private let lock = NSLock()
    /// What the scroll view shows of the columns, in their own coordinates,
    /// to the foot of their cards: less what it holds under them. Nil until
    /// it has been looked at.
    @ObservationIgnored private var window: CGRect?
    /// Whether the columns keep room at their foot, as of their last pass,
    /// and how tall their cards are.
    @ObservationIgnored private var room = false
    @ObservationIgnored private var needed: CGFloat = 0

    /// How far the window reaches into columns `height` tall, which is what
    /// they must keep for the scroll view to leave it where it is: nothing
    /// while it is at their top, where nothing can pull it.
    func reach(within height: CGFloat) -> CGFloat {
        lock.withLock {
            guard let window, window.minY > Self.slack else { return 0 }
            return min(height, window.maxY)
        }
    }

    /// Whether columns `height` tall would move nothing on the screen.
    func leaves(_ height: CGFloat) -> Bool {
        lock.withLock { window.map { Self.leaves($0, at: height) } ?? false }
    }

    /// Whether the scroll view can end columns `height` tall and leave
    /// `window` where it is: it ends above their foot, or at it, or it is at
    /// their top, which nothing can pull.
    private static func leaves(_ window: CGRect, at height: CGFloat) -> Bool {
        window.maxY <= height + slack || window.minY <= slack
    }

    /// The Layout's report: whether it keeps room under cards `needed` tall.
    /// Not a height that is still easing down to theirs: that goes by itself.
    func keep(room: Bool, under needed: CGFloat) {
        lock.withLock {
            self.room = room
            self.needed = needed
        }
    }

    /// What the observer on the columns makes of the scroll view's `window`,
    /// in the columns' own coordinates, `below` being what the scroll view
    /// holds under them: whether there is room, and the columns can end where
    /// their cards do without moving anything (`leaves`).
    func look(at window: CGRect?, below: CGFloat) -> Bool {
        lock.withLock {
            self.window = window.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width,
                                              height: max(0, $0.height - below)) }
            guard let window = self.window, room else { return false }
            return Self.leaves(window, at: needed)
        }
    }

    /// The room can go: the columns are laid out once more. Main thread only.
    func letGo() { releases += 1 }

    /// What layout rounding to the pixel can leave.
    private static let slack: CGFloat = 0.5
}

/// `CardColumns` over the board's cards, laid out once more as the room at
/// their foot can go (`BoardFoot`). A view of its own so that it alone
/// observes that: a scroll that lets the room go lays out the columns and
/// runs nothing else, where the board's body would have taken a frame and
/// more in the middle of the scroll.
struct KanbanColumns<Content: View>: View {
    let layout: CardColumns
    @ViewBuilder let content: Content

    var body: some View {
        var layout = layout
        layout.releases = layout.foot.releases
        return layout { content }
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
/// - no list has changed a card between the two (`SessionStore.listChanges`):
///   a pull to refresh arrives on a live stream and is still the board
///   catching up, whether it moves a card or changes one where it stands. A
///   frame that lands in the same update is drawn with it;
/// - the board has the same shape in both: turned, resized or in another
///   text size, every card is re-cut, and that is drawn (`settles`).
struct MoveGate<Shape: Equatable>: Equatable {
    /// Whether the board is in front of the reader, on a live stream or in
    /// the demo (`BoardView.shownInFront`).
    let inFront: Bool
    /// `SessionStore.listChanges` as this pass was drawn.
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
/// The board says when cards set off and how long they take. Three things
/// ask whether any are still flying, each at the moment it matters: a tap on
/// Focus or Resume, which would bring the wrong window forward if the card
/// under the finger is on its way somewhere else; the store, which holds
/// back what the stream says until the cards have landed (`HeldFrames`); and
/// the count of what can be read, which holds the needs-you bar back until a
/// blocked card flying out of view has gone (`CardSight`).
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

    /// When the last card to roll, open or close where it stands has landed
    /// (`RollingReading`), or the list has slid for the last card to come or
    /// go (`BoardView.scrollChrome`), by `now`. Only the store waits for it:
    /// a rolling card has not moved, so a tap on its Focus brings the right
    /// window forward.
    private(set) var turning: TimeInterval = 0

    /// A card's reading has set off, or the list has, and lands in `seconds`.
    func turn(for seconds: TimeInterval) {
        turning = max(turning, Self.now + seconds)
    }

    /// When what the stream says can be drawn without stopping anything that
    /// moves: the later of the landing and the turning.
    var settles: TimeInterval { max(landing, turning) }
}

private struct CardFlightsKey: EnvironmentKey {
    static let defaultValue: CardFlights? = nil
}

extension EnvironmentValues {
    /// The kanban's cards in flight, or off it the board's `turns`, which
    /// never fly: what the stream's next frame waits for (`CardFlights.turn`).
    /// Nil where no board sets it.
    var cardFlights: CardFlights? {
        get { self[CardFlightsKey.self] }
        set { self[CardFlightsKey.self] = newValue }
    }
}

// MARK: - The movement

/// What an update does with the cards. Set where the board's order changes,
/// and read by each card.
private enum CardMove {
    /// It moves none.
    case none
    /// They are in their new places at once.
    case drawn
    /// The same, and a card that changed column, or moved itself within one,
    /// is marked where it is now. Reduce Motion.
    case marked
    /// They move.
    case carried
}

private struct CardMoveKey: TransactionKey {
    static let defaultValue = CardMove.none
}

/// Whether a card's colours may ease (`eases`): set by the board as each pass
/// may move, on the kanban's columns (`movesCards`) and on the list and the
/// stacked board (`drawsCardChanges`). An environment value rather than a mark
/// on the transaction, because a value only goes down the board when it
/// changes. A closure that set it for every update went over every card on
/// every update, and cost a message 9% more with fifty cards.
private struct EasesColourKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether what this pass changes about a card may move: its colours
    /// (`eases`), and its height (`Unfolding`).
    var easesColour: Bool {
        get { self[EasesColourKey.self] }
        set { self[EasesColourKey.self] = newValue }
    }
}

private extension Transaction {
    var cardMove: CardMove {
        get { self[CardMoveKey.self] }
        set { self[CardMoveKey.self] = newValue }
    }
}

/// `.animation(_:value:)` for the columns: it moves only what the gate lets
/// move, tells `flights` that cards have set off, and marks the update, which
/// `.animation(_:value:)` cannot. With the gate closed it takes off whatever
/// animation the update came in, so the change is drawn.
private struct CardMoves: ViewModifier {
    let generation: Int
    let cues: MoveCues
    /// Whether what this pass changes is news, and whether it may move: they
    /// differ under Reduce Motion (`MoveGate`).
    let isLive: Bool
    let moves: Bool
    let flights: CardFlights

    func body(content: Content) -> some View {
        content
            .transaction(value: generation) { transaction in
                transaction.cardMove = moves ? .carried : isLive ? .marked : .drawn
                // What the board's height moves on, and each card that has
                // nothing else to move on.
                transaction.animation = moves ? MoveCues.Cue.shifting(after: cues.closing).animation : nil
            }
            .environment(\.easesColour, moves)
            // And how a card draws a new state: its reading rolls, its edge is
            // marked, or both are drawn (`RollingReading`, `ReadingMark`).
            .environment(\.readingChange, ReadingChange(isLive: isLive, moves: moves))
            .onChange(of: generation) {
                if moves { flights.setOff(for: cues.settles) }
            }
    }
}

/// What `travels` puts on a card, as one modifier: SwiftUI compares its
/// values and leaves a card whose values are the same as it was. Built in
/// place, with a closure in every transaction, it was run again for every
/// card on every update: a message cost 9% more, and a move's first frame 17%
/// more with fifty cards.
private struct Travels: ViewModifier {
    let slot: CardSlot
    let cue: MoveCues.Cue
    let moves: Bool
    let lift: Double
    /// Not a colour: a colour is made anew on every pass, and two of them are
    /// never seen to be the same.
    let state: DisplayStatus
    let lead: CGFloat
    let id: JumpTarget

    func body(content: Content) -> some View {
        let launch = cue.launch
        // A card going to Needs you has a head start on its lift
        // (`KanbanMotion.headStart`).
        let toNeedsYou = slot.column == Lane.needsYou.rawValue
        let piece = content
            // Always there. Made as a card first changed column, it took some
            // 15 to 20 ms of the frame the card set off in.
            .overlay {
                LandingMark(flight: lift, launch: launch, state: state)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            // INSIDE the group: the card's own contents take no part in a
            // move. Its words, colours, badge and height all change in the
            // same update as its column; animated, the old and new message
            // are drawn over each other (the group alone does not stop that).
            //
            // Asked of the mark, not of anything the card knows. Keyed on
            // the card's own slot, the OTHER cards that update changed —
            // after a reconnect, or two events in one pass — cross-fade.
            // Done always, the reader's own tap on a subagent list is
            // stripped too: the card is full height at once and the cards
            // under it slide over its rows.
            //
            // What the card animates by itself goes on all the same, from
            // inside this: its colours (`eases`), its height (`Unfolding`),
            // the size of its name (`NameGrowth`) and its reading.
            .transaction { if $0.cardMove != .none { $0.animation = nil } }
            // How it comes, and what it is in the air: each on an animation of
            // its own. In here, because a scale or an offset outside the
            // group would resolve the card's position in its place.
            .modifier(Comes(arrives: moves && cue == .arriving))
            .modifier(Shadowed(raised: lift, flight: lift))
            .modifier(Raised(raised: lift, flight: lift).ignoredByLayout())
            .transaction { $0.raise(after: launch, headStart: toNeedsYou) }
            // Outside all that is drawn at the card's size, its mark and its
            // shadow too, and as tall as it is once it has unfolded.
            .keepsWholeRoom()
            .padding(.top, lead)
            // OUTSIDE the transaction: this is what moves. SwiftUI animates
            // the position of each text and shape by itself, from the
            // transaction it finds there; the group resolves the card's
            // position once, up here, where the animation still is. Without
            // the group the transaction above stops the whole move: every
            // card is in its new place in one frame.
            .geometryGroup()
            // Outside the group in turn: what each card moves on, in place of
            // the board's animation.
            .transaction { if $0.cardMove == .carried { $0.animation = cue.animation } }
        return piece
            // Outside the lead, so a jump comes to rest that far below the
            // edge (`BoardView.cardStack`).
            .id(id)
            // One column at a time for VoiceOver, top to bottom. A flat
            // container has no columns to read, and left to itself it goes
            // across them, row by row. A container, so a card's Focus button
            // stays after its card.
            .accessibilityElement(children: .contain)
            .accessibilitySortPriority(slot.readingPriority)
            .layoutValue(key: CardSlotKey.self, value: slot)
            // Where the card stands among the others, and how it goes. Out
            // here, where the Layout can see both.
            .modifier(Aloft(raised: lift, flight: lift, toNeedsYou: toNeedsYou))
            .transaction { $0.raise(after: launch, headStart: toNeedsYou) }
    }
}

/// A card that has been lifted is a little larger and a little higher. It
/// grows from the middle of its top edge, so that edge goes up as far on a
/// tall card, one with its subagents open, as on any other.
///
/// `flight` is the number the card took when it was last carried, to another
/// column or within its own (`ColumnPlaces.lift`), and `raised` starts as the
/// same. What is animated is `raised`, which has the
/// card's height on top of it for as long as the card is up (`Pulse`).
///
/// One transform, rather than `.scaleEffect` and `.offset`. `.offset` is
/// rounded to whole pixels, so the card went up in steps.
private struct Raised: GeometryEffect {
    var raised: Double
    let flight: Double

    var animatableData: Double {
        get { raised }
        set { raised = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let height = raised - flight
        guard height > 0 else { return ProjectionTransform() }
        let scale = 1 + KanbanMotion.growth * height
        return ProjectionTransform(CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: (1 - scale) * size.width / 2,
            ty: -KanbanMotion.rise * height
        ))
    }
}

/// The shadow of a card that has been lifted, and nothing at all under one
/// that has not (`Raised`).
private struct Shadowed: ViewModifier, Animatable {
    var raised: Double
    let flight: Double

    var animatableData: Double {
        get { raised }
        set { raised = newValue }
    }

    func body(content: Content) -> some View {
        let height = raised - flight
        content.background {
            if height > 0 { LiftShadow(height: height) }
        }
    }
}

/// Cast by the card's own rounded shape: a shadow on the card would be cast
/// by its words too. The shape is a point smaller than the card, so that none
/// of its black shows around the card's edge.
private struct LiftShadow: View {
    let height: Double

    private var contact: ShadowStyle {
        .drop(color: .black.opacity(KanbanMotion.contactOpacity * height),
              radius: KanbanMotion.contactRadius,
              y: KanbanMotion.contactDrop)
    }

    private var cast: ShadowStyle {
        .drop(color: .black.opacity(KanbanMotion.castOpacity * height),
              radius: KanbanMotion.castRadius,
              y: KanbanMotion.castDrop * height)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
            .inset(by: 1)
            .fill(.black.shadow(contact).shadow(cast))
    }
}

/// Holds a card that has been lifted above every card that has not, and one
/// going to Needs you above any other that has (`Raised`).
///
/// For as long as the card is up and no longer, with nothing to lower it.
/// Its resting place among the others is its own (`ColumnPlaces.lift`).
private struct Aloft: ViewModifier, Animatable {
    var raised: Double
    let flight: Double
    let toNeedsYou: Bool

    var animatableData: Double {
        get { raised }
        set { raised = newValue }
    }

    func body(content: Content) -> some View {
        let isUp = raised > flight
        content
            // At its last fiftieth it has landed, as far as an eye can tell.
            // A session that ends with its turn is removed right there, once
            // its card has flown to Done (`KanbanMotion.landed`), and fades.
            .transition(.goes(atOnce: raised - flight > 0.02))
            // Far past any number of cards that have been carried.
            .zIndex(isUp ? flight + (toNeedsYou ? 2_000_000 : 1_000_000) : flight)
    }
}

/// A card that leaves the board fades quickly where it stood, and then its
/// gap closes. One in the air is gone at once: fading, it went on flying,
/// with its words over the other cards'.
///
/// It changes opacity and nothing else. A transition goes outside everything
/// else on the card, and a scale or an offset out there would resolve the
/// card's position in place of `.geometryGroup()`, so the card would travel
/// on the wrong animation. Nor can a transition ask the card to do it. What
/// it puts in the environment never reaches the card.
private struct Gone: ViewModifier, Animatable {
    var gone: Double
    let atOnce: Bool

    var animatableData: Double {
        get { gone }
        set { gone = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(gone > 0 && atOnce ? 0 : 1 - gone)
    }
}

/// `Gone` on an animation of its own: the board's would wait for the cards
/// around it.
private struct Goes: ViewModifier {
    let gone: Double
    let atOnce: Bool

    func body(content: Content) -> some View {
        content
            .modifier(Gone(gone: gone, atOnce: atOnce))
            .transaction {
                if $0.cardMove == .carried { $0.animation = .easeOut(duration: KanbanMotion.leave) }
            }
    }
}

private extension AnyTransition {
    /// A card that comes has its own way in (`Comes`).
    static func goes(atOnce: Bool) -> AnyTransition {
        .asymmetric(insertion: .identity,
                    removal: .modifier(active: Goes(gone: 1, atOnce: atOnce),
                                       identity: Goes(gone: 0, atOnce: atOnce)))
    }
}

/// A new card fades in as it settles into its place, under the cards that
/// part for it. From the card's own state, since a transition could not move
/// it (`Gone`), and only where the board is moving as the card comes. One
/// that does not arrive has been there from the start.
private struct Comes: ViewModifier {
    @State private var isHere: Bool

    init(arrives: Bool) { _isHere = State(initialValue: !arrives) }

    private static let animation = Animation(Glide(after: KanbanMotion.comeWait, duration: KanbanMotion.come))

    func body(content: Content) -> some View {
        content
            .animation(Self.animation) {
                $0
                    .opacity(isHere ? 1 : KanbanMotion.comeOpacity)
                    .modifier(Settles(left: isHere ? 0 : 1).ignoredByLayout())
            }
            .onAppear { isHere = true }
    }
}

/// How much of its way in a new card has left to go (`Comes`).
private struct Settles: GeometryEffect {
    var left: Double

    var animatableData: Double {
        get { left }
        set { left = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard left > 0 else { return ProjectionTransform() }
        // All in CGFloat. A sum this long that mixes it with Double is
        // ambiguous to Xcode 26.3, which CI builds with.
        let way = CGFloat(left)
        let scale = 1 - (1 - KanbanMotion.comeScale) * way
        return ProjectionTransform(CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: (1 - scale) * size.width / 2,
            ty: (1 - scale) * size.height / 2 - KanbanMotion.comeDrop * way
        ))
    }
}

/// The mark where a card has landed: its edge in its state's full ink, which
/// goes back, once, to the edge it has. Drawn exactly over that edge, so that
/// only a colour changes. A card whose state changes where it stands is
/// marked on the same line, at about half that strength (`ReadingMark`).
///
/// By Core Animation, and not SwiftUI, so that nothing runs in the app while
/// it is there. For as long as SwiftUI animates anything, every frame goes
/// over all of the board that could be animated, however little of it is. A
/// mark fading took 2.5 ms of the main thread a frame with nine cards and 4
/// with fifty, for nearly a second after every move, and under Reduce Motion
/// would have for three. What this costs instead is a view on every card,
/// which every update has to pass: in the simulator, 3 to 25% more
/// instructions for a message, and no more time on the main thread than the
/// noise. The updates that come while cards fly wait for them to land.
private struct LandingMark: UIViewRepresentable {
    /// Changes each time the card is carried, to another column or within its
    /// own (`ColumnPlaces.lift`).
    let flight: Double
    /// How long after the update the card sets off.
    let launch: TimeInterval
    /// What the card wears, whose ink the mark is drawn in.
    let state: DisplayStatus

    /// With its count from the start: a card's view that has only just been
    /// made has not just landed.
    func makeUIView(context: Context) -> MarkView { MarkView(flight: flight) }

    func updateUIView(_ view: MarkView, context: Context) {
        // How this pass draws a change of state, which says whether the ink
        // eases too: `.rolled` exactly where `easesColour` is set.
        view.mark(flight, in: state, move: context.transaction.cardMove, change: context.environment.readingChange,
                  after: launch)
    }
}

/// A card's edge off the kanban, marked where it stands as its state changes
/// (`MarkView.markInPlace`). Its flight never changes: no card there is carried.
private struct EdgeMark: UIViewRepresentable {
    let state: DisplayStatus

    /// A card's view that has only just been made has not changed.
    func makeUIView(context: Context) -> MarkView { MarkView(flight: 0) }

    func updateUIView(_ view: MarkView, context: Context) {
        view.markInPlace(state, change: context.environment.readingChange)
    }
}

extension View {
    /// The phone's card and the stacked board's: its 1 pt edge, marked as its
    /// state changes.
    func marksEdge(in state: DisplayStatus) -> some View {
        overlay { EdgeMark(state: state).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

private final class MarkView: UIView {
    private var flight: Double
    private var state: DisplayStatus?

    override class var layerClass: AnyClass { CAShapeLayer.self }
    private var edge: CAShapeLayer { layer as! CAShapeLayer }

    init(flight: Double) {
        self.flight = flight
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        edge.fillColor = nil
        edge.lineWidth = KanbanMotion.markWidth
        edge.opacity = 0
    }

    required init?(coder: NSCoder) { fatalError("never in a storyboard") }

    /// The line the card's own edge is, which is `.strokeBorder`'s.
    override func layoutSubviews() {
        super.layoutSubviews()
        edge.path = RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
            .inset(by: KanbanMotion.markWidth / 2)
            .path(in: bounds)
            .cgPath
    }

    fileprivate func mark(_ flight: Double, in state: DisplayStatus, move: CardMove, change: ReadingChange,
                          after launch: TimeInterval) {
        let was = self.state
        if state != was {
            let ink = UIColor(Theme.color(for: state)).cgColor
            // A mark that shows takes its new ink as the card's own edge does,
            // where that eases: in a pass that moves (`ReadingMark.easesInk`),
            // a landing mark and a mark for a change in place alike. In one
            // frame, the full-ink line switched colour over an edge that had
            // not.
            if was != nil, let shown = edge.presentation(), ReadingMark.easesInk(change, showing: shown.opacity) {
                let ease = CABasicAnimation(keyPath: #keyPath(CAShapeLayer.strokeColor))
                ease.fromValue = shown.strokeColor
                ease.toValue = ink
                ease.duration = KanbanMotion.colour
                // Near the glide the card's edge eases on.
                ease.timingFunction = CAMediaTimingFunction(controlPoints: 0.6, 0, 0.4, 1)
                edge.add(ease, forKey: Self.ink)
            }
            self.state = state
            edge.strokeColor = ink
        }
        guard flight != self.flight else {
            // Where it stands: the mark for a change in place (`ReadingMark`).
            guard let was, was != state else { return }
            let showing = edge.presentation()?.opacity ?? 0
            switch ReadingMark.plan(was: was, now: state, change: change,
                                    landing: dueOrShowing(Self.landing),
                                    reading: dueOrShowing(Self.change), showing: showing,
                                    since: CardFlights.now - rose,
                                    increased: traitCollection.accessibilityContrast == .high) {
            case .none:
                break
            case .fade:
                edge.removeAnimation(forKey: Self.change)
                if showing > 0 { play([showing, 0], at: [0, 1], for: KanbanMotion.markLoss, after: 0, as: Self.loss) }
            case .mark(let values, let times, let duration):
                play(values, at: times, for: duration, after: 0, as: Self.change)
                rose = CardFlights.now
            }
            return
        }
        self.flight = flight
        // A card that sets off again loses the mark it wears, or the one it
        // was going to: it has not landed there after all. Its ink goes on
        // easing.
        let showing = edge.presentation()?.opacity ?? 0
        for key in [Self.change, Self.loss, Self.landing] { edge.removeAnimation(forKey: key) }
        if showing > 0 { play([showing, 0], at: [0, 1], for: KanbanMotion.markLoss, after: 0, as: Self.loss) }
        switch move {
        case .none, .drawn:
            break
        case .marked:
            // At once, and for long enough to be found.
            play([1, 1, 0], at: [0, 0.9, 1], for: KanbanMotion.markHeld, after: 0, as: Self.landing)
            rose = CardFlights.now
        case .carried:
            let length = KanbanMotion.markRise + KanbanMotion.markFall
            play([0, 1, 0], at: [0, KanbanMotion.markRise / length, 1], for: length,
                 after: launch + KanbanMotion.mark, as: Self.landing)
            rose = CardFlights.now + launch + KanbanMotion.mark
        }
    }

    /// Off the kanban, where a card is never carried: the mark for a change
    /// where it stands (`ReadingMark.inPlace`). It never takes blocked's ink:
    /// nothing is played for a change into BLOCKED, and a mark that shows goes
    /// in the ink it came in. The kanban's `mark` is left as it is.
    fileprivate func markInPlace(_ state: DisplayStatus, change: ReadingChange) {
        guard state != self.state else { return }
        let was = self.state
        self.state = state
        if state != .blocked {
            let ink = UIColor(Theme.color(for: state)).cgColor
            if was != nil, let shown = edge.presentation(), ReadingMark.easesInk(change, showing: shown.opacity) {
                let ease = CABasicAnimation(keyPath: #keyPath(CAShapeLayer.strokeColor))
                ease.fromValue = shown.strokeColor
                ease.toValue = ink
                ease.duration = KanbanMotion.colour
                ease.timingFunction = CAMediaTimingFunction(controlPoints: 0.6, 0, 0.4, 1)
                edge.add(ease, forKey: Self.ink)
            }
            edge.strokeColor = ink
        }
        guard let was else { return }
        let showing = edge.presentation()?.opacity ?? 0
        let plan = ReadingMark.inPlace(was: was, now: state, change: change, reading: dueOrShowing(Self.change),
                                       showing: showing, since: CardFlights.now - rose,
                                       increased: traitCollection.accessibilityContrast == .high)
        #if DEBUG
        Logger.kanban.info("""
            edge \(was.rawValue, privacy: .public) to \(state.rawValue, privacy: .public) \
            \(String(describing: change), privacy: .public): \(String(describing: plan), privacy: .public)\
            \(state == .blocked ? ", ink kept" : "", privacy: .public)
            """)
        #endif
        switch plan {
        case .none:
            break
        case .fade:
            edge.removeAnimation(forKey: Self.change)
            if showing > 0 { play([showing, 0], at: [0, 1], for: KanbanMotion.markLoss, after: 0, as: Self.loss) }
        case .mark(let values, let times, let duration):
            play(values, at: times, for: duration, after: 0, as: Self.change)
            rose = CardFlights.now
        }
    }

    /// When its edge last rose, or will: a landing counts. A change in place
    /// is marked no sooner than `ReadingMotion.markApart` after it.
    private var rose = -Double.infinity

    /// The mark's animations: its ink; the mark it loses as it sets off
    /// again; the mark where it lands; and the mark for a change where it
    /// stands, on the same line, so a card has one mark at a time.
    private static let ink = "ink"
    private static let loss = "loss"
    private static let landing = "landing"
    private static let change = "change"

    /// Whether the mark played as `key` is due or showing, by its own times
    /// (`ReadingMark.dueOrShowing`): `play` always sets when it begins. One
    /// taken off, as a card sets off again or a change is drawn at once, is
    /// neither.
    private func dueOrShowing(_ key: String) -> Bool {
        guard let mark = edge.animation(forKey: key) else { return false }
        return ReadingMark.dueOrShowing(begin: mark.beginTime, lasting: mark.duration,
                                        at: edge.convertTime(CACurrentMediaTime(), from: nil))
    }

    /// The opacity itself stays at nothing, so there is nothing to put back.
    private func play(_ values: [Float], at times: [Double], for duration: TimeInterval, after wait: TimeInterval,
                      as key: String) {
        let animation = CAKeyframeAnimation(keyPath: #keyPath(CALayer.opacity))
        animation.values = values
        animation.keyTimes = times.map { NSNumber(value: $0) }
        // Each step starts and ends at rest, and goes back for longer than it
        // comes.
        animation.timingFunctions = zip(values, values.dropFirst()).map { from, to in
            to < from ? CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1) : CAMediaTimingFunction(name: .easeOut)
        }
        animation.duration = duration
        animation.beginTime = edge.convertTime(CACurrentMediaTime(), from: nil) + wait
        edge.add(animation, forKey: key)
    }
}

extension View {
    /// On `CardColumns`: its cards move when the board's order changes, as
    /// `cues` has them set off, if this pass may move anything (`MoveGate`),
    /// and at no other time. Nothing but the columns goes inside it: a
    /// heading's count in here would cross-fade.
    func movesCards(when generation: Int, cues: MoveCues, isLive: Bool, moves: Bool,
                    flights: CardFlights) -> some View {
        modifier(CardMoves(generation: generation, cues: cues, isLive: isLive, moves: moves, flights: flights))
    }

    /// The list and the stacked board: how each pass draws a card's change of
    /// state (`ReadingChange`) and whether its colours ease, the two values
    /// `movesCards` sets on the kanban.
    func drawsCardChanges(isLive: Bool, moves: Bool) -> some View {
        environment(\.easesColour, moves)
            .environment(\.readingChange, ReadingChange(isLive: isLive, moves: moves))
    }

    /// On each card in `CardColumns`: it travels as one piece, as `cue` says,
    /// and stands in `slot`.
    ///
    /// `lift` is where it stands among the others, and changes each time the
    /// card is carried, to another column or within its own, which is what
    /// lifts it and marks it. `state` is
    /// what the card wears, for the mark's colour. `moves` is whether this
    /// pass may move anything, and `lead` is the air the card carries above
    /// itself for a jump.
    func travels(to slot: CardSlot, cue: MoveCues.Cue, moves: Bool, lift: Double, state: DisplayStatus,
                 lead: CGFloat, id: JumpTarget) -> some View {
        modifier(Travels(slot: slot, cue: cue, moves: moves, lift: lift, state: state, lead: lead, id: id))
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

/// A List row draws whatever changed while it was off the screen: a row the
/// List kept but did not update is handed the change as it comes back, and
/// played, it is news nobody saw happen. Shut from when it goes until a turn
/// after it is back, whichever of its appearing and its change SwiftUI calls
/// first; a row gone again before that turn never opens (its task is cancelled).
private struct DrawsWhileAway: ViewModifier {
    @Environment(\.readingChange) private var change
    @Environment(\.easesColour) private var eases
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .environment(\.readingChange, shown ? change : .drawn)
            .environment(\.easesColour, eases && shown)
            .task {
                await Task.yield()
                if !Task.isCancelled { shown = true }
            }
            .onDisappear { shown = false }
    }
}

extension View {
    /// On a List row: what changed while it was away is drawn as it comes
    /// back (`DrawsWhileAway`).
    func drawsWhileAway() -> some View { modifier(DrawsWhileAway()) }
}

private extension Transaction {
    /// Lifts a card that sets off after `launch`, and sets it down as it
    /// lands. One with a `headStart` is part of the way up at once.
    mutating func raise(after launch: TimeInterval, headStart: Bool) {
        guard cardMove == .carried else { return }
        animation = Animation(Pulse(after: launch, headStart: headStart ? KanbanMotion.headStart : 0,
                                    rise: KanbanMotion.lift, hold: KanbanMotion.hold, fall: KanbanMotion.setDown))
    }
}

// MARK: - Colour

/// What fills or draws a card, in a colour that can be eased.
private struct Tint: ViewModifier, Animatable {
    var colour: Color.Resolved

    var animatableData: Color.Resolved.AnimatableData {
        get { colour.animatableData }
        set { colour.animatableData = newValue }
    }

    func body(content: Content) -> some View { content.foregroundStyle(Color(colour)) }
}

/// Every colour is resolved here, so that all that changes in an update is
/// `Tint`'s, and only it is given the animation. The shape's own size and
/// place are the card's to animate, or not: given the animation too, a card
/// that gained a line grew out from under its own words. A
/// `.foregroundStyle` alone, in the same place, does not ease at all.
private struct EasedColour: ViewModifier {
    @Environment(\.self) private var environment
    @Environment(\.easesColour) private var eases
    let colour: Color
    let isStale: Bool

    private static let animation = Animation(Glide(duration: KanbanMotion.colour))

    func body(content: Content) -> some View {
        content.transaction {
            // Going stale is not news: it is drawn (`SessionCardView.card`).
            if eases && !isStale { $0.animation = Self.animation }
        } body: {
            $0.modifier(Tint(colour: colour.resolve(in: environment)))
        }
    }
}

extension View {
    /// On a shape drawn in its foreground colour, on a card: it is drawn in
    /// `colour`, and eases from one to the next in a pass that moves, wherever
    /// a board sets `easesColour`: the kanban, the list and the stacked board.
    /// Nothing else about it does.
    func eases(to colour: Color, isStale: Bool) -> some View {
        modifier(EasedColour(colour: colour, isStale: isStale))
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
    /// The kanban's cards in flight, which a count that would bring the bar
    /// out waits for (`barWaits`). Main thread only.
    @ObservationIgnored private var flights: CardFlights?
    /// A count is waiting for them to land.
    @ObservationIgnored private var waitsForLanding = false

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

    /// The cards in flight that a count which would bring the bar out waits
    /// for: the kanban's, while it shows. Main thread only.
    func follow(_ flights: CardFlights?) {
        self.flights = flights
    }

    /// Counts again from what is written down now, and changes only what has
    /// changed. Main thread only.
    func recount() {
        let drawn = lock.withLock { self.drawn }
        guard let hidden = drawn.hidden else { return }
        let blocks = Blocks(hidden: hidden.blocked, cut: Cut(track: drawn.track, line: drawn.line))
        if self.blocks != blocks {
            if let wait = barWaits(for: blocks) {
                recount(after: wait)
            } else {
                self.blocks = blocks
            }
        }
        let columns = hidden.columns
        if needsYou != columns[Lane.needsYou.rawValue] { needsYou = columns[Lane.needsYou.rawValue] }
        if inProgress != columns[Lane.inProgress.rawValue] { inProgress = columns[Lane.inProgress.rawValue] }
        if done != columns[Lane.done.rawValue] { done = columns[Lane.done.rawValue] }
    }

    /// How long a count that would bring the bar out waits for cards in
    /// flight to land; nil when it is told now.
    ///
    /// The places are where the cards are going. A blocked card that flies
    /// out of view is counted out of it as it sets off, and the bar came in
    /// while the card was still on the screen, red and lifting: two alarms
    /// for a fifth of a second. It can be seen until it has gone, so the bar
    /// waits for it to land. A bar that is out goes, or changes its count,
    /// at once.
    private func barWaits(for blocks: Blocks) -> TimeInterval? {
        guard let shown = self.blocks, shown.hidden.isEmpty, !blocks.hidden.isEmpty, shown.cut == blocks.cut,
              let flights else { return nil }
        return MainActor.assumeIsolated { flights.inFlight ? flights.landing - CardFlights.now : nil }
    }

    /// Counts again once `wait` is over: once, however many counts wait.
    private func recount(after wait: TimeInterval) {
        guard !waitsForLanding else { return }
        waitsForLanding = true
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, wait)) { [weak self] in
            guard let self else { return }
            self.waitsForLanding = false
            self.recount()
        }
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

// MARK: - Checks

#if DEBUG
extension CardColumns {
    /// The height the columns report through moves (`Cache`), run with the
    /// kanban's other tables (`Lane.verify`): what a board at its end keeps,
    /// when it lets that go, and a change that cuts another short. A capture
    /// shows one scroll position; these are about every one.
    static func verify() {
        var foot = BoardFoot()
        var cache = Cache()
        let sight = CardSight()
        // One pass of the Layout over cards `height` tall, `step` of the way
        // to `generation`; there, unless it says.
        func pass(_ height: CGFloat, generation: Int, step: Double? = nil, isLive: Bool = true,
                  track: CGFloat = 371.3) -> CGFloat {
            var columns = CardColumns(track: track, columnGap: 24, cardGap: 4, lead: 8, sight: sight,
                                      generation: generation, foot: foot, isLive: isLive)
            if let step { columns.animatableData = step }
            return columns.eased(height, &cache)
        }
        // A board as it is first drawn, with cards `height` tall.
        func board(_ height: CGFloat) {
            foot = BoardFoot()
            cache = Cache()
            _ = pass(height, generation: 0)
        }
        // The passes of a move to `generation` from the one before, at each
        // of these steps of the way: it starts where that one ended.
        let steps = Array(stride(from: 0.0, through: 1, by: 0.125))
        func move(_ height: CGFloat, to generation: Int) -> [CGFloat] {
            steps.map { pass(height, generation: generation, step: Double(generation - 1) + $0) }
        }
        // The window scrolled `offset` down the columns with `tall` of them
        // in view, and the scroll view's 18pt under them, as the observer
        // sees it: whether it lets the room go.
        @discardableResult
        func look(_ offset: CGFloat, _ tall: CGFloat = 700) -> Bool {
            foot.look(at: CGRect(x: 0, y: offset, width: 1162, height: tall + 18), below: 18)
        }

        // At its end, the tallest column loses a card: nothing pulls the
        // window, at any step. The room goes once the reader has scrolled up
        // past it, and not before.
        board(1000)
        look(300)
        assert(move(889, to: 1).allSatisfy { $0 == 1000 }, "at its end it holds")
        assert(!look(300) && !look(250) && pass(889, generation: 1) == 1000, "the room is kept while in view")
        assert(look(189) && pass(889, generation: 1) == 889, "scrolled up past it, it goes")
        assert(!look(189), "and is gone")
        // Turned, or resized, the board is cut again, and keeps nothing.
        board(1000)
        look(300)
        _ = move(889, to: 1)
        assert(pass(889, generation: 1, track: 251.3) == 889, "re-cut")
        // A change drawn at once, a list's, keeps nothing either.
        board(1000)
        look(300)
        assert(pass(889, generation: 1, isLive: false) == 889, "a list")
        // A window 50pt from the end keeps 50, and nothing needs more.
        board(1000)
        look(100, 850)
        assert(move(889, to: 1).allSatisfy { $0 >= 950 } && pass(889, generation: 1) == 950, "near the end")
        assert(!look(61, 850) && look(39, 850) && pass(889, generation: 1) == 889, "until it is out of sight")
        // Scrolled a little, over columns that end inside the window: the
        // room goes at the top.
        board(800)
        look(100)
        assert(move(650, to: 1).last == 800, "kept")
        assert(!look(50) && look(0) && pass(650, generation: 1) == 650, "and gone at the top")

        // A window that ends above where the columns will end keeps nothing:
        // the height eases as it always did, and nothing on the screen moves.
        board(1000)
        look(100)
        let away = move(889, to: 1)
        assert(abs(away[4] - 944.5) < 0.01 && away.last == 889 && !look(100), "away from the end")
        // Nor does one at the top, which nothing can pull.
        board(1000)
        look(0)
        assert(move(889, to: 1).last == 889, "at the top")
        // Nor does growth, at the end or not.
        board(1000)
        look(300)
        let grown = move(1111, to: 1)
        assert(abs(grown[4] - 1055.5) < 0.01 && grown.last == 1111, "growth")

        // A change held for a landing comes in the last moments of the move
        // before. It takes the height straight on: none of the old move's
        // pace, which per step is steep however little of it is left. Counted
        // in full, the height went 16pt the wrong way, and 7 when the change
        // took it back up.
        for (again, label) in [(CGFloat(889), "the same height"), (1000, "back up")] {
            board(1000)
            look(0)
            for step in steps { _ = pass(889, generation: 1, step: step * 0.999_999_988) }
            let path = stride(from: 0.999_999_988, through: 2, by: 0.01).map { pass(again, generation: 2, step: $0) }
            assert(path.allSatisfy { $0 >= 889 - 0.01 && $0 <= again + 0.01 }, "held for a landing: \(label)")
            assert(zip(path, path.dropFirst()).allSatisfy { $1 >= $0 - 0.01 }, "\(label): one way")
        }
        // A change in the middle of a move keeps the move's pace: turned back
        // at 0.4 of the way, the height goes on down a little first.
        board(1000)
        look(0)
        _ = pass(889, generation: 1, step: 0)
        _ = pass(889, generation: 1, step: 0.4)
        let turned = pass(1000, generation: 2, step: 0.4)
        assert(pass(1000, generation: 2, step: 0.41) < turned && pass(1000, generation: 2) == 1000,
               "turned in mid-move")
    }
}
#endif

#if DEBUG
extension KanbanMotion {
    /// The lift through a move (`Pulse`), and the head start a card going to
    /// Needs you has on it, run with the kanban's other tables
    /// (`Lane.verify`).
    static func verifyLift() {
        Pulse.verify()
    }
}

private extension Pulse {
    static func verify() {
        let plain = Pulse(after: 0, rise: KanbanMotion.lift, hold: KanbanMotion.hold, fall: KanbanMotion.setDown)
        let quick = Pulse(after: 0, headStart: KanbanMotion.headStart, rise: KanbanMotion.lift,
                          hold: KanbanMotion.hold, fall: KanbanMotion.setDown)
        let over = KanbanMotion.hold + KanbanMotion.setDown
        func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-9 } ?? false }
        // In the frame the update is drawn in, a card going to Needs you is
        // already part of the way up, and any other not at all.
        assert(near(plain.height(0), 0) && near(quick.height(0), KanbanMotion.headStart), "the update's frame")
        // It goes on up from there at once, never back, and is all the way
        // up when any other is.
        let frames = stride(from: 0.0, through: KanbanMotion.hold, by: 1.0 / 120).compactMap { quick.height($0) }
        assert(zip(frames, frames.dropFirst()).allSatisfy { $1 >= $0 } && frames[1] > KanbanMotion.headStart + 0.05,
               "up at once")
        assert(near(quick.height(KanbanMotion.lift), 1) && near(plain.height(KanbanMotion.lift), 1), "all the way up")
        // Coming down the two are one, and over at the same time.
        assert(stride(from: KanbanMotion.lift, to: over, by: 0.01).allSatisfy { quick.height($0) == plain.height($0) },
               "set down as any other")
        assert(quick.height(over) == nil && plain.height(over) == nil, "and over")
        // One that sets off after others waits its turn part of the way up.
        let later = Pulse(after: 2 * KanbanMotion.launchGap, headStart: KanbanMotion.headStart,
                          rise: KanbanMotion.lift, hold: KanbanMotion.hold, fall: KanbanMotion.setDown)
        assert(near(later.height(0), KanbanMotion.headStart)
               && near(later.height(2 * KanbanMotion.launchGap), KanbanMotion.headStart), "waiting its turn")
    }
}
#endif
