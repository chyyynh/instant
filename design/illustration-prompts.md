# Website illustrations: prompts

Sticker illustrations for instantcaptions.app. Make them with an image model (Midjourney, ChatGPT, Recraft…), cut them out, and drop the PNGs in `site/public/images/stickers/`. The page gives every sticker its own white die-cut edge and shadow, so the images need none.

## For every image

- Transparent background, PNG, about 1024 × 1024, the subject filling most of the frame.
- **No white outline, no drop shadow** (the page adds them), no text or letters anywhere.
- Same character in all of them: give the model the first good result as a reference image.

Style block, pasted at the end of every prompt:

> flat vector sticker illustration, thick rounded dark outlines (#1c1a22), flat fills with one soft shade, limited palette of sunny yellow #ffd84d, bubblegum pink #ff9ccf, lime #b8f26b, sky blue #7cc8ff, lavender #b9a2ff and coral red #ff4b3e, friendly cartoon proportions with a slightly large head, simple dot eyes and a small smile, playful and warm, isolated subject, transparent background, no text

## The character

A young person of no particular nationality, short messy dark hair, oversized lavender hoodie, big coral-red over-ear headphones. Gender-neutral. The same person in every image.

## The images

| File | Where on the page | Prompt (then the style block) |
|---|---|---|
| `hero.png` | Hero, beside the headline (replaces 🎧) | The character wearing big headphones, eyes wide with delight, as colorful speech bubbles float out of the headphones and turn into neat subtitle lines in front of them |
| `idol.png` | 追星 card (replaces 🎤) | The character in a crowd at a concert, holding up a glowing pink light stick and a phone showing a livestream, starry-eyed |
| `learn.png` | 學語言 card (replaces 📚) | The character at a desk with an open notebook and a pencil, a small speech bubble above with a turtle in it to mean slowing down, focused and happy |
| `study.png` | 留學生 card (replaces 🎓) | The character in a lecture hall seat with a phone standing on the desk, raising a hand, a tiny graduation cap tilted on their head |
| `travel.png` | 出國玩 card (replaces ✈️) | The character with a rolling suitcase on a train platform, looking up at a departure board while holding a phone, curious |
| `work.png` | 開會 card (replaces 💼) | The character on a video call on a laptop, a small speech bubble with a check mark beside them, relaxed and confident |
| `cheer.png` | Download section (replaces 🎉) | The character jumping with both arms up, headphones on, confetti and small speech bubbles bursting around them |

## Small extras (optional)

- `bubble-stack.png`: a stack of three cartoon speech bubbles in yellow, pink and lime, tilted.
- `ear.png`: a cute cartoon ear with sound waves going in and a subtitle line coming out.

When they're ready, tell Claude which files are in `site/public/images/stickers/`; each replaces its emoji at the same spot.
