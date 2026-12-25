"use strict";
const find = id => document.getElementById(id), { Swarm, clamp, sphere, ease, drawDisc } = Dots;
const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;

// The wordmark's X. On the way down the page it flies into the bar's corner,
// where a smaller one, drawn for that size, takes over.
const logo = document.querySelector(".logo"), letters = logo.querySelector("img"), letterCanvas = find("letter"), cornerCanvas = find("corner");
// Where the X stands in the artwork, as shares of its width and height.
const X = { x: 0.8461, y: 0.4989, height: 0.9284 };
const letter = new Swarm(letterCanvas, 100, { isLetter: calm, calm });
const corner = new Swarm(cornerCanvas, 38, { calm, room: 46 / 38 });
let place = { size: 0, x: 0, y: 0, left: 0, top: 0 };

function measure() {
  const box = logo.getBoundingClientRect(), slot = cornerCanvas.getBoundingClientRect(), side = box.height * X.height / 0.89, size = side * letter.room;
  if (Math.abs(side - letter.side) > 0.5) letter.resize(side);
  place = { size, x: box.width * X.x - size / 2, y: box.height * X.y - size / 2,
            left: slot.left + slot.width / 2 - (box.left + box.width * X.x), top: slot.top + slot.height / 2 - (box.top + scrollY + box.height * X.y),
            far: box.top + scrollY + box.height * 0.9 };
}
let shownAt = 1;
// In the corner it goes from dots to glass and back, while nobody touches it.
const glass = find("glass"), DOTS = 4, GLASS = 6;
let isGlass = false, dwelt = 0, glassAge = 0;
find("corner").parentElement.addEventListener("pointerenter", () => { isGlass = false; dwelt = 0; });
function melt(step) {
  dwelt += step; glassAge = isGlass ? glassAge + step : glassAge;
  if (shownAt > 0) { isGlass = false; dwelt = 0; }
  else if (dwelt > (isGlass ? GLASS : DOTS)) { isGlass = !isGlass; dwelt = 0; if (isGlass) glassAge = 0; }
  const before = corner.melt, target = isGlass ? 1 : 0;
  if (before === 0 && target === 0) return;
  corner.melt = clamp(before + Math.sign(target - before) * step / (shownAt > 0 ? 0.12 : 0.9));
  glass.style.setProperty("--glass", corner.melt);
  glass.style.setProperty("--lit", ease(clamp((glassAge - 0.5) / 0.8)));
  glass.style.setProperty("--gone", ease(clamp((glassAge - 3.2) / 1.6)));
}
function fly() {
  const p = clamp(scrollY / place.far), e = p * p * (3 - 2 * p), k = 1 + (corner.side / letter.side - 1) * e;
  letterCanvas.style.transform = `translate(${place.x + place.left * e}px, ${place.y + (place.top + scrollY) * e}px) scale(${k})`;
  letters.style.opacity = clamp(1 - p * 2.4);
  shownAt = clamp((1 - p) / 0.12);
  letterCanvas.style.opacity = shownAt;
  cornerCanvas.style.opacity = glass.style.opacity = 1 - shownAt;
  cornerCanvas.parentElement.style.setProperty("--shown", 1 - shownAt);
}
addEventListener("pointermove", event => {
  if (event.pointerType === "touch") return;
  const box = letterCanvas.getBoundingClientRect(), unit = box.width / letter.room / 2 * 0.96;
  const x = (event.clientX - box.left - box.width / 2) / unit, y = (event.clientY - box.top - box.height / 2) / unit;
  letter.finger = Math.hypot(x, y) < 1.6 ? { x, y } : null;
}, { passive: true });
document.documentElement.addEventListener("pointerleave", () => { letter.finger = null; });
if (!calm) setTimeout(() => letter.become(true), 900);

// The window that can be closed. Its build goes by the clock, so it is as far
// as it should be whether or not anything has drawn it.
const stage = document.querySelector(".stage"), demo = find("demo"), kept = find("kept"), log = find("log"), count = find("count"), note = find("note");
const ball = new Swarm(find("sphere"), 120, { isLetter: false, calm, room: 1.25 });
const alive = new Swarm(find("alive"), 26, { isLetter: false, calm, room: 1.1 }), ended = new Swarm(find("ended"), 26, { isLetter: false, calm: true, room: 1.1 });

// What the window turns into when it closes: dots that gather into the sphere.
// Where each one is follows from `gone` alone, so it can turn back midway.
const dust = find("dust"), COLUMNS = 40, ROWS = 21, PAD = 40;
let gone = 0, dustSize = [0, 0];
function sizeDust() {
  const scale = Math.min(2, devicePixelRatio || 1);
  dustSize = [stage.clientWidth, stage.clientHeight];
  dust.width = (dustSize[0] + 2 * PAD) * scale; dust.height = (dustSize[1] + 2 * PAD) * scale;
  dust.style.width = dustSize[0] + 2 * PAD + "px"; dust.style.height = dustSize[1] + 2 * PAD + "px";
}
function scatter(step) {
  const target = closed ? 1 : 0;
  if (gone === target) return;
  gone = target ? Math.min(1, gone + step / 0.85) : Math.max(0, gone - step / 0.7);
  const g = dust.getContext("2d"), scale = dust.width / (dustSize[0] + 2 * PAD), [w, h] = dustSize;
  g.setTransform(scale, 0, 0, scale, dust.width / 2, dust.height / 2);
  g.clearRect(-w, -h, 2 * w, 2 * h);
  if (gone === target) return;
  const centre = find("sphere").offsetTop + 75 - h / 2, places = sphere(ball.turn);
  for (let row = 0; row < ROWS; row++) for (let column = 0; column < COLUMNS; column++) {
    const i = row * COLUMNS + column, noise = i * 0.618034 % 1, x = (column / (COLUMNS - 1) - 0.5) * (w - 24), y = (row / (ROWS - 1) - 0.5) * (h - 24);
    // The corner with the button goes first.
    const wait = 0.34 * Math.hypot(column / COLUMNS, row / ROWS) / 1.42 + 0.12 * noise, q = clamp((gone - wait) / 0.54), e = ease(q), to = places[i % places.length];
    const angle = (1 - e) * e * 2.2, tx = to.x * 55, ty = centre - to.y * 55, dx = x - tx, dy = y - ty, c = Math.cos(angle), s = Math.sin(angle);
    const isText = row > 1 && column < 6 + (row * 7 % 11), light = (isText ? 0.85 : 0.28) * Math.min(1, gone * 9) * (1 - 0.75 * Math.max(0, q - 0.8) / 0.2);
    drawDisc(g, tx + (dx * c - dy * s) * (1 - e), ty + (dx * s + dy * c) * (1 - e), 1.5 + 1.1 * e * to.near + (isText ? 0.4 : 0), light * (gone > 0.92 ? (1 - gone) / 0.08 : 1));
  }
}
const FILES = 240, EVERY = 420, begun = performance.now();
const NAMES = ["main", "router", "session", "store", "socket", "parser", "tokens", "cache", "query", "index", "render", "layout", "events", "queue", "worker", "config"];
const built = () => Math.min(FILES, 6 + Math.floor((performance.now() - begun) / EVERY));
let closed = false, drawn = -1, closedAt = 0;
function build() {
  const n = built();
  if (n === drawn) return;
  drawn = n;
  if (closed) {
    count.textContent = n < FILES ? `${n} of ${FILES} files, ${n - closedAt} since you closed it` : `All ${FILES} files are built`;
    if (n === FILES) { find("kept-title").textContent = "No window, and the build is done"; ball.become(true); }
    return;
  }
  const lines = [`<em>~/app ❯</em> make`];
  for (let i = 1; i <= n; i++) lines.push(`<em>[${String(i).padStart(3)}/${FILES}]</em> cc src/${NAMES[i * 7 % 16]}_${String(i).padStart(3, "0")}.c`);
  if (n === FILES) lines.push("app is built", "<em>~/app ❯</em> ▏");
  log.classList.toggle("short", lines.length < 12);
  log.innerHTML = lines.slice(-18).map(line => `<p>${line}</p>`).join("");
}
function setClosed(value) {
  closed = value; drawn = -1;
  if (closed) closedAt = built();
  const since = built() - closedAt;
  stage.classList.toggle("closed", closed);
  demo.inert = closed; kept.inert = !closed;
  note.textContent = closed ? "The window is gone. The build isn’t." : `Back where it is now, ${since} ${since === 1 ? "file" : "files"} further on.`;
  build();
  find(closed ? "open" : "close").focus({ preventScroll: true });
}
find("close").addEventListener("click", () => setClosed(true));
find("open").addEventListener("click", () => setClosed(false));
build();

// The story. It plays while it is on the screen, unless it was paused; its
// chapters fill as it goes and lead to their part of it.
const story = find("story"), screenBox = find("screen"), storyPlay = find("story-play"), chapters = [...document.querySelectorAll(".chapters button")];
let tells = !calm, storySeen = false;
function tell() {
  if (tells && storySeen) story.play().catch(() => { tells = false; tell(); }); else story.pause();
  storyPlay.textContent = tells ? "Pause" : "Play";
  screenBox.classList.toggle("still", !tells);
}
function follow() {
  const t = story.currentTime;
  for (const b of chapters) {
    const from = +b.dataset.from, to = +b.dataset.to;
    b.style.setProperty("--at", clamp((t - from) / (to - from)));
    if (t >= from && t < to) b.setAttribute("aria-current", "true"); else b.removeAttribute("aria-current");
  }
  if (!story.paused) requestAnimationFrame(follow);
}
story.addEventListener("play", follow);
story.addEventListener("seeked", follow);
storyPlay.addEventListener("click", () => { tells = !tells; tell(); });
chapters.forEach(b => b.addEventListener("click", () => {
  const go = () => { story.currentTime = +b.dataset.from + 0.05; };
  if (story.readyState) go(); else { story.addEventListener("loadedmetadata", go, { once: true }); story.load(); }
  tells = true; storySeen = true; tell();
  screenBox.scrollIntoView({ block: "nearest", behavior: calm ? "auto" : "smooth" });
}));
// An iPhone shows only the video itself in full.
const fill = v => { if (v.requestFullscreen) v.requestFullscreen().catch(() => {}); else v.webkitEnterFullscreen?.(); };
find("story-full").addEventListener("click", () => fill(story));
find("film-full").addEventListener("click", () => fill(find("video")));
// A narrow screen gets the upright film, at the same moment if it is turned.
const narrow = matchMedia("(max-width: 760px)"), wide = { src: story.getAttribute("src"), poster: story.getAttribute("poster") };
function shape() {
  const tall = story.dataset.tall, to = narrow.matches ? { src: tall + ".mp4", poster: tall + ".jpg" } : wide, at = story.currentTime;
  if (story.getAttribute("src") === to.src || document.fullscreenElement === story) return;
  story.poster = to.poster; story.src = to.src;
  if (at > 0) story.addEventListener("loadedmetadata", () => { story.currentTime = at; tell(); }, { once: true });
}
narrow.addEventListener("change", shape); shape();
new IntersectionObserver(([entry]) => { storySeen = entry.isIntersecting; tell(); }, { threshold: 0.35 }).observe(screenBox);

// What floats over a bright room turns dark, each for what is behind it.
const floats = [document.querySelector(".home"), document.querySelector(".bar nav")], bright = [...document.querySelectorAll(".paper, .metal")];
function dress() {
  const rooms = bright.map(room => room.getBoundingClientRect());
  for (const f of floats) {
    const box = f.getBoundingClientRect(), x = box.left + box.width / 2, y = box.top + box.height / 2;
    f.classList.toggle("on-paper", rooms.some(r => r.top < y && r.bottom > y && r.left < x && r.right > x));
  }
}
addEventListener("scroll", dress, { passive: true });
addEventListener("resize", dress);
dress();

// What holds on to the server.
const holds = [...document.querySelectorAll("#map button")];
holds.forEach(b => b.addEventListener("click", () => {
  b.setAttribute("aria-pressed", b.getAttribute("aria-pressed") !== "true");
  const n = holds.filter(h => h.getAttribute("aria-pressed") === "true").length;
  find("map-note").textContent = n === holds.length ? "Tap one to disconnect it." : n ? `${n} connected. All 3 shells are running.` : "Nobody is connected. All 3 shells are still running.";
}));

// The films of the window.
const FILMS = {
  panes: ["Tabs sit along the top or in a sidebar. A window is a session with a name, and reopens with its tabs and splits.", "0%"],
  palette: ["⌘K finds commands, sessions, agents, hosts, and your shell and clipboard history in one field.", "50%"],
  agent: ["A pane says when Claude Code, Codex or opencode is working and when it needs you, even in a session with no window.", "100%"],
  overview: ["Every tab at a glance, as it looks right now. Pick one and it opens out of the grid.", "50%"],
  remote: ["A session’s shells can run on another Mac or a Linux machine. Every tab and split of the window runs there.", "0%"],
};
const film = find("reel"), video = find("video"), pause = find("pause"), picks = [...document.querySelectorAll(".picks button")];
let wanted = !calm, visible = false;
function play() {
  if (wanted && visible) video.play().catch(() => {}); else video.pause();
  pause.textContent = wanted ? "Pause" : "Play";
}
function pick(button) {
  const name = button.dataset.film;
  picks.forEach(b => { const on = b === button; b.setAttribute("aria-selected", on); b.tabIndex = on ? 0 : -1; });
  button.scrollIntoView({ block: "nearest", inline: "center", behavior: calm ? "auto" : "smooth" });
  film.setAttribute("aria-labelledby", button.id);
  film.classList.add("changing");
  setTimeout(() => {
    if (button.getAttribute("aria-selected") !== "true") return;
    video.poster = `assets/film/${name}.jpg`; video.src = `assets/film/${name}.mp4`;
    video.style.setProperty("--at", FILMS[name][1]);
    find("caption").textContent = FILMS[name][0];
    film.classList.remove("changing");
    play();
  }, calm ? 0 : 200);
}
picks.forEach((button, i) => {
  button.addEventListener("click", () => pick(button));
  button.addEventListener("keydown", event => {
    const to = { ArrowRight: i + 1, ArrowLeft: i - 1, Home: 0, End: picks.length - 1 }[event.key];
    if (to === undefined) return;
    event.preventDefault();
    const next = picks[(to + picks.length) % picks.length];
    next.focus(); pick(next);
  });
});
pause.addEventListener("click", () => { wanted = !wanted; play(); });
new IntersectionObserver(([entry]) => { visible = entry.isIntersecting; play(); }, { threshold: 0.25 }).observe(film);

find("copy").addEventListener("click", async event => {
  const button = event.currentTarget;
  try { await navigator.clipboard.writeText(find("commands").textContent); button.textContent = "Copied"; }
  catch { getSelection().selectAllChildren(find("commands")); button.textContent = "Selected. Press ⌘C"; }
  setTimeout(() => { button.textContent = "Copy commands"; }, 1800);
});

// One clock for everything drawn; the browser stops it in a hidden tab.
let stageVisible = false, before = 0;
const seen = new Set(), watch = new IntersectionObserver(entries => {
  for (const entry of entries) if (entry.isIntersecting) seen.add(entry.target); else seen.delete(entry.target);
  stageVisible = seen.size > 0;
});
watch.observe(stage); watch.observe(document.querySelector(".ends"));
function tick(ms) {
  const now = ms / 1000;
  if (shownAt > 0) letter.frame(now);
  const step = clamp(now - before, 0, 1 / 15);
  before = now;
  if (!calm) melt(step);
  if (shownAt < 1) corner.frame(now);
  if (stageVisible) {
    build(); scatter(calm ? 1 : step);
    if (closed || gone > 0) ball.frame(now);
    alive.frame(now);
  }
  if (!calm) requestAnimationFrame(tick);
}
addEventListener("scroll", () => { fly(); if (calm) requestAnimationFrame(tick); }, { passive: true });
addEventListener("resize", () => { measure(); sizeDust(); fly(); if (calm) requestAnimationFrame(tick); });
measure(); sizeDust(); fly(); ended.frame(0); requestAnimationFrame(tick);
if (calm) setInterval(() => requestAnimationFrame(tick), 1000);
