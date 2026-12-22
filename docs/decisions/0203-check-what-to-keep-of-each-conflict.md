# 203. Check what to keep of each conflict

Accepted on 2026-12-21. This replaces the band, its buttons and the separate **Mark Resolved** of [decision 60](0060-resolve-conflicts-in-the-diff-panel.md), and the way [decision 140](0140-draw-a-conflicts-band-and-its-sides-as-the-canvas-does.md) drew them. It also changes what an agent's answer does there and in a jj workspace ([decision 153](0153-resolve-a-jj-conflict-with-an-agent.md)). What the sides are called, writing only over what Roga read, keeping one side's whole version and the dialogs that lead to a conflict still hold.

## Context

A conflict was a red band with **Keep main's**, **Keep origin/main's**, **Keep Both** and **Edit…** at its end, over two tinted blocks. Keeping one took the blocks away and left a gray band with **Show Sides** and **Undo**. Once a file had no conflicts left, someone pressed **Mark Resolved**, and only then did Commit count it.

It worked, but it asked people to learn it. The buttons were away from the lines they were about, and four of them sat on every conflict. Changing an answer meant finding Undo first. An agent's answer went into the file before anyone had read it. And Mark Resolved was a step with nothing to decide in it, whose name says little to someone who hasn't used `git add` for this.

We drew four options on the design canvas, on the page "Resolving conflicts", and kept them in [`docs/design/conflicts`](../design/conflicts/README.md):

- **A, check what you keep.** Each version is a big button with the check that stages a file. This is the one we chose.
- **B, switch in place.** One place in the file, with a switch over it that previews each version. It's the smallest, but it hides the versions from each other, and comparing them is most of the work.
- **C, one at a time.** Resolving takes the window, with the versions side by side and the result under them. It's the most guided, but it takes away the rest of the file and history.
- **D, start from an answer.** The agent resolves what it can first, and someone accepts or changes each answer. It's quick when the agent is right, and it asks people to review rather than to decide.

## Decision

**Each conflict is a card in the file, and each version in it is one button with a check.** The check is the one that stages a file ([decision 191](0191-draw-a-staged-files-check-in-commits-orange.md)), and it means the same thing: this goes in. A click anywhere on a version checks it, and another click unchecks it, so there's no Undo to find. The version that's kept goes on the file's own white, and the other one folds to its name on gray, where a click brings it back. Checking both keeps both, with ours first as in git's markers, and **Swap** turns that around.

**The words each side changed are marked.** They're marked against what both sides started from, which `git merge-file -p --diff3 --object-id` gives without touching the file. The words between the two sides would mark a change twice when only one of them made it.

**A file is staged by its last answer.** There's no Mark Resolved. When every conflict in a file has an answer, Roga runs `git add` and the file's dashed box becomes a checked one. Unchecking a version runs `git update-index --unresolve`, which puts the three versions back in git's index and leaves the file alone. Clicking the file's checked box puts all of its conflicts back. The cards stay where they are after that, so an answer can change until the merge is committed.

Decision 60 kept Mark Resolved so that someone would look over the whole file before it counted. The file is still there to look over, and so is each answer, with Commit after them. What the step added was a second place to say the same thing.

**A file with no conflict markers has the same two checks.** When one side deleted a file that the other changed, one version is the file and the other says **This side deleted the file**. A binary file has two versions that say so. Before this, such a file showed as a patch, with its choices in a menu.

**A file that was resolved somewhere else can be staged as it is.** Once an editor or an agent in the terminal has written a file with no markers left, its box can be checked like any other file's. Until then the box is dashed and does nothing, where Mark Resolved used to stage a file with its markers in it.

**An agent's answer is one more version, and nobody has checked it.** **Ask Claude** on a card, or **Resolve** on the file's row for all of its conflicts, adds a version called **Suggested by Claude Code** with a sentence on why. The file stays as it is until someone checks it. An agent that can't tell which side is right is asked to say so, and its reason goes at the foot of the card in place of a guess. It says so with a mark that the instructions ask for in place of the lines. When we tried the real agents, Codex did that, and Claude Code and OpenCode mostly wrote the mark as if it were the lines, so Roga reads it either way and never offers it as a line of the file. Once it has said something about a conflict, the button for asking goes.

**Your own lines are typed in the card,** in the place and the font they'll have in the file, starting from what's kept or from both sides. Command-Return keeps them and Escape closes the box. They stay on the card as a version too. These lines and an agent's end as the rest of the file's do, so a file with Windows line endings keeps them.

**The pane says how many conflicts are left,** in place of the check for every file, with arrows that go to the next one that has no answer. The first click can scroll a card under the pointer, where a second one would check a version nobody chose, so clicks that go on in the same place stay the arrow's. Commit counts conflicts rather than files, as `5 Conflicts Left`. The title row and history count files, as `Merging · 2 files conflict`, since a worktree that isn't showing only has git's list to count from.

**The keyboard does all of it.** The conflict with an orange edge is the one the keys are about: 1 and 2 check a side, 3 checks both, E opens the box for writing, C asks the agent, and the up and down arrows go from one conflict to the next and on to the next file.

**A jj workspace has the cards and no checks on its files,** since jj has no index. A file there has nothing left once each of its conflicts has an answer, and squashing the fix is still what resolves it ([decision 145](0145-resolve-a-jj-conflict-where-it-starts.md)).

## What we left out

- **Checking an agent's answer for you when it's sure.** What's staged goes in the next commit, and an agent that's sure can still be wrong.
- **Remembering answers after Roga quits.** The file and git's index have the result. What's lost is the card, and the file's menu puts the conflicts back.
- **Keeping parts of a version.** Write Your Own does it, starting from both.

## Consequences

- Resolving a merge is as many clicks as it has conflicts, and then Commit.
- A file can be staged a moment after its last click, with nothing asked. Unchecking takes it back out.
- Conflicts that are resolved to exactly what `HEAD` has leave git's list of changes. Roga keeps such a file in its own list until the merge is done, so that its answers can still change.
- What an agent sends back has a new form, with a reason for each conflict in place of one explanation for the file.
