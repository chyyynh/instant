// The AI section: a different AI app's window every few seconds; its tabs switch by hand.
{
  const tabs = document.querySelector(".agent-tabs");
  const buttons = [...tabs.querySelectorAll("button")];
  const panels = buttons.map((b) => document.getElementById(b.getAttribute("aria-controls")));
  const dwell = 6000;
  let current = 0, timer = null, paused = false;
  const still = matchMedia("(prefers-reduced-motion: reduce)");
  const show = (i) => {
    current = (i + buttons.length) % buttons.length;
    buttons.forEach((b, k) => b.setAttribute("aria-selected", String(k === current)));
    panels.forEach((p, k) => (p.hidden = k !== current));
    schedule();
  };
  const schedule = () => {
    clearTimeout(timer);
    if (!still.matches && !paused && visible) timer = setTimeout(() => show(current + 1), dwell);
  };
  let visible = false;
  new IntersectionObserver(([e]) => { visible = e.isIntersecting; schedule(); }).observe(tabs.previousElementSibling);
  const pause = (on) => { paused = on; tabs.style.setProperty("--play", on ? "paused" : "running"); schedule(); };
  for (const el of [tabs, tabs.previousElementSibling]) {
    el.addEventListener("pointerenter", () => pause(true));
    el.addEventListener("pointerleave", () => pause(false));
  }
  tabs.addEventListener("focusin", () => pause(true));
  tabs.addEventListener("focusout", () => pause(false));
  buttons.forEach((b, i) => b.addEventListener("click", () => show(i)));
  tabs.addEventListener("keydown", (e) => {
    const step = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
    if (step) { show(current + step); buttons[current].focus(); }
  });
  tabs.style.setProperty("--dwell", dwell + "ms");
  if (still.matches) tabs.style.setProperty("--play", "paused");
  tabs.hidden = false;
}
// The hero's caption: the next language every few seconds; still with reduced motion.
{
  const items = [...document.querySelectorAll(".heard li")];
  let i = 0;
  if (!matchMedia("(prefers-reduced-motion: reduce)").matches) {
    setInterval(() => {
      if (document.hidden) return;
      items[i].hidden = true;
      i = (i + 1) % items.length;
      items[i].hidden = false;
    }, 3600);
  }
}

// The language menu closes on a click elsewhere or Escape.
{
  const menu = document.querySelector(".langs");
  if (menu) {
    document.addEventListener("click", (e) => { if (!menu.contains(e.target)) menu.open = false; });
    document.addEventListener("keydown", (e) => { if (e.key === "Escape" && menu.open) { menu.open = false; menu.querySelector("summary").focus(); } });
  }
}
