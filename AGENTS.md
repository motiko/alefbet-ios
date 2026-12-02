# AGENTS.md

Notes for coding agents working on alefbet, an iOS ssh terminal for attaching to tmux on Macs.

## Layout

- `project.yml`: the XcodeGen spec. **Source of truth for the project.** `Alefbet.xcodeproj`,
  `Generated/` (Info.plist) and `build/` are generated and gitignored. Change settings, Info.plist
  keys and packages here, then run `xcodegen generate`.
- `Sources/App.swift`: SwiftUI app, routes, host list and editor, key screen, tmux session list,
  `alefbet://` URL handling, and `Exchange` (key/hosts files in Documents, the error log).
- `Sources/Model.swift`: `Host`, the Secure Enclave key (`Keys`), host storage (`Hosts`, in
  UserDefaults), tmux command building and `tmux ls` parsing.
- `Sources/SSH.swift`: the ssh connection on swift-nio-ssh: host key check (trust on first use),
  public key auth, pty and exec channels.
- `Sources/TerminalScreen.swift`: the SwiftTerm view controller that wires a terminal to a pty
  channel, with reconnect.
- `tools/icon.swift`: draws the app icon PNG.

## Build and check

```sh
xcodegen generate
xcodebuild -project Alefbet.xcodeproj -scheme Alefbet \
  -destination 'generic/platform=iOS Simulator' build   # compile check, no device needed
./build.sh                                              # Release build, install and launch on an iPhone
```

There are no tests. Build for the simulator to check that a change compiles. Don't pass
`-sdk iphonesimulator`: it breaks SwiftTerm's build plugin (SwiftTermBuildInfoGenerator not found). The Simulator has no
Secure Enclave, so `Keys` falls back to a plain P-256 key there.

## Conventions

- Swift 6 with strict concurrency. UI state is `@MainActor`. NIO delegates are
  `@unchecked Sendable` classes and are only touched on their event loop.
- Small and direct: few files, no extra abstraction layers, no new dependencies without a reason.
  Package versions are pinned in `project.yml`.
- Comments are short plain sentences that say why, at the top of each file and on non-obvious
  types. The app's name is written lowercase: alefbet.
- Security stance, keep it: key auth only (never passwords), the private key stays in the Secure
  Enclave, a changed host key fails loudly instead of being replaced silently. Shell arguments go
  through `Tmux.quote`.
- User-facing text is plain and tells the user what to do next.

## Releasing (TestFlight / App Store)

The App Store name is "alefbet ssh" ("alefbet" was taken); the home screen name stays alefbet.
Bump `CURRENT_PROJECT_VERSION` in `project.yml` for every upload (and `MARKETING_VERSION` for a
new release), then:

```sh
xcodegen generate
xcodebuild -project Alefbet.xcodeproj -scheme Alefbet -configuration Release -destination generic/platform=iOS \
  -derivedDataPath build -archivePath build/Alefbet.xcarchive -allowProvisioningUpdates archive
xcodebuild -exportArchive -archivePath build/Alefbet.xcarchive -exportOptionsPlist tools/ExportOptions.plist \
  -exportPath build/export -allowProvisioningUpdates   # signs and uploads with the Xcode account
```

App Store screenshots come from `UITests/Screenshots.swift` (run it per simulator with
`TEST_RUNNER_SCREENSHOT_DIR=<dir> xcodebuild ... -only-testing:AlefbetUITests/Screenshots test`). It needs a
host named "studio" with tmux sessions named alefbet, build and notes; use a throwaway sshd and
tmux socket so no real sessions show. `screenshots/appstore/` holds the uploaded sizes (iPhone
scaled to 1206x2622, iPad 2064x2752).

Export compliance: `ITSAppUsesNonExemptEncryption` is false because all crypto goes through Apple's
CryptoKit (swift-nio-ssh uses swift-crypto's `Crypto`, which re-exports CryptoKit on Apple
platforms; the binary links CryptoKit and contains no BoringSSL). Adding bundled crypto (swift-crypto's
`_CryptoExtras`, OpenSSL, libssh2, ...) changes that answer: revisit it in App Store Connect.
