# Changelog

All notable changes to Instant are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). Before 1.0, minor versions may change behavior and
saved data.

## [Unreleased]

## [0.1.0] - 2026-12-14

First public version: live speech translation for macOS and iOS, starting with Japanese →
Traditional Chinese.

### Added

- Live captions from the microphone or, on the Mac, from any app's audio. Recognition and
  translation run on device with Apple's SpeechAnalyzer and Translation frameworks.
- Captions split at pauses and sentence ends, shown once translated and never changed after.
- Pickers for the spoken and translated languages and the input; language packs download on
  first use.
- Optional cloud recognition with Soniox (which also translates as it recognizes) or ElevenLabs,
  using your own API key. Cloud connections reconnect after a drop.
- Furigana on Japanese captions, and an original-first layout for studying the language.
- Floating captions over every app and full-screen video (Mac), and a menu bar item.
- Ask Claude about the conversation while listening, with your own Anthropic API key.
- Recording while listening: play it back from any caption, at 0.75–2×, and save captions,
  audio and the Claude conversation to a searchable library.
- `instant-lab` CLI and `script/e2e.sh` for end-to-end runs on real speech, with traces.

[Unreleased]: https://github.com/chyyynh/instant/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/chyyynh/instant/releases/tag/v0.1.0
