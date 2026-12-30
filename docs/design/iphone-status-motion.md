# Status changes on the iPhone and the iPad's stacked board

Status: **built, for the iOS release after 1.8.0.** The phone's card: the list
every iPhone draws, and an iPad in Split View; and the iPad's stacked board, at
the accessibility sizes where the kanban does not fit. The web's card and
Android's have their own ([Status changes on the web
board](web-status-motion.md), [on the Android board](android-status-motion.md)).
The server is unchanged.

It was made on 1.7.0's card and brought to 1.8.0's on 2026-12-29. There only a
blocked card is tinted, and a blocked card says all of what it waits for and
closes with its action, so it is about twice as tall as the same card in any
other state. Changed in one frame, that threw the rest of the list down by the
difference: so the card opens into that form and closes out of it. The figures
under [Measured](#measured) are of 1.7.0's card.

The kanban marks every change of state with motion ([Status changes in
place](ipad-kanban.md#status-changes-in-place)). The phone's card changed its
word in one frame, and its colours did not move at all. It now takes the
kanban's own reading and mark, and one thing the kanban never needs: off the
kanban no card is carried, since a frame replaces a card where it stands and
sections never sort by state, so a change the kanban would carry to another
column is marked in full ink where the card stands, except a change into
BLOCKED, which is left to the needs-you bar.

## What the reader sees

The terms are the kanban's:

- **Roll**: the glyph and word rise one line in a window one line tall, over
  0.40 s on the card's glide. Never two words in one place.
- **Ease**: into BLOCKED and out of it, the surface and the 1pt edge go to the
  new colours over the same 0.40 s. Between any other two states they are the
  same neutral ones.
- **Open** and **close**: into BLOCKED and out of it, the card's lower edge goes
  from the one height to the other over the same 0.40 s and on the same curve,
  and what stands under it goes with it. Its words are laid out once, where they
  will stand, and are uncovered or covered: they never move, cross-fade or wrap
  again on the way. Its name is drawn from the size it had to the one it has,
  never past the room it has, and its reading goes from the line it stood on to
  the one it stands on (`Unfolding`).
- **Phase**: a change within one of the kanban's columns (planning, coding,
  testing and working; done and idle). **Turn**: a change between them, which
  is exactly what the kanban carries (`Lane`).
- **Live**: the kanban's rule (`MoveGate`), with the width and the text size
  added, which the board's shape leaves out off the kanban.

| Change | What it does |
|---|---|
| A phase (planning to coding, done to idle) | Rolls, and the edge rises to its new ink at 55% (70% under Increase Contrast), once the reading has all but landed. At most one such mark a card every 2 s. Nothing else moves. The change of state never changes the card's height, but for the note below; a message that takes a second line does, at once, as it always did. |
| Into BLOCKED, from anything | Rolls to BLOCKED, eases to red and opens, with **no mark**: the needs-you bar is the alarm, and comes or beats as it always did. A mark due or showing goes in 0.12 s, in the ink it came in. Above the default text size PLANNING, the widest word, would roll out over the name, so there BLOCKED is drawn at once, and the card opens as ever. |
| Out of BLOCKED, or into DONE or IDLE, or a new prompt into work | Rolls, and the edge takes the kanban's landing mark, full ink, where the card stands. Out of BLOCKED it eases and closes as well. |
| A turn soon after a mark | The turn's mark plays anyway, rising from whatever shows to full ink and never dipping, so a finish is never less than the phase change before it. |
| Several changes on one card | Each rolls, carrying on to the newest; a change within 0.30 s of a roll's start waits for it (0.40 s where the card opens or closes), at most 1 s. |
| A card arriving or leaving, live | The list slides, as before, and a card changed in the same update is never cross-faded from its old words to its new: it rolls and marks. A section's count and every card's age change in one frame. The next change waits for the slide. |
| The note of how long a card waited ("Waited 2m") | Comes with the change of state that ends the wait and goes with the card's next change, a new line included, drawn at once where it will stand, as all the card's words are. A card that opens or closes in that change does so over it. |
| A list (reconnect, pull to refresh), a launch, a return to the app, a rotation, a new text size | Drawn at once: no slide, no roll, no mark; a roll in progress ends there. |
| A List row that changed while scrolled off the screen | Comes back at rest in its new state. The next change in view rolls and marks. |
| Going stale, waking | As on the kanban: going stale is drawn, and a stale reading never rolls. |
| Reduce Motion | Nothing rolls, eases, opens or slides. A phase's mark is there at once for 1.6 s, a turn's for 2.7 s; going BLOCKED has none. |
| A card with no machine | The kanban's rule for where a word fits: at the default size an outgoing word wider than the new one's rail and the 12pt gap beside it (work or BLOCKED into DONE or IDLE) changes at once, still marked. One that fits rolls, standing out on the leading side, whole. |
| At the accessibility sizes, on a phone | The reading rolls on the card's own top line. |

Since 1.8.0 the needs-you bar takes the streak's place. It rises over the streak
and sinks from over it, so the board's foot is never empty while it comes or
goes (`BoardFootRow`).

At rest the card is as it was, but for one thing: the word alone gives the
badge its line on every card, as on the kanban, so TESTING, whose glyph is
taller than its word, no longer moves the name and Focus: by 0.5pt at the
default size and 2pt at AX5 on the SE (at AX3, IDLE, BLOCKED and DONE moved
them by 0.17pt too). VoiceOver hears nothing new: the badge and the mark are
hidden from it, only a new block is announced, and the streak is not offered
while the bar stands over it.

## The numbers

| | Phone, stacked board | Kanban (unchanged) |
|---|---|---|
| Roll | 0.40 s, frame-clocked, at most 25 ms a frame | the same |
| Roll sets off | a turn of the main actor after the pass that asks for it | in that pass |
| Colours, height, the name's size and the reading's line, into and out of BLOCKED | 0.40 s | the same, in the first half of the flight |
| Phase mark | opacity [0, 0, p, p, 0] at [0, 0.18, 0.30, 0.45, 1.05] s, p = 0.55 (0.70 under Increase Contrast); never within 2 s of the last rise, nor while one shows | the same |
| Turn mark | [s, s, 1, 0] at [0, 0.18, 0.28, 1.08] s, s what shows (0 at rest); full ink under Increase Contrast too; plays whatever the 2 s rule says, and starts it again | the landing mark: 0.74 s after the card sets off, 0.10 up, 0.80 down |
| Reduce Motion | phase [0.55, 0.55, 0] at [0, 1.6, 2.0] s; turn [1, 1, 0] at [0, 2.7, 3.0] s | the same in place |
| Into BLOCKED | none; a mark due or showing [s, 0] over 0.12 s | the red landing mark |
| What waits | the stream's frames, for a roll's start and 0.30 s, 0.40 s for a card that opens or closes, its word rolled or drawn, and 0.5 s for the list's slide; at most 1 s | the same, and for cards in flight |
| Slide | `.snappy`, in a pass that moves | the kanban's own |

## Why it differs from the kanban

- **A turn is marked where the card stands.** On the kanban the bigger news
  moves more: a finish flies to Done and is marked as it lands. Off it nothing
  flies, so the landing mark is played in place instead, at the same strength
  and in the same shape, and the order holds: a phase change is the smaller
  mark, a finish or a new prompt the full one, and BLOCKED the bar. It rises
  from whatever shows, since dipping first would read as two marks, and the 2 s
  rule that keeps a burst of phase changes to one glint never swallows it.
- **No red.** The phone's needs-you bar shows whenever anything is blocked, so
  a red edge as it rises or beats would say the alarm twice. A mark showing as
  a card goes BLOCKED goes in its own ink, and the edge never takes blocked's.
- **The roll is set off a turn later.** In a List row a roll set off in the
  pass that drew its strip was taken to its end within a frame about half the
  time; a turn later it runs its 0.40 s. The kanban's columns never showed it.
- **Rows that were away are drawn.** A List keeps some rows it does not update
  while they are off the screen, and hands them the change as they come back;
  played then, it would be news nobody saw happen. A row draws everything from
  when it goes until a turn after it is back (`drawsWhileAway`).
- **A card is never cross-faded.** Whatever slides the list in an update, a
  card the update also changes is drawn with no animation but its own roll, ease
  and opening, and a section's count is drawn; on the stacked board each card and each
  label slide as one piece.
- **The hold has no second half.** Frames wait for a rolling reading as on the
  kanban, but nothing is in flight, so an update is never split and the demo
  keeps its own pace.
- **The hold is for the slide too.** A List gives no row a new height while it
  slides. A card that was blocked an eighth of a second after another arrived
  opened in its old row, over its neighbours, and then the rows jumped 75pt to
  where they belonged. The commonest case is a new session whose first prompt
  follows at once. The other way round, a card that opens or closes is waited
  for to the end: what was left of it at 0.30 s, the rows made up in a step of 2
  to 4pt as the slide came to rest.
- **A card's note is handed to it with its session.** A List tells a row that
  the store has changed before it hands the row its new session. A row that
  read the note from the store itself was laid out once with the new note and
  its old state, and opened or closed from a line too low: 18pt in one frame,
  each time a card that had waited two minutes was answered.

## Measured

On 1.7.0's card, in the 6.9-inch simulator (iOS 26.5) at 60 Hz, -O with DEBUG
on, from the update: the Debug log, and films of a frozen demo driven by a
script, every frame of each change looked at. On 1.8.0's card the films were
made again, of every kind of change, on a 6.3-inch simulator.

| | measured |
|---|---|
| A roll | of 714 changes on the List that roll (700 on one row, 0.8 s apart, in 18 runs), 713 set off 4 to 28 ms after the update planned the edge and landed 403 to 467 ms after they set off |
| A cut | the other one ended in the frame after it set off: its word was drawn at once, still marked; never two words in one place |
| A phase's mark | seen over the edge from 0.22 to 0.24 s after the update, at 0.53 of its ink at 0.29 to 0.30 s (on film, where full ink reads 0.98 to 0.99); one rise |
| A turn's mark | seen from 0.19 to 0.21 s, at 0.98 to 0.99 of its ink at 0.26 to 0.28 s, the same whether the reading rolled or was drawn |
| Into BLOCKED | no rise: the edge goes from its ink to blocked's in about 0.3 s, never brighter on the way |
| A card with no machine | PLANNING to DONE drawn in the update's first frame, and marked; DONE to PLANNING, and PLANNING to CODING or TESTING, roll, PLANNING whole on the leading side |
| At AX5 | the top line rolls in its window, glyphs whole, and the name's rows are the same in CODING, PLANNING, TESTING, DONE and IDLE |

## How it is checked

- **The Debug tables** (`KanbanReading.verify`, `Lane.verify`, run as a Debug
  build starts the demo): the mark for every ordered pair of states, drawn,
  rolled, under Reduce Motion and Increase Contrast, and a burst frame by frame
  at 120 Hz; full ink off the kanban exactly where the kanban carries a card,
  but into BLOCKED; the window at every text size on 2x and 3x screens; the rail
  with a machine to accessibility2, and without one at the default size; and
  the gate off the kanban (`verifyCardCut`).
- **Logs and films**, from a frozen demo driven by a script of changes: a Debug
  build logs each edge's plan (`edge a to b rolled: mark(...)`) and each strip's
  roll and landing off the kanban; films at 60 Hz are looked at frame by frame.

## Open

- A card with no machine keeps the kanban's rule (see the table). The other way
  holds its rail as wide as its widest reading, so every change rolls, at up to
  29pt (DONE) or 36pt (IDLE) less room for the name at rest. It is best decided
  with the kanban's own open item on the 13-inch rail.
- The App Store demo keeps its own pace on the phone: in a prototype, about 12
  changes a minute on a 6.9-inch screen, 3 of them full-ink turns. The kanban's
  slower pace would need the demo to pace on the board's readings.
- If the phone twinkles in real use: a phase that rolled could go unmarked
  there alone. `ReadingMotion.markPeak` would move the kanban too.
- Once in 714 changes the List ended a row's roll in one frame (Measured). Its
  cause was not caught in 560 changes traced for it; the change is still marked,
  and never shows two words.
- A list that lands within 0.4 s of a block or an answer draws the card at its
  height at once, but in a colour past its own for the rest of the 0.4 s: what
  is left of the running ease is added to the colour it is given.
- Checked on iOS 26.5 only. The app runs from iOS 17, and the List's timing
  behind the deferral, the row gate and the wait for its slide has not been
  seen on 17 or 18.
