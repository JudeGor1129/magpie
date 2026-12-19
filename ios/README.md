# Magpie iOS port — first MVP draft

Goal: run a focused Magpie gateway and a basic OpenAI-compatible chat screen inside an iPhone app, built by GitHub macOS Actions and installed through TrollStore. This is a development draft; no IPA has been built or device-tested yet.

## Included

- `bridge/bridge.go`: one gomobile string/JSON entry point for gateway start/stop/status, provider listing and adding OpenAI-compatible or Anthropic providers.
- `App/`: a minimal SwiftUI app for gateway controls, provider entry and a non-streaming local chat request to `/v1/chat/completions`.
- `App/Magpie.xcodeproj`: Xcode project for an unsigned arm64 iOS app.
- `.github/workflows/ios-ipa.yml`: GitHub macOS build attempt, gomobile framework binding, unsigned Xcode build and IPA artifact packaging.

## Important limits and security

- The iOS app is not the Wails desktop app. Agent auto-discovery, rewriting other apps' private configs, plugins/MCP, background daemon mode, subscription-account discovery, and the full desktop UI are not included.
- The gateway is foreground-only. iOS may suspend the app after it backgrounds; the app does not claim an always-on service.
- Provider keys are saved by Magpie's existing provider store in the app's private Application Support sandbox (`providers.json`, normally mode 0600); they are not yet moved to the iOS Keychain. The key is sent to the provider endpoint when you make a model request.
- The current chat screen sends non-streaming OpenAI Chat Completions requests. Enter the model as `provider-id/model-id`.
- The framework build has not been validated on an Apple runner. If Go Mobile or any platform-specific dependency fails for iOS, fix the compile boundary before distributing an IPA.

## Build

Run the `Build Magpie iOS IPA` workflow on a fork branch. A successful run should upload `Magpie-unsigned.ipa`, targeting arm64 devices and iOS 15+. Then verify the IPA and install it with TrollStore on a test device. Do not treat a successful source upload or framework-only build as an IPA release.

## Verified so far

- Upstream Magpie is Go 1.26.8 and its current Makefile has no iOS target; Android/Termux is not iOS.
- The Go bridge source is formatted with `gofmt`.
- No Go compile, Xcode build, GitHub Actions run, IPA verification or installation has succeeded yet.

## iOS platform compile adaptation

The iOS branch excludes the macOS-only FSEvents watcher and uses Magpie’s existing polling fallback for file metadata. This keeps the desktop Darwin watcher unchanged.

## iOS platform compile adaptation

The iOS branch excludes the macOS-only FSEvents watcher and uses Magpie’s existing polling fallback for file metadata. This keeps the desktop Darwin watcher unchanged.
