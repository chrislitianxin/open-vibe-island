# Product Scope

## Problem

CLI coding agents are powerful, but they pull attention away from the editor and terminal. Developers need a lightweight control surface to monitor work, approve actions, answer questions, and return to the right session quickly — without handing their machine over to a closed-source paid app.

## Target User

- macOS developers using terminal-based coding agents daily
- Users running more than one agent or more than one terminal session
- Users who care about low latency, native behavior, and open-source transparency

## Product Principles

- **Open source** — all code is public, all contributions are AI-produced
- **Local first** — no server dependency, no accounts, no analytics
- **Native macOS** — SwiftUI + AppKit, not a web wrapper
- **Terminal-native** — built to support the terminal workflow, not replace it
- **Fail open** — if the app or bridge is unavailable, agents keep running unchanged

## Supported Code Agents

| Agent | Status | Notes |
|---|---|---|
| **Claude Code** | Supported | Hook integration, JSONL session discovery, status line bridge, usage tracking |
| **Codex** | Supported | Full hook integration (SessionStart, UserPromptSubmit, Stop), usage tracking |
| **OpenCode** | Supported | JS plugin integration, permission/question flows, process detection |
| **Qoder** | Supported | Claude Code fork — same hook format, config at `~/.qoder/settings.json` |
| **Qwen Code** | Supported | Claude Code fork — same hook format, config at `~/.qwen/settings.json` |
| **Factory** | Supported | Claude Code fork — same hook format, config at `~/.factory/settings.json` |
| **CodeBuddy** | Supported | Claude Code fork — same hook format, config at `~/.codebuddy/settings.json` |
| **Gemini CLI** | Supported | Hook integration (`SessionStart`, `BeforeAgent`, `AfterAgent`, `SessionEnd`, `Notification`), session tracking, terminal jump metadata, completion-card compatibility handling |
| **Kimi CLI** | Supported | Hook integration via `~/.kimi/config.toml` `[[hooks]]` (Moonshot AI). Kimi's hook payload is byte-compatible with Claude Code, so runtime reuses the Claude decode path; a dedicated TOML installer preserves user-authored hooks |
| **Pi** | Supported | Runtime extension at `~/.pi/agent/extensions/open-island.ts`; lifecycle/tool events, session persistence, process detection, and terminal jump metadata |
| **Oh My Pi (OMP)** | Supported | Runtime extension at `~/.omp/agent/extensions/open-island.ts`; equivalent coverage through OMP lifecycle aliases |

## Supported Terminals

| Terminal | Status | Notes |
|---|---|---|
| **Terminal.app** | Full Support | Jump-back with TTY targeting |
| **Ghostty** | Full Support | Jump-back with ID matching |
| **cmux** | Full Support | Jump-back via Unix socket API |
| **Kaku** | Full Support | Jump-back via CLI pane targeting |
| **WezTerm** | Full Support | Jump-back via CLI pane targeting |
| **iTerm2** | Full Support | Jump-back with session ID / TTY matching |
| **tmux** (multiplexer) | Full Support | Jump-back with session/window/pane targeting |
| **Warp** | Planned | Fallback detection only |

## Features

- **Notch overlay** — sits in the notch area on notch Macs, falls back to a compact top-center bar on external displays or non-notch Macs
- **Settings** — hook install/uninstall, usage dashboard, General, Display, Sound, Shortcuts, Lab, About
- **Desk tab (Lab, off by default)** — view of `~/.claude/agent-desk/desk.json`, written by the external agent-desk producer. Three tabs read the file. **Desk**: a projects strip (All work, then one cell per project, the ones named in `ranked-projects.txt` first, each with the count of items that need you and one bar of its PRs; the PRs merged this week with a bar per day sit at the right end) over the questions from blocked agents. Clicking a project filters the questions. Questions sit under a heading per project, in the strip's order and oldest first inside each, four per project before a "more" row, dealt into three columns at the Double width and two at Wide; or one list oldest first. A question is one line; clicking it shows the full text and its session. A question whose answer makes the agent do something other people see carries an arrow after its buttons. Reply choices are pills, the session's suggestion filled: a click opens that Claude Desktop session and fills the choice into its empty message box, and the user presses Return (the app never sends it). Other questions show Answer, which opens the session. **Reviews**: other people's PRs, grouped by whose move it is, each with the author's initials and a status. Your move holds what is left to post from a pr-review pass ("No issues found" or "N comments drafted", with up to three drafted comments), PRs whose author replied on your open threads, PRs that need a re-review (new commits after a review that did not approve, or a review requested again), a review you started and did not submit, new requests, and last the requests that are still a draft or have failing checks, which carry no button. Review, Re-review and a waiting review session's first choice are the buttons. Waiting on the author lists open PRs you reviewed: Changes requested, Commented, or Approved with what still blocks the merge. Closed this week lists the ones merged or closed in the last seven days. The two right-hand lists show eight and five rows before a "more" row. **My PRs**: a board with a column per stage: Draft (ready to promote first, then most recently touched), In review (no reviewer first, then idle longest), Fix (failing checks, conflicts or changes requested), Merge, and Merged in the last seven days. Each column scrolls on its own and a bar above shows how many PRs sit in each. A Board / Drafts switch shows the drafts view instead. A draft carries Promote when its promote summary is written, or Review when it was touched in the last two days and no pass has seen it. Merge, Fix and Review start a new Claude Code session with a prompt for that PR (a merge that checks approval, checks and conflicts first; fixing failing checks, conflicts or review comments; `/pr-review`), and a right-click menu adds Address feedback and Open on GitHub. At the Wide width the projects column becomes a menu; below the Double width the My PRs columns scroll sideways, and at the Regular width the Desk board is one list. Drafts lists the drafts whose promote summary is written (Promote starts a session that marks the PR ready after checking the summary; Read diff opens the diff), every draft by age, and the stale groups with a Triage session that changes nothing. Week is five charts under one sentence that says whether more waits on you than shipped: PRs merged per day with last week's count as a line on each bar, the open PRs by stage (drafts, in review, blocked, ready to merge), agent questions by how long they have waited, waiting against shipped per project, and a project-by-day grid whose cells list the PRs merged there, with Copy for standup In the session list, a Claude Desktop session started from another listed session sits indented under it and is tagged "sub-thread"; the parent shows how many it started. A list row is the title and one line of what the agent is doing; the agent and terminal tags and the user's last message show only on notification cards. Each sub-agent shows its task, its type, and one line of its result once it finishes. Under the State grouping the Idle section starts folded.
- **Slots tab (with the Desk tab, when `lode` is installed)** — one row per lode slot except slot 0, from `lode status --json`, read every 15 seconds while the island is open and every 60 while it is closed. A row shows the web and py-gpt branches, Up, Partial (a service the last `lode up` started is not listening), Stopped (tmux open, nothing listening) or Down, a dot per service unless the slot is down (hollow: this slot did not start it), and the live session working in one of its worktrees; clicking the session jumps to it. Open goes to the slot's frontend and Logs shows its log files in Finder. The app never stops a slot; the right-click menu copies `lode down N`. Recordings come from `~/.lode/recordings/*.json`, written by the demo-recording skill: REC with the elapsed time, Processing, then Show video for ten minutes. Takes of a page no slot serves are listed under the slots. The closed island shows running slots over all slots and a red dot with the recorded slot's number; on a notched display only the dot.
- **Notification mode** — auto-height panel for permission requests and session events
- **Notification sounds** — Island chimes that differ for prompts and completions, or any system sound, with mute toggle
- **i18n** — English and Simplified Chinese
- **Session discovery** — auto-discover from local transcripts, persist across launches
- **Process discovery** — match active agents via `ps`/`lsof`
- **DMG packaging** — signing, notarization, GitHub Actions release workflow
- **Auto-update** — Sparkle-based automatic updates with appcast

## Success Criteria

- Agent events appear in the overlay with low latency
- Approval and answer actions round-trip back to the source process
- The app can restore focus to the owning terminal window reliably
- Idle resource usage remains low enough for all-day background use

## Future Directions

- Warp precision jump support
- Sound packs, themes, and onboarding polish
- Deeper terminal split targeting
