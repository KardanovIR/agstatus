import { describe, it, expect, vi, afterEach } from 'vitest';
import { loadBoard, session, online, motionRig, tabShows, type Board, type Played } from './board-harness';

/*
 * A card's change of state, shown (docs/design/web-status-motion.md): its
 * reading rolls up one line in a window one line tall, its surface and edge
 * ease to the new state's colours, and its edge takes a mark in the new
 * state's ink, as on the iPad and the iPhone; and only for news the reader
 * sees arrive.
 *
 * jsdom has no Web Animations, no document timeline and no layout, and its
 * tab is hidden. motionRig stands in for each, so what is asserted here is
 * what the board ASKED for: the markup it drew, the animations it started,
 * their keyframes, options and start times, and which it cancelled. The
 * rig's timeline reads 5000 at a test's first change (T0); times in the
 * comments are ms after it.
 *
 * T1–T25 are the design's tests, by number.
 */

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
  vi.useRealTimers();
});

type Media = { reduce?: boolean; contrast?: boolean };
type RigOptions = { noAnimate?: boolean; noLinear?: boolean };

const T0 = 5000;
const MIN = 60_000;

/** What a test reads off the board, and the frame it sends most. */
function reads(b: Board) {
  const card = (id = 's1') => b.$(`.card[data-id="${id}"]`) as HTMLElement;
  const lines = (id = 's1') => [...card(id).querySelectorAll('.reading-line')] as HTMLElement[];
  return {
    card,
    lines,
    /** The strip's readings, the newest first: [word, --up, --state]. */
    words: (id = 's1') => lines(id).map((l) => [
      l.querySelector('.badge')!.textContent,
      l.style.getPropertyValue('--up'),
      l.style.getPropertyValue('--state'),
    ]),
    /** The ink the card's mark is drawn in. */
    ink: (id = 's1') => card(id).style.getPropertyValue('--mark-ink'),
    /** A frame for s1 in `status`. */
    set: (status: string, over: Record<string, unknown> = {}) => b.emit('session', session({ status, ...over })),
  };
}

/** A board with one card, s1, drawn at rest in `status` by a first snapshot, the tab showing. */
async function board(status = 'coding', opts: { media?: Media; rig?: RigOptions; over?: Record<string, unknown> } = {}) {
  vi.useFakeTimers();
  const b = await loadBoard({ media: opts.media ?? {} });
  const r = motionRig(b, opts.rig);
  b.emit('machines', online());
  b.emit('snapshot', [session({ status, ...opts.over })]);
  return { b, r, ...reads(b) };
}

const bar = () => document.getElementById('needs') as HTMLElement;
const opacities = (a: Played) => a.frames.map((f) => f.opacity);
const offsets = (a: Played) => a.frames.map((f) => Math.round((f.offset as number) * 1000) / 1000);
/** Each step's easing: every keyframe's but the last's. */
const steps = (a: Played) => a.frames.slice(0, -1).map((f) => f.easing);
/** Where a roll's keyframe has the strip, in % of a line. */
const y = (f: Record<string, unknown>) => parseFloat(String(f.transform).slice('translateY('.length));

const RISE = 'cubic-bezier(0, 0, 0.58, 1)';
const FALL = 'cubic-bezier(0.4, 0, 0.2, 1)';
const INK_EASE = 'cubic-bezier(0.6, 0, 0.4, 1)';
const STUB_EDGE = 'rgb(4, 5, 6)';   // what motionRig's getComputedStyle reads for an edge and its mark

// The curves, written out again here rather than read from the board.
/** The iPad's glide: speed u²(1−u)⁴, from rest to rest. */
const glide = (u: number) => (u <= 0 ? 0 : u >= 1 ? 1
  : u ** 3 * (35 - 105 * u + 126 * u ** 2 - 70 * u ** 3 + 15 * u ** 4));
/** CSS's cubic-bezier(x1, y1, x2, y2) at x, solved by halving. */
function cubicBezier(x1: number, y1: number, x2: number, y2: number) {
  const at = (p1: number, p2: number, u: number) => 3 * (1 - u) ** 2 * u * p1 + 3 * (1 - u) * u ** 2 * p2 + u ** 3;
  return (x: number) => {
    let lo = 0;
    let hi = 1;
    for (let i = 0; i < 60; i += 1) {
      const u = (lo + hi) / 2;
      if (at(x1, x2, u) < x) lo = u; else hi = u;
    }
    return at(y1, y2, (lo + hi) / 2);
  };
}

// Release 1.7.0's state rows (212fca3), byte for byte, for three cards last
// heard from 30 s before they were drawn: the face the eye reads (glyph, a
// working card's stale mark, the badge), which the newest reading now holds,
// and the sentence a screen reader hears, which does not change.
const UPDATED = 1_796_126_370_001;
const STROKED = 'viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"';
const ROWS_170 = [
  {
    id: 's1',
    status: 'coding',
    face: `<svg class="state-mark" ${STROKED}><path d="M5.6 4.4 2.2 8l3.4 3.6M10.4 4.4 13.8 8l-3.4 3.6M9.4 3.4 6.6 12.6"></path></svg>`
      + '<svg class="stale-mark" viewBox="3.5 0 9 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">'
      + '<path d="M5.5 5.75a2.5 2.5 0 1 1 4.415 1.607c-.643.766-1.915 1.193-1.915 2.243v.3"></path><circle cx="8" cy="12.75" r="1" fill="currentColor" stroke="none"></circle></svg>'
      + '<span class="badge" aria-hidden="true">coding</span>',
    sentence: '<span class="sr-only" id="card-s1-state">Coding<span class="stale-said">, no update for '
      + '<span data-ts="1796126370001" data-form="spoken">1 minute</span></span>.</span>',
  },
  {
    id: 's2',
    status: 'done',
    face: `<svg class="state-mark" ${STROKED}><circle cx="8" cy="8" r="6"></circle><path d="M5.3 8.2 7.2 10.1 10.8 5.9"></path></svg>`
      + '<span class="badge" aria-hidden="true">done</span>',
    sentence: '<span class="sr-only" id="card-s2-state">Done.</span>',
  },
  {
    id: 's3',
    status: 'blocked',
    face: '<svg class="state-mark" viewBox="0 0 16 16" aria-hidden="true" fill="currentColor" fill-rule="evenodd">'
      + '<path d="M8 1.25a6.75 6.75 0 1 0 0 13.5 6.75 6.75 0 0 0 0-13.5ZM8.9 4.35v4.8a.9.9 0 0 1-1.8 0V4.35a.9.9 0 0 1 1.8 0ZM8 12.3a1.05 1.05 0 1 1 0-2.1 1.05 1.05 0 0 1 0 2.1Z"></path></svg>'
      + '<span class="badge" aria-hidden="true">blocked</span>',
    sentence: '<span class="sr-only" id="card-s3-state">Blocked.</span>',
  },
];
const WINDOW_OPEN = '<span class="reading" aria-hidden="true"><span class="reading-strip"><span class="reading-line">';

describe('a card\'s change of state, shown', () => {
  it('T1 draws a first paint at rest: nothing rolls or rises in, and the bar is placed', async () => {
    vi.useFakeTimers();
    const b = await loadBoard({ media: {} });
    const r = motionRig(b);
    b.emit('machines', online());
    b.emit('snapshot', [
      session({ id: 's1', status: 'blocked', message: 'Approve: git push' }),
      session({ id: 's2', name: 'Docs', project: 'docs', status: 'testing' }),
    ]);
    expect(r.played).toHaveLength(0);
    expect(b.$$('.card')).toHaveLength(2);
    expect(b.$$('h2.section-label')).toHaveLength(2);
    expect(b.$$('.entering')).toHaveLength(0);
    for (const card of b.$$('.card')) expect(card.querySelectorAll('.reading-line')).toHaveLength(1);
    expect(bar().hidden).toBe(false);
    expect(bar().classList.contains('entering')).toBe(false);
    expect(document.body.classList.contains('needs-up')).toBe(true);
  });

  it('T2 holds 1.7.0\'s face in a window one line tall, and above it the readings a roll still shows', async () => {
    vi.useFakeTimers();
    const b = await loadBoard({ media: {} });
    const r = motionRig(b);
    const { card, words } = reads(b);
    vi.setSystemTime(UPDATED + 30_000);
    b.emit('machines', online());
    b.emit('snapshot', ROWS_170.map(({ id, status }) => session({ id, status, updatedAt: UPDATED })));
    for (const { id, face, sentence } of ROWS_170) {
      const row = card(id).querySelector('.card-state-row')!;
      expect(row.innerHTML, id).toBe(`${WINDOW_OPEN}${face}</span></span></span>${sentence}`);
      expect(row.querySelector('.reading[aria-hidden="true"] > .reading-strip > .reading-line')!.innerHTML, id).toBe(face);
    }

    // Mid-roll: the newest reading first and in flow, then the ones it came
    // from, oldest highest, each in its own state's ink.
    b.emit('session', session({ status: 'testing' }));
    await r.advance(100);
    b.emit('session', session({ status: 'planning' }));
    expect(r.roll()).toHaveLength(1);
    const strip = card().querySelector('.card-state-row > .reading[aria-hidden="true"] > .reading-strip')!;
    const [newest, ...old] = [...strip.children] as HTMLElement[];
    expect(newest.className).toBe('reading-line');
    expect(newest.querySelector('.badge')!.textContent).toBe('planning');
    expect(old.map((l) => l.className)).toEqual(['reading-line was', 'reading-line was']);
    expect(words().slice(1)).toEqual([['coding', '2', 'var(--st-coding)'], ['testing', '1', 'var(--st-testing)']]);
    expect(old[0].innerHTML).toBe(
      `<svg class="state-mark" ${STROKED}><path d="M5.6 4.4 2.2 8l3.4 3.6M10.4 4.4 13.8 8l-3.4 3.6M9.4 3.4 6.6 12.6"></path></svg>`
      + '<span class="badge">coding</span>',
    );
    // The sentence says the new state at once, whatever the window still shows.
    expect(card().querySelector('.sr-only[id="card-s1-state"]')!.firstChild!.textContent).toBe('Planning');

    // No class carries a change, at any point.
    for (const id of ['s1', 's2', 's3']) expect(card(id).classList.contains('changed')).toBe(false);
    await r.advance(1000);
    expect(b.$$('.changed')).toHaveLength(0);
  });

  it('T3 rolls a live phase up one line, eases the colours on the card and marks its edge at 55%', async () => {
    const { r, card, words, ink, set } = await board('coding');
    set('testing');
    const [roll, ...rolls] = r.roll();
    expect(rolls).toHaveLength(0);
    expect(roll.startTime).toBe(T0);
    expect(roll.options.duration).toBe(400);
    expect(roll.frames.length).toBeGreaterThanOrEqual(33);
    expect(roll.frames[0].transform).toBe('translateY(100.000%)');
    expect(roll.frames.at(-1)!.transform).toBe('translateY(0.000%)');
    for (let i = 1; i < roll.frames.length; i += 1) expect(y(roll.frames[i])).toBeLessThanOrEqual(y(roll.frames[i - 1]));
    for (const f of roll.frames) expect(y(f)).toBeCloseTo((1 - glide(f.offset as number)) * 100, 2);
    expect(words()).toEqual([['testing', '', ''], ['coding', '1', 'var(--st-coding)']]);

    const [ease, ...eases] = r.ease(card());
    expect(eases).toHaveLength(0);
    expect(ease.frames).toEqual([{ backgroundColor: 'rgb(1, 2, 3)', borderColor: STUB_EDGE }, {}]);
    expect(ease.options.duration).toBe(400);
    expect(ease.startTime).toBe(T0);
    // The glide as linear() stops, 41 of them.
    const easing = String(ease.options.easing);
    expect(easing.startsWith('linear(0, ')).toBe(true);
    const stops = easing.slice('linear('.length, -1).split(', ').map(Number);
    expect(stops).toHaveLength(41);
    stops.forEach((v, i) => expect(v).toBeCloseTo(glide(i / 40), 4));

    const [mark, ...marks] = r.marks();
    expect(marks).toHaveLength(0);
    expect(mark.el).toBe(card());
    expect(mark.options.pseudoElement).toBe('::after');
    expect(mark.options.duration).toBe(1050);
    expect(mark.startTime).toBe(T0);
    expect(opacities(mark)).toEqual([0, 0, 0.55, 0.55, 0]);
    expect(offsets(mark)).toEqual([0, 0.171, 0.286, 0.429, 1]);
    expect(steps(mark)).toEqual(['linear', RISE, 'linear', FALL]);
    expect(ink()).toBe('var(--st-testing)');
    expect(r.ink()).toHaveLength(0);
  });

  it('T4 marks a turn in full ink: a finish, a new prompt, an answer', async () => {
    const { r, ink, set } = await board('coding');
    set('done');                                       // work → finished
    let [mark, ...marks] = r.marks();
    expect(marks).toHaveLength(0);
    expect(opacities(mark)).toEqual([0, 0, 1, 0]);
    expect(offsets(mark)).toEqual([0, 0.167, 0.259, 1]);
    expect(mark.options.duration).toBe(1080);
    expect(steps(mark)).toEqual(['linear', RISE, FALL]);
    expect(ink()).toBe('var(--st-done)');

    await r.advance(3000);
    set('coding');                                     // finished → work: a new prompt
    [mark, ...marks] = r.marks();
    expect(marks).toHaveLength(0);
    expect(mark.startTime).toBe(T0 + 3000);
    expect(opacities(mark)).toEqual([0, 0, 1, 0]);
    expect(ink()).toBe('var(--st-coding)');

    await r.advance(3000);
    set('blocked');
    await r.advance(3000);
    set('coding');                                     // blocked → work: answered
    [mark, ...marks] = r.marks();
    expect(marks).toHaveLength(0);
    expect(mark.startTime).toBe(T0 + 9000);
    expect(opacities(mark)).toEqual([0, 0, 1, 0]);
    expect(ink()).toBe('var(--st-coding)');
  });

  it('T5 rolls into BLOCKED and eases to its tint, with no mark and never red', async () => {
    let t = await board('coding');
    t.set('blocked');
    expect(t.r.roll()).toHaveLength(1);
    expect(t.r.ease(t.card())).toHaveLength(1);
    expect(t.r.allMarks()).toHaveLength(0);
    expect(t.r.ink()).toHaveLength(0);
    expect(t.ink()).toBe('');

    // A turn showing goes in 0.12 s, from where it is, in the ink it came in.
    t = await board('coding');
    t.set('done');
    await t.r.advance(350);
    t.set('blocked');
    const [loss, ...more] = t.r.marks();
    expect(more).toHaveLength(0);
    expect(loss.startTime).toBe(T0 + 350);
    expect(loss.options.duration).toBe(120);
    expect(loss.frames).toHaveLength(2);
    // The turn falls from full ink at 280 ms over 800 ms.
    expect(loss.frames[0].opacity as number).toBeCloseTo(1 - cubicBezier(0.4, 0, 0.2, 1)((350 - 280) / 800), 5);
    expect(loss.frames[1].opacity).toBe(0);
    expect(steps(loss)).toEqual([FALL]);
    expect(t.ink()).toBe('var(--st-done)');
    expect(t.r.ink()).toHaveLength(0);

    // A phase due and not yet risen never rises.
    t = await board('coding');
    t.set('testing');
    const [due] = t.r.marks();
    await t.r.advance(100);
    t.set('blocked');
    expect(due.cancelled).toBe(true);
    expect(t.r.allMarks()).toHaveLength(1);
    expect(t.ink()).toBe('var(--st-testing)');
  });

  it('T6 marks a phase at most once in 2 s: a phase sooner only re-inks the mark', async () => {
    let t = await board('coding');
    t.set('testing');
    const [first] = t.r.marks();
    await t.r.advance(1000);
    t.set('planning');                                 // no new plan: the same one, made again at its own start
    expect(first.cancelled).toBe(true);
    const [again, ...marks] = t.r.marks();
    expect(marks).toHaveLength(0);
    expect(again.startTime).toBe(T0);
    expect(again.frames).toEqual(first.frames);
    expect(t.ink()).toBe('var(--st-planning)');

    // While the mark shows, its ink eases to the new over 0.40 s.
    t = await board('coding');
    t.set('testing');
    await t.r.advance(350);
    t.set('planning');
    expect(new Set(t.r.allMarks().map((a) => a.startTime))).toEqual(new Set([T0]));
    const [ink, ...inks] = t.r.ink();
    expect(inks).toHaveLength(0);
    expect(ink.el).toBe(t.card());
    expect(ink.frames).toEqual([{ borderColor: STUB_EDGE, offset: 0 }]);
    expect(ink.options).toMatchObject({ duration: 400, easing: INK_EASE, pseudoElement: '::after' });
    expect(ink.startTime).toBe(T0 + 350);
    expect(t.ink()).toBe('var(--st-planning)');

    // 2.1 s after the first: a mark of its own.
    await t.r.advance(1750);
    t.set('coding');
    const [fresh, ...others] = t.r.marks();
    expect(others).toHaveLength(0);
    expect(fresh.startTime).toBe(T0 + 2100);
    expect(opacities(fresh)).toEqual([0, 0, 0.55, 0.55, 0]);
  });

  it('T7 plays a turn over a showing phase, rising from where it is, its ink eased from what shows', async () => {
    let t = await board('coding');
    t.set('testing');
    await t.r.advance(350);
    t.set('done');
    const [turn, ...marks] = t.r.marks();
    expect(marks).toHaveLength(0);
    expect(turn.startTime).toBe(T0 + 350);
    expect(opacities(turn)).toEqual([0.55, 0.55, 1, 0]);   // the phase holds 0.55 from 300 to 450 ms
    const [ink, ...inks] = t.r.ink();
    expect(inks).toHaveLength(0);
    expect(ink.frames).toEqual([{ borderColor: STUB_EDGE, offset: 0 }]);
    expect(ink.options).toMatchObject({ duration: 400, easing: INK_EASE, pseudoElement: '::after' });
    expect(ink.startTime).toBe(T0 + 350);
    expect(t.ink()).toBe('var(--st-done)');

    // The turn restarted the 2 s clock: a phase 1 s after it takes no mark of its own.
    await t.r.advance(1000);
    t.set('idle');
    expect(t.r.marks().map((a) => a.startTime)).toEqual([T0 + 350]);
    expect(t.r.allMarks().every((a) => a.startTime === T0 || a.startTime === T0 + 350)).toBe(true);
    expect(t.ink()).toBe('var(--st-idle)');

    // With no mark showing a turn sets its ink: there is nothing to ease from.
    t = await board('coding');
    t.set('done');
    expect(t.r.ink()).toHaveLength(0);
    expect(opacities(t.r.marks()[0])).toEqual([0, 0, 1, 0]);
  });

  it('T8 chains a burst on one card as the phone does: 0/150/300 ms is two rolls, never the middle reading', async () => {
    let t = await board('coding');
    t.set('testing');                                  // 0: rolls at once
    await t.r.advance(150);
    t.set('planning');                                 // 150: waits for the first to be 300 ms in
    let [ink, ...inks] = t.r.ink();
    expect(inks).toHaveLength(0);
    expect(ink.startTime).toBe(T0 + 300);
    expect(ink.options.fill).toBe('backwards');
    await t.r.advance(150);
    t.set('coding');                                   // 300: takes the waiting roll's place
    expect(t.words()).toEqual([
      ['coding', '', ''], ['coding', '2', 'var(--st-coding)'], ['testing', '1', 'var(--st-testing)'],
    ]);
    const [roll, ...rolls] = t.r.roll();
    expect(rolls).toHaveLength(0);
    expect(roll.startTime).toBe(T0);
    expect(roll.options.duration).toBe(700);
    expect(roll.frames[0].transform).toBe('translateY(200.000%)');
    const mid = roll.frames.find((f) => Math.abs((f.offset as number) - 3 / 7) < 1e-9)!;
    expect(Math.abs(y(mid) - 101.3)).toBeLessThan(0.5);
    expect(roll.frames.at(-1)!.transform).toBe('translateY(0.000%)');
    for (let i = 1; i < roll.frames.length; i += 1) expect(y(roll.frames[i])).toBeLessThanOrEqual(y(roll.frames[i - 1]));
    // Each keyframe is the two rolls' glides summed, a roll not yet set off counting a whole line.
    for (const f of roll.frames) {
      const ms = (f.offset as number) * 700;
      expect(y(f)).toBeCloseTo((2 - glide(ms / 400) - glide((ms - 300) / 400)) * 100, 2);
    }
    expect(new Set(t.r.allMarks().map((a) => a.startTime))).toEqual(new Set([T0]));
    expect(opacities(t.r.marks()[0])).toEqual([0, 0, 0.55, 0.55, 0]);
    [ink, ...inks] = t.r.ink();
    expect(inks).toHaveLength(0);
    expect(ink.startTime).toBe(T0 + 300);
    expect(t.ink()).toBe('var(--st-coding)');

    // 0/100/200/450 ms: rolls set off at 0, 300 and 600 ms, and the first has landed by the last.
    t = await board('coding');
    const running = () => t.r.roll().map((a) => [a.startTime, a.options.duration]);
    t.set('testing');
    expect(running()).toEqual([[T0, 400]]);
    await t.r.advance(100);
    t.set('planning');
    expect(running()).toEqual([[T0, 700]]);
    await t.r.advance(100);
    t.set('coding');
    expect(running()).toEqual([[T0, 700]]);
    await t.r.advance(250);
    t.set('testing');
    expect(running()).toEqual([[T0 + 300, 700]]);
    expect(t.words().map(([w, up]) => [w, up])).toEqual([['testing', ''], ['testing', '2'], ['coding', '1']]);
  });

  it('T9 lets a change unseen for 60 ms take the last roll\'s place, or undo it going back', async () => {
    let t = await board('coding');
    t.set('testing');
    await t.r.advance(30);
    t.set('planning');
    expect(t.r.roll().map((a) => a.options.duration)).toEqual([400]);
    expect(t.words().map(([w]) => w)).toEqual(['planning', 'coding']);

    t = await board('coding');
    t.set('testing');
    await t.r.advance(30);
    t.set('coding');
    expect(t.card().querySelectorAll('.reading-line.was')).toHaveLength(0);
    expect(t.r.roll()).toHaveLength(0);
    const [mark, ...marks] = t.r.marks();
    expect(marks).toHaveLength(0);
    expect(mark.startTime).toBe(T0);
    expect(opacities(mark)).toEqual([0, 0, 0.55, 0.55, 0]);
    expect(t.ink()).toBe('var(--st-coding)');

    // Back before a waiting roll sets off: that roll is undone and the first runs on.
    t = await board('coding');
    t.set('testing');
    await t.r.advance(100);
    t.set('planning');
    await t.r.advance(100);
    t.set('testing');
    expect(t.words().map(([w]) => w)).toEqual(['testing', 'coding']);
    expect(t.r.roll().map((a) => [a.startTime, a.options.duration])).toEqual([[T0, 400]]);
  });

  it('T10 holds a waiting glint\'s ink until its reading sets off, and eases it back when undone', async () => {
    const t = await board('done');
    t.set('coding');                                   // 0: a turn
    await t.r.advance(100);
    t.set('testing');                                  // 100: a glint whose reading waits for 300
    expect(t.ink()).toBe('var(--st-testing)');
    const [held, ...more] = t.r.ink();
    expect(more).toHaveLength(0);
    expect(held.frames).toEqual([{ borderColor: STUB_EDGE, offset: 0 }]);
    expect(held.startTime).toBe(T0 + 300);
    expect(held.options.fill).toBe('backwards');
    await t.r.advance(100);
    t.set('coding');                                   // 200: back, before it set off
    expect(held.cancelled).toBe(true);
    const [ink, ...inks] = t.r.ink();
    expect(inks).toHaveLength(0);
    expect(ink.frames).toEqual([{ borderColor: STUB_EDGE, offset: 0 }]);
    expect(ink.startTime).toBe(T0 + 200);
    expect(t.ink()).toBe('var(--st-coding)');
    expect(t.words().map(([w]) => w)).toEqual(['coding', 'done']);
    expect(new Set(t.r.allMarks().map((a) => a.startTime))).toEqual(new Set([T0]));
    expect(opacities(t.r.allMarks()[0])).toEqual([0, 0, 1, 0]);
  });

  it('T11 keeps a long burst bounded: three readings at most above the newest, and a strip of at most 1 s', async () => {
    const t = await board('coding');
    const cycle = ['testing', 'planning', 'coding'];
    for (let i = 0; i < 10; i += 1) {
      if (i) await t.r.advance(200);
      const status = cycle[i % 3];
      t.set(status);
      expect(t.card().querySelectorAll('.reading-line.was').length).toBeLessThanOrEqual(3);
      expect(t.words()[0][0]).toBe(status);
      for (const a of t.r.roll()) expect(a.options.duration as number).toBeLessThanOrEqual(1000);
    }
    // One mark for the burst: every later phase fell within its 2 s.
    expect(new Set(t.r.allMarks().map((a) => a.startTime))).toEqual(new Set([T0]));
    await t.r.advance(1100);
    expect(t.lines()).toHaveLength(1);
    expect(t.r.roll()).toHaveLength(0);
  });

  it('T12 carries a roll on through a repaint, on the new node, at its own times', async () => {
    const t = await board('coding');
    t.set('testing');
    const before = t.r.roll()[0];
    const ease = t.r.ease(t.card())[0];
    const mark = t.r.marks()[0];
    await t.r.advance(100);
    t.set('testing', { message: 'Running the suite' });     // the most common frame: its message alone
    const [after, ...rolls] = t.r.roll();
    expect(rolls).toHaveLength(0);
    expect(before.cancelled).toBe(true);
    expect(after.el).not.toBe(before.el);
    expect(after.el.isConnected).toBe(true);
    expect(after.startTime).toBe(before.startTime);
    expect(after.frames).toEqual(before.frames);
    expect(ease.cancelled).toBe(false);
    expect(mark.cancelled).toBe(false);
  });

  it('T13 lands without a repaint: the old reading leaves and the card keeps its nodes', async () => {
    const t = await board('coding');
    const s = session({ status: 'testing' });
    t.b.emit('session', s);
    const title = t.card().querySelector('[data-open]');
    await t.r.advance(400 + 34);
    expect(t.lines()).toHaveLength(1);
    expect(t.r.roll()).toHaveLength(0);
    expect(t.card().querySelector('[data-open]')).toBe(title);
    // The card's markup is its rest markup again: the same frame paints nothing.
    t.b.emit('session', s);
    expect(t.card().querySelector('[data-open]')).toBe(title);
  });

  it('T14 makes the mark again at its own start when its card moves section mid-change', async () => {
    vi.useFakeTimers();
    const b = await loadBoard({ media: {} });
    const r = motionRig(b);
    const { card } = reads(b);
    const ids = () => (b.$$('.card') as HTMLElement[]).map((c) => c.dataset.id);
    const mover = (over: Record<string, unknown>) => session({ id: 's9', name: 'Section mover', project: '', ...over });
    b.emit('machines', online());
    b.emit('snapshot', [
      session({ id: 'a1', name: 'API', project: 'acme-api', updatedAt: Date.now() - MIN }),
      mover({ status: 'planning' }),
    ]);
    expect(ids()).toEqual(['a1', 's9']);               // No project is last
    b.emit('session', mover({ status: 'coding' }));
    const [ease] = r.ease(card('s9'));
    const [mark] = r.marks();
    await r.advance(150);
    b.emit('session', mover({ status: 'coding', project: 'acme-api', message: 'moved' }));
    expect(ids()).toEqual(['s9', 'a1']);               // out of No project, above the card already there
    expect(mark.cancelled).toBe(true);
    const [again, ...marks] = r.marks();
    expect(marks).toHaveLength(0);
    expect(again).not.toBe(mark);
    expect(again.startTime).toBe(T0);
    expect(again.frames).toEqual(mark.frames);
    expect(ease.cancelled).toBe(false);
    expect(r.ease(card('s9'))).toEqual([ease]);
  });

  it('T15 draws what is not live news: a snapshot, a fetch, presence, the breakpoint, a hidden tab, a screen', async () => {
    vi.useFakeTimers();
    const b = await loadBoard({ media: {} });
    const r = motionRig(b);
    const { card } = reads(b);
    const other = (over: Record<string, unknown> = {}) => session({ id: 's2', name: 'Other', project: 'web', ...over });
    b.emit('machines', online());
    b.emit('snapshot', [session(), other()]);
    const atRest = (what: string) => {
      expect(r.played, what).toHaveLength(0);
      expect(b.$$('.entering'), what).toHaveLength(0);
      expect(bar().classList.contains('entering'), what).toBe(false);
      for (const c of b.$$('.card')) expect(c.querySelectorAll('.reading-line'), what).toHaveLength(1);
    };

    // A reconnect's snapshot, with a change of state and a card and section new on the board.
    b.emit('snapshot', [session({ status: 'testing' }), other(), session({ id: 's3', name: 'New', project: 'docs' })]);
    atRest('snapshot');
    expect(card().dataset.status).toBe('testing');
    expect(b.$$('h2.section-label')).toHaveLength(3);

    // A dismiss the server refuses: the fetch puts the card back, and brings another's new state.
    vi.stubGlobal('fetch', async (url: string, init?: { method?: string }) => {
      if (init?.method === 'DELETE') return { ok: false, status: 500, json: async () => ({}) };
      if (url.endsWith('/api/sessions')) {
        return { ok: true, status: 200, json: async () => [session({ id: 's3', name: 'New', project: 'docs' }), other({ status: 'done' })] };
      }
      return { ok: true, status: 200, json: async () => ({}) };
    });
    b.tap('s3', 'dismiss');
    expect(card('s3')).toBe(null);
    await b.settle();
    await b.settle();
    expect(card('s3')).not.toBe(null);
    expect(card('s2').dataset.status).toBe('done');
    atRest('a refused dismiss');

    // A frame in a hidden tab, and then presence and the breakpoint once it shows again.
    tabShows(b, false);
    b.emit('session', session({ status: 'planning' }));
    expect(card().dataset.status).toBe('planning');
    atRest('a hidden tab');
    tabShows(b);
    b.emit('machines', [{ id: 'm1', name: 'Studio', online: false }]);
    atRest('presence');
    b.setPhone(true);
    atRest('the breakpoint');

    // A session's screen over the board.
    location.hash = 'session/s2';
    await b.settle();
    await b.settle();
    expect(document.body.classList.contains('detail-open')).toBe(true);
    b.emit('session', other({ status: 'testing' }));
    b.emit('session', session({ id: 's4', name: 'Under the screen', project: 'zeta' }));
    expect(card('s2').dataset.status).toBe('testing');
    atRest('under a screen');
  });

  it('T16 under reduced motion rolls, eases and enters nothing, and holds a mark', async () => {
    const t = await board('coding', { media: { reduce: true } });
    t.set('testing');
    expect(t.r.roll()).toHaveLength(0);
    expect(t.r.ease(t.card())).toHaveLength(0);
    expect(t.lines()).toHaveLength(1);
    let [held, ...marks] = t.r.marks();
    expect(marks).toHaveLength(0);
    expect(held.startTime).toBe(T0);
    expect(opacities(held)).toEqual([0.55, 0.55, 0]);
    expect(offsets(held)).toEqual([0, 0.8, 1]);
    expect(held.options.duration).toBe(2000);

    await t.r.advance(3000);
    t.set('done');
    [held, ...marks] = t.r.marks();
    expect(marks).toHaveLength(0);
    expect(opacities(held)).toEqual([1, 1, 0]);
    expect(offsets(held)).toEqual([0, 0.9, 1]);
    expect(held.options.duration).toBe(3000);

    // Into BLOCKED: nothing; and the bar stands in its place, and goes from it.
    await t.r.advance(4000);
    const count = t.r.allMarks().length;
    t.set('blocked', { message: 'Approve: git push' });
    expect(t.r.allMarks()).toHaveLength(count);
    expect(t.lines()).toHaveLength(1);
    expect(bar().hidden).toBe(false);
    expect(bar().classList.contains('entering')).toBe(false);
    t.set('coding');
    expect(bar().hidden).toBe(true);
    expect(bar().classList.contains('leaving')).toBe(false);

    // A card new on the board, in a section new on the board.
    t.b.emit('session', session({ id: 's2', name: 'New', project: 'web' }));
    expect(t.card('s2').classList.contains('entering')).toBe(false);
    expect(t.b.$('h2[data-section="web"]')!.classList.contains('entering')).toBe(false);
    expect(t.r.roll()).toHaveLength(0);
    expect(t.r.played.some((a) => a.options.pseudoElement === undefined)).toBe(false);
  });

  it('T17 stops every card\'s motion where it was going, in place, the moment reduced motion is turned on', async () => {
    const t = await board('coding');
    const timers = vi.getTimerCount();
    t.set('testing');
    await t.r.advance(350);
    t.set('done');                                     // a turn over the showing phase: roll, ease, mark and ink
    const title = t.card().querySelector('[data-open]');
    await t.r.advance(30);
    expect(t.r.roll()).toHaveLength(1);
    expect(t.r.ease(t.card())).toHaveLength(1);
    expect(t.r.marks()).toHaveLength(1);
    expect(t.r.ink()).toHaveLength(1);
    expect(t.card().querySelectorAll('.reading-line.was').length).toBeGreaterThan(0);
    t.b.setMedia('reduce', true);
    expect(t.r.running()).toHaveLength(0);
    expect(t.words().map(([w]) => w)).toEqual(['done']);
    expect(t.card().querySelector('[data-open]')).toBe(title);
    expect(vi.getTimerCount()).toBe(timers);           // its landing goes with it
  });

  it('T18 marks a phase at 70% under more contrast, and a turn in full ink', async () => {
    const t = await board('coding', { media: { contrast: true } });
    t.set('testing');
    expect(opacities(t.r.marks()[0])).toEqual([0, 0, 0.7, 0.7, 0]);
    await t.r.advance(3000);
    t.set('done');
    expect(opacities(t.r.marks()[0])).toEqual([0, 0, 1, 0]);
  });

  it('T19 ends a roll when its card goes stale, and wakes a stale card by the iPhone\'s rule', async () => {
    // Going stale mid-roll: a frame that finds it old.
    let t = await board('coding');
    t.set('testing');
    await t.r.advance(100);
    t.set('testing', { updatedAt: Date.now() - 11 * MIN });
    expect(t.card().classList.contains('stale')).toBe(true);
    expect(t.r.running()).toHaveLength(0);
    expect(t.lines()).toHaveLength(1);

    const aged = { updatedAt: Date.now() - 14 * MIN };

    // Heard from again in the same state: its tint eases back, and nothing else moves.
    t = await board('coding', { over: aged });
    expect(t.card().classList.contains('stale')).toBe(true);
    t.set('coding');
    expect(t.card().classList.contains('stale')).toBe(false);
    expect(t.r.ease(t.card())).toHaveLength(1);
    expect(t.r.roll()).toHaveLength(0);
    expect(t.r.allMarks()).toHaveLength(0);
    expect(t.lines()).toHaveLength(1);

    // In another phase: the word drawn at once (a stale reading never rolls), the ease, a phase's mark.
    t = await board('coding', { over: aged });
    t.set('testing');
    expect(t.words()).toEqual([['testing', '', '']]);
    expect(t.r.roll()).toHaveLength(0);
    expect(t.r.ease(t.card())).toHaveLength(1);
    expect(opacities(t.r.marks()[0])).toEqual([0, 0, 0.55, 0.55, 0]);

    // In another lane: the same, with a turn's.
    t = await board('coding', { over: aged });
    t.set('done');
    expect(t.words()).toEqual([['done', '', '']]);
    expect(t.r.roll()).toHaveLength(0);
    expect(t.r.ease(t.card())).toHaveLength(1);
    expect(opacities(t.r.marks()[0])).toEqual([0, 0, 1, 0]);
  });

  it('T20 draws a change where there are no Web Animations, and keeps the roll and the mark where linear() is missing', async () => {
    let t = await board('coding', { rig: { noAnimate: true } });
    expect(() => t.set('testing')).not.toThrow();
    expect(t.r.played).toHaveLength(0);
    expect(t.card().dataset.status).toBe('testing');
    expect(t.card().classList.contains('status-testing')).toBe(true);
    expect(t.words()[0][0]).toBe('testing');
    await t.r.advance(400 + 34);
    expect(t.lines()).toHaveLength(1);

    t = await board('coding', { rig: { noLinear: true } });
    expect(() => t.set('testing')).not.toThrow();
    expect(t.r.roll()).toHaveLength(1);
    expect(t.r.ease(t.card())).toHaveLength(0);
    expect(t.r.marks()).toHaveLength(1);
  });

  it('T21 clears a card\'s landing when it leaves mid-roll', async () => {
    vi.useFakeTimers();
    const b = await loadBoard({ media: {} });
    motionRig(b);
    b.emit('machines', online());
    // Two cards: a board left empty starts a timer of its own.
    b.emit('snapshot', [session(), session({ id: 's2', name: 'Other' })]);
    const timers = vi.getTimerCount();
    b.emit('session', session({ status: 'testing' }));
    expect(vi.getTimerCount()).toBe(timers + 1);
    b.emit('remove', { id: 's1' });
    expect(vi.getTimerCount()).toBe(timers);
  });

  it('T22 starts two cards changed in one tick together', async () => {
    vi.useFakeTimers();
    const b = await loadBoard({ media: {} });
    const r = motionRig(b);
    b.emit('machines', online());
    b.emit('snapshot', [session(), session({ id: 's2', name: 'Other' })]);
    b.emit('session', session({ status: 'testing' }));
    b.emit('session', session({ id: 's2', name: 'Other', status: 'planning' }));
    expect(r.roll().map((a) => a.startTime)).toEqual([T0, T0]);
    expect(r.marks().map((a) => a.startTime)).toEqual([T0, T0]);
  });

  it('T23 rolls coding into WORKING as a phase, marked in working\'s ink', async () => {
    vi.useFakeTimers();
    const b = await loadBoard({ media: {} });
    const r = motionRig(b);
    const { card, words, ink } = reads(b);
    const items = [{ id: 'a1b2c3d4', n: 1, label: 'Watch the CI build', state: 'testing', activity: 'gh run watch 1841' }];
    const subtasks = (turnEnded: boolean) => ({ turnEnded, running: 1, blocked: 0, failed: 0, done: 2, items });
    b.emit('machines', online());
    b.emit('snapshot', [session({ subtasks: subtasks(false) })]);
    b.emit('session', session({ message: '1 subagent still running', subtasks: subtasks(true) }));
    expect(card().dataset.status).toBe('working');
    expect(r.roll()).toHaveLength(1);
    expect(words()).toEqual([['working', '', ''], ['coding', '1', 'var(--st-coding)']]);
    expect(r.marks().map(opacities)).toEqual([[0, 0, 0.55, 0.55, 0]]);
    expect(ink()).toBe('var(--st-working)');
  });

  it('T24 moves the needs-you bar only for a live frame in front of the reader', async () => {
    // A live first block rises in; its live answer leaves, gone at 400 ms.
    let t = await board('coding');
    t.set('blocked', { message: 'Approve: git push' });
    expect(bar().hidden).toBe(false);
    expect(bar().classList.contains('entering')).toBe(true);
    await t.r.advance(1000);
    t.set('coding');
    expect(bar().classList.contains('leaving')).toBe(true);
    await t.r.advance(399);
    expect(bar().hidden).toBe(false);
    await t.r.advance(1);
    expect(bar().hidden).toBe(true);
    expect(bar().classList.contains('leaving')).toBe(false);

    // A first block in a snapshot, in a hidden tab, or under reduced motion: in its place.
    t = await board('coding');
    t.b.emit('snapshot', [session({ status: 'blocked' })]);
    expect(bar().hidden).toBe(false);
    expect(bar().classList.contains('entering')).toBe(false);
    t = await board('coding');
    tabShows(t.b, false);
    t.set('blocked');
    expect(bar().hidden).toBe(false);
    expect(bar().classList.contains('entering')).toBe(false);
    t.set('coding');                                   // and answered there: gone at once
    expect(bar().hidden).toBe(true);
    expect(bar().classList.contains('leaving')).toBe(false);
    t = await board('coding', { media: { reduce: true } });
    t.set('blocked');
    expect(bar().hidden).toBe(false);
    expect(bar().classList.contains('entering')).toBe(false);

    // Answered by a snapshot: gone at once, and its focus handed on first.
    t = await board('blocked');
    bar().focus();
    let hiddenWhenHanded: boolean | null = null;
    document.addEventListener('focus', () => { hiddenWhenHanded = bar().hidden; }, true);
    t.b.emit('snapshot', [session({ status: 'coding' })]);
    expect(document.activeElement).toBe(t.card().querySelector('[data-open]'));
    expect(hiddenWhenHanded).toBe(false);
    expect(bar().hidden).toBe(true);
    expect(bar().classList.contains('leaving')).toBe(false);
  });

  it('T25 draws a status it does not know, and moves the session screen\'s rows only for a live frame', async () => {
    let t = await board('coding');
    t.set('mystery');
    expect(t.r.played).toHaveLength(0);
    expect(t.words()).toEqual([['mystery', '', '']]);
    t.set('testing');                                  // and out of it again
    expect(t.r.played).toHaveLength(0);
    expect(t.lines()).toHaveLength(1);

    // The screen's subtask rows.
    const item = (n: number, state: string) => ({ id: String(n).repeat(8), n, label: `agent ${n}`, state, activity: '' });
    const live = ['planning', 'coding', 'testing'];
    const subtasks = (items: Array<ReturnType<typeof item>>, done: number) => ({
      turnEnded: false,
      running: items.filter((x) => live.includes(x.state)).length,
      blocked: items.filter((x) => x.state === 'blocked').length,
      failed: 0,
      done,
      items,
    });
    t = await board('coding', { over: { subtasks: subtasks([item(1, 'coding'), item(2, 'testing')], 1) } });
    t.b.tap('s1', 'open');
    await t.b.settle();
    await t.b.settle();
    const screenRows = () => document.querySelectorAll('#dv-subs .sub');
    const moving = () => [...document.querySelectorAll('#dv-subs .entering, #dv-subs .changed, #dv-subs .ticked')];
    expect(screenRows()).toHaveLength(2);
    expect(moving()).toHaveLength(0);
    // A reconnect's snapshot: one row starts, one is blocked, one more is done. Drawn.
    t.b.emit('snapshot', [session({
      status: 'blocked', subtasks: subtasks([item(1, 'coding'), item(2, 'blocked'), item(3, 'planning')], 2),
    })]);
    expect(screenRows()).toHaveLength(3);
    expect(moving()).toHaveLength(0);
    // A live frame with the tab showing moves its news, as it always has.
    t.b.emit('session', session({
      status: 'blocked', subtasks: subtasks([item(1, 'blocked'), item(2, 'blocked'), item(3, 'planning'), item(4, 'coding')], 3),
    }));
    const row = (n: number) => document.querySelector(`#dv-subs [data-sub="${String(n).repeat(8)}"]`)!;
    expect(row(4).classList.contains('entering')).toBe(true);
    expect(row(1).classList.contains('changed')).toBe(true);
    expect(document.querySelector('#dv-subs .ss-done .n')!.classList.contains('ticked')).toBe(true);
  });
});
