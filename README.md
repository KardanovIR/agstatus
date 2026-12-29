# AgStatus

**Live status board + push alerts for your coding agents — see every Claude Code and Codex session at a glance.**

[![CI](https://github.com/KardanovIR/agstatus/actions/workflows/ci.yml/badge.svg)](https://github.com/KardanovIR/agstatus/actions/workflows/ci.yml)
[![Secret scan](https://github.com/KardanovIR/agstatus/actions/workflows/gitleaks.yml/badge.svg)](https://github.com/KardanovIR/agstatus/actions/workflows/gitleaks.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

<p align="center">
  <img src="docs/screenshots/ios-welcome.png" width="230" alt="AgStatus iOS — setup screen, with the option to try the demo board">
  <img src="docs/screenshots/ios-board.png" width="320" alt="The iPhone board with six plan meters, an approval request, and a button to bring the session to the front on its computer">
  <img src="docs/screenshots/ios-usage.png" width="230" alt="Daily tokens and plan use on separate charts, followed by each project’s share of total tokens">
</p>

## How it works

A tiny hook posts a webhook every time your agent starts a session, edits a
file, runs tests, or needs your input — the same dependency-free script plugs
into both Claude Code's hooks and OpenAI Codex's lifecycle hooks. The server
keeps a live board of every session — color-coded
`idle / planning / coding / testing / blocked / done` — and streams changes to
the web dashboard and the iOS app over Server-Sent Events. When an agent
transitions into `blocked`, the server pushes a notification to your phone,
so you step away from the keyboard without losing the thread.

## Get started in 60 seconds

1. **Get the board on your phone** — the AgStatus iOS app, from the App
   Store (or open `ios/AgStatus.xcodeproj` in Xcode and run it — a simulator
   build needs no signing). No iPhone? Your board URL works in any browser.
2. **Wire up your machine** — macOS and Linux:

   ```bash
   curl -fsSL https://agstatus.online/install.sh | sh
   ```

   Windows (PowerShell 5.1 or newer):

   ```powershell
   irm https://agstatus.online/install.ps1 | iex
   ```

   One command: unpacks the CLI under `~/.agstatus` (no `sudo`, nothing
   system-wide), creates a private board on the hosted instance, installs a
   dependency-free Node hook, registers it in `~/.claude/settings.json` (with
   a backup) — and in `~/.codex/hooks.json` when Codex is detected — then
   prints your board URL plus a QR code to open it on your phone. (Codex asks
   you to trust the hook: in Codex Desktop under Settings → Hooks, in the
   Codex CLI with `/hooks` — and again after an upgrade that changes the hook
   command, or Codex silently stops firing it.)
   Re-run the same command to upgrade: it keeps this machine's server,
   `--minimal` and webhook secret (only `--no-codex` has to be given again).
   On macOS it also sets up [Focus](docs/design/focus-protocol.md) — it
   prints exactly what that sends, and `--no-focus` turns it off, for later
   runs too.

   Claude Code-only machines can skip the CLI entirely and use the
   [plugin](docs/hooks.md#claude-code-plugin): `/plugin marketplace add
   KardanovIR/agstatus`, `/plugin install agstatus@agstatus`,
   `/agstatus:setup`.

3. **Start a Claude Code session** — a card appears on the board and follows
   the agent through `planning → coding → testing → done` as it works, landing
   on `done` each time it hands back to you.

Created the board in the app first? Pair your machine to it with a code:
`curl -fsSL https://agstatus.online/install.sh | sh -s -- --code XXXX-XXXX`.
Details in [docs/hooks.md](docs/hooks.md).

## Features

- **Claude Code + OpenAI Codex** — one hook script speaks both tools'
  hook systems; sessions from both land on the same board.
- **Live board** — SSE-streamed updates, no polling, no refresh.
- **A section per project** — sessions are grouped by the folder each one
  started in, one labelled section per project, in name order. A session that
  runs `cd` keeps its card where it was, and every card carries its agent's
  mark. See [docs/hooks.md](docs/hooks.md#card-names-and-projects).
- **The needs-you bar** — while anything is blocked, one bar along the bottom
  edge names the session and its project. Press it and that card comes into
  view, ringed for two seconds. Press again for the next one. On iOS,
  **Show session** finds the card. **Bring to front** raises the window on
  the named computer, where you review the request.
- **Subagents on the card** — each running subagent of a session (Agent
  tool, background, workflow, Codex sub-agent) is a row on its parent's card:
  what it was asked to do, what it is doing, its state. One waiting on approval
  turns the card blocked and names itself; background ones keep the card from
  reading done until they have finished. On the web board and in the phone
  apps, since 1.7.0. See [docs/hooks.md](docs/hooks.md#subagents).
- **No accounts** — a board is a capability URL with an unguessable token,
  like a Slack webhook. The server stores only a hash of it.
- **Push when blocked** — APNs notification the moment an agent needs you;
  opt-in per device for `done` too.
- **QR pairing** — the CLI prints a QR to open your board on the phone; the
  app hands out short-lived codes to pair more machines.
- **Plan-limit bars** — one block per agent, up to three across: the session
  and weekly windows for Claude and for Codex, including per-model caps, each
  with the time until it resets. Read locally; only percentages are sent.
- **Where the tokens went** — tap a limit block to see thirty days of daily
  token counts, plan limits and each project's share of the total. On iOS,
  the two charts use the same dates. Cards carry their own session's total.
- **Session history** — in the app, every status change and command for a
  session, timestamped.
- **Streaks** — a day counter with a wood → platinum ladder, so a long run of
  active days is visible. On iOS, blocked sessions take the streak's place
  until the requests are resolved.
- **Demo mode** — try the iOS app with fake sessions, no server, no data sent.
- **Privacy switch** — `--minimal` sends tool names only, never command text,
  names cards after their folder, never a Claude session's title (which is
  generated from your prompts), and numbers subagents ("Subagent 1") instead
  of describing them.
- **Focus (opt-in)** — tap a session on the board to bring its terminal to
  the front on the machine running it; see
  [docs/design/focus-protocol.md](docs/design/focus-protocol.md).
- **Focus keys** — `agstatus focus <n>` brings the n-th session's window
  forward, so a hotkey (or a macro pad's n-th button) does it without reaching
  for the phone. `agstatus keys` prints the config for skhd or Karabiner; see
  [docs/focus-keys.md](docs/focus-keys.md).
- **Self-hostable** — one Node process, optional PostgreSQL persistence, Docker image,
  bundled TLS proxy. Single-user and multi-tenant modes.
- **MIT licensed** — server, dashboard, CLI, and apps.

## Self-hosting

[![The AgStatus web board: plan-limit blocks for Claude and Codex headed with their session counts, a count of sessions per state, then sessions grouped by project — coding and done cards in acme-api, each with its state icon, agent mark and age, and a blocked one in AgStatus — and along the bottom the needs-you bar, counting four blocked sessions and naming the first](docs/dashboard.webp)](docs/self-hosting.md)

```bash
docker run -d -p 3000:3000 ghcr.io/kardanovir/agstatus
```

(The image is published from tagged releases; to build it yourself, clone the
repo and `docker compose up -d --build`.) Persistence, TLS via the bundled
Caddy profile, multi-tenant mode, push-notification setup, and the full
environment-variable reference are in **[docs/self-hosting.md](docs/self-hosting.md)**.

## Project layout

```
claude-status/
├── src/              # Server: Express + SSE + PostgreSQL store + APNs push (TypeScript)
├── public/           # Web dashboard: vanilla JS, no build step
├── cli/              # `agstatus` setup CLI + the Node hook it installs
├── hooks/            # Original bash hook for manual setup (deprecated)
├── ios/              # AgStatus: native SwiftUI app (+ legacy ClaudeStatus WebView app)
├── android/          # AgStatus: native Jetpack Compose client (not published yet)
├── integrations/     # Original Android WebView wrapper (deprecated)
├── deploy/           # Caddyfile for the TLS compose profile
├── test/             # Server test suite (Vitest)
├── docs/             # Guides, API reference, privacy policy, screenshots
├── Dockerfile        # Multi-arch image (published as ghcr.io/kardanovir/agstatus)
└── docker-compose.yml
```

## Documentation

- [Self-hosting guide](docs/self-hosting.md) — quick start, env vars, TLS, push setup
- [HTTP API reference](docs/api.md) — webhook, workspaces, pairing, devices, SSE
- [Claude Code integration](docs/hooks.md) — the installer, event mapping, manual setup
- [Focus support](docs/focus-support.md) — exactly what a tap reaches in each terminal
- [Focus keys](docs/focus-keys.md) — bind a key per agent, and wire up a macro keypad
- [Privacy policy](https://agstatus.online/privacy) — what the hosted instance stores and for how long ([mirror](docs/privacy.md))
- [Contributing](CONTRIBUTING.md) · [Security policy](SECURITY.md)

### Other ways in

The [Claude Code plugin](docs/hooks.md#claude-code-plugin) is a separate,
fully supported channel — no installer, no terminal, Claude Code only.

AgStatus used to ship through npm and a Homebrew tap; neither gets new
releases now, and [the tap](https://github.com/KardanovIR/homebrew-tap) is
archived. Nothing was unpublished, though: `agstatus@1.3.0` stays resolvable on
the npm registry and the archived formula still resolves to it, so an
`npx agstatus init` or a `brew install kardanovir/tap/agstatus` in an old
script or somebody's notes still runs and still works — it just installs 1.3.0
instead of the current release. Re-run the installer to move a machine onto
current.

## License

[MIT](LICENSE) © Inal Kardanov.

AgStatus is an independent open-source project that works with Claude Code's
and OpenAI Codex's hook systems. It is not affiliated with or endorsed by
Anthropic or OpenAI.
