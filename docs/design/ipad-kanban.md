# The iPad board as a kanban board

Status: **prototype, on `claude/ipad-kanban`.** iPad only. The iPhone's list, an
iPad narrow enough to show that list, Android, the web and the server are
unchanged.

The owner, 2026-12-01: "Let's change the flow so it's going to be a kanban board
of tasks by agents, cards should go from one state to another on iPad. on
iPhone/android do not change anything yet." And on 2026-12-02: "I want reaally
smooth and sexy animations, so please check them."

Three directions were mocked up at full size and judged blind by three
reviewers: columns by whose turn it is, project rows crossed with state
columns, and one column per stage. Two of the three chose the first. It is the
one that reads as a kanban board at a glance, keeps every blocked card in one
place, and holds together in portrait. The third reviewer, judging calm alone,
preferred project rows; what they found is under [Order](#order).

## What a card is

One session, which is one task. Claude names a session by its title. The hook
reads no to-do lists, so there is nothing smaller to make a card from, and
nothing here needs a hook or server change. Cards move by themselves and are
never dragged: an agent's state is the agent's.

## Columns

Three, equal, always there, in this order:

| Column | Holds |
|---|---|
| **Needs you** | blocked |
| **In progress** | planning, coding, testing, working — stale cards too |
| **Done** | done; idle below every done card |

Decided from what the card wears (`displayStatus`), in one exhaustive switch
(`Lane`). A phase change or going stale never moves a card.

With no sessions at all there are no columns: the board shows the screen it
shows today, empty or idle, which holds the first-run help.

**Why whose turn and not which stage.** The hook's own state rule, replayed over
43.5 hours of real agent sessions (7,437 posts), moves a card 38 times per agent
per working hour with a column for each of planning, coding and testing, and 19
with one column for all three. Planning's median stay is 16.5 seconds. Holding
a card back until its phase has lasted 30 seconds gives 20, but leaves it under
a heading that is untrue. The palette is already grouped by who is waiting
(Theme.swift). The phase stays on the card, in its word, glyph and colour.

**Why this order.** Nearly every move starts or ends in In progress, so it is in
the middle and direction means something: **left, it needs you; right, it has
finished.** The commonest move, In progress to Done, never crosses the alarm
column. The middle is "In progress" and not "Working" because WORKING is already
one card state's word (its turn is over, its subagents still run).

## Where the board is a kanban

`BoardArrangement.kanban`, where two `minColumn` columns fit today
(`fit(width:minColumn:) >= 2`), the height is not compact, and the text is not an
accessibility size. The list's own test is unchanged, so a phone, a phone held
sideways and a narrow Split View take exactly the path they took. At an
accessibility size, a wide iPad keeps the board it has today (`.stacked`, or the
list): three columns of that text would be a word wide.

A column is `(width - 2 x sectionGap) / 3`: 371.3pt on an 11-inch iPad in
landscape, 251.3 in portrait, 432 and 317.3 on a 13-inch. Card gap 12, column
gap 24, gutters 16.

## Order

- **In progress** keeps the order the board has always had: projects in the
  shared order (`ProjectKey`), then the store's. A card that comes back returns
  to its place, and a project's cards stay together.
- **Needs you** and **Done** put the latest arrival on top, where it lands in
  view. Idle cards are always below done ones.
- The first time a board is drawn, Needs you and Done are newest `updatedAt`
  first, and so are cards that arrive in the same update. Otherwise
  `updatedAt` orders nothing: it changes with every report.
- Nothing else reorders anything: not a message, a phase, a token count, a
  subagent, or a card going stale.
- A card that these rules move within its own column, past a card that stayed
  where it was, is carried as a card that changes column is (see
  [Motion](#motion)): a done card that goes idle and drops below every done
  card, an idle one that finishes and goes back to the top of Done, a card in
  progress filed under its first folder.

`store.sessions` is never reordered: it is the phone's order. The columns are a
pure value resolved in the board's body and stored in `onChange`
(`ColumnPlaces`), as `CardSides` is, and kept when a card leaves so that a
refused dismissal puts it back.

**What was weighed.** Replayed over real sessions, the mocked design (latest
arrival on top in every column) shifts five to nine other cards for each finish
or prompt with five agents. Keeping a place open for each card that leaves cuts
that to about one, but leaves holes in the columns. Keeping In progress in its
own order takes some of the movement out without holes. If it still feels busy
in real use, kept places are the next thing to try; only `ColumnPlaces` changes.

## One scroll

One ScrollView holds one Layout with every card in one flat ForEach. A card
that changes column is the same view with the same identity; what changes is
where the Layout puts it. Separate scroll views would need a second copy of a
card in flight, and would clip it.

The limits panel and the three headings are fixed above the scroll.

**Sized for hosted boards.** A hosted board holds fifty cards at most, and the
kanban is built for that: the Layout places every card on each frame of a move.
A self-hosted server keeps every session, with no cap and no expiry. With 200
cards on the board a move's layout runs at about 40 to 50 frames a second (its
passes 20 to 26 ms apart at the median, against 17 at fifty), its first frames
come 31 to 102 ms apart, and the first layout lands 42 to 54 ms after the update
(11 to 13 at fifty). Measured on a shared Mac under load, so the absolute times
run high; the 50- and 200-card runs were made back to back.

## Headings

One line and a 1pt rule (`hairlineStrong`, increased under Increase Contrast) as
wide as its column. The title is 16/semibold primary, its count 12/regular
tertiary in tabular figures.

- **Needs you**, with cards: the count takes the title's size, weight and ink,
  so it can be read across a desk. Empty, on a live board: no count, the title
  goes to tertiary, and the column says "Nothing needs you" (15/regular
  tertiary, 12pt below the rule). Never red: the cards are the alarm.
- **In progress** counts only what is true: "6 · 1 no update". A silent card
  is named, not counted. **Done** likewise: "6 · 1 idle". Empty, they say
  "Nothing in progress" and "Nothing finished".
- A column says it is empty only on a live board or in the demo. While
  reconnecting that is not known, so it shows only its heading, in full ink.
- At the trailing edge, how many of the column's cards cannot be read without
  scrolling: "3 below", "1 above", or both (12 tertiary). State changes only
  when a number does, from one observer on the content, never one per card.
  The notes stay while another screen is pushed over the board (a session's
  history, an agent's usage), and are there when it closes. What the board
  knows of where its cards are drawn is forgotten only when the columns go:
  another arrangement, no cards, or a board that is gone.
- When it is tight, "· 1 no update" or "· 1 idle" goes first, then the edge
  note. A title is never cut.

## The alarm

The Needs you column is the alarm: its cards stand together at the top left,
each with its own Focus button. **The needs-you bar shows only while a blocked
card cannot be read without scrolling.** There is one alarm at a time: either
you can see the card, or the bar tells you about it.

So the bar names, and Show and Next bring, only the blocked cards that cannot
be read: those of Needs you's first cards that are above the view, and of its
last that are below it. It walks them in reading order, on from the card it
brought last, and round. Its count is every blocked card. It says Next only for
a card other than the one it brought last; that card, out of sight again and
the only one, is Show. Otherwise the bar does what it does today (its words,
its beat).

The band the bar would cover always counts as unreadable, whether or not it is
showing, so the bar's own arrival can never change whether it is needed.

While cards fly, a bar that would come out for a blocked card that has just
gone out of view waits until they land, 0.72 s after the last one set off: the
card can be seen until it has gone. Measured, the card is out of view 0.20 to
0.27 s after the update and the bar comes 0.73 to 0.82 s after it, so they are
never on screen together. A bar that is out goes, or changes its count, at
once. Under Reduce Motion nothing flies, and nothing waits.

Magic Tap and the Needs you heading's "Show next blocked" go to a blocked card
whenever one is blocked, with or without the bar. While the bar shows, each is
a press of the bar and brings the card it names. With no bar, they walk every
blocked card, as before. Announcements do not change.

## Cards

The phone's card is unchanged. `LaneCard`, from the environment, switches on
the kanban's two forms. Its default, `.none`, is today's card everywhere else.

**Wide**, where a column is at least `minColumn` (340pt at the default text size,
scaled). Padding 12 at the sides and 8 top and bottom.
1. Text, 12pt, then a rail; both top-aligned, at least 50.5pt tall.
   - Text: name (title3 semibold, three lines at most: a name takes the third
     only where two beside the rail would cut it), 4, message (subheadline).
   - Rail: the state's glyph and word, 5, then Focus, drawn 32pt tall with a
     44pt touch area.
2. Subagents, if any: 8, a rule in the card's edge colour, 2, then the rows and
   footer, 4. Otherwise 6.
3. The facts line across the whole card, a full caption line and no taller:
   agent mark, **project**, "in web", machine, time, tokens.

**Narrow**, below that width. Padding 12 at the sides, 7 top and 8 bottom.
1. State glyph and word, the word down to 0.7 of its size where it must be
   and never cut; at the trailing edge, time and tokens.
2. 4, then the name across the whole card, two lines at most.
3. 4, then the message over the facts line (agent mark, **project**, "in web",
   machine), beside Focus: 50 x 44, its glyph over the word "Focus", 4pt from
   the card's edges.
4. Subagents, if any.

In both:
- **The project** is first after the agent's mark, 12/semibold primary, on every
  card, even when it repeats the name. "No project" is tertiary. Cut in the
  middle, and only when it does not fit alone.
- What gives way on the facts line: the machine, then "in web". A time and a
  token count are never cut.
- **A message is one line**, so a new one never changes a card's height. A
  blocked card's question is never cut at the standard sizes.
- A word that starts with a dash never breaks at its hyphens: "git push --" on
  one line and "force-with-lease" on the next reads as another command.
- Stale: "no update for 14m" outlasts the token count where both do not fit.
- The wait notes ("Waited 2m", "Unseen for 5m") are not drawn. They arrive just
  as a card changes column and leave with its next change, so a card would land
  too tall and then shrink.
- Resume, where it is offered, has a 44pt line of its own at the foot of the
  card, leading, above the outcome line, so that its touch area never
  overlaps Focus's.
- History, the long-press menu, what Focus and Resume do and their outcomes,
  accessibility actions and Voice Control names are unchanged.

**A wide card's name has three lines.** Beside the rail a name has about two
thirds of the width a narrow card gives it: 241pt against 347 on an 11-inch
iPad in landscape. With two lines in both forms, a name the wide form cut was
whole one text size up, where the cards turn narrow, so a reader who raised
their text saw more of it. "Investigate why the SSE stream drops after the iPad
wakes" was cut at S, M and L on an 11-inch in landscape and whole at xL; cut at
xS and S on a 13-inch in portrait and whole at M; cut at xL and xxL on a 13-inch
in landscape and whole at xxxL. Three lines beside the rail hold more than two
across at the next size up wherever an 11- or 13-inch iPad's full screen makes
a card wide (3 x 241pt of 20pt type against 2 x 347pt of 22pt on the 11-inch),
and only a name that two lines would cut takes the third, so no other card
grows (`LaneCard.nameLines`, checked by `Lane.verifyNames`). Over every
standard text size on both iPads, in both orientations, on the three demo
boards (1,575 cards), a name cut at one size and whole at a larger one came 48
times before and never after, and one whole on a narrower board and cut on a
wider one 8 times before and never after; the 20 cards that changed grew by one
line of name, 22pt at xS to 30 at xxL.

Weighed and not taken: the rail beside the name's first line only, with the
second running under it (the rail is 50.5pt tall and two lines of name 48, so
both lines stand beside it at every size, and SwiftUI's Text cannot flow round
it); and a wide card only where its name has as much room beside the rail as
across at the next size up (it turns the 11-inch narrow at the default size,
every card on it 11pt taller).

At the default size a wide card with a name of one line is 87pt tall, two lines
107.5 and three 132.5; a narrow card is 98 and 123. A blocked card's question
and a card's subagents add to that, and from xS to M narrow Focus's 44pt adds
1.5 to 4pt.

The usage screen and a session's history are unchanged.

## Limits

One panel across all three columns, one row per agent, never side by side, so
it cannot be read as the columns' headings. Its content does not change: the
mark, name and session count, then every window's label, percentage, reset and
bar, with the bars of every agent lined up. Windows take one line above their
bar where each has at least 290pt (scaled), otherwise two; below 150pt they
wrap within the row, into as few tracks as keep every agent at its fewest
lines, so six limits are three over three. Two agents take 88pt in landscape
and 124 in portrait, where two strips took about 146 and 197. A hairline
between agents marks two separate buttons, each at least 44pt tall, so three
agents take 132pt in landscape. A row has 6pt of air above its meters and 9
below them, which stands the hairline midway between two rows' ink. It is
always pinned.

## Motion

**The character: a flight strip lifted off its rail, carried across and set
down.** Weighty, continuous and exact. It never wobbles, snaps, flashes or pops.
One hero per change (the card that changed column, or moved itself within
one), neighbours that make room for it, and one mark where it lands.

- **Lift:** the card grows to 1.03 from its top edge, which rises 6.5pt, and
  casts two black shadows: a tight one that draws its edge over a card of its own
  colour, and a soft one that says how high it is. So it clearly passes over the
  others. A card going to Needs you has a head start: in the frame its update is
  drawn in it is already 30% up (1.95pt higher, 0.9% larger, each shadow at
  30%), and the rest of its rise comes at its fastest at once, 1 − (1 − u)³ over
  the same 0.2 s, level at the top. It is set down as any other card is. A
  blocked card's question is never cut, so the card can come a line taller (two
  on portrait's narrow cards) over the card below it. Lifted from nothing, it
  lay on that card's edge for some 60 ms before its shadow showed, and read as a
  bump. With the head start the card below is in its shadow from the update's
  own frame; measured in landscape, the overlap is 1.5pt and level by about 45
  ms, where it was 2.5pt with no shadow for four frames and level only at 145
  ms. Every other card's lift starts from nothing.
- **Travel:** a glide that starts from rest and never overshoots, its speed
  going as u²(1 − u)⁴ over 0.8 s. The curve is 24.4% of the way at 200 ms and
  half way at 291 ms. The simulator starts the animation's clock about 50 ms
  after the update, so measured from the update it is 7 to 15% of the way at
  200 ms and half way at 337 to 374 ms. It is within half a point of its place
  by about 0.75 s. A slow first frame of up to about 32 ms costs a 395pt carry
  less than a point (0.78pt); one of 48 ms costs it 2.5pt, and one of 70 ms
  7.1pt.
- **Colour:** the card's surface and edge ease from the old state's to the new
  one's over 0.4 s. The state's glyph and word change as one, at once. Text is
  never cross-faded: old and new words are never drawn over each other.
- **Room:** the column it joins parts ahead of it, from the top, each card a few
  milliseconds after the one above, so a gap narrows by 4.5pt at most (capped at
  150 ms). The one it leaves closes up together once the card has cleared, 0.12 s
  after the last card to set off, and the board's height eases with it.
- **A board at its end:** a reader scrolled to the foot of the board sees it
  hold still. When its tallest column lost a card, the scroll view followed the
  shorter board, eased or not, and the other two columns, which had no news,
  slid 119.5pt down the screen in the measured case. So a live change that
  would pull the reader's window keeps the columns as tall as the window
  reaches: only the column that lost a card moves, its cards closing up into
  empty room at the foot. The room goes, with nothing on the screen moving,
  once the reader scrolls up past it or to the top; with the next change drawn
  at once (a list, a reconnect, a board turned, resized or set in another text
  size), which moves the board by the room in one frame, as such changes always
  drew; or with the kanban. A window that ends above where the columns will end
  keeps nothing, and that board moves as it always did. A scroll lays out
  nothing: no pass of the columns' Layout was measured in a 2 s drag, and
  letting the room go lays them out once.
- **Within a column:** a card that moves itself past cards that stay where they
  are (see [Order](#order)) is carried as one that changes column is: lifted
  above every other card, glided on the same curve and set down with its mark.
  Going down, the cards it passes close up behind it together once it has
  cleared, as a column a card leaves does; going up, they part for it from the
  top, as a column a card joins does. A card that only goes up or down as others
  come, go or move past it is not lifted, and nor is one that stands where it
  stood, as the last done card does when it goes idle. It is a flight like any
  other: what waits for a flight waits for it, and a tap on Focus or Resume does
  nothing while it flies.
- **Set down:** the lift eases out as the card lands. Then, 0.74 s after it set
  off, the card's edge stands at its state's full ink within 0.1 s and eases back
  over 0.8 s, once. Core Animation draws it, so nothing runs in the app meanwhile.
  If the card's state changes while the mark shows, the mark takes the new
  state's ink over the same 0.4 s as the card's own edge; it switched in one
  frame. Under Reduce Motion, where the card's colours change at once, so does
  the mark's.
- **Headings:** a count rolls to its new value over 0.35 s when cards come, go
  or go idle. A card that goes silent on the clock, or speaks again, changes In
  progress's count in place, as the "· 1 no update" beside it does and as the
  card itself goes stale: nothing on the board moves for news from no one.
- **Phases:** a change in place (planning to coding) eases the colour and changes
  the word. The card stays where it is.
- **Coming and going:** a new card fades in under the cards that part for it,
  from a little smaller and higher. One that leaves fades in 0.12 s, and its gap
  starts to close at 0.25 s. If the update also carries a card, the one that
  leaves waits for it to land and then goes the same way (see below). Only a
  card that cannot wait (a dismissal, a list or a fetch) or has already waited
  once has its gap close with the carried cards, 0.12 s after the last one sets
  off.

**Only what is live, and in front of the reader, moves.** A launch, a reconnect,
a pull to refresh, a card put back, a rotation, a resize or a change of text size
is drawn at once. Several cards changing together start 70 ms apart, Needs you's
first (four steps at most).

**Reduce Motion:** no travel, lift, arc or ripple. The card is in its new place at
once, whether it changed column or moved within one, and the mark on its edge,
colour only, stays for three seconds. A board scrolled to its end holds still
here too: the column that lost a card closes up in one frame, into room at the
foot.

**Nothing at rest costs anything** but clocks of 30 seconds: no display links,
repeating animations or shadows on a card that is not moving. Every card keeps
the clock it has on the phone, and the In progress heading has two of its own,
one drawn and one for VoiceOver, which count its silent cards.

**What the stream says of the cards waits for a flight to land.** An update
costs the main thread 30 to 48 ms in the simulator, several frames at 120 Hz
(8.3 ms). Drawn while cards flew, it held the screen two or three frames, and
the cards in the air stood still and then jumped. So while a card is in flight,
the stream's session and remove frames (a message, a change of state, a new
card, a removal) wait until it lands, at most a second, and are then applied in
the order they came, as the board can draw them (below): the cards they move
set off with the usual stagger. The stream turns no card round in mid-air; it
lands, and sets off again. Its usage, presence and acks are applied at once.
They move no card, but can still cost a pass of the board mid-flight; the hook
posts usage at most once every five minutes for each machine, and the limits
panel can show a new agent's usage about a second before its card comes. A
list, a fetch or a dismissal does not wait, and has what waits applied first,
at once: a dismissal made while cards fly can turn one round in mid-air, which
the glide allows for.

**One update never both moves a card and changes one that stays where it is**
(the same column, the same side of the line between done and idle, the same
project and the same session). A card that stays is drawn at once, while the
cards under a moving one go down only as it clears, so a card that grew by two
subagent rows (65pt) as another moved covered the card under it for 0.31 to
0.39 s. So of what waited, the frames of the cards that stay come first, in an
update of their own that moves nothing and is drawn at once with the cards
under them, and the frames that move cards come in the next update, 25 to 60 ms
later in the simulator. Each card's frames stay together and in the order they
came, so the board ends as it would have. While the two halves are apart,
whatever arrives waits behind them.

**A card that leaves as another moves waits for that one to land,** once, and
then fades and closes its gap as a removal alone does. A removal costs two
passes of the main thread some 170 to 270 ms after its update, as the board
lets go of the card's views and then counts its cards again: 11 to 21 ms each
in the simulator. In an update that also set a card off they came in the
middle of its flight: it stood still for a frame and then jumped, 42pt in one
frame in 2 of 6 runs. Now they come after the landing, and no jump was seen in
9 runs. The move is the news, and is not held back for a card that has gone.
Such a card can wait a second of its own from the move, and the closing of its
gap is a flight too, so after a move with a removal a tap on Focus or Resume
does nothing for about 1.5 s.

**A tap on Focus or Resume while cards are moving does nothing,** because the
wrong window would come forward. It asks at the moment of the tap, so nothing
redraws.

The movement itself is in `KanbanMotion.swift`, with every number at its head
(`KanbanMotion`) and the reason for each modifier beside it. The short version:
- `geometryGroup()` goes **outside** a transaction that takes the animation out of
  the card's contents, and only in an update that moves cards.
- z-order is the order cards arrived in, taken only when a card is carried, to
  another column or within its own, and never lowered.
- The Layout eases its own height on the same curve. A change that cuts a move
  short keeps its pace, but goes no further that way than that pace takes it in
  the steps the old move had left: a change held for a landing comes in the last
  moments of the move before, and counted in full it swung the height 9 to 19pt
  the wrong way. A board scrolled to its end keeps its height as room at its
  foot (`BoardFoot`), which goes once the reader cannot see it.

## VoiceOver

The order is the limits, the bar if it is showing, then one column at a time
(heading, then its cards from the top, each followed by its controls), then the
streak. The visible headings are fixed outside the scroll, so they are hidden
from VoiceOver. The headings it reads stand in the Layout at the head of each
column and count as headings.

A card says its project: "Claude, Fix the login redirect, in acme-api". The
Needs you heading also says what is blocked, and offers "Show next blocked".

## The demo

Demo cards change state far more often than real ones: with one In progress
column, a five-card demo would move a card about every nine seconds. While the
kanban is showing, at most one card changes column in a tick, and then none for
two ticks, which is about one move every 17 seconds. A tick there waits, as the
stream's frames do, for the cards in flight to land and for what waited for
them to be applied, and one that both moves a card and changes one that stays
is applied in two updates, the cards that stay first. A frozen demo
(`AGSTATUS_DEMO_FREEZE`, Debug builds only) does not tick on the kanban at all:
a tick that changed nothing still drew the board, and every four seconds it
applied what waited for cards in flight in the middle of their flight.
Everything else about the demo, and all of it on the phone, is unchanged.

A demo script (`AGSTATUS_DEMO_SCRIPT`, Debug builds only) makes each step to the
board as it will be once everything that waits is applied, in the order it
came, as the store applies it: a step can change a card whose arrival still
waits for a flight, and a list step keeps a card that waits to come and leaves
out one that waits to go. On the kanban a step's changes come together and are
applied as the stream's waiting frames are: at once if no card is in flight,
otherwise when it lands, and in two updates where they both move a card and
change one that stays. Stopping the demo, or starting it again, cancels the
script, so it plays once.

## Open

- Claude Code's `idle_prompt`, about a minute after a turn ends, is posted as
  `blocked` by the hook. Where Claude Code sends it, a finished card would move
  from Done to Needs you by itself. It was already so on the list, where only the
  bar showed it; a kanban makes it a moving card. Find out whether it happens on
  the owner's board. If so, the fix belongs in the hook.
- Kept places, if the columns feel busy (see [Order](#order)).
- Boards of more than fifty cards, if self-hosted boards matter (see
  [One scroll](#one-scroll)): place only the cards that move on each frame, or
  lay out lazily the ones far out of view.
- Whether the project sections that 1.7.0 added are missed here.
- Where a column is only a little wider than `minColumn` (Split View, Stage
  Manager, or a smaller iPad's screen: columns of about 289 to 370pt at xS to
  L), three lines of name beside the rail lose more at their breaks than two
  across, and a name of 50 characters or more can show up to 7 characters fewer
  than at the next size up, and up to 8 fewer than a narrow card a point
  narrower (a TextKit model of 76 names at every column from 190 to 440pt).
  Four lines would close it, at a fourth line on names over about 60
  characters. No demo name shows it on an 11- or 13-inch iPad's full screen.
- Two stream frames handled in one turn of the main thread (one network read,
  nothing in flight) are still one update, so a move and a card growing, or a
  move and a removal, can still share one. It takes two posts within about a
  millisecond, and has not been seen.
