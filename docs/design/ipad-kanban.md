# The iPad board as a kanban board

Status: **built, for the iOS release after 1.8.0.** The kanban is the iPad's
alone. The phone's card, on the iPhone's list, on an iPad narrow enough to show
that list and on the iPad's stacked board, takes the kanban's reading and mark
([Status changes on the iPhone](iphone-status-motion.md)). The web's card and
Android's have their own ([Status changes on the web
board](web-status-motion.md), [on the Android board](android-status-motion.md)).
The server is unchanged.

It was drawn, tuned and tried on an iPad on 1.7.0's cards, and then brought to
1.8.0's, on 2026-12-29. The owner's word on that: keep 1.8.0's neutral ground,
and bring the kanban and its motion to it. So a card here is 1.8.0's card: only
a blocked one is tinted, and a blocked one has a form of its own
([Cards](#cards)). Heights and contrasts here are of 1.8.0's cards. Times and
frame counts were measured on 1.7.0's, except where 1.8.0 is named.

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
(`ColumnPlaces`), as `CardSides` is, and kept when a card leaves, so that one a
list leaves out and the next brings back returns to its place.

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
each with its own button to bring its terminal to the front. **The needs-you bar
shows only while a blocked card cannot be read without scrolling.** There is one
alarm at a time: either you can see the card, or the bar tells you about it.

So the bar names, and "Show session" and "Show next" bring, only the blocked
cards that cannot be read: those of Needs you's first cards that are above the
view, and of its last that are below it. It walks them in reading order, on from
the card it brought last, and round. Its count is every blocked card. It says
"Show next" only for a card other than the one it brought last; that card, out
of sight again and the only one, is "Show session". Otherwise the bar does what
it does on every board (its words, its beat).

The band the bar would cover always counts as unreadable, whether or not it is
showing, so the bar's own arrival can never change whether it is needed. Since
1.8.0 the bar takes the streak's place, so that band is what the bar would cover
of the cards' window, measured from the board's foot: all 44pt of it on a board
with no streak, and 8pt over one at the default text size (`HiddenCards.band`).
Counted as the whole bar over the streak too, a blocked card whose name stood
just above the streak could not be read until the bar came, and could be once it
had: the bar set off, turned back and then stood there in one frame.

The streak stays where it is, under the bar, which rises over it and sinks from
over it (`BoardFootRow`), on every iOS board. While the bar shows, VoiceOver is
not offered the streak.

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

The phone's card keeps 1.8.0's layout, and it rolls, marks and opens as the
kanban's does. `LaneCard`, from the environment, switches on the kanban's two
forms. Its default, `.none`, is the phone's card everywhere else.

**Colour is the alarm's.** Every card stands on the same neutral surface inside
the same neutral edge, and says its state in its word, its glyph and their ink.
Only a blocked card has a surface and an edge of its own. A stale card has
neither.

**Wide**, where a column is at least `minColumn` (340pt at the default text size,
scaled). Padding 12 at the sides and 8 top and bottom.
1. Text, 12pt, then a rail; both top-aligned, at least 50.5pt tall.
   - Text: name (headline, three lines at most: a name takes the third only
     where two beside the rail would cut it), 4, message (subheadline).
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

**Blocked**, in either form, a card is 1.8.0's blocked card: its name a size
larger (title3 semibold), then what it waits for in full across the whole card
("Waiting for approval" over the command in monospace, or the question), the
facts line, its subagents (over the facts line on a wide card, as in every other
state), and one button as wide as the card in place of Focus, "Bring to front on
MacBook Pro". Its state stands where the form puts it.

In both:
- **The project** is first after the agent's mark, 12/semibold primary, on every
  card, even when it repeats the name. "No project" is tertiary. Cut in the
  middle, and only when it does not fit alone.
- What gives way on the facts line: the machine, then "in web". A time and a
  token count are never cut.
- **A message is one line**, so a new one never changes a card's height. What a
  blocked card waits for is never cut at the standard sizes.
- A word that starts with a dash never breaks at its hyphens: "git push --" on
  one line and "force-with-lease" on the next reads as another command.
- Stale: "no update for 14m" outlasts the token count where both do not fit.
- The wait notes ("Waited 2m", "Unseen for 5m") are not drawn. They arrive just
  as a card changes column and leave with its next change, so a card would land
  too tall and then shrink.
- Resume, where it is offered, has a 44pt line of its own at the foot of the
  card, leading, above the outcome line, so that its touch area never
  overlaps Focus's. On a blocked card it stands over the wide button, at the
  trailing edge, as it does off the kanban.
- History, the long-press menu, what Focus and Resume do and their outcomes,
  accessibility actions and Voice Control names are unchanged.

**A wide card's name has three lines.** (Weighed and measured with every name in
title3, as on 1.7.0's cards. A blocked card's still is. Any other card's is 3pt
smaller since 1.8.0, so where a blocked card's name is whole, so is the same
card's in every other state; `Lane.verifyNames` runs over both sizes.) Beside
the rail a name has about two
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
every card on it 7.5 to 15.5pt taller).

At the default size a wide card with a name of one line is 87pt tall, two lines
101 and three 123; a narrow card is 94.5 and 116.5. Blocked, waiting for approval
of a command of one line, a wide card is 160.5 and 185.5, and a narrow one 203
with a name of two lines and 188 with a name of one and its button's words on
two. A card's subagents add to that.

The usage screen and a session's history are unchanged.

## Limits

One panel across all three columns, one row per agent, never side by side, so it
cannot be read as the columns' headings. Its content does not change: the mark,
name and session count, the chevron that says a press opens the agent's usage,
then every window's label, percentage, reset and bar, with the bars of every
agent lined up. Windows take one line above their bar where each has at least
290pt (scaled), otherwise two; below 150pt they wrap within the row, into as few
tracks as keep every agent at its fewest lines, so six limits are three over
three. Two agents take 88pt in landscape and 124 in portrait, where two strips
took about 146 and 197. A hairline between agents marks two separate buttons,
each at least 44pt tall, so three agents take 132pt in landscape. A row has 6pt
of air above its meters and 9 below them, which stands the hairline midway
between two rows' ink. It is always pinned.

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
  blocked card is the taller, so its lower edge comes down over the card below
  it as it sets off. Lifted from nothing, it lay on that card for some 60 ms
  before its shadow showed, and read as a bump (measured on 1.7.0's cards, which
  came a line or two taller, in one frame). With the head start the card below
  is in its shadow from the update's own frame. Every other card's lift starts
  from nothing.
- **Opening and closing:** a card on its way to Needs you opens into its blocked
  form as it goes, some 75 to 95pt taller at the default size, and closes as it
  leaves. Its lower edge goes from the one height to the other over the roll's
  0.4 s and on its curve, so it has its size by half way through the flight,
  while it is in the air over whatever stands there. Its words are laid
  out once, where they will stand: they are uncovered, or covered, and never
  move, cross-fade or wrap again on the way. Its name is drawn from the size it
  had to the one it has. The columns are laid out for the card's whole height
  from the first frame, so the cards it joins part once, by what it needs
  (`Unfolding`, `keepsWholeRoom`).
- **Travel:** a glide that starts from rest and never overshoots, its speed
  going as u²(1 − u)⁴ over 0.8 s. The curve is 24.4% of the way at 200 ms and
  half way at 291 ms. The simulator starts the animation's clock about 50 ms
  after the update, so measured from the update it is 7 to 15% of the way at
  200 ms and half way at 337 to 374 ms. It is within half a point of its place
  by about 0.75 s. A slow first frame of up to about 32 ms costs a 395pt carry
  less than a point (0.78pt); one of 48 ms costs it 2.5pt, and one of 70 ms
  7.1pt.
- **Colour:** the card's surface and edge ease into blocked's and out of them
  over 0.4 s, and its reading, the state's glyph and word, rolls to the new one
  on the same curve and clock (see [Status changes in
  place](#status-changes-in-place)). Between any other two states a card's
  colours are the same. Text is never cross-faded: old and new words are never
  drawn over each other.
- **Room:** the column it joins parts ahead of it, from the top, each card a few
  milliseconds after the one above, so a gap narrows by 4.5pt at most (capped at
  150 ms). The one it leaves closes up together once the card has cleared, 0.12 s
  after the last card to set off, and the board's height eases with it.
- **A board at its end:** a reader scrolled to the foot of the board sees it
  hold still. When its tallest column lost a card, the scroll view followed the
  shorter board, eased or not, and the other two columns, which had no news,
  slid 119.5pt down the screen in the case measured. So a live change that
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
- **A change in place** (planning to coding, a last done card going idle): the
  card stays where it is, its reading rolls, and its edge is marked at about half
  the landing mark's strength as the new reading lands.
- **Coming and going:** a new card fades in under the cards that part for it,
  from a little smaller and higher. One that leaves fades in 0.12 s, and its gap
  starts to close at 0.25 s. If the update also carries a card, the one that
  leaves waits for it to land and then goes the same way (see below). Only a
  card that cannot wait (a list or a fetch) or has already waited once has its
  gap close with the carried cards, 0.12 s after the last one sets off.
- **Removing a card** asks first. The card then stays, under "Removing…", until
  the server or the stream says it is gone, and goes as any other does; one the
  server will not remove stays as it was, and the board asks whether to try
  again. With Settings or the pairing sheet open, it asks once that has gone:
  under a sheet iOS shows no question, then or later, and one left unanswered
  keeps the cards from moving. The demo, which has no server, takes a quarter of
  a second.

**Only what is live, and in front of the reader, moves.** A launch, a reconnect,
a pull to refresh, a rotation, a resize or a change of text size is drawn at
once, whatever it changes, and so is what changes under a sheet or a question.
Several cards changing together start 70 ms apart, Needs you's first (four steps
at most).

**Reduce Motion:** no travel, lift, arc, ripple or roll. The card is in its new
place at once, whether it changed column or moved within one, and the mark on
its edge, colour only, stays for three seconds. A card that changes in place has
its new word and colours at once, and its edge marked at 55% at once, for 1.6 s
and back over 0.4. A board scrolled to its end holds still here too: the column
that lost a card closes up in one frame, into room at the foot.

**Nothing at rest costs anything** but clocks of 30 seconds: no display links,
repeating animations or shadows on a card that is not moving. Every card keeps
the clock it has on the phone, and the In progress heading has two of its own,
one drawn and one for VoiceOver, which count its silent cards.

**What the stream says of the cards waits for a flight to land,** and for a
rolling reading to land. An update costs the main thread 30 to 48 ms in the
simulator, several frames at 120 Hz (8.3 ms). Drawn while cards flew, it held
the screen two or three frames, and the cards in the air stood still and then
jumped. So while a card is in flight, or a card's reading rolls (for 0.30 s from
the change; see [Status changes in place](#status-changes-in-place)), the
stream's session and remove frames (a message, a change of state, a new card, a
removal) wait until it lands, at most a second, and are then applied in the
order they came, as the board can draw them (below): the cards they move set off
with the usual stagger. The stream turns no card round in mid-air; it lands, and
sets off again. Its usage, presence and acks are applied at once. They move no
card, but can still cost a pass of the board mid-flight; the hook posts usage at
most once every five minutes for each machine, and the limits panel can show a
new agent's usage about a second before its card comes. A removal the reader
confirmed waits as the stream's own does. A list or a fetch does not wait, and
has what waits applied first, at once.

**One update never both moves a card and changes one that stays where it is**
(the same column, the same side of the line between done and idle, the same
project and the same session). A card that stays is drawn at once, while the
cards under a moving one go down only as it clears, so a card that grew by two
subagent rows (65pt on 1.7.0's cards, 97 on 1.8.0's) as another moved covered
the card under it for 0.31 to 0.39 s. So of what waited, the frames of the cards
that stay come first, in an update of their own that moves nothing and is drawn
at once with the cards under them, and the frames that move cards come in the
next update, once the board has drawn the first, 25 to 85 ms later in the
simulator. They are the rest of the same update, so they do not wait for a
reading the first half set rolling: their pass comes as that roll sets off, from
rest. Held for it, a card going to Needs you set off a third of a second late,
and its pass stopped the rolling word 1 to 2.5pt short of its place. Each card's
frames stay together and in the order they came, so the board ends as it would
have. While the two halves are apart, whatever arrives waits behind them.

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
redraws. A card whose reading rolls has not moved: its Focus works.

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

## Status changes in place

The owner, 2026-12-03, having watched a real board on the iPad: "I don't see any
animations", and then "let's add animations to every status change (even when
tasks are not moving to another column)".

Most changes on a real board never move a card. Replayed over 16 transcripts,
the hook's state rule gives 38 phase changes per agent per working hour, against
19 column moves: with five agents, a change in place about every 20 seconds.
Such a card's word changed in one frame and its surface eased between colours of
nearly the same lightness, a step of about 1% in luminance at most. Since 1.8.0
its surface does not change at all. Nothing of that is seen from the corner of
the eye.

**The reading rolls.** The state's glyph and word turn over like the drum of an
odometer: one rigid strip, the old reading over the new, rises one line in a
window one line tall (the reading's line and 2pt either side, scaled with the
text, in whole pixels), on the card's glide and over the same 0.4 s. The
readings stand one window apart, so the window always holds exactly one word's
height of ink: all of one word, or the foot of the old one over the head of the
new. No two words are ever drawn in one place, nothing blurs, and the window is
never empty. A word is never rotated, scaled or faded. At rest the card draws
its reading as it always did. While it rolls, the new reading is laid out unseen
where it will stand, so the card has its new size from the update on, as before,
and nothing is laid out again when the roll ends; the strip goes then, or once
the cards in flight have landed, since taking it off is a pass of the main
thread. Nothing else on the card moves; a new message still changes at once. The
roll's clock runs on the frames it is drawn in, at most 25 ms from one to the
next (`ReadingMotion.frameMost`): at 60 or 120 frames a second it is the time,
and a pass that holds the main thread stops the strip where it is, and it goes
on from there instead of jumping to where the time would have taken it.

When the movement was made, a blur, a symbol replace, a fade, and a fade out
and in were tried for the word at a tenth of its speed: the blur was illegible
for 80 ms, the replace and the fade drew two words in one place, and the fade
out and in left the badge blank for a frame, which is why the word changed at
once. A roll, clipped to its line, does none of the three.

**Then the edge is marked.** As the new reading lands (0.18 s after the change,
when the roll is two thirds of its way), the card's edge rises to its new
ink at 55%, is held for 0.15 s and eases back: 0.87 s in
all, against the landing mark's full ink for 0.9 s. Over the neutral edge that is
a contrast of 2.3 (idle) to 3.1 (done) to 1 with the edge at rest, where the
landing mark is 4.4 to 6.6. It is drawn on the landing
mark's own line, so a card has one mark at a time, and it is never red: a card
that is blocked has always flown to Needs you, and is marked where it lands. It
rises at most once in two seconds on a card, a landing included. A change that
comes while a mark shows only gives it the new ink, over the colours' time, so a
burst of flips is one glint and never a flicker. Whether a mark is due or
showing is asked of its own times, when it begins and how long it lasts, and
never of whether its layer still holds it: Core Animation takes a finished mark
off the layer only when it next comes to the layer, which can be seconds later.
Asked the other way, a landing mark long gone passed for one still showing: the
first change in place in the seconds after a card landed (3 and 4 s after, in
the simulator) had its roll and no mark, and under Reduce Motion nothing at all.
Under Increase Contrast the
edges are brighter and the same ink over them says less: the mark is 70%, 1.6 to
2.2 to 1, under two thirds of the step a landing makes there. A DEBUG table
derives both from the palette.

**Moves roll too.** A card that changes column, or is carried within one, rolls
its reading as it lifts and is marked where it lands, not where it stood: one
mark for one change. The flight is still the loudest thing on the board; a move
to Needs you is the only red, the biggest motion and the longest mark.

**Where a word fits.** A wide card's rail is Focus's width, or the word's own
width on a card with no machine. A wider outgoing word may stand out of the rail
into the 12pt gap beside it, which holds nothing, and no further: a card with no
machine whose outgoing word is wider than that (planning to done, say) changes
its word at once, as it did. The word is laid out at its own width in a frame
the rail's width, so it stands out on the leading side, whole: a frame that grew
to it pushed it out on the trailing side, where the window cut it ("PLANNIN").
Every change in place fits at the default size and smaller, which is every size
an 11-inch iPad draws wide cards at. A narrow
card's word has the whole line the figures leave, and each reading is laid out
in it as it is at rest.

**What waits, and what does not.** What the stream says waits for a rolling
reading as it waits for cards in flight, for 0.30 s from the change, so that no
update's heavy frame lands in the middle of the roll; what came meanwhile is
applied together, and the card rolls once more, to its latest state. A roll that
starts with its change is within a quarter point of its place by then; in the
simulator, where the passes that bring a change start the roll 50 to 70 ms after
it, it is still a point or two short. The demo's tick waits for a roll too. The
rest of an update split in two does not (see [Motion](#motion)): in the
simulator the cards it moves set off 38 to 84 ms after its first half, with no
frame of either roll held more than 0.08pt but where the simulator dropped one.
A tap on Focus or Resume asks about flights only.

**When nothing rolls.** A launch, a reconnect, a list (a pull to refresh, say), a
rotation, a resize or a change of text size: the reading is drawn,
a strip that was rolling goes in that pass, and a mark that was due goes with it.
A list is drawn whatever it changes, a card's new state where it stands and its
colours included: it is the board catching up, not news. So is a reconnect's
snapshot, which comes before the board is live again. Going stale is drawn, and
a stale reading never rolls: one that wakes into another state is drawn, and
marked. Under Reduce Motion nothing rolls; the mark is there at once for 1.6 s
and goes back over 0.4. Off the kanban, on the phone's card and on the stacked
board at the accessibility sizes, the same reading rolls and the same mark is
drawn, and a change the kanban would carry to another column is marked in full
ink where the card stands, except a change into BLOCKED, which is left to the
needs-you bar ([Status changes on the iPhone](iphone-status-motion.md)).

**Measured** on 1.7.0's cards, in the 11-inch simulator at 60 Hz, -O with DEBUG
on, from the update; the frame probes sit on the strip's own readings and on the
mark's layer. The roll and the mark are the same on 1.8.0's cards but for the
edge under the mark. On those, films of every kind of change were looked at frame
by frame, in both orientations and under Reduce Motion, and a card going to
Needs you among fifty was timed with the opening and without it, two runs each
on a busy Mac: the frames that came more than 25 ms after the one before were 2
a run without it (70 ms at worst), and 5 and 2 with it (60 ms).

| | measured |
|---|---|
| A roll | first moves 72-126 ms after the update (the update's own pass, 40-60 ms here, comes first); half way at 205-260 ms; within a quarter point at 351-410 ms; past its place by 0.00pt; top speed 100 pt/s (157 at xxxL, where the window is 27.5pt) |
| Smoothness | the largest change of speed from one frame to the next 19-20% of the top speed (0.33pt a frame), no late frame, no frame held more than 0.08pt |
| At rest | the strip is gone 435-536 ms after the update, or once the cards in flight have landed (790-840 ms beside a move); the card draws its own badge |
| The mark | first lit 189-243 ms, at 0.550 (0.700 under Increase Contrast) at 305-360 ms, gone by 978-1026 ms; one rise, no dips |
| A burst, 0, 0.6 and 1.4 s | three clean rolls, one mark |
| After a landing | the first change in place 3 or 4 s after the update that landed the card rises once, as strong as any other's, and under Reduce Motion at once; so does the first phase change after a new prompt on a real stream. Measured on film and with the probe's frame sampling off: reading the mark's layer on every frame tidies a finished mark away, which hid that it had none |
| A burst, 0, 150 and 300 ms | the two later changes wait for the first roll and are rolled as one, to the latest, added to the strip in the pass that applies them: the strip stops through that pass and goes on, no frame more than 1.3 to 2.1pt short of its pace and none faster than its top. On the time's clock that frame was 0.7 to 9.1pt short (two builds, eight runs). With nothing held, the same burst stalls the strip 4pt |
| A change added to a rolling strip, with a move | 1.9 to 2.8pt (held, the move in the same release) and 0.7 to 2.9pt (the move as the rest of a split update); 6.2 to 21pt on the time's clock |
| An update split in two | the cards it moves set off 38 to 84 ms after its first half (85 with fifty cards); in 13 runs no frame of the first half's roll or of theirs was held more than 0.08pt, but one the simulator dropped (1.6pt) |
| Carried cards | the strip rolls on its card exactly as in place; the landing mark alone, in full ink |
| A change held for a landing | rolls as the card lands; the landing mark takes the new ink as it rises, and no second mark comes |
| Reduce Motion | no strip; the mark at 0.55 at once, gone at 1.97 s |
| Portrait, and xxxL | the same, on the narrow card's first line |
| What it costs | against the board before it, three runs each, by instructions in the first 150 ms after the update: a change in place 5% more with 9 and 50 cards and 8% with 16 (10 to 15% for the first in a session, which makes the fonts and views); a message the same (0 to 4%, the noise); a column move 5 to 12% more. Frames while it rolls take 0.2 to 0.55 ms more of the main thread each than the colour's ease alone (1.1 to 2.2 ms). Taking the strip off is one pass of 7 to 31 ms: some 0.5 s after the update, that was the middle of a flight, and once in 14 runs it held the display 48 ms and the card in flight jumped 59pt, so a strip waits for the cards in flight to land and goes then; with it, no frame in a flight's middle took more than 9.8 ms |

The strip's clock and the mark's are not quite one: the mark starts as the
update's pass is made, and the roll on the frame after the pass that follows
it, which in the simulator is 25 to 45 ms later, so there the mark's peak comes
about 50 ms before the reading is within a quarter point. Starting the mark as
the pass is committed measured the same. How long a pass takes on the iPad, and
so how far apart the two clocks are there, and how the roll reads at 120 Hz,
only the iPad itself can say.

The roll, the window and the mark are in `KanbanReading.swift`, with every
number at its head (`ReadingMotion`) and DEBUG tables for which changes roll,
the strip's places through bursts, the mark's plan, the window at every text
size, where a word fits, the contrast of the mark, and which changes the columns
keep in place.

## VoiceOver

The order is the limits, the bar if it is showing, then one column at a time
(heading, then its cards from the top, each followed by its controls), then the
streak, if the bar is not over it. The visible headings are fixed outside the
scroll, so they are hidden
from VoiceOver. The headings it reads stand in the Layout at the head of each
column and count as headings.

A card says its project: "Claude, Fix the login redirect, in acme-api". The
Needs you heading also says what is blocked, and offers "Show next blocked".

## The demo

Demo cards change state far more often than real ones: with one In progress
column, a five-card demo would move a card about every nine seconds. While the
kanban is showing, at most one card changes column in a tick, and then none for
two ticks, which is about one move every 17 seconds. A tick there waits, as the
stream's frames do, for the cards in flight to land, for a reading that rolls,
and for what waited for them to be applied, and one that both moves a card and
changes one that stays is applied in two updates, the cards that stay first. A
frozen demo (`AGSTATUS_DEMO_FREEZE`, Debug builds only) does not tick on the
kanban at all: a tick that changed nothing still drew the board, and every four
seconds it applied what waited for cards in flight in the middle of their
flight. Everything else about the demo, and all of it on the phone, is
unchanged, but for the quarter of a second a removal takes on every board.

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
- How a reading's roll reads at 120 Hz, which only the iPad can show, and
  whether three marks a minute on a five-agent board read as calm. If they
  twinkle, the mark's peak (`ReadingMotion.markPeak`) is the knob, before the
  roll is touched. A pass that holds the main thread in mid-roll stops the
  strip for its length (1 to 3pt short of its pace in the simulator); whether
  such a pause is seen on the iPad, only the iPad can say.
- On a 13-inch iPad at xL and xxL, a card with no machine that goes from
  planning to coding or testing changes its word at once, and is marked: PLANNING
  is 11.1 to 13.8pt wider than either there, and the gap holds 12 with a point to
  spare. Only the owner can say whether a wider gap, or a rail kept as wide as
  PLANNING on such a card, is worth it.
- An update split in two can still be drawn as one: the store yields once
  between the halves, and when its turn comes back before the board's pass, both
  halves are applied first. In the simulator a debug script's step of several
  changes did so once in five to ten, on the board before the rolling reading as
  well, and a release of held frames once in 27. Such an update is drawn
  as it was before the split. Waiting for the board's next pass instead of a
  yield would close it.
