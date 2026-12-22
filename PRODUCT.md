# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

The primary user is an experienced engineer who already knows Git well and works in the terminal. More and more of their code is written by coding agents, such as Claude Code and Codex, running in parallel worktrees. They keep Roga open beside the terminal to read history, review what they and their agents changed, stage precisely, and run routine Git operations without typing them. They don't need Git explained to them. They want speed, a shortcut for every action, no confirmation dialogs for routine operations, and to see what Git is actually doing.

The secondary audience is people who are newer to Git. They should still be able to find their way, because the app is clear rather than simplified: actions carry the Git terms they map to, and destructive operations explain what they will change before they run. Roga has no beginner modes or wizards.

Visitors to the landing page at roga.sh are developers deciding whether to download and try it.

## Product Purpose

Roga, short for "Rather Opinionated Git App", is a fast, native Git client for the Mac, made for reviewing what your agents wrote. It is free and open source under the Apache License 2.0.

Other Git clients were built for people clicking through Git. Today an engineer is more likely to be watching agents work in parallel worktrees and reviewing what they did, and Roga is built for that. It succeeds when an engineer keeps it open all day next to the terminal, when reviewing an agent's branch feels as comfortable as reviewing a pull request, and when a repository the size of the Linux kernel feels as quick as a small one.

## Positioning

VISION.md names four things Roga does better than other Mac Git clients, in this order of priority:

1. **It stays fast on huge repositories.** Roga reads Git's commit-graph file directly and loads only the rows on screen. Speed is measured against large public repositories such as Linux and Chromium, and regressions are treated as bugs.
2. **It feels like a first-party Mac app.** It is written in Swift on the platform's own frameworks, with standard menus, windows and text handling, full keyboard navigation, and no web views standing in for native UI. Where Roga draws something itself, such as the commit graph, that part still behaves the way Mac users expect.
3. **It understands how people work with coding agents.** Worktrees are first-class, the sidebar shows whether each worktree's agent is working, waiting or finished, and a branch can be reviewed the way a pull request is. When Roga asks an agent for help, it uses the Claude Code or Codex the user already has, with their existing sign-in, so there are no API keys, no paid AI add-on and no limits imposed by Roga.
4. **It makes history editing approachable.** Interactive rebase, splitting, squashing and rewording should become things people do casually. This is planned for release 3 and isn't built yet.

Underneath all four, Git stays in charge. Roga runs the user's own git and keeps no hidden state, so the user can drop to the command line at any moment.

## Operating Context

- Roga runs beside a terminal, and the user moves between the two constantly. Anything Roga does has to leave the repository in a state the command line agrees with.
- Everything happens in one main window. A sidebar lists repositories grouped by organization, with their worktrees and each worktree's agent status. The commit graph starts with a row for each worktree that has uncommitted files or an agent with something to say, and the branch, Fetch, Pull, Push and the message box are at its foot. The panels beside it show the selected commit, changes or branch with its diff, and a card that opens from the branch's name lists worktrees, branches, remotes, stashes, tags and submodules.
- Agents report what they are doing through hooks that the user installs from Settings. Roga can also ask an agent to resolve a merge conflict, write a commit message, or work out why Git refused a command. The user reviews every result, and suggested commands run only after the user approves them.
- Roga can replay a branch's history as a metro map, dressed as a departure board, ending on a poster of what the team got done, and save it as a video or an image.
- Roga is distributed outside the Mac App Store, signed and notarized, with Sparkle updates and a Homebrew cask. Its versions say when a release was made, such as 26.12.1 for the first of December 2026, which is also the release that ended the beta ([decision 204](docs/decisions/0204-number-releases-by-year-and-month.md)).
- Product and interface choices are recorded in `docs/decisions`, one file per decision. Records aren't rewritten; a new record supersedes an old one. Design boards for individual features live in `docs/design`.

## Capabilities and Constraints

- **Platform.** Roga is a macOS app, not an iOS app. It requires macOS 15 or later and is written in Swift 6 with SwiftUI and AppKit; the commit list is an `NSTableView` and the diff view is a TextKit 1 text view. The platform above is recorded as `ios` only because Impeccable has no macOS value and `ios` is the closest match to Apple's design language. Mac conventions override any iPhone-specific guidance: the menu bar, multiple windows, a keyboard shortcut for every action, pointer and hover states, right-click menus, and restored windows all apply, while touch-target sizes, tab bars and Simulator screenshots do not. Visual checks come from running the app on the Mac.
- **Git.** Roga requires git 2.45 or later and uses the user's own git, configuration, credential helpers and SSH setup. Background commands run with `--no-optional-locks` so that Roga never holds the index lock while someone else is running git.
- **Built today (release 1):** history from the commit-graph file, unified diffs with changed words highlighted, worktrees and uncommitted changes, branch review against the merge base, live refresh through FSEvents, and stashes. Roga also checks out, resets, merges, rebases, cherry-picks and reverts from a commit's or a branch's menu; stages, unstages and discards files and hunks; commits and amends; fetches, pulls and pushes; manages remotes and worktrees; signs commits and checks signatures; resolves conflicts in the diff panel; clones from a URL; and replays history.
- **Next (release 1.1):** file history, search across commits, and blame.
- **Later:** staging by line, renaming branches, passphrase prompts, and creating and applying stashes in release 2; a visual interactive rebase in release 3.
- **Not planned yet, each needing its own decision:** side-by-side diffs, syntax highlighting, a merge conflict editor, Git LFS, and integration with GitHub or other hosts.
- **Non-goals:** Roga won't be cross-platform, a hosting client, an editor or IDE, or a replacement for Git with its own branching model.
- **Performance targets** on a repository the size of Linux: the first screen of history is ready within 100 ms when a commit-graph file exists; scrolling, jumping, selecting a commit and new commits arriving never take longer than two frames; and status for a worktree finishes within 300 ms.
- **Terminology.** Roga uses Git's own names, such as worktree, stash, HEAD, upstream, merge base and hunk. Following decision 72, permission requests are called "approval" and questions are called "response".
- **Landing page.** roga.sh is static files in `site/public` with no build step, served by Cloudflare Workers. Its content security policy lives in `site/public/_headers`.

## Brand Commitments

- **Name.** The app is Roga, "Rather Opinionated Git App", at roga.sh. It was called Yaga until decision 34, and older records still use that name.
- **The house.** The mascot is a house on chicken legs, leaning into a walking stride. It moves whenever git does something Roga can show: it pushes or heaves in the title row during a push or a pull, drops through the Fetch button on a thread during a fetch, and plays its windows while an agent works. In the About window it turns around now and then, and whenever it's clicked (decision 130). Its animations are drawn from joints in Swift (decision 21). It respects Reduce Motion, and Settings can turn it off entirely (decision 112).
- **Humor.** A little humor is welcome, and it belongs to the house and the history replay. The rest of the interface stays plain and factual.
- **Logo and app icon.** The mark, the wordmark, the full logo and their monochrome versions in `docs/design/branding` stay as drawn. The logo uses orange `#D54802` and ink `#16150E`. The app icon in `App/AppIcon.icon` is the orange house on paper `#FAF6EE`, which becomes ink in dark mode. The house's outline is also copied into `HouseOutline.swift` and `site/public/index.html`, and nothing keeps those copies in step automatically.
- **Interface wording** (decisions 66, 72, 88 and 102):
  - Headings name the subject, buttons name the action, and supporting text states the behavior or the consequence directly, using familiar software and Git terms.
  - Menu rows use sentence case, and buttons use title case.
  - Messages say what happened or what's wrong without making Roga the subject, as in "Couldn't open … as a repository." Roga is named only where it tells Roga apart from something else, such as its own hooks or another copy of the app.
  - Settings descriptions are a sentence or two of the kind other Mac apps use. They say what a setting does, not how Roga works.
  - No conversational filler, and no narration of what Roga "says" or "thinks".
- **Site copy** (`site/README.md`): lead with concrete workflows, which are reviewing branches, managing worktrees and tracking coding agents in a native Mac app. Use direct headings and short, factual descriptions. Avoid competitor comparisons, sales slogans and exaggerated claims. Link performance numbers to their measurements, label upcoming features, and keep page metadata consistent with the visible copy.

## Evidence on Hand

- **Screenshots** in `site/public/shots/`, in light and dark, taken from a real build pointed at made-up repositories so that nobody's real work appears. The agents in them come from real hook events, and the agent replies come from a stand-in `claude` command. They need retaking when the window has changed enough to look out of date, and the README uses `window-light.webp` and `window-dark.webp`.
- **Performance measurements** in `docs/performance/`. Checking out a branch in the Linux kernel went from about 2.8 seconds to 0.4, and history now shows about 550 ms after launch instead of 950 with 16 repositories listed.
- **Brand artwork** in `docs/design/branding/`, and design boards for individual features in `docs/design/*/`.
- **Release notes** in `docs/release-notes/`.
- **Absences.** There are no testimonials, customer logos, user counts, download numbers, press coverage or reviews. Roga is free, so there is no pricing. Future work must not invent any of these.

## Product Principles

1. **Git is the source of truth.** Roga never keeps hidden state about a repository that could drift from what `git` sees, so the user can switch between Roga and the command line at any moment.
2. **The keyboard comes first.** Every action has a shortcut, and the mouse is never required.
3. **Speed is part of correctness.** A feature that makes large repositories slow isn't finished.
4. **Show what Git is doing.** Roga names things the way Git names them, dialogs say what will happen and show the command, and an agent's suggested commands run only after the user approves them.
5. **Follow the Mac, and draw only where it serves people better.** When the platform has a convention, Roga follows it. Where Roga draws its own interface, it still behaves the way Mac users expect.

## Accessibility & Inclusion

- Roga follows the system's appearance, accent color and accessibility settings, and supports light and dark appearance throughout.
- Parts that Roga draws itself, such as the commit graph, still need VoiceOver support, the usual keyboard shortcuts and restored windows. Release 1.1 is done only when every action has a keyboard shortcut and the commit list works with VoiceOver; issues 5 and 12 track this.
- Animated views respect Reduce Motion, and the house's animations can be turned off in Settings for anyone who wants a quieter window.
