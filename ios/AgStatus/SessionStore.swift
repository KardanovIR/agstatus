//
//  SessionStore.swift
//  AgStatus
//
//  Observable app state: the adopted board, the live session list (newest
//  first when it first fills; after that rows keep their position as events
//  arrive and new sessions join at the top), the SSE connection lifecycle
//  with backoff, Focus (listener presence and the command each card is
//  waiting on), and demo mode. Everything runs on the main actor.
//

import Foundation
import Observation
#if DEBUG
import os
#endif

@MainActor @Observable
final class SessionStore {

    enum Connection: Equatable {
        case idle, connecting, live, reconnecting, boardGone, demo
    }

    /// What a card's focus row shows: the command it is waiting on, or the
    /// outcome it last heard (docs/design/focus-protocol.md §7). Successes
    /// clear themselves after a while; failures stay until the next tap.
    struct FocusState: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case pending, ok, fail
        }

        /// The one command this card honours — an older one that a re-tap
        /// superseded, or a stray ack, has nothing to say to it.
        let cmdId: String
        let type: CommandType
        /// The machine's label at tap time, so the copy holds still even if
        /// presence changes underneath it.
        let name: String
        let appName: String
        /// When the tap happened; the answer window counts from here.
        let startedAt: Date
        var kind: Kind = .pending
        var text = "Sending…"
        var resumeOffered = false
        var done = false
        /// A failure this side called when the answer window ran out, not one
        /// the machine reported. The server holds a command for its whole
        /// 120 s TTL (docs/design/focus-protocol.md §3.3), so the real answer
        /// can still turn up — and when it does it outranks this.
        var provisional = false

        /// Still owed an answer: waiting on one, or showing a deadline we
        /// called. `done` alone would drop a late ack on the floor.
        var awaitsAck: Bool { !done || provisional }
    }

    /// How long a session sat waiting on a human, said once it has stopped
    /// mattering — the closing beat.
    ///
    /// It is a READING, not a notification: no badge, no chrome, no demand. The
    /// board's job is triage, and a thing that asks for a response competes
    /// with the cards that genuinely need one.
    ///
    /// Derived entirely on this device. The transition is visible for exactly
    /// one line in the `.upsert` branch, where the old session is still in the
    /// array beside the new one; after that the old status and its timestamp
    /// are gone and the wait is unrecoverable. Nothing is stored and no server
    /// change was needed.
    struct WaitBeat: Equatable, Sendable {
        /// The state it was waiting in — `blocked` (it stopped to ask you) or
        /// `done` (it finished and sat unseen).
        let from: AgentStatus
        /// How long it spent there.
        let waited: TimeInterval
    }

    /// When a card entered the status it holds, as this device saw it — the
    /// baseline a beat measures its wait from — and the last frame that
    /// baseline was carried through.
    ///
    /// The last of the three is what keeps it honest. A baseline holds only
    /// for the frame straight after the one it was carried through. Anything
    /// that reached the card another way — the snapshot after the phone was
    /// in the background, a pull to refresh, a session back after a
    /// removal — replaced it without passing through `beatStep`, and the
    /// status it shows may have been left and entered again out of sight. A
    /// card seen `done` at 09:01 that went back to work at the desk and
    /// finished again at 10:58 came back in the phone's snapshot still
    /// `done`; trusting the status alone, the next prompt said it had sat
    /// unseen for two hours, when it had been three minutes. Where nothing
    /// reached the card in the gap, its `updatedAt` is still the one the
    /// baseline was carried through, and the baseline stands.
    struct StatusSince: Equatable, Sendable {
        let status: AgentStatus
        let since: Date
        /// The `updatedAt` of the last frame this was carried through.
        let through: Int64
    }

    /// What one frame of a card does to its beat.
    enum BeatChange: Equatable, Sendable {
        /// Neither the status nor the line changed: the beat stands.
        case keep
        /// The card changed, and nothing about it is worth a line: any beat goes.
        case clear
        /// The card stopped waiting, and waited long enough to say so.
        case show(WaitBeat)
    }

    /// Below this, no beat. A wait you never noticed is not worth a line, and
    /// with beats persisting until a card next changes — and firing on `done`,
    /// the commonest state — every card would otherwise carry one permanently,
    /// which is how a thing stops being read.
    static let beatFloor: TimeInterval = 120

    /// No ack by then → "is it asleep?", provisionally: a later ack still
    /// corrects it, and `reconcilePendingCommands` polls on the next foreground.
    /// (The web board shows the same mark, then gives up near the server TTL.)
    static let ackTimeout: TimeInterval = 15
    /// Successes fade after this; failures stay until the next tap.
    static let statusClearDelay: TimeInterval = 8

    // MARK: State

    private(set) var sessions: [Session] = []
    private(set) var usage: [UsageInfo] = []
    private(set) var connection: Connection = .idle
    private(set) var board: Board?

    /// A timestamp of real data received, separate from the keep-awake timer.
    /// Only read by the UI during a sustained interruption.
    private(set) var lastBoardUpdate: Date?

    /// All three entry points (swipe, long press and VoiceOver) ask the same
    /// question. A failed request can arrive while another alert is visible.
    struct Removal: Identifiable {
        let id = UUID()
        let sessionID: String
        let createdAt: Int64
        let name: String
        fileprivate let context: UUID
        let retry: Bool

        func matches(_ session: Session) -> Bool {
            session.id == sessionID && session.createdAt == createdAt
        }
    }
    private(set) var removalQueue: [Removal] = []
    private(set) var removing: [String: Removal] = [:]
    @ObservationIgnored private var boardContext = UUID()

    private func resetBoardContext() {
        boardContext = UUID()
        removalQueue.removeAll()
        removing.removeAll()
        lastBoardUpdate = nil
    }

    /// Focus listeners by machine id: re-seeded by every `machines` frame and
    /// kept current by `machine` frames — an offline one keeps the last name
    /// so the card can still say who is offline.
    private(set) var machines: [String: MachinePresence] = [:]
    /// The command each card is waiting on or last heard about, by session id.
    private(set) var focus: [String: FocusState] = [:]

    /// The closing beat each card is showing, by session id. Set when a session
    /// leaves `blocked` or `done`, and cleared the next time its status or
    /// line changes — so it lives exactly as long as the card it describes
    /// stays put.
    private(set) var beats: [String: WaitBeat] = [:]

    /// When each card entered the status it holds, as this device saw it: the
    /// baseline a beat measures its wait from.
    ///
    /// It used to be the old frame's `updatedAt`, which was the moment the
    /// status began while every frame was a change of status or line. Since
    /// subagents report on their own, frames that change neither — a row
    /// starting, a count going up — arrive all the time and move `updatedAt`
    /// with them, so a card blocked for ten minutes beside a busy subagent
    /// would have reported waiting four seconds. An entry checks itself
    /// against the card before it is used — see `StatusSince` — so one left
    /// over from before a gap is simply not used.
    @ObservationIgnored private var statusSince: [String: StatusSince] = [:]

    /// The blocked cards the board took in with no frame of the stream: one
    /// a block a fetch or a snapshot brought.
    /// They are never said aloud (`StandingBlocks`). Not observed: nothing
    /// draws it, and the board reads it only when a card has just become
    /// blocked.
    @ObservationIgnored private(set) var standingBlocks = StandingBlocks()

    /// How many times a list has changed the board's cards: a snapshot, a
    /// fetch, a seed. That is the board catching up, not
    /// news, so whatever a list changes is drawn at once (`MoveGate`): the
    /// cards it moves, and the ones it changes where they stand, whose
    /// readings would otherwise roll and whose edges would be marked, as a
    /// frame of the stream moves its card and rolls its reading.
    ///
    /// Only a list that changes a card counts (`changesCards`). The board
    /// looks at this when it is next drawn, and a list that changed nothing
    /// would not have it drawn: counted, a pull to refresh with nothing new
    /// would keep the next live change still. One that changes a card has
    /// the board drawn in its own pass, since the cards are observed. A
    /// removal is no list: the card goes once it is confirmed, and its gap
    /// closes as any other does.
    ///
    /// Not observed: it changes only with `sessions`, and only the board's
    /// gates read it (`MoveGate`), the kanban's and, off it, the list's and
    /// the stacked board's, as it draws them.
    @ObservationIgnored private(set) var listChanges = 0

    /// The frames waiting for the kanban's cards in flight to land
    /// (`HeldFrames`), and the wait itself.
    @ObservationIgnored private var held = HeldFrames()
    @ObservationIgnored private var heldWait: Task<Void, Never>?
    /// The kanban's cards in flight, for as long as it is showing
    /// (`kanbanShows`): what `held` waits for, and how the store knows that
    /// the demo is to keep the kanban's pace. Nil everywhere else, where the
    /// demo is as it always was and what waits waits for the board's `turns`.
    /// Weak: a board that has left the screen takes its flights with it.
    @ObservationIgnored private weak var flights: CardFlights?
    /// Off the kanban, the board's readings (`BoardView.turns`), for as long as
    /// a list or the stacked board shows: what a frame waits for there, as it
    /// waits for the kanban's flights. Weak, as `flights` is.
    @ObservationIgnored private weak var turns: CardFlights?
    /// How often the demo moves a card while the kanban is showing.
    @ObservationIgnored private var demoPace = DemoPace()

    /// Consecutive days this board did any work. Derived on this device from
    /// the per-project token rows the board already stores, so it costs one
    /// request and no new storage anywhere. `.none` until the first fetch
    /// lands, and `.none` again if it fails — the bar is simply absent rather
    /// than showing an error, because a streak is not worth an apology.
    private(set) var streak: Streak = .none

    /// Wall clock of the last real board activity (a session update or
    /// removal; demo ticks count too). Drives the keep-awake idle countdown —
    /// reconnect snapshots and usage trickle deliberately don't reset it.
    private(set) var lastActivityAt = Date()

    var isDemo: Bool {
        connection == .demo
    }

    /// Fires when a board stops being this device's board (disconnect or
    /// replacement by a different one), so push registration can be torn
    /// down without the store knowing anything about notifications.
    @ObservationIgnored var onBoardReleased: ((Board) -> Void)?

    @ObservationIgnored private let sse = SSEClient()
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var demoTask: Task<Void, Never>?
    #if DEBUG
    /// AGSTATUS_DEMO_SCRIPT as it plays (`runScript`).
    @ObservationIgnored private var scriptTask: Task<Void, Never>?
    #endif
    @ObservationIgnored private var cachedPairCode: (code: PairCode, fetchedAt: Date)?
    /// Per session: the ack deadline while pending, or the fade while ok.
    @ObservationIgnored private var focusTimers: [String: Task<Void, Never>] = [:]
    /// A "Bring to front" tapped on a push, waiting for the board to come in.
    @ObservationIgnored private var notificationFocus: (sessionId: String, at: Date)?

    // MARK: Lifecycle

    init() {
        board = BoardKeychain.load()

        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if let raw = environment["AGSTATUS_BOARD_URL"],
           let url = URL(string: raw),
           let parsed = AgStatusAPI.parseBoardURL(url) {
            adopt(parsed)
            return
        }
        if environment["AGSTATUS_DEMO"] == "1" {
            startDemo()
            return
        }
        #endif

        if board != nil {
            connect()
        }
    }

    /// Saves the board and starts streaming. Stops demo mode if active.
    func adopt(_ board: Board) {
        resetBoardContext()
        stopDemoTask()
        if let old = self.board, old != board {
            onBoardReleased?(old)
        }
        self.board = board
        BoardKeychain.save(board)
        sessions = []
        held = HeldFrames()
        standingBlocks = StandingBlocks()
        usage = []
        machines = [:]
        clearFocus()
        beats.removeAll()
        statusSince.removeAll()
        streak = .none
        cachedPairCode = nil
        connect()
    }

    /// Forgets the board on this device only; the server is untouched
    /// (apart from releasing this device's push registration).
    func disconnectBoard() {
        resetBoardContext()
        stopDemoTask()
        cancelStream()
        if let board {
            onBoardReleased?(board)
        }
        board = nil
        BoardKeychain.clear()
        sessions = []
        held = HeldFrames()
        standingBlocks = StandingBlocks()
        usage = []
        machines = [:]
        clearFocus()
        beats.removeAll()
        statusSince.removeAll()
        streak = .none
        cachedPairCode = nil
        connection = .idle
    }

    /// Deletes the board on the server, then disconnects locally.
    /// A board that is already gone counts as success.
    func deleteBoardEverywhere() async throws {
        guard let board else {
            disconnectBoard()
            return
        }
        do {
            try await AgStatusAPI.deleteBoard(board)
        } catch let error as APIError where error == .boardNotFound {
            // Already deleted elsewhere — treat as success.
        }
        disconnectBoard()
    }

    // MARK: Streaming

    /// Starts (or restarts) the SSE task. Reconnects with exponential
    /// backoff, 1s doubling to 30s, reset after a successful snapshot.
    /// A 404 sets `.boardGone` and stops until adopt()/connect().
    func connect() {
        guard let board else { return }
        stopDemoTask()
        cancelStream()
        connection = .connecting
        lastActivityAt = Date()
        // Hooked here rather than in adopt() so a launch with a board already
        // in the keychain gets a streak too — that is the common case, and it
        // never calls adopt().
        refreshStreak()
        streamTask = Task { [weak self] in
            await self?.runStream(for: board)
        }
    }

    /// Cancels the stream task. A command still waiting for its ack loses
    /// its 15 s deadline here: the phone is going to the background, and on
    /// return the snapshot triggers a poll that decides — so a stale timer
    /// can't declare "asleep" over an answer already waiting on the server.
    /// Should the reconnect fail instead, `runStream` puts the deadline back.
    func disconnect() {
        cancelStream()
        for (id, state) in focus where !state.done {
            cancelFocusTimer(id)
        }
        switch connection {
        case .connecting, .live, .reconnecting:
            connection = .idle
        case .idle, .boardGone, .demo:
            break
        }
    }

    /// The whole stream lives in one task group so that everything it starts
    /// — the snapshot's reconcile — is a child of it, exactly as Android's
    /// `runStream` is a `coroutineScope`. A loose poll would survive
    /// `cancelStream()`, finish during the background grace period, and re-arm
    /// the very deadline `disconnect()` had just dropped on purpose.
    private func runStream(for board: Board) async {
        // Discarding: nothing consumes a child's result, and a plain task
        // group would hold every finished reconcile until the stream tears down.
        await withDiscardingTaskGroup { group in
            var delay: Double = 1

            while !Task.isCancelled {
                do {
                    for try await event in sse.events(for: board) {
                        guard !Task.isCancelled else { return }
                        lastBoardUpdate = Date()
                        switch event {
                        case .snapshot(let list):
                            takeSnapshot(list)
                            connection = .live
                            delay = 1
                            // Acks broadcast while the stream was down are gone;
                            // ask the server where anything still owed one got to.
                            if focus.values.contains(where: { $0.awaitsAck }) {
                                group.addTask { await self.reconcilePendingCommands(for: board) }
                            }
                        case .upsert(let session):
                            receive(session)
                        case .remove(let id):
                            remove(id)
                        case .usage(let list):
                            usage = list
                        case .machines(let list):
                            // The full list follows every snapshot, so a reconnect re-seeds it.
                            machines = Dictionary(list.map { ($0.id, $0) }) { _, last in last }
                            applyNotificationFocus()
                        case .machine(let presence):
                            var merged = presence
                            if merged.name == nil {
                                merged.name = machines[presence.id]?.name
                            }
                            machines[presence.id] = merged
                        case .commandAck(let ack):
                            handleAck(ack)
                        }
                    }
                    // Stream ended cleanly (server closed) — fall through to retry.
                } catch let error as APIError where error == .boardNotFound {
                    guard !Task.isCancelled else { return }
                    // Nothing on a gone board can be reconciled either.
                    group.cancelAll()
                    markBoardGone()
                    return
                } catch is CancellationError {
                    return
                } catch {
                    // Transient failure — fall through to retry.
                }

                if Task.isCancelled { return }
                // disconnect() dropped the ack timers, and only a snapshot's
                // reconcile would bring them back — with the reconnect failing
                // there is none, so keep each pending card on its own deadline.
                // A snapshot's reconcile still wins if it arrives first.
                for (id, state) in focus where !state.done {
                    keepAckWindow(id, state)
                }
                connection = .reconnecting
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 30)
            }
        }
    }

    // MARK: Frames

    /// A `session` frame of the stream: the card it is about, as it is now.
    ///
    /// Applied at once, unless something is moving that it would stop: the
    /// kanban's cards in flight, or on any board a card's reading that rolls,
    /// a card that opens or closes, a list that slides. Then it waits for
    /// that to land (`HeldFrames`, `CardFlights.settles`).
    private func receive(_ session: Session) {
        let now = CardFlights.now
        if held.holds(.frame(session), landing: settles, at: now) {
            traceHeld("\(session.id) waits")
            waitForLanding()
            return
        }
        // What waited came first.
        applyHeld()
        apply(session)
    }

    private func apply(_ session: Session) {
        // Another session under the ID of one being removed: what was asked
        // about that one is not about this.
        if let item = removing[session.id], !item.matches(session) {
            removing[session.id] = nil
        }
        if !removalQueue.isEmpty {
            removalQueue.removeAll { $0.sessionID == session.id && !$0.matches(session) }
        }
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            // The ONE line where the transition exists. The old session is
            // still here beside the new one; after the assignment its status
            // and timestamp are gone and the wait is unrecoverable.
            let old = sessions[index]
            noteBeat(was: old, is: session)
            standingBlocks.noteFrame(session.id, was: old.status, is: session.status)
            sessions[index] = session
        } else {
            standingBlocks.noteFrame(session.id, was: nil, is: session.status)
            sessions.insert(session, at: 0)
        }
        lastActivityAt = Date()
    }

    /// A `remove` frame of the stream. While something is moving that it would
    /// stop, it waits for that to land, as a frame does (`receive`).
    private func remove(_ id: String) {
        if held.holds(.removal(id), landing: settles, at: CardFlights.now) {
            traceHeld("\(id) leaves when they land")
            waitForLanding()
            return
        }
        applyHeld()
        removeNow(id)
    }

    private func removeNow(_ id: String) {
        standingBlocks.noteFrame(id, was: nil, is: nil)
        removeFromBoard(id)
        lastActivityAt = Date()
    }

    /// The whole board as the server has it, which every connection opens
    /// with.
    private func takeSnapshot(_ list: [Session]) {
        applyHeld()
        catchUp(to: Self.stableOrder(current: sessions, incoming: list))
        pruneFocus()
        // Every beat goes. A snapshot replaces the whole list, so the
        // transitions it implies happened while the stream was down —
        // announcing them now would spray a beat across every card that moved
        // during a reconnect, which is noise wearing the shape of news.
        beats.removeAll()
        // Baselines for cards that are gone go with them. The rest stay, but
        // one whose card changed while the stream was down no longer matches
        // the card this brought, and is not used — see `StatusSince`. One
        // whose card did not change still holds, and keeps its wait exact.
        let present = Set(sessions.map(\.id))
        statusSince = statusSince.filter { present.contains($0.key) }
    }

    /// Applies everything still waiting, in the order it came, at once: when
    /// something comes that cannot wait, or when something is about to change
    /// the board from a list. A list is newer than what waits, and is laid
    /// over a board that has taken everything before it, as it would have
    /// been had nothing waited.
    private func applyHeld() {
        let waiting = held.releaseAll()
        guard !waiting.isEmpty else { return }
        traceHeld("applied \(waiting.map(\.id))")
        apply(waiting)
    }

    private func apply(_ changes: [HeldFrames.Change]) {
        for change in changes {
            switch change {
            case .frame(let session): apply(session)
            case .removal(let id): removeNow(id)
            }
        }
    }

    /// Applies what waited, once the cards have landed, as the kanban can
    /// draw it (`HeldFrames.release`): what is left of it waits for the next
    /// update.
    private func releaseHeld() {
        let changes = held.release(over: sessions, at: CardFlights.now, splits: flights != nil)
        guard !changes.isEmpty else { return }
        #if DEBUG
        traceHeld("applied \(changes.map(\.id))" + (held.isEmpty ? "" : ", then \(held.ids)"))
        #endif
        apply(changes)
    }

    /// Waits out the flight that `held` is waiting for, which another card
    /// setting off can make longer, up to the second a frame waits at most,
    /// and then applies it, in as many updates as it takes.
    private func waitForLanding() {
        guard heldWait == nil else { return }
        heldWait = Task { [weak self] in
            while let self, !self.held.isEmpty {
                if self.held.awaitsUpdate {
                    // The board draws what was applied first, and sets off
                    // the cards it moves, which the rest then waits for. The
                    // update is made as the main thread is next free, before
                    // a job it is given now.
                    await Task.yield()
                    self.held.drawn()
                } else if let wait = self.untilHeldApply {
                    try? await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(4))
                } else {
                    self.releaseHeld()
                }
            }
            self?.heldWait = nil
        }
    }

    /// How long what waits has left to wait; nil when that is no time at all,
    /// or nothing waits.
    ///
    /// What waits for cards in flight waits for a rolling reading too
    /// (`CardFlights.settles`), but for what is left of an update split in
    /// two (`HeldFrames.release`): that is the rest of the same update, and
    /// goes once the board has drawn its first half, whatever that half set
    /// rolling. Its pass then comes as the roll sets off, which starts from
    /// rest. Held for the roll, a card going to Needs you set off a third of
    /// a second late, and its pass, 40 to 75 ms in the simulator, came as the
    /// word was settling and stopped it a point or two short of its place.
    private var untilHeldApply: TimeInterval? {
        let landing = held.restIsNext ? flights?.landing : (flights?.settles ?? turns?.settles)
        return held.remaining(landing: landing ?? 0, at: CardFlights.now)
    }

    /// When what the stream says can be drawn without stopping anything that
    /// moves: the kanban's cards in flight and its readings, or off it the
    /// board's `turns`.
    private var settles: TimeInterval { flights?.settles ?? turns?.settles ?? 0 }

    /// The kanban is showing, with these cards in flight, or with nil is not.
    func kanbanShows(_ flights: CardFlights?) {
        guard flights !== self.flights else { return }
        self.flights = flights
        demoPace = DemoPace()
        if flights == nil { applyHeld() }
    }

    /// A list or the stacked board is showing, with these readings, or with
    /// nil is not.
    func readingsTurn(_ turns: CardFlights?) {
        guard turns !== self.turns else { return }
        self.turns = turns
        if turns == nil, flights == nil { applyHeld() }
    }

    /// A debug build's record of the frames that waited for cards in flight
    /// (`Logger.kanban`); nothing in a release build.
    private func traceHeld(_ line: @autoclosure () -> String) {
        #if DEBUG
        let line = line()
        Logger.kanban.info("held: \(line, privacy: .public)")
        #endif
    }

    // MARK: Data

    /// Fetches the session list and merges it in, never resurrecting local
    /// sessions that are newer than what the server returned, nor sessions
    /// removed while the fetch was in flight. A block it brings in is
    /// standing, never said aloud: no frame brought it (`StandingBlocks`).
    func refresh() async {
        guard !isDemo, let board else { return }
        let context = boardContext
        let fetchStart = Int64(Date().timeIntervalSince1970 * 1000)
        let idsAtFetchStart = Self.known(sessions, held)

        let fetched: [Session]
        do {
            fetched = try await AgStatusAPI.sessions(for: board)
        } catch let error as APIError where error == .boardNotFound {
            guard context == boardContext else { return }
            cancelStream()
            markBoardGone()
            return
        } catch {
            return // transient — keep what we have
        }

        guard context == boardContext else { return }
        let receivedAt = Date()
        // Usage and presence are best-effort side fetches — a failure changes
        // nothing. Presence re-seeds like a `machines` frame would.
        if let fetchedUsage = try? await AgStatusAPI.usage(for: board) {
            guard context == boardContext else { return }
            usage = fetchedUsage
        }
        if let fetchedMachines = try? await AgStatusAPI.machines(for: board) {
            guard context == boardContext else { return }
            machines = Dictionary(fetchedMachines.map { ($0.id, $0) }) { _, last in last }
        }

        guard context == boardContext else { return }
        lastBoardUpdate = max(lastBoardUpdate ?? receivedAt, receivedAt)
        // The merge goes by what each card last said, and the last thing one
        // said may be waiting for cards in flight to land.
        applyHeld()
        catchUp(to: Self.merged(fetched, into: sessions, known: idsAtFetchStart, since: fetchStart))
        pruneFocus()
    }

    /// The cards a fetch knows of as it starts (`refresh`): `board`'s, and
    /// those that frames waiting for cards in flight bring to it. A card that
    /// waits to come is on the board as far as the server is concerned, and
    /// when it goes before the fetch is back, the fetch brought back a card
    /// the server no longer has.
    nonisolated static func known(_ board: [Session], _ held: HeldFrames) -> Set<String> {
        Set(board.map(\.id)).union(held.framed)
    }

    /// What a fetch that started at `fetchStart`, knowing of the cards
    /// `known`, makes of `local`, the board as it is when the fetch is back,
    /// with what it `fetched` (`refresh`).
    nonisolated static func merged(_ fetched: [Session], into local: [Session], known: Set<String>,
                                   since fetchStart: Int64) -> [Session] {
        // A fetched session we knew at fetch start but no longer hold was
        // removed mid-fetch (from here, elsewhere, or swept) — the fetch
        // predates that removal, so re-adding it would resurrect a ghost.
        let currentIDs = Set(local.map(\.id))
        var merged: [String: Session] = [:]
        for session in fetched {
            if known.contains(session.id) && !currentIDs.contains(session.id) {
                continue
            }
            merged[session.id] = session
        }
        for card in local {
            if let remote = merged[card.id] {
                if card.updatedAt > remote.updatedAt {
                    merged[card.id] = card // SSE beat the fetch
                }
            } else if card.updatedAt > fetchStart {
                merged[card.id] = card // arrived via SSE mid-fetch
            }
        }
        return stableOrder(current: local, incoming: Array(merged.values))
    }

    func requestRemoval(_ session: Session, retry: Bool = false) {
        guard connection != .boardGone, isDemo || board != nil, removing[session.id] == nil,
              !removalQueue.contains(where: { $0.matches(session) }) else { return }
        removalQueue.append(Removal(sessionID: session.id, createdAt: session.createdAt,
                                    name: session.name, context: boardContext, retry: retry))
    }

    func closeRemoval(_ request: Removal) {
        removalQueue.removeAll { $0.id == request.id }
    }

    /// Keep the card in place until the stream or the DELETE confirms removal.
    /// If the stream wins, a delayed HTTP failure must not resurrect the card
    /// or offer to remove a new session that reuses its ID. The stream may
    /// have won and be waiting for cards in flight: then what it said goes,
    /// in its order (`HeldFrames.ends`).
    func confirmRemoval(_ request: Removal) async {
        let id = request.sessionID
        guard request.context == boardContext, removing[id] == nil,
              sessions.contains(where: request.matches) else { return }
        if isDemo {
            // About as long as a server takes to answer. In the update that
            // closes the alert the board is not in front of the reader yet
            // (`BoardView.shownInFront`), and the card would go in one frame.
            try? await Task.sleep(for: .milliseconds(250))
            if request.context == boardContext { remove(id) }
            return
        }
        guard let board else { return }
        removing[id] = request
        do {
            try await AgStatusAPI.deleteSession(id, from: board)
            guard removing[id]?.id == request.id, !held.ends(id, madeAt: request.createdAt) else { return }
            // As the stream's own removal: it waits for cards in flight.
            remove(id)
        } catch {
            guard removing[id]?.id == request.id else { return }
            if error as? APIError == .boardNotFound {
                removing[id] = nil
                cancelStream()
                markBoardGone()
            } else if !held.ends(id, madeAt: request.createdAt) {
                removing[id] = nil
                if let session = sessions.first(where: request.matches) {
                    requestRemoval(session, retry: true)
                }
            }
        }
    }

    private func removeFromBoard(_ id: String) {
        sessions.removeAll { $0.id == id }
        // Only where they hold it. Every card reads `removing`, and the board
        // the queue and `beats`, and each is told of a write that changed
        // nothing.
        if removing[id] != nil { removing[id] = nil }
        if removalQueue.contains(where: { $0.sessionID == id }) { removalQueue.removeAll { $0.sessionID == id } }
        setFocus(id, nil)
        statusSince[id] = nil
        if beats[id] != nil { beats[id] = nil }
    }

    /// Returns a pairing code, reusing the last unexpired one so reopening the
    /// sheet doesn't burn through the server's 3-outstanding-codes cap.
    /// `forceNew` mints a fresh code (e.g. after pairing a first machine).
    func pairCode(forceNew: Bool = false) async throws -> PairCode {
        guard let board else { throw APIError.legacyServer }
        if !forceNew, let cached = cachedPairCode {
            let remaining = Double(cached.code.expiresInSeconds)
                - Date().timeIntervalSince(cached.fetchedAt)
            if remaining > 60 {
                return PairCode(code: cached.code.code, expiresInSeconds: Int(remaining))
            }
        }
        let fresh = try await AgStatusAPI.createPairCode(for: board)
        cachedPairCode = (fresh, Date())
        return fresh
    }

    // MARK: Focus

    /// Whether a Focus listener for the machine is connected right now.
    func isMachineOnline(_ machineId: String) -> Bool {
        machines[machineId]?.online == true
    }

    /// The hook's label, plus the id's last four hex when two online machines
    /// share it — the default names ("Mac", "PC") make that likely.
    func machineLabel(for host: Host) -> String {
        let name = [machines[host.machine.id]?.name, host.machine.name]
            .compactMap { $0 }
            .first { !$0.isEmpty } ?? "Machine"
        let same = machines.values.filter { $0.online && $0.name == name }.count
        return same > 1 ? "\(name) (\(host.machine.id.suffix(4)))" : name
    }

    /// Sends a focus/resume command for the session — the explicit control,
    /// never the card tap. The card shows "Sending…", then "Sent…" (or that
    /// the machine isn't connected), then whatever the ack says; with no ack
    /// in 15 s it asks whether the machine is asleep.
    func sendCommand(_ type: CommandType, for session: Session) async {
        guard let host = session.host else { return }
        let id = session.id
        let name = machineLabel(for: host)
        let state = FocusState(cmdId: UUID().uuidString.lowercased(),
                               type: type,
                               name: name,
                               appName: host.app.name.isEmpty ? "the app" : host.app.name,
                               startedAt: Date())
        setFocus(id, state)
        armAckTimer(id, cmdId: state.cmdId, after: Self.ackTimeout)

        if isDemo {
            demoAck(id, state, machineId: host.machine.id)
            return
        }
        guard let board else { return }
        let receipt: CommandReceipt
        do {
            receipt = try await AgStatusAPI.postCommand(id: state.cmdId, type: type,
                                                        sessionId: id, for: board)
        } catch {
            if isCurrent(id, state.cmdId) {
                // `.unreachable` is every transport failure, so the POST may
                // have created the command and only its answer been lost —
                // provisional, or a `focused` ack seconds later would be
                // dropped and the card would stay red over a raised window.
                // Anything the server actually answered is final.
                showResult(id, .fail, Self.sendErrorText(error),
                           provisional: (error as? APIError) == .unreachable)
            }
            return
        }
        // A newer tap, or an ack that beat the response, already took over.
        guard isCurrent(id, state.cmdId) else { return }
        focus[id]?.text = receipt.delivered ? "Sent…" : "Sent — \(name) is not connected"
    }

    /// Applies a `command_ack`. Only the command this card is waiting on —
    /// or the one it gave up on 15 s in, because the machine's answer is the
    /// truth and that deadline was a guess. An older command that a re-tap
    /// superseded, or a stray ack, still has nothing to say.
    func handleAck(_ ack: CommandAck) {
        let id = ack.sessionId
        guard let state = focus[id], state.cmdId == ack.id, state.awaitsAck else { return }
        let name = state.name
        switch ack.result {
        case .focused:
            showResult(id, .ok, "Brought to front on \(name)")
            return
        case .activated:
            showResult(id, .ok, "Opened \(state.appName) on \(name) — couldn't find the exact window")
            return
        case .selected:
            showResult(id, .ok, "Selected the pane on \(name); the window stayed behind")
            return
        case .resumed:
            showResult(id, .ok, "Resumed on \(name)")
            return
        case .failed, .other:
            break
        }
        switch ack.reason {
        case .superseded:
            showResult(id, .ok, "Replaced by a newer tap")
            return
        case .notRunning:
            showResult(id, .fail, "Not running on \(name)", offerResume: true)
            return
        case .expired:
            showResult(id, .fail, "No answer from \(name) — is it asleep?")
            return
        case .unsupportedType where state.type == .resume:
            showResult(id, .fail, "Resume isn't available yet")
            return
        default:
            break
        }
        // As the web board puts it: the reason, else the result, else
        // "unknown" — an `.other("")` is an empty string here, not a nil.
        let detail = [ack.reason?.rawValue, ack.result.rawValue]
            .compactMap { $0 }
            .first { !$0.isEmpty } ?? "unknown"
        showResult(id, .fail, "Couldn't bring it to front (\(detail))")
    }

    /// A "Bring to front" tapped on a push. Remembered until the board is in
    /// (the snapshot, and the presence frame that follows it), then sent if
    /// the session is still there with its machine online — otherwise the
    /// app has simply opened, as the default tap would have.
    func focusFromNotification(sessionId: String) {
        notificationFocus = (sessionId, Date())
        if connection == .live || isDemo {
            applyNotificationFocus()
        }
    }

    private func applyNotificationFocus() {
        guard let request = notificationFocus else { return }
        notificationFocus = nil
        // A request older than this was for a board that took too long to
        // come back; acting on it now would surprise.
        guard Date().timeIntervalSince(request.at) < 60,
              let session = sessions.first(where: { $0.id == request.sessionId }),
              let host = session.host,
              isMachineOnline(host.machine.id) else { return }
        Task { await sendCommand(.focus, for: session) }
    }

    /// After a (re)connect, asks the server where each command still owed an
    /// answer got to — the phone drops its stream in the background, so the
    /// ack may have been broadcast while nobody was listening. A card that
    /// already gave up is asked about too: the server holds the command for
    /// its 120 s TTL (docs/design/focus-protocol.md §3.3), far longer than our
    /// 15 s guess. That window still counts from the tap, and an unreachable
    /// server leaves the card waiting out whatever is left of it.
    private func reconcilePendingCommands(for board: Board) async {
        for (id, state) in focus where state.awaitsAck {
            let outcome: Result<CommandStatus, Error>
            do {
                outcome = .success(try await AgStatusAPI.command(state.cmdId, for: board))
            } catch {
                outcome = .failure(error)
            }
            // The stream this poll belongs to was cancelled while it was in
            // flight: the phone is on its way to the background, disconnect()
            // has dropped the deadlines deliberately, and the next connect's
            // snapshot will ask again. Putting one back here is the one thing
            // that must not happen.
            if Task.isCancelled { return }
            guard let card = focus[id], card.cmdId == state.cmdId, card.awaitsAck else { continue }
            let asleep = "No answer from \(state.name) — is it asleep?"
            switch outcome {
            case .success(let status) where status.state == .done:
                handleAck(CommandAck(id: state.cmdId, sessionId: id, machineId: status.machineId,
                                     type: state.type, result: status.result ?? .other(""),
                                     reach: status.reach, reason: status.reason))
            case .success(let status) where status.state == .expired:
                // The server called it, so this one is final.
                showResult(id, .fail, asleep)
            case .failure(let error as APIError) where error == .boardNotFound:
                // The server no longer knows the command: swept, or restarted.
                showResult(id, .fail, asleep)
            default:
                keepAckWindow(id, state)
            }
        }
    }

    /// Demo taps never touch the network: "Sent…" after a beat, then a
    /// `focused` (or `resumed`) ack about a second in.
    private func demoAck(_ id: String, _ state: FocusState, machineId: String) {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, self.isDemo, self.isCurrent(id, state.cmdId) else { return }
            self.focus[id]?.text = "Sent…"
            try? await Task.sleep(for: .milliseconds(700))
            guard self.isDemo, self.isCurrent(id, state.cmdId) else { return }
            self.handleAck(CommandAck(id: state.cmdId, sessionId: id, machineId: machineId,
                                      type: state.type,
                                      result: state.type == .resume ? .resumed : .focused,
                                      reach: .pane, reason: nil))
        }
    }

    /// Why a tap couldn't be sent, in the board's words. 404 here is an
    /// unknown session, never a gone board.
    private static func sendErrorText(_ error: Error) -> String {
        switch error as? APIError {
        case .boardNotFound: "Session gone"
        case .rateLimited: "Too many taps — wait a moment"
        case .badResponse(401): "Not allowed — this board needs the webhook secret"
        case .badResponse(409): "No machine info for this session"
        case .badResponse(let code): "Couldn't send (HTTP \(code))"
        case .atCapacity: "Couldn't send (HTTP 503)"
        case .unreachable, .insecureRemote, .legacyServer, .none: "Couldn't reach the board"
        }
    }

    /// An outcome: successes fade after a while, failures stay until the next
    /// tap. `provisional` marks the deadlines this side calls, which a later
    /// ack may still correct; anything the machine or the server said is final.
    private func showResult(_ id: String, _ kind: FocusState.Kind, _ text: String,
                            offerResume: Bool = false, provisional: Bool = false) {
        guard var state = focus[id] else { return }
        state.done = true
        state.kind = kind
        state.text = text
        state.resumeOffered = offerResume
        state.provisional = provisional
        focus[id] = state
        cancelFocusTimer(id)
        guard kind == .ok else { return }
        let cmdId = state.cmdId
        focusTimers[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.statusClearDelay))
            guard !Task.isCancelled, let self, self.focus[id]?.cmdId == cmdId else { return }
            self.setFocus(id, nil)
        }
    }

    /// Whether `cmdId` is still the command the card is waiting on.
    private func isCurrent(_ id: String, _ cmdId: String) -> Bool {
        guard let state = focus[id] else { return false }
        return state.cmdId == cmdId && !state.done
    }

    private func setFocus(_ id: String, _ state: FocusState?) {
        cancelFocusTimer(id)
        // Only what changes: every card reads `focus`, and a write tells them
        // all, nil over nil included. A removal clears it for a card that
        // mostly never had any.
        if focus[id] != state { focus[id] = state }
    }

    private func armAckTimer(_ id: String, cmdId: String, after seconds: TimeInterval) {
        cancelFocusTimer(id)
        focusTimers[id] = Task { [weak self] in
            // The default leeway is a tenth of the interval; keep "15 s" honest.
            try? await Task.sleep(for: .seconds(seconds), tolerance: .milliseconds(250))
            guard !Task.isCancelled, let self, self.isCurrent(id, cmdId),
                  let name = self.focus[id]?.name else { return }
            self.showResult(id, .fail, "No answer from \(name) — is it asleep?",
                            provisional: true)
        }
    }

    /// Re-arms the ack deadline for what is left of the 15 s window since
    /// the tap — or, with nothing left, declares the machine asleep, which
    /// stays a guess the command's own answer can still overturn.
    private func keepAckWindow(_ id: String, _ state: FocusState) {
        let remaining = Self.ackTimeout - Date().timeIntervalSince(state.startedAt)
        if remaining <= 0 {
            showResult(id, .fail, "No answer from \(state.name) — is it asleep?",
                       provisional: true)
        } else {
            armAckTimer(id, cmdId: state.cmdId, after: remaining)
        }
    }

    private func cancelFocusTimer(_ id: String) {
        focusTimers[id]?.cancel()
        focusTimers[id] = nil
    }

    /// Drops focus entries for sessions no longer on the board.
    /// Fetches the day grid the streak is derived from.
    ///
    /// The usage screen already calls this endpoint, but that is a screen you
    /// navigate to, and a streak nobody sees is not a streak — so the board
    /// pays for one request of its own when it connects. Ninety days of
    /// per-project rows is a small response, and nothing is stored: the number
    /// is derived on this device every time.
    ///
    /// A failure leaves `.none`, which renders as no bar at all. There is
    /// deliberately no error state — a streak is ambient, and an apology where
    /// a number should be is worse than silence.
    private func refreshStreak() {
        guard let board else { return }
        Task { [weak self] in
            let history = (try? await AgStatusAPI.usageHistory(days: UsageHistory.streakWindowDays,
                                                              for: board)) ?? .empty
            // The board may have been swapped or dropped while this was in
            // flight; a streak from a board you have left is worse than none.
            guard let self, self.board == board else { return }
            self.streak = Streak.derive(from: history.projects)
        }
    }

    /// The same capture, across two whole lists.
    ///
    /// The SSE path sees one session at a time and can compare in place, but
    /// demo mode replaces the array wholesale — so without this the beat was
    /// structurally unreachable there, and the one environment where the design
    /// can actually be looked at was the one that could never show it.
    private func noteBeats(was old: [Session], is new: [Session]) {
        guard !old.isEmpty else { return }
        let previous = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for session in new {
            guard let was = previous[session.id] else { continue }
            noteBeat(was: was, is: session)
        }
    }

    /// Records how long a session waited, at the moment it stops waiting.
    ///
    /// A frame that changes neither the status nor the line is not the card
    /// changing — it is a subagent reporting, or the hook's own keep-alive —
    /// and it leaves the beat, and the wait's baseline, exactly where they
    /// were. Any other frame drops an existing beat first, whatever follows: a
    /// beat lives until its card next changes, and this IS the card changing.
    /// Without that a stale duration would sit under a card that has long
    /// since moved on.
    ///
    /// A beat is only worth a line when all three hold:
    ///   - the old state was one that waited on a HUMAN (`blocked` asked you a
    ///     question; `done` finished and sat unseen). An agent moving between
    ///     `coding` and `testing` was never waiting for anyone.
    ///   - the status actually changed. The hook re-posts the same status on
    ///     every tool call, and a keep-alive is not a resolution.
    ///   - it waited longer than the floor. A wait you never noticed is not
    ///     news, and without this every `done` card would carry a line forever.
    ///
    /// The decision is `beatStep`'s, kept pure so `verifyBeats` can walk it
    /// through the gaps a demo never has; this applies it.
    private func noteBeat(was old: Session, is new: Session) {
        let step = Self.beatStep(statusSince[new.id], was: old, is: new)
        statusSince[new.id] = step.baseline
        switch step.beat {
        case .keep:
            break
        case .clear:
            // Only when there is one: a write through the subscript tells the
            // board, which reads `beats`, that it changed, nil over nil
            // included.
            if beats[new.id] != nil { beats[new.id] = nil }
        case .show(let beat):
            beats[new.id] = beat
        }
    }

    /// One frame of a card, `old` to `new`: the baseline it leaves for the
    /// card's next frame, and what it does to the card's beat.
    static func beatStep(_ held: StatusSince?, was old: Session,
                         is new: Session) -> (baseline: StatusSince, beat: BeatChange) {
        // The wait began when this device saw the status begin, while that
        // baseline still holds for this frame. Otherwise — a status first met
        // already under way, or one a snapshot handed over — it is measured
        // from the frame the status arrived in, which can under-report but
        // never inflate.
        let since = held.flatMap { $0.status == old.status && $0.through == old.updatedAt ? $0.since : nil }
            ?? old.updatedDate
        let baseline = old.status == new.status
            ? StatusSince(status: old.status, since: since, through: new.updatedAt)
            : StatusSince(status: new.status, since: new.updatedDate, through: new.updatedAt)
        guard old.status != new.status || old.message != new.message else { return (baseline, .keep) }
        guard old.status == .blocked || old.status == .done else { return (baseline, .clear) }
        guard old.status != new.status else { return (baseline, .clear) }
        let waited = new.updatedDate.timeIntervalSince(since)
        // A negative gap means the two updates arrived out of order; there is
        // no honest duration to report, so report none.
        guard waited >= beatFloor else { return (baseline, .clear) }
        return (baseline, .show(WaitBeat(from: old.status, waited: waited)))
    }

    private func pruneFocus() {
        let present = Set(sessions.map(\.id))
        for id in focus.keys where !present.contains(id) {
            setFocus(id, nil)
        }
    }

    private func clearFocus() {
        for id in focus.keys {
            cancelFocusTimer(id)
        }
        focus = [:]
        notificationFocus = nil
    }

    /// The board is gone: nothing on it can be focused any more.
    private func markBoardGone() {
        resetBoardContext()
        connection = .boardGone
        machines = [:]
        clearFocus()
    }

    // MARK: Demo mode

    /// Board-less fake mode driven by DemoData on a ~4s tick.
    func startDemo() {
        resetBoardContext()
        cancelStream()
        stopDemoTask()
        #if DEBUG
        DemoData.verifyFocusDecoding()
        DemoData.verifyTokenDecoding()
        // The folder a session started in, which the board groups by: a
        // server too old to send it costs no card, and groups by the live one.
        DemoData.verifyProjectDecoding()
        DemoData.verifyPairing()
        DemoData.verifyUsagePresentation()
        // Subagents: one bad item must never cost a card, let alone the
        // snapshot that carries it — and the words are the web's and
        // Android's too, so they are pinned.
        DemoData.verifySubtaskDecoding()
        // …and what a 1.7 server really sends decodes, every item of it, to
        // the rows, footers and readings the other clients draw from it.
        DemoData.verifyServerSubtasks()
        SubtaskCopy.verify()
        // The wait a beat reports, across the gaps — the phone in the
        // background, a reconnect — that a demo board never has.
        Self.verifyBeats()
        // The frames that wait for the kanban's cards in flight: the one
        // place where an update could be lost, or undo a newer one.
        Self.verifyHeldFrames()
        // What the demo does with the kanban showing, and the script that
        // changes a board to order.
        DemoPace.verify()
        DemoScript.verify()
        // What a card does when its state changes: when its reading rolls,
        // and when its edge is marked.
        KanbanReading.verify()
        // The forgiveness rule is the one part of the streak a screenshot
        // cannot show: a bar reading "14 days" looks the same whether the
        // window arithmetic is right or wrong. With no test target in this
        // project, this is where it gets checked.
        Streak.verifyDerivation()
        // The same argument for the layout rule: a capture proves one width
        // with one set of projects, and nothing about the width a point
        // narrower, the order of names it did not hold, or what a cd, a
        // removal or a message does to the cards that stay.
        BoardArrangement.verify()
        #endif
        let seed = Self.sortedByUpdate(DemoData.initialSessions())
        noteList(seed)
        sessions = seed
        held = HeldFrames()
        standingBlocks = StandingBlocks()
        usage = DemoData.usage()
        machines = DemoData.machines()
        clearFocus()
        beats.removeAll()
        statusSince.removeAll()
        // Derived from the same seeded rows the usage screen draws, so the demo
        // streak is a real derivation rather than a hard-coded number — and it
        // has gaps in it, because `tokenRows` skips about one day in five. A
        // demo that always showed an unbroken run would never exercise the
        // forgiveness rule, which is the part most likely to be wrong.
        streak = Streak.derive(from: DemoData.usageHistory(days: UsageHistory.streakWindowDays).projects)
        #if DEBUG
        // AGSTATUS_DEMO_MOVE: a card's first real folder, once the board has
        // drawn it in No project (`DemoData.movesForScreenshots`).
        if !DemoData.movesForScreenshots.isEmpty {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                guard let self, self.connection == .demo else { return }
                self.applyHeld()
                self.sessions = DemoData.movedForScreenshots(self.sessions)
            }
        }
        runScript(DemoData.script)
        #endif
        connection = .demo
        demoTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard let self, !Task.isCancelled, self.connection == .demo else { return }
                if self.flights != nil {
                    #if DEBUG
                    // Frozen, the kanban does not tick at all. A tick that
                    // changed nothing still drew the board again, and applied
                    // what waited for cards in flight in the middle of their
                    // flight: a scripted capture caught its hitch every 4 s.
                    if DemoData.isFrozen { continue }
                    #endif
                    // A tick moves cards as the stream does, and waits as the
                    // stream's frames do: for the cards in flight to land, a
                    // removed card's gap among them, for a rolling reading,
                    // and for what waited for them to be applied first.
                    await self.untilSettled()
                    guard !Task.isCancelled, self.connection == .demo else { return }
                }
                self.applyHeld()
                let ticked = DemoData.tick(self.sessions)
                // An emptied board's tick seeds it again, which is a list.
                if self.sessions.isEmpty { self.noteList(ticked) }
                var incoming = Self.stableOrder(
                    current: self.sessions,
                    incoming: self.flights == nil ? ticked : self.demoPace.paced(self.sessions, to: ticked)
                )
                #if DEBUG
                // What a block said aloud is checked against (`Logger.blocks`).
                for session in incoming where session.status == .blocked
                    && self.sessions.contains(where: { $0.id == session.id && $0.status != .blocked }) {
                    Logger.blocks.info("demo tick blocked \(session.id, privacy: .public)")
                }
                #endif
                // On the kanban, a tick that both moves a card and changes one
                // that stays where it is takes two updates, as what waited for
                // cards in flight does (`HeldFrames.release`): the cards that
                // stay first, and once the board has drawn them, the cards it
                // moves, but for any that something else has changed since.
                // The second is the rest of the same tick, and does not wait
                // for a reading the first set rolling (`untilHeldApply`).
                if self.flights != nil, let staying = Self.staying(self.sessions, to: incoming) {
                    #if DEBUG
                    let stay = zip(self.sessions, staying).filter { $0 != $1 }.map(\.1.id)
                    Logger.kanban.info("tick: \(stay.description, privacy: .public) first, then the cards it moves")
                    #endif
                    self.noteBeats(was: self.sessions, is: staying)
                    self.sessions = staying
                    self.lastActivityAt = Date()
                    await Task.yield()
                    guard !Task.isCancelled, self.connection == .demo else { return }
                    let first = Dictionary(staying.map { ($0.id, $0) }) { first, _ in first }
                    let then = Dictionary(incoming.map { ($0.id, $0) }) { first, _ in first }
                    incoming = self.sessions.map { first[$0.id] == $0 ? then[$0.id] ?? $0 : $0 }
                }
                // Demo replaces the whole array, so the in-place comparison the
                // SSE path relies on never happens here. Without this the beat
                // could not appear in demo mode at all — which is the only
                // place the design can actually be looked at.
                self.noteBeats(was: self.sessions, is: incoming)
                self.sessions = incoming
                self.lastActivityAt = Date()
            }
        }
    }

    /// Until the kanban's cards in flight have landed, and its rolling
    /// readings (`CardFlights.settles`), and nothing waits for them
    /// (`HeldFrames`), or the kanban has gone.
    private func untilSettled() async {
        while let flights, CardFlights.now < flights.settles || !held.isEmpty, !Task.isCancelled {
            let wait = max(flights.settles - CardFlights.now, 0.01)
            try? await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(4))
        }
    }

    /// The demo's tick on the kanban, `old` to `new`, where it both moves a
    /// card and changes one that stays where it is (`Session.keepsPlace`):
    /// `old` with only the cards that stay changed. Nil where it is drawn in
    /// one update, as a board seeded again is.
    nonisolated static func staying(_ old: [Session], to new: [Session]) -> [Session]? {
        guard old.count == new.count else { return nil }
        let next = Dictionary(new.map { ($0.id, $0) }) { first, _ in first }
        var stays = false
        var moves = false
        let staying = old.map { card -> Session in
            guard let after = next[card.id] else {
                moves = true
                return card
            }
            guard after != card else { return card }
            if after.keepsPlace(from: card) {
                stays = true
                return after
            }
            moves = true
            return card
        }
        return stays && moves ? staying : nil
    }

    #if DEBUG
    /// AGSTATUS_DEMO_SCRIPT: plays its steps, each at its own time after the
    /// demo began. A step's changes are one update of the board, and they take
    /// the store's own paths: frames go through `receive` and `remove`, as the
    /// stream's do, and a list through `takeSnapshot`, as a reconnect's does.
    /// Each is made to the cards as a server has them, with everything that
    /// still waits here already taken (`HeldFrames`): a card that waits to
    /// come is there, and one that waits to leave is gone.
    ///
    /// On the kanban, a step's changes come together, and are applied as
    /// what waited for cards in flight is (`HeldFrames.release`): now if no
    /// card is in flight, or once they have landed.
    private func runScript(_ steps: [DemoScript.Step]) {
        guard !steps.isEmpty else { return }
        let start = ContinuousClock.now
        scriptTask = Task { [weak self] in
            for step in steps {
                try? await Task.sleep(until: start + .milliseconds(step.at), tolerance: .zero, clock: .continuous)
                guard let self, !Task.isCancelled, self.connection == .demo else { return }
                Logger.kanban.info("script: \(step.source, privacy: .public)")
                if step.isList {
                    let board = self.held.applied(to: self.sessions)
                    self.takeSnapshot(step.changes.reduce(board) { $1.applied(to: $0) })
                } else if self.flights != nil, step.changes.count > 1 {
                    self.receive(together: step.changes)
                } else {
                    for change in step.changes {
                        let board = self.held.applied(to: self.sessions)
                        if case .remove(let id) = change {
                            self.remove(id)
                        } else if let frame = change.frame(over: board) {
                            self.receive(frame)
                        }
                    }
                }
            }
        }
    }

    /// A step's changes on the kanban, which wait their turn together, each
    /// made to the board with the ones before it taken.
    private func receive(together changes: [DemoScript.Change]) {
        let now = CardFlights.now
        for change in changes {
            let next: HeldFrames.Change
            if case .remove(let id) = change {
                next = .removal(id)
            } else if let frame = change.frame(over: held.applied(to: sessions)) {
                next = .frame(frame)
            } else {
                continue
            }
            held.add(next, at: now)
            traceHeld("\(next.id) waits")
        }
        waitForLanding()
    }
    #endif

    func stopDemo() {
        stopDemoTask()
        guard connection == .demo else { return }
        resetBoardContext()
        sessions = []
        held = HeldFrames()
        standingBlocks = StandingBlocks()
        usage = []
        machines = [:]
        clearFocus()
        beats.removeAll()
        statusSince.removeAll()
        streak = .none
        connection = .idle
        if board != nil {
            connect()
        }
    }

    // MARK: Helpers

    private func cancelStream() {
        streamTask?.cancel()
        streamTask = nil
    }

    private func stopDemoTask() {
        demoTask?.cancel()
        demoTask = nil
        #if DEBUG
        // A demo started again plays its script from the start, once.
        scriptTask?.cancel()
        scriptTask = nil
        #endif
    }

    /// Puts `list` on the board in place of the cards it holds, as everything
    /// but a frame of the stream does, such as a snapshot or fetch.
    /// A block it brings is standing, and is never said aloud
    /// (`StandingBlocks`).
    private func setSessions(_ list: [Session]) {
        standingBlocks.noteList(was: sessions, is: list)
        if !removing.isEmpty {
            removing = removing.filter { _, item in list.contains(where: item.matches) }
        }
        if !removalQueue.isEmpty {
            removalQueue.removeAll { item in !list.contains(where: item.matches) }
        }
        sessions = list
    }

    /// `setSessions`, counted: what a list brings the board up to date with
    /// is drawn at once (`listChanges`).
    private func catchUp(to list: [Session]) {
        noteList(list)
        setSessions(list)
    }

    /// Counts `list`, if it changes any of the kanban's cards
    /// (`listChanges`). Before it replaces the cards.
    private func noteList(_ list: [Session]) {
        if Self.changesCards(from: sessions, to: list) { listChanges += 1 }
    }

    /// Whether `new`, taking the place of `old`, changes the cards at all:
    /// it brings, takes or moves one (`movesCards`), or changes one where it
    /// stands. Its state, which a live pass would roll and mark; its time,
    /// which can wake it from stale and ease its colours back; or only its
    /// words. A list brings none of it as news, and one that changes anything
    /// has the board drawn in its own pass.
    nonisolated static func changesCards(from old: [Session], to new: [Session]) -> Bool {
        old != new
    }

    /// Whether the kanban puts a card somewhere new as `new` takes the place
    /// of `old`: one it keeps has gone to another place, or one has come or
    /// gone.
    nonisolated static func movesCards(from old: [Session], to new: [Session]) -> Bool {
        guard old.count == new.count else { return true }
        let before = Dictionary(old.map { ($0.id, $0) }) { first, _ in first }
        return new.contains { session in
            before[session.id].map { !session.keepsPlace(from: $0) } ?? true
        }
    }

    private nonisolated static func sortedByUpdate(_ sessions: [Session]) -> [Session] {
        sessions.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Arranges `incoming` so sessions already on screen keep their relative
    /// order (with fresh data) and unseen ones join at the top, newest first.
    /// With nothing on screen this is a plain newest-first sort.
    private nonisolated static func stableOrder(current: [Session], incoming: [Session]) -> [Session] {
        let incomingByID = Dictionary(incoming.map { ($0.id, $0) }) { _, last in last }
        let kept = current.compactMap { incomingByID[$0.id] }
        let currentIDs = Set(current.map(\.id))
        let fresh = incoming.filter { !currentIDs.contains($0.id) }
        return sortedByUpdate(fresh) + kept
    }
}

// MARK: - Held frames

/// What the stream says while the kanban's cards are in flight, which waits
/// for them to land (`SessionStore.receive`, `SessionStore.remove`).
///
/// All of it waits: a message, a change of state, a new card, a removal. Any
/// update costs the main thread more than a frame at 120 Hz, 30 to 48 ms in
/// the simulator. Drawn while cards flew, it held the screen for two or
/// three frames, and the cards in the air stood still and then jumped. One
/// that moved cards also sent them off while others were in the air, or
/// turned one round in mid-air. Waiting, a card lands, and then sets off
/// again, and the cards it moves set off together, in turn (`MoveCues`).
///
/// It waits while cards are in flight, and is applied in the order it came
/// when they land, at most `longest` after the first of it began to wait; a
/// card that leaves as another moves waits a second of its own from then.
/// Anything that cannot wait has it applied first: a frame past that second,
/// a list, a fetch. So nothing is lost or put out of order, and
/// once nothing waits, the board is what it would have been had nothing ever
/// waited: `SessionStore.verifyHeldFrames` holds it to that.
///
/// What waited is applied as the kanban can draw it (`release`), which can
/// take an update or two more: the cards it leaves where they are first,
/// then the cards it moves, and a card that leaves once those have landed.
///
/// Times are `CardFlights.now`'s. Off the kanban nothing flies, and what waits
/// waits for a reading that rolls, a card that opens or closes, or a list that
/// slides (`CardFlights.turn`).
struct HeldFrames {
    /// One thing the stream says.
    enum Change {
        case frame(Session)
        case removal(String)

        /// The card it is about.
        var id: String {
            switch self {
            case .frame(let session): session.id
            case .removal(let id): id
            }
        }
    }

    /// The longest anything waits, however many cards set off meanwhile.
    static let longest: TimeInterval = 1

    /// A change, and how far it has got (`release`).
    private struct Waiting {
        let change: Change
        /// What was left of an update split in two, applied as the next one.
        var isRest = false
        /// A removal that has waited for a card that moved to land, and
        /// waits for no other.
        var hasWaited = false
    }

    /// What a card's changes do to its place on the board, all of them
    /// together (`release`).
    private enum Effect {
        case stays, moves, leaves
    }

    private var waiting: [Waiting] = []
    /// When everything here is applied, whatever is still in flight.
    private var due: TimeInterval = 0
    /// Part of what waited has just been applied, and the rest waits for the
    /// board to draw it: for its next update, which may set cards off that
    /// the rest then waits for in turn. What comes meanwhile waits behind it.
    private(set) var awaitsUpdate = false

    var isEmpty: Bool { waiting.isEmpty }

    /// Whether what goes next is what was left of an update split in two
    /// (`release`), which waits for cards in flight and for nothing else
    /// (`SessionStore.untilHeldApply`).
    var restIsNext: Bool { waiting.first?.isRest == true }

    /// The cards the frames here are about, among them any they bring.
    var framed: Set<String> {
        Set(waiting.compactMap { if case .frame(let session) = $0.change { session.id } else { nil } })
    }

    /// Whether something that waits ends the session `id` made at `createdAt`:
    /// its removal, or a frame of another session made since under its ID.
    /// Then the stream has answered a removal the reader asked for
    /// (`SessionStore.confirmRemoval`), whatever the server's reply says.
    func ends(_ id: String, madeAt createdAt: Int64) -> Bool {
        waiting.contains {
            switch $0.change {
            case .frame(let session): session.id == id && session.createdAt != createdAt
            case .removal(let gone): gone == id
            }
        }
    }

    /// Whether `change` waits: while cards are in flight, and while what
    /// waited is applied in more than one update. `landing` is when the last
    /// card in flight lands.
    mutating func holds(_ change: Change, landing: TimeInterval, at now: TimeInterval) -> Bool {
        guard now < landing || awaitsUpdate else { return false }
        if waiting.isEmpty { due = now + Self.longest }
        // Past due, and only moments from being applied: whoever is waiting
        // them out has not woken yet.
        guard now < due else { return false }
        waiting.append(Waiting(change: change))
        return true
    }

    #if DEBUG
    /// `change`, which waits with whatever else waits, however soon that is
    /// applied: the changes a debug script's step makes together, which are
    /// then applied as what waited for a landing is (`release`).
    mutating func add(_ change: Change, at now: TimeInterval) {
        if waiting.isEmpty { due = now + Self.longest }
        waiting.append(Waiting(change: change))
    }

    /// The cards the changes here are about, in the order they came.
    var ids: [String] { waiting.map(\.change.id) }

    /// `board` as it is once everything that waits is applied to it, in the
    /// order it came, as the store applies it: what a script's next change is
    /// made to.
    func applied(to board: [Session]) -> [Session] {
        waiting.reduce(into: board) { cards, item in
            switch item.change {
            case .frame(let session):
                if let index = cards.firstIndex(where: { $0.id == session.id }) {
                    cards[index] = session
                } else {
                    cards.insert(session, at: 0)
                }
            case .removal(let id):
                cards.removeAll { $0.id == id }
            }
        }
    }
    #endif

    /// Everything that waits, in the order it came, and nothing waits from
    /// here on.
    mutating func releaseAll() -> [Change] {
        defer {
            waiting = []
            awaitsUpdate = false
        }
        return waiting.map(\.change)
    }

    /// What of everything that waits is applied now, to `board`, which is
    /// the store's cards; the rest waits on, for the board to draw this
    /// (`awaitsUpdate`). Off the kanban (`splits` false), all of it at once.
    ///
    /// On the kanban one update never both moves a card and changes one that
    /// stays where it is. The cards that stay are drawn at once, and the
    /// cards under one that grew went down only as the moving card cleared,
    /// so the one that grew covered the card under it for a third of a
    /// second. So where it would do both, the frames of the cards that stay
    /// where they are come first, in an update of their own that moves
    /// nothing, and the rest comes in the next one, as one.
    ///
    /// And a card that leaves, in an update that moves another, waits for
    /// that one to land, once. Some 190 and 250 ms after the update the board
    /// lets go of a card that has gone and counts its cards again, two passes
    /// of the main thread of 11 to 21 ms each in the simulator, which came
    /// in the middle of the flight: a pass that long holds the moving card
    /// still for a frame or two, and then it jumps, 40pt in one frame. The
    /// move is the news, so it is not held back for a card that has gone,
    /// which is quiet news; that card fades, and its gap closes, as it would
    /// have alone.
    ///
    /// Each card's changes go together, in the order they came, so the board
    /// is the same as if all of it had been applied at once.
    mutating func release(over board: [Session], at now: TimeInterval, splits: Bool) -> [Change] {
        guard splits else { return releaseAll() }
        // What was left of a split update goes as one, before what came
        // after it.
        let rest = waiting.prefix { $0.isRest }.count
        let batch = rest > 0 ? Array(waiting.prefix(rest)) : waiting
        let later = waiting.dropFirst(batch.count)
        let effects = Self.effects(of: batch.map(\.change), over: board)
        func effect(_ item: Waiting) -> Effect { effects[item.change.id] ?? .moves }
        var applied = batch
        var waits: [Waiting] = []
        if rest == 0, batch.contains(where: { effect($0) == .stays }),
           batch.contains(where: { effect($0) != .stays }) {
            applied = batch.filter { effect($0) == .stays }
            waits = batch.filter { effect($0) != .stays }.map {
                var item = $0
                item.isRest = true
                return item
            }
        } else if batch.contains(where: { effect($0) == .moves }) {
            func leavesLater(_ item: Waiting) -> Bool { effect(item) == .leaves && !item.hasWaited }
            applied = batch.filter { !leavesLater($0) }
            waits = batch.filter(leavesLater).map {
                var item = $0
                item.isRest = false
                item.hasWaited = true
                return item
            }
            // Its second is counted from here: it waits for a flight that
            // has not yet set off.
            if !waits.isEmpty { due = now + Self.longest }
        }
        waiting = waits + later
        awaitsUpdate = !waiting.isEmpty
        return applied.map(\.change)
    }

    /// The board has drawn what was applied: the rest waits as anything else
    /// does, for cards that update set off, if any.
    mutating func drawn() {
        awaitsUpdate = false
    }

    /// What each card's `changes`, all of them in order, do to its place on
    /// `board`. A card that is not on the board, or is made anew after a
    /// removal, comes to a place of its own, which moves the cards around it.
    private static func effects(of changes: [Change], over board: [Session]) -> [String: Effect] {
        let cards = Dictionary(board.map { ($0.id, $0) }) { first, _ in first }
        var effects: [String: Effect] = [:]
        var removed: Set<String> = []
        for change in changes {
            switch change {
            case .frame(let session):
                let stays = !removed.contains(session.id)
                    && cards[session.id].map { session.keepsPlace(from: $0) } == true
                effects[session.id] = stays ? .stays : .moves
            case .removal(let id):
                removed.insert(id)
                effects[id] = .leaves
            }
        }
        return effects
    }

    /// How long until what waits is applied, when the cards land or when it
    /// is due; nil when that is now, or nothing waits.
    func remaining(landing: TimeInterval, at now: TimeInterval) -> TimeInterval? {
        guard !waiting.isEmpty else { return nil }
        let remaining = min(landing, due) - now
        return remaining > 0 ? remaining : nil
    }
}

#if DEBUG
extension Logger {
    /// The steps of AGSTATUS_DEMO_SCRIPT as they are played, and the frames
    /// that waited for the kanban's cards in flight. Debug builds only, and
    /// read as `Logger.blocks` is.
    static let kanban = Logger(subsystem: Bundle.main.bundleIdentifier ?? "AgStatus", category: "kanban")
}
#endif

// MARK: - Checks

#if DEBUG
extension SessionStore {
    /// The beat's arithmetic, checked when demo mode starts in a debug build,
    /// beside the decoders and for their reason: there is no test target, and
    /// "Unseen for 2h" looks the same on a card whether the two hours are true
    /// or not. The cases that make it untrue are gaps — the phone in the
    /// background, a reconnect — and the demo board has none.
    static func verifyBeats() {
        let minute: Int64 = 60_000
        func card(_ status: AgentStatus, _ message: String, at minutes: Int64) -> Session {
            Session(id: "c", name: "c", status: status, message: message, project: "",
                    createdAt: 0, updatedAt: minutes * minute)
        }
        // One card as the store holds it. `meet` is the frame it was first
        // met in; each `frame` is stepped against the one before it, as an
        // upsert is; a `snapshot` replaces the card with no step and takes
        // the beat with it, as the snapshot case does.
        var last = card(.idle, "", at: 0)
        var held: StatusSince?
        var beat: WaitBeat?
        func meet(_ met: Session) {
            last = met
            held = nil
            beat = nil
        }
        func frame(_ next: Session) {
            let step = beatStep(held, was: last, is: next)
            held = step.baseline
            switch step.beat {
            case .keep: break
            case .clear: beat = nil
            case .show(let shown): beat = shown
            }
            last = next
        }
        func snapshot(_ replacement: Session) {
            last = replacement
            beat = nil
        }
        let ask = "Needs approval: verify:hook"

        // A subagent reporting moves `updatedAt` and nothing else, and leaves
        // the wait where it began: blocked at 1, a subagent at 5, approved at
        // 11 is ten minutes, not six.
        meet(card(.coding, "Editing a.ts", at: 0))
        frame(card(.blocked, ask, at: 1))
        frame(card(.blocked, ask, at: 5))
        assert(beat == nil, "no beat while it waits")
        frame(card(.coding, "Editing b.ts", at: 11))
        assert(beat == WaitBeat(from: .blocked, waited: 600), "measured from the block, not the subagent")
        // The beat stands through a frame that changes nothing, and goes at
        // the next one that changes the card.
        frame(card(.coding, "Editing b.ts", at: 12))
        assert(beat == WaitBeat(from: .blocked, waited: 600), "a subagent frame keeps the beat")
        frame(card(.coding, "Editing c.ts", at: 13))
        assert(beat == nil, "a new line clears it")

        // The phone was in the background while the card left `done` and
        // came back to it: seen done at 1; at the desk a prompt, and done
        // again at 118; the phone back at 120 on a snapshot; the next prompt
        // at 121. Three minutes, not two hours: the baseline from 1 is not used.
        meet(card(.coding, "Editing a.ts", at: 0))
        frame(card(.done, "Turn finished", at: 1))
        snapshot(card(.done, "Turn finished", at: 118))
        frame(card(.planning, "Fix the footer", at: 121))
        assert(beat == WaitBeat(from: .done, waited: 180), "a gap is not part of the wait")

        // Nothing reached the card while the stream was down: the snapshot's
        // card is the one the baseline was carried through, and the wait is
        // still exact — 29 minutes, where the snapshot's 4 would say 26.
        meet(card(.coding, "Editing a.ts", at: 0))
        frame(card(.blocked, ask, at: 1))
        frame(card(.blocked, ask, at: 4))
        snapshot(card(.blocked, ask, at: 4))
        frame(card(.coding, "Editing b.ts", at: 30))
        assert(beat == WaitBeat(from: .blocked, waited: 29 * 60), "an empty gap keeps the baseline")

        // Something did reach it — a subagent, still blocked — so the wait is
        // counted from the snapshot's card: too short, never too long.
        meet(card(.coding, "Editing a.ts", at: 0))
        frame(card(.blocked, ask, at: 1))
        snapshot(card(.blocked, ask, at: 20))
        frame(card(.coding, "Editing b.ts", at: 30))
        assert(beat == WaitBeat(from: .blocked, waited: 600), "a changed card under-reports")

        // No beat: under the floor; a move nobody waited on; out of order.
        meet(card(.done, "Turn finished", at: 0))
        frame(card(.coding, "Editing a.ts", at: 1))
        assert(beat == nil, "under the floor")
        meet(card(.coding, "Editing a.ts", at: 0))
        frame(card(.testing, "npm test", at: 20))
        assert(beat == nil, "coding to testing waited on nobody")
        meet(card(.blocked, ask, at: 10))
        frame(card(.coding, "Editing a.ts", at: 5))
        assert(beat == nil, "frames out of order")
    }

    /// The store's paths that can change a card, in miniature: what the frames
    /// that wait are checked against (`verifyHeldFrames`). With a landing of
    /// 0, which is a board where nothing moves, nothing ever waits.
    private struct HeldBoard {
        var cards: [Session] = []
        var held = HeldFrames()
        var landing: TimeInterval = 0
        /// On the kanban, when the reading of a card whose state the last
        /// update changed has all but landed (`CardFlights.turn`).
        var turning: TimeInterval = 0
        var now: TimeInterval = 100
        /// The sessions whose removal is confirmed and not yet answered for
        /// (`SessionStore.removing`), each for as long as it is on the board.
        var removing: [String: Session] = [:]
        /// The kanban: what waited is applied as it can be drawn
        /// (`HeldFrames.release`), and the board sets off the cards an update
        /// moves, for `flight`.
        var splits = false
        /// Each update that applied what waited, in order: the cards before
        /// it and after it, and when it was made.
        var updates: [(before: [Session], after: [Session])] = []
        var times: [TimeInterval] = []

        static let flight: TimeInterval = 0.72

        /// What the stream's frames wait for: `CardFlights.settles`.
        var settles: TimeInterval { max(landing, turning) }

        func card(_ id: String) -> Session? { cards.first { $0.id == id } }

        /// On the kanban, a card whose state an update changes rolls its
        /// reading (`RollingReading`), which what comes next waits for.
        private mutating func rolls(since before: [Session]) {
            guard splits else { return }
            let was = Dictionary(before.map { ($0.id, $0.displayStatus) }) { first, _ in first }
            if cards.contains(where: { card in was[card.id].map { $0 != card.displayStatus } ?? false }) {
                turning = max(turning, now + ReadingMotion.landed)
            }
        }

        private mutating func apply(_ frame: Session) {
            if let index = cards.firstIndex(where: { $0.id == frame.id }) {
                cards[index] = frame
            } else {
                cards.insert(frame, at: 0)
            }
            keepsRemoval()
        }

        private mutating func apply(_ change: HeldFrames.Change) {
            switch change {
            case .frame(let frame): apply(frame)
            case .removal(let id): removeNow(id)
            }
        }

        private mutating func removeNow(_ id: String) {
            cards.removeAll { $0.id == id }
            keepsRemoval()
        }

        mutating func applyHeld() {
            for change in held.releaseAll() { apply(change) }
        }

        /// A debug script's step on the kanban: its changes wait together.
        mutating func together(_ changes: [HeldFrames.Change]) {
            for change in changes { held.add(change, at: now) }
        }

        /// `receive`.
        mutating func frame(_ frame: Session) {
            if held.holds(.frame(frame), landing: settles, at: now) { return }
            applyHeld()
            let before = cards
            apply(frame)
            rolls(since: before)
        }

        /// `remove`.
        mutating func remove(_ id: String) {
            if held.holds(.removal(id), landing: settles, at: now) { return }
            applyHeld()
            removeNow(id)
        }

        /// `takeSnapshot`.
        mutating func snapshot(_ list: [Session]) {
            applyHeld()
            cards = list
            keepsRemoval()
        }

        /// The start of `refresh`: what the fetch knows of, and when it began.
        func fetch(at start: Int64) -> (known: Set<String>, start: Int64) {
            (SessionStore.known(cards, held), start)
        }

        /// The end of `refresh`, with what was `fetched`.
        mutating func refresh(_ fetched: [Session], _ fetch: (known: Set<String>, start: Int64)) {
            applyHeld()
            cards = SessionStore.merged(fetched, into: cards, known: fetch.known, since: fetch.start)
            keepsRemoval()
        }

        /// `confirmRemoval`, until the server answers: the card stays.
        mutating func askRemoval(_ id: String) {
            if removing[id] == nil { removing[id] = card(id) }
        }

        /// The server's answer. Where the stream has ended the session first,
        /// on the board or among what waits, there is nothing left to do.
        mutating func answerRemoval(_ id: String, refused: Bool) {
            guard let asked = removing[id], !held.ends(id, madeAt: asked.createdAt) else { return }
            if refused { removing[id] = nil } else { remove(id) }
        }

        /// What is asked about a session goes with it: with its card, or as
        /// another session takes its ID.
        private mutating func keepsRemoval() {
            removing = removing.filter { card($0.key)?.createdAt == $0.value.createdAt }
        }

        /// Time passing, and `waitForLanding` waking when it is due, to apply
        /// what waits in as many updates as it takes. The board draws each
        /// one at once.
        mutating func pass(_ seconds: TimeInterval) {
            let then = now + seconds
            while !held.isEmpty {
                if held.awaitsUpdate {
                    held.drawn()
                    continue
                }
                // `untilHeldApply`: the rest of a split update waits for
                // cards in flight alone.
                let wait = held.remaining(landing: held.restIsNext ? landing : settles, at: now) ?? 0
                guard now + wait <= then else { break }
                now += wait
                let before = cards
                for change in held.release(over: cards, at: now, splits: splits) { apply(change) }
                updates.append((before, cards))
                times.append(now)
                if splits && SessionStore.movesCards(from: before, to: cards) {
                    landing = max(landing, now + Self.flight)
                }
                rolls(since: before)
            }
            now = then
        }

        /// Whether an update both moves a card and changes one that stays
        /// where it is, which the kanban never draws (`HeldFrames.release`).
        static func mixes(_ update: (before: [Session], after: [Session])) -> Bool {
            guard SessionStore.movesCards(from: update.before, to: update.after) else { return false }
            let was = Dictionary(update.before.map { ($0.id, $0) }) { first, _ in first }
            return update.after.contains { card in
                was[card.id].map { $0 != card && card.keepsPlace(from: $0) } ?? false
            }
        }
    }

    /// What waits for cards in flight (`HeldFrames`): all of it, for how long,
    /// and that nothing is lost or put out of order.
    static func verifyHeldFrames() {
        var clock: Int64 = 0
        func card(_ id: String, _ status: AgentStatus = .coding, _ message: String = "") -> Session {
            clock += 1
            return Session(id: id, name: id, status: status, message: message, project: "api",
                           createdAt: 0, updatedAt: clock)
        }
        func said(_ board: HeldBoard, _ id: String = "a") -> String? { board.card(id)?.message }
        // Two cards at rest, and cards set off for 0.6 s.
        func inFlight() -> HeldBoard {
            var board = HeldBoard()
            board.cards = [card("a", .coding, "0"), card("b", .blocked, "0")]
            board.landing = board.now + 0.6
            return board
        }

        // A message waits until they land, and then each card is as its latest
        // frame left it.
        var board = inFlight()
        board.frame(card("a", .coding, "1"))
        board.pass(0.3)
        board.frame(card("a", .coding, "2"))
        board.frame(card("b", .blocked, "1"))
        board.pass(0.29)
        assert(said(board) == "0" && said(board, "b") == "0", "waiting")
        board.pass(0.02)
        assert(said(board) == "2" && said(board, "b") == "1" && board.held.isEmpty, "landed: the latest of each")
        board.frame(card("a", .coding, "3"))
        assert(said(board) == "3", "at rest nothing waits")

        // A change of state waits too, a block, an answer, a finish and a new
        // phase alike, and comes after what came before it.
        for status in [AgentStatus.blocked, .done, .idle, .testing, .planning] {
            board = inFlight()
            board.frame(card("a", .coding, "1"))
            board.frame(card("b", .blocked, "1"))
            board.frame(card("a", status, "2"))
            assert(board.card("a")?.status == .coding && said(board) == "0", "\(status) waits")
            board.pass(1)
            assert(board.card("a")?.status == status && said(board) == "2" && said(board, "b") == "1",
                   "and is applied as they land, after what came before it")
        }
        // So does a new card, and a card that leaves.
        board = inFlight()
        board.frame(card("n", .blocked, "new"))
        board.remove("b")
        assert(board.card("n") == nil && board.card("b") != nil, "both wait")
        board.pass(1)
        assert(said(board, "n") == "new" && board.card("b") == nil && board.held.isEmpty, "and come as they land")

        // A card that goes, for good or for now, takes its frames with it.
        board = inFlight()
        board.frame(card("a", .coding, "1"))
        board.remove("a")
        board.pass(1)
        assert(board.card("a") == nil, "removed, and not brought back")
        board = inFlight()
        board.frame(card("a", .coding, "1"))
        board.remove("a")
        board.frame(card("a", .coding, "new"))
        assert(said(board) == "0", "all of it waits")
        board.pass(1)
        assert(said(board) == "new" && board.cards.first?.id == "a", "and it comes back new, with nothing older after it")
        // A removal the server has confirmed waits as the stream's own does,
        // after what came before it. One it refuses leaves the card as it is.
        for refused in [false, true] {
            board = inFlight()
            board.askRemoval("a")
            board.frame(card("a", .coding, "1"))
            board.answerRemoval("a", refused: refused)
            assert(said(board) == "0", "until they land the card stays")
            board.pass(1)
            assert(said(board) == (refused ? "1" : nil) && board.removing.isEmpty,
                   "and then goes, or has its say")
            // The stream has ended the session first, and made another under
            // its ID: whatever the server answers, that one stays.
            board = inFlight()
            board.askRemoval("a")
            board.remove("a")
            var anew = card("a", .coding, "new")
            anew.createdAt = clock
            board.frame(anew)
            board.answerRemoval("a", refused: refused)
            board.pass(1)
            assert(said(board) == "new" && board.removing.isEmpty, "nobody asked about the new one")
        }

        // A list is newer than anything that waits. A fetch is too, but for
        // a card that has reported since: that report is kept.
        board = inFlight()
        board.frame(card("a", .coding, "1"))
        board.snapshot([card("a", .done, "list")])
        assert(said(board) == "list", "a snapshot, at once")
        board.pass(1)
        assert(said(board) == "list", "with nothing to undo it")
        board = inFlight()
        let fetch = board.fetch(at: clock)
        let fetched = [card("a", .coding, "fetched"), card("b", .blocked, "fetched")]
        board.frame(card("a", .coding, "1"))
        board.refresh(fetched, fetch)
        assert(said(board) == "1" && said(board, "b") == "fetched", "a fetch, with the later report kept")
        // A fetch knows of a card that waits to come, as of the board's own: one
        // that comes and goes while it is out is not brought back by it.
        board = inFlight()
        board.frame(card("y", .coding, "new"))
        let started = board.fetch(at: clock)
        let answer = board.held.applied(to: board.cards)
        board.remove("y")
        board.pass(1)
        board.refresh(answer, started)
        assert(board.card("y") == nil && board.cards.map(\.id) == ["a", "b"], "came and went during a fetch")

        // A script's next change is made to the board with everything that
        // waits applied: a card that waits to come is there to be changed,
        // and one that waits to leave is gone.
        board = inFlight()
        board.frame(card("n", .coding, "new"))
        board.remove("b")
        board.frame(card("a", .testing, "1"))
        let made = board.held.applied(to: board.cards)
        var landed = board
        landed.applyHeld()
        assert(made == landed.cards && made.map(\.id) == ["n", "a"], "what a script is made to")
        assert(DemoScript.Change.say(id: "n", message: "2").frame(over: made)?.message == "2",
               "a card that waits to come can be changed")

        // On the kanban, what waited is applied as it can be drawn: the cards
        // that stay where they are first, in an update that moves nothing,
        // and the rest in the next, each card's frames together and in the
        // order they came. No update both moves a card and changes one that
        // stays.
        func kanban(_ changes: (inout HeldBoard) -> Void) -> HeldBoard {
            var board = inFlight()
            board.splits = true
            changes(&board)
            board.pass(2)
            assert(!board.updates.contains(where: HeldBoard.mixes) && board.held.isEmpty, "drawn as it can be")
            return board
        }
        func changed(_ update: (before: [Session], after: [Session])) -> [String] {
            let was = Dictionary(update.before.map { ($0.id, $0) }) { first, _ in first }
            let left = update.before.filter { card in !update.after.contains { $0.id == card.id } }
            return (update.after.filter { was[$0.id] != $0 } + left).map(\.id).sorted()
        }
        board = kanban {
            $0.frame(card("b", .coding, "1"))
            $0.frame(card("a", .coding, "1"))
        }
        assert(board.updates.map(changed) == [["a"], ["b"]], "the card that stays first, then the one that moves")
        assert(said(board) == "1" && said(board, "b") == "1" && board.card("b")?.status == .coding, "as they last were")
        board = kanban {
            $0.frame(card("a", .coding, "1"))
            $0.frame(card("b", .coding, "1"))
            $0.frame(card("a", .blocked, "2"))
        }
        assert(board.updates.map(changed) == [["a", "b"]] && board.card("a")?.status == .blocked && said(board) == "2",
               "a card that moves takes all its frames with it, in order")
        board = kanban {
            $0.frame(card("b", .coding, "1"))
            $0.frame(card("b", .blocked, "2"))
            $0.frame(card("a", .coding, "1"))
        }
        assert(board.updates.map(changed) == [["a", "b"]], "one that comes back to where it was stays")
        board = kanban {
            $0.frame(card("n", .coding, "new"))
            $0.remove("b")
            $0.frame(card("a", .testing, "1"))
        }
        assert(board.updates.map(changed) == [["a"], ["n"], ["b"]], "a card that comes, or goes, moves the others")
        board = kanban {
            $0.frame(card("a", .testing, "1"))
            $0.frame(card("b", .blocked, "1"))
        }
        assert(board.updates.count == 1, "nothing moves: one update")
        // A card that leaves, in an update that moves another, waits for that
        // one to land, once, and then goes on its own. With nothing to wait
        // for, it goes at once.
        board = kanban {
            $0.frame(card("a", .done, "1"))
            $0.remove("b")
        }
        assert(board.updates.map(changed) == [["a"], ["b"]]
               && abs(board.times[1] - board.times[0] - HeldBoard.flight) < 1e-9,
               "the move first, and the card that leaves once it has landed")
        board = inFlight()
        board.splits = true
        board.frame(card("a", .done, "1"))
        board.remove("b")
        board.pass(0.7)
        board.frame(card("c", .blocked, "new"))
        board.pass(2)
        assert(board.updates.map(changed) == [["a"], ["b", "c"]] && board.held.isEmpty,
               "once: it goes with the next card that moves")
        board = kanban {
            $0.remove("b")
            $0.frame(card("a", .testing, "1"))
        }
        assert(board.updates.map(changed) == [["a"], ["b"]] && board.times[0] == board.times[1], "nothing to wait for")
        // A reading the first half sets rolling holds the rest of its own
        // update for nothing: that goes as the roll sets off. What comes
        // after waits for the roll, as it would for a flight.
        board = kanban {
            $0.frame(card("b", .coding, "1"))
            $0.frame(card("a", .testing, "1"))
        }
        assert(board.updates.map(changed) == [["a"], ["b"]] && board.times[0] == board.times[1],
               "the rest of an update goes with it, whatever its first half rolls")
        board = HeldBoard()
        board.splits = true
        board.cards = [card("a", .coding, "0")]
        board.frame(card("a", .testing, "1"))
        board.frame(card("a", .testing, "2"))
        assert(said(board) == "1", "a rolling reading holds what comes")
        board.pass(ReadingMotion.landed - 0.01)
        assert(said(board) == "1", "until it has all but landed")
        board.pass(0.02)
        assert(said(board) == "2", "and no longer")
        board = inFlight()
        board.frame(card("b", .coding, "1"))
        board.frame(card("a", .coding, "1"))
        board.pass(1)
        assert(board.updates.map(changed) == [["a", "b"]], "off the kanban, all of it at once")
        // A debug script's step on the kanban, with nothing in flight.
        board = HeldBoard()
        board.splits = true
        board.cards = [card("a", .coding, "0"), card("b", .blocked, "0")]
        board.together([.frame(card("b", .coding, "1")), .frame(card("a", .coding, "1"))])
        board.pass(0)
        assert(board.updates.map(changed) == [["a"], ["b"]] && board.held.isEmpty, "a script's step, at once, in two")
        // The demo's tick on the kanban, likewise.
        let ticking = [card("a", .coding, "0"), card("b", .blocked, "0"), card("c", .done, "0")]
        let says = card("a", .coding, "1")
        let answered = card("b", .coding, "0")
        assert(staying(ticking, to: [says, answered, ticking[2]]) == [says, ticking[1], ticking[2]], "a tick in two")
        assert(staying(ticking, to: [says, ticking[1], ticking[2]]) == nil
               && staying(ticking, to: [ticking[0], answered, ticking[2]]) == nil
               && staying([], to: ticking) == nil, "and in one, where it can be")

        // Cards setting off again and again hold nothing for over a second,
        // and from then on a frame waits out a second of its own.
        board = inFlight()
        board.frame(card("a", .coding, "1"))
        for step in 1...9 {
            board.pass(0.1)
            board.landing = board.now + 0.6
            board.frame(card("a", .coding, "\(step + 1)"))
        }
        assert(said(board) == "0", "0.9 s")
        board.pass(0.2)
        assert(said(board) == "10", "applied after 1 s, with cards still in flight")
        board.landing = board.now + 5
        board.frame(card("a", .coding, "11"))
        board.pass(0.9)
        assert(said(board) == "10", "another second")
        board.pass(0.2)
        assert(said(board) == "11", "and no more")
        // Due, with nobody yet woken to apply them: the next is not held on
        // to, and comes after the one that was.
        board = inFlight()
        board.landing = board.now + 5
        board.frame(card("a", .coding, "1"))
        board.now += 1
        board.frame(card("a", .coding, "2"))
        assert(said(board) == "2" && board.held.isEmpty, "past due")

        // Nothing in flight and nothing rolling: nothing waits.
        board = inFlight()
        board.landing = 0
        board.frame(card("a", .coding, "1"))
        assert(said(board) == "1" && board.held.isEmpty, "nothing to wait for, no waiting")
        assert(board.held.remaining(landing: 0, at: 0) == nil, "and nothing to wait out")

        // And any run of frames, removals, lists, answers and flights, in
        // any order, leaves the board as it would have been had nothing ever
        // waited. Until it has landed, what waits is all it is behind by.
        var seed: UInt64 = 0x9E37_79B9
        func roll(_ count: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(count))
        }
        let statuses: [AgentStatus] = [.coding, .coding, .coding, .testing, .blocked, .done]
        for run in 0..<60 {
            var plain = HeldBoard()
            var kanban = HeldBoard()
            kanban.splits = true
            // What the server holds, and what a fetch that began earlier
            // brings of it. A session it removed and is posted to again is
            // made anew.
            var server = ["a", "b", "c"].map { card($0) }
            var fetched = server
            var fetches = (plain: plain.fetch(at: clock), kanban: kanban.fetch(at: clock))
            var born: [String: Int64] = [:]
            func both(_ change: (inout HeldBoard) -> Void) {
                change(&plain)
                change(&kanban)
            }
            both { $0.snapshot(server) }
            for step in 0..<40 {
                let id = ["a", "b", "c", "d"][roll(4)]
                switch roll(12) {
                case 0...4:
                    // Most frames repeat the card's state, as most do.
                    let held = server.first { $0.id == id }
                    var frame = card(id, roll(3) > 0 ? held?.status ?? .coding : statuses[roll(statuses.count)],
                                     "\(step)")
                    frame.createdAt = held?.createdAt ?? born[id] ?? 0
                    server.removeAll { $0.id == id }
                    server.append(frame)
                    both { $0.frame(frame) }
                case 5:
                    server.removeAll { $0.id == id }
                    born[id] = clock
                    both { $0.remove(id) }
                case 6:
                    both { $0.snapshot(server) }
                case 7:
                    if roll(2) == 0 {
                        fetched = server
                        fetches = (plain: plain.fetch(at: clock), kanban: kanban.fetch(at: clock))
                    } else {
                        plain.refresh(fetched, fetches.plain)
                        kanban.refresh(fetched, fetches.kanban)
                    }
                case 8:
                    // The reader asks about a card they can see.
                    if let seen = kanban.card(id), plain.card(id)?.createdAt == seen.createdAt {
                        both { $0.askRemoval(id) }
                    }
                case 9:
                    // A yes is from a server that no longer holds it, whether
                    // or not the stream has said so yet.
                    let refused = roll(2) == 0
                    if !refused && plain.removing[id] != nil {
                        server.removeAll { $0.id == id }
                        born[id] = clock
                    }
                    both { $0.answerRemoval(id, refused: refused) }
                case 10:
                    kanban.landing = max(kanban.landing, kanban.now + 0.6)
                default:
                    let seconds = Double(roll(8)) / 10
                    both { $0.pass(seconds) }
                }
                var caughtUp = kanban
                caughtUp.applyHeld()
                assert(caughtUp.cards == plain.cards, "run \(run), step \(step): only what waits is behind")
                if kanban.held.isEmpty {
                    assert(kanban.cards == plain.cards, "run \(run), step \(step): nothing waits, nothing is behind")
                }
            }
            both { $0.pass(2) }
            assert(kanban.cards == plain.cards, "run \(run): landed, and nothing lost")
            assert(!kanban.updates.contains(where: HeldBoard.mixes), "run \(run): drawn as it can be")
        }
    }
}
#endif
