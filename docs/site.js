"use strict";
const find = id => document.getElementById(id), calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
const figures = [...document.querySelectorAll("[data-figure]")].map(canvas => new Figure(canvas, { calm }));

// The first screen.
const stage = find("stage"); let hero = null, fresh = true;
/// The X stands between the bar and the words, as large as there is room.
function places() {
  const w = stage.clientWidth, top = 84, room = document.querySelector(".say").offsetTop - 6 - top;
  return { letter: [w / 2, top + room / 2, Math.min(room * .345, w * .3)], room };
}
function raise() {
  hero = new Hero(find("morph"), places);
  if (calm) hero.stand();
  else {
    const top = find("top");
    top.addEventListener("pointermove", e => { if (e.pointerType !== "touch") { const r = stage.getBoundingClientRect(); hero.finger = [e.clientX - r.left, e.clientY - r.top, 1]; } });
    top.addEventListener("pointerleave", () => { hero.finger[2] = 0; });
    stage.addEventListener("click", () => { hero.part(); wake(); });
  }
  watch.observe(stage); wake();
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

// What it is built on. A plate comes out as the pointer is on it or on its line in
// the list. Made when the page comes near to it, as that takes a moment.
const bed = find("stack"), rows = [...document.querySelectorAll(".base dl div")]; let stack = null;
new IntersectionObserver((seen, self) => {
  if (!seen.some(e => e.isIntersecting)) return;
  self.disconnect();
  try { stack = new Stack(bed, { calm, chosen: name => rows.forEach(r => r.classList.toggle("up", r.dataset.of === name)) }); }
  catch { return bed.classList.add("plain"); }
  stack.load("assets/logos").catch(() => {});
}, { rootMargin: "900px 0px" }).observe(bed);
bed.addEventListener("pointermove", e => { if (e.pointerType !== "touch") stack?.take(stack.find(e.offsetX, e.offsetY)); });
bed.addEventListener("click", e => stack?.take(stack.find(e.offsetX, e.offsetY)));
bed.addEventListener("pointerleave", e => { if (e.pointerType !== "touch") stack?.take(null); });
// Where nothing can hover they come out one after another, from the top down, as the
// page is scrolled. One that was tapped stays out until it is the next one's turn.
const hoverless = matchMedia("(hover: none)"); let turn = null;
function follow() {
  if (!stack || !hoverless.matches) return;
  const r = bed.getBoundingClientRect(), way = (.68 - (r.top + r.height / 2) / innerHeight) / .44;
  const now = rows[Math.floor(way * rows.length)]?.dataset.of ?? null;
  if (now !== turn) stack.take(turn = now);
}
addEventListener("scroll", follow, { passive: true });
find("base").addEventListener("pointermove", e => {
  // Nothing answers on the plate on top, its light neither.
  if (!stack || e.pointerType !== "mouse" || e.target === bed && stack.seenAt(e.offsetX, e.offsetY, stack.one) === "x") return;
  const r = bed.getBoundingClientRect(); stack.light((e.clientX - r.left) / r.width * 2 - 1, (e.clientY - r.top) / r.height * 2 - 1);
});
find("base").addEventListener("pointerleave", () => stack?.light(0, 0));
for (const row of rows) for (const [name, on] of [["pointerenter", true], ["pointerleave", false], ["focusin", true], ["focusout", false]]) row.addEventListener(name, e => { if (e.pointerType !== "touch") stack?.take(on ? row.dataset.of : null); });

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
    // With less motion it is a picture, drawn when its size changes.
    if (!calm || fresh) hero.draw(now, calm ? 0 : step);
    fresh = false;
  }
  if (air.visible) carry(calm ? 0 : step);
  for (const f of figures) if (f.visible) f.frame(step);
  if (!calm && ((hero && stageSeen) || figures.some(f => f.visible))) wake();
}
addEventListener("resize", () => { hero?.resize(); fresh = true; figures.forEach(f => f.fit()); wake(); });
// Without a graphics card there is a drawing of the X.
try { raise(); } catch { hero = null; stage.classList.add("plain"); }
