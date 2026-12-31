"use strict";
const find = id => document.getElementById(id), calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
const figures = [...document.querySelectorAll("[data-figure]")].map(canvas => new Figure(canvas, { calm }));

// The first screen. It shows by itself what happens to a shell when its window
// is closed, until somebody takes over: with the red button, or with the names below.
const stage = find("stage"), forms = [...document.querySelectorAll(".forms button")], shut = find("close"), STAY = [4.2, 5.4, 4.6];
let hero = null, chosen = false, fresh = true, next = STAY[0], began = 0;
/// Where the window, the X and the iPhone stand, in points of the stage: between
/// the bar and the names below, as large as there is room.
function places() {
  const w = stage.clientWidth, top = 88, room = document.querySelector(".forms").offsetTop - 22 - top, middle = top + room / 2;
  const wide = Math.min(room * 1660 / 960, w - 28), tall = wide * 960 / 1660, phone = room * 780 / 1644;
  return { window: [(w - wide) / 2, middle - tall / 2, wide, tall], letter: [w / 2, middle, Math.min(room * .45, w * .4)], phone: [(w - phone) / 2, top, phone, room] };
}
function become(form, byHand) {
  if (!hero || form === hero.to) return;
  const now = performance.now() / 1000;
  chosen ||= byHand; next = now + 2 + STAY[form];
  hero.go(form, now, calm); shut.hidden = form !== 0;
  forms.forEach((b, i) => b.setAttribute("aria-pressed", i === form));
  fresh = true; wake();
}
function settle() {
  const [x, y, wide] = places().window, still = find("still").style;
  still.left = `${x}px`; still.top = `${y}px`; still.width = `${wide}px`; still.height = "auto"; still.translate = "none";
  hero?.resize(); fresh = true;
  shut.style.left = `${x + wide * RED[0]}px`; shut.style.top = `${y + wide * RED[1]}px`;
}
// Where the red button is in the picture, as shares of its width.
const RED = [.0151, .0151];
async function raise() {
  settle();
  const picture = async src => { const i = new Image(); i.src = src; await i.decode(); return i; };
  const pictures = await Promise.all([find("still").currentSrc || find("still").src, "assets/blocks/phone-ask.avif"].map(picture));
  hero = new Hero(find("morph"), pictures, places);
  settle(); began = performance.now() / 1000; next = began + STAY[0];
  hero.go(0, began, true); hero.draw(began, 0);
  stage.classList.add("live"); document.querySelector(".forms").classList.add("live"); shut.hidden = false;
  shut.addEventListener("click", () => become(1, true));
  forms.forEach((b, i) => b.addEventListener("click", () => become(i, true)));
  const top = find("top");
  if (!calm) top.addEventListener("pointermove", e => { if (e.pointerType !== "touch") { const r = stage.getBoundingClientRect(); hero.finger = [e.clientX - r.left, e.clientY - r.top, 1]; } });
  top.addEventListener("pointerleave", () => { hero.finger[2] = 0; });
  watch.observe(stage); wake();
  if (calm) setInterval(wake, 1000);
}

// What holds on to the server.
const holds = [...document.querySelectorAll(".holds button")], rack = figures.find(f => f.canvas.id === "rack");
holds.forEach(b => b.addEventListener("click", () => {
  b.setAttribute("aria-pressed", b.getAttribute("aria-pressed") !== "true");
  rack.wanted = holds.map(h => h.getAttribute("aria-pressed") === "true" ? 1 : 0);
  wake();
}));

// More than one thing in one place. Without this file all of them stand below each other.
for (const room of document.querySelectorAll("[data-tabs]")) {
  const buttons = [...room.querySelectorAll("[role=tab]")];
  const show = button => buttons.forEach(b => { const on = b === button; b.setAttribute("aria-selected", on); b.tabIndex = on ? 0 : -1; find(b.getAttribute("aria-controls")).hidden = !on; });
  buttons.forEach((button, i) => {
    button.addEventListener("click", () => show(button));
    button.addEventListener("keydown", event => {
      const to = { ArrowRight: i + 1, ArrowLeft: i - 1, Home: 0, End: buttons.length - 1 }[event.key];
      if (to === undefined) return;
      event.preventDefault();
      const other = buttons[(to + buttons.length) % buttons.length];
      other.focus(); show(other);
    });
  });
  show(buttons[0]);
}

// The pile of what it is built on. Which plate is out follows from how high the
// pointer is, not from what lies under it: the plates move away from below it.
const stack = find("stack"), plates = [...stack.children].reverse(), rows = [...document.querySelectorAll(".base dl div")];
function takeOut(plate) {
  stack.classList.toggle("open", plate !== null);
  const at = plates.indexOf(plate);
  stack.style.setProperty("--down", Math.max(0, at));
  plates.forEach((p, i) => { p.classList.toggle("up", p === plate && i > 0); p.style.setProperty("--from", at < 0 ? 0 : Math.abs(i - at)); });
  rows.forEach(r => r.classList.toggle("up", at > 0 && r.dataset.of === plate.dataset.of));
}
function reach(event) {
  const box = stack.getBoundingClientRect(), share = (event.clientY - box.top) / box.height;
  // The one at the top is seen whole, of the others only their front.
  takeOut(plates[Math.max(0, Math.min(plates.length - 1, Math.floor((share - .36) / .105) + 1))]);
}
for (const name of ["pointermove", "pointerdown"]) stack.addEventListener(name, reach);
stack.addEventListener("pointerleave", event => { if (event.pointerType === "mouse") takeOut(null); });
for (const row of rows) {
  const plate = stack.querySelector(`[data-of=${row.dataset.of}]`);
  for (const [name, on] of [["pointerenter", true], ["pointerleave", false], ["focusin", true], ["focusout", false]]) row.addEventListener(name, () => takeOut(on ? plate : null));
}

find("copy").addEventListener("click", async event => {
  const button = event.currentTarget;
  try { await navigator.clipboard.writeText(find("commands").textContent); button.textContent = "Copied"; }
  catch { getSelection().selectAllChildren(find("commands")); button.textContent = "Selected. Press ⌘C"; }
  setTimeout(() => { button.textContent = "Copy commands"; }, 1800);
});

// The transfer to try. It does what the app's list does: paused, it stays as it
// is and goes on from there; stopped, nothing of it stays.
const CARGO = [["product-photos.zip", 13], ["checkout.fig", 9.4], ["release-notes.pdf", 6.2]];
const air = figures.find(f => f.canvas.id === "air"), way = { file: 0, state: "runs", rest: 0 };
air.sent = calm ? 0.4 : 0;
function carry(step) {
  const size = CARGO[way.file][1], rate = 1.42 + 0.16 * Math.sin(air.time * 1.7), said = () => `${(air.sent * size).toFixed(1)} of ${size.toFixed(1)} MB`;
  if (way.state === "runs") {
    air.sent = Math.min(1, air.sent + step * rate / size);
    if (air.sent === 1) { way.state = "done"; way.rest = 3; }
  } else if (way.state === "stopped") air.gone = Math.min(1, (air.gone ?? 0) + step * 2.4);
  if ((way.state === "done" || way.state === "stopped") && (way.rest -= step) <= 0) after();
  air.still = way.state === "paused";
  const left = Math.ceil((1 - air.sent) * size / 1.42);
  find("way-says").textContent = { runs: `${said()} · ${rate.toFixed(1)} MB/s · ${left} s left`, paused: `${said()} · Paused`, done: `${size.toFixed(1)} MB · Received`, stopped: "Stopped" }[way.state];
  find("way-bar").value = way.state === "stopped" ? 0 : air.sent;
  find("way-pause").textContent = way.state === "paused" ? "Resume" : "Pause";
  find("way-pause").disabled = find("way-stop").disabled = way.state === "done" || way.state === "stopped";
}
function after() {
  way.file = (way.file + 1) % CARGO.length; way.state = "runs"; air.sent = air.gone = 0;
  find("way-name").textContent = CARGO[way.file][0];
}
find("way-pause").addEventListener("click", () => { way.state = way.state === "paused" ? "runs" : "paused"; carry(0); });
find("way-stop").addEventListener("click", () => { way.state = "stopped"; way.rest = 2; carry(0); });

// One clock for everything drawn. It rests while nothing of it is in view, and
// the browser stops it in a hidden tab.
let before = 0, awake = false, stageSeen = true;
const watch = new IntersectionObserver(entries => {
  for (const { target, isIntersecting } of entries) if (target === stage) stageSeen = isIntersecting; else figures.find(f => f.canvas === target).visible = isIntersecting;
  wake();
});
figures.forEach(f => watch.observe(f.canvas));
function wake() { if (!awake) { awake = true; requestAnimationFrame(tick); } }
function tick(ms) {
  const now = ms / 1000, step = Math.min(1 / 15, Math.max(0, now - before));
  before = now; awake = false;
  if (hero && stageSeen) {
    if (!calm && !chosen && now > next) become((hero.to + 1) % 3, false);
    // With less motion it is a picture, drawn when it becomes another.
    if (!calm || fresh) hero.draw(now, calm ? 0 : step);
    fresh = false;
    const seconds = Math.floor(now - began), said = `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
    if (find("clock").textContent !== said) find("clock").textContent = said;
  }
  if (air.visible) carry(calm ? 0 : step);
  for (const f of figures) if (f.visible) f.frame(step);
  if (!calm && ((hero && stageSeen) || figures.some(f => f.visible))) wake();
}
addEventListener("resize", () => { settle(); figures.forEach(f => f.fit()); wake(); });
// Without a graphics card the picture of the window stays.
raise().catch(() => {});
