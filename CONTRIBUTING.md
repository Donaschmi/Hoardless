# Contributing to Hoardless

Thanks for helping make Hoardless better!

## Reporting bugs and ideas

- **Bugs:** open an issue with the [bug report template](.github/ISSUE_TEMPLATE/bug_report.md). Include your macOS version, Mac model (Apple silicon or Intel) and the steps to reproduce.
- **Features:** open an issue with the [feature request template](.github/ISSUE_TEMPLATE/feature_request.md) and describe the problem you want solved.
- **Security or data-loss issues:** please report them privately, as described in [SECURITY.md](SECURITY.md).

## Development setup

1. Install Xcode or the Command Line Tools (`xcode-select --install`).
2. Clone the repo and build:
   ```sh
   ./scripts/build-app.sh && open build/Hoardless.app
   ```
3. Or open `Package.swift` in Xcode and press Run.
4. Run the unit tests with `swift test` (needs Xcode). Add a test when you change scanning or deletion code.
5. Hoardless is in English and French. The English text is the key. When you add or change UI text, add the French line to `Resources/fr.lproj/Localizable.strings` (interpolations become `%@` for text and `%lld` for numbers), and run `python3 scripts/check-localization.py` to list anything missing. Another language is a new `xx.lproj` folder plus an entry in `CFBundleLocalizations` in `Resources/Info.plist`.

## Ground rules

These keep Hoardless safe for everyone:

1. **Never delete permanently.** All removal goes through `Trash.move` (or `NSWorkspace.recycle` for apps), which also records Cleanup History. Don't call `removeItem`.
2. **Respect `Trash.isProtected`.** If you add a new place to clean, make sure it can't reach the home folder, Library root or system folders.
3. **Opt-in by default.** New junk categories should have `recommended: false` unless the data is regenerated automatically (caches, logs, build products).
4. **Explain consequences** in the UI, in plain words: what is removed and how to get it back.
5. **Stay offline.** No network calls, analytics or accounts. The one exception is the update check, which is off unless the user turns it on and only reads the public GitHub releases API.

## Code style

- Swift 5.9, SwiftUI, macOS 13 deployment target.
- Heavy work runs off the main thread (`Task.detached`), UI state lives in `@MainActor` view models.
- Use the shared pieces in `Theme.swift` (`ScreenHeader`, `EmptyState`, `GradientButtonStyle`, `Pill`, `SizeBar`) so screens look consistent.
- The build must have no errors and no warnings.

## Pull requests

1. Branch from `main`.
2. Keep each PR focused, and describe what changed and how you tested it.
3. CI builds every PR on macOS. Please also run the app and try the screens you touched.
4. Add a line to [CHANGELOG.md](CHANGELOG.md) under "Unreleased".

By contributing, you agree your work is released under the [MIT License](LICENSE).
