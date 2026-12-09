# Status changes on the web board

Status: **on `claude/web-status-motion`**, cut from Release 1.7.0 so that it
can go live on its own. The web board's card, in the grid on a wide window and
in the one column at 560 px and narrower. The server, iOS, Android, the landing
page, the tokens, `shell.css` and the docs page are unchanged.

The iPad's kanban marks every change of state with motion (Status changes in
place, in `claude/ipad-kanban`'s `docs/design/ipad-kanban.md`), and the
iPhone's card takes the same reading and mark where it stands
(`claude/iphone-status-motion`'s `docs/design/iphone-status-motion.md`). The
web's card lifted its edge for 900 ms on every change, BLOCKED included, eased
its surface and changed its word in one frame; and every load and reconnect
rose its cards and labels in and slid the needs-you bar up. It now takes the
iPhone's reading and mark, and moves only for news the reader sees arrive.

One rule keeps it sturdy: the card's markup and classes always hold the state
it is in, and every animation runs from the old look to that. A motion lost to
a repaint, cancelled, or never started is a change drawn in one frame, never a
word cut or two words at rest. The code is `public/app.js`, "A change of state,
shown", and the window and the mark in `public/board.css`.

## What the reader sees

- **Roll.** The reading (glyph and word) rises one line in a window the row's
  width and one line box tall (18.6 px; 37.2 px at 200%). It takes 0.40 s on the
  glide u³(35 − 105u + 126u² − 70u³ + 15u⁴), starts from rest and never
  overshoots. The newest comes up from below. At most two readings show, never
  one over the other, never a cross-fade, never a height change.
- **Ease.** The card's surface and 1 px edge go from the colours they show to
  the new state's own, over 0.40 s on the glide.
- **Phase mark.** The edge in the new ink at 55% (70% under more contrast). It
  waits 0.18 s, rises 0.12 s, holds 0.15 s and falls 0.60 s. At most one per
  card in 2 s, and none while one shows. A phase that would break this is a
  **glint**: it only re-inks the mark due or showing.
- **Turn mark.** The edge in full ink. It waits 0.18 s, rises 0.10 s from
  whatever shows (never dipping) and falls 0.80 s. It restarts the 2 s clock.
- **Lanes.** Work is planning, coding, testing and working. Finished is done and
  idle. Blocked is its own lane. A phase is a change within a lane; a turn is a
  change between lanes, exactly what flies to another column on the iPad.
- **Live.** A `session` or `remove` frame, a dismissal, or a subagent footer
  press, with the tab showing, no screen over the board (`boardInFront()`) and
  motion not reduced. Under reduced motion a live change is **marked**.
  Everything else is **drawn**: a first paint, a reconnect's snapshot, a fetch,
  presence frames, the phone breakpoint, a hidden tab, a screen over the board,
  a stale card, an unknown status.

Desktop and phone behave alike; the phone is the same card in one column.

| Case | What the reader sees |
|---|---|
| Phase (planning, coding, testing, working among themselves; done and idle) | Roll, ease and phase mark. Message, time and facts change at once, as before. Nothing else moves, and no height changes. Coding and working share colours, so only glyph and word change; it is still marked, in working's ink. |
| Into BLOCKED, from anything | Roll to BLOCKED and ease to blocked's tint, reached over 0.40 s, not flashed. **No mark, never red.** A mark due or showing fades over 0.12 s in the ink it came in. The bar slides up (in place by about 0.43 s), or beats if it is already up, as before. |
| Out of BLOCKED | Roll, ease and a turn mark in the new ink. The bar leaves, or its count drops, as before. |
| Finish (work into done or idle); new prompt (done or idle into work) | Roll, ease and a turn mark in done's green, idle's grey or the new working ink. |
| A turn soon after another mark | The turn mark plays anyway, rising from what shows, its ink eased from the one that shows to the new over 0.40 s. It restarts the 2 s clock. |
| A phase within 2 s of the last rise, or while a mark shows (a glint) | No new mark. A mark that shows takes the new ink over 0.40 s. |
| Burst on one card | A change 300 ms or more after the card's last roll started rolls at once. A sooner one waits until that roll is 300 ms in (0.29 px from its place, so the two join without a step). At most one reading waits, and a newer one takes its place. Every change lands within 0.64 s of its frame, and the strip never runs faster than one roll. 0/150/300 ms: two rolls, and the 150 ms reading is never drawn, as on the phone. 0/400/800 ms: three rolls in turn. Colours and marks follow every frame, but a glint's ink changes when its reading sets off. |
| A change undone within 60 ms, or before its waiting roll starts | That roll is undone and an earlier roll runs on. A mark still plays once (a phase's glint, or the turn back's full ink), in the ink the card ends in, as on iOS. |
| Two cards in one frame | Both start in the same frame: no stagger and no board-wide hold. |
| Message-only frame (the most common frame) | Nothing moves. A roll, ease or mark in flight carries on through it. |
| A card that moves on the board | A change of state never moves a card (`arrange()`). A card moves only when another arrives or leaves above it, or when its section changes (out of No project). It jumps, as before. A roll, ease or mark in flight carries on. |
| Card arriving, live | The card's 6 px rise and fade in (420 ms), with its label if the section is new. Its neighbours jump, as before. A card's first paint never rolls or marks. |
| Card leaving | Gone at once, as before. The bar leaves if that was the last block. |
| Off screen (scrolled away) | It rolls and marks unseen and is at rest within 1.1 s (3.0 s under reduced motion). |
| Going stale | Drawn, as before (the 15 s clock, or a frame that finds the card old). Anything moving on it ends. |
| Heard from again after stale | Same state: the ease alone, with no roll and no mark. New state in the same lane: the word drawn at once (a stale reading never rolls), the ease and a phase mark. New lane: the word drawn, the ease and a turn mark. This is the iPhone's rule. |
| Session or usage screen | Changes under it are drawn. Motion already in flight finishes unseen by its own times. Back shows the board at rest, and the next change rolls. The screen's own subtask rows move only for a live frame. |
| Hidden tab, then back | Changes while hidden are drawn. Motion started before the tab hid finishes unseen, and nothing replays on return. An unfocused but visible window is live: that is the second monitor. |
| First paint, reload, reconnect, fetch (including a card put back after a refused dismiss) | Drawn at rest in one frame: no card or label rises in, and the bar is placed, not slid. |
| Resize, zoom, text size | They start nothing. A roll in flight lands exactly: it travels in % of its own line box. Crossing the 560 px breakpoint draws the grid again (not live) and puts the roll back at its own times. |
| Reduced motion | Nothing rolls, eases, enters or slides. Phase: the edge at 55% at once, held 1.6 s, then fading over 0.4 s. Turn: full ink at once, held 2.7 s, gone by 3.0 s. Into BLOCKED: nothing. The bar appears and goes in place. Turning it on stops all motion on the cards at once. |
| More contrast | Phase mark at 70%, turn mark at full ink; edges as `card.css` has them. |
| Forced colours | The mark is a 2 px `Highlight` ring at the same opacities, never into BLOCKED. The roll runs (it is text). The colour ease is invisible and harmless. |
| Screen reader | Unchanged. The window (glyphs, badge, any old reading) is `aria-hidden`. The state's sentence says the new state at once. Nothing is announced but the bar's voice, as before. No repaint is added, so focus is not moved. |
| Unknown status | Drawn. |
| At rest | Pixel-identical to 1.7.0, with an identical accessibility tree. No timer, interval, observer or animation runs. `document.getAnimations()` is empty 1.1 s after the last change (3.1 s under reduced motion). |
| Landing page | Unchanged: its demo cards stay still. |

## The numbers

All are the iPad's and the iPhone's (`KanbanReading.swift`'s `ReadingMotion`
and `ReadingMark.inPlace`, `KanbanMotion.swift`), except where the last column
says otherwise.

| | Web | Why |
|---|---|---|
| Roll | 400 ms on the glide. Keyframes are sampled from the sum of the rolls in flight, n = max(32, ⌈span/12.5⌉), linear between, under 0.001 line off the curve. `translateY(<lines × 100>%)` of the strip, which is one line box. It starts at the document timeline's time at the frame. | Same; sampling needs no `linear()`. |
| Window | `.reading`: the row's width, its line box tall (`overflow-y: clip`). | iOS uses its line + 2 pt. Here the glyph (15 px) has 1.8 px spare in the 18.6 px line, more than the 1.4 px a roll moves in 60 ms. |
| Unseen | 60 ms (7.4% of a line, 1.4 px). | Same. |
| Next roll | At max(now, the last roll's start + 300 ms). At most one waits, and the newest takes its place. At most 3 rolls and 4 lines in a strip. A change lands at most 640 ms after its frame. | iOS holds every stream frame 0.30 s, board-wide. The web holds only the reading: the bar, the message and other cards draw at once. |
| Landing | The old lines go 34 ms after the last roll ends, without a repaint. | |
| Colours | 400 ms on `GLIDE`, a `linear()` with 41 stops computed from the glide. One Web Animation on the card, from its computed `background-color` and `border-top-color`. | Same. Where `linear()` is missing the colours are drawn and the roll still runs. |
| Phase mark | Opacity [0, 0, p, p, 0] at [0, 180, 300, 450, 1050] ms. p = 0.55, or 0.70 under more contrast. | Same. |
| Turn mark | [s, s, 1, 0] at [0, 180, 280, 1080] ms. s is the opacity showing (0 at rest). It ignores and restarts the 2 s clock. | Same. |
| Easings | Rise `cubic-bezier(0, 0, 0.58, 1)`; fall `cubic-bezier(0.4, 0, 0.2, 1)`; holds linear. | Same. |
| 2 s rule | No phase mark within 2000 ms of the last rise, nor while one shows (≥ 0.05). | Same. |
| Ink | `var(--st-<new>)`, never blocked's. Every rolled change into a state other than blocked eases the ink from the colour that shows, over 400 ms on `cubic-bezier(0.6, 0, 0.4, 1)`, if a mark shows; otherwise the ink is set. A glint whose reading waits starts the ease when the reading sets off. | Same (`easesInk`); iOS applies a held frame, ink included, when it releases it. |
| Into BLOCKED, or drawn | No mark. A mark due or showing goes [s, 0] over 120 ms in its own ink. | Same. |
| Reduced motion | Phase [p, p, 0] at [0, 1600, 2000] ms. Turn [1, 1, 0] at [0, 2700, 3000] ms. | Same. |
| Mark shape | `.card::after`: 1 px at `inset: -1px`, exactly over the card's own edge, with its radius. Forced colours: a 2 px `Highlight` ring. | iOS uses 1 pt over the edge. |
| Card and label arriving | The 420 ms `card-in`, live only. | The web's own. |
| Bar | The 420 ms arrival, 400 ms leave and beat, live only. Otherwise placed or gone in one frame. | Same as iOS for snapshots. |

Measured on the prototype in headless Chrome, at 1440 × 900 (2x) and 390 × 844
(3x, mobile):

- the strip's first move +1 to 11 ms after the frame; landed within 0.001 line
  at +334 to 343 ms; the largest step 0.096 line a frame;
- a phase mark first above 0.05 at +184 to 198 ms, at 0.55 by +284 to 298 ms,
  under 0.05 by +817 to 831 ms;
- a turn mark at least 0.95 at +268 to 281 ms, under 0.05 by +834 to 847 ms;
- under reduced motion, a phase's 0.55 in the first frame and gone by +1832 to
  1842 ms; a turn's 1.00, gone by +2899 to 2915 ms;
- under more contrast, a phase's 0.70 at +292 ms;
- the colour ease settled at +384 to 417 ms;
- card heights constant: 189.23 px (desktop), 198.59 px (phone), 371.98 px
  (desktop at 200% text) and 335.69 px (phone at 200%).

## Why it differs from iOS

Each for a reason of the web's:

1. **No board-wide 0.30 s hold.** Only the reading chains, per card, because a
   roll on the compositor cannot be stalled by work on the page. The message,
   the bar, other cards, the colours and the marks follow every frame; only a
   glint's ink waits for its reading. So a word may follow its own message by
   up to 240 ms, a new mark may rise up to 60 ms before its word sets off, and
   the bar may arrive before its card's BLOCKED rolls. In a burst a mark can be
   planned for a reading the chain never draws (a phase, or a turn undone
   within 60 ms of its roll), so a mark can be stronger than the drawn readings
   alone would give.
2. **Rolls add up as one sampled animation** of the summed glides.
3. **A go-back within 60 ms undoes only that roll.** iOS drops the whole strip.
4. **No frame clock and no fit rule.** The reading has the whole row.
5. **A resize, zoom or text-size change lets a roll in flight land.** On iOS a
   rotation or a text-size change ends the strip.
6. **Hiding the tab or opening a screen lets motion finish unseen.** Nothing
   replays on return.
7. **The mark is a 2 px `Highlight` ring under forced colours.**
8. **Fallbacks.** Without Web Animations a change is drawn. Without `linear()`
   the colours are drawn and the roll still runs.

## How it is checked

**In the suite** (`test/web-status-motion.test.ts`, T1 to T25): the real board
script in jsdom, with `motionRig` (`test/board-harness.ts`) standing in for
Web Animations and the document timeline, so each test asserts what the board
asked for: the keyframes, options and start times of the roll, the colours'
ease, the mark and its ink, and which it cancelled. They cover a first paint,
the markup (the state row is 1.7.0's but for the window's three wrappers), a
phase, a turn, a block, the 2 s rule, the chain, a change undone, a burst's
bound, a repaint and a landing, a section move, what is not live, reduced
motion and turning it on, more contrast, stale cards, older engines, a removal
mid-roll, two cards in one frame, WORKING, the bar, an unknown status and the
session screen's rows. The existing tests that changed are named in the commit
that made the change.

**In a browser**: headless Chrome driven against a stub server that streams
scripted frames, beside the same run of Release 1.7.0, at desktop (1440 × 900
at 2x) and phone (390 × 844 at 3x, mobile), sampled every frame or filmed.
Times run from the frame that drew the change; "shown" is the fraction of a
line inside the window.

| Check | Passes when |
|---|---|
| Roll, at desktop and phone, at 100% and 200% text | Per change: the strip moves by +20 ms, and between changes its offset never increases. Each word's shown changes by at most 0.11 per 16.7 ms, across changes too. At rest (offset under 0.001 line) by +360 ms after the last roll's start. At most two lines show at least 0.01, and the shown values sum to 1 ± 0.01. After landing every old line shows 0 until it leaves, and all are gone by +450 ms. Card heights constant to 0.01 px and equal to 1.7.0's. No page errors. |
| Colours | In the change's first sample the colours equal the sample before (±1 per channel); within ±1 of the final by +380 ms, equal from +420 ms. Drawn and reduced-motion changes show the final colours in the first sample. |
| Marks, plain, more contrast and reduced motion, and reduced motion turned on mid-run | Phase: first above 0.05 at +170 to 220 ms, peak 0.50 to 0.60 by +320 ms (0.65 to 0.75 under more contrast), under 0.05 by +860 ms. Turn: at least 0.95 by +300 ms, under 0.05 by +870 ms. Into BLOCKED: nothing above 0.05 for 1.5 s, and never blocked's ink. Reduced motion: no strip motion and one line in every sample; a phase 0.50 to 0.60 in the first sample, held 1.5 to 1.7 s, gone by +2.1 s; a turn at least 0.95 at once, held 2.6 to 2.8 s, gone by +3.1 s; the bar's transform none throughout. Turned on: one line, the ring at 0, the final colours within two samples. |
| Bursts | 0/150/300 ms: TESTING shows whole at +270 to 350 ms, PLANNING never shows, CODING whole and at rest by +720 ms, one mark, whose ink is testing's until +300 ms and coding's by +720 ms, never planning's. 0/400/800 ms: three rolls, each landed before the next frame, one mark. Two cards in one frame, one of them into BLOCKED: both start in the same sample, the blocked one takes no mark, and the bar arrives. A change unseen for 60 ms takes the roll's place: one roll. A change undone within 60 ms: no old line lives over two samples, the strip moves at most 1 px, one mark. Into BLOCKED while a phase is due: it never rises, and a turn back is at least 0.95; while a phase shows: it is under 0.05 within 150 ms, in its own ink. The 2 s rule: a phase 0.6 s after a turn takes no mark of its own, and one 3 s after it does. Ten changes 200 ms apart: at most four lines, the roll's bounds held throughout, at rest 400 to 480 ms after the last roll's start, one mark, the last reading the last frame's. A turn with a phase 100 ms after it: two rolls, the second setting off at +300 ms, the turn's ink held until then and the phase's by +720 ms. A turn over a showing phase: it rises from 0.55, and its ink moves at most 0.15 of the way from one ink to the other a frame, the new one's by +420 ms. |
| Interruptions: a section move, message frames mid-roll, a resize and a text-size change mid-roll, and a burst 70 ms apart | The roll's bounds hold through each; a moved card's mark and colours do not jump; every roll lands within 0.001 line; in the 70 ms burst the skipped reading never shows and at most three lines exist. |
| Not live: a hidden tab, a screen over the board, a reload, a reconnect that brings a block | No strip motion and no mark, the final colours in the first sample; `document.getAnimations()` empty within 50 ms of the return; the next live change rolls and marks; after a reload nothing rises in and nothing animates; the reconnect's block shows the bar placed. |
| Off screen (phone) | A card that changed below the fold has no animation left when it is scrolled into view 2 s later. |
| Stale | Going stale animates nothing. Waking: one line throughout; the colours settle at +350 to 420 ms; marks none, 0.55 and at least 0.95 for the same state, a phase and a turn. |
| At rest, pixels | Stills identical to 1.7.0's at desktop, phone, 200% text, more contrast, forced colours and reduced motion, and after a long run of changes has played out. |
| Accessibility | The whole accessibility tree identical to 1.7.0's at rest, mid-roll, after a roll and on a block. |
| Forced colours | The ring is 2 px of `Highlight` at the marks' opacities, and none into BLOCKED; it stays `Highlight` while an ink eases; the words are whole in the window. |
| Cost, fifty cards | No frame over 20 ms; the stream handler's p95 under 10 ms; script at most 2 ms a change more than 1.7.0; no long task; `document.getAnimations()` empty 1.5 s after the last change. |
| Compositor | With the page's main thread held for 200 ms mid-roll, and again during a turn mark's fall, frames keep coming (no gap over 50 ms) and the strip moves frame to frame. |
| Real stream | The real server and a hook's sequence of posts: every status post rolls; a message-only post changes nothing in the row; the permission post brings the bar and no mark; the answer takes the bar away with a turn mark; Stop marks done; a burst of coding, testing, coding 100 ms apart after DONE is one roll, DONE to CODING, TESTING never shown, one turn mark at least 0.95 in coding's ink throughout. |
| Safari and Firefox | By hand, not gating: a phase, a turn, a block, reduced motion, and VoiceOver on a card reading as on 1.7.0. |
| Nothing else changed | Outside `app.js`, `board.css`, `card.css`'s comments, the tests and these three design docs, nothing differs from 1.7.0; the test fixtures are untouched; `card.css` differs only in comments. |

## Open

The owner's calls, each built with its default:

- **Bursts.** The per-card chain, as on the phone. The other way lets every
  reading pass, the speeds adding up (about 14 lines a second for six changes
  70 ms apart).
- **Neighbours** jump when a card arrives or leaves, as before: a slide in the
  wrapping grid would carry several cards diagonally at once, for news that is
  not theirs.
- **The landing page's demo board** stays still: a mark every 2.6 s would
  advertise a far busier board than a real one.
- **No longer mark for the second monitor**: the iPad's and the iPhone's
  numbers. What needs the reader is already there at rest: the bar, DONE's
  green and "just now".
