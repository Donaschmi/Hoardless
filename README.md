<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="Hoardless icon">

# Hoardless

**See what's filling your Mac, and clean it up safely. Free and open source.**

[![Build](https://github.com/Donaschmi/Hoardless/actions/workflows/build.yml/badge.svg)](https://github.com/Donaschmi/Hoardless/actions/workflows/build.yml)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-2B3A85)
![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-22C3AD)
[![License: MIT](https://img.shields.io/badge/License-MIT-7FF2E0.svg)](LICENSE)

[Website](https://donaschmi.github.io/Hoardless/) · [Features](#features) · [Install](#install) · [Build from source](#build-from-source) · [Safety](#safety-first) · [FAQ](#faq) · [Contributing](#contributing)

</div>

---

Hoardless is a native macOS app in the spirit of CleanMyMac, DaisyDisk and GrandPerspective, free and open source. It shows you where your disk space went, finds junk you can safely remove, and moves anything you pick to the Trash, so every cleanup can be undone.

<p align="center"><img src="docs/screenshot-explorer.webp" width="800" alt="Disk Explorer showing a home folder as a treemap and a sorted list"></p>

<table>
  <tr>
    <td align="center" width="50%"><img src="docs/screenshot-overview.webp" alt="Storage Overview"><br><b>Storage Overview</b>: what fills your disk, System Data included</td>
    <td align="center" width="50%"><img src="docs/screenshot-junk.webp" alt="Junk Cleaner"><br><b>Junk Cleaner</b>: pick whole categories or single items</td>
  </tr>
  <tr>
    <td align="center" width="50%"><img src="docs/screenshot-large.webp" alt="Large &amp; Old Files"><br><b>Large &amp; Old Files</b>: big files you haven't touched in a while</td>
    <td align="center" width="50%"><img src="docs/screenshot-widget.png" width="346" alt="Hoardless menu bar panel"><br><b>Menu bar</b>: free space and a quick junk check</td>
  </tr>
</table>

## Features

| | |
|---|---|
| 🗺️ **Disk Explorer** | Scan any folder and see it as a colorful treemap and a sorted list. Drill into folders, reveal in Finder, move to Trash. Scans run in parallel and never leave the disk you started on. |
| 🕰️ **Large & Old Files** | Every file over a size you choose, filtered by how long since you last opened or changed it. |
| 👯 **Duplicates** | Finds files with identical content (size, then first 64 KB, then full SHA-256). Always keeps at least one copy. |
| 🖼️ **Similar Photos** | Groups look-alike photos and screenshots with a perceptual hash: bursts, resized copies, edited versions. Keeps the best one by default. |
| ✨ **Junk Cleaner** | App caches, logs, Xcode DerivedData, simulators, `node_modules`, Homebrew/pip/npm/Gradle/Cargo caches, the Docker Desktop disk image, old installers, stale Downloads, Mail and Messages attachments. Pick whole categories or single items. |
| 🧹 **App Uninstaller** | Removes an app together with what it leaves in your Library: settings, caches, containers, saved state, launch agents. |
| ⏻ **Login Items** | Lists launch agents and daemons, shows which app they belong to and which are orphans, and turns off the ones you don't want. |
| ↩️ **Cleanup History** | Everything Hoardless removed, grouped by day, with one-click **Put Back** while it's still in the Trash. |
| 📊 **Menu bar** | Free space at a glance, a quick junk estimate, a warning when the disk is nearly full, and a weekly junk check. |

## Safety first

Hoardless is built to be hard to misuse:

- **Nothing is deleted permanently.** Every item goes to the Trash and is recorded in Cleanup History, where you can put it back.
- **Protected locations are refused**, including your home folder, Documents, Desktop, Library, Applications, and system folders.
- **Nothing is selected unless it's safe.** Only caches, logs and build data are pre-selected in Junk Cleaner. Everything else is opt-in.
- **Apps are checked first.** Apple apps can't be uninstalled, running apps must be quit, and Docker or the Simulator must be closed before their data is touched.
- **At least one copy is always kept** in Duplicates and Similar Photos.
- **No tracking, no account.** Hoardless never sends your data anywhere. The only network call is the optional update check (off by default), which reads GitHub's public list of releases.

Hoardless is provided as is, without any warranty (see the [MIT license](LICENSE)). It's careful, but it can't know which files matter to you: look at what you've selected before you clean, keep a backup (Time Machine or similar), and check the Trash before you empty it.

## Install

Hoardless isn't on the App Store. You can either:

- **Download a release:** grab `Hoardless.dmg` (or `.zip`) from [Releases](https://github.com/Donaschmi/Hoardless/releases), open it and move `Hoardless.app` to Applications. See [Opening the app the first time](#opening-the-app-the-first-time).
- **Install with Homebrew:**

  ```sh
  brew tap donaschmi/hoardless https://github.com/Donaschmi/Hoardless
  brew install --cask hoardless
  ```

  The cask installs the latest release and removes the download quarantine, so there's no warning to click through. Update with `brew upgrade --cask --greedy hoardless`.
- **Build it yourself** (below). It takes about a minute.

If you turn on Settings › Updates, Hoardless checks GitHub for a new release once a day (only the public releases API is called) and shows a banner with a download link. It can't update itself because it isn't signed by Apple.

Then give Hoardless **Full Disk Access** in System Settings › Privacy & Security for complete results. Without it, some protected folders (Mail, Messages, iPhone backups) show a lock and count as empty.

**Requirements:** macOS 13 Ventura or later. Apple silicon and Intel.

### Opening the app the first time

Hoardless is free and isn't signed with a paid Apple Developer ID, so macOS warns that it can't check it for malware. The code is all here, and every release is built by GitHub Actions from this repository. To open it once:

- **macOS 15 Sequoia and later:** open Hoardless, click **Done** on the warning, then go to System Settings › Privacy & Security, scroll down and click **Open Anyway**.
- **macOS 13–14:** right-click Hoardless in Applications, choose **Open**, then **Open** again.
- **If macOS says the app "is damaged"**, or you prefer the Terminal, remove the download quarantine flag:

  ```sh
  xattr -dr com.apple.quarantine /Applications/Hoardless.app
  ```

After that it opens normally, including after updates you install the same way.

## Build from source

You need Xcode or the Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/Donaschmi/Hoardless.git
cd Hoardless
./scripts/build-app.sh        # builds build/Hoardless.app
swift test                    # runs the unit tests (needs Xcode)
open build/Hoardless.app
```

Other options:

```sh
swift run                         # run straight from the terminal
UNIVERSAL=1 ./scripts/build-app.sh   # Apple silicon + Intel (needs Xcode)
```

You can also open `Package.swift` in Xcode and press **Run**. If `swift build` fails because of a broken Command Line Tools install, `build-app.sh` falls back to compiling with `swiftc` against an installed SDK.

### Project layout

```
Sources/Hoardless/
├── HoardlessApp.swift      App, menu bar item and Settings scenes
├── ContentView.swift       Sidebar and screen switching
├── Theme.swift             Colors, gradients and shared UI pieces
├── DiskScanner.swift       Parallel folder scanner (Disk Explorer)
├── Treemap.swift           Squarified treemap layout and view
├── JunkCleaner.swift       Junk categories and cleaner screen
├── Duplicates.swift        Content-based duplicate finder
├── SimilarPhotos.swift     Perceptual-hash photo grouping
├── LargeFiles.swift        Large & old files
├── Uninstaller.swift       App + leftovers removal
├── LoginItems.swift        Launch agents and daemons
├── History.swift           Cleanup history and Put Back
├── Monitor.swift           Free space, notifications, Settings
└── Trash.swift             The only place files are removed (to the Trash)
```

## Releases

Releases are automatic. Run `./scripts/bump-version.sh 0.4.0`, fill in the new CHANGELOG section and merge to `main`: the [Release workflow](.github/workflows/release.yml) sees the new version in `Info.plist`, builds a universal app and publishes `Hoardless.dmg`, `Hoardless.zip` and checksums with the CHANGELOG notes. Pushing a `v*` tag or running the workflow by hand works too. See [RELEASING.md](RELEASING.md) for details, including the repository secrets that turn on signing and notarization.

Every pull request is built by the [Build workflow](.github/workflows/build.yml), which fails on compiler warnings and uploads the app as a downloadable artifact.

## FAQ

**Is it safe to delete caches?**
Yes. Apps rebuild their caches when needed. Some apps may be a little slower the first time after a cleanup. Quit apps first for best results.

**Why do sizes differ from Finder?**
Hoardless shows space actually used on disk. APFS clones and hard links can make the same data appear in more than one place, and Finder sometimes shows file length instead.

**Why does a folder show a lock icon?**
macOS protects it. Grant Full Disk Access to Hoardless in System Settings › Privacy & Security.

**Can I get something back after emptying the Trash?**
No. Once you empty the Trash, the data is gone, unless you have a Time Machine backup.

## Roadmap

- Exclusion list for folders you never want touched
- Smarter Downloads cleanup (already-installed `.dmg`s)
- Localization

Ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Contributing

Bug reports, feature ideas and pull requests are all welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first. The short version: keep everything going through `Trash.move`, test on a real Mac, and keep the UI friendly.

## License

[MIT](LICENSE). Use it, fork it, ship it.

<div align="center"><sub>Made with SwiftUI. Hoardless is an independent project and is not affiliated with Apple or with the makers of CleanMyMac, DaisyDisk or GrandPerspective. Mac and macOS are trademarks of Apple Inc.</sub></div>
