# Changelog

All notable changes to this project are written in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
This project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [2.0.0] - 2026-12-26

### Added

- **Automatic switching with your sessions.** Near a limit, Clauds can go to the account with room by itself. Your
  shared Code sessions save their work before the switch and continue after it.
- **Safe switch.** Before a switch quits Claude, Clauds looks at the open Code sessions. It can ask them to save a
  work log and to pause, waits until all are ready, and continues them after the switch.
- **The next account.** The panel names the best account to go to, or the one that is back first.
- **Work log plugin.** Clauds comes with the Claude Code plugin worklog-guard 1.7.1 and offers to install it, for you or
  for an organization. Without a yes it installs nothing.
- **Pause at.** You set at which part of the 5-hour limit sessions pause and Clauds acts: 70% to 98%.
- The panel shows on which day the week of each account starts again.
- The menu bar icon shows how much of the 5-hour limit is used, and when a limit is reached.
- A question near a limit has the choices Switch Once, Always Switch, and Not Now.

### Changed

- New design of the panel, and a new app icon.
- The choices near a limit are now in the panel, with the names Off, Ask, and Always. A new installation starts with
  Ask. An installation that has accounts keeps its choice.
- Ask and Always need Share Code sessions. If it is off, the choice becomes Off, and the panel says that. With
  Side by Side on, the choice stays.
- Auto-switch picks the next account by the reset times too, so that less of the weekly limits is lost.
  It starts at 95% of the 5-hour limit or 98% of a weekly limit (before: 90% of any limit).
  The next account must be at 80% or less of its 5-hour limit and 93% or less of each weekly limit
  (before: 80% of every limit). The current account needs live numbers too.
- Orange starts at 80% and red at 95% (before: 60% and 85%).

### Fixed

- Auto-switch could go to an account with a full limit, if claude.ai named more than three limits or a
  limit that the app could not read.
- Auto-switch could go to an account that Claude never opened, and stop at its sign-in screen.
- A change of Share Code sessions or Side by Side that failed could leave the session folders half changed. Now
  everything goes back to the state before.

## [1.0.1] - 2026-11-25

### Fixed

- A switch could stop with "Claude did not quit" after 20 seconds, and Claude stayed closed, although
  Claude had quit. The app trusted the answer of macOS about the quit, and that answer could stay
  wrong. The app now checks the Claude process itself, and it waits up to 60 seconds.

### Added

- README: a link to the port for KDE Plasma on Linux, made by a different maintainer.

## [1.0.0] - 2026-11-16

First release with the name Clauds.

### Added

- Menu bar panel with one card for each Claude account.
- Switch the Claude desktop app between accounts. Each account stays signed in.
- Side by Side mode: one Claude copy for each account, all open at the same time.
- Shared Code sessions between accounts, with a record of the owner of each session.
- Share Code sessions in Side by Side. Off by default, with a warning, because it is risky.
- Live plan usage for each account: 5-hour, weekly, and weekly per-model limits, with reset times.
- Auto-switch near a limit (… menu): off, ask first, or automatic. Off by default.
- Activity indicator while usage numbers load, and a notice when they cannot load.
- Sign-in window for live usage that closes by itself.
- A claude.ai chat window for each account.
- Self-update from GitHub releases, with Sparkle. The app shows the release notes and lets the user
  install, skip, or wait. Each update must have a valid EdDSA signature.
- Start at Login.
- About window.
- Release download as a DMG file (universal, ad-hoc signed, not notarized).
- Data from the first app name ("Claude Switcher") moves to the new folder at the first start
  while Claude is closed.

[Unreleased]: https://github.com/codeFi/clauds/compare/v2.0.0...HEAD
[2.0.0]: https://github.com/codeFi/clauds/compare/v1.0.1...v2.0.0
[1.0.1]: https://github.com/codeFi/clauds/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/codeFi/clauds/releases/tag/v1.0.0
