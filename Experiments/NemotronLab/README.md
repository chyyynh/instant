# Nemotron lab

Instant's live pipeline (segmentation, silence settling, on-device translation and drafts) with
NVIDIA Nemotron 3.5 ASR Streaming 0.6B recognizing instead of Apple's SpeechAnalyzer, through
[speech-swift](https://github.com/soniqo/speech-swift)'s Core ML INT8 build. A separate package so
the app doesn't take speech-swift's dependencies (MLX and more). Building needs Xcode's Metal
toolchain (`xcodebuild -downloadComponent MetalToolchain`); the first run downloads the model
(~612 MB, from Hugging Face).

    swift build -c release --scratch-path ../../build/nemotron.noindex
    ../../build/nemotron.noindex/release/nemotron-lab ../../Samples/ja-meeting.aiff --trace /tmp/n.jsonl
    ../../build/lab.noindex/release/instant-lab report /tmp/n.jsonl

## Results, 2026-12-14 (Japanese → Traditional Chinese, M-series Mac)

Against Apple with the same pipeline (after silence settling and drafts):

- Text arrives every 0.32s instead of in bursts about once a second; the first character at
  0.7s instead of 1.1s. A sentence's last word, though, arrives about when Apple's does
  (6.0s vs 6.2s for the meeting's first line), so captions come no sooner.
- Accuracy is worse on these samples: it drops words, most often short replies and the start
  of an utterance (え, はい, 昔は, へえ知…, 今日中にお), and picks wrong homophones (荒れって for
  あれって). Fewer sentence-ending marks, so two sentences often become one line.
- Light: ~14% of one core, 1.2 GB resident; the model loads from cache in 1s.

Not worth an engine for Japanese now. Worth another look for English or Korean (NVIDIA rates
ko well), or if a newer checkpoint does better on short Japanese utterances.
