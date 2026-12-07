/// Who can answer git when it asks for something, such as a password, a token
/// or an SSH key's passphrase.
///
/// Every command runs with `GIT_TERMINAL_PROMPT=0`, because nobody would see a
/// prompt in a terminal. For something someone asked for, such as a push, the
/// part of Roga that's waiting for it sets this around the work, and every git
/// command the work runs gets these variables, which point git and ssh at an
/// askpass program that can ask in Roga. A command's own environment still
/// wins, so the fetch Roga runs by itself never asks (decision 20).
public enum GitPrompts {
    @TaskLocal public static var environment: [String: String] = [:]
}
