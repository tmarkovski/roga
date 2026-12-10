# 169. Open a repository from the terminal with `roga`

Accepted on 2026-12-10.

## Context

[Issue 233](https://github.com/tmarkovski/roga/issues/233) asked to start Roga from a terminal with `roga` or `roga .`, as Fork's command does. Roga keeps many repositories in its sidebar, so `roga .` could mean either of two things: the main window, with that repository selected, or a window that shows only that repository. The person who asked was happy with either one as the default, as long as an option gave the other.

Roga already ships a command-line program, `Contents/Helpers/roga`, which agents' hooks run ([decision 89](0089-turn-agents-off-in-one-place.md)) and git runs to ask for credentials ([decision 144](0144-ask-in-the-window-when-git-or-ssh-needs-a-credential.md)).

## Decision

**`roga` opens the repository in the main window.** `roga`, `roga .` and `roga <path>` open the repository the folder is in. The main window in front switches to the worktree that holds the folder, and Roga adds the repository to the sidebar first if it isn't there. With no main window open, a new one opens. A path to a file stands for the folder it's in.

**`roga --standalone`, or `-s`, opens a window with only that repository.** The window has no sidebar, no button to show one, and nothing to add repositories with. View › Show Sidebar and File › Clone Repository… are off while it's in front, and File › Open… opens a main window. It shows the worktree tabs, the branch row, history and the refs panel, and Settings stays in the app menu. The repository isn't added to the sidebar or saved. When the sidebar lists it already, the window shares its session. Otherwise `RepositoryList` keeps it open while a standalone window shows it and closes it once the last one closes. macOS brings standalone windows back with the others, and each one opens its repository again. Adding the repository from a main window moves it into the sidebar with the session it has, and removing it from the sidebar leaves it open for the window.

**The helper says when a folder isn't in a repository, before anything opens.** It looks for the repository the way git does, without running git: a `.git` folder that holds a git directory, a `.git` file that names one, as a linked worktree has, or a bare repository's own folder. Otherwise it prints `roga: <folder> isn't in a git repository.`, exits with 1, and leaves Roga alone. A `.git` file that names a git directory that's gone fails too, because git refuses it. Roga still asks git. When git refuses a folder the helper let through, Roga says why in a dialog, or in the window itself when it's a standalone window.

**LaunchServices carries the folder to Roga.** The helper asks it to open the folder with the app it's in, which launches Roga when it isn't running and brings it to the front. For a standalone window, it adds `standalone` as the open-documents event's `keyAEPropData`. Roga lists folders as a kind of document it can view, at the rank None, so it never becomes the app that opens folders, and `open -a Roga <folder>` or a folder dropped on its Dock icon does what `roga` does.

**Roga takes the events itself.** Left to AppKit, each event made SwiftUI open an extra window, and so did the event that launched Roga when macOS had restored windows. `handlesExternalEvents(matching:)` with no matches sent the events to the About window instead. So the app delegate installs its own handler for open-documents events before Roga finishes launching, and `FolderRequests` gives each folder to a window. SwiftUI then opens no window of its own when `roga` launches Roga. The folder goes to a main window macOS restored, or to a window Roga opens for it once it has launched.

**Homebrew puts `roga` on the PATH.** The cask links the helper with `binary`. The README gives the one command that links it for a copy from the download.

## Consequences

- A folder named `hook` or `worktree` has to be typed `./hook` or `./worktree`, since those words start the helper's other commands.
- The helper now links CoreServices too. Agents' hooks run it on every tool call, so 300 launches were timed with and without it, and they took the same time.
- The menus' sidebar settings, such as grouping by organization, apply to the main windows' sidebars when a standalone window is in front.
- `--new-window` and other options for the behaviors the issue mentioned can come later, and would reach Roga the same way.
