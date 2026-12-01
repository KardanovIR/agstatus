//
//  KanbanLayout.swift
//  AgStatus
//
//  The iPad's kanban board as values: which column each card is in, the order
//  of every column, what a heading counts, which cards cannot be read without
//  scrolling, and which form a card takes at a column's width. The rules and
//  the reasons are in docs/design/ipad-kanban.md. The movement is in
//  KanbanMotion.swift, and the views in KanbanBoard.swift.
//
//  No views, so that the assertion tables at the bottom can check all of it.
//  They run beside BoardLayout.swift's when demo mode starts in a debug build.
//

import SwiftUI

// MARK: - Columns

/// A column of the iPad's board, left to right: whose turn it is.
///
/// In progress stands in the middle because nearly every move starts or ends
/// there, so the way a card goes says what happened: left, it needs you;
/// right, it has finished. The commonest move never crosses Needs you.
enum Lane: Int, CaseIterable, Hashable, Sendable {
    case needsYou, inProgress, done

    /// From what the card wears. Every phase is one column, so a phase change
    /// never moves a card, and WORKING is at work; idle waits below done.
    init(_ status: DisplayStatus) {
        switch status {
        case .blocked: self = .needsYou
        case .planning, .coding, .testing, .working: self = .inProgress
        case .done, .idle: self = .done
        }
    }

    var title: String {
        switch self {
        case .needsYou: "Needs you"
        case .inProgress: "In progress"
        case .done: "Done"
        }
    }

    /// What the column says while it holds nothing, on a board that can know
    /// that (`ColumnHeading.known`).
    var emptyLine: String {
        switch self {
        case .needsYou: "Nothing needs you"
        case .inProgress: "Nothing in progress"
        case .done: "Nothing finished"
        }
    }

    /// One column's width on a board `width` points wide inside its gutters:
    /// three equal columns, as far apart as two projects are.
    static func column(in width: CGFloat) -> CGFloat {
        BoardArrangement.track(width: width, count: allCases.count, gap: BoardArrangement.sectionGap)
    }
}

extension Session {
    /// The kanban column this card stands in.
    var lane: Lane { Lane(displayStatus) }

    /// Whether the kanban leaves the card where it is as it goes from `old`
    /// to this: the same column, the same side of the line between done and
    /// idle, the same project, and the same session. A session dismissed on
    /// the server that posts again is made anew there, under its old id.
    ///
    /// Only what its own place follows from. Other cards can still move it up
    /// or down.
    func keepsPlace(from old: Session) -> Bool {
        lane == old.lane && (displayStatus == .idle) == (old.displayStatus == .idle)
            && createdAt == old.createdAt && projectKey == old.projectKey
    }
}

// MARK: - Card form

/// The form a session's card takes in a column. `.none`, the default, is
/// today's card, on the phone and everywhere else that is not a kanban.
///
/// One Equatable value, the same for every card and constant between hook
/// events, so reading it never runs a card again.
enum LaneCard: Equatable, Sendable {
    case none, wide, narrow

    /// Wide needs the room a card has always needed beside its rail:
    /// `BoardArrangement.minColumn`, scaled with the reader's text.
    static func resolve(column: CGFloat, minColumn: CGFloat) -> LaneCard {
        column >= minColumn ? .wide : .narrow
    }

    /// The first line of the card's name, down from the card's top edge, at
    /// `scale` times the default text size: what has to be in view for the
    /// card to be read (`HiddenCards`). A wide card opens with it, under its
    /// 8pt of padding; a narrow one has 7pt, its state line and 4pt first.
    /// A line of title3 is 25pt and one of caption 15. The lines grow with
    /// the text, and the spacing does not.
    func nameLine(scale: CGFloat) -> Span {
        let top = self == .narrow ? 7 + 15 * scale + 4 : 8
        return Span(top: top, bottom: top + 25 * scale)
    }
}

private struct LaneCardKey: EnvironmentKey {
    static let defaultValue = LaneCard.none
}

extension EnvironmentValues {
    /// The kanban's card form; `.none` off the kanban (`LaneCard`).
    var laneCard: LaneCard {
        get { self[LaneCardKey.self] }
        set { self[LaneCardKey.self] = newValue }
    }
}

// MARK: - Where a card stands

/// A place on the board: a column, and how far down it.
struct CardSlot: Equatable {
    var column = 0
    var rank = 0

    /// The head of a column, above its first card: where the heading that
    /// VoiceOver reads stands (`SpokenHeading`).
    static func head(of lane: Lane) -> CardSlot {
        CardSlot(column: lane.rawValue, rank: -1)
    }

    var isHead: Bool { rank < 0 }

    /// Its place in VoiceOver's order, highest first: one column at a time,
    /// each from its heading down. A hosted board holds fifty cards at most,
    /// so a thousand to a column leaves room.
    var readingPriority: Double { -Double(column * 1000 + rank) }
}

/// Which column each card is in and the order of every column, kept by the
/// board view as `CardSides` is: resolved purely in body, stored in onChange,
/// and resolving the answer again gives the same answer.
///
/// In progress keeps the order the board has always had, projects in the
/// shared order and then the store's, so a card that comes back to it returns
/// to its place and a project's cards stay together. Needs you and Done put
/// the latest arrival on top, where it lands in view, and every idle card
/// below the done ones. Only an arrival is remembered, never a time:
/// `updatedAt` changes with every report, so it orders the cards that come
/// together, which on a first fill is all of them, and after that nothing.
///
/// `store.sessions` is never reordered: its order is the phone's.
struct ColumnPlaces: Equatable {
    private struct Place: Equatable {
        let lane: Lane
        let idle: Bool
        let createdAt: Int64
        /// When it came to where it is: one more than any card before it.
        let arrival: Int
        /// What it is drawn above. `arrival` when it came from another
        /// column; 0 when it was not on the board, so that it fades in UNDER
        /// the cards making room for it and never over them.
        var lift: Int

        init(_ session: Session, arrival: Int, lift: Int) {
            lane = session.lane
            idle = session.displayStatus == .idle
            createdAt = session.createdAt
            self.arrival = arrival
            self.lift = lift
        }

        /// Whether the card is still where it arrived. Not its project: that
        /// orders In progress, which has no use for arrivals.
        func holds(_ session: Session) -> Bool {
            lane == session.lane && idle == (session.displayStatus == .idle) && createdAt == session.createdAt
        }
    }

    /// Kept when a card leaves, as `CardSides` keeps them: a dismissal the
    /// server refuses puts the card back where it was.
    private var places: [String: Place] = [:]
    private var arrivals = 0
    /// The cards' ids, column by column, top to bottom. Never their contents.
    private(set) var columns: [[String]] = []
    /// One more each time a card moves, arrives or leaves, and at no other
    /// time: what a move is animated on, and what the Layout times its height
    /// by. Not when the board is turned or its window resized, which changes
    /// where every card is drawn and none of this: that is a re-flow, and is
    /// drawn.
    private(set) var generation = 0

    /// The places with every card on the board in one.
    func resolved(for sessions: [Session]) -> ColumnPlaces {
        var next = self
        let drawn = Set(columns.joined())
        for session in sessions where !drawn.contains(session.id) {
            next.places[session.id]?.lift = 0
        }
        // The cards that have come to where they are since, in the order they
        // came: the older report first, and level on that, the lower in the
        // store, so that the newest ends on top.
        let arrived = sessions.enumerated()
            .filter { places[$0.element.id]?.holds($0.element) != true }
            .sorted { a, b in
                a.element.updatedAt == b.element.updatedAt
                    ? a.offset > b.offset
                    : a.element.updatedAt < b.element.updatedAt
            }
        for (_, session) in arrived {
            next.arrivals += 1
            let old = next.places[session.id]
            let crosses = drawn.contains(session.id) && old?.lane != session.lane
            next.places[session.id] = Place(session, arrival: next.arrivals,
                                            lift: crosses ? next.arrivals : old?.lift ?? 0)
        }
        next.columns = Lane.allCases.map { next.order($0, of: sessions) }
        if next.columns != columns { next.generation += 1 }
        return next
    }

    /// One column's cards, top to bottom.
    private func order(_ lane: Lane, of sessions: [Session]) -> [String] {
        let cards = sessions.filter { $0.lane == lane }
        switch lane {
        case .inProgress:
            return ProjectSection.make(sessions: cards).flatMap(\.sessions).map(\.id)
        case .needsYou, .done:
            return cards.map(\.id).sorted { a, b in
                guard let a = places[a], let b = places[b] else { return false }
                return a.idle == b.idle ? a.arrival > b.arrival : b.idle
            }
        }
    }

    var slots: [String: CardSlot] {
        var slots: [String: CardSlot] = [:]
        for (column, ids) in columns.enumerated() {
            for (rank, id) in ids.enumerated() { slots[id] = CardSlot(column: column, rank: rank) }
        }
        return slots
    }

    /// The cards as a reader meets them, one column at a time from its top:
    /// what the needs-you bar walks, and VoiceOver reads.
    func reading(_ sessions: [Session]) -> [Session] {
        let cards = Dictionary(sessions.map { ($0.id, $0) }) { first, _ in first }
        return columns.joined().compactMap { cards[$0] }
    }

    /// What `zIndex` a card has. The last card to change column is above every
    /// other, and stays there: cards at rest never overlap, so nothing has to
    /// lower it again — no timer, no completion, no second pass.
    func lift(of id: String) -> Double { Double(places[id]?.lift ?? 0) }
}

// MARK: - What a heading counts

/// What a column's heading counts: the cards its title is true of. A card
/// that is silent, or idle, is in the column but is named, not counted:
/// "6 · 1 no update", "6 · 1 idle".
///
/// A heading is handed this and not its cards, so a message, a time, a token
/// figure or a phase on one of them does not run it.
struct LaneCount: Equatable {
    let lane: Lane
    /// Every card in the column.
    var cards = 0
    /// Of Done's, the idle ones.
    var idle = 0
    /// Of In progress's, the stale ones. A card goes stale with no update to
    /// draw the board again, so a heading asks for this on a clock of its own
    /// (`SilentCards`); this is how many there were as the board was drawn,
    /// which brings a card that has just spoken back into the count at once.
    var silent = 0

    /// Every column's, in order.
    static func make(_ sessions: [Session], isSilent: (Session) -> Bool) -> [LaneCount] {
        var counts = Lane.allCases.map { LaneCount(lane: $0) }
        for session in sessions {
            let index = session.lane.rawValue
            counts[index].cards += 1
            if session.displayStatus == .idle { counts[index].idle += 1 }
            if isSilent(session) { counts[index].silent += 1 }
        }
        return counts
    }

    /// This count with another number of silent cards in it.
    func with(silent: Int) -> LaneCount {
        var count = self
        count.silent = silent
        return count
    }

    /// The cards the title is true of.
    var counted: Int { max(0, cards - idle - silent) }

    /// The ones it is not: "1 no update", "1 idle".
    var named: String? {
        if silent > 0 { return "\(silent) no update" }
        if idle > 0 { return "\(idle) idle" }
        return nil
    }

    /// The column's heading as VoiceOver reads it: "In progress, 6, 1 with no
    /// update", "Done, 6, 1 idle", "Done, none". While something is blocked
    /// the Needs you heading says what, in the bar's words (`NeedsYou.Face`).
    /// `known` is whether the board can say that a column is empty.
    func spoken(known: Bool, alarm: NeedsYou.Face?) -> String {
        if lane == .needsYou, let alarm { return "\(lane.title), \(alarm.spoken)" }
        guard cards > 0 else { return known ? "\(lane.title), none" : lane.title }
        var parts = [lane.title]
        if counted > 0 { parts.append("\(counted)") }
        if silent > 0 { parts.append("\(silent) with no update") }
        if idle > 0 { parts.append("\(idle) idle") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - What cannot be read

/// A stretch of a column, from its top down, in points.
struct Span: Hashable, Sendable {
    let top: CGFloat
    let bottom: CGFloat
}

/// How many cards cannot be read without scrolling, and which way they are:
/// what the headings' edge notes say, and what the needs-you bar waits for
/// on the kanban.
///
/// A card can be read while the whole first line of its name is in view
/// (`LaneCard.nameLine`). Everything here is measured from the top of the
/// columns, where scrolling moves the window and never a card.
struct HiddenCards: Equatable, Sendable {
    /// Cards past each edge of the window.
    struct Edges: Equatable, Sendable {
        var above = 0
        var below = 0

        var isEmpty: Bool { above == 0 && below == 0 }

        /// "3 below", "1 above", "1 above · 3 below"; nil while every card
        /// can be read.
        var note: String? {
            let parts = [(above, "above"), (below, "below")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    /// The blocked cards, which are Needs you's. The band the needs-you bar
    /// would cover counts as below, whether or not the bar is showing, so
    /// the bar arriving can never change whether it is needed.
    let blocked: Edges
    /// Each column's, in order.
    let columns: [Edges]

    /// `tops` are each column's cards' top edges, `line` the first line of a
    /// card's name from its top edge, and `window` what the scroll view
    /// shows. `band` is the part of the window's foot that the bar would
    /// cover: nothing while the bar is showing, as the window already ends
    /// above it.
    init(tops: [[CGFloat]], line: Span, window: Span, band: CGFloat) {
        let free = Span(top: window.top, bottom: window.bottom - band)
        blocked = tops.first.map { Self.edges($0, line: line, window: free) } ?? Edges()
        columns = tops.map { Self.edges($0, line: line, window: window) }
    }

    /// How far past an edge a line has to be to be cut: what rounding layout
    /// to the pixel can leave.
    private static let slack: CGFloat = 0.5

    private static func edges(_ tops: [CGFloat], line: Span, window: Span) -> Edges {
        var edges = Edges()
        for top in tops {
            if top + line.top < window.top - slack {
                edges.above += 1
            } else if top + line.bottom > window.bottom + slack {
                edges.below += 1
            }
        }
        return edges
    }
}
