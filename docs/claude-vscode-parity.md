# Claude panel ↔ Claude Code for VS Code: functional parity

The Claude panel must do everything the Claude Code VS Code extension does,
and look the way it does: the same layout, wording, sizes and the Dark/Light
Modern colours. This is the working list: one row per extension feature, its
status in Athena, and the CLI control request it relies on (Athena drives the
same `claude` CLI the extension does).

Design is checked against extension 2.1.332's own webview (`index.js`,
`index.css`), rendered headless with a fake host and compared with Athena's
snapshot of the same conversation.

Source of truth: extension 2.1.311 from Open VSX (`package.json` contributes,
the webview's user-facing strings, the `subtype` control requests in
`extension.js`). Every control request named here exists in the installed CLI
(2.1.336); each is verified live before code is built on it.

Status: ✅ done · 🟡 partial · ❌ missing · ➖ not applicable outside VS Code.

## 1. Reading and copying the conversation

| Feature | Status | Relies on |
|---|---|---|
| Select text across a reply (prose, lists, code), ⌘C copies it | ✅ | — |
| Select across several messages at once | ✅ (a drag runs on from one prompt or reply into the next — anchor kept, messages in between whole, the one under the pointer up to it, scrolling at the edges; ⌘C copies all of it in order with a blank line between, also messages scrolled out of the lazy timeline. Tool rows and notices aren't text and are left out. Double/triple click, shift/⌘ click, links and dragging a selection away stay NSTextView's own) | — |
| Copy response button on each reply; `/copy [N]` | ✅ | — |
| Copy button on code blocks | ✅ | — |
| Reply actions (copy, bookmark, rate); fork/rewind on user turns | ✅ | — |
| Rate a response: good / bad; bad opens the feedback form | ✅ (the extension also applies a server-side experiment flag Athena can't read) | `message_rated`, `submit_feedback` |
| Bookmark responses; bookmarks panel | ✅ | — |
| Export conversation: copy as plain text or save to a file (`/export`) | ✅ | `export_conversation` |
| Message timestamps, date line when the day changes (setting; CLI `timeFormat` presets) | ✅ (strftime patterns read as auto) | `get_settings` |
| Focus view: activity folds, live indicator names the running tool (⌃⌥F, setting) | ✅ (subagent agent rows inside folds not yet) | — |
| Spinner verbs while working; custom verbs (setting) | ✅ | `status` |
| Scroll to bottom on send (setting) | ✅ | — |
| Thinking blocks, collapsible, token count | ✅ ("Thinking... · 1.2k tokens" from `thinking_tokens`, then "Thought for Ns"; Focus view's fold says the same) | `thinking_tokens` |
| Compaction: "Compacted chat · auto · Nk tokens freed" with its summary; compact now from the usage ring | ✅ | `compact_boundary`, `/compact` |
| Error notices with "Copy error" | ✅ | — |

## 2. Checkpoints

| Feature | Status | Relies on |
|---|---|---|
| Fork conversation / rewind code / both from a message | ✅ | `rewind_files`, `--fork-session` |
| Rewind dialog: dry-run summary (lines removed/added, files), warning; "What to restore" choice | ✅ | same |
| "Rewind to…" picker listing earlier prompts (`/rewind`) | ✅ | same |

## 3. Composer

| Feature | Status | Relies on |
|---|---|---|
| `/` command menu with sections: Context, Model, Customize, Settings, Slash Commands, Support, MCP servers; filter; "/" button | 🟡 (entries appear as their features land; missing: Remote Control) | `initialize` commands |
| @-mention project files and folders (respects .gitignore, setting) | ✅ (the extension's `rg --files --follow --hidden` and excludes; ripgrep from the system or the Claude CLI's own; top level on an empty query; a typed folder narrows) | — |
| Attach files, paste images, thumbnails with preview | ✅ (image pills show a thumbnail and W×H, click for a large preview, Esc closes; other files open; same pills on sent messages) | — |
| Drop files (Shift while dragging) | ✅ | — |
| Queue messages while Claude works; remove a queued one | ✅ (queued in Athena until the turn ends) | — |
| Ctrl/⌘+Enter to send (setting) | ✅ | — |
| Selection chip, "Ask Claude to edit…" | ✅ | — |
| Model list from the CLI, model pill (effort, fast) | ✅ | `initialize` models, `set_model` |
| Effort level per model (menu cycles; pill shows it), saved to user settings | ✅ (the extension's slider in the mode, model and `/` menus) | `update_settings`, `apply_flag_settings`, `get_settings` |
| Fast mode toggle, where the model supports it | ✅ | `/fast` |
| Thinking toggle | ✅ | `set_max_thinking_tokens` |
| Permission modes incl. **Don't ask**; the extension's availability rules and Shift+Tab cycle | ✅ | `set_permission_mode` |
| Output styles picker (saved per project); build a custom style | ✅ (the extension's four steps, name rules, YAML quoting and file; Project `.claude/output-styles` or User (the CLI's `user_output_styles_dir`); never overwrites without Replace; refuses a project folder that links elsewhere; `reload_output_styles`, then switches to it and returns to the menu — checked live with claude 2.1.337) | `update_settings` localSettings |
| Prompt suggestions: shown in the empty composer while idle, Tab takes it, cleared on send/restart | ✅ (Athena passes `--prompt-suggestions`; extension 2.1.311 leaves it unset, so the CLI sends none there. The CLI's `promptSuggestionEnabled: false` turns it off) | `prompt_suggestion` |
| Voice dictation | 🟡 (mic button in the composer: tap to start or stop, hold to record and let go; ⌘D in the composer. The extension sends audio to claude.ai's own speech service, which has no public API; Athena uses macOS dictation instead, so the claude.ai sign-in isn't needed and the extension's silence and time limits don't apply) | claude.ai voice (needs sign-in) |
| Context usage ring | ✅ (the extension's pie, shown above 50%; click compacts) | `get_context_usage` |
| Prompt-cache clock in the footer: minutes left, red once cold; resumed sessions note the idle time | ✅ | transcript usage |
| Footer: Add menu (upload, add context, browse the web), "/" button, model pill, mode button with the extension's icons and Shift+Tab hint, send/stop button in the mode's colour | ✅ | — |
| Context usage breakdown by category; compact now | ✅ | `get_context_usage`, `/compact` |

## 4. Approvals

| Feature | Status | Relies on |
|---|---|---|
| Permission card in the composer's place: the tool's own question ("Allow this bash command?", "Make this edit to math.js?"), 1 Yes / 2 Yes and don't ask again / 3 No, "Tell Claude what to do instead", Esc to cancel; digits, ↑ ↓, ↩, Esc; fold to the title; held back for 1.5 s after typing in the composer ("Waiting for permission…") | ✅ | `can_use_tool` |
| "Don't ask again" worded from the CLI's suggestions ("Yes, allow npm test for this project (just you)"); the destination link (or ← →) cycles this project (just you) / all projects / this project (shared) / this session, remembered | ✅ | `updatedPermissions` |
| Edit the Bash command before allowing it | ✅ | `updatedInput` |
| Reject with a message; a plain No or Esc stops the turn with the extension's text | ✅ | deny `interrupt` |
| Questions in the composer's place: a tab per question, radio buttons or checkboxes, Other with "Type your answer…", a preview beside the choices (side by side from 576pt), a single choice moves on after a beat, 1 Submit answers, × or Esc cancels | ✅ | AskUserQuestion, `CLAUDE_CODE_QUESTION_PREVIEW_FORMAT` |
| Plan review in the composer's place: "Accept this plan?", 1 Yes and use auto mode / auto-accept, 2 Yes and manually approve edits, 3 No keep planning, "Tell Claude what to do instead"; with comments, "Continue planning" and "Send feedback and keep planning" | ✅ (the plan itself stays in the conversation to read and comment on, where the extension opens a preview tab) | ExitPlanMode |
| Plan review: comment on selected plan text; comments sent with approval or keep planning | ✅ | `userFeedback`/`userComments`, deny message |
| Edit review: side-by-side diff, per-change accept/reject, editable proposal | ✅ | `updatedInput` |
| Sandbox network-access prompt | ✅ ("Network Access <host>", "Allow network connection to this host?" — shape from the extension's code; a live prompt wasn't triggered: a sandboxed `curl` in a probe project ran without one) | `can_use_tool` SandboxNetworkAccess |

## 5. Sessions

| Feature | Status | Relies on |
|---|---|---|
| Several conversations at once (tabs), each with its own CLI and draft | ✅ (the panel's tab bar is always shown, with "+" for a new session in a new tab. The extension's "Open in New Tab", Claude as editor-area tabs, isn't built: the panel shows one conversation at a time) | one CLI process each |
| Session manager: list, search, filter by status, status dots | ✅ | transcripts |
| Groups: new, new from session, rename, delete, add/remove session, start new session in group | ✅ | — |
| Rename session tab; generated titles | ✅ | `rename_session`, `generate_session_title` |
| Mark unread/read; archive, unarchive, auto-archive after N days (setting) | ✅ | — |
| Reopen closed session (⌘⇧T, only when a Claude tab was closed last) | ✅ | — |
| New conversation in a new tab (⇧⌘Esc, header, menu, /new; ⌘N when the setting is on); Clear conversation in place; ⇧⌘T reopen setting | ✅ | — |
| Resume past conversation | ✅ | `--resume` |
| Continue after reload (setting); Claude tabs come back after a relaunch | ✅ (tabs saved with the editor's session; a tab cut off mid-turn resumes with `CLAUDE_CODE_RESUME_INTERRUPTED_TURN` — checked live: the CLI continued a killed turn — at most twice until a turn completes) | env |
| Worktrees: create, start a session in one | ✅ ("Claude: Create Worktree" and the session manager; `<repo>/.claude/worktrees/<name>` on `worktree-<name>` from origin's default branch; the tab runs there with "This session is in worktree" and "Open worktree". Unlike the extension, an existing `worktree-<name>` branch is reused, not force-deleted. Athena has one window, so Open worktree switches the workspace and keeps that tab) | git |
| Account & usage: 5-hour and weekly limits; "What’s contributing to your limits usage?" (Day/Week, flagged habits with their share, Fix that sends the CLI's fix prompts after re-checking it still stands, skills/subagents/plugins/MCP servers top 8 + "… N more") | ✅ | `get_usage` `behaviors` |

## 6. Agents and background work

| Feature | Status | Relies on |
|---|---|---|
| Agent map: agents and tasks, status, usage, recent tools, summary, output, stop agent | ✅ (flat list, no parent tree; output via get_task_output, not the full transcript) | `task_*` frames, `stop_task`, `get_task_output` |
| Background tasks: run in background, list, output, stop | ✅ | `background_tasks`, `get_task_output`, `stop_task` |
| Side question (`/btw`) without interrupting, with its own thread | ✅ | `side_question` |

## 7. Settings served by the CLI

| Dialog | Status | Relies on |
|---|---|---|
| Status: version, session, account, model, servers | ✅ | `get_status` |
| MCP servers: status, enable/disable, reconnect, authenticate (+ callback URL), clear auth, add, remove; one menu row per server | ✅ | `mcp_status`, `mcp_toggle`, `mcp_reconnect`, `mcp_authenticate`, `mcp_clear_auth`, `mcp_set_servers` |
| Permission rules: list (allow/ask/deny, source, why read-only), add, remove | ✅ | `list_permission_rules`, `claude edit-permission-rules --json` |
| Hooks: list by event, add a command hook, remove | ✅ (other hook types: add via settings file) | `get_hooks_listing`, `claude edit-hook --json` |
| Memory: CLAUDE.md files (open/create), memory folders, auto-memory | ✅ | `get_memory_dialog`, `claude edit-memory-settings --json` |
| Skills and slash commands browser; on / name only / user only / off | ✅ | `get_skills_dialog`, `claude edit-skill-overrides --json` |
| Sandbox | ✅ (mode, unsandboxed fallback, excluded commands, restrictions; edits via `claude edit-sandbox-settings`) | `get_sandbox_dialog` |
| Plugins and marketplaces | ✅ (installed/available, install with scope, enable/disable/update/uninstall, command confirmation, reload; Marketplaces tab: add, refresh, remove. A real add/remove wasn't run in tests — it writes user settings; a refused add was) | `reload_plugins` + `claude plugin` |
| Send feedback / report a bug (`/feedback`) | ✅ | `submit_feedback` |
| Session survey ("How is Claude doing?") | ❌ (not built: the rating goes to Anthropic as an extension analytics event, `tengu_feedback_survey_event`, over a channel Athena has no verified way to use) | analytics |

## 8. Editor integration and extension settings

| Feature | Status | Relies on |
|---|---|---|
| Shares selection / open file (settings) | ✅ | — |
| Insert @-mention (⌥K), focus/blur (⌘Esc), open (⌘⇧Esc) | ✅ | — |
| Focus last message (bindable command) | ✅ | — |
| Diagnostics for Claude: new problems after each edit reported back | ✅ (as the extension's PostToolUse hook; the getDiagnostics MCP tool not yet) | `hook_callback` |
| Save files before Claude reads/writes them (autosave setting) | ✅ | `hook_callback` (PreToolUse) |
| Environment variables, process wrapper (settings) | ✅ (applied to the session and every `claude …` command; `CLAUDE_CONFIG_DIR` only as an absolute path; the work account's root wins) | launch |
| Bypass mode only when allowed (setting) | ✅ | — |
| Initial permission mode (setting) | ✅ | — |
| Open Claude in the terminal | ✅ | — |
| Sign-in screen (Claude.ai subscription / Console / third-party docs; Continue in browser; pasted code); Switch account; Sign out; `/login` `/logout`; never-prompt setting | ✅ (request shapes checked against claude 2.1.337; a full browser sign-in and a real sign-out were not run, as they replace or remove the machine's credentials) | `claude_authenticate`, `claude_oauth_wait_for_completion`, `claude_oauth_callback`, `claude auth status/logout` |
| Show logs (command palette: "Claude: Show Logs") | ✅ (launches, exits, stderr, refused control requests, `claude …` commands with secrets redacted; last 5000 lines, in memory) | — |
| Onboarding checklist ("Learn Claude Code") | ✅ (the extension's five milestones, completed the same way, "Show me" pages whose suggestions fill the composer, Finish onboarding, `hideOnboarding` setting. The extension shows it only behind a server experiment gate Athena can't read, so Athena shows it until finished or hidden) | — |
| Claude in Chrome | ✅ (Customize → "Claude in Chrome" behind a claude.ai sign-in: status, install / permissions / reconnect links, browser choice, "Enabled by default" via `claude edit-chrome-settings`; a session connects at start when the setting says so (`mcp_set_servers` with `claude --claude-in-chrome-mcp`, tools ask first), and `@browser` connects it for that turn. Not done: `@browser:` tab forms (they point at VS Code's tabs), and auto-allowing Chrome tools after `@browser`, which the extension gates on a server experiment Athena can't read) | `get_chrome_dialog`, `get_chrome_browsers`, `select_chrome_browser`, `mcp_set_servers` |
| Remote Control; teleport | ❌ | `remote_control` |
| Open in another VS Code window, Claude Desktop; marketplace review prompt; Python env | ➖ | — |

## Beyond the extension

| Feature | Athena | Notes |
|---|---|---|
| Word suggestions in the composer | ✅ (finishes the word being typed or predicts the next one, up to 3 above the composer; Tab or a click takes one. Learnt on this Mac from sent prompts, the open conversation and file names; the system dictionary fills in. Setting "Suggest Words While Typing", "Forget Learnt Words") | Not in the extension, which has only the whole-prompt suggestion |

## Order of work

1. Reading and copying (section 1).
2. Checkpoint dialog and "Rewind to…" (section 2).
3. `/` command menu, wired to everything below as it lands (section 3).
4. Sessions and the session manager (section 5).
5. CLI-served dialogs (section 7) and context breakdown.
6. Agent map, background tasks, side questions (section 6).
7. Remaining composer and approval gaps (sections 3–4).
8. Editor integration (section 8).
