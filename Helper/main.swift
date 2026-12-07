// The `roga` helper, kept in Roga.app/Contents/Helpers. Agents' hooks run it
// (decision 41), and so do git and ssh, as their askpass program, for the
// commands someone asked Roga to run. All of it is in AgentHooks and Askpass,
// where it can be tested.
import AgentHooks
import Askpass

if AskpassHelper.isAsked() {
    AskpassHelper.main()  // never returns, and exits with status 1 when nobody answered
}
HookHelper.main()  // never returns, and always exits with status 0
