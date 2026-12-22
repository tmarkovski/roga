# 204. Number releases by year and month, and end the beta

Accepted on 2026-12-22. It changes [decision 130](0130-an-about-window-with-the-house-at-dusk.md), where the About window had a Beta badge until 1.0.0.

## Context

Roga's releases went from 0.0.1 to 0.0.23 in about six weeks, and only the last number ever changed. The first two said nothing, and the last one only that a release came after another. Semantic versions tell people who build on something whether an update will break what they have. Nobody builds on Roga, so there was never a reason to change the other two.

What someone can use from a version is how old their copy is.

Roga was to be in beta until 1.0.0, so without a 1.0.0 something else has to end it. It has had 22 releases, it updates itself, and none of its open bugs crash it or lose anyone's work.

## Decision

**A version is the year, the month, and which of the month's releases it is.** The first release of December 2026 is 26.12.1, the next is 26.12.2, and the first of January is 27.1.1. The year has two digits.

**The month has no zero in front.** 27.01.1 isn't a valid semantic version, and tools that read versions that way would refuse it. The Release workflow stops at a tag that isn't written this way.

**The beta ends with 26.12.1.** The About window's Beta badge is gone, and the landing page stops saying beta once that release is out.

## What we left out

- **The day in place of the count.** Roga has had two releases in one day twice, and a version can only have three numbers, which is what Apple's `CFBundleShortVersionString` allows. A release that slipped past midnight would also need its notes renamed, since they're in a file with the version's name.
- **The year in four digits.** It says no more, and it's longer everywhere the version shows. Going from 26 to 2026 later would still count up, but going back wouldn't.
- **Staying on 0.0.x until a 1.0.0.** It keeps one version to make something of, but the versions before it say nothing.

## Consequences

- Updates work as they did. Sparkle compares build numbers, which are still the number of commits, so a copy of 0.0.23 is offered 26.12.1 like any other release.
- There's no going back to 1.0.0, which would look older than any release from 26.12.1 on.
- A version can look like one of macOS's, which Apple names after the year ahead. The site and the Homebrew cask say which macOS Roga needs.
- The releases up to 0.0.23 keep their versions, and their notes keep their names.
- The plugin with the hooks for agents still has a version of its own, `HookPlugin.version`, which only changes when the plugin does.
