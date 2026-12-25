// The app's moving dots, ported from Sources/ContermX/UI/DotField.swift:
// an X with waves through it, and a sphere whose layers turn like a cube's.
"use strict";
const Dots = (() => {
  const TURNS = [[1, 1, 1], [0, 1, -1], [2, 1, 1], [1, -1, -1], [0, -1, 1]], TURN = 0.5, REST = 0.14, PERIOD = TURNS.length * (TURN + REST);
  const ease = t => t < 0.5 ? 4 * t * t * t : 1 - Math.pow(2 - 2 * t, 3) / 2;
  const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
  const spun = (p, axis, angle) => {
    const a = (axis + 1) % 3, b = (axis + 2) % 3, s = Math.sin(angle), c = Math.cos(angle), q = p.slice();
    q[a] = p[a] * c - p[b] * s; q[b] = p[a] * s + p[b] * c;
    return q;
  };
  const PIECES = [];
  for (const x of [-1, 0, 1]) for (const y of [-1, 0, 1]) for (const z of [-1, 0, 1]) if (x || y || z) PIECES.push([x, y, z]);

  function sphere(t) {
    const time = t % PERIOD, on = (p, [axis, layer]) => Math.round(p[axis]) === layer;
    let cube = PIECES, live = null;
    TURNS.forEach((turn, i) => {
      const begun = time - i * (TURN + REST);
      if (begun >= TURN) cube = cube.map(p => on(p, turn) ? spun(p, turn[0], turn[2] * Math.PI / 2).map(Math.round) : p);
      else if (begun > 0) live = [turn, ease(begun / TURN)];
    });
    return cube.map(piece => {
      const n = Math.hypot(...piece);
      let p = piece.map(v => v / n);
      if (live && on(piece, live[0])) p = spun(p, live[0][0], live[0][2] * live[1] * Math.PI / 2);
      p = spun(spun(p, 1, 2 * Math.PI * time / PERIOD), 0, 0.5);
      return { x: p[0], y: p[1], near: (p[2] + 1) / 2 };
    });
  }

  // The two strokes, as in the icon, whose side is 1024.
  const HEAVY = "M122 122H472V158C428 163 402 180 418 215L748 795C780 846 822 862 902 864V902H552V866C604 860 622 840 600 800L275 225C243 178 200 163 122 160Z";
  const THIN = "M608 122H878V160C812 164 775 176 745 218L352 800C322 844 350 860 410 866V902H138V866C200 862 236 840 270 792L658 222C684 182 662 164 608 160Z";

  /// Rows whose ends follow the outline, so the serifs can be read.
  function letter(rows, pitch) {
    const probe = document.createElement("canvas").getContext("2d"), heavy = new Path2D(HEAVY), thin = new Path2D(THIN);
    const r = pitch * 0.42, all = [];
    for (let row = 0; row < rows; row++) {
      const y = 141 + 742 * row / (rows - 1), spans = [];
      let from = null;
      for (let x = 100; x <= 924; x += 2) {
        const inside = probe.isPointInPath(heavy, x, y) || probe.isPointInPath(thin, x, y);
        if (inside && from === null) from = x;
        if (!inside && from !== null) { spans.push([from, x - 2]); from = null; }
      }
      for (const [a, b] of spans) {
        const room = Math.max(0, b - a - 2 * r), n = Math.floor(room / pitch + (rows > 15 ? 0.5 : 0.18)) + 1;
        for (let i = 0; i < n; i++) {
          const x = n === 1 ? (a + b) / 2 : a + r + room * i / (n - 1);
          all.push({ x: (x - 512) / 400, y: (y - 512) / 400, thin: probe.isPointInPath(thin, x, y) && !probe.isPointInPath(heavy, x, y), delay: all.length * 0.618034 % 1 });
        }
      }
    }
    // Neighbours in the letter stay together in the sphere.
    const places = sphere(0), share = all.length / places.length, led = new Set();
    const pieces = places.map((_, i) => i).sort((a, b) => Math.atan2(-places[a].y, places[a].x) - Math.atan2(-places[b].y, places[b].x));
    [...all].sort((a, b) => Math.atan2(a.y, a.x) - Math.atan2(b.y, b.x)).forEach((d, n) => {
      d.piece = pieces[Math.min(places.length - 1, Math.floor(n / share))];
      d.leads = !led.has(d.piece); led.add(d.piece);
    });
    return { dots: all, radius: r / 400 };
  }

  const smooth = t => { t = clamp(t); return t * t * (3 - 2 * t); };

  // A dot as a small ball, lit from the upper left. Drawn once in a few sizes,
  // since a browser scales a much larger picture down badly.
  const SIZES = [8, 14, 24, 44], unit = v => { const l = Math.hypot(...v); return v.map(n => n / l); };
  const LIGHT = unit([-0.46, 0.56, 0.69]), HALF = unit([LIGHT[0], LIGHT[1], LIGHT[2] + 1]), balls = new Map();
  function ball(violet, wide) {
    const step = Math.round(clamp(violet) * 8), size = SIZES.find(s => s >= wide) ?? SIZES[SIZES.length - 1], key = step * 100 + size;
    if (balls.has(key)) return balls.get(key);
    const canvas = document.createElement("canvas"), g = canvas.getContext("2d");
    canvas.width = canvas.height = size;
    const dimmest = size <= 14 ? 0.52 : 0.24;
    const picture = g.createImageData(size, size), ink = [242 - 99 * step / 8, 242 - 160 * step / 8, 242 + 13 * step / 8];
    for (let row = 0; row < size; row++) for (let column = 0; column < size; column++) {
      const x = (column + 0.5) / size * 2 - 1, y = 1 - (row + 0.5) / size * 2, far = Math.hypot(x, y), covered = clamp((1 - far) * size / 2 + 0.5);
      if (!covered) continue;
      const z = Math.sqrt(Math.max(0, 1 - far * far)), dot = v => Math.max(0, x * v[0] + y * v[1] + z * v[2]);
      const shade = dimmest + (1.06 - dimmest) * dot(LIGHT), shine = 153 * Math.pow(dot(HALF), 26), at = (row * size + column) * 4;
      for (let i = 0; i < 3; i++) picture.data[at + i] = Math.min(255, ink[i] * shade + shine);
      picture.data[at + 3] = covered * 255;
    }
    g.putImageData(picture, 0, 0);
    balls.set(key, canvas);
    return canvas;
  }
  function drawDisc(g, x, y, r, light) {
    g.globalAlpha = Math.min(1, light);
    g.fillStyle = "rgb(242 242 242)";
    g.beginPath(); g.arc(x, y, r, 0, 7); g.fill();
  }
  /// `scale` is the canvas's pixels a point.
  function drawBall(g, x, y, r, light, violet, scale) {
    if (light <= 0) return;
    r *= 1.12;
    g.globalAlpha = Math.min(1, light);
    g.drawImage(ball(violet, 2 * r * scale), x - r, y - r, 2 * r, 2 * r);
  }

  class Swarm {
    /// `side` is the letter's, in points; the canvas is `room` times as large.
    constructor(canvas, side, { isLetter = true, calm = false, room = 1.5, violet = true } = {}) {
      Object.assign(this, { canvas, calm, room, violet, isLetter, wave: 0, turn: 0, since: 0, last: null, finger: null, settled: false, melt: 0 });
      this.context = canvas.getContext("2d");
      this.resize(side);
    }
    resize(side) {
      this.side = side;
      this.letter = side < 40 && !this.isLetter ? letter(8, 112) : side >= 110 ? letter(29, 31) : side >= 56 ? letter(20, 45) : letter(13, 66);
      this.bodies = this.letter.dots.map(() => ({ form: this.isLetter ? 1 : 0, speed: 0, dx: 0, dy: 0, vx: 0, vy: 0 }));
      const scale = Math.min(3, window.devicePixelRatio || 1), size = side * this.room;
      this.canvas.width = this.canvas.height = Math.round(size * scale);
      this.canvas.style.width = this.canvas.style.height = size + "px";
      this.settled = false;
    }
    become(isLetter) {
      if (isLetter === this.isLetter) return;
      this.isLetter = isLetter; this.since = 0; this.settled = false;
    }
    /// Moves on to `now`, in seconds, and draws. As `melt` goes to 1, a front
    /// crosses the letter: its dots light up, stand still and are gone.
    frame(now) {
      const step = clamp(now - (this.last ?? now), 0, 1 / 15), target = this.isLetter ? 1 : 0;
      this.last = now; this.since += step;
      if (this.calm) this.bodies.forEach(b => Object.assign(b, { form: target, speed: 0, dx: 0, dy: 0 }));
      else { this.wave += step; this.turn += step; if (step) this.move(step, target); }
      this.draw();
    }
    move(step, target) {
      const f = this.finger, h = step / 4;
      if (f || this.since < 2) this.settled = false; else if (this.settled) return;
      let moves = 0;
      this.bodies.forEach((b, i) => {
        const d = this.letter.dots[i], goes = this.since > d.delay * 0.16 + Math.hypot(d.x, d.y) * 0.05;
        for (let n = 0; n < 4; n++) {
          if (goes) { b.speed += ((target - b.form) * 150 - b.speed * 17) * h; b.form += b.speed * h; }
          let fx = -b.dx * 170 - b.vx * 13, fy = -b.dy * 170 - b.vy * 13;
          if (f) {
            const x = d.x + b.dx - f.x, y = d.y + b.dy - f.y, far = Math.max(0.02, Math.hypot(x, y));
            if (far < 0.6) { const push = (1 - far / 0.6) ** 2 * 90; fx += x / far * push; fy += y / far * push; }
          }
          b.vx += fx * h; b.vy += fy * h; b.dx += b.vx * h; b.dy += b.vy * h;
        }
        moves = Math.max(moves, Math.abs(b.form - target) + Math.abs(b.speed) + Math.abs(b.dx) + Math.abs(b.dy) + Math.abs(b.vx) + Math.abs(b.vy));
      });
      if (!f && moves < 0.002) {
        this.settled = true;
        this.bodies.forEach(b => Object.assign(b, { form: target, speed: 0, dx: 0, dy: 0, vx: 0, vy: 0 }));
      }
    }
    draw() {
      const g = this.context, size = this.side * this.room, k0 = this.canvas.width / size, half = this.side / 2;
      const ball = half * (this.side > 40 ? 0.075 : 0.13), reach = half - ball, places = sphere(this.turn), t = this.wave;
      g.setTransform(k0, 0, 0, k0, this.canvas.width / 2, this.canvas.height / 2);
      g.clearRect(-size, -size, size * 2, size * 2);
      this.letter.dots.forEach((d, i) => {
        const b = this.bodies[i], s = places[d.piece], m = b.form;
        if (m === 0 && !d.leads) return;
        const across = Math.sin(4.3 * (0.56 * d.x - 0.83 * d.y) - 2.3 * t), z = 0.58 * Math.sin(5.6 * (0.5 * d.x + 0.87 * d.y) - 3.6 * t) + 0.42 * across;
        const high = Math.pow(clamp((z + 1) / 2, 0, 1.3), 1.7), lift = this.calm ? 1 : 1 + 0.07 * z, k = clamp(m);
        const lx = d.x * half * 0.96 * lift, ly = d.y * half * 0.96 * lift - (this.calm ? 0 : z * this.side * 0.018);
        let x = s.x * reach * (1 - m) + lx * m + b.dx * half, y = -s.y * reach * (1 - m) + ly * m + b.dy * half;
        let r = ball * (0.5 + 0.5 * s.near) * (1 - k) + this.letter.radius * half * (this.calm ? 0.8 : 0.52 + 0.58 * high) * k;
        let shown = (0.18 + 0.77 * s.near) * (1 - k) + (0.3 + 0.7 * Math.min(1, high)) * k;
        if (!d.leads) shown *= Math.min(1, k * 5);
        if (this.melt > 0) {
          const e = smooth(this.melt * 3 - (d.x - d.y + 2) / 2), still = smooth(e * 2), flash = Math.sin(e * Math.PI);
          x += (d.x * half * 0.96 - x) * still; y += (d.y * half * 0.96 - y) * still;
          r *= 1 + 0.35 * flash; shown = Math.min(1, shown + 0.6 * flash) * (1 - smooth(e * 2 - 1));
        }
        if (shown < 0.03 || r < 0.1) return;
        const v = d.thin && this.violet ? clamp(((across + 1) / 2 - 0.62) / 0.3) * k : 0;
        // The letter's dots are balls, the sphere's are flat.
        if (k < 1) drawDisc(g, x, y, r, shown * (1 - k));
        drawBall(g, x, y, r, shown * (1 + 0.25 * v) * k, v, k0);
      });
      g.globalAlpha = 1;
    }
  }
  return { Swarm, clamp, sphere, ease, drawDisc };
})();
