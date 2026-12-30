//
//  KanbanReading.swift
//  AgStatus
//
//  What a card on the iPad's kanban does when its state changes: its reading,
//  the state's glyph and word, turns over like the drum of an odometer. One
//  rigid strip of readings rises one line in a window one line tall, on the
//  board's own glide and the colours' own clock, and once the new reading has
//  landed the card's edge rises to about half its new ink and settles back. A
//  card that changes column rolls its reading too, as it lifts, and is marked
//  where it lands instead (KanbanMotion.swift). The reasons are beside each
//  piece; docs/design/ipad-kanban.md has the summary.
//
//  The phone's card takes the same reading and the same mark off the kanban,
//  on the list and on the stacked board at the accessibility sizes, where no
//  card is carried: a change of turn, one the kanban would carry to another
//  column, is marked in full ink where the card stands (`ReadingMark.inPlace`),
//  but a change into BLOCKED is left to the needs-you bar.
//  docs/design/iphone-status-motion.md has that summary.
//

#if DEBUG
import os
#endif
import QuartzCore
import SwiftUI
import UIKit

// MARK: - When a reading rolls

/// How one pass of a board draws a card's new state: rolled, news seen as it
/// happens; marked, under Reduce Motion, where nothing moves and the card's
/// edge alone says it; or drawn, as everything that is not live is
/// (`MoveGate`).
enum ReadingChange: Equatable, Sendable {
    case drawn, marked, rolled

    init(isLive: Bool, moves: Bool) {
        self = moves ? .rolled : isLive ? .marked : .drawn
    }
}

private struct ReadingChangeKey: EnvironmentKey {
    static let defaultValue = ReadingChange.drawn
}

extension EnvironmentValues {
    /// How the board draws a change of state in this pass (`ReadingChange`).
    /// Drawn where no board sets it, and nothing rolls there. Set with
    /// `easesColour`, and for the same reason an environment value: it goes
    /// down the board only when it changes, which is when the board goes
    /// live or stops being.
    var readingChange: ReadingChange {
        get { self[ReadingChangeKey.self] }
        set { self[ReadingChangeKey.self] = newValue }
    }
}

/// What a card's reading says: its state, and whether the board can still
/// vouch for it (`SessionCardView.statusBadge`).
struct CardReading: Equatable, Sendable {
    var state: DisplayStatus
    var stale: Bool
}

// MARK: - The numbers

/// Everything about a reading's roll and the mark after it that is a number,
/// to be tuned here and nowhere else. In seconds and points; a time runs from
/// the update that changed the state.
enum ReadingMotion {
    /// How long the strip takes to rise one line: the colours' own time, on
    /// the colours' own curve, so that the word, the surface and the edge
    /// arrive together. The curve is the card's glide (`KanbanMotion.glide`):
    /// it starts from rest, so the update's own slow frame costs it nothing
    /// to see, and it never goes past.
    static let roll = KanbanMotion.colour
    /// When the new reading is within a quarter point of its place. What the
    /// stream says waits this long for it (`CardFlights.turn`), as it waits
    /// for cards in flight: an update costs the main thread several frames,
    /// and one drawn mid-roll would stop the word and then jump it.
    static let landed: TimeInterval = 0.30
    /// The room above and below the reading's line in its window, at the
    /// default text size (`RollingReading.margin` scales it): the tallest
    /// glyph stands half a point out of the line, and this is half a point
    /// more. Its window, the line and this either side, is also the distance
    /// from one reading to the next, so the window always holds exactly one
    /// word's height of ink: all of one word, or the foot of the old one
    /// over the head of the new, never both in one place, never neither.
    static let margin: CGFloat = 2
    /// A change that comes within this long of the last roll setting off
    /// finds the reading it rolls to still wholly below the window, and takes
    /// its place: at most one unseen reading ever waits.
    static let unseen: TimeInterval = 0.06
    /// The most a roll's clock runs from one frame to the next: a frame and a
    /// half at 60 a second, so a frame dropped here and there costs it almost
    /// nothing, and a pass that holds the main thread stops it (`Roll`).
    static let frameMost: TimeInterval = 0.025

    // The mark: the card's edge drawn in its new ink, over its own edge.

    /// It waits until the new reading has all but landed, rises, holds long
    /// enough for a glance its rise drew to find it lit, and settles back:
    /// 0.87 s of it in all, under the landing mark's 0.90, and at little
    /// more than half its strength, so a change in place is plainly the
    /// smaller news.
    static let markWait: TimeInterval = 0.18
    static let markRise: TimeInterval = 0.12
    static let markHold: TimeInterval = 0.15
    static let markFall: TimeInterval = 0.60
    /// How strong it is: the opacity of the new ink over the edge, which is
    /// the same neutral line on every card but a blocked one. That is 2.3 to
    /// 3.1:1 against the edge at rest, where the landing mark gives 4.4 to
    /// 6.6. Under Increase Contrast the edge is brighter, and the same ink
    /// over it says less: the most it can say and stay the smaller mark, two
    /// thirds of the landing mark's step (`KanbanReading.verify`).
    static let markPeak: Float = 0.55
    static let markPeakIncreased: Float = 0.70
    /// One mark to a burst: a card's edge rises no sooner than this after it
    /// last rose, a landing included. A change that comes while a mark shows
    /// only takes its ink; one that comes just after it has gone has its roll
    /// alone. Three changes in a second and a half are one glint, not three.
    static let markApart: TimeInterval = 2
    /// Fainter than this, a mark is gone.
    static let markGone: Float = 0.05
    /// Under Reduce Motion nothing rolls, and the mark alone says which card
    /// changed: there at once, held, and back. Shorter than the landing
    /// mark's three seconds, at the same strength as above.
    static let markHeld: TimeInterval = 1.6
    static let markHeldFall: TimeInterval = 0.4

    /// The roll.
    static let animation = Animation(Roll(duration: roll))
}

/// The roll: `KanbanMotion.glide`, from rest, never past. Two that overlap are
/// summed by SwiftUI, each from rest, so a strip given another reading in
/// mid-roll keeps its speed and carries on to the newest.
///
/// Its clock runs on the frames it is drawn in, a frame and a half at most
/// from one to the next (`ReadingMotion.frameMost`), so a pass that holds the
/// main thread stops the strip where it is, and it goes on from there rather
/// than jumping to where the time would have taken it. A roll set off in the
/// pass of a change, as one added to a strip still rolling is, had that pass
/// and the next take its first frames: in the simulator the strip then went 5
/// to 9pt in a frame, more when the rest of an update split in two followed at
/// once (`SessionStore.untilHeldApply`). At the frames' own pace, 60 or 120 a
/// second, the clock is the time.
private struct Roll: CustomAnimation {
    let duration: TimeInterval

    nonisolated func animate<V: VectorArithmetic>(value: V, time: TimeInterval,
                                                  context: inout AnimationContext<V>) -> V? {
        var clock = context.state[RollClock.self]
        clock.run += min(max(0, time - clock.seen), ReadingMotion.frameMost)
        clock.seen = time
        context.state[RollClock.self] = clock
        return clock.run < duration ? value.scaled(by: KanbanMotion.glide(clock.run / duration)) : nil
    }
}

/// How far a roll has run, by its frames (`Roll`), and the time it was last
/// asked at.
private struct RollClock: AnimationStateKey {
    var seen: TimeInterval = 0
    var run: TimeInterval = 0

    static var defaultValue: RollClock { RollClock() }
}

// MARK: - Which changes roll

/// The room a card gives its reading, which says whether a wider reading
/// going out of it can be drawn whole in its window.
enum ReadingRoom: Equatable, Sendable {
    /// A narrow card's first line: all the width its figures leave, the same
    /// for every reading, and each is laid out in it as it is at rest.
    case line
    /// A wide card's rail: as wide as Focus with a machine, as the reading
    /// itself without one. A wider reading going out has that and the gap
    /// beside it (`reach`).
    case rail(hosted: Bool)
    /// The end of a blocked card's first line, off the kanban: as wide as the
    /// reading itself, and nearer the name than a rail is.
    case row

    /// Between a blocked card's name and its reading, off the kanban.
    static let rowGap = Theme.Space.xs

    /// How far an outgoing reading may stand out of the room on the leading
    /// side: the gap between it and the name, which holds nothing. A reading
    /// wider than that does not roll.
    var reach: CGFloat {
        switch self {
        case .line: 1
        case .rail: Theme.Space.sm
        case .row: Self.rowGap
        }
    }
}

enum ReadingPlan {
    /// Whether a change from `old` to `new` rolls: in a pass that moves
    /// (`ReadingChange`), between two states the board can vouch for, and
    /// only where what goes out fits its window. Going stale is not news, and
    /// a stale reading never rolls: waking, it is drawn, and the mark says
    /// what changed.
    static func rolls(from old: CardReading, to new: CardReading, _ change: ReadingChange, fits: Bool) -> Bool {
        change == .rolled && !old.stale && !new.stale && old.state != new.state && fits
    }

    /// Whether every reading in `going`, on its way out, is drawn whole in
    /// the window that `room` gives `new`, at the reader's text size.
    @MainActor
    static func fits(_ going: [CardReading], in room: ReadingRoom, for new: CardReading,
                     size: DynamicTypeSize, bold: Bool) -> Bool {
        if room == .line { return true }
        var width = ReadingMetrics.width(of: new.state, size: size, bold: bold)
        if room == .rail(hosted: true) { width = max(width, ReadingMetrics.focus(size: size, bold: bold)) }
        // A point of slack for what the fonts' sums and the layout's pixels
        // can differ by.
        return going.allSatisfy {
            ReadingMetrics.width(of: $0.state, size: size, bold: bold) <= width + room.reach - 1
        }
    }
}

/// How wide a wide card draws a reading, and Focus beside it, from the fonts
/// it draws them in (`SessionCardView.statusBadge`, `FocusControl.face`).
/// Asked only when a reading changes, and kept.
@MainActor
enum ReadingMetrics {
    private struct Key: Hashable {
        let state: DisplayStatus?
        let size: DynamicTypeSize
        let bold: Bool
    }

    private static var known: [Key: CGFloat] = [:]

    /// The glyph, 3pt, and the word in small capitals.
    static func width(of state: DisplayStatus, size: DynamicTypeSize, bold: Bool) -> CGFloat {
        let key = Key(state: state, size: size, bold: bold)
        if let width = known[key] { return width }
        let font = font(.caption2, size: size, bold: bold)
        let word = (state.label.uppercased() as NSString).size(withAttributes: [.font: font, .kern: 0.5]).width
        let width = glyph(Theme.symbol(for: state), font) + 3 + word
        known[key] = width
        return width
    }

    /// Focus as a wide card draws it: its glyph, 4pt, its word, and 12pt
    /// either side.
    static func focus(size: DynamicTypeSize, bold: Bool) -> CGFloat {
        let key = Key(state: nil, size: size, bold: bold)
        if let width = known[key] { return width }
        let font = font(.subheadline, size: size, bold: bold)
        let word = ("Focus" as NSString).size(withAttributes: [.font: font]).width
        let width = glyph("macwindow.on.rectangle", font) + Theme.Space.xxs + word + 2 * Theme.Space.sm
        known[key] = width
        return width
    }

    /// A text style at a size, semibold, as the badge and Focus are set.
    static func font(_ style: UIFont.TextStyle, size: DynamicTypeSize, bold: Bool) -> UIFont {
        let traits = UITraitCollection { traits in
            traits.preferredContentSizeCategory = UIContentSizeCategory(size)
            traits.legibilityWeight = bold ? .bold : .regular
        }
        let points = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).pointSize
        return .systemFont(ofSize: points, weight: bold ? .bold : .semibold)
    }

    private static func glyph(_ name: String, _ font: UIFont) -> CGFloat {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: font))?.size.width
            ?? font.pointSize
    }
}

// MARK: - The strip

/// One reading on a strip, in a place of its own that keeps its identity
/// however the strip changes: a reading that comes back, A to B to A, is a
/// new place, and one that takes the place of a reading never seen keeps it.
struct ReadingSlot: Equatable, Identifiable {
    let id: Int
    var reading: CardReading
}

/// What a rolling reading keeps between passes, as a value, so that the
/// DEBUG tables check the rules it runs on (`RollingReading`).
struct StripState: Equatable {
    /// The reading the card last drew, which a change is a change from.
    private(set) var last: CardReading
    /// The readings rolling, oldest first, the one it is rolling to last.
    /// None at rest, where the card draws its reading as it always did.
    private(set) var slots: [ReadingSlot] = []
    /// One more each time a strip goes, so nothing of it survives, a roll
    /// still running included.
    private(set) var epoch = 0
    private var nextSlot = 0
    /// When the last reading was put on the strip.
    private var rolledAt = -Double.infinity

    init(_ reading: CardReading) {
        last = reading
    }

    /// What is drawn for `reading`: the strip, or nothing, which is the
    /// reading at rest. In the pass that brings a change that rolls, before
    /// `receive` has heard of it, the strip that it is about to be, at its
    /// start: the old reading still in the window and the new one under it,
    /// so the new word is never drawn at rest first. `rolls` is asked only
    /// then: a pass that changes nothing about the reading asks nothing.
    func shown(for reading: CardReading, rolls: () -> Bool) -> [ReadingSlot] {
        guard slots.isEmpty, reading != last, rolls() else { return slots }
        return [ReadingSlot(id: nextSlot, reading: last), ReadingSlot(id: nextSlot + 1, reading: reading)]
    }

    /// The readings still on their way out, which have to fit the window
    /// the next one gives (`ReadingPlan.fits`).
    var going: [CardReading] {
        slots.isEmpty ? [last] : slots.map(\.reading)
    }

    /// A pass has brought `reading`, which rolls or not. Whether a roll set
    /// off, which what the stream says then waits for.
    mutating func receive(_ reading: CardReading, rolls: Bool, at now: TimeInterval) -> Bool {
        guard reading != last else { return false }
        let was = last
        last = reading
        guard rolls else {
            drop()
            return false
        }
        if slots.isEmpty {
            slots = [ReadingSlot(id: nextSlot, reading: was), ReadingSlot(id: nextSlot + 1, reading: reading)]
            nextSlot += 2
            rolledAt = now
        } else if now - rolledAt < ReadingMotion.unseen {
            // The reading it was rolling to has not come into the window yet:
            // this one takes its place, on the same roll. If that is the one
            // the strip set off from, nothing has changed after all.
            slots[slots.count - 1].reading = reading
            if slots[slots.count - 2].reading == reading {
                drop()
                return false
            }
        } else {
            slots.append(ReadingSlot(id: nextSlot, reading: reading))
            nextSlot += 1
            rolledAt = now
        }
        return true
    }

    /// Every roll of strip `epoch` has landed: the card draws its reading at
    /// rest, the very reading the strip came to rest on.
    mutating func landed(_ epoch: Int) {
        guard epoch == self.epoch, !slots.isEmpty else { return }
        slots = []
        self.epoch += 1
    }

    /// The strip goes, at once, and the reading is drawn at rest.
    mutating func drop() {
        guard !slots.isEmpty else { return }
        slots = []
        epoch += 1
    }
}

/// A card's reading, which turns over when the card's state changes: the
/// old reading rises out of a window one line tall and the new one rises
/// into it from below, one rigid strip, so no two words are ever drawn in one
/// place and the window is never empty.
///
/// At rest it is `cell` and nothing else: the card draws its reading as it
/// always did. While it rolls, `cell` for the new reading is laid out where
/// it will stand and is not drawn, so the card has its new size from the
/// update on, as it always did, and nothing is laid out again when the roll
/// is over. The strip is drawn over it.
///
/// `room` is where the readings stand (`ReadingRoom`): beside a name at the
/// trailing edge, a wider one reaching out of the room on the leading side,
/// and on a line of their own at its leading edge.
struct RollingReading<Cell: View>: View {
    let reading: CardReading
    let room: ReadingRoom
    let cell: (CardReading) -> Cell

    @Environment(\.readingChange) private var change
    @Environment(\.cardFlights) private var flights
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.legibilityWeight) private var weight
    /// `ReadingMotion.margin` at the reader's text size, with the glyphs.
    @ScaledMetric(relativeTo: .caption2) private var margin = ReadingMotion.margin
    @State private var strip: StripState

    init(reading: CardReading, room: ReadingRoom, @ViewBuilder cell: @escaping (CardReading) -> Cell) {
        self.reading = reading
        self.room = room
        self.cell = cell
        _strip = State(initialValue: StripState(reading))
    }

    var body: some View {
        let shown = strip.shown(for: reading) { rolls(strip.going, to: reading) }
        cell(reading)
            .opacity(shown.isEmpty ? 1 : 0)
            .overlay(alignment: .topLeading) {
                if !shown.isEmpty {
                    ReadingStrip(slots: shown, epoch: strip.epoch, reach: room.reach, margin: margin,
                                 cell: cell) { epoch in
                        quietly { strip.landed(epoch) }
                    }
                    .id(strip.epoch)
                }
            }
            .onChange(of: reading) { old, reading in
                var next = strip
                let rolled = next.receive(reading, rolls: rolls(strip.going, to: reading), at: CardFlights.now)
                quietly { strip = next }
                // A card opens and closes in the roll's own time, also where
                // its word is drawn (`Unfolding`), and is waited for to the
                // end. A List gives no row a new height while it slides, so
                // what was left of an opening when a new card arrived, 0.30 s
                // into it, the rows made up in a step of 2 to 4pt at rest.
                let unfolds = change == .rolled && (old.state == .blocked) != (reading.state == .blocked)
                if rolled || unfolds { flights?.turn(for: unfolds ? ReadingMotion.roll : ReadingMotion.landed) }
            }
            // A pass that is drawn takes a strip with it: a list, a
            // reconnect, the board turned or its text resized, a return to
            // the app. What the reader comes back to is at rest.
            .onChange(of: change) { _, change in
                if change == .drawn && !strip.slots.isEmpty { quietly { strip.drop() } }
            }
    }

    private func rolls(_ going: [CardReading], to new: CardReading) -> Bool {
        guard let old = going.last, ReadingPlan.rolls(from: old, to: new, change, fits: true) else { return false }
        return ReadingPlan.fits(going, in: room, for: new, size: typeSize, bold: weight == .bold)
    }

    /// The strip is put on, taken off and changed with nothing animated: only
    /// its own roll moves it.
    private func quietly(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }
}

/// How many rolls a strip has set off that have not landed. A box, so that
/// counting redraws nothing.
private final class RollCount {
    var running = 0
}

/// The strip itself: every reading, one line apart, the newest where the
/// card's reading stands at rest and each older one a line above it, risen
/// as far as the roll has gone, and drawn only within the window.
private struct ReadingStrip<Cell: View>: View {
    let slots: [ReadingSlot]
    let epoch: Int
    let reach: CGFloat
    let margin: CGFloat
    let cell: (CardReading) -> Cell
    let landed: (Int) -> Void

    @Environment(\.displayScale) private var scale
    @Environment(\.cardFlights) private var flights
    /// The kanban's card form, or `.none` off it, where a roll is set off a
    /// turn later (`start`).
    @Environment(\.laneCard) private var lane
    /// How many lines the strip has risen: what the roll animates. The
    /// newest reading is at rest when this is its place on the strip.
    @State private var risen = 0.0
    @State private var count = RollCount()

    var body: some View {
        StripLayout(margin: margin, scale: scale) {
            ForEach(slots) { slot in
                cell(slot.reading)
            }
        }
        .modifier(Rise(risen: risen, newest: Double(slots.count - 1), margin: margin, scale: scale)
            .ignoredByLayout())
        .clipShape(ReadingWindow(margin: margin, scale: scale, leading: reach))
        .onAppear { start() }
        .onChange(of: slots.count) { start() }
    }

    /// The roll, set off where the strip asks for it: on the kanban in that
    /// pass, off it a turn of the main actor later. In a List row a roll set
    /// off in the pass that drew the strip was taken to its end within a frame
    /// about half the time (20 of 40 in the simulator); a turn later, 40 of 40
    /// ran their 0.40 s. The kanban's eager columns never showed it.
    private func start() {
        guard lane == .none else { return roll() }
        Task { @MainActor in roll() }
    }

    /// Up to the newest reading. Set off from inside the strip, in an
    /// animation of its own: the board takes every animation an update
    /// brings off a card's contents.
    private func roll() {
        let newest = Double(slots.count - 1)
        guard newest > risen else { return }
        #if DEBUG
        if lane == .none {
            let state = slots[slots.count - 1].reading.state.rawValue
            Logger.kanban.info("strip roll \(epoch) to \(state, privacy: .public)")
        }
        #endif
        count.running += 1
        withAnimation(ReadingMotion.animation, completionCriteria: .removed) {
            risen = newest
        } completion: {
            #if DEBUG
            if lane == .none { Logger.kanban.info("strip landed \(epoch)") }
            #endif
            count.running -= 1
            settle()
        }
    }

    /// Every roll on the strip has landed: it goes, but not while a card is
    /// in flight. Taking it off is a pass of the main thread, 18 to 31 ms in
    /// the simulator, some 0.5 s after the change: in the middle of a flight,
    /// the card it was on or another, it once held the card still for 48 ms
    /// and then jumped it 59pt, as a removal did (`HeldFrames.release`). At
    /// rest the strip draws the reading exactly as the card does, so it can
    /// stay until the cards have landed, and a roll that comes meanwhile keeps
    /// it.
    private func settle() {
        guard count.running == 0 else { return }
        guard let flights, flights.inFlight else { return landed(epoch) }
        let wait = flights.landing - CardFlights.now
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(4))
            settle()
        }
    }
}

/// The readings, one pitch apart, by their first baselines: the newest
/// exactly where the card's own reading stands, laid out in the same room,
/// and each older one a pitch above. A word that gives way to its figures is
/// laid out as it is at rest, and stands on the same line.
private struct StripLayout: Layout {
    let margin: CGFloat
    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.last?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let newest = subviews.last else { return }
        let room = ProposedViewSize(bounds.size)
        let pitch = ReadingWindow.pitch(bounds.height, margin, scale)
        let line = newest.dimensions(in: room)[.firstTextBaseline]
        for (index, subview) in subviews.enumerated() {
            let above = CGFloat(subviews.count - 1 - index)
            let own = index == subviews.count - 1 ? line : subview.dimensions(in: room)[.firstTextBaseline]
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + line - own - above * pitch),
                          anchor: .topLeading, proposal: room)
        }
    }
}

/// The strip, down from where it stands at rest by the lines it has still to
/// rise. One transform, as the lift is (`Raised`): `.offset` is rounded to
/// whole pixels, and the word would tick at the slow end. At rest it is no
/// transform at all.
private struct Rise: GeometryEffect {
    var risen: Double
    let newest: Double
    let margin: CGFloat
    let scale: CGFloat

    var animatableData: Double {
        get { risen }
        set { risen = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let left = newest - risen
        guard left != 0 else { return ProjectionTransform() }
        return ProjectionTransform(CGAffineTransform(translationX: 0,
                                                     y: left * ReadingWindow.pitch(size.height, margin, scale)))
    }
}

/// What can be seen of the strip: the reading's own line, with `margin`
/// above it and the rest of a pitch below, so exactly one pitch tall; and,
/// across, the room, with `leading` more on the leading side and a point on
/// the trailing.
private struct ReadingWindow: Shape {
    let margin: CGFloat
    let scale: CGFloat
    let leading: CGFloat

    func path(in rect: CGRect) -> Path {
        let top = (margin * scale).rounded() / scale
        return Path(CGRect(x: rect.minX - leading, y: rect.minY - top, width: rect.width + leading + 1,
                           height: Self.pitch(rect.height, margin, scale)))
    }

    /// From one reading to the next: the line and a margin either side, in
    /// whole pixels, so a reading at rest is never between two.
    static func pitch(_ line: CGFloat, _ margin: CGFloat, _ scale: CGFloat) -> CGFloat {
        let pixel = max(1, scale)
        return ((line + 2 * margin) * pixel).rounded() / pixel
    }
}

// MARK: - The mark

/// The mark a card's edge takes when its state changes where it stands: the
/// edge in the new state's ink, at about half the landing mark's strength,
/// rising once the new reading has landed. Drawn by `MarkView`, on the very
/// line the landing mark is drawn on, so a card has one mark at a time. Off
/// the kanban, where nothing is carried, a change of turn takes the landing
/// mark where the card stands (`inPlace`).
enum ReadingMark {
    enum Plan: Equatable {
        /// Nothing new: no change of state, a card that is carried (it is
        /// marked where it lands), a mark that shows already and only takes
        /// the new ink, or a burst whose mark has been and gone.
        case none
        /// The mark for a change in place goes, if it is due or showing: as
        /// quickly as a card setting off loses one, the change it was for
        /// having been drawn over. A landing mark stays.
        case fade
        /// A mark: its opacity at each of `times`, of `duration`, from now.
        case mark(values: [Float], times: [Double], duration: TimeInterval)
    }

    /// From `was` to `now`, with the card where it stood. `landing` and
    /// `reading` are whether a landing mark, or a mark for a change in place,
    /// is due or showing (`dueOrShowing`); `showing` how strong a mark is
    /// drawn now; `since` how long since the card's edge last rose (a landing
    /// counts); and `increased` Increase Contrast.
    static func plan(was: DisplayStatus, now: DisplayStatus, change: ReadingChange, landing: Bool,
                     reading: Bool, showing: Float, since: TimeInterval, increased: Bool) -> Plan {
        guard was != now else { return .none }
        if change == .drawn { return reading ? .fade : .none }
        // Red is the alarm's alone, and a card that is blocked has always
        // flown to Needs you, where it is marked as it lands.
        guard now != .blocked, !landing, showing < ReadingMotion.markGone,
              since >= ReadingMotion.markApart else { return .none }
        let peak = increased ? ReadingMotion.markPeakIncreased : ReadingMotion.markPeak
        if change == .marked {
            let length = ReadingMotion.markHeld + ReadingMotion.markHeldFall
            return .mark(values: [peak, peak, 0], times: [0, ReadingMotion.markHeld / length, 1], duration: length)
        }
        let rise = ReadingMotion.markWait + ReadingMotion.markRise
        let fall = rise + ReadingMotion.markHold
        let length = fall + ReadingMotion.markFall
        return .mark(values: [0, 0, peak, peak, 0],
                     times: [0, ReadingMotion.markWait / length, rise / length, fall / length, 1],
                     duration: length)
    }

    /// Off the kanban (the phone's card, the stacked board's), where no card
    /// is carried: from `was` to `now` where it stands. A change of turn, one
    /// the kanban would carry to another column (`Lane`), has the landing
    /// mark's ink and shape, rising as the reading lands from whatever shows,
    /// so a finish is never less than the phase change before it. A phase
    /// change has the mark for a change in place (`plan`). A change into
    /// BLOCKED has none, the needs-you bar being its alarm, and a mark due or
    /// showing goes.
    static func inPlace(was: DisplayStatus, now: DisplayStatus, change: ReadingChange, reading: Bool,
                        showing: Float, since: TimeInterval, increased: Bool) -> Plan {
        guard was != now else { return .none }
        if change == .drawn || now == .blocked { return reading ? .fade : .none }
        guard Lane(was) != Lane(now) else {
            return plan(was: was, now: now, change: change, landing: false, reading: reading, showing: showing,
                        since: since, increased: increased)
        }
        if change == .marked {
            return .mark(values: [1, 1, 0], times: [0, 0.9, 1], duration: KanbanMotion.markHeld)
        }
        let rise = ReadingMotion.markWait + KanbanMotion.markRise
        let length = rise + KanbanMotion.markFall
        let from = min(max(showing, 0), 1)
        return .mark(values: [from, from, 1, 0], times: [0, ReadingMotion.markWait / length, rise / length, 1],
                     duration: length)
    }

    /// Whether a mark that begins at `begin` and lasts `duration` is due or
    /// showing at `now`, on the edge's own clock: due until it begins,
    /// showing until it ends, and over from then on. By its times, and not by
    /// whether the edge still holds it: Core Animation takes a mark that has
    /// ended off the layer only when it next comes to the layer, which can be
    /// seconds later, and a landing mark long gone kept the first change in
    /// place after it unmarked.
    static func dueOrShowing(begin: TimeInterval, lasting duration: TimeInterval, at now: TimeInterval) -> Bool {
        now < begin + duration
    }

    /// Whether a mark that is drawn takes its new ink over the colours' time,
    /// as the card's own edge does, rather than at once: in a pass that
    /// moves, where it shows.
    static func easesInk(_ change: ReadingChange, showing: Float) -> Bool {
        change == .rolled && showing > 0
    }
}

// MARK: - Checks

#if DEBUG
/// The reading's rules, checked when demo mode starts in a debug build, with
/// the board's other tables and for their reason: a capture shows one frame
/// of one roll, and these are about every change, burst and size.
@MainActor
enum KanbanReading {
    static func verify() {
        verifyChange()
        verifyPlan()
        verifyStrip()
        verifyBursts()
        verifyMark()
        verifyInPlace()
        verifyWindow()
        verifyRoom()
        verifyContrast()
        verifyColumns()
        verifyFlights()
    }

    private static let fresh = { (state: DisplayStatus) in CardReading(state: state, stale: false) }

    /// Which passes roll, mark or draw.
    private static func verifyChange() {
        assert(ReadingChange(isLive: true, moves: true) == .rolled, "a live pass that moves rolls")
        assert(ReadingChange(isLive: true, moves: false) == .marked, "Reduce Motion marks")
        assert(ReadingChange(isLive: false, moves: false) == .drawn, "what is not live is drawn")
        assert(EnvironmentValues().readingChange == .drawn, "a card no board gates draws every change")
    }

    private static func verifyPlan() {
        let planning = fresh(.planning), coding = fresh(.coding)
        assert(ReadingPlan.rolls(from: planning, to: coding, .rolled, fits: true), "a phase, live")
        assert(!ReadingPlan.rolls(from: planning, to: coding, .marked, fits: true), "not under Reduce Motion")
        assert(!ReadingPlan.rolls(from: planning, to: coding, .drawn, fits: true), "not drawn")
        assert(!ReadingPlan.rolls(from: planning, to: coding, .rolled, fits: false), "not where it would be cut")
        assert(!ReadingPlan.rolls(from: coding, to: CardReading(state: .coding, stale: true), .rolled, fits: true),
               "going stale is drawn")
        assert(!ReadingPlan.rolls(from: CardReading(state: .coding, stale: true), to: fresh(.testing), .rolled,
                                  fits: true), "a stale reading never rolls, waking or not")
        assert(!ReadingPlan.rolls(from: coding, to: coding, .rolled, fits: true), "the same reading")
        assert(ReadingPlan.rolls(from: coding, to: fresh(.blocked), .rolled, fits: true), "a card carried rolls")
        assert(ReadingPlan.rolls(from: fresh(.done), to: fresh(.idle), .rolled, fits: true), "done to idle")
        assert(ReadingPlan.rolls(from: coding, to: fresh(.working), .rolled, fits: true),
               "coding to working: the same colours, and the roll is all of it")
    }

    /// The strip, as `RollingReading` keeps it.
    private static func verifyStrip() {
        let a = fresh(.planning), b = fresh(.coding), c = fresh(.testing)
        var strip = StripState(a)
        assert(strip.shown(for: a) { true }.isEmpty, "at rest it is the reading")
        // In the pass that brings B, before it is heard: the strip it will be.
        let pending = strip.shown(for: b) { true }
        assert(pending.map(\.reading) == [a, b], "the new word is never drawn at rest first")
        assert(strip.receive(b, rolls: true, at: 10), "a roll sets off")
        assert(strip.slots == pending && strip.shown(for: b) { true } == pending,
               "and is the strip the pass drew, place for place")
        // C mid-roll, B in view: it carries on to C.
        assert(strip.receive(c, rolls: true, at: 10.2) && strip.slots.map(\.reading) == [a, b, c], "on to C")
        let ids = strip.slots.map(\.id)
        assert(Set(ids).count == 3, "each in a place of its own")
        strip.landed(strip.epoch)
        assert(strip.slots.isEmpty && strip.last == c, "landed, at rest on C")
        // A drawn change mid-roll: gone at once, and nothing of it survives.
        assert(strip.receive(b, rolls: true, at: 20))
        let epoch = strip.epoch
        assert(!strip.receive(a, rolls: false, at: 20.1) && strip.slots.isEmpty && strip.epoch == epoch + 1,
               "drawn mid-roll")
        strip.landed(epoch)
        assert(strip.slots.isEmpty && strip.epoch == epoch + 1, "a landing from before is nothing")
        // A change before the last reading is in view takes its place…
        assert(strip.receive(b, rolls: true, at: 30) && strip.receive(c, rolls: true, at: 30.03))
        assert(strip.slots.map(\.reading) == [a, c] && strip.slots.map(\.id).count == 2, "C takes B's place")
        // …and back to where it set off from is no change at all.
        strip.landed(strip.epoch)
        assert(strip.receive(a, rolls: true, at: 40) && !strip.receive(c, rolls: true, at: 40.02)
               && strip.slots.isEmpty && strip.last == c, "A and back, unseen: at rest")
        // A comes back, seen: a place of its own.
        assert(strip.receive(a, rolls: true, at: 50) && strip.receive(c, rolls: true, at: 50.2))
        assert(strip.slots.map(\.reading) == [c, a, c] && Set(strip.slots.map(\.id)).count == 3, "A to C to A")

        // Any run of changes: no two of the same reading side by side, the
        // newest always last, and at rest the reading drawn is the last.
        var seed: UInt64 = 0x5EED_0F_4EAD
        func roll(_ count: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(count))
        }
        let readings = [a, b, c, fresh(.working), fresh(.done), CardReading(state: .coding, stale: true)]
        for run in 0..<40 {
            var strip = StripState(a)
            var now = 0.0
            for step in 0..<30 {
                now += [0.01, 0.03, 0.08, 0.2, 0.5][roll(5)]
                let next = readings[roll(readings.count)]
                let rolls = roll(4) > 0 && ReadingPlan.rolls(from: strip.last, to: next, .rolled, fits: true)
                _ = strip.receive(next, rolls: rolls, at: now)
                if roll(5) == 0 { strip.landed(strip.epoch) }
                let shown = strip.slots.map(\.reading)
                assert(zip(shown, shown.dropFirst()).allSatisfy { $0 != $1 }, "run \(run) step \(step): side by side")
                assert(shown.isEmpty || shown.last == strip.last, "run \(run) step \(step): the newest last")
                assert(shown.allSatisfy { !$0.stale }, "run \(run) step \(step): nothing stale rolls")
                assert(Set(strip.slots.map(\.id)).count == shown.count, "run \(run) step \(step): places")
            }
        }
    }

    /// Bursts, frame by frame at 120 Hz: where the strip is, with the store's
    /// wait for a rolling reading (`CardFlights.turn`) and without it.
    private static func verifyBursts() {
        let frame = 1.0 / 120
        func glide(_ t: Double) -> Double { KanbanMotion.glide(t / ReadingMotion.roll) }
        // Changes asked for at `asks`, to readings that differ: when each is
        // applied, held for the last roll's landing or not, and where every
        // roll set off.
        func play(_ asks: [Double], holds: Bool) -> (starts: [Double], lines: Int) {
            let readings = [DisplayStatus.planning, .coding, .testing, .working]
            // From a reading the burst never comes back to.
            var strip = StripState(fresh(.done))
            var starts: [Double] = []
            var turning = -Double.infinity
            var held: [Int] = []
            var index = 0
            func apply(_ at: Double) {
                let next = fresh(readings[index % readings.count])
                index += 1
                if strip.receive(next, rolls: true, at: at) {
                    if starts.isEmpty || at - starts.last! >= ReadingMotion.unseen { starts.append(at) }
                    turning = at + ReadingMotion.landed
                }
            }
            for ask in asks {
                if holds, ask < turning {
                    held.append(index)
                    continue
                }
                if !held.isEmpty {
                    held = []
                    apply(turning)
                }
                apply(ask)
            }
            if !held.isEmpty { apply(turning) }
            return (starts, max(0, strip.slots.count - 1))
        }
        for holds in [true, false] {
            for second in [0.02, 0.05, 0.10, 0.15, 0.20, 0.30] {
                let (starts, lines) = play([0, second], holds: holds)
                let position = { (t: Double) in starts.reduce(0) { $0 + glide(t - $1) } }
                let end = starts.last! + ReadingMotion.roll
                assert(abs(position(end) - Double(lines)) < 1e-9, "at rest \(ReadingMotion.roll) s after the last")
                var speeds: [Double] = []
                var t = 0.0
                while t <= end + frame {
                    speeds.append(position(t + frame) - position(t))
                    t += frame
                }
                let peak = speeds.max() ?? 0
                let jumps = zip(speeds, speeds.dropFirst()).map { abs($1 - $0) }
                assert(jumps.allSatisfy { $0 <= 0.25 * peak }, "second at \(second), held \(holds): no jolt")
                let moving = speeds.indices.filter { speeds[$0] > 1e-12 }
                if let first = moving.first, let last = moving.last {
                    assert((first...last).allSatisfy { speeds[$0] > 0 },
                           "second at \(second), held \(holds): never stops and starts again")
                }
                if holds {
                    assert(starts.count == 1 || starts[1] - starts[0] >= ReadingMotion.landed - 1e-9,
                           "held: the second rolls once the first has landed")
                }
            }
        }
    }

    /// The mark: how it comes, how often, and in what ink.
    private static func verifyMark() {
        func plan(_ was: DisplayStatus = .planning, _ now: DisplayStatus = .coding, _ change: ReadingChange = .rolled,
                  landing: Bool = false, reading: Bool = false, showing: Float = 0, since: TimeInterval = .infinity,
                  increased: Bool = false) -> ReadingMark.Plan {
            ReadingMark.plan(was: was, now: now, change: change, landing: landing, reading: reading,
                             showing: showing, since: since, increased: increased)
        }
        guard case .mark(let values, let times, let duration) = plan() else { return assertionFailure("a mark") }
        assert(plan(.coding, .coding) == .none, "no change, no mark")
        assert(plan(landing: true) == .none, "the landing mark takes the ink")
        assert(plan(showing: 0.3) == .none, "a mark that shows only takes the new ink")
        assert(plan(since: 1.2) == .none && plan(since: ReadingMotion.markApart) != .none, "one to a burst")
        assert(plan(.planning, .coding, .drawn) == .none, "drawn: no mark")
        assert(plan(.planning, .coding, .drawn, reading: true) == .fade
               && plan(.planning, .coding, .drawn, reading: true, showing: 0.3) == .fade,
               "and one for a change in place goes, due or showing")
        assert(plan(.planning, .coding, .drawn, landing: true, showing: 0.8) == .none, "a landing mark stays")
        assert(plan(.coding, .blocked) == .none && plan(.coding, .blocked, .marked) == .none, "never red")
        assert(ReadingMark.easesInk(.rolled, showing: 0.3) && !ReadingMark.easesInk(.marked, showing: 0.3)
               && !ReadingMark.easesInk(.rolled, showing: 0), "the ink eases where it shows and things move")
        // Its shape: nothing until the reading has all but landed, up at its
        // peak, and gone; shorter than the landing mark, and fainter.
        let at = zip(values, times.map { $0 * duration })
        assert(at.allSatisfy { $0.1 < ReadingMotion.markWait - 1e-9 ? $0.0 == 0 : true }, "after the reading lands")
        assert(values.max() == ReadingMotion.markPeak && ReadingMotion.markPeak < 1, "at its peak, under full ink")
        assert(duration - ReadingMotion.markWait < KanbanMotion.markRise + KanbanMotion.markFall,
               "shorter than the landing mark")
        assert(ReadingMotion.markWait + ReadingMotion.markRise >= ReadingMotion.landed, "once the reading has landed")
        assert(values.first == 0 && values.last == 0 && times.first == 0 && times.last == 1, "from nothing to nothing")
        guard case .mark(let held, let heldTimes, let heldFor) = plan(.planning, .coding, .marked) else {
            return assertionFailure("Reduce Motion's mark")
        }
        assert(held == [ReadingMotion.markPeak, ReadingMotion.markPeak, 0]
               && abs(heldTimes[1] * heldFor - ReadingMotion.markHeld) < 1e-9
               && heldFor < KanbanMotion.markHeld, "Reduce Motion: at once, held, shorter than a landing's")
        guard case .mark(let raised, _, _) = plan(increased: true) else { return assertionFailure("IC's mark") }
        assert(raised.max() == ReadingMotion.markPeakIncreased, "Increase Contrast")

        // Due or showing by its own times, as `MarkView` asks it of each mark
        // it has played: a landing mark is due as its card sets off, then
        // shows, then is over, however long the layer keeps it. So the first
        // change in place after it is marked once two seconds have passed
        // since it rose, and under Reduce Motion once its three seconds are.
        let rises = KanbanMotion.mark, lasts = KanbanMotion.markRise + KanbanMotion.markFall
        let landing = { (now: TimeInterval) in ReadingMark.dueOrShowing(begin: rises, lasting: lasts, at: now) }
        assert(landing(0) && landing(rises + lasts / 2) && !landing(rises + lasts) && !landing(rises + 3 * lasts),
               "a landing mark is due, then showing, then over")
        let first = rises + ReadingMotion.markApart
        assert(plan(landing: landing(first - 0.5), since: first - 0.5 - rises) == .none
               && plan(landing: landing(first), since: first - rises) != .none
               && plan(landing: landing(first + 1), since: first + 1 - rises) != .none,
               "the first change in place after a landing is marked, two seconds after it rose")
        let markHeld = KanbanMotion.markHeld
        let stays = { (now: TimeInterval) in ReadingMark.dueOrShowing(begin: 0, lasting: markHeld, at: now) }
        assert(plan(.planning, .coding, .marked, landing: stays(markHeld - 0.5), since: markHeld - 0.5) == .none
               && plan(.planning, .coding, .marked, landing: stays(markHeld + 0.5), since: markHeld + 0.5) != .none,
               "and under Reduce Motion once the landing mark is over")

        // A burst, frame by frame: changes at 0, 0.6 and 1.4 s, the mark's
        // opacity as Core Animation would draw it. One onset.
        var onsets = 0
        var drawn: (start: Double, values: [Float], times: [Double], duration: Double)?
        var rose = -Double.infinity
        for change in [0.0, 0.6, 1.4, 3.0, 3.5] {
            let showing = drawn.map { Float(opacity(at: change - $0.start, $0.values, $0.times, $0.duration)) } ?? 0
            if case .mark(let values, let times, let duration) = plan(reading: showing > 0, showing: showing,
                                                                     since: change - rose) {
                drawn = (change, values, times, duration)
                rose = change
                onsets += 1
            }
        }
        assert(onsets == 2, "0, 0.6 and 1.4 s are one glint; 3 s is another, and 3.5 s none")
    }

    /// The mark off the kanban, where no card is carried (`ReadingMark.inPlace`):
    /// a phase as on the kanban, a change of turn as the kanban's landing, from
    /// whatever shows, and never red.
    private static func verifyInPlace() {
        func inPlace(_ was: DisplayStatus, _ now: DisplayStatus, _ change: ReadingChange = .rolled,
                     reading: Bool = false, showing: Float = 0, since: TimeInterval = .infinity,
                     increased: Bool = false) -> ReadingMark.Plan {
            ReadingMark.inPlace(was: was, now: now, change: change, reading: reading, showing: showing,
                                since: since, increased: increased)
        }
        for was in DisplayStatus.allCases {
            assert(inPlace(was, was) == .none, "\(was): no change, no mark")
            for now in DisplayStatus.allCases where now != was {
                assert(inPlace(was, now, .drawn) == .none && inPlace(was, now, .drawn, reading: true) == .fade,
                       "\(was) to \(now), drawn: no mark, and one due or showing goes")
                if now == .blocked {
                    for change in [ReadingChange.rolled, .marked, .drawn] {
                        assert(inPlace(was, now, change) == .none
                               && inPlace(was, now, change, reading: true, showing: 0.3) == .fade,
                               "\(was) to blocked, \(change): never red, and a mark due or showing goes")
                    }
                } else if Lane(was) == Lane(now) {
                    assert(inPlace(was, now) == ReadingMark.plan(was: was, now: now, change: .rolled, landing: false,
                                                                 reading: false, showing: 0, since: .infinity,
                                                                 increased: false),
                           "\(was) to \(now): a phase, marked as on the kanban")
                } else {
                    guard case .mark(let values, let times, let duration) = inPlace(was, now) else {
                        assertionFailure("\(was) to \(now): a turn")
                        continue
                    }
                    let at = times.map { $0 * duration }
                    assert(values == [0, 0, 1, 0] && times.count == 4 && abs(duration - 1.08) < 1e-9
                           && zip(at, [0, 0.18, 0.28, 1.08]).allSatisfy { abs($0 - $1) < 1e-9 },
                           "\(was) to \(now): a turn, in full ink as the reading lands")
                }
            }
        }

        // From a mark that shows, at once after one, under Reduce Motion and
        // under Increase Contrast.
        guard case .mark(let from, _, _) = inPlace(.coding, .done, showing: 0.4, since: 0.5) else {
            return assertionFailure("a turn, whatever shows and however soon")
        }
        assert(Array(from.prefix(2)) == [0.4, 0.4] && from.max() == 1, "a turn rises from what shows, to full ink")
        guard case .mark(let held, let heldTimes, let heldFor) = inPlace(.coding, .done, .marked) else {
            return assertionFailure("Reduce Motion's turn")
        }
        assert(held == [1, 1, 0] && heldTimes == [0, 0.9, 1] && heldFor == KanbanMotion.markHeld
               && KanbanMotion.markHeld == 3, "Reduce Motion: a landing's mark, at once, held")
        guard case .mark(let raised, _, _) = inPlace(.coding, .done, increased: true),
              case .mark(let phase, _, _) = inPlace(.planning, .coding, increased: true) else {
            return assertionFailure("Increase Contrast's marks")
        }
        assert(raised.max() == 1 && phase.max() == ReadingMotion.markPeakIncreased
               && ReadingMotion.markPeakIncreased == 0.70, "Increase Contrast: a turn in full, a phase at 0.70")
        assert(inPlace(.done, .planning, since: 1) != .none && inPlace(.planning, .coding, since: 1) == .none,
               "a phase a second after a turn is not marked")

        // A burst, frame by frame at 120 Hz, the edge as Core Animation would
        // draw it: a phase, a finish 0.6 s later, a change in Done, back to
        // work and a phase. Three onsets, the phase's, the finish's and the
        // return's, and the finish rises from what the phase's mark showed.
        let changes: [(at: Double, to: DisplayStatus)] = [(0, .coding), (0.6, .done), (1.4, .idle),
                                                          (3.0, .planning), (3.5, .coding)]
        var state = DisplayStatus.planning
        var drawn: (start: Double, values: [Float], times: [Double], duration: Double)?
        var rose = -Double.infinity
        var onsets: [Double] = []
        var finish: Double?
        var next = 0
        var curve: [(t: Double, opacity: Double)] = []
        func shows(_ t: Double) -> Double {
            drawn.map { opacity(at: t - $0.start, $0.values, $0.times, $0.duration) } ?? 0
        }
        for step in 0...600 {
            let t = Double(step) / 120
            if next < changes.count, changes[next].at <= t + 1e-9 {
                let to = changes[next].to
                next += 1
                let showing = shows(t)
                if to == .done { finish = showing }
                let reading = drawn.map { ReadingMark.dueOrShowing(begin: $0.start, lasting: $0.duration, at: t) }
                switch inPlace(state, to, reading: reading ?? false, showing: Float(showing), since: t - rose) {
                case .mark(let values, let times, let duration):
                    drawn = (t, values, times, duration)
                    rose = t
                    onsets.append(t)
                case .fade:
                    drawn = nil
                case .none:
                    break
                }
                state = to
            }
            curve.append((t, shows(t)))
        }
        assert(onsets.count == 3 && zip(onsets, [0, 0.6, 3.0]).allSatisfy { abs($0 - $1) < 1e-9 },
               "a phase, the finish 0.6 s after it, and the return to work at 3 s: three marks")
        let peak = 0.6 + ReadingMotion.markWait + KanbanMotion.markRise
        if let finish {
            assert(finish > 0.05, "the phase's mark still shows as the card finishes")
            assert(curve.filter { $0.t > 0.6 + 1e-9 && $0.t <= peak + 1e-9 }.allSatisfy { $0.opacity >= finish - 1e-9 },
                   "the finish never dips below what the phase showed")
            assert(curve.filter { $0.t > 0.6 && $0.t < 0.6 + 1.08 }.map(\.opacity).max() ?? 0 > 0.98,
                   "and reaches full ink")
        } else {
            assertionFailure("the finish")
        }
    }

    /// A keyframe animation's value at `t`, as `MarkView.play` sets it up:
    /// eased out going up, (0.4, 0, 0.2, 1) going down.
    private static func opacity(at t: Double, _ values: [Float], _ times: [Double], _ duration: Double) -> Double {
        let u = t / duration
        guard u > 0, u < 1 else { return 0 }
        for index in 1..<times.count where u <= times[index] {
            let from = Double(values[index - 1]), to = Double(values[index])
            let local = (u - times[index - 1]) / max(times[index] - times[index - 1], 1e-9)
            let eased = to < from ? bezier(0.4, 0, 0.2, 1, local) : bezier(0, 0, 0.58, 1, local)
            return from + (to - from) * eased
        }
        return 0
    }

    private static func bezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ x: Double) -> Double {
        func point(_ t: Double, _ a: Double, _ b: Double) -> Double {
            3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t
        }
        var low = 0.0, high = 1.0
        for _ in 0..<50 {
            let mid = (low + high) / 2
            if point(mid, x1, x2) < x { low = mid } else { high = mid }
        }
        return point((low + high) / 2, y1, y2)
    }

    /// The window at every text size, on the iPad's 2x screens and the
    /// phone's 3x ones (the kanban's cards, the phone's, the stacked board's),
    /// from the fonts and glyphs themselves: every glyph inside it, and at
    /// every step of a roll exactly one word's height of ink in it, never two
    /// in one place.
    private static func verifyWindow() {
        var screens: [(scale: CGFloat, size: DynamicTypeSize)] = []
        for scale: CGFloat in [2, 3] {
            screens += DynamicTypeSize.allCases.map { (scale, $0) }
        }
        for (scale, size) in screens {
            let at = "\(size) at \(Int(scale))x"
            let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
            let font = ReadingMetrics.font(.caption2, size: size, bold: false)
            let margin = UIFontMetrics(forTextStyle: .caption2).scaledValue(for: ReadingMotion.margin,
                                                                           compatibleWith: traits)
            let line = (font.lineHeight * scale).rounded(.up) / scale
            let pitch = ReadingWindow.pitch(line, margin, scale)
            let top = (margin * scale).rounded() / scale
            assert(abs(pitch - line - 2 * margin) <= 0.5 / scale + 1e-9, "\(at): the pitch is the window")
            // The glyphs stand centred on the line (`statusBadge`).
            for state in DisplayStatus.allCases {
                let image = UIImage(systemName: Theme.symbol(for: state),
                                    withConfiguration: UIImage.SymbolConfiguration(font: font))
                let overhang = ((image?.size.height ?? 0) - line) / 2
                assert(overhang <= margin - 0.5, "\(at): \(state)'s glyph stands \(overhang)pt out of its line")
            }
            // The capitals of two readings a pitch apart, risen `s` of a line,
            // in the window: never in one place, one cap height between them.
            let capTop = font.ascender - font.capHeight
            for step in 0...100 {
                let rise = CGFloat(step) / 100 * pitch
                var ink: CGFloat = 0
                var spans: [ClosedRange<CGFloat>] = []
                for reading in 0..<2 {
                    let shift = CGFloat(reading) * pitch - rise
                    let span = (capTop + shift)...(font.ascender + shift)
                    spans.append(span)
                    let seen = max(0, min(span.upperBound, -top + pitch) - max(span.lowerBound, -top))
                    ink += seen
                }
                assert(!spans[0].overlaps(spans[1]), "\(at): two words in one place")
                assert(abs(ink - font.capHeight) < 0.01, "\(at), \(step)%: one word's height of ink")
            }
        }
    }

    /// Where a wider reading going out fits the window a wide card gives it.
    private static func verifyRoom() {
        let inProgress: [DisplayStatus] = [.planning, .coding, .testing, .working]
        let railed: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge,
                                         .accessibility1, .accessibility2]
        // With a machine, every change fits at every size a wide card is
        // drawn at, and on to the accessibility sizes where a card wide
        // enough keeps its rail beside the text (`cardIsColumnWide`): the rail
        // is Focus's width.
        for size in railed {
            for old in DisplayStatus.allCases {
                for new in DisplayStatus.allCases {
                    assert(ReadingPlan.fits([fresh(old)], in: .rail(hosted: true), for: fresh(new), size: size,
                                            bold: false), "\(size): \(old) to \(new) on a card with a machine")
                }
            }
        }
        // With none, the rail is the reading's own width: every change in
        // place fits at the default size and smaller, where an 11-inch iPad
        // draws its wide cards.
        for size in [DynamicTypeSize.xSmall, .small, .medium, .large] {
            let pairs = inProgress.flatMap { old in inProgress.map { (old, $0) } } + [(.done, .idle), (.idle, .done)]
            for (old, new) in pairs {
                assert(ReadingPlan.fits([fresh(old)], in: .rail(hosted: false), for: fresh(new), size: size,
                                        bold: false), "\(size): \(old) to \(new), in place, with no machine")
            }
        }
        // At the default size, with no machine, every change fits but one
        // from work or BLOCKED into DONE or IDLE, whose wider word going out
        // the rail would cut: that one is drawn (`ReadingPlan.rolls`).
        let finished: Set<DisplayStatus> = [.done, .idle]
        for old in DisplayStatus.allCases {
            for new in DisplayStatus.allCases {
                let fits = ReadingPlan.fits([fresh(old)], in: .rail(hosted: false), for: fresh(new), size: .large,
                                            bold: false)
                assert(fits == !(finished.contains(new) && !finished.contains(old)),
                       "\(old) to \(new) at the default size, with no machine")
            }
        }
        // A blocked card's row off the kanban: every reading rolls out of it
        // up to the default size, and past that all but PLANNING, which would
        // come out over the name and is drawn.
        for size in railed {
            for old in DisplayStatus.allCases {
                let fits = ReadingPlan.fits([fresh(old)], in: .row, for: fresh(.blocked), size: size, bold: false)
                assert(fits == (old != .planning || size <= .large), "\(size): \(old) to blocked, on the name's line")
            }
        }
        // A narrow card's line holds any reading.
        assert(ReadingPlan.fits([fresh(.planning)], in: .line, for: fresh(.idle), size: .xxxLarge, bold: true),
               "a line")
    }

    /// How much the mark says over the edge, at standard contrast and at
    /// increased, from the palette itself.
    private static func verifyContrast() {
        func components(_ color: Color, high: Bool) -> (Double, Double, Double) {
            let traits = UITraitCollection(accessibilityContrast: high ? .high : .normal)
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            UIColor(color).resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            return (Double(red), Double(green), Double(blue))
        }
        func luminance(_ c: (Double, Double, Double)) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.0) + 0.7152 * linear(c.1) + 0.0722 * linear(c.2)
        }
        // The ink at `share` over the edge, as the layers are composited, and
        // how many times brighter that is than the edge.
        func step(_ state: DisplayStatus, _ share: Double, high: Bool) -> Double {
            let edge = components(Theme.cardBorder, high: high)
            let ink = components(Theme.color(for: state), high: high)
            let mixed = (edge.0 + (ink.0 - edge.0) * share, edge.1 + (ink.1 - edge.1) * share,
                         edge.2 + (ink.2 - edge.2) * share)
            return (luminance(mixed) + 0.05) / (luminance(edge) + 0.05)
        }
        for state in [DisplayStatus.idle, .planning, .coding, .testing, .working, .done] {
            let standard = step(state, Double(ReadingMotion.markPeak), high: false) - 1
            let landing = step(state, 1, high: false) - 1
            assert(standard > 0.6 && standard < 0.5 * landing, "\(state): seen, and under half a landing")
            let increased = step(state, Double(ReadingMotion.markPeakIncreased), high: true) - 1
            let landingIncreased = step(state, 1, high: true) - 1
            assert(increased > step(state, Double(ReadingMotion.markPeak), high: true) - 1
                   && increased <= 0.7 * landingIncreased,
                   "\(state): more under Increase Contrast, and still the smaller mark")
        }
    }

    /// Which changes keep a card where it stands, by the columns' own rules
    /// (`ColumnPlaces`): those it is marked for where it stands, the others
    /// where it lands, and never both. Every ordered pair of states, on a
    /// card alone and as one of three in Done.
    private static func verifyColumns() {
        var clock: Int64 = 0
        func card(_ id: String, _ state: DisplayStatus) -> Session {
            clock += 1
            var session = Session(id: id, name: id, status: state.agentStatus ?? .coding, message: "",
                                  project: "api", homeProject: "api", createdAt: 0, updatedAt: clock)
            if state == .working {
                session.subtasks = Subtasks(items: [Subtask(id: "s", n: 1, label: "s", state: .coding, activity: "")],
                                            done: 0, turnEnded: true)
            }
            assert(session.displayStatus == state, "a card that wears \(state)")
            return session
        }
        // Whether the change of `id` to `to` carries it, on `board`.
        func carries(_ board: [Session], _ id: String, to: DisplayStatus) -> Bool {
            let before = ColumnPlaces().resolved(for: board)
            let after = before.resolved(for: board.map { $0.id == id ? card(id, to) : $0 })
            return after.lift(of: id) != before.lift(of: id)
        }
        let inProgress: Set<DisplayStatus> = [.planning, .coding, .testing, .working]
        let over: Set<DisplayStatus> = [.done, .idle]
        for from in DisplayStatus.allCases {
            for to in DisplayStatus.allCases where to != from {
                let alone = carries([card("a", from)], "a", to: to)
                let working = inProgress.contains(from) && inProgress.contains(to)
                let stays = working || (over.contains(from) && over.contains(to))
                assert(alone != stays, "\(from) to \(to) alone: \(stays ? "in place" : "carried")")
                // Red never changes in place, so no reading mark is red.
                assert(!stays || (from != .blocked && to != .blocked), "\(from) to \(to): blocked flies")
                // Off the kanban a card is marked in full ink where the kanban
                // would carry it, but the red one.
                var full = false
                if case .mark(let values, _, _) = ReadingMark.inPlace(was: from, now: to, change: .rolled,
                                                                      reading: false, showing: 0, since: .infinity,
                                                                      increased: false) {
                    full = values.max() == 1
                }
                assert(full == (alone && to != .blocked), "\(from) to \(to): full ink off the kanban as it is carried")
            }
        }
        // In Done: the last done card that goes idle stands where it stood,
        // and any other is carried below them; an idle card that finishes is
        // carried to the top.
        let done = [card("d1", .done), card("d2", .done), card("d3", .done), card("i", .idle)]
        let places = ColumnPlaces().resolved(for: done)
        assert(places.columns[Lane.done.rawValue] == ["d3", "d2", "d1", "i"], "Done, newest first")
        assert(!carries(done, "d1", to: .idle), "the last done card going idle stands")
        assert(carries(done, "d3", to: .idle) && carries(done, "d2", to: .idle), "any other is carried")
        assert(carries(done, "i", to: .done), "and an idle card that finishes goes to the top")
    }

    /// What waits for a rolling reading, and what does not.
    private static func verifyFlights() {
        let flights = CardFlights()
        assert(flights.settles == 0 && !flights.inFlight, "at rest")
        flights.turn(for: ReadingMotion.landed)
        assert(flights.settles > CardFlights.now && !flights.inFlight,
               "the stream waits for a roll; a tap on Focus does not")
        flights.setOff(for: 5)
        assert(flights.settles == flights.landing && flights.inFlight, "the later of the two")
    }
}
#endif
