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
- When it is tight, "· 1 no update" or "· 1 idle" goes first, then the edge
  note. A title is never cut.

## The alarm

The Needs you column is the alarm: its cards stand together at the top left,
each with its own Focus button. **The needs-you bar shows only while a blocked
card cannot be read without scrolling.** There is one alarm at a time: either
you can see the card, or the bar tells you about it. The bar does what it does
today (Show, Next, its words, its beat).

The band the bar would cover always counts as unreadable, whether or not it is
showing, so the bar's own arrival can never change whether it is needed.

Magic Tap goes to the next blocked card whenever one is blocked, with or without
the bar. Announcements do not change.

## Cards

The phone's card is unchanged. `LaneCard`, from the environment, switches on
the kanban's two forms. Its default, `.none`, is today's card everywhere else.

**Wide**, where a column is at least `minColumn` (340pt at the default text size,
scaled). Padding 12 at the sides and 8 top and bottom.
1. Text, 12pt, then a rail; both top-aligned, at least 50.5pt tall.
   - Text: name (title3 semibold, two lines at most), 4, message (subheadline).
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

At the default size a wide card with a name of one line is 87pt tall and one
with two lines 107.5; a narrow card is 98 and 123. A blocked card's question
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
One hero per change (the card that changed column), neighbours that make room
for it, and one mark where it lands.

- **Lift:** the card grows to 1.03 from its top edge, which rises 6.5pt, and
  casts two black shadows: a tight one that draws its edge over a card of its own
  colour, and a soft one that says how high it is. So it clearly passes over the
  others.
- **Travel:** a glide that starts from rest and never overshoots, its speed
  going as u²(1 − u)⁴ over 0.8 s: about a tenth of the way at 200 ms, half way at
  about 340 ms, within half a point of its place by about 0.75 s. The update's
  slow first frame costs it less than a point.
- **Colour:** the card's surface and edge ease from the old state's to the new
  one's over 0.4 s. The state's glyph and word change as one, at once. Text is
  never cross-faded: old and new words are never drawn over each other.
- **Room:** the column it joins parts ahead of it, from the top, each card a few
  milliseconds after the one above, so a gap narrows by 4.5pt at most (capped at
  150 ms). The one it leaves closes up together once the card has cleared, 0.12 s
  after it set off, with the board's height, so a board scrolled to its end holds
  still.
- **Set down:** the lift eases out as the card lands. Then, 0.74 s after it set
  off, the card's edge stands at its state's full ink within 0.1 s and eases back
  over 0.8 s, once. Core Animation draws it, so nothing runs in the app meanwhile.
- **Headings:** a count that changes rolls to its new value over 0.35 s.
- **Phases:** a change in place (planning to coding) eases the colour and changes
  the word. The card stays where it is.
- **Coming and going:** a new card fades in under the cards that part for it,
  from a little smaller and higher. One that leaves fades in 0.12 s, and its gap
  starts to close at 0.25 s.

**Only what is live, and in front of the reader, moves.** A launch, a reconnect,
a pull to refresh, a card put back, a rotation, a resize or a change of text size
is drawn at once. Several cards changing together start 70 ms apart, Needs you's
first (four steps at most).

**Reduce Motion:** no travel, lift, arc or ripple. The card is in its new place at
once, and the mark on its edge, colour only, stays for three seconds.

**Nothing at rest costs anything:** no timers, display links, repeating
animations or shadows on a card that is not moving.

**Every update waits for a flight to land.** An update costs the main thread 30
to 48 ms in the simulator, several frames at 120 Hz (8.3 ms). Drawn while cards
flew, it held the screen two or three frames, and the cards in the air stood
still and then jumped. So while a card is in flight, whatever the stream says (a
message, a change of state, a new card, a removal) waits until it lands, at most
a second, and is then applied in the order it came: the cards it moves set off
with the usual stagger. No card is turned round in mid-air; it lands, and sets
off again. A list, a fetch or a dismissal does not wait, and has what waits
applied first.

**A tap on Focus or Resume while cards are moving does nothing,** because the
wrong window would come forward. It asks at the moment of the tap, so nothing
redraws.

The movement itself is in `KanbanMotion.swift`, with every number at its head
(`KanbanMotion`) and the reason for each modifier beside it. The short version:
- `geometryGroup()` goes **outside** a transaction that takes the animation out of
  the card's contents, and only in an update that moves cards.
- z-order is the order cards arrived in, taken only when a card changes column,
  and never lowered.
- The Layout eases its own height on the same curve. Otherwise a board scrolled
  to its end jumps by a card when its tallest column loses one.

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
two ticks, which is about one move every 17 seconds. Everything else about the
demo, and all of it on the phone, is unchanged.

## Open

- Claude Code's `idle_prompt`, about a minute after a turn ends, is posted as
  `blocked` by the hook. Where Claude Code sends it, a finished card would move
  from Done to Needs you by itself. It was already so on the list, where only the
  bar showed it; a kanban makes it a moving card. Find out whether it happens on
  the owner's board. If so, the fix belongs in the hook.
- Kept places, if the columns feel busy (see [Order](#order)).
- Whether the project sections that 1.7.0 added are missed here.
