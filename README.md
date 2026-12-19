# OpenCode Mobile

OpenCode for iOS: a native SwiftUI client for OpenCode V2.

The app lives in [ios/](ios/). Build, test and architecture notes are in
[ios/README.md](ios/README.md) and [ios/AGENTS.md](ios/AGENTS.md).

Every change merges to `dev`. `.github/workflows/ios-release.yml` cuts an `ios/v*`
tag and GitHub release from `dev` when `ios/` has changed; the tag starts Xcode
Cloud, which builds and ships to TestFlight.
