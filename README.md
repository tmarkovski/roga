<h1 align="center"><img src="docs/design/branding/roga-mark.svg" width="96" height="96" alt=""><br>Roga</h1>

<p align="center">
  <strong>Rather Opinionated Git App</strong><br>
  A fast, native Git client for the Mac, made for reviewing what your agents wrote.
</p>

<p align="center">
  <a href="https://roga.sh">Website</a> ·
  <a href="https://roga.sh/download">Download</a> ·
  <a href="VISION.md">Vision</a> ·
  <a href="ROADMAP.md">Roadmap</a> ·
  <a href="ARCHITECTURE.md">Architecture</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="site/public/shots/window-dark.webp">
  <img src="site/public/shots/window-light.webp" alt="The Roga window: repositories and their agents in a sidebar, a tab for each worktree, a commit graph in the middle, branches on the right, and a commit's diff underneath.">
</picture>

Other Git clients were built for people clicking through Git. Today you're more likely to be watching agents work in parallel worktrees and reviewing what they did. Roga is a Mac app built for that. It's written in Swift, it's free, and all of the code is here.

## What it does

- Each worktree has a row in the sidebar, which shows whether its agent is working, finished or waiting for your OK. This works with Claude Code and Codex, through hooks you install from Settings, and with OpenCode, which needs no setup.
- You can review a branch the way you'd review a pull request: the commits since it left main, and one combined diff with the changed words highlighted.
- The agent you already use can resolve a merge conflict, write a commit message or work out why Git refused a command. Claude Code, Codex and OpenCode run on the sign-in you already have, so you don't need an API key or a paid AI add-on, and Roga adds no limits of its own. You can also add any other agent with a command line as a custom agent.
- Huge repositories stay fast. Roga reads Git's commit-graph file directly and loads only the rows on screen, and checking out a branch in the Linux kernel [takes about 0.4 seconds](docs/performance/README.md).
- Git stays in charge. Roga runs the Git you already have and keeps no hidden state, so you can drop to the command line at any moment.
- It can also replay a branch as a metro map, ending on a poster of what the team got done, and save it as a video or an image.

## Experimental support for jj

Roga also works in repositories that [jj](https://github.com/jj-vcs/jj) shares with Git, so you can follow agents in jj workspaces the same way you follow them in Git worktrees. The support is new and still experimental, so expect rough edges, and please [open an issue](https://github.com/tmarkovski/roga/issues) when something looks wrong.

In a jj workspace, the window uses jj's words: changes and their change IDs, bookmarks, the working copy and its description. Every edit there runs jj rather than Git. You can describe, commit, squash, split or discard the working copy, start a new change or edit one from history, rebase onto the trunk or onto another change, abandon a change, make, move, push and delete bookmarks, and make and delete workspaces. A conflict shows in the change where it starts, and you can resolve it there by hand or with an agent. Most edits can be undone from the branch row, and the Operation Log, a button on that row, can revert any operation.

It needs jj 0.48 or later, and the repository has to be colocated, which is jj's default, because Roga still reads history, diffs and files through Git.

## Installing

Roga needs macOS 15 or later. Download it from [roga.sh](https://roga.sh), or install it with Homebrew:

```bash
brew install --cask tmarkovski/roga/roga
```

It keeps itself up to date with Sparkle.

Roga runs your own git, which has to be 2.45 or later. On macOS 15, the git that comes with Xcode 16's Command Line Tools is 2.39.5, so if that's the one you have, install a newer git with Homebrew:

```bash
brew install git
```

## Opening a repository from the terminal

Type `roga` in a repository to open it in Roga, which adds it to the sidebar if it isn't there yet. `roga <path>` opens the repository that folder is in. `roga --standalone`, or `-s`, opens it in a window of its own, with no sidebar, and leaves the sidebar's list alone.

Homebrew puts `roga` on your PATH. If you downloaded Roga, click Install beside Command-line tool in Settings › General. It adds a link in the first of `~/.local/bin`, `~/bin` and `/usr/local/bin` that's on your PATH and doesn't need a password. If none of them will do, the link goes in `~/.local/bin`, and Settings gives you the line that puts that folder on your PATH.

## Finding your way around

| Read | To find out |
| --- | --- |
| [VISION.md](VISION.md) | What Roga is trying to be, and what it deliberately won't be |
| [ROADMAP.md](ROADMAP.md) | The order of the work, and what's coming next |
| [ARCHITECTURE.md](ARCHITECTURE.md) | How the app is put together |
| [docs/decisions](docs/decisions/README.md) | The decisions behind it and what was weighed for each one |
| [docs/performance](docs/performance/README.md) | What's been measured and improved |
| [site](site/README.md) | The landing page at roga.sh |

Almost all of the code is in the [RogaKit](RogaKit/Sources) package. Some good places to start reading it:

- [`CommitGraph`](RogaKit/Sources/CommitGraph) reads Git's commit-graph files, orders history and lays out the graph.
- [`RepositoryEngine`](RogaKit/Sources/RepositoryEngine) keeps one session per repository, loading history, status and diffs, and watching the file system.
- [`HistoryUI`](RogaKit/Sources/HistoryUI) and [`DiffUI`](RogaKit/Sources/DiffUI) draw the commit list and the diff view.
- [`AgentHooks`](RogaKit/Sources/AgentHooks) and [`AgentEngine`](RogaKit/Sources/AgentEngine) are how Roga hears from agents and runs them.
- [`RogaUI`](RogaKit/Sources/RogaUI) holds the windows, the sidebar and the models that connect them to everything above.

If something's broken or missing, [open an issue](https://github.com/tmarkovski/roga/issues).

## Building

Building Roga needs Xcode 27.2, which is the first version to create projects in the JSON format that `Roga.xcodeproj` uses. Open `Roga.xcodeproj` and run the Roga scheme. Development builds are signed to run on your own Mac, so you don't need a developer account.

You can build and test the RogaKit package without the Xcode project:

```bash
export SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH="$(sysctl -n hw.ncpu)"
swift test --package-path RogaKit
```

The first line caps how many tests run at once at the Mac's core count, which is what CI does. Without it, Swift Testing starts every test in a target at the same time, each test's time limit ends up covering the whole target, and hundreds of RogaUI tests time out. It's Swift Testing's own variable, even though the name still says experimental. Claude Code sessions in this repository pick it up from `.claude/settings.json`.

## License

Roga is licensed under the [Apache License 2.0](LICENSE).
