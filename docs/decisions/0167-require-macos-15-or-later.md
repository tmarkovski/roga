# 167. Require macOS 15 or later

Accepted on 2026-12-10. It supersedes [decision 2](0002-minimum-macos-26.md), which required macOS 26.

## Context

Decision 2 set the minimum at macOS 26, the release before the current one, so that Roga could rely on recent SwiftUI and Observation APIs. Someone on macOS 15 Sequoia then asked in [issue 230](https://github.com/tmarkovski/roga/issues/230) whether Roga uses anything that needs macOS 26. Many people still run Sequoia, and some stay on it on purpose to keep the look macOS had before Liquid Glass.

Building Roga with a macOS 15 target showed that it uses very little that's newer:

- `posix_spawn_file_actions_addchdir`, which starts git in a repository's folder. macOS 15 has the same function, under the name `posix_spawn_file_actions_addchdir_np`.
- `Observations`, in one place: noticing when Roga can ask Claude Code what's running.
- `NSMenu.automaticallyInsertsWritingToolsItems`, which came in macOS 15.2.

Everything else builds for macOS 15 as it is. That includes `isolated deinit`, which Swift back-deploys, and the app icon, for which Xcode also writes an `.icns` file that macOS 15 shows.

## Decision

**Roga's deployment target is macOS 15.0.** In general, Roga supports the current macOS release and the two before it. We still review the minimum each autumn when a new macOS ships, and record any change as a new decision.

The three places that needed something newer change:

- Roga calls `posix_spawn_file_actions_addchdir_np` on every version.
- A small stand-in for `Observations`, built on `withObservationTracking`, replaces it. It runs on every version, not only on macOS 15, so the tests check the code that people on macOS 15 run.
- Menus turn off Writing Tools only on macOS 15.2 and later, where it can be turned off.

## Consequences

- APIs that are newer than macOS 15 need availability checks, with a fallback on macOS 15. The compiler finds them, since the target is macOS 15.
- We test on all three supported releases. Roga looks different on macOS 15: the title bar, toolbar, sidebar and standard controls are macOS 15's, without Liquid Glass, and the design's measurements were taken on macOS 27, so some may need adjusting there.
- CI builds and tests only on the `xcode-27` runner, so nothing checks Roga on macOS 15 automatically yet. Checks there are by hand, on a Mac or in a virtual machine running macOS 15.
- The Homebrew cask depends on macOS Sequoia. Sparkle's feed takes the minimum from the app, so people on macOS 15 are offered updates once a release with this target is out.
- Apple's git comes with the Command Line Tools, and Xcode 16's, which many Macs on macOS 15 have, install git 2.39.5. That's older than 2.45, the minimum in [decision 8](0008-require-git-2-45.md), so on such a Mac Roga says "Can't Use Git" and points to its Git settings until a newer git is installed. The README says to install one with Homebrew.
- When macOS 28 ships, the yearly review will probably drop macOS 15.
