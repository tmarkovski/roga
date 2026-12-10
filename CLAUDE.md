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

This repository uses jj, colocated with git. Use jj to commit, describe
changes and move bookmarks, and do each task in its own jj workspace
(`jj workspace add`) rather than a git worktree. Leave the changes in other
workspaces alone, since they're someone else's work in progress. git still
works for reading history and for anything jj doesn't do.
