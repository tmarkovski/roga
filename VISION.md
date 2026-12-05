# Vision

Roga is a fast, native Git client for macOS. It is free and open source, and its home is [roga.sh](https://roga.sh).

## Who it's for

Roga is built first for experienced engineers who already know Git well and don't need it explained. They want a visual layer that lets them read history, stage precisely, and rewrite commits faster than they could at the command line. Roga is designed around them: every action has a keyboard shortcut, routine operations don't ask for confirmation, and nothing Git does is hidden.

People who are newer to Git should still be able to find their way. Actions are labeled with the Git terms they map to, and destructive operations explain what they will change before they run. We don't add separate beginner modes or wizards.

## What makes Roga different

There are already good Git clients for the Mac. Roga aims to do four things better than they do, listed here roughly in order of priority.

### 1. It stays fast on huge repositories

Opening a repository with hundreds of thousands of commits should feel as quick as opening a small one. The app launches instantly, the commit graph scrolls smoothly at any depth, and status and diffs update without the user waiting. We measure this: we keep benchmarks against large public repositories, such as the Linux kernel and Chromium, and treat regressions as bugs.

### 2. It feels like a first-party Mac app

Roga is written in Swift and uses the platform's own frameworks, so it behaves the way Mac users expect. That means standard menus, windows, and text handling; full keyboard navigation; correct behavior with system settings such as appearance, accent color, and accessibility; and no web views standing in for native UI. Where the platform has a convention, we follow it. Some parts, like the commit graph, work better with a design of our own. We draw those ourselves and still give them the usual keyboard shortcuts, VoiceOver support, and restored windows.

### 3. It understands how people work with coding agents

More and more code is written by agents running in parallel worktrees, and reviewing that work is becoming a large part of an engineer's day. Roga treats this as one of its main workflows. Worktrees are first-class objects the user can see and switch between, branches that agents created are easy to find and compare, and a large change from someone else (human or agent) is as comfortable to review as a pull request.

### 4. It makes history editing approachable

Interactive rebase, splitting and squashing commits, reordering, and editing old commits should be easy enough that people do them casually. Roga makes these operations visual and direct: the user arranges the history they want, sees the result before applying it, and can abort cleanly if a rebase stops partway through.

## Principles

- **Git is the source of truth.** Roga never keeps its own hidden state about the repository that could drift from what `git` sees, so a user can switch between Roga and the command line at any moment.
- **The keyboard comes first.** Every action has a shortcut, and the mouse is never required.
- **Speed is part of correctness.** A feature that makes large repositories slow isn't finished.
- **Show what Git is doing.** We name things the way Git names them, and the user can always see the command an action corresponds to.

## Non-goals

Some things are out of scope, at least for now:

- Roga is a Mac app. Supporting other platforms would mean giving up the native feel that makes the project worth doing.
- It works with Git itself. It may link out to GitHub or other hosts, but it won't replicate their issue trackers, pull request discussions, or CI dashboards.
- It shows and stages code but doesn't try to replace the user's editor or IDE.
- It doesn't invent its own branching model or workflow on top of Git.

## Roadmap and decisions

The [roadmap](ROADMAP.md) sets out the order of the work, starting with a read-only first release. [ARCHITECTURE.md](ARCHITECTURE.md) describes how the app is put together, and [docs/decisions](docs/decisions/README.md) records specific decisions about how Roga is built and shipped.
