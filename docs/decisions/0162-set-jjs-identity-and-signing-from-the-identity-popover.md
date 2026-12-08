# 162. Set jj's identity and signing from the identity popover

Accepted on 2026-12-08. It supersedes the part of [decision 142](0142-write-through-jj-in-a-jj-workspace.md) that showed jj's name and email read-only, with `jj config set` commands to copy into a terminal, and didn't read how jj signs.

## Context

The commit with 0.0.17's notes was made in a jj workspace and went out unsigned, although git signs every commit on the Mac that made it. jj reads none of git's settings, and its `signing.backend` is `none` until something sets it. Nothing in the window said so, because decision 142 left how jj signs unread: a jj repository's person had no shield and no warning either way.

Decision 142 also made the identity popover read-only in a jj repository, since writing git's config would change nothing there. It showed jj's name and email with the commands that set them, so changing either meant going to a terminal, and signing wasn't in it at all.

jj signs with the same programs and keys as git: gpg for OpenPGP, gpgsm for X.509 and ssh-keygen for SSH. It writes the signature into the same `gpgsig` header, so the commit panel's signature line (decision 104) already checks what jj signs. Only the settings differ:

| What it says | git | jj |
| --- | --- | --- |
| Whether new commits are signed | `commit.gpgsign` | `signing.behavior`: `own` signs your own, `force` signs every one, `keep` only signs again what was signed, `drop` signs none |
| The format | `gpg.format`, OpenPGP when it's not set | `signing.backend`, `gpg`, `ssh`, `gpgsm` or `none`, which is the default |
| The key | `user.signingkey` | `signing.key` |
| An SSH key that's only in an agent | `key::ssh-ed25519 AAAA…` | `ssh-ed25519 AAAA…` |
| SSH signing with no key | `gpg.ssh.defaultKeyCommand` picks one | nothing picks one, and every command that writes a change fails |
| The program for each format | `gpg.program`, `gpg.ssh.program`, `gpg.x509.program` | `signing.backends.gpg.program`, `.ssh.program`, `.gpgsm.program` |
| Where it's written | `git config --local` or `--global` | `jj config set --repo` or `--user` |

## Decision

**The popover is the same in a jj repository, and Save writes jj's config.** It has the same Name and Email, Sign commits with the key under it, New Key…, Save to, Use Global, and the block of the commands Save runs. Its line under the title says `jj's config for roga and its workspaces`. Each change runs `jj config set` or `jj config unset` in the repository's first workspace, whose config every workspace reads, with `--ignore-working-copy`, since writing config changes no change and records no operation. This Repository writes `--repo`, and Every Repository writes `--user`. A workspace's own setting shows where it comes from, as a worktree's does, and isn't changed.

**Signing on is `own`, and Off is `drop`.** `own` signs the changes you make, which is what `commit.gpgsign` does for git. Off is `drop` rather than jj's default, `keep`, because git doesn't sign a commit it rebases while signing is off, and `keep` would sign again every signed change jj rewrites, asking for a passphrase or a touch each time. Off leaves the backend and the key as they are, as it leaves `gpg.format` for git. A format writes `signing.backend` whenever signing goes on, even for OpenPGP, because jj has no backend until one is named, where git's default is OpenPGP. Roga reads a jj repository as signing when `signing.backend` names a program and `signing.behavior` is `own` or `force`.

**Values are written the way jj reads them.** In a jj repository, the Key field's list writes a key that's only in an agent without git's `key::`, and Save drops it from a key typed or filled in with it. jj reads a value as TOML when it can and as a string when it can't, so `0x4ED556E9729E000F` would be saved as a number and `true` as a boolean. A value that TOML would read as anything other than a string, because it starts with a digit, a sign, a quote or a bracket or is a TOML word such as `true`, is quoted as a TOML string. The rest, such as a name, an email, a path or a backend, go as they're typed, so the commands in the block read as someone would type them. `jj config unset` of a setting that isn't there does nothing, as `git config --unset` does.

**Use Global goes back to jj's user config.** Roga reads jj's settings with one `jj config list --include-overridden`, which also lists what a repository's config hides, so the popover knows what the user config says on its own and shows it when Use Global removes the repository's value. A value from jj's user config has no words beside its label, as a value from `~/.gitconfig` has none.

**Where jj sets nothing, the fields start from git's global config,** so that one Save makes jj commit and sign as git does. The name and the email come from git's when jj has none. Signing comes when jj sets neither `signing.backend` nor `signing.behavior` and git signs, with git's format and key, and for SSH only with a key, since jj has nothing that picks one. Nothing is written until Save, and while a filled-in field would be saved, the popover says "Filled in from your git config, which jj doesn't read. Save to give jj the same settings."

**The signing programs are jj's own.** Which formats can be chosen (decision 108), the gpg that lists OpenPGP keys, whether 1Password's `op-ssh-sign` signs through the agent `~/.ssh/config` names, and what New Key… runs all go by jj's `signing.backends` settings in a jj repository, with git's defaults for the programs. Their notes name jj's settings, as in `Can't find op-ssh-sign (set by signing.backends.ssh.program)`.

**SSH signing without a key is its own problem.** jj fails every command that records the files or writes a change, with "Signing key required", so the sidebar and the message box warn as they do for git, with "SSH signing requires signing.key. jj can't record or change anything here until it's set." The warning's Stop Signing runs `jj config set --repo signing.behavior drop`.

**The shield comes back.** The title row's person and the message box's line say whether jj signs, and the tooltip says with what, as they do for git.

## Consequences

- The global identity in Settings › Git is still git's. jj's user config is changed from a jj repository's popover with Every Repository.
- Settings › Git's list still has no Use Global for a jj repository whose email differs from the global git identity, since removing the repository's own email goes back to jj's user config, which can differ from git's too.
- Signing on push, with `signing.behavior = "drop"` and `revsets.git-sign-on-push`, isn't read or offered, so a repository that signs only when it pushes shows as not signed.
- The programs git names aren't copied to jj. Someone whose git signs through `op-ssh-sign` sets `signing.backends.ssh.program` for jj in a terminal before an agent's key in 1Password can sign there.
- The fields start from git's global config, read outside any repository, so a work email that `includeIf` gives a folder isn't what they start from.
- Setting jj's name or email changes the changes jj makes from then on. A working copy jj already made keeps the author it had until `jj metaedit --update-author` runs on it.
