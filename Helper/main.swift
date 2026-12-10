// The `roga` helper, kept in Roga.app/Contents/Helpers. Agents' hooks run it
// (decision 41), and so do git and ssh, as their askpass program, for the
// commands someone asked Roga to run. In a repository jj shares, Claude Code's
// worktree hooks run it to make and remove jj workspaces (decision 160). Typed
// in a terminal, as `roga` or `roga <path>`, it opens the repository in Roga
// (decision 169). All of it is in AgentHooks and Askpass, where it can be
// tested.
import AgentHooks
import Askpass

if AskpassHelper.isAsked() {
    AskpassHelper.main()  // never returns, and exits with status 1 when nobody answered
}
if WorktreeHook.isAsked() {
    WorktreeHook.main()  // never returns, and exits with status 1 when it couldn't
}
if OpenCommand.isAsked() {
    OpenCommand.main()  // never returns, and exits with status 1 or 2 when it couldn't
}
HookHelper.main()  // never returns, and always exits with status 0
