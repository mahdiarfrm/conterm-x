// Two things the page tells with objects: the server and what holds on to it,
// and a file on its way to another machine. Both are cut from the same black.
"use strict";
const Figure = (() => {
  const { sin, cos, PI, min, max, round } = Math, clamp = (v, low = 0, high = 1) => min(high, max(low, v));
  const span = (n, a, b) => Array.from({ length: n }, (_, i) => a + (b - a) * i / (n - 1));
  const eased = (t, from, over) => { const p = clamp((t - from) / over); return p * p * (3 - 2 * p); };

  /// A view of space, turned and tipped: gives where a point lands, and how near it is.
  const view = (yaw, tip) => ([x, y, z = 0]) => {
    const a = x * cos(yaw) + z * sin(yaw), b = z * cos(yaw) - x * sin(yaw), near = y * sin(tip) + b * cos(tip), k = 1 + 0.13 * clamp(near, -1);
    return [a * k, (b * sin(tip) - y * cos(tip)) * k, near];
  };
  const box = (x, y, w, h, r) => [[1, 1], [-1, 1], [-1, -1], [1, -1]].flatMap(([sx, sy], corner) => span(7, corner, corner + 1).map(q => [
    x + sx * (w / 2 - r) + r * cos(q * PI / 2), y + sy * (h / 2 - r) + r * sin(q * PI / 2)]));
  const trace = (g, see, points) => { g.beginPath(); for (const p of points) { const [x, y] = see(p); g.lineTo(x, y); } g.closePath(); };

  /// A solid with this outline: its side in thin layers, then its face, lit
  /// from the upper left, and the light on its edge.
  function solid(g, see, points, { z = 0, thick = 0.08, face, side, edge, shade = 0 }) {
    const layers = max(1, round(thick / 0.012)), at = z => points.map(([x, y]) => [x, y, z]), corner = (...p) => see(p).slice(0, 2);
    g.fillStyle = g.strokeStyle = side; g.lineWidth = 0.012; g.lineJoin = "round";
    for (let i = 0; i < layers; i++) {
      if (!i && shade) { g.save(); g.shadowColor = `rgb(0 0 0 / ${shade})`; g.shadowBlur = g.canvas.width * 0.09; g.shadowOffsetY = g.canvas.width * 0.06; }
      trace(g, see, at(z - thick + thick * i / layers)); g.fill();
      if (!i && shade) g.restore();
    }
    const xs = points.map(p => p[0]), ys = points.map(p => p[1]);
    const light = g.createLinearGradient(...corner(min(...xs), max(...ys), z), ...corner(max(...xs), min(...ys), z));
    face.forEach((c, i) => light.addColorStop(i / (face.length - 1), c));
    trace(g, see, at(z)); g.fillStyle = light; g.fill();
    g.strokeStyle = edge; g.stroke();
  }
  const BODY = { face: ["#46464c", "#17171a", "#060607"], side: "#2b2b2f", edge: "rgb(255 255 255 / .42)", shade: 0.4 };

  // Three to a side, from the foot up.
  const PILE = Array.from({ length: 27 }, (_, i) => [i % 3 - 1, Math.floor(i / 9) - 1, Math.floor(i / 3) % 3 - 1]), PITCH = 0.205, HALF = 0.094, APART = 0.62;
  /// A small block with the three sides that show. `lit` is how much light it has, from 0 to 1.
  function block(g, see, { x, y, z, half, lit }, left) {
    const s = left ? -1 : 1, sides = [
      [[-1, 1, -1], [1, 1, -1], [1, 1, 1], [-1, 1, 1], 92], [[-1, -1, 1], [1, -1, 1], [1, 1, 1], [-1, 1, 1], 40], [[s, -1, -1], [s, -1, 1], [s, 1, 1], [s, 1, -1], 22]];
    g.lineWidth = 0.012; g.lineJoin = "round";
    for (const side of sides) {
      const tone = round(side[4] + 105 * lit);
      trace(g, see, side.slice(0, 4).map(([a, b, c]) => [x + a * half, y + b * half, z + c * half]));
      g.fillStyle = g.strokeStyle = `rgb(${tone} ${tone} ${tone + 5})`; g.fill(); g.stroke();
    }
  }

  // Each draws itself into a box from -1 to 1, y down.
  const FIGURES = {
    /// `links` has how much each of them holds on, from 0 to 1.
    server(g, t, { links }) {
      const see = view(-0.42 + 0.3 * sin(t * 0.5), 0.34);
      // Nothing is drawn between them: a line would cross the front of the case.
      const held = links.map((link, i) => {
        const a = t * 0.5 + i * PI / 2, far = 0.88 + 0.2 * (1 - link);
        return { link, at: see([far * cos(a), 0.16 * sin(t * 0.9 + i * 1.7), far * sin(a)]) };
      });
      const hold = ({ link, at: [x, y] }) => {
        const light = g.createRadialGradient(x - 0.035, y - 0.045, 0.005, x, y, 0.11);
        light.addColorStop(0, "#fff"); light.addColorStop(0.5, "#9a9aa3"); light.addColorStop(1, "#3c3c42");
        g.globalAlpha = 0.2 + 0.8 * link; g.fillStyle = light; g.beginPath(); g.arc(x, y, 0.1, 0, 7); g.fill(); g.globalAlpha = 1;
      };
      held.filter(h => h.at[2] < 0).forEach(hold);
      [-0.46, 0, 0.46].forEach((y, i) => {
        solid(g, see, box(0, y, 1.06, 0.38, 0.1), { ...BODY, z: 0.3, thick: 0.6, shade: i ? 0 : 0.4 });
        const [x1, y1] = see([-0.36, y, 0.3]), [x2, y2] = see([-0.12, y, 0.3]), [x3, y3] = see([0.34, y, 0.3]);
        g.fillStyle = sin(t * (5 + i * 2) + i * 3) > -0.6 ? "#34c759" : "#1c6a31"; g.beginPath(); g.arc(x1, y1, 0.045, 0, 7); g.fill();
        g.lineCap = "round"; g.lineWidth = 0.045; g.strokeStyle = "rgb(255 255 255 / .28)"; g.beginPath(); g.moveTo(x2, y2); g.lineTo(x3, y3); g.stroke();
      });
      held.filter(h => h.at[2] >= 0).forEach(hold);
    },
    /// Goes as far as `sent` says. Block by block it is whole on the other side,
    /// and what is copied stays where it is. `gone` takes the copy away again.
    carry(g, t, { sent = 0, gone = 0 }) {
      const yaw = 0.5 + 0.1 * sin(t * 0.7), see = view(yaw, 0.42), out = PITCH * (1 + 0.8 * gone);
      PILE.flatMap(([x, y, z], i) => {
        const go = eased(sent, i / 27 * 0.86, 0.14), lift = sin(PI * go), size = HALF * min(1, go * 6) * (1 - gone);
        const stays = { x: x * PITCH - APART, y: y * PITCH, z: z * PITCH, half: HALF, lit: 0 };
        return size < 0.002 ? [stays] : [stays, { x: x * out + APART * (2 * go - 1), y: y * out + 0.36 * lift, z: z * out, half: size, lit: lift }];
      }).map(b => ({ ...b, near: see([b.x, b.y, b.z])[2] })).sort((a, b) => a.near - b.near).forEach(b => block(g, see, b, yaw > 0));
    },
  };

  return class {
    constructor(canvas, { calm = false } = {}) {
      Object.assign(this, { canvas, calm, draw: FIGURES[canvas.dataset.figure], time: 1.2, age: calm ? 60 : 0, links: [1, 1, 1, 1], wanted: [1, 1, 1, 1] });
      this.context = canvas.getContext("2d");
      this.fit();
    }
    fit() { this.canvas.width = this.canvas.height = round(this.canvas.clientWidth * min(3, devicePixelRatio || 1)); }
    /// Moves on by `step` seconds, and draws. It rises the first time.
    frame(step) {
      if (this.calm) this.links = [...this.wanted];
      else {
        if (!this.still) this.time += step;
        this.age += step;
        this.links = this.links.map((l, i) => l + (this.wanted[i] - l) * min(1, step * 7));
      }
      const g = this.context, k = this.canvas.width / 2, risen = 1 - (1 - clamp(this.age / 0.9)) ** 3, size = k * 0.81 * (0.8 + 0.2 * risen);
      g.setTransform(1, 0, 0, 1, k, k); g.clearRect(-k, -k, 2 * k, 2 * k);
      g.scale(size, size); g.translate(0, (1 - risen) * 0.25 - 0.04); this.canvas.style.opacity = risen;
      this.draw(g, this.time, this);
    }
  };
})();
