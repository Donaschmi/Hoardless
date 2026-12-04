# Hoardless

A free, open-source macOS app to see what is filling your disk and clean it up.

- **Disk Explorer**: scan any folder, see the biggest files and folders as a sorted list and a treemap, drill down, and move things to the Trash. Scanning runs in parallel.
- **Large & Old Files**: lists big files, filtered by size and by how long since you last opened or changed them.
- **Duplicates**: finds files with identical content (compared by SHA-256, not by name) and always keeps at least one copy.
- **Junk Cleaner**: finds app caches, logs, Xcode build data, simulator caches, developer package caches and the Docker Desktop disk image, and moves the ones you pick to the Trash.
- **App Uninstaller**: removes an app together with the files it leaves in your Library (settings, caches, containers, saved state…). Apple apps and running apps are left alone.

Nothing is ever deleted permanently: everything goes to the Trash, so you can put it back. Important folders (your home folder, Documents, Library, system folders and so on) are refused outright.

## Requirements

macOS 13 Ventura or later, and Xcode or the Command Line Tools (`xcode-select --install`).

## Run it

```sh
git clone https://github.com/Donaschmi/Hoardless.git
cd Hoardless
swift run                    # quick run from the terminal
./scripts/build-app.sh       # or build build/Hoardless.app
open build/Hoardless.app
```

You can also open `Package.swift` in Xcode and press Run. If `swift build` fails because of a broken Command Line Tools install, `build-app.sh` falls back to compiling with `swiftc` directly.

For complete results, give the app **Full Disk Access** in System Settings › Privacy & Security. Without it, some protected folders show a lock icon and are counted as empty.

## Notes

- Sizes are on-disk sizes. Files shared through APFS clones or hard links may be counted more than once.
- Scans stay on one volume and never follow symbolic links.

## Releases

Push a tag such as `v0.2.0` and the Release workflow publishes `Hoardless.zip` on GitHub. To have it signed and notarized (so it opens without a warning), add these repository secrets from a paid Apple Developer account: `MACOS_CERTIFICATE` (base64 of a Developer ID Application .p12), `MACOS_CERTIFICATE_PASSWORD`, `DEVELOPER_ID`, `APPLE_ID`, `APPLE_TEAM_ID` and `APPLE_APP_PASSWORD`. Without them the release is ad-hoc signed and needs right-click › Open the first time.

You can also sign locally with `./scripts/sign-and-notarize.sh` after building.

## Ideas

- Scheduled reminders when free space runs low
- Menu bar item showing free space
- Exclusion list for folders you never want to touch

## License

MIT, see [LICENSE](LICENSE).
