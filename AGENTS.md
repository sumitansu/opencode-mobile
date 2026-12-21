# OpenCode Mobile: agent rules

The OpenCode app for iOS. Read the rules of the folder you work in before changing it;
each keeps its own specs and verification.

- iOS: [ios/AGENTS.md](ios/AGENTS.md)

- Default branch is `dev`. Pushes to `dev` or `main` build in
  `.github/workflows/build-ipa.yml` and publish an unsigned IPA and simulator app zip
  as a GitHub Release tagged `v<version>-<short>`.
- Push notifications are native in OpenCode (`packages/core/src/push` in
  anomalyco/opencode). A change to the wire format touches that and the iOS app together.
