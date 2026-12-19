# OpenCode Mobile

OpenCode for iOS: a native SwiftUI client for OpenCode V2.

The app lives in [ios/](ios/). Build, test and architecture notes are in
[ios/README.md](ios/README.md) and [ios/AGENTS.md](ios/AGENTS.md).

## Download

Every push to `dev` or `main` builds an unsigned IPA in GitHub Actions
(`.github/workflows/build-ipa.yml`) and publishes it to the
[Latest iOS IPA](../../releases/tag/ipa-latest) release. Download `OpenCode.ipa`
and sideload it with AltStore, SideStore, or TrollStore; it is not signed for
TestFlight or the App Store.

You can also trigger a build manually from the Actions tab.
