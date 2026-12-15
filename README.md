# Instant

Live speech translation for macOS and iOS — hear a language, read it in yours. Starting with Japanese → Traditional Chinese, on-device with Apple's SpeechAnalyzer and Translation frameworks.

**[Download for Mac](https://github.com/chyyynh/instant/releases/latest/download/Instant.dmg)** (macOS 26+, notarized) · [Website](https://instantcaptions.app) · [Changelog](CHANGELOG.md)

## Layout

```
App/                    SwiftUI app (one multiplatform target: macOS + iOS)
Packages/InstantCore/   Pipeline: Audio → Transcription → Session (segmentation) → Translation
  Sources/instant-lab/  CLI that plays audio files through the pipeline for end-to-end runs
  Sources/InstantRelisten/  Hears a finished recording again with Cohere Transcribe 2 Nano (FluidAudio, Core ML); the Mac app's "聽完再辨識一次"
  Tests/                Unit tests for cutting speech into sentences and the transcript: swift test --package-path Packages/InstantCore
project.yml             XcodeGen spec for Instant.xcodeproj
site/                   The website (instantcaptions.app) on Cloudflare Workers: script/deploy-site.sh
cloud/                  The cloud API (api.instantcaptions.app) on Cloudflare Workers: accounts, plans, keys for cloud speech
script/e2e.sh           End-to-end runs on real speech, with a report
```

## Develop

Requirements: Xcode 27, macOS 26+, an Apple ID signed in under Xcode › Settings › Accounts.

```bash
open Instant.xcodeproj      # pick "My Mac" or an iPhone, then ⌘R
```

After editing `project.yml`, regenerate the project with [XcodeGen](https://github.com/yonaskolb/XcodeGen): `xcodegen generate`.

Signing uses the team in `project.yml` (`DEVELOPMENT_TEAM`); change it to your own team ID if you fork (a free Personal Team works for running it yourself). With a stable Apple Development signature macOS remembers microphone and screen-recording permission across builds.

## Test end-to-end

```bash
./script/e2e.sh             # all samples
./script/e2e.sh podcast     # one sample
```

Plays real Japanese speech through the full pipeline at real-time speed and prints latency, segmentation and translation stats plus every caption line. Each run leaves a trace in `/tmp/instant-e2e-*.jsonl`.

## Trace

Every pipeline stage records events (`audio.*`, `asr.*`, `seg.update`, `mt.*`, `session.*`) to the unified log (subsystem `app.instantcaptions.instant`) and, when `INSTANT_TRACE=<file>` is set, to that file as JSON lines. Summarize one with:

```bash
Packages/InstantCore/.build/out/Products/Debug/instant-lab report <trace.jsonl>
```

## Release

Versions follow [Semantic Versioning](https://semver.org/); changes are listed in [CHANGELOG.md](CHANGELOG.md).

```bash
./script/version.sh 0.2.0   # sets MARKETING_VERSION, bumps the build number, regenerates the project
git commit -am "Version 0.2.0" && git tag v0.2.0
./script/release.sh --publish   # Developer ID signed, notarized DMG, published as GitHub release v0.2.0
```

`script/release.sh` needs a Developer ID Application certificate and notary credentials in the keychain once per Mac; its header says how to set them up. Without `--publish` it only builds `build/release/Instant-<version>.dmg`.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
