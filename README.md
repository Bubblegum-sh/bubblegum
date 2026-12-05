<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Bubblegum app icon">
</p>

<h1 align="center">Bubblegum</h1>

<p align="center">
  <b>Run Claude Code, Codex and Gemini sessions side by side in one Mac window,<br>and always know which one needs you.</b>
</p>

<p align="center">
  <a href="https://github.com/Bubblegum-sh/bubblegum/releases"><img alt="Release v0.6.0-alpha" src="https://img.shields.io/badge/release-v0.6.0--alpha-E30066"></a>
  <img alt="macOS 14+ · Apple Silicon & Intel" src="https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20Silicon%20%26%20Intel-E30066">
  <img alt="Built with Swift · SwiftUI" src="https://img.shields.io/badge/built%20with-Swift%20%C2%B7%20SwiftUI-E30066">
  <img alt="Telemetry: none" src="https://img.shields.io/badge/telemetry-none-E30066">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-E30066"></a>
</p>

<p align="center">
  <a href="https://github.com/Bubblegum-sh/bubblegum/releases/latest/download/Bubblegum.dmg"><img src="docs/download.svg" height="48" alt="Download for Mac"></a>
  &nbsp;
  <a href="https://bubblegum.sh"><img src="docs/website.svg" height="48" alt="bubblegum.sh"></a>
</p>

<p align="center">
  <img src="docs/screenshot.png" alt="Bubblegum: sessions in coloured groups in the sidebar, each with its status (Working, Needs you, Your turn, Ended), next to a Claude Code session in a real terminal">
</p>

<p align="center">
  <img src="docs/statuses.svg" alt="Statuses: Working (agent is busy), Needs you (asks for permission), Your turn (answer is ready), Ended">
</p>

## Why Bubblegum

Each session is a real terminal running `claude`, `codex` or `gemini` in a project folder. Bubblegum names it,
shows its live status, tells you when an agent finishes or asks for permission, and keeps the list tidy.

<img src="docs/features.svg" width="100%" alt="Many sessions, one window: each keeps running while you switch. Know who needs you: live status, notifications and a Dock badge. Claude, Codex, Gemini: finds the CLIs you have installed. Groups and quick switcher: coloured groups, ⌘K to jump. Git branch switcher in the toolbar. Local only: no account, no backend, no telemetry.">

<details>
<summary><b>All features</b></summary>
<br>

- **Claude Code, Codex or Gemini CLI.** Bubblegum finds the CLIs installed in your zsh environment and checks that you're signed in. Pick a default provider in Settings › Providers, or another Ready one for each new session in the New session sheet. The sidebar footer shows which providers are installed (`cl` / `cx` / `gm`) and which one the current session uses.
- **Terminal sessions.** Start a plain login shell in a folder (⌥⌘T, or Quick terminal). Run `claude`, `codex` or `gemini` in it and the session picks up that agent's status, notifications and model until the agent exits. When you `/exit` an agent session, it stays open as a terminal instead of ending.
- **Many sessions, one window.** Each session keeps running while you switch; scrollback stays intact.
- **Live status for every provider.** Working, Needs you, Your turn, Ended: in the sidebar and the header, from Claude Code and Gemini hooks and from what Codex reports to the terminal.
- **Notifications and a Dock badge** when a session you're not looking at finishes or needs an answer.
- **Model and effort** of the last answer in the header, e.g. *Opus 5.5 · High effort*.
- **Session Info** (right-click a session, or Session › Session Info): model and effort, when it started, active time, and token use (input, output, cache read, subagents included).
- **Branch switcher** in the toolbar: see the session folder's git branch and uncommitted changes, search local and remote branches, switch, or create a new branch.
- **New session sheet** (⌘T): open a project folder, start a quick session (no project; starts in ~/Documents, or the folder set in Settings), or reopen one of your recent projects with ⌘1–⌘9. A new session's name opens for editing right away, so you can name it before you start.
- **Session groups:** sort sessions into named, coloured groups. Collapse a group and a dot still tells you when a session in it needs you. Drag sessions between groups, reorder them, or drag groups to reorder; start a new session straight into a group from its menu.
- **Organize:** rename (click away to save), archive, delete; search all sessions (⌘F) or jump to one with the quick switcher (⌘K).
- **Dictation:** hold <kbd>⌥</kbd> <kbd>Space</kbd> (or click the mic at the end of the prompt line) and speak your prompt. The words appear at the cursor as you talk and go into the prompt when you let go; you press ⏎ to send (or choose *Insert and send* in Settings › Dictation). Apple's on-device speech engine does the work, so audio never leaves your Mac. File and symbol names from the session folder help terms like `useEffect` come out right.
- **Export** a session's whole conversation as a Markdown file (⇧⌘E).
- **Resumes where you left off:** after a restart, opening a session continues its conversation (`claude --resume`).
- **Dark and light themes**, adjustable terminal font size.
- **Local only:** no account, no backend, no telemetry. Bubblegum makes no network requests. (A dictation language you choose to download comes from macOS itself.)

</details>

## Install

1. [Download `Bubblegum.dmg`](https://github.com/Bubblegum-sh/bubblegum/releases/latest/download/Bubblegum.dmg), open it, and drag **Bubblegum** to **Applications**.
2. When Bubblegum asks, click **Install hooks**, so it can see when an agent is working, needs you, or is done.
3. The first time you dictate (<kbd>⌥</kbd> <kbd>Space</kbd>), allow **Microphone** and **Speech Recognition** access.

You need [Claude Code](https://docs.claude.com/en/docs/claude-code), [Codex CLI](https://github.com/openai/codex) or
[Gemini CLI](https://www.geminicli.com/docs/get-started/installation) installed and working in your terminal (on your PATH).

> [!NOTE]
> This alpha isn't notarized by Apple yet, so macOS blocks it the first time. Open Bubblegum once, then go to
> **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.
> (Or in Terminal: `xattr -dr com.apple.quarantine /Applications/Bubblegum.app`.)

<details>
<summary><b>What Install hooks changes</b></summary>
<br>

- **Claude Code:** four entries in `~/.claude/settings.json`; the file is backed up first.
- **Codex:** hooks go into `~/.codex/hooks.json`, and Codex asks you once to trust them. Codex sessions start with `--no-daemon`, so their hooks run in the session's own process. Their status comes from what Codex reports to the terminal, so it works even before you trust the hooks.
- **Gemini:** hooks go into `~/.gemini/settings.json`.

Bubblegum starts each CLI through your login shell, so your `~/.zshrc` setup applies.

</details>

## Keyboard shortcuts

| Sessions | | Navigation | |
| --- | --- | --- | --- |
| New session | <kbd>⌘</kbd> <kbd>T</kbd> | Quick switcher | <kbd>⌘</kbd> <kbd>K</kbd> |
| New terminal session | <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>T</kbd> | Search sessions | <kbd>⌘</kbd> <kbd>F</kbd> |
| Open project… / Quick session | <kbd>⌘</kbd> <kbd>O</kbd> / <kbd>⌘</kbd> <kbd>N</kbd> | Jump to session 1–9 | <kbd>⌘</kbd> <kbd>1</kbd> … <kbd>9</kbd> |
| Rename | <kbd>⌘</kbd> <kbd>R</kbd> | Next / previous session | <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>]</kbd> / <kbd>[</kbd> |
| Archive / unarchive | <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>A</kbd> | Terminal font size | <kbd>⌘</kbd> <kbd>+</kbd> / <kbd>−</kbd> / <kbd>0</kbd> |
| Export as Markdown | <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>E</kbd> | Settings | <kbd>⌘</kbd> <kbd>,</kbd> |
| Dictate (hold, release to insert) | <kbd>⌥</kbd> <kbd>Space</kbd> | Cancel dictation | <kbd>Esc</kbd> |

Hold <kbd>⌘</kbd> to see the numbers on the sidebar rows (archived sessions are skipped).

## Your data

Bubblegum keeps its session list in `~/Library/Application Support/Bubblegum/`. Conversations stay where each CLI
keeps them (for Claude Code, `~/.claude/projects/`). Bubblegum only reads them, to resume, show the model and export;
deleting a session never deletes its transcript.

To uninstall, delete the app and that folder, and remove the `Bubblegum/hook.sh` entries from `~/.claude/settings.json`
(and from Codex's and Gemini's hook files, if you use them).

Building from source? See [DEVELOPMENT.md](DEVELOPMENT.md).

---

<p align="center">
  <b>If Bubblegum saves you some tab-switching, a star helps other people find it.</b>
  <br><br>
  <a href="https://github.com/Bubblegum-sh/bubblegum"><img alt="Star Bubblegum on GitHub" src="https://img.shields.io/badge/%E2%98%85-Star%20on%20GitHub-E30066"></a>
</p>

<p align="center">
  <sub><a href="LICENSE">MIT</a> © 2026 Eugene Safronov · Built on <a href="https://github.com/migueldeicaza/SwiftTerm">SwiftTerm</a> (MIT)</sub>
</p>
