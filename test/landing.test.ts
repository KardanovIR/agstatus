import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import fs from 'fs';
import path from 'path';
import { JSDOM } from 'jsdom';

const read = (file: string) => fs.readFileSync(path.resolve(__dirname, '..', 'public', file), 'utf8');
const html = read('landing.html');
const marks = read('marks.js');

describe('landing page controls', () => {
  let dom: JSDOM;
  const get = (selector: string) => dom.window.document.querySelector<HTMLElement>(selector)!;

  beforeEach(() => {
    dom = new JSDOM(html, { runScripts: 'outside-only' });
    const { window } = dom;
    // Start the demo paused and keep requests inside this window.
    Object.assign(window, {
      matchMedia: () => ({ matches: true }),
      fetch: async () => new Response('{}', { status: 429 }),
    });
    window.eval(marks);
    window.eval(get('script:not([src])').textContent!);
  });

  afterEach(() => dom.window.close());

  it('reveals and hides usage alongside the disclosure state', () => {
    const toggle = get('[aria-controls="usage"]');
    expect(get('#usage').hidden).toBe(true);
    for (const expanded of [true, false]) {
      toggle.click();
      expect(toggle.getAttribute('aria-expanded')).toBe(String(expanded));
      expect(get('#usage').hidden).toBe(!expanded);
    }
  });

  it('Show locates the blocked session in the demo', () => {
    const blocked = get('#cards .status-blocked');
    blocked.scrollIntoView = vi.fn();
    get('#needs').click();
    expect(blocked.scrollIntoView).toHaveBeenCalled();
    expect(get('#cards .located')).toBe(blocked);
  });

  it('shows only the selected phone screenshot', () => {
    for (const id of ['screen-history', 'screen-usage', 'screen-board']) {
      const button = get(`[aria-controls="${id}"]`);
      button.click();
      expect(get('.screen-switch [aria-pressed="true"]')).toBe(button);
      const visible = dom.window.document.querySelectorAll('.phone img:not([hidden])');
      expect(Array.from(visible, (image) => image.id)).toEqual([id]);
    }
  });

  it('keeps the install commands in sync from either platform selector', () => {
    get('[data-tab="windows"]').click();
    expect(get('[data-os="windows"]').getAttribute('aria-pressed')).toBe('true');
    expect(get('#cmd-text').textContent).toBe(get('[data-pane="windows"]').textContent);
    get('[data-os="posix"]').click();
    expect(get('[data-tab="posix"]').getAttribute('aria-pressed')).toBe('true');
    expect(get('[data-pane="posix"]').hidden).toBe(false);
  });

  it.each(['.intro', '.close'])('reports a refusal beside the %s button', async (section) => {
    const button = get(`${section} button[id^="create-board"]`);
    button.click();
    const error = get(`${section} [role="alert"]`);
    await vi.waitFor(() => expect(error.textContent).toContain('Too many boards'));
    expect(button.getAttribute('aria-describedby')).toBe(error.id);
    expect(get(section === '.intro' ? '.close .err' : '.intro .err').textContent).toBe('');
  });
});
