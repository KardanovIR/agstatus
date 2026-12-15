# App Store listing for AgStatus 1.8.0 (build 10)

## What’s New

```text
Tap “Show session” to jump to a blocked card, then “Show next” to check the others. Blocked cards make the approval request easier to read. With Focus set up, bring the window to the front on your computer and review it there.

• All plan meters stay on the board. Tap an agent’s usage for separate charts of daily tokens and plan usage, plus each project’s share of total tokens.
• If usage or session history fails to load, tap “Retry” without leaving the screen.
• Removing a session and its history now asks for confirmation. The agent keeps running.
• Setup has separate steps for new and existing boards. Text fits better at larger sizes, and subagent rows are easier to tap.
```

## Description

```text
AgStatus turns your iPhone or iPad into a live status board for the AI coding agents running on your computer.

An agent can spend minutes running tests, then quietly stop to ask your permission. AgStatus shows what each session is doing, when it last reported in, and which ones need you.

HOW IT WORKS
A small open-source hook on your computer posts an update whenever an agent starts a session, edits a file, runs tests, or needs your input. Create a new board in the app and follow the steps to pair your computer. Already have a board? Scan its setup QR code or paste its private link. No account, sign-up, or email address required.

ON THE BOARD
• Sessions grouped by project, each under its own label, with the cards two across where an iPad has room
• One card per session, with a label and symbol for its current state
• The last thing the agent reported — the file it is editing, the test command it ran, the approval it is waiting for
• Running subagents appear on the card with their tasks and progress. A subagent waiting for approval marks the whole session as blocked
• Blocked cards stand out with a tinted background. A quiet session shows a “?” and says how long it has been silent
• The bottom bar names a blocked session and its project. Tap “Show session” to find its card, then “Show next” to move through the others
• Live updates stream in as sessions change
• With Focus set up, bring a blocked window to the front on your computer and review it there
• Long-press a card or swipe left on iPhone to remove it. Confirming removes the session and its history from the board. The agent keeps running
• Keep-screen-awake option for when the board lives on a desk or a shelf

PLAN LIMITS AT A GLANCE
The board shows every reported plan limit for each agent, including session, weekly, and per-model limits. Each meter shows the percentage used and changes from green to amber to red as you approach the limit. Check when a limit resets, or tap an agent’s usage to compare daily token counts with account plan usage in separate charts and see each project’s share of total tokens.

SESSION HISTORY
Tap a session card to open its timeline. See each status change and message with a timestamp, newest first.

BUILT FOR PRIVACY
• No accounts, no analytics, no advertising identifiers, no third-party SDKs
• The app talks only to the board server you point it at
• Your board URL and token are stored in the iOS Keychain on your device
• Delete a board and everything on it from Settings, whenever you want
• The hook has a minimal mode that reports tool names only and never command text, and plan-usage reporting can be switched off

NOTIFICATIONS
The app supports opt-in alerts for the moment an agent is blocked or finishes a run. The toggles become available when the server hosting your board is set up to send notifications, and the app explains when they are unavailable.

OPEN SOURCE AND SELF-HOSTABLE
The server, the command-line tool, the hook, and this app are open source under the MIT license. Point the app at the hosted service or at a server you run yourself.

TRY IT BEFORE YOU SET ANYTHING UP
Tap “Explore a demo board” on the welcome screen for a fully populated board — sample sessions moving through their states, usage bars, and timelines. Demo mode runs entirely on your device and sends nothing anywhere.

Designed for iPhone and iPad, with a dark interface. Showing real sessions requires a computer running a compatible coding agent.

AgStatus is an independent open-source project that works with the hook systems of Claude Code and OpenAI Codex. It is not affiliated with, endorsed by, or sponsored by Anthropic or OpenAI. All product names and trademarks are the property of their respective owners.
```

## App Review notes

```text
On the welcome screen, tap “Explore a demo board” to see the app with sample data. The demo runs entirely on the device and works offline. No account, credentials, payment, camera access, or additional equipment is required.

AgStatus is an iPhone and iPad companion to a web service that displays the status of coding sessions. It works with the hosted service at https://agstatus.online or a self-hosted server. There is no hardware accessory to pair. A developer who wants to see their own sessions installs an open-source hook on their computer to send updates to a private board.

REVIEW IN THE DEMO
1. When a session is blocked, tap “Show session” at the bottom of the board to find its card. If several sessions are blocked, tap “Show next” to move between them. The sample sessions change as the demo runs.
2. Tap a session card to see its timeline. On a live board with Focus configured, “Bring to front” asks the named computer to show that window. The developer reviews the request on that computer. The app cannot approve commands.
3. Tap an agent’s usage at the top of the board to see daily tokens, account plan usage, and the share of tokens by project.
4. Long-press a card, choose “Remove…”, then tap “Cancel” to leave the sample session in place.
5. Tap “Exit Demo” to return to setup. If a board is already open, you can start the demo from Settings under Demo.

LIVE BOARDS
“Create a new board” creates a private web board. “No agents yet” is expected until a computer sends its first update. “Pair your computer” shows setup instructions for macOS, Linux, and Windows.

To open an existing board, use “Scan setup QR code” or “Paste board link”. The QR code contains a board URL. Scanning it opens the same board as pasting that link. Camera access is optional and is used only to read the code.

On a live board, notifications for blocked and finished sessions are optional and can be enabled in Settings when supported by the server. The board link is stored in the device Keychain. A board and its data can be deleted from Settings.

AgStatus is an independent open-source project. Claude Code and OpenAI Codex are named to describe compatibility. AgStatus is not affiliated with Anthropic or OpenAI.
```
