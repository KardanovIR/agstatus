//
//  KanbanLayout.swift
//  AgStatus
//
//  The iPad's kanban board as values: which column each card is in, the order
//  of every column, and which form a card takes at a column's width. The rules
//  and the reasons are in docs/design/ipad-kanban.md. The movement is in
//  KanbanMotion.swift, and the views in KanbanBoard.swift.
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

/// A card's place on the board: its column, and how far down it.
struct CardSlot: Equatable {
    var column = 0
    var rank = 0
}

/// Which column each card is in and the order of every column, kept by the
/// board view as `CardSides` is: resolved purely in body, stored in onChange,
/// and resolving the answer again gives the same answer.
struct ColumnPlaces: Equatable {
    private struct Place: Equatable {
        let column: Int
        /// When it came to this column: 0 for the first fill, then one more
        /// than any card before it. A column is drawn newest first.
        let arrival: Int
        /// What it is drawn above. `arrival` when it came from another
        /// column; 0 when it was simply new, so that it fades in UNDER the
        /// cards making room for it and never over them.
        let lift: Int
    }

    /// Kept when a card leaves, as `CardSides` keeps them: a dismissal the
    /// server refuses puts the card back where it was.
    private var places: [String: Place] = [:]
    private var arrivals = 0
    /// How many columns the board was last drawn in.
    private var count = 0
    /// The cards' ids, column by column, top to bottom. Never their contents.
    private(set) var columns: [[String]] = []
    /// One more each time a card moves, arrives or leaves, and at no other
    /// time: what a move is animated on, and what the Layout times its height
    /// by. Not when the board is drawn in another number of columns — turned,
    /// or re-cut in Split View: that is a re-flow, and is drawn.
    private(set) var generation = 0

    /// `column` is what a card's state MEANS, 0 and up, whatever the number
    /// of columns: past the last one, cards share it. Were the clamped index
    /// kept here, turning an iPad would look like a move of every card in
    /// the last columns, and would give each of them a new place and lift.
    func resolved(for sessions: [Session], count: Int, column: (Session) -> Int) -> ColumnPlaces {
        let count = max(1, count)
        var next = self
        let firstFill = places.isEmpty
        for session in sessions {
            let column = max(0, column(session))
            let old = places[session.id]
            guard old?.column != column else { continue }
            if !firstFill { next.arrivals += 1 }
            next.places[session.id] = Place(column: column, arrival: next.arrivals,
                                            lift: old == nil ? 0 : next.arrivals)
        }
        var cards = Array(repeating: [(id: String, arrival: Int, index: Int)](), count: count)
        for (index, session) in sessions.enumerated() {
            guard let place = next.places[session.id] else { continue }
            cards[min(place.column, count - 1)].append((session.id, place.arrival, index))
        }
        let columns = cards.map { column in
            // Newest first; the first fill, all 0, in the store's own order.
            column.sorted { ($1.arrival, $0.index) < ($0.arrival, $1.index) }.map(\.id)
        }
        if columns != next.columns && count == next.count { next.generation += 1 }
        next.columns = columns
        next.count = count
        return next
    }

    var slots: [String: CardSlot] {
        var slots: [String: CardSlot] = [:]
        for (column, ids) in columns.enumerated() {
            for (rank, id) in ids.enumerated() { slots[id] = CardSlot(column: column, rank: rank) }
        }
        return slots
    }

    /// What `zIndex` a card has. The last card to change column is above every
    /// other, and stays there: cards at rest never overlap, so nothing has to
    /// lower it again — no timer, no completion, no second pass.
    func lift(of id: String) -> Double { Double(places[id]?.lift ?? 0) }
}
