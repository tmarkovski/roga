# 173. Install the `roga` command without administrator rights

Accepted on 2026-12-11. This replaces the part of [decision 172](0172-install-the-roga-command-from-settings.md) that put the link in `/usr/local/bin` through macOS's administrator dialog. The rest of decision 172 stands.

## Context

Decision 172 fell back on `/usr/local/bin` when neither `~/.local/bin` nor `~/bin` was on the PATH, and asked for an administrator password through `osascript` with `do shell script … with administrator privileges`. That dialog never offers Touch ID, only a password field.

On macOS 27.2 the log for that dialog shows why. `authd` asks the notarization service about the process that requests `system.privilege.admin`, and SecurityAgent writes "AEWP notarized 0, biometry prohibited 1" when that process isn't notarized. Through `osascript`, the process that asks is `osascript`, which has no notarization ticket, so even a notarized Roga gets the password field. Asking from Roga itself would mean `AuthorizationExecuteWithPrivileges`, which has been deprecated since macOS 10.7.

Apple's Developer Technical Support says the same about the `osascript` route. In "BSD Privilege Escalation on macOS" (developer forums, last revised 2025) and an answer from 2022, it calls `do shell script … with administrator privileges` the equivalent of `sudo`, meant for system administrators rather than as an API, and not a valid alternative to `AuthorizationExecuteWithPrivileges`. For privileged work from an app, Apple's way is a launchd daemon registered with `SMAppService`.

These were weighed and left out:

- `AuthorizationCopyRights` and `AuthorizationExecuteWithPrivileges` from Roga itself, which would offer Touch ID in a notarized build. The second is deprecated, and Swift can only reach it through `dlsym`.
- A daemon registered with `SMAppService`, doing only the link, over XPC with each side checking the other's signature. It needs a second executable, signing and notarizing it with the app, and approval in System Settings › General › Login Items & Extensions before it runs, which an app can only open the pane for. That's a lot of machinery, and a process running as root, for one link.
- An installer package. Installer shows several screens for one link, and a package can't remove what it put there.
- Editing the shell's profile for the person, which decision 172 also left out. The profile is theirs.

## Decision

**Nothing Roga does runs as root.** Install links the helper into the first folder in the login shell's PATH, from this list, that can be written to without a password, or made without one when it doesn't exist yet:

1. `~/.local/bin`
2. `~/bin`
3. `/usr/local/bin`, which Homebrew leaves writable on an Intel Mac

**Without such a folder, the link goes into `~/.local/bin`,** and the row says so before anyone clicks: "Install adds a link at ~/.local/bin/roga. ~/.local/bin isn't on your PATH yet." Once the link is there, the row gives what puts the folder on the PATH for the login shell, with a button that copies it:

- For zsh: "Add this line to ~/.zshrc, then open a new terminal: `export PATH="$HOME/.local/bin:$PATH"`", with Copy Line.
- For bash, the same line for `~/.bash_profile`.
- For fish: "Run this once in a terminal: `fish_add_path ~/.local/bin`", with Copy Command.
- For any other shell, the row says to add the folder to the shell's PATH, and offers Remove.

While the folder still has to be put on the PATH, Roga reads the login shell's PATH again each time it becomes active, so the row notices once someone has added the line and come back from a terminal.

**A link only an administrator can change gets a command to copy, not a button.** When the first `roga` is a link to another copy of Roga, or to one that's gone, in a folder that can't be written without a password, as 0.0.19's `sudo` command left it, the row gives the command that points it at this copy, such as `sudo ln -sfh /Applications/Roga.app/Contents/Helpers/roga /usr/local/bin/roga`, with Copy Command. Roga never runs it.

**The administrator dialog and `osascript` are gone,** and so is every button title with an ellipsis.

## Consequences

- Install never asks for a password.
- Someone who has neither `~/.local/bin` nor `~/bin` on their PATH, and no writable `/usr/local/bin`, adds one line to their shell's file once. uv, pipx and Claude Code's installer already put `~/.local/bin` there for many developers.
- The command doesn't work in a terminal until that line is added and a new terminal opened, and the row says so until then.
- Someone who ran 0.0.19's `sudo` command and has since moved Roga copies one command to fix the link, the same kind of command 0.0.19 asked for.
- Decision 172 never shipped in a release, so nobody has a link Roga made in `/usr/local/bin` through the administrator dialog.
