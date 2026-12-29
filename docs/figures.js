// What the rooms are about, as objects of the page's own materials: the app's
// moving dots, black devices with glass on them, the X's metal, fine threads.
"use strict";
const Figure = (() => {
  const { clamp, sphere, ease } = Dots, { sin, cos, PI, floor, hypot } = Math;
  const noise = i => i * 0.618034 % 1, wave = v => (sin(v) + 1) / 2;
  const span = (n, a, b) => Array.from({ length: n }, (_, i) => a + (b - a) * i / (n - 1));
  /// Turned about the upright axis, then tipped towards the reader.
  const seen = ([x, y, z], yaw, tip, more) => {
    const a = x * cos(yaw) + z * sin(yaw), b = z * cos(yaw) - x * sin(yaw);
    return { x: a, y: y * cos(tip) - b * sin(tip), near: clamp((y * sin(tip) + b * cos(tip) + 1) / 2), ...more };
  };

  /// A view of space, turned and tipped: gives where a point lands and how near it is.
  const view = (yaw, tip) => ([x, y, z = 0]) => {
    const d = seen([x, y, z], yaw, tip), k = 1 + 0.13 * (d.near * 2 - 1);
    return [d.x * k, -d.y * k];
  };
  const box = (x, y, w, h, r) => [[1, 1], [-1, 1], [-1, -1], [1, -1]].flatMap(([sx, sy], corner) => span(7, corner, corner + 1).map(q => [
    x + sx * (w / 2 - r) + r * cos(q * PI / 2), y + sy * (h / 2 - r) + r * sin(q * PI / 2)]));
  const trace = (g, see, points, z) => { g.beginPath(); points.forEach(p => g.lineTo(...see([p[0], p[1], z]))); g.closePath(); };

  /// A solid with this outline: its side in thin layers, then its face, lit
  /// from the upper left, and the light on its edge.
  function solid(g, see, points, { z = 0, thick = 0.08, face, side, edge, shade = 0 }) {
    const layers = Math.max(1, Math.round(thick / 0.012));
    g.fillStyle = g.strokeStyle = side; g.lineWidth = 0.012; g.lineJoin = "round";
    for (let i = 0; i < layers; i++) {
      if (!i && shade) { g.save(); g.shadowColor = `rgb(0 0 0 / ${shade})`; g.shadowBlur = g.canvas.width * 0.09; g.shadowOffsetY = g.canvas.width * 0.06; }
      trace(g, see, points, z - thick + thick * i / layers); g.fill();
      if (!i && shade) g.restore();
    }
    const xs = points.map(p => p[0]), ys = points.map(p => p[1]);
    const light = g.createLinearGradient(...see([Math.min(...xs), Math.max(...ys), z]), ...see([Math.max(...xs), Math.min(...ys), z]));
    face.forEach((c, i) => light.addColorStop(i / (face.length - 1), c));
    trace(g, see, points, z); g.fillStyle = light; g.fill();
    g.strokeStyle = edge; g.stroke();
  }
  const BODY = { face: ["#46464c", "#17171a", "#060607"], side: "#2b2b2f", edge: "rgb(255 255 255 / .42)", shade: 0.4 };
  const GLASS = { thick: 0.03, face: ["rgb(255 255 255 / .42)", "rgb(255 255 255 / .13)"], side: "rgb(150 150 160 / .16)", edge: "rgb(255 255 255 / .4)" };
  const METAL = { thick: 0.26, face: ["#ffffff", "#c4c4cc", "#8d8d97", "#dcdce2"], side: "#55555e", edge: "rgb(255 255 255 / .8)", shade: 0.6 };
  const PROMPT = [[-0.86, 0.62], [-0.56, 0.62], [-0.04, 0], [-0.56, -0.62], [-0.86, -0.62], [-0.34, 0]];
  // A ring, open at the top, with round ends.
  const RING = (() => {
    const from = PI / 2 + 0.56, to = PI / 2 + 2 * PI - 0.56, r = 0.72, half = 0.1, y = -0.06, on = (a, r) => [r * cos(a), y + r * sin(a)];
    const cap = (a, start) => span(9, start, start + PI).map(q => [on(a, r)[0] + half * cos(q), on(a, r)[1] + half * sin(q)]);
    return [...span(60, from, to).map(a => on(a, r + half)), ...cap(to, to), ...span(60, to, from).map(a => on(a, r - half)), ...cap(from, from + PI)];
  })();
  const mark = (g, see, x, y, z, w, light) => { g.lineCap = "round"; g.lineWidth = 0.045; g.strokeStyle = `rgb(255 255 255 / ${light})`; g.beginPath(); g.moveTo(...see([x, y, z])); g.lineTo(...see([x + w, y, z])); g.stroke(); };
  const spot = (g, see, x, y, z, r, color) => { g.fillStyle = color; g.beginPath(); g.arc(...see([x, y, z]), r, 0, 7); g.fill(); };

  // These draw themselves, into a box from -1 to 1, y down.
  const OBJECTS = {
    /// The server, and what holds on to it. `links` has one for each, from 0 to 1.
    server(g, t, { links, ink }) {
      const see = view(-0.42 + 0.3 * sin(t * 0.5), 0.34);
      const held = links.map((link, i) => { const a = t * 0.5 + i * PI / 2, far = 0.96 + 0.1 * (1 - link); return { link, at: [far * cos(a), 0.05 * sin(t + i), far * sin(a)], z: sin(a) }; });
      const hold = ({ link, at }) => {
        g.save(); g.globalAlpha = 0.25 + 0.75 * link;
        if (link > 0.02) { g.strokeStyle = ink; g.lineWidth = 0.016; g.beginPath(); g.moveTo(...see(at.map(v => v * (1 - 0.62 * link)))); g.lineTo(...see(at)); g.stroke(); }
        const [x, y] = see(at), light = g.createRadialGradient(x - 0.035, y - 0.045, 0.005, x, y, 0.11);
        light.addColorStop(0, "#fff"); light.addColorStop(0.5, "#9a9aa3"); light.addColorStop(1, "#3c3c42");
        g.fillStyle = light; g.beginPath(); g.arc(x, y, 0.1, 0, 7); g.fill(); g.restore();
      };
      held.filter(h => h.z < 0).forEach(hold);
      [-0.46, 0, 0.46].forEach((y, i) => {
        solid(g, see, box(0, y, 1.06, 0.38, 0.1), { ...BODY, z: 0.3, thick: 0.6, shade: i ? 0 : 0.4 });
        spot(g, see, -0.36, y, 0.3, 0.045, sin(t * (5 + i * 2) + i * 3) > -0.6 ? "#34c759" : "#1c6a31");
        mark(g, see, -0.12, y, 0.3, 0.46, 0.28);
      });
      held.filter(h => h.z >= 0).forEach(hold);
    },

    /// The phone, its interface lifted off the glass.
    phone(g, t) {
      const see = view(-0.36 + 0.34 * sin(t * 0.6), 0.16 + 0.06 * sin(t * 0.43)), up = i => 0.13 + 0.07 * sin(t * 1.1 - i * 0.8);
      solid(g, see, box(0, 0, 0.96, 1.88, 0.2), { ...BODY, thick: 0.13 });
      solid(g, see, box(-0.2, 0.68, 0.36, 0.15, 0.075), { ...GLASS, z: up(0), face: ["#fff", "#c9c9cf"] });
      [[0.33, 0.36], [-0.12, 0.4]].forEach(([y, h], i) => {
        const z = up(i + 1);
        solid(g, see, box(0, y, 0.78, h, 0.09), { ...GLASS, z });
        spot(g, see, -0.25, y + 0.05, z, 0.05, i ? "rgb(255 255 255 / .55)" : "#ff9f0a");
        mark(g, see, -0.12, y + 0.07, z, 0.34, 0.95); mark(g, see, -0.12, y - 0.05, z, 0.22, 0.4);
      });
      [[-0.29, 0.17], [0, 0.34], [0.29, 0.17]].forEach(([x, w]) => solid(g, see, box(x, -0.72, w, 0.16, 0.08), { ...GLASS, z: up(3) }));
    },

    /// The window: one pane, two, three, and one again.
    window(g, t) {
      const c = t * 0.13 % 1 * 6, two = ease(clamp(c - 0.8)) - ease(clamp(c - 5)), three = ease(clamp(c - 2.3)) - ease(clamp(c - 5));
      const see = view(0.42 + 0.3 * sin(t * 0.5), 0.3 + 0.06 * sin(t * 0.37)), gap = 0.05, z = i => 0.12 + 0.05 * sin(t * 1.1 - i);
      solid(g, see, box(0, 0, 1.84, 1.36, 0.15), { ...BODY, thick: 0.1 });
      [0, 1, 2].forEach(i => spot(g, see, -0.77 + i * 0.12, 0.55, 0, 0.034, "rgb(255 255 255 / .5)"));
      const pane = (l, r, b, a, i, light) => {
        if (r - l < 0.12 || a - b < 0.12) return;
        g.save(); g.globalAlpha *= light;
        solid(g, see, box((l + r) / 2, (a + b) / 2, r - l, a - b, 0.07), { ...GLASS, z: z(i) });
        for (let k = 0; k < 6 && a - 0.13 - k * 0.12 > b + 0.06; k++) mark(g, see, l + 0.1, a - 0.13 - k * 0.12, z(i), (r - l - 0.2) * (0.35 + 0.6 * noise(k * 3 + i * 5)), k ? 0.32 : 0.95);
        g.restore();
      };
      const L = -0.85, R = 0.85, T = 0.42, B = -0.61, x = R - (R - L) * 0.48 * two, y = B + (T - B) * 0.5 * three;
      pane(L, x - gap * two, B, T, 0, 1);
      pane(x + gap / 2, R, y + gap / 2 * three, T, 1, clamp(two * 3 - 1));
      pane(x + gap / 2, R, B, y - gap / 2, 2, clamp(three * 3 - 1));
    },

    /// Blocks in a frame. One after the other comes out and goes back turned
    /// over, as something else.
    blocks(g, t) {
      const see = view(0.4 + 0.28 * sin(t * 0.5), 0.3 + 0.06 * sin(t * 0.37)), step = t * 0.42, turn = floor(step), c = step - turn;
      solid(g, see, box(0, 0, 1.76, 1.76, 0.26), { ...BODY, thick: 0.1 });
      [0, 1, 2, 3].forEach(i => {
        const x = i % 2 ? 0.41 : -0.41, y = i < 2 ? 0.41 : -0.41, mine = turn % 4 === i, q = mine ? ease(clamp(c * 1.25)) : 0;
        const out = sin(q * PI), wide = Math.max(0.05, Math.abs(cos(q * PI))), form = (i + floor((turn + 4 - i) / 4) + (mine && q > 0.5 ? 1 : 0) + 3) % 4, z = 0.1 + 0.5 * out;
        solid(g, see, box(x, y, 0.7 * wide, 0.7, Math.min(0.14, 0.34 * wide)), { ...(form === 0 ? METAL : GLASS), thick: form === 0 ? 0.06 : 0.03, shade: 0, z });
        if (wide < 0.3) return;
        if (form === 0) { g.strokeStyle = "#2a2a2e"; g.lineWidth = 0.05; g.lineCap = g.lineJoin = "round"; g.beginPath(); [[-0.16, 0.12], [-0.03, 0], [-0.16, -0.12]].forEach(([a, b]) => g.lineTo(...see([x + a * wide, y + b, z]))); g.stroke(); }
        if (form === 1) [0.16, 0, -0.16].forEach((b, k) => mark(g, see, x - 0.2 * wide, y + b, z, 0.4 * wide * (0.6 + 0.4 * noise(k + 2)), k ? 0.4 : 0.95));
        if (form === 2) { g.strokeStyle = "rgb(255 255 255 / .9)"; g.lineWidth = 0.035; g.lineCap = g.lineJoin = "round"; g.beginPath(); [-0.13, -0.02, -0.08, 0.1, 0.15].forEach((b, k) => g.lineTo(...see([x + (k - 2) * 0.1 * wide, y + b, z]))); g.stroke(); }
        if (form === 3) spot(g, see, x, y, z, 0.12 * wide, "rgb(255 255 255 / .85)");
      });
    },

    /// The prompt, in the X's metal.
    prompt(g, t) {
      const see = view(-0.5 + 0.35 * sin(t * 0.6), 0.22), on = clamp(sin(t * 3.4) * 4 + 0.5);
      solid(g, see, PROMPT, METAL);
      solid(g, see, box(0.45, -0.53, 0.78, 0.18, 0.02), { ...METAL, z: -0.16 * (1 - on), face: on > 0.5 ? METAL.face : ["#85858d", "#4a4a52"] });
    },

    /// Switched off: its bar goes in, and the light goes out of the metal.
    power(g, t) {
      const c = (t + 0.6) % 6, pressed = ease(clamp((c - 2.6) / 0.22)) - ease(clamp((c - 2.95) / 0.5)), on = 1 - ease(clamp((c - 2.75) / 0.6)) + ease(clamp((c - 5) / 0.9));
      const see = view(0.34 + 0.28 * sin(t * 0.55), 0.24 + 0.05 * sin(t * 0.4)), lit = (v, far = 1) => { const n = Math.round(v * (0.24 + 0.76 * on) * far); return `rgb(${n} ${n} ${Math.min(255, n + 5)})`; };
      const metal = { ...METAL, face: [255, 196, 141, 220].map(v => lit(v)), side: lit(88, 0.75 + 0.25 * on), edge: `rgb(255 255 255 / ${0.22 + 0.58 * on})` };
      solid(g, see, RING, metal);
      solid(g, see, box(0, 0.56, 0.2, 0.78, 0.1), { ...metal, z: 0.06 - 0.2 * pressed });
    },

    /// Work that goes round between two places: a band of threads.
    threads(g, t, { ink }) {
      const see = view(0.35 * sin(t * 0.35), 0.35), at = (u, s) => {
        const k = 1 + sin(u) ** 2, a = u * 1.5 + t * 0.5;
        return see([0.96 * cos(u) / k + s * 0.2 * cos(a), 1.5 * sin(u) * cos(u) / k + s * 0.26 * sin(a), 0.6 * sin(u) + s * 0.24 * cos(a + 1)]);
      };
      // Half a turn's twist: a thread goes round twice, so half of them do.
      g.strokeStyle = ink; g.lineWidth = 0.0085;
      for (let i = 0; i < 13; i++) {
        g.globalAlpha = 0.28 + 0.5 * (i / 12) ** 2; g.beginPath();
        for (let n = 0; n <= 200; n++) g.lineTo(...at(n / 100 * 2 * PI, i / 12));
        g.stroke();
      }
      g.fillStyle = ink;
      for (let i = 0; i < 2; i++) for (let k = 0; k < 14; k++) { g.globalAlpha = (1 - k / 14) ** 1.5; g.beginPath(); g.arc(...at(t * 0.9 + i * PI - k * 0.045, 0), 0.05 * (1 - k / 18), 0, 7); g.fill(); }
    },

    /// The app itself.
    icon(g, t, { picture }) {
      const yaw = 0.62 * sin(t * 0.6), tip = 0.2 + 0.1 * sin(t * 0.41), see = view(yaw, tip), w = 1.42;
      solid(g, see, box(0, 0, w, w, 0.32), { ...BODY, thick: 0.2, side: "#3a3a40" });
      if (!picture?.complete || !picture.naturalWidth) return;
      const o = see([-w / 2, w / 2, 0]), a = see([w / 2, w / 2, 0]), b = see([-w / 2, -w / 2, 0]);
      g.save(); trace(g, see, box(0, 0, w, w, 0.32), 0); g.clip();
      g.transform(a[0] - o[0], a[1] - o[1], b[0] - o[0], b[1] - o[1], o[0], o[1]); g.drawImage(picture, -INSET, -INSET, 1 + 2 * INSET, 1 + 2 * INSET); g.restore();
      trace(g, see, box(0, 0, w, w, 0.32), 0); g.strokeStyle = "rgb(255 255 255 / .45)"; g.stroke();
    },
  };
  // The picture has a margin for its shadow, 40 of its 512.
  const INSET = 40 / 432;

  // These are dots, for a time in seconds, y up: { x, y, near, light, size },
  // where `near` goes from 0 at the back to 1 at the front.
  const FORMS = {
    sphere: t => sphere(t).map(d => ({ x: d.x * 0.9, y: d.y * 0.9, near: d.near, size: 1.5 })),
  };

  // How the app moves while something goes on, one for each sort of work: a
  // sphere of dots for an agent, and a cube of blocks that does what the work
  // does. The same as in its DotFigure.swift: `size` is of the picture's width,
  // `z` towards the eye, `glow` the light of its own.
  const part = x => x - Math.floor(x), turn = 2 * Math.PI, APART = 0.48;
  const eased = (t, from, over) => { const p = clamp((t - from) / over); return p * p * (3 - 2 * p); };
  const turned = (b, a) => ({ ...b, x: b.x * Math.cos(a) + b.z * Math.sin(a), z: b.z * Math.cos(a) - b.x * Math.sin(a) });
  const tilted = (b, a) => ({ ...b, y: b.y * Math.cos(a) - b.z * Math.sin(a), z: b.y * Math.sin(a) + b.z * Math.cos(a) });
  const rolled = (b, a) => ({ ...b, x: b.x * Math.cos(a) - b.y * Math.sin(a), y: b.x * Math.sin(a) + b.y * Math.cos(a) });
  // From a little above: what is near is larger, brighter and in front.
  const cubes = (blocks, angle, size = 0.15, zoom = 1) => blocks.map(b => tilted(turned(b, angle), 0.5)).sort((a, b) => a.z - b.z).map(({ x, y, z, glow = 0, scale = 1 }) => {
    const near = clamp((z + 1) / 2), larger = zoom * 2.4 / (3.4 - z), light = 0.1 + 0.42 * near * near + glow * (0.35 + 0.65 * near);
    return { x: clamp(x * larger, -1), y: clamp(y * larger, -1), size: size * zoom * (0.55 + 0.45 * near) * (1 + 0.3 * glow) * scale, light: Math.min(1, light) * Math.min(1, scale), square: true };
  });
  // Three to a side, from the foot up.
  const CUBE = [...Array(27).keys()].map(i => ({ x: i % 3 - 1, y: Math.floor(i / 9) - 1, z: Math.floor(i / 3) % 3 - 1 }));
  const LAYERS = [["y", 1], ["x", 1], ["z", 1], ["y", -1], ["x", -1], ["z", -1]], SPIN = { x: tilted, y: turned, z: rolled };
  const WAY = [0, 1, 2].flatMap(floor => {
    const across = [0, 1, 2].flatMap(row => [0, 1, 2].map(i => row * 3 + (row % 2 ? 2 - i : i)));
    return (floor % 2 ? across.reverse() : across).map(i => floor * 9 + i);
  });
  const MOVES = {
    agent: { period: 0, widest: 0.13, spots: t => sphere(t).sort((a, b) => a.near - b.near).map(d => ({ x: d.x, y: d.y, size: 0.13 * (0.5 + 0.5 * d.near), light: 0.18 + 0.77 * d.near })) },
    // Put together: its blocks fly in, and out again.
    build: { period: 4.4, spots: t => cubes(CUBE.map((p, i) => {
      const late = (i * 7 % 9 + Math.floor(i / 9) * 9) / 26 * 0.3, here = eased(t, late, 0.16) * (1 - eased(t, 0.54 + late, 0.16)), far = APART * (1 + 0.75 * (1 - here));
      return { x: p.x * far, y: p.y * far, z: p.z * far, glow: 0.12 * here + 0.6 * Math.sin(Math.PI * here), scale: 0.4 + 0.6 * here };
    }), 0.5 + turn / 4 * t) },
    // On the way: what is copied stays, and the copy leaves once it is whole.
    handover: { period: 3.6, spots: t => {
      const half = 0.25, off = 0.6, gone = eased(t, 0.84, 0.15);
      return cubes([...Array(8).keys()].flatMap(i => {
        const x = i % 2 ? -half : half, y = i < 4 ? -half : half, z = Math.floor(i / 2) % 2 ? -half : half;
        const p = eased(t, i * 0.075, 0.26), lift = Math.sin(Math.PI * p), out = 1 + 0.9 * gone;
        return [{ x: x - off, y, z, glow: 0.22 + 0.4 * lift * (1 - p) },
          { x: x * out - off + 2 * off * p, y: y * out + 0.6 * lift, z: z * out, glow: 0.45 * p + 0.55 * lift, scale: Math.min(1, p * 5) * (1 - gone) }];
      }).filter(b => (b.scale ?? 1) > 0.02), 0.3 + 0.14 * Math.sin(turn * t), 0.2, 1.1);
    } },
    // A file on its way, as far as `sent` says. Block by block it is whole on
    // the other side, and what is copied stays where it is.
    carry: { period: 0, widest: 0.11, spots: (t, { sent = 0, gone = 0 }) => cubes(CUBE.flatMap((p, i) => {
      const go = eased(sent, i / 27 * 0.86, 0.14), lift = Math.sin(Math.PI * go), out = 1 + 0.8 * gone, wide = 0.19, off = 0.66;
      return [{ x: p.x * wide - off, y: p.y * wide, z: p.z * wide, glow: 0.12 + 0.5 * lift * (1 - go) },
        { x: p.x * wide * out + off * (2 * go - 1), y: p.y * wide * out + 0.42 * lift, z: p.z * wide * out, glow: 0.4 * go + 0.55 * lift, scale: Math.min(1, go * 6) * (1 - gone) }];
    }).filter(b => (b.scale ?? 1) > 0.02), 0.34 + 0.1 * Math.sin(t * 0.9), 0.082, 1.05) },
    // To another machine: its layers turn, one after the other.
    twist: { period: 4.2, spots: t => {
      const at = t * LAYERS.length, n = Math.min(LAYERS.length - 1, Math.floor(at)), go = eased(at - n, 0.08, 0.78), [axis, layer] = LAYERS[n];
      return cubes(CUBE.map(p => {
        const b = { x: p.x * 0.45, y: p.y * 0.45, z: p.z * 0.45, glow: 0.1 };
        return p[axis] === layer ? SPIN[axis]({ ...b, glow: 0.1 + 0.55 * Math.sin(Math.PI * go) }, Math.PI / 2 * go) : b;
      }), 0.5 + turn / 4 * t, 0.15, 1.25);
    } },
    // A command that runs: a light finds its way through every block.
    path: { period: 4.5, spots: t => cubes(WAY.map((i, n) => {
      const p = CUBE[i], glow = Math.max(0, 1 - part(t - n / 27) * 2.4) ** 2;
      return { x: p.x * APART, y: p.y * APART, z: p.z * APART, glow: 0.95 * glow, scale: 0.8 + 0.2 * glow };
    }), 0.62 + 0.3 * Math.sin(turn * t), 0.15, 1.2) },
    // Floors that land, and sink away below.
    stack: { period: 1.8, spots: t => cubes([0, 1, 2, 3].flatMap(floor => [...Array(9).keys()].map(i => {
      const late = i * 5 % 9 / 9 * 0.35, lands = floor ? 1 : eased(t, late, 0.6), leaves = floor === 3 ? 1 - eased(t, late * 0.5, 0.7) : 1;
      return { x: (i % 3 - 1) * 0.46, y: 0.95 - (floor + t) * 0.44 + 0.5 * (1 - lands), z: (Math.floor(i / 3) - 1) * 0.46, glow: 0.1 + (floor ? 0 : 0.55 * Math.sin(Math.PI * lands)), scale: Math.min(lands, leaves) };
    })).filter(b => b.scale > 0.02), 0.62, 0.15, 1.15) },
  };
  // Of all its frames, or a figure would swell and shrink with its blocks.
  for (const m of Object.values(MOVES)) m.widest ??= Math.max(...[...Array(60).keys()].flatMap(i => m.spots(i / 60).map(s => s.size)));

  return class Figure {
    constructor(canvas, { calm = false } = {}) {
      Object.assign(this, { canvas, calm, form: FORMS[canvas.dataset.figure], object: OBJECTS[canvas.dataset.figure], move: MOVES[canvas.dataset.figure], time: 1.2, age: calm ? 60 : 0, links: [1, 1, 1, 1], wanted: [1, 1, 1, 1] });
      this.context = canvas.getContext("2d");
      if (canvas.dataset.picture) { this.picture = new Image(); this.picture.onload = () => { if (calm) this.frame(0); }; this.picture.src = canvas.dataset.picture; }
      this.fit();
    }
    fit() {
      this.side = this.canvas.clientWidth;
      this.canvas.width = this.canvas.height = Math.round(this.side * Math.min(3, devicePixelRatio || 1));
      this.ink = getComputedStyle(this.canvas).color;
    }
    /// Moves on by `step` seconds, and draws. It gathers, or rises, the first time.
    frame(step) {
      if (this.calm) this.links = [...this.wanted];
      else {
        if (!this.still) this.time += step;
        this.age += step;
        this.links = this.links.map((l, i) => l + (this.wanted[i] - l) * Math.min(1, step * 7));
      }
      const g = this.context, k = this.canvas.width / 2, room = k * 0.9;
      g.setTransform(1, 0, 0, 1, k, k); g.clearRect(-k, -k, 2 * k, 2 * k); g.fillStyle = this.ink;
      if (this.object) {
        const q = 1 - (1 - clamp(this.age / 0.9)) ** 3, size = room * 0.9 * (0.8 + 0.2 * q);
        g.save(); g.scale(size, size); g.translate(0, (1 - q) * 0.25 - 0.04); this.canvas.style.opacity = q;
        this.object(g, this.time, this); g.restore(); return;
      }
      if (this.move) {
        const { period, spots, widest } = this.move, reach = k * (1 - widest);
        for (const { x, y, size, light, square } of spots(period ? part(this.time / period) : this.time, this)) {
          const r = size * k;
          g.globalAlpha = light; g.beginPath();
          if (square) g.roundRect(x * reach - r, -y * reach - r, 2 * r, 2 * r, r * 0.56); else g.arc(x * reach, -y * reach, r, 0, 7);
          g.fill();
        }
        g.globalAlpha = 1; return;
      }
      this.form(this.time, this).forEach(({ x, y, near, light = 1, size = 1 }, i) => {
        const q = ease(clamp((this.age - noise(i) * 0.4) / 0.8)), out = 1 + (1 - q) * (0.5 + noise(i * 7)), shown = (0.22 + 0.78 * near) * light * q;
        if (shown < 0.02) return;
        g.globalAlpha = Math.min(1, shown);
        g.beginPath(); g.arc(x * out * room, -y * out * room, k * 0.042 * size * (0.55 + 0.45 * near), 0, 7); g.fill();
      });
      g.globalAlpha = 1;
    }
  };
})();
