"use strict";
const find = id => document.getElementById(id), calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
const figures = [...document.querySelectorAll("[data-figure]")].map(canvas => new Figure(canvas, { calm }));

// The first screen: the X, which becomes the things the app does and is the X again
// between two of them, until somebody picks one from the names below it.
const stage = find("stage"), forms = [...document.querySelectorAll(".forms button")], STAY = { letter: 1.1, picture: 3.6 };
let hero = null, chosen = false, stood = 0, tour = 0, wanted = 0, fresh = true;
/// Where the X, a window and an iPhone stand, in points of the stage: between
/// the bar and the names below, as large as there is room.
function places() {
  const w = stage.clientWidth, top = 88, room = document.querySelector(".forms").offsetTop - 22 - top, middle = top + room / 2;
  const wide = Math.min(room * 1660 / 960, w - 28), tall = wide * 960 / 1660, phone = room * 780 / 1644;
  return { window: [(w - wide) / 2, middle - tall / 2, wide, tall], letter: [w / 2, middle, Math.min(room * .42, w * .38)], phone: [(w - phone) / 2, top, phone, room] };
}
/// The form a name stands for. Its picture is loaded when it is first needed.
const kept = new Map();
function form(i) {
  const src = forms[i].dataset.picture;
  if (!src) return Promise.resolve(Hero.X);
  if (!kept.has(i)) kept.set(i, (async () => {
    const picture = new Image(); picture.src = src; await picture.decode();
    return hero.form(forms[i].dataset.of === "phone" ? 2 : 0, picture);
  })());
  return kept.get(i);
}
async function become(i, byHand) {
  chosen ||= byHand; wanted = i; stood = 0;
  forms.forEach((b, n) => b.setAttribute("aria-pressed", n === i));
  const to = await form(i).catch(() => null);
  // Another may have been picked while the picture came.
  if (to && wanted === i && (to !== hero.to || i === 0)) { hero.go(to, calm); fresh = true; wake(); }
}
/// What comes when nobody picks: the X, one of the others, the X, the next.
function goOn(step) {
  if (!hero.stands) return;
  stood += step;
  if (chosen && wanted !== 0) return;
  if (stood < (wanted === 0 ? STAY.letter : STAY.picture)) return;
  if (chosen || wanted !== 0) return void become(0, false);
  tour = tour % (forms.length - 1) + 1; become(tour, false);
}
function raise() {
  hero = new Hero(find("morph"), places);
  if (calm) hero.go(Hero.X, true);
  document.querySelector(".forms").classList.add("live");
  forms.forEach((b, i) => b.addEventListener("click", () => become(i, true)));
  const top = find("top");
  if (!calm) top.addEventListener("pointermove", e => { if (e.pointerType !== "touch") { const r = stage.getBoundingClientRect(); hero.finger = [e.clientX - r.left, e.clientY - r.top, 1]; } });
  top.addEventListener("pointerleave", () => { hero.finger[2] = 0; });
  watch.observe(stage); wake();
  if (!calm) form(1).catch(() => {});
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
    if (!calm) goOn(step);
    // With less motion it is a picture, drawn when it becomes another.
    if (!calm || fresh) hero.draw(now, calm ? 0 : step);
    fresh = false;
  }
  if (air.visible) carry(calm ? 0 : step);
  for (const f of figures) if (f.visible) f.frame(step);
  if (!calm && ((hero && stageSeen) || figures.some(f => f.visible))) wake();
}
addEventListener("resize", () => { hero?.resize(); fresh = true; figures.forEach(f => f.fit()); wake(); });
// Without a graphics card there is a picture of the window.
try { raise(); } catch { hero = null; stage.classList.add("plain"); }
