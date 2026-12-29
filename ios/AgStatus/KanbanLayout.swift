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
import UIKit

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
    /// idle, the same project, and the same session. A session removed on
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

    /// The most lines a kanban card's name takes: three beside a wide
    /// card's rail, two across a narrow card.
    ///
    /// Beside the rail a name has about two thirds of the width a narrow
    /// card gives it. With two lines in each form, a name that a wide card
    /// cut was whole one text size up, where the card is narrow: on an
    /// 11-inch iPad on its side, "Investigate why the SSE stream drops
    /// after the i…" at the default size and every word of it at xL. A
    /// reader who raised their text saw more of the name. Three lines
    /// beside the rail hold more than two across at the next size up, on
    /// each iPad where a card is wide (`verifyNames`), and only a name
    /// that two lines would cut takes the third, so no other card grows.
    /// Where a window's columns are only a little wider than `minColumn`,
    /// three lines lose more at their breaks than two, and a name of fifty
    /// characters or more can show a few fewer than a narrow card would.
    ///
    /// Not today's card, whose name `SessionCardView` lays out on its own.
    var nameLines: Int { self == .wide ? 3 : 2 }

    /// The first line of the card's name, down from the card's top edge:
    /// what has to be in view for the card to be read (`HiddenCards`). A
    /// wide card opens with it, under its 8pt of padding; a narrow one has
    /// 7pt, its state line and 4pt first (`SessionCardView.narrowFace`). The
    /// lines grow with the text, and the spacing does not.
    func nameLine(_ lines: CardLines) -> Span {
        let top = self == .narrow ? 7 + lines.state + 4 : 8
        return Span(top: top, bottom: top + lines.name)
    }
}

/// How tall a kanban card draws a line of its name, and how tall a narrow
/// card draws the line it opens with, its state's: one line of title3, and
/// one of caption, which is the taller of that line's two sizes of text.
///
/// A name is title3 on a blocked card, which is the one the needs-you bar
/// waits for. On any other it is headline, 3.5pt less a line at the default
/// size: such a card is counted as cut that much before its name is.
///
/// From the fonts and not from the board's text scale, which is title3's:
/// caption grows faster, by half again at the largest standard size, where a
/// line of it is nearly 3pt taller than title3's growth would make it. Each
/// is rounded up to whole pixels, as layout rounds a line of text.
struct CardLines: Equatable {
    let name: CGFloat
    let state: CGFloat

    init(name: CGFloat, state: CGFloat) {
        self.name = name
        self.state = state
    }

    /// At the reader's text size, on a screen of `pixel` pixels a point.
    init(_ size: DynamicTypeSize, pixel: CGFloat) {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let pixel = max(1, pixel)
        func line(_ style: UIFont.TextStyle) -> CGFloat {
            let height = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).lineHeight
            return (height * pixel).rounded(.up) / pixel
        }
        self.init(name: line(.title3), state: line(.caption1))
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
/// A card that moves itself within its column, as a done card that goes idle
/// or one filed under its first folder does, is a move like one between
/// columns: it is lifted and carried (`movedWithin`).
///
/// `store.sessions` is never reordered: its order is the phone's.
struct ColumnPlaces: Equatable {
    private struct Place: Equatable {
        let lane: Lane
        let idle: Bool
        let createdAt: Int64
        /// When it came to where it is: one more than any card before it.
        let arrival: Int
        /// What it is drawn above. A number of its own, higher than any
        /// before it, each time it is carried somewhere: from another column,
        /// or within its own. 0 when it was not on the board, so that it
        /// fades in UNDER the cards making room for it and never over them.
        var lift: Int
        /// The project In progress files it under, while it is there, kept as
        /// it changes: a card filed under another one has moved itself, and
        /// nothing else says so.
        var project: ProjectKey?

        init(_ session: Session, arrival: Int, lift: Int) {
            lane = session.lane
            idle = session.displayStatus == .idle
            createdAt = session.createdAt
            self.arrival = arrival
            self.lift = lift
            project = session.lane == .inProgress ? session.projectKey : nil
        }

        /// Whether the card is still where it arrived. Not its project: that
        /// orders In progress, which has no use for arrivals.
        func holds(_ session: Session) -> Bool {
            lane == session.lane && idle == (session.displayStatus == .idle) && createdAt == session.createdAt
        }
    }

    /// Kept when a card leaves, as `CardSides` keeps them: the same session
    /// brought back by a list goes back where it was.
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
    /// How the cards set off in the move that made `generation`.
    private(set) var cues = MoveCues()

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
                // Two statements. As one expression it was too much for the
                // type-checker of Xcode 26.
                if a.element.updatedAt == b.element.updatedAt { return a.offset > b.offset }
                return a.element.updatedAt < b.element.updatedAt
            }
        // The cards on the board that may have moved within their column: one
        // that arrived again where it was, and one in progress filed under
        // another project.
        var stirred: Set<String> = []
        for (_, session) in arrived {
            next.arrivals += 1
            let old = next.places[session.id]
            let crosses = drawn.contains(session.id) && old?.lane != session.lane
            if drawn.contains(session.id) && !crosses { stirred.insert(session.id) }
            next.places[session.id] = Place(session, arrival: next.arrivals,
                                            lift: crosses ? next.arrivals : old?.lift ?? 0)
        }
        for session in sessions where session.lane == .inProgress {
            let project = session.projectKey
            guard let place = next.places[session.id], place.project != project else { continue }
            next.places[session.id]?.project = project
            if drawn.contains(session.id) { stirred.insert(session.id) }
        }
        next.columns = Lane.allCases.map { next.order($0, of: sessions) }
        if next.columns != columns {
            let within = Self.movedWithin(stirred, from: columns, to: next.columns)
            for id in within {
                next.arrivals += 1
                next.places[id]?.lift = next.arrivals
            }
            next.generation += 1
            next.cues = MoveCues(from: columns, to: next.columns, within: Set(within))
        }
        return next
    }

    /// Of the `stirred` cards, the ones that moved themselves within their
    /// column, top to bottom: each now stands on the other side of a card
    /// that stayed in the column and did not move itself. A card that only
    /// goes up or down as others come, go or move past it is not one, and nor
    /// is one that stands where it stood, as the last done card does when it
    /// goes idle.
    private static func movedWithin(_ stirred: Set<String>, from old: [[String]],
                                    to new: [[String]]) -> [String] {
        guard !stirred.isEmpty else { return [] }
        var moved: [String] = []
        for (column, ids) in new.enumerated() where column < old.count {
            let stayed = Set(old[column]).intersection(ids)
            // How many of the cards that kept still are above each stirred
            // one. Those keep their order among themselves, so where the
            // count changes, the card has moved past one of them.
            func still(_ order: [String]) -> [String: Int] {
                var count = 0
                var above: [String: Int] = [:]
                for id in order where stayed.contains(id) {
                    if stirred.contains(id) { above[id] = count } else { count += 1 }
                }
                return above
            }
            let before = still(old[column]), after = still(ids)
            moved += ids.filter { id in after[id].map { $0 != before[id] } ?? false }
        }
        return moved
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

    /// What `zIndex` a card has. The last card to be carried is above every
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

    /// What a heading's count rolls on: the cards less the idle ones, with
    /// the silent ones left in, since going silent is the clock's doing.
    /// Cards that come, go or go idle are the board's news, and roll it. A
    /// card that goes silent, or speaks again, changes the count in place,
    /// as the card itself goes stale with no animation.
    var rollsOn: Int { cards - idle }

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

        /// Which of a column's cards these are, given its cards' ids from the
        /// top. They stand one under another, so the ones past an edge are
        /// always its first and its last.
        func cards(of ids: [String]) -> Set<String> {
            Set(ids.prefix(above)).union(ids.suffix(below))
        }
    }

    /// The blocked cards, which are Needs you's. The band the needs-you bar
    /// would cover counts as below, whether or not the bar is showing, so
    /// the bar arriving can never change whether it is needed.
    let blocked: Edges
    /// Each column's, in order.
    let columns: [Edges]

    /// The part of the window's foot that the needs-you bar would cover. The
    /// bar stands on the board's foot and takes the streak's place, and the
    /// window ends above whichever is there: so all of the bar's height on a
    /// board with no streak, only what it is taller by over one, and nothing
    /// while it shows. Both are in the columns' coordinates.
    ///
    /// Taken from where things are, and not from whether the bar shows. The
    /// bar's whole height was counted over the streak's too, and then the
    /// streak went as the bar came: a blocked card in that much of the
    /// window's foot could not be read until the bar came, and could be once
    /// it had, so the bar set off, turned back and then stood there at once.
    static func band(of window: CGRect?, on board: CGRect?) -> CGFloat {
        guard let window, let board else { return NeedsYou.barHeight }
        return max(0, window.maxY - (board.maxY - NeedsYou.barHeight))
    }

    /// `tops` are each column's cards' top edges, `line` the first line of a
    /// card's name from its top edge, and `window` what the scroll view
    /// shows, `band` of it at its foot being where the bar would stand.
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

// MARK: - Checks

#if DEBUG
extension Lane {
    /// The kanban's rules, checked with the rest of the board's
    /// (`BoardArrangement.verify`) and for the same reason: a capture shows
    /// one board at one moment, and these are about what a frame, a list or a
    /// point of scrolling does to the cards that stay.
    static func verify() {
        verifyColumns()
        verifyNames()
        verifyStates()
        verifyPlaces()
        verifyLists()
        verifyReading()
        verifyCounts()
        verifyHidden()
        verifyGate()
        // The same gate off the kanban (BoardView.swift, beside the plan).
        verifyCardCut()
        verifyCues()
        // The columns' height, and the room a board at its end keeps.
        CardColumns.verify()
        // The lift, and the head start a card going to Needs you has on it.
        KanbanMotion.verifyLift()
    }

    private static func card(_ id: String, _ status: AgentStatus = .coding, in folder: String = "api",
                             at updated: Int64 = 0, created: Int64 = 0) -> Session {
        Session(id: id, name: id, status: status, message: "", project: folder, homeProject: folder,
                createdAt: created, updatedAt: updated)
    }

    private static func working(_ id: String, _ state: SubtaskState, status: AgentStatus) -> Session {
        var session = card(id, status)
        session.subtasks = Subtasks(items: [Subtask(id: "s", n: 1, label: "s", state: state, activity: "")],
                                    done: 0, turnEnded: true)
        return session
    }

    /// The columns' width, and the form of card each one takes.
    private static func verifyColumns() {
        // The four boards the design was drawn on, at the default size.
        let boards: [(width: CGFloat, column: CGFloat, card: LaneCard)] = [
            (1162, 371.3, .wide), (802, 251.3, .narrow), (1344, 432, .wide), (1000, 317.3, .narrow),
        ]
        for board in boards {
            assert(abs(column(in: board.width) - board.column) < 0.05, "a column of a board \(board.width) wide")
            assert(LaneCard.resolve(column: column(in: board.width), minColumn: BoardArrangement.minColumn)
                   == board.card, "and its card")
        }
        // Three of them and the gaps between are the board, at every width
        // that makes one.
        for width in stride(from: CGFloat(704), through: 1400, by: 1) {
            assert(BoardArrangement.resolve(width: width) == .kanban, "\(width) is a kanban")
            assert(abs(3 * column(in: width) + 2 * BoardArrangement.sectionGap - width) < 0.001, "filled at \(width)")
        }
        // Wide from exactly the scaled column: an 11-inch iPad on its side
        // only up to the default size, and a 13-inch up to xxL.
        func form(_ width: CGFloat, title3 points: CGFloat) -> LaneCard {
            .resolve(column: column(in: width), minColumn: BoardArrangement.minColumn * points / 20)
        }
        assert(form(1162, title3: 20) == .wide && form(1162, title3: 22) == .narrow, "11 inches at xL")
        assert(form(1344, title3: 24) == .wide && form(1344, title3: 26) == .narrow, "13 inches at xxxL")
        assert(LaneCard.resolve(column: 340, minColumn: 340) == .wide
               && LaneCard.resolve(column: 339.9, minColumn: 340) == .narrow, "the line itself")

        // The line that has to be in view: the name's first, where the card
        // draws it. Measured on the card in the simulator, at 2 pixels a
        // point, a line of name is 24pt at the default size and a narrow
        // card's state line 14.5, which is what the fonts give; at the
        // largest standard size, 31.5 and 21.5.
        let lines = CardLines(name: 24, state: 14.5)
        assert(LaneCard.wide.nameLine(lines) == Span(top: 8, bottom: 32), "under a wide card's padding")
        assert(LaneCard.narrow.nameLine(lines) == Span(top: 25.5, bottom: 49.5), "under a narrow card's state line")
        let standard = CardLines(.large, pixel: 2), largest = CardLines(.xxxLarge, pixel: 2)
        assert(largest.name > standard.name, "and it grows with the text")
        assert(largest.state / standard.state > largest.name / standard.name, "the state line faster than the name")
    }

    /// How much of a name each form has room for: the lines it may take
    /// (`LaneCard.nameLines`) times their width, over the size it is drawn
    /// at, so that two text sizes compare: headline's, and title3's on a
    /// blocked card. On the boards the design was drawn on, and the newer
    /// 11-inch on its side, a larger text size never has room for more of a
    /// name, and a wider board never for less.
    private static func verifyNames() {
        typealias Size = (name: String, title3: CGFloat, headline: CGFloat, mark: CGFloat, rail: CGFloat?)
        // The two sizes; the size of the mark after a name, which says the
        // card opens, taken for its width; and the width of a wide card's
        // rail, which is Focus's: measured on the cards in the simulator. No
        // iPad has a column wide enough for a wide card at xxxL.
        let sizes: [Size] = [
            ("xS", 17, 14, 11, 81.5), ("S", 18, 15, 11, 85.5), ("M", 19, 16, 11, 89), ("L", 20, 17, 11, 94),
            ("xL", 22, 19, 13, 101.5), ("xxL", 24, 21, 15, 110.5), ("xxxL", 26, 23, 17, nil),
        ]
        for blocked in [false, true] {
            verifyNames(sizes.map { ($0.name, $0.title3, blocked ? $0.title3 : $0.headline, $0.mark, $0.rail) })
        }
    }

    private static func verifyNames(
        _ sizes: [(name: String, title3: CGFloat, drawn: CGFloat, mark: CGFloat, rail: CGFloat?)]
    ) {
        typealias Size = (name: String, title3: CGFloat, drawn: CGFloat, mark: CGFloat, rail: CGFloat?)
        func room(on width: CGFloat, at size: Size, besideRail lines: Int = LaneCard.wide.nameLines) -> CGFloat {
            let minColumn = BoardArrangement.minColumn * size.title3 / 20
            let form = LaneCard.resolve(column: column(in: width), minColumn: minColumn)
            // Inside the card's sides and before the mark, and on a wide card
            // beside the rail and the gap before it.
            var line = column(in: width) - 2 * Theme.Space.sm - Theme.Space.xxs - size.mark
            guard form == .wide else { return CGFloat(form.nameLines) * line / size.drawn }
            guard let rail = size.rail else {
                assertionFailure("a wide card at \(size.name) on a board \(width) wide")
                return 0
            }
            line -= Theme.Space.sm + rail
            return CGFloat(lines) * line / size.drawn
        }
        func isKanban(_ width: CGFloat, at size: Size) -> Bool {
            BoardArrangement.resolve(width: width, minColumn: BoardArrangement.minColumn * size.title3 / 20) == .kanban
        }
        let boards: [CGFloat] = [802, 1000, 1162, 1178, 1344]
        for width in boards {
            let rooms = sizes.filter { isKanban(width, at: $0) }.map { room(on: width, at: $0) }
            assert(zip(rooms, rooms.dropFirst()).allSatisfy { $0 > $1 }, "less room at each larger size, \(width) wide")
        }
        for size in sizes {
            let rooms = boards.filter { isKanban($0, at: size) }.map { room(on: $0, at: size) }
            assert(zip(rooms, rooms.dropFirst()).allSatisfy { $0 < $1 }, "more room on each wider board at \(size.name)")
        }
        // The board that showed it, an 11-inch on its side: wide up to the
        // default size and narrow from xL, where two lines across had more
        // room than two beside the rail one size down.
        let large = sizes[3], extraLarge = sizes[4]
        assert(room(on: 1162, at: large, besideRail: 2) < room(on: 1162, at: extraLarge), "two lines beside the rail")
        assert(room(on: 1162, at: large) > room(on: 1162, at: extraLarge), "and three")
    }

    /// Which column a card is in: by what it wears, every reading once.
    private static func verifyStates() {
        let lanes: [DisplayStatus: Lane] = [
            .blocked: .needsYou, .planning: .inProgress, .coding: .inProgress, .testing: .inProgress,
            .working: .inProgress, .done: .done, .idle: .done,
        ]
        for status in DisplayStatus.allCases {
            assert(Lane(status) == lanes[status], "\(status)")
        }
        assert(Lane.allCases.map(\.rawValue) == [0, 1, 2], "left to right")
        // WORKING is at work whatever state its subagents lend the card, and
        // a block outranks it.
        for state in [SubtaskState.planning, .coding, .testing] {
            for status in [AgentStatus.planning, .coding, .testing, .done, .idle] {
                assert(working("w", state, status: status).lane == .inProgress, "WORKING, \(state), sent as \(status)")
            }
            assert(working("w", state, status: .blocked).lane == .needsYou, "blocked while WORKING")
        }
        // With nothing left running it is whatever the parent is: the report
        // it reads its results with, and then done.
        assert(working("w", .failed, status: .planning).lane == .inProgress
               && working("w", .failed, status: .done).lane == .done, "after WORKING")
        // A state this build does not know decodes as idle, which has a place.
        let unknown = try? JSONDecoder().decode(Session.self, from: Data(#"{"id":"u","status":"dreaming"}"#.utf8))
        assert(unknown?.lane == .done, "an unknown state waits below done")
        // How long a card has been silent is no part of it.
        assert(card("old", .coding, at: 1).lane == card("new", .coding, at: Int64.max / 2).lane, "stale or not")
    }

    /// The order of each column, through frames.
    private static func verifyPlaces() {
        var board: [Session] = []
        var places = ColumnPlaces()
        // One update of the board: resolved, then resolved again as the view
        // does once it has stored the answer, which must change nothing.
        func draw() {
            places = places.resolved(for: board)
            assert(places.resolved(for: board) == places, "resolving the answer gives the answer")
            let placed = places.columns.joined()
            assert(placed.count == board.count && Set(placed) == Set(board.map(\.id)), "every card in one place")
        }
        func frame(_ id: String, _ status: AgentStatus, at updated: Int64) {
            guard let index = board.firstIndex(where: { $0.id == id }) else { return }
            board[index].status = status
            board[index].updatedAt = updated
        }

        // A first fill: by last report in Needs you and Done, the newest on
        // top and level ones in the store's order, with idle last however
        // lately it reported; in progress by project, then in the store's
        // order, whatever anybody last said.
        board = [card("i1", .idle, at: 99), card("w1", .coding, in: "web", at: 50), card("b1", .blocked, at: 20),
                 card("d1", .done, at: 30), card("a1", .testing, at: 10), card("n1", .planning, in: "", at: 60),
                 card("b2", .blocked, in: "web", at: 40), card("d2", .done, at: 70), card("a2", .coding, at: 90),
                 card("d3", .done, at: 30), card("i2", .idle, at: 98), card("w2", .coding, in: "Web", at: 1)]
        draw()
        assert(places.columns == [["b2", "b1"], ["a1", "a2", "w2", "w1", "n1"], ["d2", "d1", "d3", "i1", "i2"]],
               "a first fill")
        assert(board.allSatisfy { places.lift(of: $0.id) == 0 } && places.generation == 1, "which lifts no card")
        assert(places.slots["w2"] == CardSlot(column: 1, rank: 2) && places.slots["i2"] == CardSlot(column: 2, rank: 4)
               && places.slots.count == board.count, "slots")

        // What most frames bring moves nothing, on any card: a message, a
        // time, a token figure, a cd, a new phase, subagents, WORKING.
        let resting = places
        for index in board.indices {
            let before = board[index]
            board[index].message = "Editing src/auth/token.ts"
            board[index].updatedAt = 10_000
            board[index].tokens = 48_200
            // But for the card with no folder yet, whose first files it.
            if !before.homeProject.isEmpty { board[index].project = "src" }
            assert(places.resolved(for: board) == resting, "a report from \(before.id)")
            if before.lane == .inProgress {
                for phase in [AgentStatus.planning, .coding, .testing] {
                    board[index].status = phase
                    assert(places.resolved(for: board) == resting, "\(before.id) goes on to \(phase)")
                }
                board[index].subtasks = working("", .coding, status: .coding).subtasks
                assert(board[index].displayStatus == .working && places.resolved(for: board) == resting,
                       "\(before.id) is WORKING")
            }
            board[index] = before
        }

        // A block goes to the top of Needs you and nothing else is
        // reordered. It is drawn over every other card.
        frame("w2", .blocked, at: 100)
        draw()
        assert(places.columns == [["w2", "b2", "b1"], ["a1", "a2", "w1", "n1"], ["d2", "d1", "d3", "i1", "i2"]],
               "a block")
        assert(places.generation == 2 && places.lift(of: "w2") > 0, "a move")
        assert(board.allSatisfy { $0.id == "w2" || places.lift(of: $0.id) == 0 }, "one card's")
        // Answered, it is back where it was.
        frame("w2", .coding, at: 110)
        draw()
        assert(places.columns[1] == ["a1", "a2", "w2", "w1", "n1"], "back in its place")
        // A finish lands on top of Done, and over the last card to move.
        let lifted = places.lift(of: "w2")
        frame("n1", .done, at: 120)
        draw()
        assert(places.columns[2] == ["n1", "d2", "d1", "d3", "i1", "i2"] && places.lift(of: "n1") > lifted,
               "a finish")
        // A move the server's sweep makes carries a time long gone, and
        // still has only just come.
        frame("a1", .done, at: 11)
        draw()
        assert(places.columns[2].first == "a1", "an old time, the latest arrival")
        // Two in one update: one generation, the newer report on top.
        let before = places.generation
        frame("w1", .done, at: 200)
        frame("a2", .done, at: 210)
        draw()
        assert(places.columns == [["b2", "b1"], ["w2"], ["a2", "w1", "a1", "n1", "d2", "d1", "d3", "i1", "i2"]]
               && places.generation == before + 1, "two at once")
        // There and back before the board is drawn is nothing at all.
        let still = places
        frame("b1", .coding, at: 220)
        frame("b1", .blocked, at: 221)
        draw()
        assert(places == still, "there and back between two updates")

        // Done to idle goes below every done card and above the cards that
        // were idle already; back again it is the latest to finish. Each
        // takes the card past cards that stayed where they were, so each is a
        // move of its own: lifted over every other card and carried, as a card
        // that changes column is. The cards it passes close up behind it going
        // down, together once it has cleared, and part for it going up, from
        // the top.
        func lifts() -> [String: Double] {
            Dictionary(uniqueKeysWithValues: board.map { ($0.id, places.lift(of: $0.id)) })
        }
        func liftedAlone(_ id: String, from prior: [String: Double]) -> Bool {
            let now = lifts()
            return now[id]! > prior[id]! && now.allSatisfy { $0.key == id || $0.value == prior[$0.key] }
                && now.allSatisfy { $0.key == id || $0.value < now[id]! }
        }
        var prior = lifts()
        frame("n1", .idle, at: 230)
        draw()
        assert(places.columns[2] == ["a2", "w1", "a1", "d2", "d1", "d3", "n1", "i1", "i2"], "idle, below done")
        assert(liftedAlone("n1", from: prior), "lifted over every card, and no other")
        assert(places.cues["n1"] == .carried(after: 0) && places.cues["d2"] == .shifting(after: KanbanMotion.clearance)
               && places.cues["d3"] == places.cues["d2"], "carried down past cards that close up behind it")
        prior = lifts()
        frame("n1", .done, at: 240)
        draw()
        assert(places.columns[2] == ["n1", "a2", "w1", "a1", "d2", "d1", "d3", "i1", "i2"], "and done again")
        assert(liftedAlone("n1", from: prior), "lifted again")
        assert(places.cues["n1"] == .carried(after: 0) && places.cues["a2"] == .shifting(after: 0, place: 0)
               && places.cues["d3"] == .shifting(after: 0, place: 5), "carried up past cards that part for it")
        // The last done card goes idle where it stands: nothing moves, and it
        // is not lifted.
        let standing = places
        frame("d3", .idle, at: 245)
        draw()
        assert(places.columns == standing.columns && places.generation == standing.generation
               && places.lift(of: "d3") == standing.lift(of: "d3"), "idle where it stands")

        // A new session joins its project in progress where the store put
        // it, on top, and the top of the other two. It fades in under them,
        // and the cards it pushes down are not lifted either.
        let count = places.generation
        prior = lifts()
        board.insert(card("w3", .planning, in: "web", at: 250), at: 0)
        board.insert(card("z1", .coding, in: "api", at: 251), at: 0)
        board.insert(card("b3", .blocked, at: 252), at: 0)
        draw()
        assert(places.columns[0] == ["b3", "b2", "b1"] && places.columns[1] == ["z1", "w2", "w3"],
               "new sessions")
        assert(["w3", "z1", "b3"].allSatisfy { places.lift(of: $0) == 0 } && places.generation == count + 1,
               "which are not lifted")
        assert(prior.allSatisfy { places.lift(of: $0.key) == $0.value } && places.cues["w2"] == .shifting(after: 0),
               "nor the cards that make room for them")
        // Out of No project when its first folder arrives: in progress it
        // goes to its project, past cards that stayed where they were. That
        // is a move of its own too.
        board.insert(card("y1", .coding, in: "", at: 260), at: 0)
        draw()
        assert(places.columns[1] == ["z1", "w2", "w3", "y1"], "No project is last")
        board[0].homeProject = "docs"
        let filed = places.generation
        prior = lifts()
        draw()
        assert(places.columns[1] == ["z1", "y1", "w2", "w3"] && places.generation == filed + 1, "filed under docs")
        assert(liftedAlone("y1", from: prior) && places.cues["y1"] == .carried(after: 0)
               && places.cues["w2"] == .shifting(after: 0, place: 0) && places.cues["w3"] == .shifting(after: 0, place: 1),
               "carried up past cards that part for it")
        // Filed under a folder that sorts where it already stood, it has not
        // moved at all.
        board.insert(card("y2", .coding, in: "", at: 270), at: 0)
        draw()
        assert(places.columns[1] == ["z1", "y1", "w2", "w3", "y2"], "No project is last again")
        let unfiled = places
        board[0].homeProject = "zz"
        draw()
        assert(places.columns == unfiled.columns && places.generation == unfiled.generation
               && places.lift(of: "y2") == 0, "filed where it stands")

        // Every card gone, and the board empty.
        board = []
        draw()
        assert(places.columns == [[], [], []] && places.slots.isEmpty, "an empty board")
    }

    /// The order of each column through cards that leave and come back,
    /// which lists move cards (`SessionStore.movesCards`), and which the
    /// store counts (`SessionStore.changesCards`).
    private static func verifyLists() {
        let board = [card("a", .coding, at: 1), card("b", .blocked, at: 2), card("c", .blocked, at: 3),
                     card("d", .done, at: 4), card("e", .done, at: 5), card("f", .coding, at: 6)]
        func moves(_ new: [Session]) -> Bool { SessionStore.movesCards(from: board, to: new) }
        func counts(_ new: [Session]) -> Bool { SessionStore.changesCards(from: board, to: new) }
        var places = ColumnPlaces().resolved(for: board)
        // "b" is answered and blocked again, so that it has been lifted.
        var answered = board
        answered[1].status = .coding
        places = places.resolved(for: answered).resolved(for: board)
        assert(places.columns == [["b", "c"], ["a", "f"], ["e", "d"]] && places.lift(of: "b") > 0, "lifted")

        // A card a list leaves out and the next one brings back comes back to
        // its place, from whichever column, and lifts over nothing: it is a
        // card that was not there. The cards that stayed have not moved.
        for left in board {
            let without = board.filter { $0.id != left.id }
            let gone = places.resolved(for: without)
            assert(gone.columns == places.columns.map { $0.filter { $0 != left.id } }, "\(left.id) leaves")
            assert(without.allSatisfy { gone.lift(of: $0.id) == places.lift(of: $0.id) },
                   "and the cards that close its gap are not lifted")
            let back = gone.resolved(for: board)
            assert(back.columns == places.columns && back.lift(of: left.id) == 0, "\(left.id) is put back")
            assert(back.generation == places.generation + 2, "each a change of order")
            // The store counts a list that brings it back; a removal is a
            // frame, and goes round the count.
            assert(SessionStore.movesCards(from: without, to: board) && moves(without), "both change the columns")
            assert(SessionStore.changesCards(from: without, to: board), "and the list that brings it back is counted")
        }
        // One removed there, that then posts again, is another session
        // under the same id: the latest to arrive, and not lifted.
        let gone = places.resolved(for: board.filter { $0.id != "c" })
        var anew = board
        anew[2].createdAt = 70
        let again = gone.resolved(for: anew)
        assert(again.columns[0] == ["c", "b"] && again.lift(of: "c") == 0, "a session made anew is an arrival")
        assert(moves(anew), "and a list that brings one moves it")
        // So is one that comes back in another column.
        var elsewhere = board
        elsewhere[2].status = .done
        let returned = gone.resolved(for: elsewhere)
        assert(returned.columns[2] == ["c", "e", "d"] && returned.lift(of: "c") == 0, "not a move from anywhere")

        // A list that changes nothing about where cards stand moves none,
        // whatever else it brings. The store counts it all the same: what it
        // changes where a card stands is the board catching up too, and a
        // reading rolled or an edge marked for it would play that back as
        // news.
        var fetched = board
        for index in fetched.indices {
            fetched[index].message = "Editing src/auth/token.ts"
            fetched[index].updatedAt += 1_000
            fetched[index].tokens = 48_200
            fetched[index].project = "src"
        }
        fetched[0].status = .testing
        assert(!moves(board) && !moves(fetched), "a list that moves no card")
        assert(places.resolved(for: fetched) == places, "which the columns agree with")
        var phase = board
        phase[5].status = .planning
        var said = board
        said[3].message = "Turn finished"
        var later = board
        later[0].updatedAt += 1_000
        for (list, why) in [(fetched, "a fetch"), (phase, "a change of state in place"), (said, "a message"),
                            (later, "a later report, which can wake a stale card")] {
            assert(!moves(list) && counts(list), "\(why): no card moves, and the list is counted")
        }
        // One the same as the board is not: it has the board drawn in no
        // pass, and counted, it would keep the next live change still.
        assert(!counts(board), "a list that changes nothing")
        // One that moves, brings, takes or files a card does both.
        var filed = board
        filed[0].homeProject = "web"
        var rested = board
        rested[4].status = .idle
        var finished = board
        finished[0].status = .done
        for (list, why) in [(finished, "a missed move"), (rested, "done to idle"), (filed, "another project"),
                            ([card("new", .coding, at: 9)] + board, "a new card"),
                            (board.filter { $0.id != "a" } + [card("new", .coding)], "one for another"),
                            ([], "a cleared board")] {
            assert(moves(list) && counts(list), why)
            assert(places.resolved(for: list).generation == places.generation + 1, "\(why), which the columns agree with")
        }
        // Several missed moves land with the newest report on top.
        var missed = board
        missed[0].status = .done
        missed[0].updatedAt = 80
        missed[5].status = .done
        missed[5].updatedAt = 90
        assert(places.resolved(for: missed).columns[2] == ["f", "a", "e", "d"], "in the order they reported")

        // Another board is a first fill again, however many arrivals the
        // last one had.
        assert(ColumnPlaces().resolved(for: board).columns == [["c", "b"], ["a", "f"], ["e", "d"]], "started over")
    }

    /// The order VoiceOver reads the columns in, and the order the bar walks.
    private static func verifyReading() {
        let states: [AgentStatus] = [.blocked, .coding, .done, .planning, .idle, .testing]
        let board = (0..<50).map { card("c\($0)", states[$0 % states.count], in: "p\($0 % 7)", at: Int64($0)) }
        let places = ColumnPlaces().resolved(for: board)
        // One column at a time, its heading and then its cards from the top,
        // each with a priority below the last and no two alike.
        var slots: [CardSlot] = []
        for lane in Lane.allCases {
            slots.append(.head(of: lane))
            slots += places.columns[lane.rawValue].compactMap { places.slots[$0] }
        }
        assert(slots.count == 53 && slots.filter(\.isHead).count == 3, "three headings and every card")
        let priorities = slots.map(\.readingPriority)
        assert(zip(priorities, priorities.dropFirst()).allSatisfy { $0 > $1 }, "read in this order")
        // A move changes the priorities of its two columns and no others.
        var moved = board
        moved[1].status = .done
        let after = places.resolved(for: moved)
        assert(places.columns[0].allSatisfy { after.slots[$0] == places.slots[$0] }, "Needs you reads as it did")

        // The bar walks what is read, so it goes down Needs you and round,
        // and a jump goes to the card it names.
        let order = places.reading(board)
        assert(order.map(\.id) == Array(places.columns.joined()), "the same order")
        var walked: [String] = []
        for _ in places.columns[0] {
            guard let bar = NeedsYou.make(order: order, after: walked.last) else { break }
            assert(bar.face.count == places.columns[0].count && bar.face.next == !walked.isEmpty, "count and verb")
            walked.append(bar.target)
        }
        assert(walked == places.columns[0], "the bar walks Needs you from the top")
        assert(NeedsYou.make(order: order, after: walked.last)?.target == walked.first, "and round to it")
        assert(places.slots[walked[0]] == CardSlot(column: 0, rank: 0), "the first is where a new block lands")
        assert(Set(board.map { JumpTarget.card($0.id) }).count == board.count, "each a target of its own")
        // Height has no part in it: a block on the tallest card is still the
        // first in its column.
        var tall = board
        tall[49].status = .blocked
        tall[49].subtasks = working("", .blocked, status: .blocked).subtasks
        assert(NeedsYou.make(order: places.resolved(for: tall).reading(tall), after: nil)?.target == "c49",
               "the latest block is named first")

        // While some of them cannot be read, the bar names only those, from
        // the top and round, and never one the reader can see. It counts
        // them all, and says Next for another card than the last it brought.
        let needsYou = places.columns[0]
        let ends = [needsYou[0], needsYou[needsYou.count - 2], needsYou[needsYou.count - 1]]
        var shown: [String] = []
        var last: String?
        for _ in ends {
            guard let bar = NeedsYou.make(order: order, after: last, unread: Set(ends)) else { break }
            assert(bar.face.count == needsYou.count && bar.face.next == (last != nil), "every one counted")
            shown.append(bar.target)
            last = bar.target
        }
        assert(shown == ends, "only the unread, in reading order")
        assert(NeedsYou.make(order: order, after: last, unread: Set(ends))?.target == ends[0], "and round to them")
        assert(NeedsYou.make(order: order, after: needsYou[1], unread: Set(ends))?.target == ends[1],
               "on from a card the reader brought into view")
        // The one card out of sight, brought before and out of sight again,
        // is shown again, not next.
        let again = NeedsYou.make(order: order, after: ends[0], unread: [ends[0]])
        assert(again?.target == ends[0] && again?.face.next == false, "the same card is Show")
        // With every one in view there is no bar, and Magic Tap and the Needs
        // you heading walk them all.
        assert(NeedsYou.make(order: order, after: nil, unread: [])?.target == needsYou[0]
               && NeedsYou.make(order: order, after: needsYou[0], unread: [])?.target == needsYou[1],
               "none unread: every blocked card")
    }

    /// What the headings say, and which frames are none of their news.
    private static func verifyCounts() {
        func counts(_ board: [Session], silent: Set<String> = []) -> [LaneCount] {
            LaneCount.make(board) { silent.contains($0.id) }
        }
        let board = [card("b1", .blocked), card("a1"), card("a2", .testing), card("a3", .planning),
                     card("d1", .done), card("i1", .idle)]
        let quiet = counts(board, silent: ["a2"])
        assert(quiet.map(\.lane) == Lane.allCases && quiet.map(\.cards) == [1, 3, 2], "every card in its column")
        assert(quiet.map(\.counted) == [1, 2, 1], "only what each title is true of")
        assert(quiet.map(\.named) == [nil, "1 no update", "1 idle"], "and the rest named")
        // A column of nothing else has no count.
        assert(counts([card("a1")], silent: ["a1"])[1].counted == 0
               && counts([card("a1")], silent: ["a1"])[1].named == "1 no update", "every one of them silent")
        assert(counts([card("i1", .idle)])[2].counted == 0 && counts([])[0].counted == 0, "and idle, and none")
        assert(quiet[1].with(silent: 0).counted == 3 && quiet[1].with(silent: 0).named == nil, "its clock's word")

        // What VoiceOver hears. While something is blocked, Needs you says
        // what, as the bar does; a board that cannot know an empty column is
        // empty says only its title.
        func spoken(_ count: LaneCount, known: Bool = true, alarm: NeedsYou.Face? = nil) -> String {
            count.spoken(known: known, alarm: alarm)
        }
        assert(spoken(quiet[1]) == "In progress, 2, 1 with no update" && spoken(quiet[2]) == "Done, 1, 1 idle",
               "the counts in words")
        assert(spoken(counts([card("i1", .idle)])[2]) == "Done, 1 idle", "nothing but idle")
        let face = NeedsYou.Face(count: 2, name: "Fix the login redirect", place: "in acme-api", next: false)
        assert(spoken(quiet[0], alarm: face) == "Needs you, 2 blocked: Fix the login redirect, in acme-api",
               "what is blocked")
        assert(spoken(counts([])[0]) == "Needs you, none" && spoken(counts([])[0], known: false) == "Needs you"
               && spoken(counts([])[1]) == "In progress, none", "an empty column, known and not")

        // A heading's count is the same after a report from any card, a cd
        // or a new phase, so none of them runs it, and nor does the board
        // turning over a column's order.
        for index in board.indices {
            var messaged = board
            messaged[index].message = "Editing src/auth/token.ts"
            messaged[index].updatedAt += 60_000
            messaged[index].tokens = 48_200
            messaged[index].project = "src"
            if messaged[index].lane == .inProgress { messaged[index].status = .coding }
            assert(counts(messaged, silent: ["a2"]) == quiet, "a report from \(board[index].id)")
        }
        assert(counts(Array(board.reversed()), silent: ["a2"]) == quiet, "an order is no news")
        // A move is its two columns' news and not the third's. A card that
        // speaks again is its own column's.
        var moved = board
        moved[1].status = .done
        let after = counts(moved, silent: ["a2"])
        assert(after[0] == quiet[0] && after[1] != quiet[1] && after[2] != quiet[2], "a finish")
        let heard = counts(board)
        assert(heard[0] == quiet[0] && heard[1] != quiet[1] && heard[2] == quiet[2], "a silent card speaks")
        // A count rolls for the board's news alone: a move, or a card gone
        // idle. Silence, the clock's, comes and goes in place.
        var rested = board
        rested[4].status = .idle
        assert(after[1].rollsOn != quiet[1].rollsOn && after[2].rollsOn != quiet[2].rollsOn
               && counts(rested, silent: ["a2"])[2].rollsOn != quiet[2].rollsOn, "a move or a rest rolls")
        assert(quiet[1].with(silent: 0).rollsOn == quiet[1].rollsOn && heard[1].rollsOn == quiet[1].rollsOn,
               "silence does not")
    }

    /// Which cards cannot be read, and that the bar cannot change whether it
    /// is needed.
    private static func verifyHidden() {
        let line = LaneCard.wide.nameLine(CardLines(name: 24, state: 14.5))
        func edges(_ top: CGFloat, window: Span) -> HiddenCards.Edges {
            HiddenCards(tops: [[], [top], []], line: line, window: window, band: 44).columns[1]
        }
        let above = HiddenCards.Edges(above: 1, below: 0), below = HiddenCards.Edges(above: 0, below: 1)
        // The whole first line of the name: from 8 to 32 in a wide card.
        let window = Span(top: 100, bottom: 700)
        assert(edges(92, window: window).isEmpty && edges(91, window: window) == above, "cut by the rule")
        assert(edges(668, window: window).isEmpty && edges(669, window: window) == below, "cut by the fold")
        assert(edges(91.6, window: window).isEmpty && edges(668.4, window: window).isEmpty, "but for rounding")
        assert(edges(-500, window: window) == above && edges(9_000, window: window) == below, "out of sight")
        // A jump leaves a card 8pt down, where it can be read.
        assert(edges(108, window: window).isEmpty, "where a jump leaves it")

        // Counted by column, and said at the heading's end.
        let hidden = HiddenCards(tops: [[8], [8, 120, 240, 360], [8, 700, 800, 900]], line: line,
                                 window: Span(top: 130, bottom: 730), band: 44)
        assert(hidden.columns == [above, HiddenCards.Edges(above: 2, below: 0),
                                  HiddenCards.Edges(above: 1, below: 3)], "each column's own")
        assert(hidden.columns.map(\.note) == ["1 above", "2 above", "1 above · 3 below"], "in words")
        assert(below.note == "1 below" && HiddenCards.Edges().note == nil && HiddenCards.Edges().isEmpty, "or none")
        assert(hidden.blocked == above, "the blocked cards are Needs you's")
        assert(HiddenCards(tops: [], line: line, window: window, band: 44).blocked.isEmpty, "no columns yet")
        // Which cards those are, for the bar to name: the column's first and
        // its last, the band counted as below.
        let column = ["a", "b", "c", "d", "e", "f", "g"]
        let ends = HiddenCards(tops: [[8, 120, 240, 360, 480, 600, 720], [], []], line: line,
                               window: Span(top: 130, bottom: 730), band: 44).blocked
        assert(ends == HiddenCards.Edges(above: 2, below: 1) && ends.cards(of: column) == ["a", "b", "g"],
               "the first and the last")
        assert(HiddenCards.Edges().cards(of: column).isEmpty && ends.cards(of: []).isEmpty, "or none")

        // The band the bar would cover counts as below for a blocked card
        // and for no other: the reader can see one there until the bar comes.
        let inBand = HiddenCards(tops: [[640], [640], []], line: line, window: window, band: 44)
        assert(inBand.blocked == below && inBand.columns[0].isEmpty && inBand.columns[1].isEmpty, "in the band")
        // Whatever stands at the board's foot, that band ends where the bar
        // would: all of it in the window on a board with no streak, what the
        // streak leaves of it over one, and none under the bar itself.
        let board = CGRect(x: 0, y: 130, width: 1162, height: 589.5)
        func shown(over foot: CGFloat) -> CGRect {
            CGRect(x: 0, y: board.minY, width: 371.5, height: board.height - foot)
        }
        let bar = NeedsYou.barHeight
        assert(HiddenCards.band(of: shown(over: 0), on: board) == bar
               && HiddenCards.band(of: shown(over: 36), on: board) == bar - 36
               && HiddenCards.band(of: shown(over: bar), on: board) == 0
               && HiddenCards.band(of: shown(over: bar + 20), on: board) == 0, "where the bar would stand")
        // So whatever is scrolled where, and over a streak or none, what the
        // blocked cards need is the same with the bar away as with the bar
        // there in the streak's place.
        for form in [LaneCard.wide, .narrow] {
            // One size up, as the card draws it.
            let line = form.nameLine(CardLines(name: 26.5, state: 17))
            let tops: [[CGFloat]] = [[8, 119.25, 230.5, 341.75, 453, 564.5, 676, 787.5], [], []]
            func blocked(over foot: CGFloat, scrolled offset: CGFloat) -> HiddenCards.Edges {
                let board = board.offsetBy(dx: 0, dy: offset - board.minY)
                let window = CGRect(x: 0, y: offset, width: 371.5, height: board.height - foot)
                return HiddenCards(tops: tops, line: line, window: Span(top: window.minY, bottom: window.maxY),
                                   band: HiddenCards.band(of: window, on: board)).blocked
            }
            for offset in stride(from: CGFloat(0), through: 900, by: 0.5) {
                let there = blocked(over: bar, scrolled: offset)
                for streak in [0, 35.5, 43.5] {
                    assert(blocked(over: streak, scrolled: offset) == there,
                           "the bar changed whether it is needed, scrolled \(offset) over \(streak)")
                }
            }
        }
    }

    /// Who sets off when, and who waits for whom (`MoveCues`).
    private static func verifyCues() {
        let before = [["a", "b"], ["c", "d", "e", "f"], ["g", "h"]]

        // A block. The cards it lands on part at once, from the top, and the
        // ones it leaves wait for it to clear, and go together.
        var cues = MoveCues(from: before, to: [["d", "a", "b"], ["c", "e", "f"], ["g", "h"]])
        assert(cues["d"] == .carried(after: 0))
        assert(cues["a"] == .shifting(after: 0, place: 0) && cues["b"] == .shifting(after: 0, place: 1))
        assert(cues["e"] == .shifting(after: KanbanMotion.clearance) && cues["f"] == cues["e"])
        assert(cues.closing == KanbanMotion.clearance && cues.settles == KanbanMotion.landed)

        // Six at once, for the columns they go to: Needs you's first, and no
        // more than four steps. Every gap waits for the last to set off.
        cues = MoveCues(from: before, to: [["e", "g"], ["a", "h"], ["b", "c", "d", "f"]])
        let launches = ["e", "g", "a", "h", "b", "c"].map { cues[$0] }
        assert(launches == [0, 1, 2, 3, 3, 3].map { .carried(after: Double($0) * KanbanMotion.launchGap) },
               "four steps, Needs you first")
        assert(cues.closing == 3 * KanbanMotion.launchGap + KanbanMotion.clearance)

        // A card that has both come above it and gone from above it goes with
        // the board's height, and the ones between the two part.
        cues = MoveCues(from: before, to: [["a", "b"], ["g", "c", "e", "f"], ["d", "h"]])
        assert(cues["c"] == .shifting(after: 0, place: 0), "only a card has come above it")
        assert(cues["e"] == .shifting(after: cues.closing), "one has gone from above it too")

        // A new card, for which the cards under it part, and one that goes,
        // which goes before its gap closes.
        cues = MoveCues(from: before, to: [["n", "a", "b"], ["c", "d", "e", "f"], ["g", "h"]])
        assert(cues["n"] == .arriving && cues["a"] == .shifting(after: 0, place: 0) && cues.closing == 0)
        cues = MoveCues(from: before, to: [["b"], ["c", "d", "e", "f"], ["g", "h"]])
        assert(cues["b"] == .shifting(after: KanbanMotion.gapAfterLeave))

        // A card that moved itself within its column is carried as one that
        // changes column is. Going down, the cards it passes close up behind
        // it once it has cleared; going up, they part for it from the top.
        // The cards above where it lands, and below where it left, stay.
        cues = MoveCues(from: before, to: [["a", "b"], ["d", "e", "c", "f"], ["g", "h"]], within: ["c"])
        assert(cues["c"] == .carried(after: 0) && cues.settles == KanbanMotion.landed, "carried down")
        assert(cues["d"] == .shifting(after: KanbanMotion.clearance) && cues["e"] == cues["d"]
               && cues["f"] == cues["d"], "the cards it passes close up, and the one below has nowhere to go")
        cues = MoveCues(from: before, to: [["a", "b"], ["c", "f", "d", "e"], ["g", "h"]], within: ["f"])
        assert(cues["f"] == .carried(after: 0), "carried up")
        assert(cues["d"] == .shifting(after: 0, place: 0) && cues["e"] == .shifting(after: 0, place: 1)
               && cues["c"] == .shifting(after: cues.closing), "the cards it passes part, and the one above stays")
        // With a card that changes column in the same update, in turn: Needs
        // you's first.
        cues = MoveCues(from: before, to: [["d", "a", "b"], ["c", "f", "e"], ["g", "h"]], within: ["f"])
        assert(cues["d"] == .carried(after: 0) && cues["f"] == .carried(after: KanbanMotion.launchGap), "in turn")
    }

    /// Which changes move, and which are drawn at once.
    private static func verifyGate() {
        func gate(inFront: Bool = true, lists: Int = 0, shape: Int = 0, still: Bool = false) -> MoveGate<Int> {
            MoveGate(inFront: inFront, lists: lists, shape: shape, still: still)
        }
        // A board, pass by pass: `draw` is a pass and whether what it changes
        // moves, and the board keeps its gate afterwards, as it does in
        // onChange.
        var last: MoveGate<Int>?
        func draw(_ gate: MoveGate<Int>) -> Bool {
            defer { last = gate }
            return gate.moves(since: last)
        }
        // A launch, with the cards seeded and the stream live in its first
        // pass; a frame of the stream or a tick of the demo after it moves.
        assert(!draw(gate()) && draw(gate()) && draw(gate()), "a launch, then live frames")
        // A reconnect: the stream is down, and the snapshot that brings the
        // cards brings it back in the same update. A frame after that moves.
        assert(!draw(gate(inFront: false)), "nothing moves while the stream is down")
        assert(!draw(gate(lists: 1)) && draw(gate(lists: 1)), "a reconnect, then a live frame")
        // With nothing changed by its list it is the same: the board was away.
        assert(!draw(gate(inFront: false, lists: 1)) && !draw(gate(lists: 1)) && draw(gate(lists: 1)),
               "a reconnect that missed nothing")
        // Another screen, a sheet, or the app not in front: not while it is
        // there, nor in the update that brings the reader back.
        assert(!draw(gate(inFront: false, lists: 1)) && !draw(gate(inFront: false, lists: 1)), "under a screen")
        assert(!draw(gate(lists: 1)) && draw(gate(lists: 1)), "and on the way back")
        // A pull to refresh, or a card put back, on a live stream. A frame in
        // the same update is drawn with it, and the next one moves. A list
        // that changed no card is not counted, so it holds nothing back.
        assert(!draw(gate(lists: 2)) && draw(gate(lists: 2)), "a list, then a live frame")
        assert(!draw(gate(lists: 4)) && draw(gate(lists: 4)), "two lists in one update")
        // Turned, resized, or in another text size, with a frame in the same
        // update or without.
        assert(!draw(gate(lists: 4, shape: 1)) && draw(gate(lists: 4, shape: 1)), "another shape")
        // From another arrangement, which keeps no gate: as a launch.
        last = nil
        assert(!draw(gate(lists: 4, shape: 1)) && draw(gate(lists: 4, shape: 1)), "back from the list")
        // Reduce Motion: live, and never moving.
        let still = gate(lists: 4, shape: 1, still: true)
        assert(!draw(still) && !draw(still) && still.isLive(since: last), "Reduce Motion moves nothing")
        assert(!gate(inFront: false, still: true).isLive(since: last), "and makes nothing live")
    }
}
#endif
