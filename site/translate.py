#!/usr/bin/env python3
"""Builds the English, Japanese and Korean pages from the Traditional Chinese one.

    python3 site/translate.py

public/index.html is the source. Each language below is a list of (Chinese, translation) pairs
and of whole blocks (the caption examples, the AI windows) written for that language, so the
examples there translate into it. Every Chinese piece must appear in the source exactly as
written: change the Chinese page, and this stops at the piece that no longer matches, to be
translated again. script/deploy-site.sh runs it before deploying.
"""
import pathlib, re, sys

SITE = pathlib.Path(__file__).resolve().parent / "public"
SOURCE = (SITE / "index.html").read_text()


def build(lang, home, pairs, blocks):
    page = SOURCE

    def swap(old, new, count=1):
        nonlocal page
        found = page.count(old)
        if found != count:
            sys.exit(f"{lang}: expected {count}× in index.html, found {found}×:\n  {old[:120]}")
        page = page.replace(old, new)

    for start, end, new in blocks:
        a = page.find(start)
        b = page.find(end, a)
        if a < 0 or b < 0:
            sys.exit(f"{lang}: block not found: {start[:80]}")
        page = page[:a] + new.strip("\n") + page[b + len(end):]
    for pair in pairs:
        swap(*pair)

    # Shared for every language: the address, images from the site's root, the menu's current page.
    swap('<html lang="zh-Hant">', f'<html lang="{lang}">')
    swap('<link rel="canonical" href="https://instantcaptions.app/">', f'<link rel="canonical" href="https://instantcaptions.app{home}">')
    swap('<meta property="og:url" content="https://instantcaptions.app/">', f'<meta property="og:url" content="https://instantcaptions.app{home}">')
    swap('<a class="brand" href="./">', f'<a class="brand" href="{home}">')
    swap(' aria-current="page">繁體中文', '>繁體中文')
    swap(f'hreflang="{lang}" lang="{lang}">', f'hreflang="{lang}" lang="{lang}" aria-current="page">')
    # Images from the site's root; the iPhone screens in this language where there are some
    # (script/site-screenshots.py takes them).
    def image(m):
        name = m.group(1)
        return f"/images/{lang}/{name}" if (SITE / "images" / lang / name).exists() else f"/images/{name}"
    page = re.sub(r'(?<=["\s])images/([\w.-]+)', image, page)
    if (SITE / "images" / lang / "mac.png").exists():
        swap('content="https://instantcaptions.app/images/mac.png"', f'content="https://instantcaptions.app/images/{lang}/mac.png"')
    leftover = [m for m in re.findall(r"[一-鿿]{2,}", re.sub(r'lang="(zh-Hant|ja)"[^<]*<|<ruby>.*?</ruby>|<(?:p|span|div)[^>]*lang="(?:ja|zh-Hant)"[^>]*>.*?</(?:p|span|div)>', "", page))]
    # Meant to stay: the 中文/日本語 in the language pairs, the menu's label, a Japanese quote.
    leftover = set(leftover) - {"中文", "日本語", "語言", "今日中", "資料"}
    if lang != "ja" and leftover:
        print(f"{lang}: Chinese left over (check it's meant): {sorted(set(leftover))[:20]}")
    out = SITE / lang / "index.html"
    out.parent.mkdir(exist_ok=True)
    out.write_text(page)
    print(f"wrote {out.relative_to(SITE.parent)}")


# Blocks: from the first marker to the second, inclusive.
BENTO = ('        <ul class="bento">', '        </ul>\n      </div>\n    </section>\n\n    <section class="section" id="how"')
AGENTS = ('          <div class="agent-wins" aria-live="off">', '        <div class="agent-tabs"')
ISLAND = ('            <div class="island">', '              <figcaption>')
CARD = ('                <div class="cap-lines">', '              <figcaption>')

JA_RUBY_HARD = '<ruby>正直<rt>しょうじき</rt></ruby>、<ruby>厳<rt>きび</rt></ruby>しいですね。'
JA_RUBY_PREV = '<ruby>正直<rt>しょうじき</rt></ruby><ruby>厳<rt>きび</rt></ruby>しいですね。テストはまだ<ruby>半分<rt>はんぶん</rt></ruby>くらいです。'
JA_RUBY_MONDAY = '<ruby>来週<rt>らいしゅう</rt></ruby>の<ruby>月曜日<rt>げつようび</rt></ruby>にもう<ruby>一回<rt>いっかい</rt></ruby><ruby>確認<rt>かくにん</rt></ruby>しましょう。'


def agents(w, tail='        <div class="agent-tabs"'):
    """w: the words of the five AI windows in one language."""
    li = "\n".join(f"                    <li><span>{x}</span></li>" for x in w["cc_list"])
    return f'''          <div class="agent-wins" aria-live="off">
            <div class="agent-win term cc" id="agent-claude" role="tabpanel" aria-label="Claude Code">
              <div class="win-bar"><span class="lights" aria-hidden="true"><i></i><i></i><i></i></span><strong>Claude Code</strong><span>{w["terminal"]}</span></div>
              <div class="win-body">
                <div class="earlier"><div class="q"><span class="ps">›</span>{w["now"]}</div><div class="a"><p><span class="dot">●</span><span>{w["cc_earlier"]}</span></p></div></div>
                <div class="q"><span class="ps">›</span>{w["now"]}</div>
                <div class="call"><span class="called">Called instant</span></div>
                <div class="a">
                  <p><span class="dot">●</span><span>{w["cc_lead"]}</span></p>
                  <ul>
{li}
                  </ul>
                  <p class="took">✻ Worked for 8s</p>
                </div>
                <div class="composer" aria-hidden="true"><span class="ps">›</span><i class="caret"></i></div>
              </div>
            </div>
            <div class="agent-win term" id="agent-codex" role="tabpanel" aria-label="Codex" hidden>
              <div class="win-bar"><span class="lights" aria-hidden="true"><i></i><i></i><i></i></span><strong>Codex</strong><span>{w["terminal"]}</span></div>
              <div class="win-body">
                <div class="earlier"><div class="q"><span class="ps">›</span>{w["codex_q0"]}</div><div class="a"><p>{w["codex_a0"]}</p></div></div>
                <div class="q"><span class="ps">›</span>{w["codex_q"]}</div>
                <div class="call"><code>instant · get_transcript</code></div>
                <div class="a"><p>{w["codex_a"]}</p></div>
                <div class="composer" aria-hidden="true"><span class="ps">›</span><i class="caret"></i></div>
              </div>
            </div>
            <div class="agent-win editor" id="agent-cursor" role="tabpanel" aria-label="Cursor" hidden>
              <div class="win-bar"><span class="lights" aria-hidden="true"><i></i><i></i><i></i></span><strong>Cursor</strong><span>{w["editor"]}</span></div>
              <div class="win-body split">
                <div class="code" aria-hidden="true"><i style="--w:62%;--x:0"></i><i style="--w:80%;--x:1"></i><i style="--w:45%;--x:1"></i><i style="--w:70%;--x:2"></i><i style="--w:38%;--x:2"></i><i style="--w:55%;--x:1"></i><i style="--w:74%;--x:1"></i><i style="--w:30%;--x:0"></i><i style="--w:58%;--x:0"></i></div>
                <div class="chat-col">
                <div class="earlier"><div class="q">{w["cursor_q0"]}</div><div class="a"><p>{w["cursor_a0"]}</p></div></div>
                <div class="q">{w["cursor_q"]}</div>
                <div class="call"><code>instant · get_transcript</code></div>
                <div class="a"><p>{w["cursor_a"]}</p></div>
                <div class="composer" aria-hidden="true">{w["ask"]}</div>
                </div>
              </div>
            </div>
            <div class="agent-win term" id="agent-gemini" role="tabpanel" aria-label="Gemini CLI" hidden>
              <div class="win-bar"><span class="lights" aria-hidden="true"><i></i><i></i><i></i></span><strong>Gemini CLI</strong><span>{w["terminal"]}</span></div>
              <div class="win-body">
                <div class="earlier"><div class="q"><span class="ps">&gt;</span>{w["gem_q0"]}</div><div class="a"><p>{w["gem_a0"]}</p></div></div>
                <div class="q"><span class="ps">&gt;</span>{w["gem_q"]}</div>
                <div class="call"><code>instant · search_captions</code></div>
                <div class="a"><p>{w["gem_a"]}</p></div>
                <div class="composer" aria-hidden="true"><span class="ps">›</span><i class="caret"></i></div>
              </div>
            </div>
            <div class="agent-win chat" id="agent-lmstudio" role="tabpanel" aria-label="LM Studio" hidden>
              <div class="win-bar"><span class="lights" aria-hidden="true"><i></i><i></i><i></i></span><strong>LM Studio</strong><span>{w["local"]}</span></div>
              <div class="win-body">
                <div class="earlier"><div class="q">{w["lm_q0"]}</div><div class="a"><p>{w["lm_a0"]}</p></div></div>
                <div class="q">{w["lm_q"]}</div>
                <div class="call"><code>instant · get_live</code></div>
                <div class="a"><p>{w["lm_a"]}</p></div>
                <div class="composer" aria-hidden="true">{w["ask"]}</div>
              </div>
            </div>
          </div>
        </div>
{tail}'''


def bento(c):
    """c: the five cards' words in one language."""
    def cap(card, label):
        prev = ""
        if card.get("prev"):
            p_tr, p_lang, p_orig = card["prev"]
            prev = f'<div class="prev"><p class="zh">{p_tr}</p><p class="ja" lang="{p_lang}">{p_orig}</p></div>\n              '
        return f'''<div class="who-caption" aria-label="{label}">
              {prev}<p class="zh">{card["tr"]}</p>
              <p class="ja" lang="{card["lang"]}">{card["orig"]}</p>
              <p class="pair">{card["pair"]}</p>
            </div>'''
    i, l, s, t, w = c["idol"], c["learn"], c["study"], c["travel"], c["work"]
    lbl = c["example"]
    return f'''        <ul class="bento">
          <li class="who-card idol reveal">
            <span class="emo" style="--r:12deg" aria-hidden="true">🎤</span>
            <p class="who-scene"><span class="live">LIVE</span> {i["scene"]}</p>
            <h3>{i["title"]}</h3>
            <p class="who-desc">{i["desc"]}</p>
            {cap(i, lbl)}
          </li>
          <li class="who-card learn reveal">
            <span class="emo" style="--r:-10deg" aria-hidden="true">📚</span>
            <p class="who-scene">{l["scene"]}</p>
            <h3>{l["title"]}</h3>
            <p class="who-desc">{l["desc"]}</p>
            <div class="study-line" aria-label="{lbl}">
              <p class="ja" lang="{l["lang"]}">{l["orig"]}</p>
              <p class="zh">{l["tr"]}</p>
              <p class="pair">{l["pair"]}</p>
            </div>
            <div class="mini-player" aria-hidden="true"><span>↻ {l["repeat"]}</span><span class="on">0.75×</span></div>
          </li>
          <li class="who-card study reveal">
            <span class="emo" style="--r:8deg" aria-hidden="true">🎓</span>
            <p class="who-scene">{s["scene"]}</p>
            <h3>{s["title"]}</h3>
            <p class="who-desc">{s["desc"]}</p>
            {cap(s, lbl)}
          </li>
          <li class="who-card travel reveal">
            <span class="emo" style="--r:-8deg" aria-hidden="true">✈️</span>
            <p class="who-scene">{t["scene"]}</p>
            <h3>{t["title"]}</h3>
            <p class="who-desc">{t["desc"]}</p>
            {cap(t, lbl)}
          </li>
          <li class="who-card work reveal">
            <span class="emo" style="--r:10deg" aria-hidden="true">💼</span>
            <div>
              <p class="who-scene">{w["scene"]}</p>
              <h3>{w["title"]}</h3>
              <p class="who-desc">{w["desc"]}</p>
            </div>
            {cap(w, lbl)}
            <div class="ask" aria-label="{w["ask_label"]}">
              <p class="ask-q">{w["ask_q"]}</p>
              <p class="ask-a">{w["ask_a"]}</p>
            </div>
          </li>
        </ul>
      </div>
    </section>

    <section class="section" id="how"'''


# The parts of the page every language translates the same way, by key.
def common(t):
    return [
        ('<title>Instant：即時語音翻譯字幕，給 Mac 和 iPhone</title>', f'<title>{t["title"]}</title>'),
        ('<meta name="description" content="聽見外語，讀成中文。直播、上課、開會、身邊的對話，一邊說一邊變成雙語字幕，在你的裝置上處理。免費、開源。">', f'<meta name="description" content="{t["desc"]}">'),
        ('<meta property="og:title" content="Instant：即時語音翻譯字幕">', f'<meta property="og:title" content="{t["og_title"]}">'),
        ('<meta property="og:description" content="聽見外語，讀成中文。直播、上課、開會、身邊的對話，一邊說一邊變成雙語字幕，在你的裝置上處理。免費、開源。">', f'<meta property="og:description" content="{t["desc"]}">'),
        ('<nav aria-label="主要">', f'<nav aria-label="{t["nav"]}">'),
        ('href="#who">誰在用</a>', f'href="#who">{t["who"]}</a>'),
        ('href="#how">怎麼用</a>', f'href="#how">{t["how"]}</a>'),
        ('href="#faq">常見問題</a>', f'href="#faq">{t["faq"]}</a>'),
        ('<summary aria-label="語言 · Language">', f'<summary aria-label="{t["lang_label"]}">'),
        ('</svg>中文</summary>', f'</svg>{t["lang_short"]}</summary>'),
        ('href="#download">下載</a>', f'href="#download">{t["download"]}</a>'),
        ('<span class="doodle note">聽到就翻</span>', f'<span class="doodle note">{t["note"]}</span>'),
        ('<li>免費開源</li><li>裝置上處理</li>', f'<li>{t["free"]}</li><li>{t["ondevice"]}</li>'),
        ('<h1>聽見<span class="mark-y">外語</span>，<br>讀成<span class="mark-p">中文</span>。</h1>', f'<h1>{t["h1"]}</h1>'),
        ('<p class="lede">直播、上課、開會、身邊的對話，一邊說，一邊變成<span class="squig">雙語字幕</span>。聽完還能一句一句重聽。</p>', f'<p class="lede">{t["lede"]}</p>'),
        ('</svg>下載 Mac 版</a>', f'</svg>{t["get_mac"]}</a>', 2),
        ('</svg>iPhone 版</a>', f'</svg>{t["iphone_button"]}</a>'),
        ('alt="Mac 版視窗：左邊是照日期排列的聆聽紀錄，右邊是一場會議的中文字幕和原文，正在播放的那句亮起。"', f'alt="{t["alt_mac"]}"'),
        ('alt="iPhone 版聆聽中：中文翻譯和原文一句句出現，正在說的那句淡淡接在最後，底下是計時和紅色的停止按鈕。"', f'alt="{t["alt_live"]}"'),
        ('<p class="eyebrow">誰在用</p>', f'<p class="eyebrow">{t["who"]}</p>'),
        ('<h2 id="who-title">沒有字幕的地方，<br>都<span class="mark-l">用得上</span></h2>', f'<h2 id="who-title">{t["who_h2"]}</h2>'),
        ('<p>韓文、英文、日文、法文、西班牙文……聽到的是<span class="squig">哪種語言都行</span>，翻成你讀得懂的那一種。</p>', f'<p>{t["who_p"]}</p>'),
        ('<p class="eyebrow">怎麼用</p>', f'<p class="eyebrow">{t["how"]}</p>'),
        ('<h2 id="how-title">從<span class="mark-y">聽</span>到<span class="mark-p">懂</span>，三個時刻</h2>', f'<h2 id="how-title">{t["how_h2"]}</h2>'),
        ('<h3>聽的當下</h3><p>字幕一句句出現，跟得上對話。</p>', f'<h3>{t["m1"]}</h3><p>{t["m1p"]}</p>'),
        ('<h3>聽完以後</h3><p>每一場都留下來，點哪句就從哪句重聽。</p>', f'<h3>{t["m2"]}</h3><p>{t["m2p"]}</p>'),
        ('<h3>問 AI</h3><p>讓你的 AI 讀字幕，邊聽邊問。</p>', f'<h3>{t["m3"]}</h3><p>{t["m3p"]}</p>'),
        ('<h3>字幕浮在所有視窗上，<br>連全螢幕也是</h3>', f'<h3>{t["f1"]}</h3>'),
        ('<p>YouTube、直播、Podcast、線上會議，任何 app 播出的聲音都能翻，不用另外接線。字幕是一張拖到哪裡都行的卡片；拖到螢幕頂端，它就吸附成動態島，往下一拉又變回卡片。點它也不會搶走影片的焦點。</p>', f'<p>{t["f1p"]}</p>'),
        ('<li>動態島有人說話才展開，安靜了就收回去</li>', f'<li>{t["f1d"]}</li>'),
        ('aria-label="動態島：掛在螢幕頂端的黑色膠囊，有人說話時往下展開，顯示翻譯和原文，安靜後收回去。"', f'aria-label="{t["alt_island"]}"'),
        ('<figcaption>動態島</figcaption>', f'<figcaption>{t["cap_island"]}</figcaption>'),
        ('<figcaption>字幕卡片</figcaption>', f'<figcaption>{t["cap_card"]}</figcaption>'),
        ('<li>前一句淡淡留著，跟上對話不漏句</li>', f'<li>{t["f1a"]}</li>'),
        ('<li>可以只顯示翻譯，或同時看原文</li>', f'<li>{t["f1b"]}</li>'),
        ('<li>選單列一鍵開始、停止</li>', f'<li>{t["f1c"]}</li>'),
        ('aria-label="字幕卡片：最近幾句翻譯和原文，正在說的那句是最後一行，邊聽邊翻。"', f'aria-label="{t["alt_overlay"]}"'),
        ('<h3>手機放桌上，聽身邊的人說話</h3>', f'<h3>{t["f2"]}</h3>'),
        ('<p>上課、開會、問路，用麥克風聽，字幕馬上出現。想學語言，就讓原文當主角：原文放大在上，翻譯縮小在下，日文漢字標上振假名。</p>', f'<p>{t["f2p"]}</p>'),
        ('<li>原文或翻譯，誰在上面由你決定</li>', f'<li>{t["f2a"]}</li>'),
        ('<li>字幕大小隨手調，遠一點也看得清楚</li>', f'<li>{t["f2b"]}</li>'),
        ('<li>Mac 也能用麥克風聽</li>', f'<li>{t["f2c"]}</li>'),
        ('alt="iPhone 聆聽中，原文在上、漢字標著振假名，翻譯小字在下。"', f'alt="{t["alt_study"]}"'),
        ('02 · 聽完以後</p>', f'02 · {t["m2"]}</p>'),
        ('<h3>每一場都留下來，一句一句重聽</h3>', f'<h3>{t["f3"]}</h3>'),
        ('<p>字幕和錄音存成一則紀錄，照日期排好。剛剛沒聽懂的那句，點一下就從那句開始播。你每天在聽的，就是最好的教材。</p>', f'<p>{t["f3p"]}</p>'),
        ('<li>點任何一句，就從那裡重播</li>', f'<li>{t["f3a"]}</li>'),
        ('<li>一句一句跳，或重複同一句</li>', f'<li>{t["f3b"]}</li>'),
        ('<li>放慢到 0.75 倍，慢慢聽懂</li>', f'<li>{t["f3c"]}</li>'),
        ('<li>搜尋所有字幕和翻譯</li>', f'<li>{t["f3d"]}</li>'),
        ('<li>中途停了？按「接著錄」，同一則紀錄接下去</li>', f'<li>{t["f3e"]}</li>'),
        ('alt="iPhone 上的一則紀錄：正在播放的那句亮起，底下的控制條有上一句、播放、下一句、速度和「接著錄」。"', f'alt="{t["alt_review"]}"'),
        ('<p class="eyebrow">03 · 問 AI</p>', f'<p class="eyebrow">03 · {t["m3"]}</p>'),
        ('<h2 id="ai-title">邊聽邊問，<br>AI <span class="mark-l">讀得到</span>正在說的話</h2>', f'<h2 id="ai-title">{t["ai_h2"]}</h2>'),
        ('<p>剛剛他說了什麼？我有沒有聽錯？該怎麼回？在你平常用的 AI app 裡直接問。它會向 Instant 拿字幕，連還在聽的這一場也是即時的。</p>', f'<p>{t["ai_p"]}</p>'),
        ('aria-label="同一場會議，換個 AI 問"', f'aria-label="{t["tabs_label"]}"'),
        ('<p class="hub-note reveal">同一場會議，Claude Code、Codex、Cursor、Gemini CLI、LM Studio 都問得到，同時開著也可以：每個 AI app 各自向 Instant 拿字幕，互不干擾，全部在這台 Mac 上。</p>', f'<p class="hub-note reveal">{t["hub"]}</p>'),
        ('<h3>正在聽的，即時</h3>\n            <p>不用等聽完。最新的字幕，連還在辨識的那句，AI 都拿得到。</p>', f'<h3>{t["u1"]}</h3>\n            <p>{t["u1p"]}</p>'),
        ('<h3>聽過的，都找得到</h3>\n            <p>「上週那場會議誰負責報價？」AI 會搜尋你所有的聆聽紀錄。</p>', f'<h3>{t["u2"]}</h3>\n            <p>{t["u2p"]}</p>'),
        ('<h3>用你已經在用的 AI</h3>\n            <p>Claude Code、Codex、Gemini CLI、Cursor、VS Code、Claude Desktop、LM Studio，任何支援 MCP 的 app，而且可以同時接好幾個。</p>', f'<h3>{t["u3"]}</h3>\n            <p>{t["u3p"]}</p>'),
        ('<p class="setup-note">以 Claude Code 為例。其他 app 的設定在 Instant 的「設定 › AI」，拷貝貼上就好；Cursor 按一下就加好。目前只有 Mac 版。</p>', f'<p class="setup-note">{t["setup"]}</p>'),
        ('<p class="eyebrow">隱私</p>', f'<p class="eyebrow">{t["privacy"]}</p>'),
        ('<h2 id="privacy-title">聲音<span class="mark-p">不離開</span>你的裝置</h2>', f'<h2 id="privacy-title">{t["pr_h2"]}</h2>'),
        ('<p>預設使用 Apple 內建的語音辨識和翻譯，全部在這台 Mac 或 iPhone 上處理。要不要用雲端，由你決定。</p>', f'<p>{t["pr_p"]}</p>'),
        ('<strong>裝置上辨識與翻譯</strong><span>Apple SpeechAnalyzer 和 Translation，不需要網路帳號。</span>', f'<strong>{t["pr1"]}</strong><span>{t["pr1p"]}</span>'),
        ('<strong>雲端辨識是選項</strong><span>目前在測試，要兌換碼才能開。開了以後，聲音才會即時上傳到 Soniox 辨識。</span>', f'<strong>{t["pr2"]}</strong><span>{t["pr2p"]}</span>'),
        ('<strong>Instant 不連 AI</strong><span>只有你接上的 AI app 讀得到字幕文字，聲音不會交給它。用本機模型，就完全不出這台 Mac。</span>', f'<strong>{t["pr3"]}</strong><span>{t["pr3p"]}</span>'),
        ('<strong>紀錄存在本機</strong><span>錄音和字幕只存在你的裝置上，刪除就消失。</span>', f'<strong>{t["pr4"]}</strong><span>{t["pr4p"]}</span>'),
        ('<h2 id="faq-title" class="reveal">常見問題</h2>', f'<h2 id="faq-title" class="reveal">{t["faq"]}</h2>'),
        ('<summary>支援哪些語言？</summary>\n          <p>中文、英文、日文、韓文之間都能互相翻譯；其他 Apple 語音辨識和翻譯支援的語言也能選，例如西班牙文、法文、德文。目前在日文 → 繁體中文調校得最多，其他語言的斷句可能還不夠漂亮。</p>', f'<summary>{t["q1"]}</summary>\n          <p>{t["a1"]}</p>'),
        ('<summary>要錢嗎？</summary>\n          <p>Instant 免費、開源（Apache 2.0）。接上的 AI app 照它自己的方式計費。</p>', f'<summary>{t["q2"]}</summary>\n          <p>{t["a2"]}</p>'),
        ('<summary>可以接哪些 AI？</summary>\n          <p>支援 MCP 的 app 都可以，例如 Claude Code、Codex、Gemini CLI、Cursor、VS Code、Claude Desktop、LM Studio，可以同時接好幾個。ChatGPT 的對話只能接網路上的服務，接不了；ChatGPT app 裡的 Codex 可以。Instant 裡附了一個小程式 instant-mcp，AI app 透過它讀你的聆聽紀錄和正在聽的字幕，只讀不改，也不開任何網路連接埠。設定方式在 Instant 的「設定 › AI」。</p>', f'<summary>{t["q3"]}</summary>\n          <p>{t["a3"]}</p>'),
        ('<summary>為什麼要「螢幕與系統錄音」權限？</summary>\n          <p>macOS 把「聽 Mac 播出的聲音」歸在這個權限底下。Instant 只擷取聲音，不會錄下你的螢幕畫面。只用麥克風的話，不需要這個權限。</p>', f'<summary>{t["q4"]}</summary>\n          <p>{t["a4"]}</p>'),
        ('<summary>iPhone 版在哪裡下載？</summary>\n          <p>iPhone 版目前在 TestFlight 公開測試：先在 iPhone 上安裝 Apple 的 TestFlight app，再打開<a href="https://testflight.apple.com/join/WPzYe359">這個連結</a>加入。也可以從原始碼用 Xcode 安裝，步驟在 <a href="https://github.com/chyyynh/instant#develop">GitHub 的 README</a>。</p>', f'<summary>{t["q5"]}</summary>\n          <p>{t["a5"]}</p>'),
        ('<summary>錄別人說話可以嗎？</summary>\n          <p>即時字幕不需要錄音；錄音功能可以在設定裡關掉。要錄下對話時，請先取得對方的同意，並遵守當地法律。</p>', f'<summary>{t["q6"]}</summary>\n          <p>{t["a6"]}</p>'),
        ('<h2 id="download-title" class="reveal">下次聽不懂的時候，<br>打開 Instant。</h2>', f'<h2 id="download-title" class="reveal">{t["dl_h2"]}</h2>'),
        ('<p>macOS 26 以上。已通過 Apple 公證，下載就能用。</p>', f'<p>{t["dl_mac"]}</p>'),
        ('<p>iOS 26 以上。公開測試中，用 Apple 的 TestFlight app 安裝。</p>', f'<p>{t["dl_iphone"]}</p>'),
        ('<a class="button primary" href="https://testflight.apple.com/join/WPzYe359">加入 TestFlight 測試</a>', f'<a class="button primary" href="https://testflight.apple.com/join/WPzYe359">{t["soon"]}</a>'),
        ('<p class="fineprint">免費、開源。<a href="https://github.com/chyyynh/instant/releases">版本紀錄</a></p>', f'<p class="fineprint">{t["fine"]} <a href="https://github.com/chyyynh/instant/releases">{t["releases"]}</a></p>'),
        ('/CHANGELOG.md">更新紀錄</a>', f'/CHANGELOG.md">{t["changelog"]}</a>'),
        ('/issues">回報問題</a>', f'/issues">{t["issues"]}</a>'),
        # The policy is in Chinese and English.
        ('<a href="/privacy/">隱私權政策</a>', f'<a href="/en/privacy/">{t["policy"]}</a>'),
    ]


GH_README = '<a href="https://github.com/chyyynh/instant#develop">'

EN = dict(
    title="Instant: live translated captions for Mac and iPhone",
    desc="Hear any language, read it in yours. Livestreams, lectures, meetings and the people around you become bilingual captions as they speak, processed on your device. Free and open source.",
    og_title="Instant: live translated captions",
    nav="Main", who="Who it’s for", how="How it works", faq="FAQ", download="Download",
    lang_label="Language · 語言", lang_short="English",
    note="hear it, read it", free="Free &amp; open source", ondevice="On device",
    h1='Hear <span class="mark-y">any language</span>,<br>read it in <span class="mark-p">yours</span>.',
    lede='Livestreams, lectures, meetings, the people around you: <span class="squig">bilingual captions</span> as they speak. Afterwards, replay it line by line.',
    get_mac="Download for Mac", iphone_button="iPhone",
    alt_mac="The Mac window: listenings by date on the left; on the right, a meeting’s captions in English over the Japanese originals, the line playing highlighted.",
    alt_live="The iPhone app listening: English translations and the Japanese originals appear line by line, the sentence still being said faint at the end, and the time and a red Stop button below.",
    who_h2='Wherever there are<br>no subtitles, <span class="mark-l">it helps</span>',
    who_p='Korean, Japanese, Chinese, French, Spanish… <span class="squig">whatever you hear</span>, read it in the language you know.',
    how_h2='From <span class="mark-y">hearing</span> to <span class="mark-p">understanding</span>',
    m1="While you listen", m1p="Captions appear line by line, keeping up with the conversation.",
    m2="Afterwards", m2p="Every session is kept. Tap a line to replay from there.",
    m3="Ask AI", m3p="Let your AI read the captions, and ask as you listen.",
    f1="Captions float above every window,<br>even full screen",
    f1p="YouTube, livestreams, podcasts, online meetings: whatever any app plays can be translated, with no extra cables. The captions are a card you drag anywhere; drag it to the top of the screen and it docks there as an island, pull it down and it’s a card again. Clicking it doesn’t take focus from the video.",
    f1d="The island opens when someone speaks and closes when it’s quiet",
    alt_island="The island: a black pill hanging from the top of the screen. It opens downward when someone speaks, showing the translation and the original, and closes when it’s quiet.",
    cap_island="Island", cap_card="Caption card",
    f1a="The previous line stays, faded, so you never lose the thread", f1b="Translation only, or the original too", f1c="Start and stop from the menu bar",
    alt_overlay="The caption card: the last few translations with their originals; the sentence being said is the last line, translated as it’s heard.",
    f2="Put your phone on the table and hear the people around you",
    f2p="Lectures, meetings, asking for directions: it listens with the mic and captions appear right away. Learning a language? Make the original the star: the original large on top, the translation small below, furigana over Japanese kanji.",
    f2a="Original or translation on top: you choose", f2b="Resize captions on the fly, readable from farther away", f2c="The Mac can listen with its mic too",
    alt_study="The iPhone listening: the original on top with furigana over the kanji, the translation small below.",
    f3="Every session kept, to replay line by line",
    f3p="Captions and audio are saved as a listening, sorted by date. The line you didn’t catch? Tap it and playback starts there. What you listen to every day is the best study material.",
    f3a="Tap any line to replay from there", f3b="Step line by line, or repeat one", f3c="Slow down to 0.75× until it clicks", f3d="Search every caption and translation",
    f3e="Stopped midway? Continue picks up in the same listening",
    alt_review="A listening on iPhone: the line playing is highlighted, with previous, play, next, speed and Continue in the controls below.",
    ai_h2='Ask as you listen.<br>AI <span class="mark-l">reads</span> what’s being said',
    ai_p="What did they just say? Did I hear that right? How should I reply? Ask in the AI app you already use. It gets the captions from Instant, live, even for the session still going.",
    tabs_label="The same meeting, asked in another AI",
    hub="One meeting, and Claude Code, Codex, Cursor, Gemini CLI and LM Studio can all ask about it, even at once: each AI app gets the captions from Instant on its own, all on this Mac.",
    u1="Live, as you listen", u1p="No need to wait for the end. The latest captions, even the line still being recognized, are there for your AI.",
    u2="Everything you’ve heard, searchable", u2p="“Who’s doing the quote from last week’s meeting?” Your AI searches all your listenings.",
    u3="With the AI you already use", u3p="Claude Code, Codex, Gemini CLI, Cursor, VS Code, Claude Desktop, LM Studio: any app that speaks MCP, several at once.",
    setup="Claude Code, for example. The other apps’ settings are in Instant’s Settings › AI, to copy and paste; Cursor takes one click. Mac only for now.",
    privacy="Privacy", pr_h2='Your audio <span class="mark-p">never leaves</span> your device',
    pr_p="By default it uses Apple’s built-in speech recognition and translation, all on this Mac or iPhone. Whether to use the cloud is up to you.",
    pr1="On-device recognition and translation", pr1p="Apple SpeechAnalyzer and Translation, with no account.",
    pr2="Cloud recognition is optional", pr2p="It’s in testing, and takes a code to turn on. Only then is audio uploaded to Soniox, as you listen, to be recognized.",
    pr3="Instant doesn’t connect to AI", pr3p="Only the AI apps you connect can read the caption text, never the audio. With a local model, nothing leaves this Mac.",
    pr4="Listenings stay on your device", pr4p="Recordings and captions are stored only on your device. Delete them and they’re gone.",
    q1="Which languages?", a1="Chinese, English, Japanese and Korean all translate into each other, and you can pick any other language Apple’s speech recognition and translation support, such as Spanish, French or German. It’s tuned most for Japanese → Traditional Chinese; line breaks in other languages may still be rough.",
    q2="Does it cost anything?", a2="Instant is free and open source (Apache 2.0). AI apps you connect bill their own way.",
    q3="Which AI can I connect?", a3="Any app that supports MCP, such as Claude Code, Codex, Gemini CLI, Cursor, VS Code, Claude Desktop and LM Studio, several at once. ChatGPT chats can only connect to services on the internet, so they can’t; Codex in the ChatGPT app can. Instant comes with a small program, instant-mcp, through which AI apps read your listenings and the captions you’re hearing now. It only reads, never changes anything, and opens no network port. Setup is in Instant’s Settings › AI.",
    q4="Why does it need Screen &amp; System Audio Recording?", a4="macOS puts hearing what the Mac plays under this permission. Instant captures only sound, never your screen. If you only use the microphone, it doesn’t need it.",
    q5="Where do I get the iPhone app?", a5=f'The iPhone app is in public TestFlight testing: install Apple’s TestFlight app on your iPhone, then open <a href="https://testflight.apple.com/join/WPzYe359">this link</a> to join. You can also install it from source with Xcode: the steps are in the {GH_README}README on GitHub</a>.',
    q6="Is it OK to record other people?", a6="Live captions don’t need a recording, and recording can be turned off in Settings. Before recording a conversation, get the other person’s consent and follow local law.",
    dl_h2="Next time you can’t follow,<br>open Instant.",
    dl_mac="macOS 26 or later. Notarized by Apple: download and go.",
    dl_iphone="iOS 26 or later. In public testing: install it with Apple’s TestFlight app.",
    soon="Join the TestFlight beta", fine="Free and open source.", releases="Releases", changelog="Changelog", issues="Report an issue", policy="Privacy",
)
EN_PAIRS = common(EN) + [
    ('<span class="bubble b2" lang="en">Wait, what?</span>', '<span class="bubble b2" lang="zh-Hant">真的假的？</span>'),
]
def captions(pair, lang, older, now, pending):
    """The island's lines and the caption card's, as index.html has them, each up to its
    figure's caption. `older`, `now` and `pending` are (translation, original) in `lang`."""
    def row(line, more=""):
        return (f'''                  <p class="isl-tr{more}">{line[0]}</p>
                  <p class="isl-orig{more}" lang="{lang}">{line[1]}</p>''')
    island = f'''            <div class="island">
              <i class="isl-cam"></i>
              <div class="isl-clip">
                <div class="isl-top"><span class="isl-wave"><i></i><i></i><i></i><i></i><i></i></span><span class="isl-pair">{pair}</span><span class="isl-time">0:19</span></div>
                <div class="isl-body">
                  <p class="isl-prev" lang="{lang}">{older[1]}</p>
{row(now)}
{row(pending, " isl-pend")}
                </div>
              </div>
            </div>
              </div>
              <figcaption>'''
    card = f'''                <div class="cap-lines">
{row(older, " isl-dim")}
{row(now)}
{row(pending, " isl-pend")}
                </div>
              </div>
              <figcaption>'''
    return [(*ISLAND, island), (*CARD, card)]


JA_OLDER = "じゃあ<ruby>今日中<rt>きょうじゅう</rt></ruby>にお<ruby>願<rt>ねが</rt></ruby>いできますか"
JA_NOW = "ちなみにあれって<ruby>来週<rt>らいしゅう</rt></ruby>のリリースに<ruby>間<rt>ま</rt></ruby>に<ruby>合<rt>あ</rt></ruby>いそうですか"
JA_PENDING = "<ruby>正直<rt>しょうじき</rt></ruby><ruby>厳<rt>きび</rt></ruby>しいですね。テストは"

EN_BLOCKS = [
    *captions("日本語 → English", "ja", ("Could you do it by the end of today?", JA_OLDER), ("Will that make next week’s release?", JA_NOW), ("Honestly, it’s tight. Testing", JA_PENDING)),
    (*BENTO, bento(dict(
        example="Caption example",
        idol=dict(scene="Idol livestream · Mac Audio", title="Fans", desc="Livestreams, fan meetings and variety shows from K-pop groups, Japanese idols and more: understood now, before the official subtitles are out.",
                  prev=("Thanks for coming again today, everyone!", "ko", "다들 오늘도 와줘서 고마워요!"), tr="We’re coming to London on the next tour!", lang="ko", orig="다음 투어 때 런던에도 갈게요!", pair="한국어 → English"),
        learn=dict(scene="Japanese drama · line by line", title="Language learners", desc="The original and the translation one above the other, with furigana over Japanese kanji. Slow down the line you missed and repeat it until you get it.",
                   lang="ja", orig=JA_RUBY_HARD, tr="Honestly, it’s tough.", pair="日本語 → English", repeat="Repeat line"),
        study=dict(scene="Lecture · iPhone mic", title="Studying abroad", desc="Keep it on through lectures, seminars and paperwork, and replay what you missed after class.",
                   tr="The midterm paper is due next Friday.", lang="zh-Hant", orig="期中報告下週五要交。", pair="中文 → English"),
        travel=dict(scene="Metro · iPhone · offline", title="Travel", desc="Station announcements, tours, what the shop clerk said: hold up your iPhone and there are captions.",
                    tr="The next train arrives in three minutes.", lang="fr", orig="Le prochain train arrive dans trois minutes.", pair="Français → English"),
        work=dict(scene="Online meeting · asking AI as you go", title="Meetings with teams abroad", desc="Zoom, Teams, Meet, in whatever language they speak. Mid-meeting, ask your AI: did they agree? Afterwards, have it list the to-dos.",
                  prev=("Honestly, it’s tough. Testing is only half done.", "ja", JA_RUBY_PREV), tr="Let’s check again next Monday.", lang="ja", orig=JA_RUBY_MONDAY, pair="日本語 → English",
                  ask_label="Asking AI, an example", ask_q="Did Sato agree?", ask_a="Not yet. He said testing is only half done; they’ll check again next Monday."),
    ))),
    (*AGENTS, agents(dict(
        terminal="Terminal", editor="Editor", local="Local model", ask="Ask anything…", now="what now",
        cc_earlier="They’re asking Sato about yesterday’s issue. He hasn’t contacted them yet; says he’s been swamped.",
        cc_lead="They’ve moved on to next week’s release:",
        cc_list=["<b>[0:08]</b> Asked whether the release will make next week.", "<b>[0:11]</b> Sato said honestly it’s tough: testing is only half done.", "<b>[0:14]</b> They’ll check again next Monday.", "<b>Latest line, still being recognized:</b> “資料は今日中に…”, probably that the files will be sent today."],
        codex_q0="Which session is on now?", codex_a0="Weekly: next week’s release · 日本語 → English · Listening",
        codex_q="List this meeting’s to-dos as a checklist", codex_a="- [ ] Sato: contact them today<br>- [ ] Check the release again next Monday<br>- [ ] Send the files today",
        cursor_q0="Who’s on testing?", cursor_a0="Sato. He says it’s only half done.", cursor_q="Will next week’s release make it?", cursor_a="At risk: testing is only half done. They’ll check again next Monday.",
        gem_q0="How do you read 「今日中」?", gem_a0="きょうじゅう: by the end of today.", gem_q="What does 「バタバタしてて」 mean?", gem_a="Swamped, running around. Very casual; Sato uses it as a soft way to say he’s been busy.",
        lm_q0="What did that last line say?", lm_a0="Could you take care of it by the end of today?", lm_q="Reply in Japanese: got the files, thanks", lm_a='<span lang="ja">資料、受け取りました。ありがとうございます。</span>',
    ))),
]

JA = dict(
    title="Instant：Mac と iPhone のリアルタイム翻訳字幕",
    desc="外国語を聞いて、日本語で読む。配信、授業、会議、目の前の会話を、話すそばから2か国語の字幕に。処理はデバイス上で。無料・オープンソース。",
    og_title="Instant：リアルタイム翻訳字幕",
    nav="メイン", who="こんな人に", how="使い方", faq="よくある質問", download="ダウンロード",
    lang_label="言語 · Language", lang_short="日本語",
    note="聞いたら翻訳", free="無料・オープンソース", ondevice="デバイス上で処理",
    h1='<span class="mark-y">外国語</span>を聞いて、<br><span class="mark-p">日本語</span>で読む。',
    lede='配信、授業、会議、目の前の会話。話すそばから<span class="squig">2か国語の字幕</span>に。あとから1文ずつ聞き直せます。',
    get_mac="Mac版をダウンロード", iphone_button="iPhone版",
    alt_mac="Mac版のウインドウ：左に日付順の記録、右に会議の日本語字幕と英語の原文。再生中の文がハイライトされています。",
    alt_live="聞き取り中のiPhone版：日本語訳と英語の原文が1文ずつ表示され、話している途中の文が最後に薄く続き、下に経過時間と赤い停止ボタン。",
    who_h2='字幕のない場面で、<br><span class="mark-l">役に立つ</span>',
    who_p='韓国語、英語、中国語、フランス語、スペイン語……<span class="squig">どの言語でも</span>、読める言語に翻訳します。',
    how_h2='<span class="mark-y">聞く</span>から<span class="mark-p">わかる</span>まで、3つの場面',
    m1="聞いているとき", m1p="字幕が1文ずつ表示され、会話についていけます。",
    m2="聞いたあと", m2p="毎回記録が残り、どの文からでも聞き直せます。",
    m3="AIに聞く", m3p="AIに字幕を読ませて、聞きながら質問。",
    f1="字幕はすべてのウインドウの上に。<br>フルスクリーンでも",
    f1p="YouTube、配信、ポッドキャスト、オンライン会議。どのアプリの音でも翻訳でき、配線も不要です。字幕は好きな場所に置けるカード。画面の上端までドラッグするとアイランドとしてドッキングし、下に引くとカードに戻ります。クリックしても動画のフォーカスを奪いません。",
    f1d="アイランドは誰かが話すと開き、静かになると閉じる",
    alt_island="アイランド：画面の上端から下がる黒いピル。誰かが話すと下に開いて翻訳と原文を表示し、静かになると閉じます。",
    cap_island="アイランド", cap_card="字幕カード",
    f1a="直前の文がうっすら残るので、会話を見失わない", f1b="翻訳だけ、または原文も一緒に表示", f1c="メニューバーからワンクリックで開始・停止",
    alt_overlay="字幕カード：最近の翻訳と原文。話している最中の文が最後の行で、聞きながら翻訳されます。",
    f2="iPhoneを机に置いて、周りの人の話を聞く",
    f2p="授業、会議、道を尋ねるときも、マイクで聞き取ってすぐに字幕を表示。語学学習なら原文を主役に：原文を大きく上に、翻訳を小さく下に表示できます。",
    f2a="原文と翻訳、どちらを上にするか選べる", f2b="字幕サイズはその場で調整、離れていても読みやすい", f2c="Macでもマイクで聞き取れます",
    alt_study="聞き取り中のiPhone：英語の原文が上に大きく、日本語訳は小さく下に。",
    f3="毎回の記録を、1文ずつ聞き直す",
    f3p="字幕と録音はひとつの記録として日付順に保存されます。聞き取れなかった文はタップすればそこから再生。毎日聞いているものが、いちばんの教材になります。",
    f3a="どの文をタップしても、そこから再生", f3b="1文ずつ進む、同じ文をリピート", f3c="0.75倍速でゆっくり理解", f3d="すべての字幕と翻訳を検索",
    f3e="途中で止めても「続けて録音」で同じ記録の続きから",
    alt_review="iPhoneの記録：再生中の文がハイライトされ、下のコントロールに前へ・再生・次へ・速度と「続けて録音」。",
    ai_h2='聞きながら質問。<br>AIが<span class="mark-l">今の会話</span>を読める',
    ai_p="今なんて言った？　聞き間違えてない？　どう返せばいい？　いつものAIアプリでそのまま質問できます。AIはInstantから字幕を受け取り、聞き取り中の会議もリアルタイムで読めます。",
    tabs_label="同じ会議を、別のAIで",
    hub="同じ会議について、Claude Code、Codex、Cursor、Gemini CLI、LM Studioのどれからでも質問でき、同時に開いてもOK。各AIアプリが個別にInstantから字幕を受け取り、すべてこのMac上で完結します。",
    u1="聞き取り中も、リアルタイムで", u1p="終わるのを待つ必要はありません。最新の字幕も、認識中の文も、AIが読めます。",
    u2="過去の記録も、すぐ見つかる", u2p="「先週の会議で見積もりの担当は誰だった？」AIがすべての記録を検索します。",
    u3="いつものAIで", u3p="Claude Code、Codex、Gemini CLI、Cursor、VS Code、Claude Desktop、LM Studioなど、MCP対応アプリならどれでも。複数を同時に接続できます。",
    setup="Claude Codeの例です。ほかのアプリの設定はInstantの「設定 › AI」にあり、コピー＆ペーストするだけ。Cursorはワンクリックで追加できます。現在はMac版のみ。",
    privacy="プライバシー", pr_h2='音声は<span class="mark-p">デバイスの外に出ません</span>',
    pr_p="標準ではApple内蔵の音声認識と翻訳を使い、すべてこのMacやiPhone上で処理します。クラウドを使うかどうかは、あなたが決められます。",
    pr1="デバイス上で認識・翻訳", pr1p="Apple SpeechAnalyzerとTranslationを使用。アカウントは不要です。",
    pr2="クラウド認識はオプション", pr2p="現在テスト中で、オンにするにはコードが必要です。オンにしたときだけ、音声がリアルタイムでSonioxにアップロードされ、認識されます。",
    pr3="InstantはAIに接続しません", pr3p="字幕のテキストを読めるのは、あなたが接続したAIアプリだけ。音声は渡しません。ローカルモデルなら、このMacから一切出ません。",
    pr4="記録はデバイスに保存", pr4p="録音と字幕はあなたのデバイスにだけ保存され、削除すれば消えます。",
    q1="対応言語は？", a1="中国語・英語・日本語・韓国語は相互に翻訳でき、スペイン語、フランス語、ドイツ語など、Appleの音声認識と翻訳が対応するほかの言語も選べます。いちばん調整が進んでいるのは日本語 → 繁体字中国語で、ほかの言語では文の区切りがまだ不自然なことがあります。",
    q2="料金は？", a2="Instantは無料のオープンソース（Apache 2.0）です。接続したAIアプリは、それぞれの料金体系に従います。",
    q3="どのAIに接続できますか？", a3="Claude Code、Codex、Gemini CLI、Cursor、VS Code、Claude Desktop、LM StudioなどMCP対応のアプリならどれでも、複数同時に接続できます。ChatGPTのチャットはインターネット上のサービスにしか接続できないため使えませんが、ChatGPTアプリのCodexは使えます。Instantには小さなプログラムinstant-mcpが入っていて、AIアプリはこれを通して記録と聞き取り中の字幕を読みます。読むだけで変更はせず、ネットワークポートも開きません。設定はInstantの「設定 › AI」から。",
    q4="なぜ「画面とシステムオーディオ録音」の許可が必要？", a4="macOSでは、Macで再生される音を聞く機能がこの許可に含まれています。Instantが取り込むのは音声だけで、画面は録画しません。マイクだけを使う場合は不要です。",
    q5="iPhone版はどこでダウンロードできますか？", a5=f'iPhone版は現在TestFlightでパブリックテスト中です。iPhoneにAppleのTestFlightアプリを入れてから、<a href="https://testflight.apple.com/join/WPzYe359">このリンク</a>を開いて参加してください。ソースコードからXcodeでインストールすることもできます。手順は{GH_README}GitHubのREADME</a>にあります。',
    q6="人の話を録音してもいいですか？", a6="リアルタイム字幕に録音は不要で、録音は設定でオフにできます。会話を録音するときは、相手の同意を得て、現地の法律に従ってください。",
    dl_h2="次に聞き取れなかったら、<br>Instantを開こう。",
    dl_mac="macOS 26以降。Appleの公証済みで、ダウンロードしてすぐ使えます。",
    dl_iphone="iOS 26以降。パブリックテスト中です。AppleのTestFlightアプリでインストールします。",
    soon="TestFlightベータに参加", fine="無料・オープンソース。", releases="リリース履歴", changelog="更新履歴", issues="問題を報告", policy="プライバシーポリシー（英語）",
)
JA_PAIRS = common(JA) + [
    ('<span class="bubble b3" lang="ja">マジで？</span>', '<span class="bubble b3" lang="zh-Hant">真的假的？</span>'),
]
JA_BLOCKS = [
    *captions("English → 日本語", "en", ("今日中にお願いできますか？", "Could you take care of it by the end of today?"), ("来週のリリースに間に合いそうですか？", "Are we on track for next week’s release?"), ("正直、厳しいです。テストは", "Honestly, it’s tight. Testing is")),
    (*BENTO, bento(dict(
        example="字幕の例",
        idol=dict(scene="アイドル配信 · Macのサウンド", title="推し活", desc="K-POPグループや海外アーティストの配信、ファンミーティング、バラエティ。公式字幕を待たずに、今すぐわかる。",
                  prev=("みんな今日も来てくれてありがとう！", "ko", "다들 오늘도 와줘서 고마워요!"), tr="次のツアーでは東京にも行きますね！", lang="ko", orig="다음 투어 때 도쿄에도 갈게요!", pair="한국어 → 日本語"),
        learn=dict(scene="海外ドラマ · 1文ずつ聞き直し", title="語学学習", desc="原文と翻訳を上下に並べて表示。聞き取れなかった文はゆっくり再生して、わかるまでリピート。",
                   lang="en", orig="I’ll believe it when I see it.", tr="この目で見るまで信じないよ。", pair="English → 日本語", repeat="この文をリピート"),
        study=dict(scene="講義 · iPhoneのマイク", title="留学生", desc="授業、ディスカッション、手続きのときもオンに。聞き逃したところは授業のあとで聞き直せます。",
                   tr="中間レポートの締め切りは来週の金曜日です。", lang="en", orig="The midterm paper is due next Friday.", pair="English → 日本語"),
        travel=dict(scene="地下鉄 · iPhone · オフライン", title="海外旅行", desc="駅のアナウンス、ガイドツアー、店員さんの言葉も、iPhoneをかざせば字幕に。",
                    tr="次の電車は3分後に到着します。", lang="zh-Hant", orig="下一班車三分鐘後進站。", pair="中文 → 日本語"),
        work=dict(scene="オンライン会議 · AIに聞きながら", title="海外チームとの会議", desc="Zoom、Teams、Meet、相手が何語でも翻訳します。会議中にAIに聞く：先方はOKした？　終わったらToDoも出してもらえます。",
                  prev=("正直、厳しいです。テストはまだ半分くらいです。", "en", "Honestly, it’s tight. Testing is only about half done."), tr="来週の月曜日にもう一度確認しましょう。", lang="en", orig="Let’s check again next Monday.", pair="English → 日本語",
                  ask_label="AIに聞く例", ask_q="AlexはOKしましたか？", ask_a="まだです。テストが半分しか終わっていないので、来週の月曜日にもう一度確認することになりました。"),
    ))),
    (*AGENTS, agents(dict(
        terminal="ターミナル", editor="エディタ", local="ローカルモデル", ask="何でも聞いてください…", now="今は？",
        cc_earlier="昨日の件をAlexに確認しています。まだ先方に連絡しておらず、最近手が回っていないそうです。",
        cc_lead="来週のリリースの話に移りました：",
        cc_list=["<b>[0:08]</b> リリースが来週に間に合うか確認。", "<b>[0:11]</b> Alexは、正直厳しい、テストはまだ半分と回答。", "<b>[0:14]</b> 来週の月曜日にもう一度確認することに。", "<b>最新の文はまだ認識中：</b>“I’ll send the files by end of…”。資料を今日中に送るという話のようです。"],
        codex_q0="今どの会議を聞いてる？", codex_a0="定例：来週のリリース · English → 日本語 · 聞き取り中",
        codex_q="この会議のToDoをチェックリストにして", codex_a="- [ ] Alex：今日中に先方へ連絡<br>- [ ] 来週月曜にリリースの進捗を再確認<br>- [ ] 資料を今日中に送付",
        cursor_q0="テストの担当は？", cursor_a0="Alexです。まだ半分しか終わっていないそうです。", cursor_q="来週のリリースは間に合う？", cursor_a="リスクあり：テストが半分しか終わっていません。来週の月曜日にもう一度確認する予定です。",
        gem_q0="「EOD」って何の略？", gem_a0="end of day：今日中、終業までに。", gem_q="「swamped」ってどういう意味？", gem_a="手が回らないほど忙しい、という意味。Alexは「最近バタバタしてて」くらいの軽い言い方で使っています。",
        lm_q0="今の文を日本語にして", lm_a0="今日中に対応してもらえますか？", lm_q="英語で返事して：資料を受け取りました、ありがとう", lm_a='<span lang="en">Got the files, thank you!</span>',
    ))),
]

KO = dict(
    title="Instant: Mac과 iPhone을 위한 실시간 번역 자막",
    desc="외국어를 듣고, 한국어로 읽으세요. 라이브 방송, 수업, 회의, 바로 옆의 대화까지 말하는 즉시 이중 언어 자막으로. 처리는 기기에서. 무료 오픈소스.",
    og_title="Instant: 실시간 번역 자막",
    nav="주 메뉴", who="이런 분께", how="사용법", faq="자주 묻는 질문", download="다운로드",
    lang_label="언어 · Language", lang_short="한국어",
    note="듣는 즉시 번역", free="무료 오픈소스", ondevice="기기에서 처리",
    h1='<span class="mark-y">외국어</span>를 듣고,<br><span class="mark-p">한국어</span>로 읽다.',
    lede='라이브 방송, 수업, 회의, 바로 옆의 대화까지. 말하는 즉시 <span class="squig">이중 언어 자막</span>으로. 끝난 뒤에도 한 문장씩 다시 들을 수 있어요.',
    get_mac="Mac용 다운로드", iphone_button="iPhone용",
    alt_mac="Mac 버전 창: 왼쪽은 날짜순 듣기 기록, 오른쪽은 회의의 한국어 자막과 일본어 원문이며 재생 중인 문장이 강조되어 있어요.",
    alt_live="듣는 중인 iPhone 버전: 한국어 번역과 일본어 원문이 한 문장씩 나타나고, 말하고 있는 문장은 마지막에 흐리게 이어지며, 아래에 경과 시간과 빨간 중지 버튼이 있어요.",
    who_h2='자막이 없는 곳이라면,<br>어디서든 <span class="mark-l">쓸모 있어요</span>',
    who_p='일본어, 영어, 중국어, 프랑스어, 스페인어…… <span class="squig">어떤 언어든</span> 내가 읽을 수 있는 언어로 바꿔 줘요.',
    how_h2='<span class="mark-y">듣는</span> 순간부터 <span class="mark-p">이해</span>까지, 세 장면',
    m1="듣는 동안", m1p="자막이 한 문장씩 나타나 대화를 따라갈 수 있어요.",
    m2="듣고 난 뒤", m2p="매번 기록이 남고, 원하는 문장부터 다시 들어요.",
    m3="AI에게 묻기", m3p="AI가 자막을 읽게 하고, 들으면서 물어보세요.",
    f1="자막이 모든 창 위에,<br>전체 화면에서도",
    f1p="YouTube, 라이브 방송, 팟캐스트, 온라인 회의. 어떤 앱에서 나오는 소리든 번역하고, 따로 연결할 필요도 없어요. 자막은 어디든 옮길 수 있는 카드예요. 화면 위쪽으로 끌면 아일랜드로 고정되고, 아래로 당기면 다시 카드가 돼요. 클릭해도 영상의 포커스를 빼앗지 않아요.",
    f1d="아일랜드는 누군가 말하면 펼쳐지고 조용해지면 닫혀요",
    alt_island="아일랜드: 화면 위쪽에 걸린 검은 알약 모양. 누군가 말하면 아래로 펼쳐져 번역과 원문을 보여 주고, 조용해지면 닫힙니다.",
    cap_island="아일랜드", cap_card="자막 카드",
    f1a="이전 문장이 흐리게 남아 대화를 놓치지 않아요", f1b="번역만 보거나 원문도 함께", f1c="메뉴 막대에서 한 번에 시작·중지",
    alt_overlay="자막 카드: 최근 번역과 원문. 지금 말하고 있는 문장이 마지막 줄이고, 들으면서 번역됩니다.",
    f2="휴대폰을 책상에 두고, 주변 사람의 말을 들어요",
    f2p="수업, 회의, 길을 물을 때도 마이크로 듣고 바로 자막을 보여 줘요. 언어 공부라면 원문을 주인공으로: 원문은 크게 위에, 번역은 작게 아래에, 일본어 한자에는 후리가나까지.",
    f2a="원문과 번역 중 무엇을 위에 둘지 선택", f2b="자막 크기를 바로 조절해 멀리서도 잘 보여요", f2c="Mac에서도 마이크로 들을 수 있어요",
    alt_study="듣는 중인 iPhone: 원문이 위에 있고 한자에 후리가나, 번역은 작게 아래에.",
    f3="매번 기록을 남기고, 한 문장씩 다시 듣기",
    f3p="자막과 녹음은 하나의 기록으로 날짜순 저장돼요. 방금 못 알아들은 문장은 탭 한 번이면 거기서부터 재생. 매일 듣는 것이 가장 좋은 교재가 됩니다.",
    f3a="어느 문장이든 탭하면 거기서부터 재생", f3b="한 문장씩 넘기거나 같은 문장 반복", f3c="0.75배속으로 천천히 이해", f3d="모든 자막과 번역 검색",
    f3e="중간에 멈췄다면 '이어서 녹음'으로 같은 기록에 이어서",
    alt_review="iPhone의 기록: 재생 중인 문장이 강조되고, 아래 컨트롤에 이전·재생·다음·속도와 '이어서 녹음'.",
    ai_h2='들으면서 물어보세요.<br>AI가 지금 하는 말을 <span class="mark-l">읽어요</span>',
    ai_p="방금 뭐라고 했지? 내가 잘못 들었나? 뭐라고 답하지? 평소 쓰는 AI 앱에서 바로 물어보세요. AI는 Instant에서 자막을 받아 오고, 아직 듣고 있는 회의도 실시간으로 읽어요.",
    tabs_label="같은 회의를 다른 AI로",
    hub="같은 회의를 Claude Code, Codex, Cursor, Gemini CLI, LM Studio 어디서든 물어볼 수 있고, 동시에 열어도 괜찮아요. 각 AI 앱이 따로 Instant에서 자막을 받아 오며, 모두 이 Mac 안에서 이루어져요.",
    u1="듣는 중에도, 실시간으로", u1p="끝날 때까지 기다릴 필요 없어요. 최신 자막은 물론 아직 인식 중인 문장도 AI가 받아 볼 수 있어요.",
    u2="들었던 것도, 모두 검색", u2p="“지난주 회의에서 견적은 누가 맡았지?” AI가 모든 듣기 기록을 검색해요.",
    u3="지금 쓰는 AI 그대로", u3p="Claude Code, Codex, Gemini CLI, Cursor, VS Code, Claude Desktop, LM Studio 등 MCP를 지원하는 앱이라면 무엇이든, 여러 개를 동시에 연결할 수 있어요.",
    setup="Claude Code의 예예요. 다른 앱 설정은 Instant의 ‘설정 › AI’에 있어 복사해서 붙여 넣기만 하면 돼요. Cursor는 버튼 한 번이면 추가돼요. 현재는 Mac 버전만 지원해요.",
    privacy="개인정보 보호", pr_h2='소리는 기기 밖으로 <span class="mark-p">나가지 않아요</span>',
    pr_p="기본으로 Apple 내장 음성 인식과 번역을 사용해, 모두 이 Mac이나 iPhone에서 처리해요. 클라우드를 쓸지는 직접 정하세요.",
    pr1="기기에서 인식과 번역", pr1p="Apple SpeechAnalyzer와 Translation을 사용하며, 계정이 필요 없어요.",
    pr2="클라우드 인식은 선택 사항", pr2p="지금은 테스트 중이라, 켜려면 코드가 필요해요. 켰을 때만 소리가 실시간으로 Soniox에 업로드되어 인식돼요.",
    pr3="Instant는 AI에 연결하지 않아요", pr3p="자막 텍스트는 내가 연결한 AI 앱만 읽을 수 있고, 소리는 넘기지 않아요. 로컬 모델을 쓰면 이 Mac 밖으로 전혀 나가지 않아요.",
    pr4="기록은 기기에 저장", pr4p="녹음과 자막은 내 기기에만 저장되고, 삭제하면 사라져요.",
    q1="어떤 언어를 지원하나요?", a1="중국어, 영어, 일본어, 한국어는 서로 번역할 수 있고, 스페인어, 프랑스어, 독일어 등 Apple 음성 인식과 번역이 지원하는 다른 언어도 고를 수 있어요. 가장 많이 다듬은 조합은 일본어 → 번체 중국어이고, 다른 언어는 문장 나누기가 아직 매끄럽지 않을 수 있어요.",
    q2="유료인가요?", a2="Instant는 무료 오픈소스(Apache 2.0)예요. 연결한 AI 앱은 각자의 방식으로 요금이 부과돼요.",
    q3="어떤 AI를 연결할 수 있나요?", a3="Claude Code, Codex, Gemini CLI, Cursor, VS Code, Claude Desktop, LM Studio 등 MCP를 지원하는 앱이라면 모두 가능하고, 여러 개를 동시에 연결할 수 있어요. ChatGPT 대화는 인터넷 서비스에만 연결할 수 있어 안 되지만, ChatGPT 앱의 Codex는 돼요. Instant에는 instant-mcp라는 작은 프로그램이 들어 있어, AI 앱이 이를 통해 듣기 기록과 지금 듣고 있는 자막을 읽어요. 읽기만 하고 바꾸지 않으며, 네트워크 포트도 열지 않아요. 설정은 Instant의 ‘설정 › AI’에서 할 수 있어요.",
    q4="왜 ‘화면 및 시스템 오디오 녹음’ 권한이 필요한가요?", a4="macOS는 Mac에서 재생되는 소리를 듣는 기능을 이 권한에 포함하고 있어요. Instant는 소리만 가져오고 화면은 녹화하지 않아요. 마이크만 쓴다면 이 권한은 필요 없어요.",
    q5="iPhone 버전은 어디서 받나요?", a5=f'iPhone 버전은 지금 TestFlight에서 공개 테스트 중이에요. iPhone에 Apple의 TestFlight 앱을 설치한 다음 <a href="https://testflight.apple.com/join/WPzYe359">이 링크</a>를 열어 참여하세요. 소스 코드로 Xcode에서 설치할 수도 있어요. 방법은 {GH_README}GitHub README</a>에 있어요.',
    q6="다른 사람의 말을 녹음해도 되나요?", a6="실시간 자막에는 녹음이 필요 없고, 녹음은 설정에서 끌 수 있어요. 대화를 녹음할 때는 먼저 상대의 동의를 받고 현지 법을 지켜 주세요.",
    dl_h2="다음에 못 알아들을 땐,<br>Instant를 여세요.",
    dl_mac="macOS 26 이상. Apple 공증을 받아 다운로드하면 바로 쓸 수 있어요.",
    dl_iphone="iOS 26 이상. 공개 테스트 중이에요. Apple의 TestFlight 앱으로 설치합니다.",
    soon="TestFlight 베타 참여", fine="무료 오픈소스.", releases="릴리스 기록", changelog="변경 기록", issues="문제 신고", policy="개인정보 처리방침(영어)",
)
KO_PAIRS = common(KO) + [
    ('<span class="bubble b1" lang="ko">안녕하세요!</span>', '<span class="bubble b1" lang="zh-Hant">你好！</span>'),
]
KO_BLOCKS = [
    *captions("日本語 → 한국어", "ja", ("그럼 오늘 중으로 부탁드려도 될까요?", JA_OLDER), ("그런데 그거 다음 주 릴리스에 맞출 수 있을 것 같아요?", JA_NOW), ("솔직히 빠듯해요. 테스트는", JA_PENDING)),
    (*BENTO, bento(dict(
        example="자막 예시",
        idol=dict(scene="아이돌 라이브 · Mac 사운드", title="덕질", desc="일본 아이돌, 해외 아티스트의 라이브 방송, 팬미팅, 예능. 공식 자막이 나오기 전에 지금 바로 알아들어요.",
                  prev=("다들 오늘도 와줘서 고마워요!", "ja", "みんな、<ruby>今日<rt>きょう</rt></ruby>も<ruby>来<rt>き</rt></ruby>てくれてありがとう！"), tr="다음 투어 때는 서울에도 갈게요!", lang="ja", orig="<ruby>次<rt>つぎ</rt></ruby>のツアーではソウルにも<ruby>行<rt>い</rt></ruby>きます！", pair="日本語 → 한국어"),
        learn=dict(scene="일드 · 한 문장씩 다시 듣기", title="언어 공부", desc="원문과 번역을 위아래로 나란히. 일본어 한자에는 후리가나도 달아 줘요. 놓친 문장은 느리게, 알아들을 때까지 반복해서.",
                   lang="ja", orig=JA_RUBY_HARD, tr="솔직히 좀 힘드네요.", pair="日本語 → 한국어", repeat="이 문장 반복"),
        study=dict(scene="강의 · iPhone 마이크", title="유학생", desc="수업, 토론, 행정 절차까지 켜 두고, 놓친 부분은 수업이 끝난 뒤 다시 들어요.",
                   tr="중간 리포트는 다음 주 금요일까지 내야 해요.", lang="en", orig="The midterm paper is due next Friday.", pair="English → 한국어"),
        travel=dict(scene="지하철 · iPhone · 오프라인", title="해외여행", desc="역 안내 방송, 가이드 투어, 점원의 말까지. iPhone을 들면 자막이 나와요.",
                    tr="다음 열차는 3분 후에 도착합니다.", lang="zh-Hant", orig="下一班車三分鐘後進站。", pair="中文 → 한국어"),
        work=dict(scene="온라인 회의 · AI에게 물어보며", title="해외 팀과의 회의", desc="Zoom, Teams, Meet 모두 번역하고, 상대가 어떤 언어로 말해도 괜찮아요. 회의 중에 AI에게 물어보세요: 상대가 동의했나요? 끝나면 할 일 목록도 뽑아 줘요.",
                  prev=("솔직히 좀 힘들어요. 테스트가 절반밖에 안 끝났어요.", "ja", JA_RUBY_PREV), tr="다음 주 월요일에 한 번 더 확인하죠.", lang="ja", orig=JA_RUBY_MONDAY, pair="日本語 → 한국어",
                  ask_label="AI에게 묻는 예시", ask_q="사토 씨가 동의했어?", ask_a="아직요. 테스트가 절반밖에 안 끝나서, 다음 주 월요일에 다시 확인하기로 했어요."),
    ))),
    (*AGENTS, agents(dict(
        terminal="터미널", editor="에디터", local="로컬 모델", ask="무엇이든 물어보세요…", now="지금은?",
        cc_earlier="사토 씨에게 어제 그 건을 묻고 있어요. 아직 상대에게 연락하지 않았고, 요즘 정신이 없다고 하네요.",
        cc_lead="다음 주 릴리스 이야기로 넘어갔어요:",
        cc_list=["<b>[0:08]</b> 릴리스를 다음 주에 맞출 수 있는지 질문.", "<b>[0:11]</b> 사토 씨는 솔직히 좀 힘들다, 테스트가 절반만 끝났다고 답함.", "<b>[0:14]</b> 다음 주 월요일에 다시 확인하기로 함.", "<b>최신 문장은 아직 인식 중:</b> “資料は今日中に…”, 자료를 오늘 안에 보낸다는 말인 것 같아요."],
        codex_q0="지금 어떤 회의를 듣고 있어?", codex_a0="주간 회의: 다음 주 릴리스 · 日本語 → 한국어 · 듣는 중",
        codex_q="이 회의의 할 일을 체크리스트로 정리해 줘", codex_a="- [ ] 사토: 오늘 안에 상대에게 연락<br>- [ ] 다음 주 월요일에 릴리스 진행 상황 재확인<br>- [ ] 자료 오늘 안에 발송",
        cursor_q0="테스트 담당은 누구야?", cursor_a0="사토 씨요. 아직 절반만 끝났다고 해요.", cursor_q="다음 주 릴리스 맞출 수 있을까?", cursor_a="위험해요: 테스트가 절반만 끝났어요. 다음 주 월요일에 다시 확인하기로 했어요.",
        gem_q0="「今日中」은 어떻게 읽어?", gem_a0="きょうじゅう: 오늘 안에.", gem_q="「バタバタしてて」는 무슨 뜻이야?", gem_a="정신없이 바쁘다는 뜻이에요. 아주 구어적인 표현으로, 사토 씨는 ‘요즘 바빠서’를 부드럽게 말하려고 썼어요.",
        lm_q0="방금 그 문장 영어로 번역해 줘", lm_a0="Could you take care of it by the end of today?", lm_q="일본어로 답장해 줘: 자료 잘 받았어요, 감사합니다", lm_a='<span lang="ja">資料、受け取りました。ありがとうございます。</span>',
    ))),
]

if __name__ == "__main__":
    build("en", "/en/", EN_PAIRS, EN_BLOCKS)
    build("ja", "/ja/", JA_PAIRS, JA_BLOCKS)
    build("ko", "/ko/", KO_PAIRS, KO_BLOCKS)
