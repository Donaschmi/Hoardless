# Releasing Hoardless

Releases are automatic. A new version is published on GitHub as soon as its version number lands on `main`.

## Steps

1. On a branch, run:
   ```sh
   ./scripts/bump-version.sh 0.4.0
   ```
   This sets the version in `Resources/Info.plist`, increments the build number, and turns the "Unreleased" part of `CHANGELOG.md` into a `0.4.0` section.
2. Check the changelog text, commit, and open a pull request.
3. Merge it. The **Release** workflow then:
   - builds a universal app (Apple silicon + Intel),
   - signs and notarizes it if the Apple secrets are set,
   - packages `Hoardless.dmg`, `Hoardless.zip` and `SHA256SUMS.txt`,
   - publishes the GitHub Release `v0.4.0`, with notes taken from the changelog.

You can also publish by pushing a tag (`git tag v0.4.0 && git push origin v0.4.0`), or start the workflow by hand from the **Actions** tab (with an option to mark it as a pre-release). A version that already has a release is skipped, so re-running is safe.

## Signing and notarization

Hoardless is distributed outside the App Store and releases are ad-hoc signed, with no paid Apple Developer account. The release notes and the README explain how to open the app the first time (Open Anyway in Privacy & Security, right-click › Open, or `xattr -dr com.apple.quarantine`). If you ever want builds that open without a warning, add these repository secrets (Settings › Secrets and variables › Actions):

| Secret | What it is |
|---|---|
| `MACOS_CERTIFICATE` | Your *Developer ID Application* certificate exported as `.p12`, base64-encoded (`base64 -i cert.p12 \| pbcopy`) |
| `MACOS_CERTIFICATE_PASSWORD` | The password of that `.p12` |
| `DEVELOPER_ID` | The signing identity, e.g. `Developer ID Application: Your Name (TEAMID1234)` |
| `APPLE_ID` | Your Apple ID email |
| `APPLE_TEAM_ID` | Your 10-character team ID |
| `APPLE_APP_PASSWORD` | An app-specific password from appleid.apple.com |

## Continuous integration

Every pull request and every push to `main` runs the **Build** workflow: it builds the app, fails on compiler warnings, warns if the changelog has no section for the current version, and uploads the `.dmg` and `.zip` as a downloadable artifact for 14 days. Dependabot keeps the GitHub Actions up to date.
