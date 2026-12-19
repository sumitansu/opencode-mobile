# OpenCode Mobile: agent rules

The OpenCode app for iOS. Read the rules of the folder you work in before changing it;
each keeps its own specs and verification.

- iOS: [ios/AGENTS.md](ios/AGENTS.md)

- Default branch is `dev`. The app releases by `ios/v*` tags from
  `.github/workflows/ios-release.yml`; the tag starts Xcode Cloud.
- Push notifications are native in OpenCode (`packages/core/src/push` in
  anomalyco/opencode). A change to the wire format touches that and the iOS app together.
