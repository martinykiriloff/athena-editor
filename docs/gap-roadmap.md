# Gap roadmap: what Athena lacks next to WebStorm, VS Code, Cursor and Devin

Tracking list for closing every gap found in the comparison of 2026-12-07.
Each item ships as its own build-tested, committed step. Status: ⬜ not
started · 🟡 in progress or partial · ✅ done · ⛔ not possible as asked (why
given) · ❓ waiting on a decision.

## 1. AI inside the editor (Cursor)

| # | Item | Status | Notes |
|---|---|---|---|
| 1.1 | AI commit message from the staged diff | ✅ | Source Control ✨ in the message box; `claude -p` on Haiku with no tools, MCP or hooks; follows the last 10 subjects; diff cut at 60k characters |
| 1.2 | ⌘K inline edit of a selection, with a diff to accept or reject | ✅ | ⌘K in the editor (Edit ▸ Edit with Claude…): instruction bar above the file, Sonnet edits the selection or writes at the caret, line diff preview, follow-ups refine, Accept applies as one undoable change (only where the original still is) |
| 1.3 | Next-edit prediction (suggest the next change, not only at the caret) | ✅ | already in Athena (`NextEditDriver`): after a pause the likely next edit is struck through and previewed; Tab jumps, Tab applies |
| 1.4 | Codebase index and search by meaning (`@codebase` in the Claude panel) | ✅ | Local BM25 index over 40-line chunks (identifiers split into words; `git ls-files`, so .gitignore holds), refreshed by mtime on each search. Claude (Haiku) turns the question into code terms — only the question is sent — and both rankings are combined. Search panel ✨ mode, Go ▸ Search Codebase by Meaning…, and `@codebase` in a Claude message adds the 8 best chunks. Measured on Athena's sources: right file in the top 5 for 14/15 questions (BM25 alone 13/15; Apple's on-device embeddings 4/15, so not used) |
| 1.5 | AI explanation of an error / "Fix with Claude" from Problems | ✅ | Problems: ✨ button and context menu (Fix / Explain, per problem or all in a file); ⌘. menu: Fix / Explain with Claude for the caret line's problems. The message carries each problem with numbered code around it |

## 2. Agents (Devin, Cursor background agents)

| # | Item | Status | Notes |
|---|---|---|---|
| 2.1 | Background agents: a task runs headless in its own worktree, shows progress, ends in a branch and an optional PR | ✅ | View ▸ New Background Agent… / the 👥 button in Claude's tab bar: a worktree + branch per task and a Claude tab that works there without taking focus (permission mode chosen per agent). Agents list: status (working / needs you / ready / stopped, badge on the button), changed files with diffs against the start, Commit (Claude writes the message), Merge into your branch (a conflict is aborted), Push & PR (`gh pr create`), Discard. Records in `.git/athena-agents`, so agents survive a restart and continue their session. Not live-tested: `gh pr create` (it would open a real PR) |
| 2.2 | Remote Control and teleport | ❓ | publishes sessions to claude.ai; needs the user's OK for a live check |

## 3. Refactoring and inspections (WebStorm)

| # | Item | Status | Notes |
|---|---|---|---|
| 3.1 | "Refactor This" menu (⌃T): extract variable / constant / function / method, move, inline, change signature, from the language server's `refactor.*` actions | ✅ | already in Athena: ⌃T with Extract / Inline / Move / Rewrite groups from the language server |
| 3.2 | Project-wide inspections: run the type checker and linter over the whole project into Problems | 🟡 | Run Diagnostics now runs every linter the project has over the whole project: ESLint and Biome on `.`, tsc, ruff, pyright and `cargo check` (Python/Rust tools found in the project's virtualenv or installed; parsers checked against real ruff 0.17, pyright 1.1.414 and cargo output). On save: ruff per file (on by default), pyright and cargo check optional in Settings. **Left: `go vet`** — the Go toolchain isn't installed here and downloading it for a check was blocked, so its output format couldn't be verified; not added rather than guessed. |

## 4. Languages, debugging, tests

| # | Item | Status | Notes |
|---|---|---|---|
| 4.1 | Language servers: ESLint, Tailwind, PHP, Java, Kotlin, C/C++, Ruby, Bash, TOML, Markdown, GraphQL, Prisma, Astro, Dockerfile, SQL | 🟡 | Done: PHP (intelephense), Bash, GraphQL, Prisma, Astro (TypeScript SDK passed), Dockerfile, SQL, C/C++ (clangd), TOML (taplo), Ruby (ruby-lsp), each started by a real test here; Java (jdtls), Kotlin and Markdown (marksman) use their documented commands, not run here (not installed). Prisma and Astro are new languages (highlighting, comments, folding). Pull diagnostics for servers that only report on request (ruby-lsp), `workspaceFolders` in initialize, servers run in the project folder. Left: ESLint and Tailwind beside the main server |
| 4.2 | Debuggers: Go (Delve), Rust/C/C++ (lldb-dap), Chrome / browser (js-debug `pwa-chrome`), PHP (Xdebug) | ⬜ | |
| 4.3 | Test runners: Playwright, Mocha, Go, Cargo, PHPUnit, RSpec | ⬜ | |
| 4.4 | Test coverage in the gutter and a coverage view (lcov, Istanbul JSON, coverage.py, Go cover profiles) | ⬜ | |
| 4.5 | CPU profiler for Node (`--cpu-prof`) with a flame chart | ⬜ | |

## 5. Editor

| # | Item | Status | Notes |
|---|---|---|---|
| 5.1 | Vim mode | ⬜ | |
| 5.2 | Jupyter notebooks: open, edit and run `.ipynb` cells | ⬜ | runs through the user's Jupyter install |
| 5.3 | Tree-sitter highlighting | ⬜ | decided 2026-12-07: add SwiftTreeSitter + grammars; regex highlighter stays as the fallback |

## 6. Ecosystem and environment

| # | Item | Status | Notes |
|---|---|---|---|
| 6.1 | Docker panel: containers, images, logs, start/stop, Compose | ⬜ | `docker` CLI |
| 6.2 | Settings sync between Macs through a synced folder (iCloud Drive or any) | ⬜ | no server needed |
| 6.3 | Remote development over SSH: files, terminal, search, language servers on the host | ⬜ | |
| 6.4 | Dev Containers: open a folder inside its container | ⬜ | `devcontainer` CLI / `docker exec` |
| 6.5 | Live collaboration (Live Share / Code With Me) | ⬜ | decided 2026-12-07: same network only, Mac to Mac, no server — shared editing, cursors, follow mode, shared terminal |
| 6.6 | Extensions | ⬜ | decided 2026-12-07: keep ADR 0001; import VS Code assets — themes, TextMate grammars, snippets, language servers — from extension packages or Open VSX, without running extension code |
| 6.7 | Localization | ⬜ | decided 2026-12-07: String Catalog; Bulgarian, German, French, Spanish, Japanese, Chinese (Simplified), Korean |
| 6.8 | Windows and Linux | ⛔ | Athena is AppKit + SwiftUI, which exist only on macOS; it would be a different app |
