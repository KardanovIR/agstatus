package com.kardanov.agstatus

import android.app.Application
import android.os.SystemClock
import androidx.annotation.VisibleForTesting
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.UUID
import kotlin.math.min

/**
 * App state: the adopted board, the live session list (newest first when it
 * first fills; after that rows keep their position as events arrive and new
 * sessions join at the top), each card's subtask row slots, the SSE
 * connection lifecycle with backoff, Focus presence and commands, and demo
 * mode. Mirrors the iOS SessionStore.
 */
class SessionStore(app: Application) : AndroidViewModel(app) {

    enum class Connection { IDLE, CONNECTING, LIVE, RECONNECTING, BOARD_GONE, DEMO }

    // MARK: State

    private val _sessions = MutableStateFlow<List<Session>>(emptyList())
    val sessions: StateFlow<List<Session>> = _sessions.asStateFlow()

    /**
     * Which subagents hold each card's row slots, by session id. Here and not
     * in the card because LazyColumn drops a card's `remember`ed state as soon
     * as it scrolls off screen, and a row must not lose its slot to a scroll.
     * Kept in step with [sessions] by [setSessions].
     */
    private val _subtaskSlots = MutableStateFlow<Map<String, SubtaskLedger>>(emptyMap())
    val subtaskSlots: StateFlow<Map<String, SubtaskLedger>> = _subtaskSlots.asStateFlow()

    /**
     * What the board draws next, with the subagent rows, the Focus statuses
     * and the machines' presence that go with it, and whether every change
     * since the frame before it is news the reader saw arrive. The board
     * applies it on its frame clock (ui.BoardMotions).
     */
    private val _frame = MutableStateFlow(
        BoardFrame(emptyList(), emptyMap(), emptyMap(), emptyMap(), serial = 0L, quietThrough = 0L),
    )
    internal val frame: StateFlow<BoardFrame> = _frame.asStateFlow()

    private val _usage = MutableStateFlow<List<UsageInfo>>(emptyList())
    val usage: StateFlow<List<UsageInfo>> = _usage.asStateFlow()

    private val _connection = MutableStateFlow(Connection.IDLE)
    val connection: StateFlow<Connection> = _connection.asStateFlow()

    private val _board = MutableStateFlow<Board?>(null)
    val board: StateFlow<Board?> = _board.asStateFlow()

    /**
     * Wall clock of the last real board activity (a session update or removal;
     * demo ticks count too). Drives the keep-awake idle countdown — reconnect
     * snapshots and usage trickle deliberately don't reset it. Mirrors iOS.
     */
    private val _lastActivityAt = MutableStateFlow(System.currentTimeMillis())
    val lastActivityAt: StateFlow<Long> = _lastActivityAt.asStateFlow()

    private val _keepAwake = MutableStateFlow(false)
    val keepAwake: StateFlow<Boolean> = _keepAwake.asStateFlow()

    /** Minutes of board silence before the screen may sleep again; 0 = never. */
    private val _keepAwakeIdleMinutes = MutableStateFlow(DEFAULT_IDLE_MINUTES)
    val keepAwakeIdleMinutes: StateFlow<Int> = _keepAwakeIdleMinutes.asStateFlow()

    val isDemo: Boolean get() = _connection.value == Connection.DEMO

    /**
     * Focus listeners by machine id — the `machines` frame after every
     * snapshot re-seeds it, single `machine` frames keep it current. An entry
     * that went offline stays, so the card can say since when.
     */
    private val _machines = MutableStateFlow<Map<String, MachinePresence>>(emptyMap())
    val machines: StateFlow<Map<String, MachinePresence>> = _machines.asStateFlow()

    /** The latest Focus command each card is showing, by session id. */
    private val _focus = MutableStateFlow<Map<String, FocusStatus>>(emptyMap())
    val focus: StateFlow<Map<String, FocusStatus>> = _focus.asStateFlow()

    /** Per session, the timer its status waits on: the ack watchdog, or a success's fade. */
    private val focusTimers = HashMap<String, Job>()

    /**
     * What the app says aloud when sessions become blocked while it is
     * watching, "Fix the login redirect, in acme-api, needs you" or "2
     * sessions need you" ([BlockSpeech]), for the app to hand to TalkBack
     * while it is in front, on whichever screen shows (ui/SpokenAlarm).
     * Not kept: a sentence nobody is there to hear is not news later.
     */
    private val _spoken = MutableSharedFlow<String>(extraBufferCapacity = 8)
    val spoken: SharedFlow<String> = _spoken.asSharedFlow()
    private val blockSpeech = BlockSpeech()

    /**
     * Each time the needs-you bar beats: when the blocked count has risen
     * while the bar shows, it comes in from the bottom edge again, once, with
     * the new count already in it ([BarBeat]), as the bar draws it
     * (ui/NeedsYouBar). It hears what [spoken] hears, over the same half
     * second. Not kept: a beat is only ever called for a board in front of
     * the reader, and one nobody saw is not news later.
     */
    private val _beats = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    val beats: SharedFlow<Unit> = _beats.asSharedFlow()
    private val barBeat = BarBeat()

    /**
     * Whether the board's screen is resumed: the app resumed, and no other
     * screen over the board. The board keeps it current (ui/BoardScreen).
     */
    internal var boardResumed = false

    /** Whether the pairing sheet is over the board (MainActivity). */
    internal var sheetOverBoard = false

    /**
     * Whether the board is in front of the reader, where the bar's beat can
     * be seen: its screen resumed, with no sheet over it, and the board not
     * gone. Read as it is when a half second starts and again when it ends.
     */
    private val boardInFront: Boolean
        get() = boardResumed && !sheetOverBoard && _connection.value != Connection.BOARD_GONE

    /**
     * The card the needs-you bar last brought into view, by session id: a
     * press sets it ([bring]), and the bar walks on from it. None until the
     * first press, and none again once the bar leaves, that is once nothing
     * is blocked, which [setSessions] watches whatever screen is showing. It
     * was the board's own state, cleared only while the board was composed:
     * a walk that ended under History, Settings or Usage came back walking
     * on from its old card, "Next" where it should have started over with
     * "Show". Here it outlives turning the phone, as the store does, and not
     * the process, as iOS's does not.
     */
    private val _brought = MutableStateFlow<String?>(null)
    val brought: StateFlow<String?> = _brought.asStateFlow()

    private val sse = SseClient()
    private var streamJob: Job? = null
    private var demoJob: Job? = null
    private var cachedPairCode: CachedPairCode? = null

    private data class CachedPairCode(val code: PairCode, val fetchedAtMillis: Long)

    // MARK: Lifecycle

    init {
        val prefs = app.getSharedPreferences(DISPLAY_PREFS, Application.MODE_PRIVATE)
        _keepAwake.value = prefs.getBoolean(KEY_KEEP_AWAKE, false)
        _keepAwakeIdleMinutes.value = prefs.getInt(KEY_IDLE_MINUTES, DEFAULT_IDLE_MINUTES)

        _board.value = BoardStorage.load(app)
        if (_board.value != null) connect()
    }

    fun setKeepAwake(enabled: Boolean) {
        _keepAwake.value = enabled
        displayPrefs().edit().putBoolean(KEY_KEEP_AWAKE, enabled).apply()
    }

    fun setKeepAwakeIdleMinutes(minutes: Int) {
        _keepAwakeIdleMinutes.value = minutes
        displayPrefs().edit().putInt(KEY_IDLE_MINUTES, minutes).apply()
    }

    private fun displayPrefs() =
        getApplication<Application>().getSharedPreferences(DISPLAY_PREFS, Application.MODE_PRIVATE)

    /** Saves the board and starts streaming. Stops demo mode if active. */
    fun adopt(board: Board) {
        stopDemoJob()
        _board.value = board
        BoardStorage.save(getApplication<Application>(), board)
        setSessions(emptyList())
        _usage.value = emptyList()
        clearFocus()
        cachedPairCode = null
        connect()
    }

    /** Forgets the board on this device only; the server is untouched. */
    fun disconnectBoard() {
        stopDemoJob()
        cancelStream()
        _board.value = null
        BoardStorage.clear(getApplication<Application>())
        setSessions(emptyList())
        _usage.value = emptyList()
        clearFocus()
        cachedPairCode = null
        _connection.value = Connection.IDLE
    }

    /**
     * Deletes the board on the server, then disconnects locally.
     * A board that is already gone counts as success.
     */
    suspend fun deleteBoardEverywhere() {
        val current = _board.value
        if (current == null) {
            disconnectBoard()
            return
        }
        try {
            AgStatusApi.deleteBoard(current)
        } catch (error: ApiException) {
            if (error.kind != ApiException.Kind.BOARD_NOT_FOUND) throw error
        }
        disconnectBoard()
    }

    // MARK: Streaming

    /**
     * Starts (or restarts) the SSE job. Reconnects with exponential backoff,
     * 1s doubling to 30s, reset after a successful snapshot. A 404 sets
     * BOARD_GONE and stops until adopt()/connect().
     */
    fun connect() {
        val current = _board.value ?: return
        stopDemoJob()
        cancelStream()
        _connection.value = Connection.CONNECTING
        _lastActivityAt.value = System.currentTimeMillis()
        streamJob = viewModelScope.launch { runStream(current) }
    }

    /**
     * Cancels the stream job. A command still waiting for its ack loses its
     * watchdog here: the activity is going to the background, and on return
     * the snapshot asks the server how it ended — so a stale timer can't
     * declare "asleep" over an answer already waiting there. The status
     * itself stays pending. Should the reconnect fail instead, runStream
     * puts the deadline back.
     */
    fun disconnect() {
        cancelStream()
        for ((sessionId, status) in _focus.value) {
            if (status.awaitsAck) focusTimers.remove(sessionId)?.cancel()
        }
        when (_connection.value) {
            Connection.CONNECTING, Connection.LIVE, Connection.RECONNECTING ->
                _connection.value = Connection.IDLE
            Connection.IDLE, Connection.BOARD_GONE, Connection.DEMO -> Unit
        }
    }

    private suspend fun runStream(board: Board) = coroutineScope {
        var backoffMillis = INITIAL_BACKOFF_MILLIS

        while (isActive) {
            try {
                sse.events(board).collect { event ->
                    when (event) {
                        is SseEvent.Snapshot -> {
                            setSessions(stableOrder(_sessions.value, event.sessions))
                            _connection.value = Connection.LIVE
                            backoffMillis = INITIAL_BACKOFF_MILLIS
                            // A card that left while we were away takes its
                            // command status with it; one still waiting asks
                            // the server for the ack it may have missed.
                            val present = event.sessions.mapTo(HashSet()) { it.id }
                            for (id in _focus.value.keys.toList()) {
                                if (id !in present) setFocus(id, null, live = false)
                            }
                            if (_focus.value.values.any { it.awaitsAck }) {
                                launch { resolvePendingCommands(board) }
                            }
                        }
                        is SseEvent.Upsert -> {
                            val current = _sessions.value
                            val index = current.indexOfFirst { it.id == event.session.id }
                            setSessions(
                                if (index >= 0) {
                                    current.toMutableList().also { it[index] = event.session }
                                } else {
                                    listOf(event.session) + current
                                },
                                live = true,
                            )
                            _lastActivityAt.value = System.currentTimeMillis()
                        }
                        is SseEvent.Remove -> {
                            setSessions(_sessions.value.filter { it.id != event.id }, live = true)
                            setFocus(event.id, null)
                            _lastActivityAt.value = System.currentTimeMillis()
                        }
                        is SseEvent.Usage -> _usage.value = event.usage
                        is SseEvent.Machines, is SseEvent.Machine -> showPresence(event)
                        is SseEvent.CommandAck -> handleAck(event.ack)
                    }
                }
                // Stream ended cleanly (server closed) — fall through to retry.
            } catch (cancellation: CancellationException) {
                throw cancellation
            } catch (error: ApiException) {
                if (error.kind == ApiException.Kind.BOARD_NOT_FOUND) {
                    _connection.value = Connection.BOARD_GONE
                    return@coroutineScope
                }
            } catch (_: Exception) {
                // Transient failure — fall through to retry.
            }

            if (!isActive) return@coroutineScope
            // disconnect() dropped the ack watchdogs, and only a snapshot's
            // reconcile would bring them back — with the reconnect failing
            // there is none, so keep each pending card on its own deadline.
            // A snapshot's reconcile still wins if it arrives first.
            for ((sessionId, status) in _focus.value) {
                if (status.awaitsAck) keepAckWindow(sessionId, status)
            }
            _connection.value = Connection.RECONNECTING
            delay(backoffMillis)
            backoffMillis = min(backoffMillis * 2, MAX_BACKOFF_MILLIS)
        }
    }

    // MARK: Data

    /**
     * Fetches the session list and merges it in, never resurrecting local
     * sessions that are newer than what the server returned, nor sessions
     * removed while the fetch was in flight.
     */
    suspend fun refresh() {
        if (isDemo) return
        val current = _board.value ?: return
        val fetchStart = System.currentTimeMillis()
        val idsAtFetchStart = _sessions.value.mapTo(HashSet()) { it.id }

        val fetched = try {
            AgStatusApi.sessions(current)
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (error: Exception) {
            if (error is ApiException && error.kind == ApiException.Kind.BOARD_NOT_FOUND) {
                cancelStream()
                _connection.value = Connection.BOARD_GONE
            }
            return // transient — keep what we have
        }

        // Usage and presence are best-effort side fetches — a failure changes nothing.
        try {
            _usage.value = AgStatusApi.usage(current)
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (_: Exception) {
        }
        try {
            showMachines(AgStatusApi.machines(current).associateBy { it.id }, live = false)
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (_: Exception) {
        }

        // A fetched session we knew at fetch start but no longer hold was
        // removed mid-fetch (dismissed here, elsewhere, or swept) — the fetch
        // predates that removal, so re-adding it would resurrect a ghost.
        val currentIds = _sessions.value.mapTo(HashSet()) { it.id }
        val merged = LinkedHashMap<String, Session>()
        for (session in fetched) {
            if (session.id in idsAtFetchStart && session.id !in currentIds) continue
            merged[session.id] = session
        }
        for (local in _sessions.value) {
            val remote = merged[local.id]
            if (remote != null) {
                if (local.updatedAt > remote.updatedAt) {
                    merged[local.id] = local // SSE beat the fetch
                }
            } else if (local.updatedAt > fetchStart) {
                merged[local.id] = local // arrived via SSE mid-fetch
            }
        }
        setSessions(stableOrder(_sessions.value, merged.values.toList()))
    }

    /**
     * Optimistically removes the session, then deletes it on the server.
     * On failure the session returns to its old spot and the list refreshes.
     */
    suspend fun dismiss(session: Session) {
        // A dismissal is news the reader made: the cards below close the gap
        // as a stream's removal does. Putting the card back is not (below).
        if (isDemo) {
            setSessions(_sessions.value.filter { it.id != session.id }, live = true)
            return
        }
        val current = _board.value ?: return

        // Anchor the restore spot to the row below rather than a numeric
        // index, which SSE events arriving during the DELETE would shift.
        val index = _sessions.value.indexOfFirst { it.id == session.id }
        val successorId = if (index >= 0) _sessions.value.getOrNull(index + 1)?.id else null
        setSessions(_sessions.value.filter { it.id != session.id }, live = true)
        try {
            AgStatusApi.deleteSession(current, session.id)
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (error: Exception) {
            if (error is ApiException && error.kind == ApiException.Kind.BOARD_NOT_FOUND) {
                cancelStream()
                _connection.value = Connection.BOARD_GONE
                return
            }
            if (_sessions.value.none { it.id == session.id }) {
                val list = _sessions.value.toMutableList()
                val below = successorId?.let { id -> list.indexOfFirst { it.id == id } } ?: -1
                val at = when {
                    below >= 0 -> below
                    index >= 0 && successorId == null -> list.size // was the bottom row
                    else -> index.coerceIn(0, list.size)
                }
                list.add(at, session)
                setSessions(list)
            }
            refresh()
        }
    }

    /**
     * Returns a pairing code, reusing the last unexpired one so reopening the
     * sheet doesn't burn through the server's 3-outstanding-codes cap.
     * `forceNew` mints a fresh code (e.g. after pairing a first machine).
     */
    suspend fun pairCode(forceNew: Boolean = false): PairCode {
        val current = _board.value ?: throw ApiException(
            0,
            ApiException.Kind.LEGACY_SERVER,
            "This server doesn't support pairing codes.",
        )
        if (!forceNew) {
            val cached = cachedPairCode
            if (cached != null) {
                val elapsed = (System.currentTimeMillis() - cached.fetchedAtMillis) / 1000
                val remaining = cached.code.expiresInSeconds - elapsed
                if (remaining > 60) {
                    return PairCode(cached.code.code, remaining.toInt())
                }
            }
        }
        val fresh = AgStatusApi.createPairCode(current)
        cachedPairCode = CachedPairCode(fresh, System.currentTimeMillis())
        return fresh
    }

    /**
     * Recorded limit history and per-project tokens behind the usage detail
     * screen. Demo mode synthesises it offline; a server too old to serve the
     * endpoint — or any transient failure — degrades to an empty screen.
     */
    suspend fun usageHistory(days: Int = UsageDetail.DEFAULT_DAYS): UsageHistory {
        if (isDemo) return DemoData.usageHistory(days)
        val current = _board.value ?: return UsageHistory(days = days)
        return try {
            AgStatusApi.usageHistory(current, days)
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (_: Exception) {
            UsageHistory(days = days)
        }
    }

    /** A session's timeline, newest first. Failures read as an empty history. */
    suspend fun history(sessionId: String): List<HistoryEvent> {
        if (isDemo) {
            val session = _sessions.value.firstOrNull { it.id == sessionId } ?: return emptyList()
            return DemoData.history(session)
        }
        val current = _board.value ?: return emptyList()
        return try {
            AgStatusApi.history(current, sessionId)
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (_: Exception) {
            emptyList()
        }
    }

    // MARK: The needs-you bar

    /** The bar brought [sessionId] into view: its next press walks on from there. */
    fun bring(sessionId: String) {
        _brought.value = sessionId
    }

    // MARK: Focus

    /**
     * Sends a Focus command for [sessionId] — the explicit control on a card,
     * never its tap. The status goes "Sending…" → "Sent…" → the ack's copy;
     * a re-tap replaces the status, so only the newest command is honoured.
     * No ack within [ACK_TIMEOUT_MILLIS] reads as "is it asleep?".
     */
    fun sendCommand(sessionId: String, type: CommandType) {
        val session = _sessions.value.firstOrNull { it.id == sessionId } ?: return
        val host = session.host ?: return
        val name = FocusCopy.machineLabel(host, _machines.value)
        val status = FocusStatus(
            commandId = UUID.randomUUID().toString(),
            type = type,
            machineName = name,
            appName = host.app.displayName,
            startedAt = System.currentTimeMillis(),
        )
        setFocus(sessionId, status)
        armWatchdog(sessionId, status, ACK_TIMEOUT_MILLIS)

        if (isDemo) {
            viewModelScope.launch { demoAck(sessionId, status, host) }
            return
        }
        val current = _board.value
        if (current == null) {
            showResult(sessionId, status.commandId, FocusStatus.Phase.FAIL, FocusCopy.sendFailed(0))
            return
        }
        viewModelScope.launch {
            val receipt = try {
                AgStatusApi.sendCommand(current, CommandRequest(status.commandId, type.wire, sessionId))
            } catch (cancellation: CancellationException) {
                throw cancellation
            } catch (error: Exception) {
                // No status means the transport failed, so the POST may have
                // created the command and only its answer been lost.
                val httpStatus = (error as? ApiException)?.status ?: 0
                showResult(
                    sessionId, status.commandId, FocusStatus.Phase.FAIL,
                    FocusCopy.sendFailed(httpStatus), provisional = httpStatus == 0,
                )
                return@launch
            }
            markSent(sessionId, status.commandId, receipt.delivered)
        }
    }

    /** The demo's listener: answers a beat later, always successfully. */
    private suspend fun demoAck(sessionId: String, status: FocusStatus, host: SessionHost) {
        delay(DEMO_SEND_MILLIS)
        markSent(sessionId, status.commandId, delivered = true)
        delay(DEMO_ACK_MILLIS)
        val result = if (status.type == CommandType.RESUME) CommandResult.RESUMED else CommandResult.FOCUSED
        handleAck(
            CommandAck(
                id = status.commandId,
                sessionId = sessionId,
                machineId = host.machine.id,
                type = status.type.wire,
                result = result.wire,
                reach = CommandReach.TAB.wire,
            ),
        )
    }

    /** The POST was accepted; say whether anyone is there to receive it. */
    private fun markSent(sessionId: String, commandId: String, delivered: Boolean) {
        val current = _focus.value[sessionId] ?: return
        // A newer tap, or an ack that beat the response, already took over.
        if (current.commandId != commandId || current.done) return
        showFocus(_focus.value + (sessionId to current.copy(text = FocusCopy.sent(current.machineName, delivered))))
    }

    private fun handleAck(ack: CommandAck) {
        val current = _focus.value[ack.sessionId] ?: return
        // Only the command this card is waiting on: an older one that a re-tap
        // superseded, or a stray ack, has nothing to say to the viewer.
        if (current.commandId != ack.id || (current.done && !current.provisional)) return
        val outcome = FocusCopy.outcome(current, ack)
        showResult(ack.sessionId, ack.id, outcome.phase, outcome.text, outcome.offersResume)
    }

    /**
     * A final outcome for [commandId], if the card is still waiting on it.
     * Successes fade after [STATUS_CLEAR_MILLIS]; failures stay until the
     * next tap.
     */
    private fun showResult(
        sessionId: String,
        commandId: String,
        phase: FocusStatus.Phase,
        text: String,
        offersResume: Boolean = false,
        provisional: Boolean = false,
    ) {
        val current = _focus.value[sessionId] ?: return
        // A guess may be overwritten by the answer that arrives late; an answer
        // is final.
        if (current.commandId != commandId || (current.done && !current.provisional)) return
        focusTimers.remove(sessionId)?.cancel()
        val shown = current.copy(
            phase = phase, text = text, offersResume = offersResume, provisional = provisional,
        )
        showFocus(_focus.value + (sessionId to shown))
        if (phase == FocusStatus.Phase.OK) {
            focusTimers[sessionId] = viewModelScope.launch {
                delay(STATUS_CLEAR_MILLIS)
                if (_focus.value[sessionId] == shown) setFocus(sessionId, null)
            }
        }
    }

    /**
     * The activity drops the stream while backgrounded (MainActivity.onStop),
     * so an ack can land while nobody is listening — and disconnect() took
     * the watchdog with it. After the reconnect's snapshot, ask the server
     * how each command still shown as pending ended: done or expired reads
     * as its ack; one the server no longer knows (swept, or restarted) is
     * asleep; anything else keeps what is left of the window since the tap.
     */
    private suspend fun resolvePendingCommands(board: Board) {
        for ((sessionId, status) in _focus.value) {
            if (!status.awaitsAck) continue
            val state = try {
                AgStatusApi.command(board, status.commandId)
            } catch (cancellation: CancellationException) {
                throw cancellation
            } catch (_: Exception) {
                keepAckWindow(sessionId, status) // transient — the deadline has the last word
                continue
            }
            when {
                state == null -> showResult(
                    sessionId,
                    status.commandId,
                    FocusStatus.Phase.FAIL,
                    FocusCopy.noAnswer(status.machineName),
                )
                state.isFinished -> handleAck(state.asAck().copy(sessionId = sessionId))
                else -> keepAckWindow(sessionId, status)
            }
        }
    }

    /** Whether [commandId] is still the command the card is waiting on. */
    private fun isCurrent(sessionId: String, commandId: String): Boolean {
        val current = _focus.value[sessionId] ?: return false
        return current.commandId == commandId && !current.done
    }

    /** No ack within [afterMillis] → "is it asleep?". Replaces any watchdog already running. */
    private fun armWatchdog(sessionId: String, status: FocusStatus, afterMillis: Long) {
        focusTimers.remove(sessionId)?.cancel()
        focusTimers[sessionId] = viewModelScope.launch {
            delay(afterMillis)
            showResult(
                sessionId, status.commandId, FocusStatus.Phase.FAIL,
                FocusCopy.noAnswer(status.machineName), provisional = true,
            )
        }
    }

    /**
     * Re-arms the watchdog for what is left of the [ACK_TIMEOUT_MILLIS]
     * window since the tap — or, with nothing left, declares the machine
     * asleep. A card that has moved on (a re-tap, an ack) is left alone.
     */
    private fun keepAckWindow(sessionId: String, status: FocusStatus) {
        if (!isCurrent(sessionId, status.commandId)) return
        val remaining = status.ackWindowLeft(System.currentTimeMillis(), ACK_TIMEOUT_MILLIS)
        if (remaining <= 0) {
            showResult(
                sessionId, status.commandId, FocusStatus.Phase.FAIL,
                FocusCopy.noAnswer(status.machineName), provisional = true,
            )
        } else {
            armWatchdog(sessionId, status, remaining)
        }
    }

    private fun setFocus(sessionId: String, status: FocusStatus?, live: Boolean = true) {
        focusTimers.remove(sessionId)?.cancel()
        showFocus(if (status == null) _focus.value - sessionId else _focus.value + (sessionId to status), live)
    }

    /**
     * Every card's Focus status, shown, and handed to the board with its
     * frame: a press, its answer and its clearing are news the reader sees
     * arrive, as a dismissal is, so the cards below a status line that comes
     * or goes slide as they always have. One that changes while the board is
     * not in front, or with a snapshot, is drawn with the rest.
     */
    private fun showFocus(statuses: Map<String, FocusStatus>, live: Boolean = true) {
        _focus.value = statuses
        publishFrame(live)
    }

    /**
     * A presence frame from the stream. One machine coming or going is news,
     * and the cards below a line that says it is offline slide as they always
     * have; the list the stream sends whole after each snapshot is drawn.
     */
    private fun showPresence(event: SseEvent) {
        when (event) {
            is SseEvent.Machines -> showMachines(event.machines.associateBy { it.id }, live = false)
            is SseEvent.Machine -> {
                val incoming = event.machine
                showMachines(
                    _machines.value + (incoming.id to incoming.mergedOver(_machines.value[incoming.id])),
                    live = true,
                )
            }
            else -> Unit
        }
    }

    /** The machines' presence, shown, and handed to the board with its frame. */
    private fun showMachines(machines: Map<String, MachinePresence>, live: Boolean) {
        _machines.value = machines
        publishFrame(live)
    }

    /** Leaving a board (or demo) forgets its machines and every card's status. */
    private fun clearFocus() {
        focusTimers.values.forEach { it.cancel() }
        focusTimers.clear()
        _focus.value = emptyMap()
        showMachines(emptyMap(), live = false)
    }

    // MARK: Demo mode

    /**
     * Board-less fake mode driven by DemoData on a ~4s tick.
     *
     * [agedMinutes] and [frozen] are the debug screenshot hook's (MainActivity):
     * every working session as if it last reported that long ago — past ten
     * minutes, a stale card — and a board that holds still, without which the
     * first tick brings a session back to life.
     */
    fun startDemo(agedMinutes: Int = 0, frozen: Boolean = false) {
        cancelStream()
        stopDemoJob()
        clearFocus()
        setSessions(sortedByUpdate(DemoData.aged(DemoData.initialSessions(), agedMinutes)))
        _usage.value = DemoData.usage()
        showMachines(DemoData.machines().associateBy { it.id }, live = false)
        _connection.value = Connection.DEMO
        if (frozen) return
        demoJob = viewModelScope.launch {
            while (isActive) {
                delay(DEMO_TICK_MILLIS)
                if (_connection.value != Connection.DEMO) return@launch
                setSessions(stableOrder(_sessions.value, DemoData.tick(_sessions.value)), live = true)
                _lastActivityAt.value = System.currentTimeMillis()
            }
        }
    }

    /**
     * The demo sessions [ids] become blocked [afterMillis] from now, as a
     * session frame would make them, so the spoken alarm can be heard on a
     * demo that otherwise holds still: MainActivity's debug-only
     * agstatus_demo_block. Several in one frame are said together.
     */
    fun blockDemoLater(ids: Set<String>, afterMillis: Long) {
        if (ids.isEmpty()) return
        viewModelScope.launch {
            delay(afterMillis)
            if (!isDemo) return@launch
            val now = System.currentTimeMillis()
            setSessions(
                _sessions.value.map { session ->
                    if (session.id !in ids) return@map session
                    session.copy(status = AgentStatus.BLOCKED, message = "Needs permission approval", updatedAt = now)
                },
                live = true,
            )
        }
    }

    fun stopDemo() {
        stopDemoJob()
        if (_connection.value != Connection.DEMO) return
        setSessions(emptyList())
        _usage.value = emptyList()
        clearFocus()
        _connection.value = Connection.IDLE
        if (_board.value != null) connect()
    }

    // MARK: Helpers

    /**
     * The one way the session list changes, so each card's subtask slots
     * move with it: resolved from the slots the card held a moment ago,
     * dropped with its subtask block or with the card. Leaving a board or the
     * demo empties the list, and so clears every card's slots.
     *
     * [live] is news as it happens, a session frame or a demo tick, and only
     * then can a block be said aloud ([spoken]); a snapshot, a refresh or the
     * demo's first board only shows what already stands.
     *
     * With nothing blocked the needs-you bar has left, and lets go of the
     * card it brought ([brought]), so the next block starts its walk over.
     *
     * The half second that gathers news for the voice gathers it for the
     * bar's beat too ([beats]), with the board in front of the reader or not
     * as it is when the first block lands and as it is when the half second
     * ends, and animations on or off as they are then. Both keep time by a
     * monotonic clock since boot, which a change of the date or the time zone
     * cannot move ([clock]).
     */
    private fun setSessions(sessions: List<Session>, live: Boolean = false) {
        _sessions.value = sessions
        _subtaskSlots.value = SubtaskSlots.resolve(_subtaskSlots.value, sessions)
        publishFrame(live)
        if (_brought.value != null && sessions.none { it.isBlocked }) _brought.value = null
        val now = clock()
        barBeat.note(sessions, now)
        if (blockSpeech.observe(sessions, live, now)) {
            barBeat.gather(inFront = boardInFront)
            viewModelScope.launch {
                delay(BlockSpeech.GATHER_MILLIS)
                val sentence = blockSpeech.say(_sessions.value, clock())
                val verdict = barBeat.end(
                    answered = sentence == null,
                    inFront = boardInFront,
                    moves = !animationsOff(getApplication()),
                )
                if (verdict == BarBeat.Verdict.BEATS) _beats.tryEmit(Unit)
                sentence?.let { _spoken.tryEmit(it) }
            }
        }
    }

    /**
     * Hands the board its next frame ([frame]): the sessions, their subagent
     * rows, the Focus statuses and the machines' presence as they stand. A frame that is not [live],
     * or comes while the board is not in front, makes every frame up to it
     * drawn, whatever StateFlow folds into one. A write that changes nothing
     * is no frame: a refresh that finds the board as it was must not make the
     * next stream frame a drawn one.
     */
    private fun publishFrame(live: Boolean) {
        val last = _frame.value
        val sessions = _sessions.value
        val slots = _subtaskSlots.value
        val focus = _focus.value
        val machines = _machines.value
        if (sessions == last.sessions && slots == last.subtaskSlots && focus == last.focus &&
            machines == last.machines
        ) {
            return
        }
        val serial = last.serial + 1
        _frame.value = BoardFrame(
            sessions = sessions,
            subtaskSlots = slots,
            focus = focus,
            machines = machines,
            serial = serial,
            quietThrough = if (live && boardInFront) last.quietThrough else serial,
        )
    }

    /**
     * The voice's and the beat's clock: time since boot, deep sleep included,
     * which setting the date or the time zone cannot move. The wall clock
     * jumps when either is set, and a minute could then never end, or a count
     * stand at once.
     */
    private fun clock(): Long = SystemClock.elapsedRealtime()

    private fun cancelStream() {
        streamJob?.cancel()
        streamJob = null
    }

    /**
     * Tests only: the board a live stream would leave, [sessions] and, where
     * given, [usage], through the one way the list changes ([setSessions]).
     * [live] makes it a session frame's news, which a block can be said for.
     * A demo stays a demo; anything else reads as connected.
     */
    @VisibleForTesting
    internal fun showForTest(sessions: List<Session>, usage: List<UsageInfo>? = null, live: Boolean = false) {
        if (usage != null) _usage.value = usage
        if (_connection.value != Connection.DEMO) _connection.value = Connection.LIVE
        setSessions(sessions, live)
    }

    /** Tests only: a presence frame, as the stream hands it over ([showPresence]). */
    @VisibleForTesting
    internal fun presenceForTest(event: SseEvent) = showPresence(event)

    private fun stopDemoJob() {
        demoJob?.cancel()
        demoJob = null
    }

    internal companion object {
        private const val INITIAL_BACKOFF_MILLIS = 1_000L
        private const val MAX_BACKOFF_MILLIS = 30_000L
        private const val DEMO_TICK_MILLIS = 4_000L
        private const val DEMO_SEND_MILLIS = 350L
        private const val DEMO_ACK_MILLIS = 900L

        /** No ack by then → "is it asleep?" (the server's own TTL is 2 min). */
        private const val ACK_TIMEOUT_MILLIS = 15_000L

        /** How long a success stays on the card; failures stay until the next tap. */
        private const val STATUS_CLEAR_MILLIS = 8_000L
        private const val DISPLAY_PREFS = "agstatus_display"
        private const val KEY_KEEP_AWAKE = "keep_awake"
        private const val KEY_IDLE_MINUTES = "keep_awake_idle_minutes"
        private const val DEFAULT_IDLE_MINUTES = 10

        fun sortedByUpdate(sessions: List<Session>): List<Session> =
            sessions.sortedByDescending { it.updatedAt }

        /**
         * Arranges [incoming] so sessions already on screen keep their relative
         * order (with fresh data) and unseen ones join at the top, newest
         * first. With nothing on screen this is a plain newest-first sort.
         */
        fun stableOrder(current: List<Session>, incoming: List<Session>): List<Session> {
            val incomingById = incoming.associateBy { it.id }
            val kept = current.mapNotNull { incomingById[it.id] }
            val currentIds = current.mapTo(HashSet()) { it.id }
            val fresh = incoming.filter { it.id !in currentIds }
            return sortedByUpdate(fresh) + kept
        }
    }
}

/**
 * A frame of the board: [sessions], their [subtaskSlots], the cards' [focus]
 * statuses and the [machines]' presence, numbered. Every frame up to [quietThrough] was not live:
 * a snapshot, a refresh, a card put back, or anything that came while the
 * board was not in front.
 */
@androidx.compose.runtime.Immutable
internal data class BoardFrame(
    val sessions: List<Session>,
    val subtaskSlots: Map<String, SubtaskLedger>,
    val focus: Map<String, FocusStatus>,
    val machines: Map<String, MachinePresence>,
    val serial: Long,
    val quietThrough: Long,
) {
    /**
     * Whether everything between the frame numbered [shown] and this one is
     * news the reader saw arrive. Exact however many frames StateFlow folded
     * into this one: a single quiet frame among them makes it false.
     */
    fun isNewsSince(shown: Long): Boolean = quietThrough <= shown
}
