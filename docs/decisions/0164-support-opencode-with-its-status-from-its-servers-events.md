# 164. Support OpenCode, with its status from its server's events

Accepted on 2026-12-10. It adds OpenCode to the agents [decision 41](0041-agents-status-from-their-hooks-and-messages-from-their-clis.md) named, and gives Roga a second way to hear what an agent is doing, for an agent with no hooks that run a program. Everything about Claude Code and Codex stays as decided.

## Context

OpenCode is an open-source coding agent with a terminal interface, a desktop app, and `opencode run` for a single request. It was asked for beside Claude Code and Codex.

Decision 41 shows what agents are doing from their hooks: each agent runs Roga's helper on its events, and the helper tells the app. OpenCode has no hooks like that. Its plugins are TypeScript modules that run inside OpenCode itself, so Roga would have to install code into every OpenCode session to hear from it.

OpenCode works differently in a way that helps. Every OpenCode window, terminal and run on a Mac talks to one background server per user, and that server sends every event of every session as server-sent events at `/api/event`. `opencode api GET <path>` asks that server for a path and prints the answer, finding the server's address and password in `~/.local/state/opencode/service.json` by itself. `opencode service status` prints the server's address while it runs and `stopped` while it doesn't, in about 50 ms, without starting it.

This was written against OpenCode 2.5.1. The event names aren't a documented API, so they were read from the events a real server sent and from OpenCode's own code.

## Decision

**OpenCode is an agent Roga finds and runs, as it does Claude Code and Codex.** Roga looks for `opencode` in the login shell's `PATH`, then in `~/.opencode/bin`, where OpenCode's installer puts it without always adding it to `PATH`, then in Homebrew's folders, `~/.local/bin` and `~/.bun/bin`, and last in the copies OpenCode's desktop app keeps for itself, newest first. It needs 2.5.1 or later. As for Claude Code, the first copy found wins rather than the newest.

**Generate, Resolve and Fix run `opencode run --standalone --archived --format json --agent plan`**, with `-m` for a model, and the instructions and the task together as the prompt, since OpenCode has no system prompt to set from the command line. Standard input carries the data, as for Codex.

- `--standalone` gives the run a server of its own, so its events never reach the shared server's, and a Generate never shows as a session in the sidebar.
- `--archived` keeps the run out of OpenCode's list of sessions.
- The plan agent can't edit files, and the environment turns off the tools too: `OPENCODE_CONFIG_CONTENT` sets one permission rule that denies everything. The same environment ignores the worktree's own OpenCode settings (`OPENCODE_DISABLE_PROJECT_CONFIG`), keeps OpenCode from reading Claude Code's files (`OPENCODE_DISABLE_CLAUDE_CODE`), and stops it from updating itself (`OPENCODE_DISABLE_AUTOUPDATE`).
- For a Claude model, OpenCode can run Claude Code, which saves a session of its own that `--archived` doesn't reach. An app that lists Claude Code's sessions then shows one more for each request. `CLAUDE_CODE_SKIP_PROMPT_HISTORY` in the same environment keeps Claude Code from saving them.

Roga takes the last text OpenCode printed as the message. When OpenCode prints an error, Roga shows its message, says OpenCode isn't signed in when the error's type is about authentication or it says 401, and says it reached a usage limit as for the other agents.

**OpenCode's model is typed, and it has no reasoning effort.** Its models are named by provider, as in `anthropic/claude-haiku-4-5`, and depend on the providers someone has connected, so its page has a field for the model, as Codex's does. OpenCode's effort is a variant of a model, as in `anthropic/claude-haiku-4-5#high`, and the variants differ from one model to the next, so Roga leaves the effort to the model's name. Its page has no Reasoning effort, and the Generate popover's menu for it has Model alone.

**Roga reads what OpenCode's sessions are doing from its server's events.** While Roga has found OpenCode and hears the hooks, it asks `opencode service status` whether the server runs, every 30 seconds while it doesn't. Roga never starts the server. While it runs, Roga reads `opencode api GET /api/event`, so it never reads OpenCode's password. When the events stop, because the server stopped, Roga asks again. `opencode api` usually fails as its server stops, so before Roga says it couldn't read OpenCode's sessions, it asks whether the server still runs, and says OpenCode isn't running when it doesn't.

Each event becomes the event Claude Code's hooks would have sent, so `AgentSessions` keeps OpenCode's sessions by the same rules, and the marks, the lines and the agent popover show OpenCode with its icon:

| OpenCode's event | Becomes |
| --- | --- |
| `session.created` | `SessionStart`, or `SubagentStart` for its parent when it has one |
| `session.step.started` | `CwdChanged`, the first time it names a session's folder |
| `session.execution.started` | `UserPromptSubmit` |
| `session.tool.called` | `PreToolUse`, with the tool's name from `session.tool.input.started` |
| `session.tool.success`, `session.tool.failed` | `PostToolUse`, `PostToolUseFailure` |
| `permission.asked` | `PermissionRequest` |
| `permission.replied` | `PreToolUse` once allowed, `PermissionDenied` once refused |
| `form.created` | `PreToolUse` of `question`, which waits for an answer |
| `form.replied`, `form.cancelled` | `PostToolUse` of `question` |
| `session.execution.succeeded` | `Stop`, with the first line of the reply from `session.text.ended` |
| `session.execution.failed` | `StopFailure` |
| `session.execution.interrupted` | `Interrupt` |
| `session.deleted` | `SessionEnd` |

As the helper does, Roga keeps only the session, its folder, the tool and the short line that says what the agent is doing (decision 47). It skips the events that carry each word of a reply as it's written before it reads them as JSON.

- **Every event carries the server's process**, which `/api/info` names, so OpenCode's sessions end when the server exits, as other agents' sessions end with their process.
- **Deleting a session ends it, and archiving doesn't.** `opencode run --archived` archives a session as it starts it, and someone can still use an archived session.
- **A session with a parent is a subagent of the parent's**, so its tools count as the parent's subagent, and its end is the parent's `SubagentStop`. Its permission requests and questions are the parent's own, since that's where someone answers them.
- **Once it's reading, Roga asks the server what's running,** for the sessions that started before Roga could hear them, as it asks Claude Code at launch. `/api/session/active` lists the sessions that are running, and `/api/session/<id>` says each one's folder and parent. The pending permission requests and questions are kept by folder, so Roga asks `/api/permission/request` and `/api/form` in each running session's folder for the ones that wait. A session Roga thought was working that the server no longer runs finished while Roga couldn't hear it, so it becomes idle.

**Settings and setup treat OpenCode as an agent without hooks.** It has a row in the Agents page's list and a page of its own. Under Status, its row says whether Roga reads its server, as in "Connected to OpenCode's server. Last activity 2 minutes ago in acme/api.", or "OpenCode isn't running. Roga connects when you open it.", and it has no Install or Remove. Setup lists it, and when it's the only agent in use, setup goes from Agents straight to Ready, and the Agents screen's button says Use Agents rather than Configure Hooks.

## Consequences

- While Roga has found OpenCode and its server isn't running, Roga runs `opencode service status` every 30 seconds.
- Each Generate leaves an archived session in OpenCode, because OpenCode has nothing like Codex's `--ephemeral`.
- The rule that denies every tool hasn't been seen to stop one in a real reply. OpenCode's free models reached their usage limit before that could be tried, so it rests on OpenCode's documentation and on the plan agent, which can't edit files anyway.
- `--standalone` adds about half a second to each Generate, Resolve and Fix.
- A later OpenCode that renames its events stops the marks rather than showing wrong ones, since Roga ignores events it doesn't know.
- A line of the event stream over 4 MB, such as a tool's whole output, is passed over.
- Settings › Agents › Status describes the marks as coming from the agents' hooks or OpenCode's server.

## Alternatives considered

- **A TypeScript plugin that sends hook events to Roga's socket.** OpenCode would then be an agent with hooks like the others, with Install and Remove. But Roga would put code inside every OpenCode session, and keep it working as OpenCode's plugin interface changes, where the event stream needs nothing installed.
- **Connecting to the server's address directly.** It saves a process, but Roga would read OpenCode's password from its state file, which `opencode api` reads for it.
- **Starting OpenCode's server when it isn't running.** Roga would have events to read from launch, but it would leave a server running for someone who only opened OpenCode once, and the marks only matter while OpenCode is open anyway.
- **Asking the server what's running every 30 seconds, as Roga asks Claude Code about quiet sessions.** The events say when a turn ends, and Roga asks again whenever it reconnects, so it would only add a process every half minute.
