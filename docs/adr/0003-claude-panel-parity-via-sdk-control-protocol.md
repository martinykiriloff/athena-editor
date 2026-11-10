# 0003 — The Claude panel reaches VS Code parity through the CLI's SDK control protocol

Date: 2026-11-11
Status: accepted

## Context

The Claude Code VS Code extension is the reference for Athena's Claude panel:
edits reviewed as a side-by-side diff, AskUserQuestion and plan approval as
UI, checkpoints (rewind code / fork conversation), auto-shared selection,
context usage, VS Code's shortcuts. The extension is a TypeScript webview
driving the `claude` CLI through the Agent SDK. Per ADR 0001 its code can't
run in Athena, but the CLI it drives is the same one Athena already runs.

The panel already spoke the CLI's stream-json protocol. Every parity feature
turned out to be reachable through that protocol's control channel, verified
against claude 2.1.311:

- `can_use_tool` carries `requires_user_interaction` for AskUserQuestion and
  ExitPlanMode; the allow reply's `updatedInput` answers questions
  (`answers` map) and applies a user-edited Edit/Write.
- `updatedPermissions` with a `setMode` rule switches mode atomically with
  an approval (plan → auto-accept edits).
- `--replay-user-messages` echoes each turn with its transcript uuid;
  `rewind_files` (with `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING=1`)
  restores files to before it; `--resume <id> --fork-session
  --resume-session-at <assistant uuid>` forks the conversation there.
- `get_context_usage`, `set_max_thinking_tokens`, `set_permission_mode`
  (including `auto`) answer as awaitable requests.

## Decision

Athena implements each extension feature natively on top of that protocol,
never by scraping the terminal UI or reimplementing agent behaviour. The edit
review is a native two-pane view over the editor area (not a modal), so the
panel stays usable; a changed proposal is sent back as a minimal,
uniquely-anchored Edit input.

Deferred, not forgotten: several concurrent conversations (tabs), claude.ai
web sessions, the plugin / MCP / hooks / memory management dialogs, the
subagent map, an IDE MCP server exposing diagnostics, `/btw`, bookmarks.

## Consequences

- Protocol assumptions are pinned by tests built from captured CLI frames,
  plus live tests that drive the real CLI through `AppState`.
- A CLI that drops a control subtype degrades to an error notice: awaited
  requests time out after 20 s instead of hanging the panel.
- The CLI writes the transcript and checkpoints; Athena only reads the
  transcript and asks the CLI to rewind, so history, resume and rewind stay
  consistent with `claude --resume` in a terminal.
