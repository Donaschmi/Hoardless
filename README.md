# StorageCleaner

A free, open-source macOS app to see what is filling your disk and clean it up.

- **Disk Explorer**: scan any folder, see the biggest files and folders as a sorted list and a treemap, drill down, and move things to the Trash.
- **Junk Cleaner**: finds app caches, logs, Xcode build data, simulator caches and developer package caches, and moves the ones you pick to the Trash.

Nothing is ever deleted permanently: everything goes to the Trash, so you can put it back. Important folders (your home folder, Documents, Library, system folders and so on) are refused outright.

## Requirements

macOS 13 Ventura or later, and Xcode or the Command Line Tools (`xcode-select --install`).

## Run it

```sh
git clone https://github.com/Donaschmi/StorageCleaner.git
cd StorageCleaner
swift run                    # quick run from the terminal
./scripts/build-app.sh       # or build build/StorageCleaner.app
open build/StorageCleaner.app
```

You can also open `Package.swift` in Xcode and press Run.

For complete results, give the app **Full Disk Access** in System Settings › Privacy & Security. Without it, some protected folders show a lock icon and are counted as empty.

## Notes

- Sizes are on-disk sizes. Files shared through APFS clones or hard links may be counted more than once.
- Scans stay on one volume and never follow symbolic links.

## Roadmap ideas

- App uninstaller (app plus its leftover files)
- Find large and old files, duplicates
- Faster parallel scanning
- Signed and notarized release builds

## License

MIT, see [LICENSE](LICENSE).
