# Changelog

All notable changes to Instant are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). Before 1.0, minor versions may change behavior and
saved data.

## [Unreleased]

## [0.2.22] - 2026-12-17

### Changed

- Mac: the system moves and resizes the floating captions' card, as any window. Its edges and
  corners resize it with the system's pointers, whatever app is in front; 0.2.21's pointers
  didn't show with another app in front, since an app that isn't in front can't set the
  pointer, and a panel without a title bar gets no resize pointers from the system. The card
  is now a panel with its title bar hidden. Its controls are at its top right, inside it, and
  the marks at its corners are gone.
- Mac: the island's size is set in Settings › Captions, by its width and height, and it opens
  to show it while a slider moves. It no longer resizes by dragging its edges, which showed no
  pointer, as no app's island does.

## [0.2.21] - 2026-12-16

### Fixed

- Mac: the pointer didn't take the look of resizing over the edges and corners of the floating
  captions. SwiftUI's pointer styles go by the key window, which a panel that doesn't take the
  keyboard never is, so the pointer's look is now set from where it is. And the edge or corner
  under the pointer shows it: its mark goes brighter, and an edge shows a bar at its middle.

## [0.2.20] - 2026-12-16

### Changed

- `script/testflight.sh` gives each build it uploads to the outside testers (the public link's):
  `script/testflight-external.py` waits for Apple to process it, gives it the last reviewed
  build's "What to Test", adds it to their group and sends it to Beta App Review. App Store
  Connect only does that by itself for internal testers. `--internal` leaves it out.
- Website: the iPhone button joins the public TestFlight beta, which passed Apple's review.

### Fixed

- Mac: the island jumped as it opened: closed, it showed for a moment in the middle of where it
  would be open, and grew from there instead of from the top of the screen. Its panel was
  resized as it opened and closed, a step ahead of what it holds. The panel now stays as large
  as the island is open, the island grows out of its top, and clicks pass through it wherever
  the island isn't.

## [0.2.19] - 2026-12-16

### Fixed

- Mac: with another app in front, the island opened as the pointer came onto it and closed
  again while the pointer stayed, and the card's controls came and went the same way. The
  pointer over the floating captions is now followed by a tracking area that's active whatever
  app is in front, against the island's own outline, not by SwiftUI's hover, which goes by the
  key window and loses a panel that never brings its app forward. Not seen with a real pointer
  here; the docking, pulling and closing checks pass as before.
- Mac: a drag of the card, or of the island pulled off as it, is followed to the button's
  release whatever becomes of the gesture that began it, so it can't be left half docked.

## [0.2.18] - 2026-12-16

### Changed

- Mac: the floating captions are one thing in two places, not two looks to choose between. The
  card dragged to the top middle of a screen docks there as the island (its outline shows there
  while the card is over it, and the card draws up toward it); the island dragged down comes off
  as the card, under the pointer, which goes on moving it. The card keeps the place it had for
  when it's next taken off. Settings › 字幕 no longer has a 樣式 choice; each still has a button
  for the other place.
- Mac: the island can be made wider and higher, by its sides (both move, as it stays at the
  middle), its bottom edge and its bottom corners; clicked twice, any of them gives it its own
  size back. No narrower than its controls need, no larger than most of the screen.
- Mac: the corners that resize the floating captions show while the pointer is over them, as
  quarter-circles (and a bar at the island's bottom edge), and take the pointer from further in.
  They were only a change of pointer within a few points of the edge.

Checked in a copy with the drags played to it (the card to the top and let go, the island pulled
off and let go, and put back) and in snapshots of the panels; not yet with a real pointer or on
a real notch.

## [0.2.17] - 2026-12-16

### Changed

- Mac: the floating captions (the card and the island) show the sentence being heard as their
  last caption, fainter, translated as it goes and becoming the caption where it stands, as the
  window does. The glass card that held it under the captions is gone. With translations only
  and no drafts of one, nothing shows until the sentence is translated, as before.
- Captions being heard keep the newest line in view as the sentence runs on to another line,
  not only when one is added.

## [0.2.16] - 2026-12-16

### Added

- Mac: the floating captions as an island (Settings › 字幕 › 浮動字幕 › 樣式, or the button on
  either look). It hangs from the top of the screen, over the menu bar, out of the notch on a
  display with one: small while nothing is said (a waveform and how long it has listened), opening
  downward for what's being said and closing six seconds into a silence. The pointer over it
  opens it too, with stop, the input, the card and the window. A first version: seen in
  snapshots of its own panel, as on a display with a notch too, not yet on a real notch or with
  a real pointer.

## [0.2.15] - 2026-12-16

### Fixed

- Mac: the floating captions button sometimes seemed to do nothing when Instant wasn't the app
  in front. The click was acted on (the captions shown, the window put away), then Instant came
  forward and the window with it, which was taken as asking for the window back. A window that
  comes forward within a second of the floating captions taking its place is put away again.
  Reproduced by having the window come forward just after the click, not with a real click from
  another app.

## [0.2.14] - 2026-12-16

### Added

- iPhone: 聽完再辨識一次 (Settings), as on the Mac: the recording is recognized again on the
  phone by Cohere Transcribe 2 Nano (570 MB, downloaded when asked for; Wi-Fi is best), with
  "重新辨識" and "還原即時字幕" in a listening's "⋯" menu and the progress under its title. The
  screen of the listening just heard shows the new captions when they're ready. If Instant is
  left while it works, it gets about half a minute more, then goes on when it's back. Tried in
  the Simulator only, which has no Neural Engine: how long it takes on a phone isn't measured.
- `instant-lab run` and `instant-lab relisten` take `--json <file>`: the captions with each
  word's times, to check against a recording whose times are known.

### Fixed

- A word said after a pause lit up, and its sentence began, when the pause began: up to a second
  and a half early. Apple's times run on through silences, so the word after one "starts" where
  the word before ended. Where the loudness says the voice came back later, that's when the
  word begins now. Measured on 20 synthesized sentences with known times: first words were 700 ms
  early on average (7 of 20 within 100 ms), and are 24 ms early (20 of 20) now.
- A sentence ends with its last word, not with the 。 after it, which Apple times through the
  silence that follows: sentence ends were 135 ms late on average, and are 30 ms now.
- Recognized again: kanji the model gives no times for (窓, 荷) became a caption of their own
  with no length, before the sentence they began, and a sentence's first sound could be left
  against the sentence before, on the far side of the pause (ゆ … っくり). Both go with what
  they were said with.

## [0.2.13] - 2026-12-16

### Added

- Mac: 聽完再辨識一次 (Settings › 一般). When a listening stops, its recording is recognized
  again, whole, by Cohere Transcribe 2 Nano running on this Mac, and those captions take the live
  ones' place: more accurate, punctuated, translated again on device, each word timed. On 100
  clips of Japanese television speech it gets 8% of the characters wrong where the live
  recognizer gets 22%. Five minutes of speech take about seven seconds; the first time after
  the model is installed (or the app updated) adds up to a minute while it's compiled for the
  Mac. For the 14 languages the model knows, and not for listenings the cloud recognized.
- The model (570 MB) is downloaded from Hugging Face when asked for in Settings, into
  Application Support, and can be removed there.
- A listening's "⋯" menu: 重新辨識 for one with a recording, 還原即時字幕 to go back. The
  live captions are kept beside the listening (`listening-live.json`, `words-live.json`).
- `instant-lab relisten <audio>` prints a recording's captions as the app would make them.

### Changed

- A pause never starts a sentence at a small kana, a long vowel mark or a closing punctuation
  mark, whatever the recognizer's times say.

## [0.2.12] - 2026-12-16

### Added

- Playback lights up the words as they're said: in the sentence being played, the original
  text up to the word at the playhead is at full strength and the rest fainter. For listenings
  heard from this version on; a sentence whose word times aren't known is marked as a whole,
  as before.
- Listenings keep when each word was said, in `words.json` beside `listening.json`: one list a
  caption, each word as `["word", start, end]` in seconds.

### Changed

- A caption shown before its sentence was final (most are) now takes the exact times once the
  recognizer's final result arrives, so playing a sentence starts and ends closer to it. Until
  now it kept the estimate, good to about a second.
- The sentence cutter also takes a silence between two words as a pause, for recognizers that
  time the sound alone; Apple's, whose times run on through silences, is cut as before.
- Tests for how speech is cut into sentences and for the transcript (`swift test` in
  Packages/InstantCore).

## [0.2.11] - 2026-12-16

### Added

- Sign in with Google, on Mac and iPhone, next to Sign in with Apple in Settings › 雲端 › 帳號.
  It opens Google's page in the system's sign-in window, and Instant asks only for Google's id
  for you: no name, email or picture. An Apple account and a Google account are two accounts,
  so sign in the same way on each device to share a plan.
- A privacy policy, at instantcaptions.app/privacy (Chinese) and /en/privacy (English).

### Changed

- The cloud no longer keeps which app version and system a session was signed in from.

## [0.2.10] - 2026-12-16

### Added

- Mac: Sign in with Apple, in Settings › 雲端 › 帳號. It opens Apple's web page in the system's
  sign-in window (Apple allows the built-in way only in apps from the App Store) and ends up in
  the same account as on the iPhone: one plan and one month's hours for both. A plan from a
  code on this Mac moves to the account. As on the iPhone, Instant gets only Apple's id for you.

## [0.2.9] - 2026-12-15

### Added

- iPhone: Sign in with Apple, in Settings › 雲端 › 帳號, makes the cloud account yours rather
  than the device's: a plan from a code moves to it, and it's the same account wherever you sign
  in. Instant asks Apple for no name or email, only its id for you. Sign out and Delete Account
  are there too. The Mac download can't sign in yet: Apple allows Sign in with Apple only in
  apps from the App Store, so there it will go through the browser.

## [0.2.8] - 2026-12-15

### Added

- Cloud recognition (Settings › 雲端), in testing: a code turns it on for this device, with so many
  hours a month. It recognizes with Soniox (stt-rt-v6), which is more accurate and translates as
  it recognizes; while it's on, audio is uploaded to Soniox as you listen. Off, or without a
  code, everything stays on the device as before. Instant's cloud (cloud/, at
  api.instantcaptions.app) keeps an account with no name or email and counts its hours; it gives
  the app short-lived Soniox keys, so no audio passes through it.

## [0.2.7] - 2026-12-15

### Removed

- Cloud recognition with your own Soniox or ElevenLabs key, and Settings › 服務 with it: Instant
  recognizes on this device only, and no longer keeps anything in the keychain, so it never asks
  for the keychain password. A key saved before stays in the keychain, unused; Keychain Access
  can delete it (it's under io.github.chyyynh.instant). Cloud recognition is to come back as
  part of a plan of Instant's own.

## [0.2.6] - 2026-12-15

### Changed

- The Mac sidebar is quieter: the listening shown sits on a soft capsule instead of a block of
  accent color, rows under the pointer lighten, and the source icons are tinted rather than
  solid tiles, with the day headings and durations stepped back.

## [0.2.5] - 2026-12-15

### Fixed

- Opening a Japanese listening the first time no longer holds the window up for most of a
  second: the furigana font ships unpacked (TTF), where CoreText unpacked it again for each weight.
- Choosing another listening in the sidebar is quicker on the Mac: the screen stays and only what
  differs is redrawn, and the recording is prepared when it's played, not when it's opened.

## [0.2.4] - 2026-12-15

### Fixed

- Stopping no longer flickers: the sentence being heard turns into its caption in the same row
  (it was one row leaving and another arriving, which moved the list), and on the Mac the
  listening opens at once instead of fading over from the session, which showed both copies.

## [0.2.3] - 2026-12-15

### Added

- 接著錄 (Continue, ⌘R on the Mac): a saved listening can be listened on into. Its captions stay,
  the new ones follow with their times counted on, and the new recording is joined to the end of
  its recording, so it plays through as one.

### Changed

- A listening's controls are one floating capsule at the bottom, the same size whether listening
  or stopped, so nothing moves when listening stops: the time, the level and 停止 while listening;
  playback and 接著錄 after. The sentence still being heard is the captions' last row, set like
  them but faint, with no card of its own, and it turns into its caption where it is. On iPhone,
  大小 and Share are at the top.
- On the Mac, Space plays and pauses a saved listening's recording.

### Fixed

- The last sentence said before stopping is kept, even when its translation was still on its way.

## [0.2.2] - 2026-12-15

### Changed

- Stopping a listening no longer reshuffles the screen: the captions stay where they were, at the
  end, with the older ones still dimmed (until something plays), and only the controls change,
  the live card fading into the player. The window's captions show when each was said while
  listening too, so they don't shift sideways when it stops; on the Mac the window no longer
  starts the saved listening over from its first line.
- Mac: no ▶ beside a caption's time under the pointer, nor a speaker beside the one playing; the
  time turns to the tint, and the caption's ground already shows it can be played, or is.

### Fixed

- The Mac app no longer asks for the keychain password at launch. It used to read the saved
  Soniox and ElevenLabs keys to see whether there were any, which macOS lets only the build that
  saved them do unasked; now it checks they're there without reading them, and reads one only
  when listening starts with that engine.

## [0.2.1] - 2026-12-15

### Added

- Settings › AI covers more apps: Gemini CLI, VS Code, and an Add to Cursor button; for Codex,
  that the line serves the Codex in the ChatGPT app too. Several can be connected at once.
- Instant speaks English, Japanese, Korean and Simplified Chinese besides Traditional Chinese,
  following the system language. Until a target language is chosen, captions are in that
  language too (of Japanese, or of English for someone who reads Japanese).
- While a sentence is still being spoken, a draft of its translation shows above it in the
  card under the captions (in the floating captions without originals too), kept up as the
  words come; the caption replaces it once the sentence is done.

### Changed

- The languages menu atop the sidebar picks both languages in one place: what's heard, with the
  ones heard before, and what it's translated into, with the ones the device reads, each with
  every other language under More Languages. The popover behind Other Languages… is gone, and
  languages are named in the app's language throughout (日文 → 中文 rather than 日本語 → 中文).
- Captions come sooner: a sentence is done as soon as the speaker has been quiet for half a
  second, rather than after a second and a half without new words. On recorded meetings, a
  line's translation now shows 0.1–0.6s after its last word was recognized, down from 0.5–2.4s.

### Fixed

- The Claude Code line in Settings › AI adds Instant for every folder (`--scope user`); before,
  Claude Code could use it only in the folder where the line was run.

## [0.2.0] - 2026-12-14

### Added

- Instant has an icon: a white ear on red, its line running on into a caption. On macOS and
  iOS 26 it's a layered icon, drawn in Liquid Glass. The website uses it too.
- The Mac app updates itself, with Sparkle, without interrupting you: it looks for a new version
  once a day and downloads it quietly; then a 重新開啟以更新 pill at the foot of the sidebar
  relaunches into it in one click (not while you're listening), and if you don't, it's
  installed when Instant quits. Instant › 檢查更新… checks right away. An update is installed
  only if it's signed with Instant's key. Settings › General turns the daily check or the
  download off. Copies of 0.1.0 have no updater: download 0.2.0 once by hand.
- AI apps on your Mac can read your listenings: Claude Code, Codex, Claude Desktop and other
  apps that speak MCP start `instant-mcp`, which comes inside Instant.app, and can list and
  search listenings, read their captions with the translations, and see what's being heard right
  now. Settings › AI has the command or configuration to paste into each. It all stays on the
  Mac: saved listenings are read from their files, and what's being heard is asked of the app
  over a socket only you can open, with no network port.
- Recordings play sentence by sentence. Each caption has when it was said beside it, centered on
  its first line; click anywhere on a caption to play that sentence (copy it from its context
  menu). The playback bar, now a glass pill, goes to the previous or next sentence and
  shows on its track how much of the sentence is left; after a sentence it can play on, pause,
  or repeat it, to listen closely or say it along. The 播放 menu does the same from the keyboard: ← and → for
  the previous and next sentence, R to hear it again, P to play or pause.
- The sentence under the pointer shows on a faint ground that it can be clicked; the one being
  played is on a tinted ground, and the others fade.

### Changed

- iPhone: the listenings are in a drawer under the screen, as in Threads or Claude. ☰ or a
  swipe from the left edge slides the screen aside; settings, search and a new listening are at
  the drawer's foot.
- iPhone: recordings play from one row of big buttons: what to do after a sentence, the
  sentence before, play, the sentence after, and the speed. No track to drag: tap a caption to
  play from it. A hairline along the bar's foot shows how far along it is. The captions' times
  take a narrower margin, without the play symbol. The Mac keeps its one-line bar.
- Instant's bundle ID is now app.instantcaptions.instant, after its website. Settings and API
  keys carry over; macOS asks once more for the microphone and screen recording.
- The Mac window is redone: the listenings on the left, the one you're looking at in a card, on
  one color. The card reaches up to the window's top, its title level with the window controls;
  beside those are only the sidebar button and ＋ (a new listening, ⌘N). Floating captions are
  in the listening's header.
- The sidebar is organized by the language you're listening to: switch language from its
  heading, and find that language's listenings by day, one line each, with search. The separate
  聆聽紀錄 window is gone.
- One record button at the bottom of a new listening starts it, stops it, and picks microphone
  or Mac audio beforehand. When it stops, the window moves on to the listening as saved, with
  its recording to play back.
- Every listening is saved as it happens: captions are written while you listen, and the
  recording is added when it stops. There's no 儲存… step and no asking before a new
  listening; delete what you don't want from the sidebar or the listening's ⋯ menu.
- A listening is titled with the start of its first caption; rename it from the sidebar or its
  ⋯ menu.
- The spoken and translated languages are remembered across launches.
- The spoken languages offered are the ones the chosen speech engine recognizes: Soniox's 63 and
  ElevenLabs' 90-odd, not only Apple's. A language chosen with one engine stays chosen with
  another that has it.
- Floating captions are only the captions while you listen: their controls show when the
  pointer is over them. Drag the card's edges or corners to make it the size you want (Settings'
  number of lines is gone); it keeps that size as captions come, and they glide up inside it,
  fading out at its top; scroll back to read earlier ones. They're on a dark backing that reads
  over bright video, not a light glass. Switched to from the window, they appear at its bottom.
- The speech still being heard stays on one line, in the window and in floating captions, and
  slides left as it grows so its newest words stay in view.
- A listening's header has its title over when, from where and how long, which a long title used
  to push out.
- Floating captions show captions as the window does: original first and furigana follow your
  settings there too, and right-click copies a caption.

### Fixed

- The main card is one color: a lighter band under its header and behind the controls at its
  bottom are gone, the captions fading out above the controls instead of running under them. In
  a wide window its captions are a column in the middle, the controls as wide.
- Switching to floating captions quit the app, which saw its last window close. Closing the
  main window now also leaves Instant in the menu bar, while its menu bar item is on.
- Listening to the microphone on a Mac with no microphone at all (a Mac mini with nothing
  plugged in) no longer crashes the app moments later; it says no microphone was found.
- English captions never appeared on Macs with only the standard English → Chinese model:
  Instant asked for the low-latency one, which macOS reports as installed but doesn't download.
  It now falls back to the standard model.
- Languages written with spaces, such as English, are split into captions at the end of each
  sentence and never inside a word, and the text still being heard keeps its spaces.

### Removed

- Asking Claude from inside Instant, and the Anthropic API key it needed: ask the AI app you
  already use instead (see Added). Conversations saved with earlier listenings stay in their
  files.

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

[Unreleased]: https://github.com/chyyynh/instant/compare/v0.2.22...HEAD
[0.2.22]: https://github.com/chyyynh/instant/compare/v0.2.21...v0.2.22
[0.2.21]: https://github.com/chyyynh/instant/compare/v0.2.20...v0.2.21
[0.2.20]: https://github.com/chyyynh/instant/compare/v0.2.19...v0.2.20
[0.2.19]: https://github.com/chyyynh/instant/compare/v0.2.18...v0.2.19
[0.2.18]: https://github.com/chyyynh/instant/compare/v0.2.17...v0.2.18
[0.2.17]: https://github.com/chyyynh/instant/compare/v0.2.16...v0.2.17
[0.2.16]: https://github.com/chyyynh/instant/compare/v0.2.15...v0.2.16
[0.2.15]: https://github.com/chyyynh/instant/compare/v0.2.14...v0.2.15
[0.2.14]: https://github.com/chyyynh/instant/compare/v0.2.13...v0.2.14
[0.2.13]: https://github.com/chyyynh/instant/compare/v0.2.12...v0.2.13
[0.2.12]: https://github.com/chyyynh/instant/compare/v0.2.11...v0.2.12
[0.2.11]: https://github.com/chyyynh/instant/compare/v0.2.10...v0.2.11
[0.2.10]: https://github.com/chyyynh/instant/compare/v0.2.9...v0.2.10
[0.2.9]: https://github.com/chyyynh/instant/compare/v0.2.8...v0.2.9
[0.2.8]: https://github.com/chyyynh/instant/compare/v0.2.7...v0.2.8
[0.2.7]: https://github.com/chyyynh/instant/compare/v0.2.6...v0.2.7
[0.2.6]: https://github.com/chyyynh/instant/compare/v0.2.5...v0.2.6
[0.2.5]: https://github.com/chyyynh/instant/compare/v0.2.4...v0.2.5
[0.2.4]: https://github.com/chyyynh/instant/compare/v0.2.3...v0.2.4
[0.2.3]: https://github.com/chyyynh/instant/compare/v0.2.2...v0.2.3
[0.2.2]: https://github.com/chyyynh/instant/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/chyyynh/instant/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/chyyynh/instant/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/chyyynh/instant/releases/tag/v0.1.0
