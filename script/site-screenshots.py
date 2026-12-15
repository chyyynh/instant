#!/usr/bin/env python3
"""Takes the website's iPhone screenshots in each language, in the iOS Simulator.

    python3 script/site-screenshots.py [en ja ko zh]

Builds the Debug app for the Simulator, then for each language starts from a fresh install with
that language's settings and a saved listening written into its container, and takes three
screens: listening (dark), the original on top (light), a listening played back (dark; its
third line tapped with axe, brew install cameroncooke/axe/axe). They go to
site/public/images/<lang>/ (Chinese: site/public/images/) as the page uses them: PNG at 1x, AVIF
at 1x and 2x. Nothing runs on the Mac itself; the recording played back is silence.
"""
import json, os, pathlib, subprocess, sys, tempfile, time, uuid

ROOT = pathlib.Path(__file__).resolve().parent.parent
SIM = "222CF3DB-E951-4708-982D-4F6A8C8DE085"  # iPhone 17 Pro
BUNDLE = "app.instantcaptions.instant"
APP = ROOT / "build/dd-ios.noindex/Build/Products/Debug-iphonesimulator/Instant.app"

# The meeting every screen shows: (spoken, translation) per line. Japanese spoken, except for
# the Japanese page, which hears an English one.
JA_LINES = [
    "佐藤さん、昨日の件なんですけど、結局先方には連絡したんですか。",
    "いや、まだです。ちょっとバタバタしてて。",
    "じゃあ今日中にお願いできますか。",
    "ちなみにあれって来週のリリースに間に合いそうですか。",
    "正直厳しいですね。テストはまだ半分くらいです。",
    "じゃあ来週の月曜にもう一回確認しましょう。",
    "資料は今日中に送りますね。",
]
LANGS = {
    "zh": dict(source="ja-JP", target="zh-Hant-TW", title="週會：下週的發布", pair="日本語 → 中文", lines=list(zip(JA_LINES, [
        "佐藤，關於昨天的事，你最後有聯絡對方嗎？", "不，還沒。最近有點手忙腳亂的。", "那今天之內可以拜託你嗎？",
        "順帶一提，那個趕得上下週的發布嗎？", "老實說有點難，測試大概只做完一半。", "那下週一再確認一次吧。", "資料今天之內會寄給你。"]))),
    "en": dict(source="ja-JP", target="en", title="Weekly: next week’s release", pair="日本語 → English", lines=list(zip(JA_LINES, [
        "Sato, about yesterday: did you end up contacting them?", "No, not yet. Things have been a bit hectic.",
        "Then could you do it by the end of today?", "By the way, is that going to make next week’s release?",
        "Honestly, it’s tough. Testing is only about half done.", "Then let’s check again next Monday.", "I’ll send the files today."]))),
    "ko": dict(source="ja-JP", target="ko", title="주간 회의: 다음 주 릴리스", pair="日本語 → 한국어", lines=list(zip(JA_LINES, [
        "사토 씨, 어제 그 건 말인데요, 결국 상대에게 연락했어요?", "아뇨, 아직이요. 좀 정신이 없어서요.", "그럼 오늘 안에 부탁해도 될까요?",
        "그런데 그거 다음 주 릴리스에 맞출 수 있을 것 같아요?", "솔직히 좀 힘들어요. 테스트가 아직 절반 정도예요.",
        "그럼 다음 주 월요일에 한 번 더 확인하죠.", "자료는 오늘 안에 보낼게요."]))),
    "ja": dict(source="en-US", target="ja", title="定例：来週のリリース", pair="English → 日本語", lines=[
        ("Alex, about yesterday: did you end up reaching out to them?", "Alex、昨日の件ですが、結局先方には連絡しましたか？"),
        ("Not yet, sorry. Things have been pretty hectic.", "まだです、すみません。最近バタバタしていて。"),
        ("Could you take care of it by the end of today?", "今日中にお願いできますか？"),
        ("By the way, are we on track for next week’s release?", "ちなみに、来週のリリースには間に合いそうですか？"),
        ("Honestly, it’s tight. Testing is only about half done.", "正直、厳しいです。テストはまだ半分くらいです。"),
        ("Then let’s check again next Monday.", "では、来週の月曜日にもう一度確認しましょう。"),
        ("I’ll send the files over today.", "資料は今日中に送ります。")]),
}


def run(*args, **kw):
    return subprocess.run(args, check=True, capture_output=True, text=True, **kw).stdout.strip()


def simctl(*args, **kw):
    return run("xcrun", "simctl", *args, **kw)


def defaults(key, kind, value):
    simctl("spawn", SIM, "defaults", "write", BUNDLE, key, kind, value)


def launch(lang, env, settle=4):
    subprocess.run(["xcrun", "simctl", "terminate", SIM, BUNDLE], capture_output=True)
    language, region = {"zh": ("zh-Hant", "TW"), "en": ("en", "US"), "ja": ("ja", "JP"), "ko": ("ko", "KR")}[lang]
    child = {f"SIMCTL_CHILD_{k}": v for k, v in env.items()}
    subprocess.run(["xcrun", "simctl", "launch", SIM, BUNDLE, "-AppleLanguages", f"({language})",
                    "-AppleLocale", f"{language.replace('-', '_')}_{region}"],
                   check=True, capture_output=True, env={**os.environ, **child})
    time.sleep(settle)


def shoot(out_dir, name, work):
    raw = work / f"{name}.png"
    simctl("io", SIM, "screenshot", "--type=png", str(raw))
    out_dir.mkdir(parents=True, exist_ok=True)
    for width, suffix, fmt in [(402, "", "png"), (402, "", "avif"), (804, "-2x", "avif")]:
        run("sips", "--resampleWidth", str(width), "-s", "format", fmt, str(raw), "--out", str(out_dir / f"{name}{suffix}.{fmt}"))


def main(langs):
    run("xcodebuild", "build", "-project", str(ROOT / "Instant.xcodeproj"), "-scheme", "Instant", "-configuration", "Debug",
        "-destination", f"platform=iOS Simulator,id={SIM}", "-derivedDataPath", str(ROOT / "build/dd-ios.noindex"),
        "-clonedSourcePackagesDirPath", str(ROOT / "build/packages.noindex"), "-quiet")
    subprocess.run(["xcrun", "simctl", "boot", SIM], capture_output=True)
    simctl("status_bar", SIM, "override", "--time", "9:41", "--batteryState", "charged", "--batteryLevel", "100",
           "--cellularBars", "4", "--wifiBars", "3")
    work = pathlib.Path(tempfile.mkdtemp())
    # Silence as long as the listening, for it to play back.
    silence = work / "audio.m4a"
    run("afconvert", "-f", "m4af", "-d", "aac", str(make_silence(work)), str(silence))
    for lang in langs:
        spec = LANGS[lang]
        out = ROOT / "site/public/images" / ("" if lang == "zh" else lang)
        subprocess.run(["xcrun", "simctl", "uninstall", SIM, BUNDLE], capture_output=True)
        simctl("install", SIM, str(APP))
        defaults("sourceLocale", "-string", spec["source"])
        defaults("targetLanguage", "-string", spec["target"])
        defaults("showOriginal", "-bool", "true")
        defaults("furigana", "-bool", "true")
        defaults("originalFirst", "-bool", "false")
        save_listening(spec, silence)
        meeting = work / f"{lang}.json"
        meeting.write_text(json.dumps({"captions": [list(l) for l in spec["lines"][:5]], "pending": spec["lines"][5][0].rstrip("。.")}, ensure_ascii=False))

        simctl("ui", SIM, "appearance", "dark")
        launch(lang, {}, settle=6)  # A fresh install's first launch takes a while.
        launch(lang, {"INSTANT_DEMO_UI": str(meeting)})
        shoot(out, "iphone-live", work)

        simctl("ui", SIM, "appearance", "light")
        defaults("originalFirst", "-bool", "true")
        launch(lang, {"INSTANT_DEMO_UI": str(meeting)})
        shoot(out, "iphone-study", work)

        simctl("ui", SIM, "appearance", "dark")
        defaults("originalFirst", "-bool", "false")
        launch(lang, {"INSTANT_LIBRARY": spec["title"]}, settle=5)
        # Tap the third line, as a finger would (axe, in the Simulator): it plays and stays lit.
        run("axe", "tap", "-x", "200", "-y", "425", "--udid", SIM)
        time.sleep(5)
        shoot(out, "iphone-listening", work)
        simctl("terminate", SIM, BUNDLE)
        print(f"{lang}: {out.relative_to(ROOT)}")
    simctl("status_bar", SIM, "clear")


def make_silence(work):
    """A 22-second silent AIFF (the listening's length), written by hand (16-bit mono, 16 kHz)."""
    import struct
    rate, seconds = 16000, 22
    frames = rate * seconds
    data = b"\0\0" * frames

    def ext80(value):  # AIFF's 80-bit float sample rate
        import math
        exp = int(math.log2(value))
        return struct.pack(">HQ", 16383 + exp, int(value * (1 << (63 - exp))))
    comm = struct.pack(">hIh", 1, frames, 16) + ext80(rate)
    ssnd = struct.pack(">II", 0, 0) + data
    body = b"AIFF" + b"COMM" + struct.pack(">I", len(comm)) + comm + b"SSND" + struct.pack(">I", len(ssnd)) + ssnd
    path = work / "silence.aiff"
    path.write_bytes(b"FORM" + struct.pack(">I", len(body)) + body)
    return path


def save_listening(spec, audio):
    container = pathlib.Path(simctl("get_app_container", SIM, BUNDLE, "data"))
    listening_id = str(uuid.uuid4()).upper()
    folder = container / "Library/Application Support/Instant/Listenings" / listening_id
    folder.mkdir(parents=True)
    starts = [0, 2.6, 5.1, 8.2, 11.4, 14.7, 16.9, 19.5]
    captions = [{"start": starts[i], "end": starts[i + 1], "source": s, "translation": t} for i, (s, t) in enumerate(spec["lines"])]
    listening = {
        "id": listening_id, "title": spec["title"], "date": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 3600)),
        "duration": 22.0, "input": "麥克風", "languages": spec["pair"], "source": spec["source"],
        "captions": captions, "conversation": [], "hasAudio": True,
    }
    (folder / "listening.json").write_text(json.dumps(listening, ensure_ascii=False, indent=2))
    (folder / "audio.m4a").write_bytes(audio.read_bytes())


if __name__ == "__main__":
    main(sys.argv[1:] or ["en", "ja", "ko"])
