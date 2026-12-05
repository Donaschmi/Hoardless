# Changelog

All notable changes to Hoardless. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.4.0] - 2026-12-05

### Added

- Storage Overview: splits the disk into Applications, your home folder, System Data and purgeable space, explains what System Data holds, and lists local Time Machine snapshots.
- Cleanup Basket: collect items with Add to Basket in Disk Explorer, Large & Old Files, Duplicates and Similar Photos, then review them and move them to the Trash together. Duplicates and Similar Photos always leave one copy out of the basket.
- Remove Download (Keep in iCloud) in Disk Explorer and Large & Old Files: frees the local copy of iCloud Drive files without deleting them.
- Quick Look: press Space (or use the context menu) to preview the selected file in Disk Explorer and Large & Old Files; Quick Look in the Duplicates and Similar Photos context menus.
- Duplicates and Similar Photos: Keep Oldest Only / Keep Best Only for a single group, and a second click on Select All but Oldest/Best clears the selection.
- Disk Explorer shows folders in the map as soon as they're scanned, instead of a spinner until the end.
- Settings › Never scan: folders that are never scanned or suggested for removal.
- Full Disk Access check: a banner explains what's hidden without it and opens the right Settings pane; the Junk Cleaner and Settings show it too.
- French translation. The app follows the macOS language.
- Optional update check (off by default, Settings › Updates): once a day Hoardless asks GitHub for the latest release and shows a banner with a download link. Check Now works any time.
- Homebrew: `brew tap donaschmi/hoardless https://github.com/Donaschmi/Hoardless && brew install --cask hoardless`.
- For contributors: unit tests (`swift test`) and a missing-translation check run on every pull request; automatic releases with a DMG, a zip and checksums; `scripts/bump-version.sh`, `scripts/package.sh` and `scripts/release-notes.sh`.

### Changed

- Faster scanning: folders are read in bulk (`getattrlistbulk`) by a pool of workers that share the work evenly, so one huge folder no longer runs on a single core.
- One shared scan: Large & Old Files, Duplicates and Similar Photos reuse a recent scan from any screen (up to 15 minutes old) and start right away. Scan forces a fresh look.
- Similar Photos compares photos with a BK-tree instead of every pair, and remembers photo fingerprints between scans (in ~/Library/Caches), so large libraries are much faster and a second scan is nearly instant.
- The Disk Explorer map is drawn in a single Canvas: smooth with thousands of tiles (up to 2,000 now), with a hover highlight and a label showing the item under the pointer.

### Fixed

- Hard links and APFS clones are counted once in the Disk Explorer, so folder sizes are no longer inflated. They show a link icon.
- Duplicates no longer lists clones of the same file (removing them frees nothing), and counts clones once in the space that can be freed.
- Large & Old Files lists each hard-linked file once.
- App Uninstaller no longer squeezes the sidebar.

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
