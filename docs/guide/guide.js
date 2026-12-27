"use strict";

const nav = document.getElementById("pages"), menu = document.getElementById("menu");
menu.addEventListener("click", () => menu.setAttribute("aria-expanded", nav.classList.toggle("open")));

for (const block of document.querySelectorAll(".code")) {
  const b = document.createElement("button");
  b.type = "button";
  b.textContent = "Copy";
  b.addEventListener("click", async () => {
    try { await navigator.clipboard.writeText(block.querySelector("code").textContent); b.textContent = "Copied"; }
    catch { b.textContent = "Can’t copy"; }
    setTimeout(() => { b.textContent = "Copy"; }, 1500);
  });
  block.append(b);
}

const find = document.getElementById("find"), found = document.getElementById("found"), all = document.getElementById("all");
document.querySelector(".search").hidden = false;
let index, on = 0;

function match(words) {
  return index.map((s) => {
    const title = `${s.title} ${s.of}`.toLowerCase(), text = s.text.toLowerCase();
    let score = 0;
    for (const w of words) {
      const here = title.includes(w) ? 10 : text.includes(w) ? 1 : 0;
      if (!here) return null;
      score += here;
    }
    return { s, score };
  }).filter(Boolean).sort((a, b) => b.score - a.score).slice(0, 10).map((r) => r.s);
}
function mark(i) {
  const links = found.querySelectorAll("a");
  if (!links.length) return;
  on = (i + links.length) % links.length;
  links.forEach((a, k) => a.classList.toggle("on", k === on));
  links[on].scrollIntoView({ block: "nearest" });
}
async function search() {
  const words = find.value.toLowerCase().split(/\s+/).filter(Boolean);
  if (words.length) index ??= await fetch("search.json").then((r) => r.json()).catch(() => undefined);
  // Typed on while it was on its way.
  if (words.join() !== find.value.toLowerCase().split(/\s+/).filter(Boolean).join()) return;
  found.hidden = !words.length;
  all.hidden = !!words.length;
  found.replaceChildren();
  if (!words.length) return;
  const hits = index ? match(words) : [];
  for (const s of hits) {
    const li = document.createElement("li"), a = document.createElement("a"), b = document.createElement("b");
    a.href = s.page + (s.id ? `#${s.id}` : "");
    b.textContent = s.title;
    a.append(b, s.id ? s.of : "");
    li.append(a);
    found.append(li);
  }
  if (hits.length) return mark(0);
  const p = document.createElement("p");
  p.textContent = index ? "Nothing found" : "The search can’t be loaded";
  found.append(p);
}
find.addEventListener("input", search);
find.addEventListener("keydown", (e) => {
  if (e.key === "ArrowDown" || e.key === "ArrowUp") { e.preventDefault(); mark(on + (e.key === "ArrowDown" ? 1 : -1)); }
  else if (e.key === "Enter") found.querySelector(".on")?.click();
  else if (e.key === "Escape") { find.value = ""; search(); }
});
// A result on this very page leaves it as it is.
found.addEventListener("click", () => { find.value = ""; search(); nav.classList.remove("open"); menu.setAttribute("aria-expanded", "false"); });
addEventListener("keydown", (e) => {
  if (e.key !== "/" || e.metaKey || e.ctrlKey || e.altKey || /^(INPUT|TEXTAREA)$/.test(document.activeElement.tagName)) return;
  e.preventDefault();
  nav.classList.add("open");
  menu.setAttribute("aria-expanded", "true");
  find.focus();
});
