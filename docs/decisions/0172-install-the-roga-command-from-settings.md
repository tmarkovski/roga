# 172. Install the `roga` command from Settings

Accepted on 2026-12-11. This replaces the paragraph of [decision 169](0169-open-a-repository-from-the-terminal-with-roga.md) that left the `roga` command to Homebrew and gave everyone else a command to paste.

## Context

Decision 169 put `roga` on the PATH through Homebrew's cask, which links `Contents/Helpers/roga` with `binary`. Everyone who downloaded Roga got a line in the README instead: `sudo mkdir -p /usr/local/bin && sudo ln -sf /Applications/Roga.app/Contents/Helpers/roga /usr/local/bin/roga`. Pasting a `sudo` command from a web page is a poor thing to ask, and the link breaks when Roga moves.

On a stock Mac, `/usr/local/bin` belongs to root and may not exist yet, though `/etc/paths` lists it. Many developers already have a folder of their own on their PATH. Claude Code's installer puts `claude` in `~/.local/bin`, and some people keep `~/bin`. VS Code and Zed install their commands into `/usr/local/bin` through macOS's administrator password dialog.

These were weighed and left out:

- Homebrew's own `/opt/homebrew/bin`, which is on the PATH of most developers with an Apple Silicon Mac and can be written without a password. Someone who downloaded Roga didn't ask Homebrew for anything, and a file Homebrew didn't put in its folder would surprise them.
- Adding `~/.local/bin` to the PATH in a shell's profile. The profile is the person's own.
- Offering the command in setup. Setup covers what Roga needs in order to work, and this is optional. Anyone upgrading never sees setup again, so the command has to be in Settings either way.

## Decision

**Settings › General has a Command-line tool row,** between Terminal and the update switches. It's the same for everyone, however they installed Roga and whichever version they started with. While the command works, or will once it's installed, its gray text starts with both ways to use it: "Type roga in a terminal to open the repository you're in, or roga -s to open it in a window of its own without adding it to the sidebar." `-s` is the one option `roga` has, and nobody would guess it. Once there are more, the row can point to `roga --help` instead. Then the text says what the button will change, as in "Install adds a link at ~/.local/bin/roga.", and the row has one button.

**Install links the helper into the first folder in the login shell's PATH from this list:**

1. `~/.local/bin`
2. `~/bin`

The folder has to be writable without a password, or, if it doesn't exist yet, creatable without one. Without such a folder, the link goes into `/usr/local/bin`: straight away when that folder is writable, as Homebrew on an Intel Mac leaves it, and otherwise through macOS's administrator dialog. The row names the link's path before anyone clicks, adds "and asks for an administrator password" when one is needed, and the button then reads Install….

**The administrator dialog comes from `osascript`,** with `do shell script … with administrator privileges`. Its prompt names Roga, "Roga wants to install the roga command in /usr/local/bin.", because the dialog would otherwise say that osascript wants to make changes. The command and the prompt reach the script as arguments, and every path in the command is in single quotes, so nothing in a path is read as AppleScript or as shell. Cancel changes nothing and shows nothing.

**The PATH is the login shell's,** the one Roga reads at launch to find git ([decision 3](0003-use-the-users-git.md), [decision 97](0097-start-from-last-launchs-path-and-open-the-shown-repository-first.md)), so no other shell starts. Rescan in Settings › Git reads it again.

**The row looks at the first `roga` in that PATH, as a shell finds it:**

- When it's a link to this copy's helper, the row says "Installed at …". Remove shows only for the link Roga made, which it keeps in its defaults as `commandLineToolLink`. Homebrew's link, and one made with the README's old command, point at the same helper, and Remove mustn't take those away.
- When it's a link to another copy of Roga, or to one that was moved or deleted, Update Link points it at this copy. A shell passes over a link that leads nowhere, so such a link counts only when nothing else called `roga` is in the PATH.
- When it's another program called `roga`, the row says where it is and leaves it alone.
- When macOS runs this copy from a temporary folder, as it does for an app opened where it was downloaded, the row asks for Roga to be moved to Applications first, because a link to it would break.

**No shell profile is edited.**

**The README tells people who downloaded Roga to click Install in Settings › General.** Homebrew's cask goes on linking the command itself.

## Consequences

- Someone who ran 0.0.19's `sudo` command sees the command as installed, with nothing to click. If they've moved Roga since, they get Update Link, which asks for the password.
- Sparkle updates Roga where it is, so the link keeps working through updates.
- A link Roga made stays if Roga is deleted, as Homebrew's would without `brew uninstall`. Remove takes it away first.
- Someone whose only choice is `/usr/local/bin` and who isn't an administrator can't install it this way. They can put `~/.local/bin` on their PATH and click Install again.
- 0.0.19's release notes keep the `sudo` command, because that's what 0.0.19 needs.
