import Testing
@testable import RogaUI

/// Which parts of a name the sidebar dims (decision 210).
@MainActor
@Suite struct SidebarNameTests {
    private func parts(_ name: String) -> [String] {
        let name = SidebarName(name)
        return [name.prefix, name.core, name.suffix]
    }

    @Test func aPlainNameIsAllRead() {
        #expect(parts("main") == ["", "main", ""])
        #expect(parts("fix-login") == ["", "fix-login", ""])
        #expect(parts("") == ["", "", ""])
    }

    @Test func everythingUpToTheLastSlashIsDimmed() {
        #expect(parts("agent/fix-login") == ["agent/", "fix-login", ""])
        #expect(parts("tm/agent/fix-login") == ["tm/agent/", "fix-login", ""])
        #expect(parts("acme/api") == ["acme/", "api", ""])
        // Nothing follows this slash, so there's nothing else to read.
        #expect(parts("release/") == ["", "release/", ""])
    }

    @Test func aHashAtTheEndIsDimmed() {
        #expect(parts("tm/sidebar-redesign-f4b7f8") == ["tm/", "sidebar-redesign", "-f4b7f8"])
        #expect(parts("fix-login-3f9a2c1") == ["", "fix-login", "-3f9a2c1"])
        #expect(parts("fix-login-3f9a2c1d") == ["", "fix-login", "-3f9a2c1d"])
    }

    @Test func aWordOrANumberAtTheEndIsRead() {
        // Hex letters alone make words, and digits alone make dates and
        // issue numbers.
        #expect(parts("the-last-decade") == ["", "the-last-decade", ""])
        #expect(parts("release-202612") == ["", "release-202612", ""])
        // Too short, too long, or not what a tool writes.
        #expect(parts("fix-a1b2c") == ["", "fix-a1b2c", ""])
        #expect(parts("fix-a1b2c3d4e") == ["", "fix-a1b2c3d4e", ""])
        #expect(parts("fix-F4B7F8") == ["", "fix-F4B7F8", ""])
        #expect(parts("fix-f4b7g8") == ["", "fix-f4b7g8", ""])
        // A name that's only a hash keeps it.
        #expect(parts("-f4b7f8") == ["", "-f4b7f8", ""])
        #expect(parts("agent/-f4b7f8") == ["agent/", "-f4b7f8", ""])
    }
}
