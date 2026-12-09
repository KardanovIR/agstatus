import { describe, it, expect } from 'vitest';
import fs from 'fs';
import path from 'path';
import request from 'supertest';
import { makeApp, createWorkspace } from './helpers';

describe('static pages', () => {
  it('serves the landing page at / in multi-tenant mode', async () => {
    const { app } = makeApp({ multiTenant: true });
    const res = await request(app).get('/').expect(200);
    expect(res.headers['content-type']).toMatch(/text\/html/);
    // The hero offers both one-liners; a script picks which one is shown first.
    expect(res.text).toContain('curl -fsSL https://agstatus.online/install.sh | sh');
    expect(res.text).toContain('irm https://agstatus.online/install.ps1 | iex');
    // The landing page, not the board shell.
    expect(res.text).not.toContain('/app.js');
  });

  it('serves the dashboard at / in legacy mode', async () => {
    const { app } = makeApp({ multiTenant: false });
    const res = await request(app).get('/').expect(200);
    expect(res.headers['content-type']).toMatch(/text\/html/);
    // Legacy root is the board itself.
    expect(res.text).toContain('/app.js');
  });

  it('serves the board shell at /w/<token>, not the landing page', async () => {
    const { app } = makeApp({ multiTenant: true });
    const token = await createWorkspace(app);
    const res = await request(app).get(`/w/${token}`).expect(200);
    expect(res.text).toContain('/app.js');
  });

  it('serves the privacy policy at /privacy in both modes', async () => {
    for (const multiTenant of [true, false]) {
      const { app } = makeApp({ multiTenant });
      const res = await request(app).get('/privacy').expect(200);
      expect(res.headers['content-type']).toMatch(/text\/html/);
      expect(res.text).toContain('Privacy Policy');
    }
  });

  it('serves the generated docs page at /docs in both modes', async () => {
    for (const multiTenant of [true, false]) {
      const { app } = makeApp({ multiTenant });
      const res = await request(app).get('/docs').expect(200);
      expect(res.headers['content-type']).toMatch(/text\/html/);
      // One section per source doc, wired to the in-page nav.
      for (const id of ['hooks', 'self-hosting', 'api']) {
        expect(res.text).toContain(`id="${id}"`);
      }
    }
  });

  // Every page is one palette now. Before this, landing.html, privacy.html and
  // the template inside scripts/build-docs.js each carried their own copy of
  // fourteen hex values, and a visitor walking from the marketing page to the
  // board watched the ground, the type and the accent all change underneath
  // them. The only durable guard is that none of them declares a palette.
  describe('one design system across every public page', () => {
    const PAGES = ['/', '/privacy', '/docs'] as const;

    // The pre-1.5 palette: six unmodified Tailwind defaults and the greys
    // around them. tokens.css exists to make these unnecessary.
    const RETIRED = [
      '#0b0d12', '#151923', '#1a1f2c', '#232836', '#e6e8ee', '#8a91a4', '#5b6278',
      '#6b7280', '#3b82f6', '#a855f7', '#f59e0b', '#ef4444', '#10b981',
    ];

    it('every page loads the shared tokens rather than declaring its own', async () => {
      const { app } = makeApp({ multiTenant: true });
      for (const path of PAGES) {
        const res = await request(app).get(path).expect(200);
        expect(res.text, `${path} must link tokens.css`).toContain('href="/tokens.css"');
        // A `:root {` in the page means a second palette has crept back in.
        expect(res.text, `${path} must not declare its own :root block`).not.toMatch(/:root\s*\{/);
      }
    });

    it('no page carries a retired hex literal', async () => {
      const { app } = makeApp({ multiTenant: true });
      for (const path of PAGES) {
        const res = await request(app).get(path).expect(200);
        for (const hex of RETIRED) {
          expect(res.text.toLowerCase(), `${path} still contains ${hex}`).not.toContain(hex);
        }
      }
    });

    // npm and the Homebrew tap get no new releases; `agstatus@1.3.0` stays
    // resolvable, so a link there silently hands someone a build from before
    // Focus and per-project token totals existed.
    it('no page links the retired npm package', async () => {
      const { app } = makeApp({ multiTenant: true });
      for (const path of PAGES) {
        const res = await request(app).get(path).expect(200);
        expect(res.text, `${path} links npm`).not.toContain('npmjs.com');
      }
    });

    // The one that would have caught card.css and marks.js going missing: a
    // page that references an asset the server does not serve is a page that
    // renders unstyled, and nothing else in this suite looks at the <head>.
    it('serves every stylesheet, script and image the pages reference', async () => {
      const { app } = makeApp({ multiTenant: true });
      for (const path of PAGES) {
        const res = await request(app).get(path).expect(200);
        const refs = [...res.text.matchAll(/(?:href|src)="(\/[^"]+\.(?:css|js|webp|png|svg|woff2))"/g)]
          .map((m) => m[1]);
        expect(refs.length, `${path} references no assets at all`).toBeGreaterThan(0);
        for (const ref of new Set(refs)) {
          await request(app).get(ref).expect(200);
        }
      }
    });
  });

  // A card's meta line is the one row where user-supplied text shares space
  // with fixed facts. Every item in it is `flex: none` except the machine and
  // project names, so without these two rules they absorb the whole shortfall:
  // on a 320px card carrying an agent, a machine, a project, an age and a
  // token count, "mini" rendered FOUR PIXELS wide, between two separators that
  // stayed put. jsdom has no layout engine and could not have caught it, so
  // this asserts the contract instead.
  describe('the card meta line cannot crush its own text', () => {
    const css = fs.readFileSync(path.resolve(__dirname, '..', 'public', 'card.css'), 'utf8');
    const rule = (selector: string) => {
      const m = new RegExp(`\\n\\${selector} \\{([^}]*)\\}`).exec(css);
      if (!m) throw new Error(`no rule for ${selector} in card.css`);
      return m[1];
    };

    it('.meta wraps instead of shrinking its children', () => {
      expect(rule('.meta')).toMatch(/flex-wrap:\s*wrap/);
    });

    it('.host and .proj keep a minimum width', () => {
      for (const sel of ['.host', '.proj']) {
        expect(rule(sel), `${sel} needs a min-width floor`).toMatch(/min-width:\s*[1-9]/);
      }
    });

    // The same trap one row down. A subagent's label is prompt text with a p90
    // of 52 characters; uncapped, it takes the whole row and the activity —
    // the live part, the reason the row exists — renders zero pixels wide.
    it('a subagent label leaves the activity a share of its row', () => {
      expect(rule('.sub-label')).toMatch(/max-width:\s*58%/);
      expect(rule('.sub-act')).toMatch(/min-width:\s*0/);
    });
  });

  // Cards keep their own height only while one of them shows subagent rows.
  // That is the board's grid, and the landing page loads card.css without
  // board.css precisely so it does not inherit the board's page: a rule in
  // card.css would reach a page that never draws a subagent.
  it('scopes the subagent grid alignment to the board', () => {
    const read = (f: string) => fs.readFileSync(path.resolve(__dirname, '..', 'public', f), 'utf8');
    expect(read('board.css')).toMatch(/\n#grid\.has-subs \{\s*align-items:\s*start;\s*\}/);
    expect(read('card.css')).not.toContain('has-subs');
    // And never unconditionally: a board with no subagents keeps its rows.
    expect(read('card.css')).not.toMatch(/\n\.grid \{[^}]*align-items/);
    expect(read('board.css')).not.toMatch(/\n(?:#grid|\.grid) \{[^}]*align-items/);
  });

  // A stale card was the whole card at 0.62 opacity: over the ground its
  // message measured 3.42:1 and its meta line 2.61:1, under AA on a card that
  // is still a control. The board-script tests see the class but jsdom draws
  // nothing, so this holds the stylesheets to what the class must draw.
  describe('a stale card keeps its words and moves on no clock', () => {
    const read = (file: string) => fs.readFileSync(path.resolve(__dirname, '..', 'public', file), 'utf8')
      .replace(/\/\*[\s\S]*?\*\//g, '');   // comments name the old fade; only rules count
    const card = read('card.css');
    const board = read('board.css');
    const rule = (css: string, selector: string) => {
      const m = new RegExp(`\\n${selector.replace(/\./g, '\\.')} \\{([^}]*)\\}`).exec(css);
      if (!m) throw new Error(`no rule for ${selector}`);
      return m[1];
    };

    it('fades nothing', () => {
      let rules = 0;
      for (const css of [card, board]) {
        for (const m of css.matchAll(/([^{}]*\.stale[^{}]*)\{([^}]*)\}/g)) {
          rules += 1;
          expect(m[2], `${m[1].trim()} must not fade`).not.toMatch(/opacity|filter/);
        }
      }
      expect(rules).toBeGreaterThan(0);
    });

    it('is drawn on the plain card surface and the plain edge', () => {
      const r = rule(card, '.card.stale');
      expect(r).toMatch(/background:\s*var\(--ink-900\)/);
      expect(r).toMatch(/border-color:\s*var\(--ink-800\)/);
    });

    // A change of state is eased by app.js on the card itself, from the
    // colours it showed, so no rule gives the card a transition or an
    // animation of its own: the clock flipping .stale is drawn. What a change
    // of state moves is laid out here, at rest exactly the card: the
    // reading's window one line tall, the readings a roll still shows above
    // it, and the edge's mark over the card's own edge, transparent.
    it('moves its surface only for a change of state, never for the clock', () => {
      expect(rule(card, '.card')).not.toMatch(/transition/);
      expect(board).not.toContain('@keyframes state-change');
      expect(board).not.toContain('.card.changed');
      expect(rule(board, '.reading')).toMatch(/overflow-y:\s*clip;/);
      const was = rule(board, '.reading-line.was');
      expect(was).toMatch(/position:\s*absolute;/);
      expect(was).toMatch(/top:\s*calc\(-100% \* var\(--up\)\);/);
      const mark = rule(board, '.card::after');
      expect(mark).toMatch(/inset:\s*-1px;/);
      expect(mark).toMatch(/border-radius:\s*inherit;/);
      expect(mark).toMatch(/pointer-events:\s*none;/);
      expect(mark).toMatch(/opacity:\s*0;/);
      // The colours ease on the card itself: no layer under it to fade.
      expect(board).not.toContain('.card::before');
      expect(board).not.toMatch(/isolation/);
      // Forced colours paint every state alike: the mark is the system's
      // highlight, which an ink easing on it cannot repaint.
      const forced = /\n@media \(forced-colors: active\) \{\s*\.card::after \{([^}]*)\}\s*\}/.exec(board);
      expect(forced).not.toBe(null);
      expect(forced![1]).toMatch(/border:\s*2px solid Highlight;/);
      expect(forced![1]).toMatch(/border-color:\s*Highlight !important;/);
      // Reduced motion is the blanket it was: Web Animations are out of its
      // reach, which is what keeps a held mark under it.
      expect(board).toContain(`@media (prefers-reduced-motion: reduce) {
  *,
  *::before,
  *::after {
    animation-duration: 0.01ms !important;
    animation-iteration-count: 1 !important;
    transition-duration: 0.01ms !important;
  }
}`);
      // But for the card and its mark, which take no transition under it: its
      // 0.01ms one drew the old surface and edge, and the mark in the old ink
      // at its held strength, in the frame that drew a change.
      expect(board).toMatch(
        /\n@media \(prefers-reduced-motion: reduce\) \{\s*\.card,\s*\.card::after \{\s*transition: none !important;\s*\}\s*\}/,
      );
    });
  });

  // The marks carry state without colour, and in px they stayed 15 while the
  // words beside them grew: at 250% text a mark was a third of its word's
  // height. Every glyph that carries state or labels a control is sized in rem.
  describe('marks and icons grow with the text', () => {
    const read = (file: string) => fs.readFileSync(path.resolve(__dirname, '..', 'public', file), 'utf8')
      .replace(/\/\*[\s\S]*?\*\//g, '');
    const sheets = { 'card.css': read('card.css'), 'board.css': read('board.css'), 'shell.css': read('shell.css') };
    // Not the timeline's hairline (.tl-gutter::before): a rule, and 2px on purpose.
    const GLYPHS = /-mark\b|\bsvg\b|\.dot\b|\.conn-dot\b|\.tl-dot\b/;

    it('sizes none of them in px', () => {
      let checked = 0;
      for (const [name, css] of Object.entries(sheets)) {
        for (const m of css.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
          const selector = m[1].trim();
          if (!GLYPHS.test(selector) || !/\b(width|height|margin-top|top|bottom)\s*:/.test(m[2])) continue;
          checked += 1;
          for (const decl of m[2].split(';')) {
            if (!/^\s*(min-|max-)?(width|height|margin-top|top|bottom)\s*:/.test(decl)) continue;
            // Fixed pixels alone are what stays put. A calc() with a term in
            // the text's own units, calc(6px + 0.54545em), grows with it.
            const fixed = /\d+px/.test(decl) && !/\d(?:\.\d+)?(?:r?em|ch|ex)\b/.test(decl);
            expect(fixed, `${name} ${selector}: ${decl.trim()}`).toBe(false);
          }
        }
      }
      expect(checked).toBeGreaterThanOrEqual(7);
    });
  });

  // A window's column in the table of days is headed by its key: its mark,
  // 12px, while it has a single reading, then a 26px sample of its line from
  // the day a second reading lands. Heads that wide set the column's width,
  // so the column was 14px narrower on its first day than ever after. In the
  // table the mark takes up a sample's width, with the room it does not fill
  // before it. jsdom lays nothing out, so this pins the rule and its tie to
  // the sample's width in app.js.
  it("heads a first-day column in the table of days as wide as a line's", () => {
    const app = fs.readFileSync(path.resolve(__dirname, '..', 'public', 'app.js'), 'utf8');
    const keyW = Number(/\bconst KEY_W = (\d+);/.exec(app)?.[1]);
    expect(keyW, 'app.js no longer declares KEY_W').toBeGreaterThan(0);
    const shell = fs.readFileSync(path.resolve(__dirname, '..', 'public', 'shell.css'), 'utf8')
      .replace(/\/\*[\s\S]*?\*\//g, '');
    const decl = (selector: string, property: string) => {
      const body = new RegExp(`\\n${selector.replace(/\./g, '\\.')} \\{([^}]*)\\}`).exec(shell)?.[1];
      return new RegExp(`(?:^|;)\\s*${property}:\\s*([^;]+?)\\s*(?:;|$)`).exec(body ?? '')?.[1];
    };
    const own = decl('.dv-swatch-mark', 'width');
    expect(own, 'shell.css has no width for .dv-swatch-mark').toBeDefined();
    // The room a sample takes that the mark does not, before the mark: mark
    // and room together are the sample's width, or the mark's own past it.
    expect(decl('.dv-table .dv-swatch-mark', 'margin-left')).toBe(`max(0px, ${keyW}px - ${own})`);
  });

  // A session screen's history, or why there is none, and the note under it
  // were children of .detail, spaced by its gap. The subtasks section moved
  // them into a part of their own; without the same gap there, every screen
  // (with subagents or without) lost the air above its note. jsdom has no
  // layout, so this asserts the contract.
  it('spaces the session timeline as the detail spaced it', () => {
    const css = fs.readFileSync(path.resolve(__dirname, '..', 'public', 'shell.css'), 'utf8');
    const rule = (selector: string) => {
      const m = new RegExp(`\\n\\${selector} \\{([^}]*)\\}`).exec(css);
      if (!m) throw new Error(`no rule for ${selector} in shell.css`);
      return m[1];
    };
    const gap = (selector: string) => /\bgap:\s*([^;]+);/.exec(rule(selector))?.[1];
    expect(rule('.dv-timeline')).toMatch(/display:\s*flex/);
    expect(rule('.dv-timeline')).toMatch(/flex-direction:\s*column/);
    expect(gap('.detail')).toBeTruthy();
    expect(gap('.dv-timeline')).toBe(gap('.detail'));
  });

  // The install one-liners are the documented way in, so both routes have to
  // work on a self-hosted board too — not only on the hosted instance.
  it('serves the install scripts in both modes', async () => {
    for (const multiTenant of [true, false]) {
      const { app } = makeApp({ multiTenant });

      const sh = await request(app).get('/install.sh').expect(200);
      // text/plain so a browser renders the script instead of downloading it;
      // express.static would have answered application/x-sh.
      expect(sh.headers['content-type']).toBe('text/plain; charset=utf-8');
      expect(sh.headers['cache-control']).toBe('public, max-age=300');
      expect(sh.text).toContain('#!/bin/sh');

      const ps1 = await request(app).get('/install.ps1').expect(200);
      expect(ps1.headers['content-type']).toBe('text/plain; charset=utf-8');
      expect(ps1.headers['cache-control']).toBe('public, max-age=300');
      // Windows PowerShell 5.1 is the floor, so the script must not be empty
      // and must look like PowerShell rather than a shell script.
      expect(ps1.text).toMatch(/\$[A-Za-z_]/);
    }
  });
});
