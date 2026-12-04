# Changelog

All notable changes to Hoardless. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- Automatic releases: merging a version bump to `main` publishes a GitHub release with a DMG, a zip and checksums.
- Pull request builds that fail on warnings and upload the app for testing.
- `scripts/bump-version.sh`, `scripts/package.sh` and `scripts/release-notes.sh`.

## [0.3.0] - 2026-12-04

### Added
- Similar Photos: groups look-alike photos with a perceptual hash.
- Login Items: lists launch agents and daemons, and turns off user agents.
- Cleanup History: every removal is recorded, with one-click Put Back from the Trash.
- Menu bar item with free space and a junk estimate, low-space notifications, weekly junk check, and a Settings window.
- Junk Cleaner: `node_modules`, Homebrew/pip/Yarn caches, iOS Simulator devices, iPhone and iPad backups, installers and disk images, old Downloads, Mail and Messages attachments.
- Junk Cleaner: choose individual items, not just whole categories, with a filter field.

### Changed
- Colorful redesign based on the app icon, with an accent color per screen.

## [0.2.0] - 2026-12-04

### Added
- Large & Old Files, Duplicates, and App Uninstaller screens.
- Docker Desktop disk image in Junk Cleaner.
- Parallel scanning in Disk Explorer.
- App icon, and release workflow ready for signing and notarization.

## [0.1.0] - 2026-12-04

### Added
- First version: Disk Explorer with treemap, Junk Cleaner, everything moved to the Trash.
