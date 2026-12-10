# Status changes on the Android board

Status: **on `claude/android-status-motion`**, cut from master after the web's
change of state went live, so that it can go out on its own. The Android
board's card, its list and the needs-you bar. The server, iOS, the web, the
landing page and the docs page are unchanged.

The iPad's kanban marks every change of state with motion (`claude/ipad-kanban`,
`docs/design/ipad-kanban.md`), the iPhone's card takes the same reading and mark
where it stands (`claude/iphone-status-motion`,
`docs/design/iphone-status-motion.md`), and the web's card does too
(`web-status-motion.md`). Android's card switched its colours and its word in
one frame; the list slid its cards on 1.6.5's springs for every change of
layout, a reconnect's snapshot and a turn of the phone included; and the bar
expanded for whatever brought a block. It now takes the iPhone's and the web's
reading and mark, and moves only for news the reader sees arrive.

One rule keeps it sturdy: the card is always composed in the state it is in,
and every motion is drawn from the old look to that by a holder above the list
(`ui/BoardMotions.kt`), on the board's own frame clock, from a timeline that is
a pure function of time (`ui/CardMotion.kt`). A motion lost, cancelled or never
started is a change drawn in one frame, never a word cut or two words at rest.
The store hands the board numbered frames (`BoardFrame` in `SessionStore.kt`),
each saying whether it is news.

## What the reader sees

- **Roll.** The reading (glyph and word) rises one line in a window one reading
  tall and as wide as the widest reading in it. It takes 0.40 s on the glide
  u³(35 − 105u + 126u² − 70u³ + 15u⁴), starts from rest and never overshoots.
  The newest comes up from below. Never a cross-fade, never a height change.
- **Ease.** The card's surface and 1 dp edge go from the colours they show to
  the new state's own, over 0.40 s on the glide.
- **Phase mark.** The edge in the new ink at 55% (70% under more contrast). It
  waits 0.18 s, rises 0.12 s, holds 0.15 s and falls 0.60 s. At most one per
  card in 2 s, and none while one shows: a phase that would break this is a
  **glint**, which only re-inks the mark due or showing.
- **Turn mark.** The edge in full ink. It waits 0.18 s, rises 0.10 s from
  whatever shows (never dipping) and falls 0.80 s. It restarts the 2 s clock.
- **Lanes.** Work is planning, coding, testing and working. Finished is done and
  idle. Blocked is its own lane. A phase is a change within a lane; a turn is a
  change between lanes.
- **Live.** A frame is news when every change since the last frame the board
  drew came from the stream (an upsert or a removal), a demo tick or a
  dismissal, while the board is in front: its screen resumed, no pairing sheet
  over it, and the board not gone. A card's Focus status and a machine coming
  or going on the stream travel in the same frames, live by the same rule.
- **Drawn.** Everything else: launch, a connect or reconnect snapshot, pull to
  refresh, a card put back after a refused dismiss, anything that comes while
  the board is not in front, and the board coming back from a session, usage or
  settings screen. A drawn frame starts nothing: no roll, ease or mark, the
  cards placed where they now stand, the bar placed or gone.

| Case | What the reader sees |
|---|---|
| Phase | The change's frame shows the new message with the old reading and colours. From the next frame the reading rolls, the colours ease and the phase mark plays. At rest by 1.05 s. The card's height never changes. |
| Into BLOCKED, from anything | Roll and ease to blocked's red. **No mark, ever.** A mark due or showing goes in 0.12 s, in its own ink. The bar arrives with the change, by its 220 ms expand, and beats as before. |
| Out of BLOCKED, a finish, a new prompt | Roll, ease and a turn mark in the new state's ink. The bar leaves, or its count drops, as before. |
| A turn soon after another mark | The turn mark plays anyway, rising from what shows, its ink eased from the one that shows to the new over 0.40 s. |
| Message, time, machine or subagents only | Nothing on the card moves. Motion in flight carries on through it. |
| A Focus status line or an offline line comes or goes | The card grows or shrinks by that line, and the cards below slide on 1.6.5's springs, as before, when it happens with the board in front. Otherwise they are placed. |
| Burst on one card | The message is always the latest. Each roll sets off at max(now, the last roll's start + 300 ms); at most one waits, and a newer change takes its place. A change within 60 ms of a roll's start takes that roll's place, and a change back undoes it. 0/150/300 ms is two rolls, at rest by 700 ms, the middle word never whole. Never more than four lines in the strip; a change lands at most 640 ms after its frame. |
| Two cards in one frame | Both start in that frame, each on its own times. The one into BLOCKED is unmarked; the other is marked. |
| A card out of view when it changes | Drawn: no roll, ease or mark, so it is at rest when it is scrolled into view. A card scrolled away mid-motion and back shows the motion where its times have it, never from the start. A block out of view reaches the reader through the bar. |
| Arriving and leaving | A new card starts at rest; it fades in on 1.6.5's spring for news, and is placed otherwise. A leaving card's motion ends; it fades out for news (a stream removal or a swipe), and goes at once otherwise. |
| A card that changes project | It moves to its new section as before, and its reading still rolls. |
| Going stale | Drawn. |
| Heard from again after stale | One line throughout: a stale reading never rolls. The colours ease from the stale look over 0.40 s. The mark: none for the same state, a phase's for a phase, full ink for a turn. |
| A turn of the phone, a change of width or density | The list is laid out again and every card placed: nothing slides. Motion already in flight lands by its own times, and the card keeps one height in each form. A new density resizes the navigation bar too, and the system animates its inset (0.3 s on Android 16): the list's bottom edge follows it, as in 1.7.0, and no card moves. A change of text size recreates the activity and is drawn. |
| Remove animations (animator duration scale 0) | Nothing rolls, eases or slides; the change is drawn in its first frame. Phase: the edge at 55% at once, held 1.6 s, gone by 2.0 s. Turn: full ink at once, held 2.7 s, gone by 3.0 s. Into BLOCKED: nothing. No frame is drawn during a hold. Turned off mid-motion, everything lands within two frames. Other scales multiply every time above. |
| More contrast (Android 14 and later) | A phase peaks at 0.70; a turn stays at full ink. Edges as before. |
| 240 dp at 200% text | The stacked header's reading rolls on its own line at the start. Height constant. |
| A wide reading to a narrow one in the row form (planning to done) | The window keeps the widest reading's width until the roll lands, so the name's ellipsis moves then, 0.40 s later than before. Nothing is cut or overlaid. |
| TalkBack | The card says the new state from the change's frame, as one node in the stacked form. The window's old readings are drawn, never said. Nothing new is announced; the bar's voice is unchanged. |
| The demo | Its ticks are live, so about half the cards in view roll and mark every 4 s. The frozen demo is still. |
| At rest | Pixel-identical to 1.7.0, with the same semantics tree. Nothing of the motion runs: no animation, frame callback or frame-waiting coroutine, and no timer beyond 1.7.0's own clocks for ages and countdowns. The board renders no frames. |

## The numbers

| | Android | Beside it |
|---|---|---|
| Roll | 400 ms on the glide (glide(0.5) = 0.7734); lands at the first frame at or after 400 ms. A layer translation of the strip inside a clipped window, so a roll costs no layout. | The iPhone and the web: the same glide. |
| Window | One reading tall (the newest row's height), as wide as the widest reading in the strip. | iPhone: the line + 2 × 2 pt, with a fit rule. Web: the row's width. |
| Chain | Per card, at max(now, the last start + 300 ms). One waits. Unseen: 60 ms. | The web's. The iPhone holds frames 0.30 s board-wide. |
| Colours | 400 ms on the glide, from what showed; opaque composites mixed in sRGB, drawn by the card's own node, which at rest draws exactly what `background` and `border` drew. | Same times. |
| Phase mark | Opacity [0, 0, p, p, 0] at [0, 180, 300, 450, 1050] ms; p = 0.55, or 0.70 under more contrast. | Same. |
| Turn mark | [s, s, 1, 0] at [0, 180, 280, 1080] ms, s being what showed. | Same. |
| Easings | Holds linear; rise (0, 0, 0.58, 1); fall (0.4, 0, 0.2, 1); ink (0.6, 0, 0.4, 1) over 400 ms. | Same. |
| 2 s rule | No phase rise within 2000 ms of the last rise, or while a mark shows (≥ 0.05). A turn always rises. | Same. |
| Into BLOCKED, or drawn | No mark; a showing mark goes [s, 0] in 120 ms. | Same. |
| Remove animations | Phase [p, p, 0] at [0, 1600, 2000]; turn [1, 1, 0] at [0, 2700, 3000]. Any other animator scale multiplies every time. | Same as reduced motion on iOS and the web. |
| Mark shape | The card's own border stroke: ceil(1 dp) px, inset by half of it, radius 16 dp less half of it. | iPhone: 1 pt over the edge. Web: 1 px at inset −1 px. |
| List and bar | 1.6.5's springs and the bar's 220 ms expand, in the layout pass of a live frame only; any other pass places. | The iPhone and the web: live only. |
| Frames at 60 Hz | Phase 67, turn 65, into BLOCKED 25, a phase held by remove animations 28 (none during its hold), at rest 0. A live frame with no motion takes one more tick, which draws nothing. | |

Measured in the suite (Robolectric, the real activity at 411 × 914 dp, its
clock stepped a frame at a time): a card news adds above slides the cards below
for 27 of 40 frames; a change of width after news, or after a drawn frame,
places them (1 of 40 frames off the final layout), and so does a change of
density after news (2 of 40: its first frame comes before the new density is
composed); a Focus press slides the cards below for 22 of 40 frames, as 1.7.0
does, and so does a machine going offline; with the board not in front they
are placed; a burst of ten changes 200 ms apart never shows more than three
lines; a change of width mid-roll keeps the card at one height in each form
(318 px at 411 dp, 365 px at 240 dp) and lands at +400 ms.

Measured on an emulator (1080 × 2400 at 420 dpi, 411 dp, host GPU): the frozen
demo's screenshot is byte-identical to 1.7.0's, and neither renders a frame in
6 s at rest. On a board fed by the real server, a phase, a block, its answer, a
new prompt and a finish rendered 287 frames in all (67 + 25 + 65 × 3), the
block's 25 over 400 ms, then none in the 8 s after the last. A change of
density (420 to 480 dpi and back) renders 3 frames of its own; the system's
0.3 s animation of the navigation bar's inset then adds 17, in which only the
list's bottom edge moves, 9 px in all, a pixel at a time. 1.7.0 follows the
same inset, and the cards in view slide meanwhile.

## What is live, and why

The store numbers every frame it hands the board and marks the last frame that
was not news; the board compares that with the frame it last drew. So frames
StateFlow folds together are drawn if any of them was not news, and a write
that changes nothing makes no frame, so a refresh that finds the board as it
was cannot make the next stream frame a drawn one.

Two further rules come from what the reader can see:

1. **A card the list did not show** when its change came is drawn, by the list's
   last layout. The reader did not see it change, and a card scrolled into
   view later is at rest. A card scrolled into view in the very frame of its
   change counts as unseen; that is harmless.
2. **The list's springs run only in the layout pass of a live frame.** They are
   on from the tick that applies the frame to the next tick, which turns them
   off, so a turn of the phone, a change of width, density or text size, and
   any layout that is not news place every card where it stands. An
   interrupted placement finishes on Compose's interruption spring, so a
   refresh that lands mid-slide finishes that slide.

A Focus status (a press, its answer, its clearing) and a machine's presence
reach the board in its frames, live by the same rule, so the line they add or
take away slides the cards below as it did in 1.7.0 when it happens on the
board in front of the reader, and is placed otherwise.

## Why it differs from the iPhone and the web

1. **Off screen is drawn**, as on the iPhone's list. The web rolls unseen.
2. **A turn or a resize places the list and lets a roll land.** The iPhone ends
   the strip; the web lets it land.
3. **No board-wide hold.** Only the reading chains, per card, as on the web.
4. **No fit rule.** The window takes the widest reading's room until it lands,
   so every change rolls; the name's ellipsis moves at the landing.
5. **The animator duration scale** stretches every time, and 0 is reduced
   motion, as Android users set it in Developer options and Accessibility.

## How it is checked

**In the suite** (`android/app/src/test`), the real activity under Robolectric
with Compose's clock stepped a frame at a time, its frames drawn into bitmaps
and its composables counted through the composition tracer:

- `ui/CardMotionTest.kt`: the timeline alone, the glide, the chain, the marks,
  the 2 s rule, the animator scale and reduced motion.
- `CardMotionScreenTest.kt`: a phase and a finish frame by frame, a refresh
  drawn, animations off and turned off mid-roll, a landed card the same pixels
  as a fresh board's, the card's node drawing what `background` and `border`
  drew at 2×, 2.625× and 3×, frames only while something moves, a card the
  list drops mid-roll, 240 dp at 200% text, and arrivals.
- `BoardFrameTest.kt`: what each source of frames is (stream, refresh, a
  folded snapshot, a paused board, a sheet, a gone board, a dismissal and a
  card put back, a Focus status), and that none of it changes the voice or the
  beat.
- `OffScreenChangeTest.kt`: a card out of view, and one just past the bottom
  edge, are drawn; one in view rolls.
- `ListSpringsTest.kt`: news slides, a change of width or density places, a
  roll lands through a change of width, and Focus and presence lines slide as
  before.
- `AwayAndBackTest.kt`: changes while the app was stopped, a snapshot on the
  way back and a return from the session screen are drawn in their first
  frame, the same pixels as a fresh board, and the next change rolls.
- `CardChangesTest.kt`: two cards in one frame, the bar with a block and with a
  snapshot, a stale card heard from again, a burst of ten, and a change of
  project.
- `RollSemanticsTest.kt` and `SemanticsAtRestTest.kt`: one state said mid-roll
  in both forms, and the frozen demo's semantics tree at rest, recorded from
  1.7.0's.
- `EventCostTest.kt`, additions only: a change of state runs its card once and
  its reading twice and nothing per frame; a frame turning live or not runs no
  item; the tick that turns the springs off runs nothing.

Each rule was checked against a build that broke it: with frames that are not
news rolling, the away-and-back tests fail; with the out-of-view rule removed,
the off-screen tests fail; with the springs gated on the frame's liveness in
place of the layout pass, a change of width after news slides 23 of 40 frames
and one of density 25, and the list tests fail; with a block marked, the
two-card test fails.

**On an emulator**, briefly: the frozen demo against 1.7.0 and the board fed by
the real server, as measured above, with each change's frames laid side by
side: every roll whole and never a cross-fade, no word left cut, the block
unmarked, the turns' marks in full ink, and no other card moving.

## Open

The owner's calls, each built with its default:

- **The row form's room.** Every change rolls, and the ellipsis moves at the
  landing. The other way is the iPhone's fit rule: a word too wide for the room
  the name leaves changes at once, still eased and marked.
- **The demo.** Unpaced: its ticks are live. The other way draws them.
- **A turn or a resize.** The list is placed. The other way slides it, as 1.7.0
  did.

Left as they are:

- A usage block that changes height moves the cards below without a slide.
- The subagent hairline keeps its one-frame colour switch while the edge eases.
- More contrast, TalkBack by hand and a phone's frame costs are not yet checked
  on a device.
