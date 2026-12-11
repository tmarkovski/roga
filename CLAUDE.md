## Interface wording

When you add or change text people see in the app, such as titles, messages,
notes, button and field labels, Settings help or setup copy:

- Follow decision 72 and decision 88. Say what to do or what happened. Name
  Roga only where it tells Roga apart from something else.
- Before committing, run the new and changed strings through the humanizer
  skill, if it's available, and apply what it finds. Leave strings you
  didn't touch alone.
- Update the tests that check the old text in the same commit.
- In the PR description, list each changed string, old and new.

## Agents

When Roga supports a new agent, add it where README.md and
site/public/index.html name the agents Roga works with, including the
page's meta descriptions.

## Version control

jj is optional here: some people work on this repository with jj colocated
with git, and others with git alone. Check which one the folder you're
working in uses before you commit or start a task:

- If it has a `.jj` folder at its top, use jj to commit, describe changes
  and move bookmarks, and do each task in its own jj workspace
  (`jj workspace add`) rather than a git worktree. git still works for
  reading history and for anything jj doesn't do.
- If it doesn't, use git as usual, with a branch or a git worktree for each
  task. Don't run jj there, even if a folder above it has a `.jj`, because
  jj would act on that folder's working copy instead.

Either way, leave the changes in other workspaces and worktrees alone, since
they're someone else's work in progress.
