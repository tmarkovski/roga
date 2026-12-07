# 141. Ask in the window when git or ssh needs a credential

Accepted on 2026-12-07. This does what [decision 20](0020-fetch-when-yaga-becomes-active.md) left for later: a fetch, pull or push that someone asks for can now ask for a password, a passphrase, or whether to trust a host.

## Context

Roga runs every git command with `GIT_TERMINAL_PROMPT=0`, because nobody can see a terminal that git might wait on. So when no credential helper had a password, or ssh needed a key's passphrase or met a host it had never seen, the push failed, and git's message said why ([issue 187](https://github.com/tmarkovski/roga/issues/187)). The way out was to answer once in a terminal and come back.

We looked at three ways in:

- **askpass.** git and ssh both have a standard way to ask a program instead of a terminal. They run the program that `GIT_ASKPASS` or `SSH_ASKPASS` names, with the question as its only argument, and read the answer from what it prints. git uses it even with terminal prompts turned off, and only after every credential helper has come up empty.
- **Git Credential Manager's windows.** Git Credential Manager shows its own sign-in windows by default, and while it does, git never gets to askpass. Its settings for handing GitHub's and Bitbucket's prompts to another program use a protocol that isn't documented, and they cover only the hosts it knows.
- **Being a credential helper.** Roga could keep passwords itself, in the Keychain, and hand them to git. It's the only way to offer Touch ID, since the secret would sit behind it, but it puts Roga in charge of people's secrets, beside the helpers they already chose.

askpass covers git over HTTPS and ssh alike, leaves what's kept to the credential helpers people already use, and needs nothing installed. Touch ID can come later, as a decision of its own.

## Decision

**The `roga` helper answers askpass too.** The helper in `Contents/Helpers`, which agents' hooks already run ([decision 41](0041-agents-status-from-their-hooks-and-messages-from-their-clis.md)), has a second job. When git or ssh runs it with `ROGA_ASKPASS_SOCKET` and `ROGA_ASKPASS_TOKEN` set and the question as its only argument, it sends the question to the copy of Roga that started git, waits for as long as someone takes, and prints the answer. When nobody answers, it exits with status 1, which git reports as a failure to read the answer. Hooks pass several arguments, starting with `hook`, so they still reach the hooks. The code is in a new module, `Askpass`, which links only Foundation, as `AgentHooks` does.

**Only the copy of Roga that ran the command can be asked, and only while it runs.** Each copy listens on a socket of its own, in a new folder in its temporary folder that only the user can open (`0700`, with the socket `0600`), and it accepts connections only from the same user. Each command gets a token that's good until the command ends. A question with any other token gets no answer, so another program can't use the socket to put a prompt in front of someone.

**Commands someone asks for can ask, and Roga's own can't.** `BranchModel.run`, which runs pull, push, fetch, deleting from a remote and the rest of what the branch row and history do, sets a task-local, `GitPrompts.environment`, around its work. `Git.start` adds it to every command the work runs: `GIT_ASKPASS` and `SSH_ASKPASS` naming the helper, `SSH_ASKPASS_REQUIRE=force`, and the two variables above. A command's own environment wins, so the fetch Roga runs by itself, which turns asking off, still never asks. `GIT_TERMINAL_PROMPT=0` stays.

**One sheet asks, on the window that ran the command.** Neither git nor ssh says what kind of question it's asking, so the sheet reads that from the question's text:

- git's `Username for '…'` gets a username and a password together, under "Sign in to github.com", and the password answers git's next question without a second sheet. For github.com, gitlab.com and bitbucket.org, a note says to use a token as the password.
- A password, an SSH key's passphrase ("Unlock id_ed25519"), and any question the sheet doesn't recognize get one field that hides what's typed.
- ssh's question about a host it hasn't seen gets "Trust github.com?" with the fingerprint. Trust and Connect takes a click, since pressing Return could be a slip.

The command block shows the question exactly as it was asked. When Roga isn't the active app, its Dock icon bounces once. Cancel answers nothing, which stops the command, and no failure dialog follows, since the person chose it. The sheet's words follow [decision 88](0088-messages-dont-narrate-what-roga-did.md): they say what to enter, and they don't name Roga.

**Roga keeps nothing.** What's typed goes to git or ssh and nowhere else. When a sign-in works, git hands it to the user's credential helpers to keep, as it does in a terminal, so the next push doesn't ask.

## Consequences

- Someone without a credential helper is asked every time.
- Git Credential Manager still shows its own windows before git gets to askpass. It hasn't been tried with Roga.
- Cloning from Add Repositories doesn't ask yet, because it doesn't go through `BranchModel.run`.
- When Roga is killed rather than quit, its socket's folder stays in the temporary folder until macOS clears it.
- Touch ID isn't part of this. It would need Roga to keep the secrets, as a credential helper. An SSH agent such as 1Password's or Secretive already asks with Touch ID, and ssh never gets to askpass when the agent has the key.
- The tests run real `git credential fill` and `ssh-keygen` through the helper, and a test copy of the app showed the sheet for a local server that needs a password and for a local `sshd` it hadn't seen. Nobody has yet pushed by typing a password into the sheet.
