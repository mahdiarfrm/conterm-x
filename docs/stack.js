// What Conterm X is built on: thick plates, one for each project, that lie on each
// other as one block, with the X of clear glass in the air above. Where one is
// pointed at the block opens, so that its face is seen. It is a single picture of
// a small scene, drawn only when something in it has moved.
"use strict";
const Stack = (() => {
  const NAMES = ["tailscale", "lua", "neovim", "webkit", "ghostty"], CELL = 512;
  // In halves of a plate's side. `OPEN` is how far the block opens, `AIR` what is
  // below the X, and `NEAR` the same while the block is open.
  const THICK = .25, ROUND = .44, OPEN = 1.46, AIR = 1.24, NEAR = .5, LETTER_THICK = .26, TILT = .68, YAW = Math.PI / 4;
  // What the picture has to have room for, on the glass of the screen.
  const WIDTH = 2.8, HEIGHT = 4.48, GROUND = .98;
  // The icon's two strokes, whose side is 1024: the steel one and the violet one.
  const STROKES = ["M122 122H472V158C428 163 402 180 418 215L748 795C780 846 822 862 902 864V902H552V866C604 860 622 840 600 800L275 225C243 178 200 163 122 160Z",
    "M608 122H878V160C812 164 775 176 745 218L352 800C322 844 350 860 410 866V902H138V866C200 862 236 840 270 792L658 222C684 182 662 164 608 160Z"];

  const FRAGMENT = `#version 300 es
  precision highp float;
  uniform vec2 middle; uniform float unit, glassAt, glow, blur, tall; uniform vec2 lean;
  /// Of each plate: its height, and how much it is the one.
  uniform vec2 plates[5]; uniform sampler2D letter, logos; out vec4 color;
  const float HALF = ${THICK / 2}, ROUND = ${ROUND}, RIM = .02, C = ${Math.cos(TILT)}, S = ${Math.sin(TILT)}, A = ${Math.cos(YAW)}, B = ${Math.sin(YAW)};
  const vec3 RIGHT = vec3(A, 0., -B), UP = vec3(-S * B, C, -S * A), INTO = vec3(-C * B, -S, -C * A);
  /// What lies on a plate is turned to who looks at it.
  const mat2 TURN = mat2(A, B, -B, A);
  float pixel; vec3 lamp;

  float plate2(vec2 q) { vec2 a = abs(q) - (1. - ROUND); return length(max(a, 0.)) + min(max(a.x, a.y), 0.) - ROUND; }
  float solid(vec2 w, float r) { w += r; return length(max(w, 0.)) + min(max(w.x, w.y), 0.) - r; }
  /// A dark room with two long lamps, as glass and edges show it.
  float room(vec3 v) {
    float a = dot(v, normalize(vec3(-.55 + lean.x * .5, .78, .42 + lean.y * .4))), b = dot(v, normalize(vec3(.72, .5, -.25)));
    return .05 + .1 * max(v.y, 0.) + 1.5 * smoothstep(.86, .97, a) + .55 * smoothstep(.9, .985, b) + .2 * smoothstep(.2, 1., a);
  }
  /// How much light reaches a place: what is above it holds some of it back.
  float open(vec3 p, int i) {
    float light = 1.;
    for (int j = i + 1; j < 5; j++) {
      float up = max(plates[j].x - HALF - p.y, 0.); vec2 q = p.xz + lamp.xz / lamp.y * up;
      light *= 1. - .7 * smoothstep(.05 + up * .5, -.05 - up * .5, plate2(q)) / (1. + up * .5);
    }
    return light;
  }
  /// The lines that an icon is drawn on.
  float drawn(vec2 q) {
    float w = pixel * 1.15, l = 1e3; vec2 a = abs(q);
    l = min(l, min(a.x, a.y)); l = min(l, abs(a.x - a.y) * .707); l = min(l, abs(length(q) - .74)); l = min(l, min(abs(a.x - .52), abs(a.y - .52)));
    return (1. - smoothstep(w * .4, w * 1.4, l)) * smoothstep(1., .55, max(a.x, a.y));
  }
  vec4 stand(vec3 p, vec3 v, int i) {
    vec3 q = p - vec3(0., plates[i].x, 0.); vec2 a = max(abs(q.xz) - (1. - ROUND), 0.);
    vec2 side = length(a) > 0. ? normalize(a) * sign(q.xz) : abs(q.x) > abs(q.z) ? vec2(sign(q.x), 0.) : vec2(0., sign(q.z));
    vec2 w = max(vec2(plate2(q.xz), abs(q.y) - HALF) + RIM, 0.);
    vec3 n = normalize(vec3(side.x * w.x, sign(q.y) * w.y + 1e-4, side.y * w.x));
    float top = smoothstep(.8, 1., n.y), one = plates[i].y, level = float(i) / 4., shade = mix(1., open(p, i), .85);
    // Each is a lighter steel than the one below it.
    vec3 body = mix(vec3(.175, .172, .2), vec3(.52, .505, .59), level * level * .4 + level * .6) * (1. + .16 * one);
    // The face is lit from the back; of the sides the left one has the light.
    float far = dot(q.xz, vec2(-.707)), left = dot(n.xz, vec2(-.707, .707));
    vec3 c = body * mix(.56 + .36 * left + .1 * q.y / HALF, (.98 + .3 * far) * shade, top);
    // A fine line of light runs along the upper edge.
    float edge = smoothstep(.12, .5, n.y) * smoothstep(.97, .7, n.y);
    c += edge * (.2 + .34 * level) * (.8 + .4 * left) * mix(1., shade, .25);
    if (top > .5) {
      c += .075 * drawn(q.xz) * shade * (.5 + level);
      vec2 at = TURN * q.xz / .53;
      if (max(abs(at.x), abs(at.y)) < 1.) {
        vec2 uv = at * .5 + .5;
        float ink = textureLod(logos, vec2((float(i) + uv.x) / 5., uv.y), blur).r;
        c = mix(c, vec3(.96, .96, .985) * (.45 + .55 * shade), ink);
      }
    }
    if (i == 4 && top > .5) {
      // The glass keeps little of the light, and gives it its own colour.
      float up = glassAt - p.y; vec2 s = p.xz + lamp.xz / lamp.y * up; vec2 x = texture(letter, TURN * s * .39 + .5).rg;
      float in_ = smoothstep(.16, -.12, x.r);
      c *= 1. - .42 * in_; c += in_ * mix(vec3(.03), vec3(.22, .1, .55), x.g) * .8;
    }
    return vec4(c, 1.);
  }
  /// What a ray comes to that goes downwards: the plates from the top to the ground.
  vec4 under(vec3 o, vec3 v) {
    vec4 all = vec4(0.);
    for (int i = 4; i >= 0 && all.a < .996; i--) {
      vec3 c = vec3(0., plates[i].x, 0.); float t = (c.y + HALF - o.y) / v.y, end = (c.y - HALF - o.y) / v.y;
      if (end < 0.) continue;
      t = max(t, 0.); float near = 1e3, at = t;
      for (int k = 0; k < 18 && t <= end; k++) {
        vec3 q = o + v * t - c; float d = solid(vec2(plate2(q.xz), abs(q.y) - HALF), RIM);
        if (d < near) { near = d; at = t; }
        if (d < .0008) { near = 0.; break; }
        t += d;
      }
      float cover = 1. - smoothstep(0., pixel, near);
      if (cover > 0.) all += (1. - all.a) * cover * stand(o + v * at, v, i);
    }
    // And the shadow on that.
    float t = (plates[0].x - HALF - o.y) / v.y; vec2 q = (o + v * t).xz;
    all.a += (1. - all.a) * .55 * pow(smoothstep(.62, -.25, plate2(q)), 1.8) * smoothstep(0., .3, gl_FragCoord.y / unit);
    return all;
  }
  const float TALL = ${LETTER_THICK / 2}, BEND = .105;
  float glass(vec3 q) { return solid(vec2(texture(letter, TURN * q.xz * .39 + .5).r, abs(q.y) - TALL), BEND); }
  vec4 look(vec2 at, out float cover) {
    vec3 o = RIGHT * at.x + UP * at.y - INTO * 9., v = INTO;
    vec3 c = vec3(0., glassAt, 0.); float t = (glassAt + TALL - o.y) / v.y, end = (glassAt - TALL - o.y) / v.y, near = 1e3, hit = t;
    if (length((o + v * t - c).xz) < 1.7) for (int k = 0; k < 56 && t <= end; k++) {
      float d = glass(o + v * t - c);
      if (d < near) { near = d; hit = t; }
      if (d < .0005) break;
      t += max(d * .85, .0008);
    }
    cover = 1. - smoothstep(0., pixel, near);
    vec4 all = cover < 1. ? under(o, v) * (1. - cover) : vec4(0.);
    if (cover > 0.) {
      vec3 p = o + v * hit, q = p - c; vec2 e = vec2(.014, 0.);
      vec3 n = normalize(vec3(glass(q + e.xyy) - glass(q - e.xyy), glass(q + e.yxy) - glass(q - e.yxy), glass(q + e.yyx) - glass(q - e.yyx)));
      float tint = texture(letter, TURN * q.xz * .39 + .5).g, face = clamp(-dot(n, v), 0., 1.), shine = .04 + .96 * pow(1. - face, 5.);
      // Through the glass to its other side, and out of it there.
      vec3 in_ = refract(v, n, 1. / 1.36); float far = .03;
      for (int k = 0; k < 26; k++) { float d = -glass(q + in_ * far); if (d < .0006) break; far += max(d, .0012); }
      vec3 w = q + in_ * far, m = -normalize(vec3(glass(w + e.xyy) - glass(w - e.xyy), glass(w + e.yxy) - glass(w - e.yxy), glass(w + e.yyx) - glass(w - e.yyx)));
      vec4 seen = vec4(0.);
      // Each colour is bent a little differently.
      for (int k = 0; k < 3; k++) {
        vec3 off = refract(in_, m, 1.345 + .012 * float(k)); vec4 s;
        if (dot(off, off) < .1) off = reflect(in_, m);
        if (off.y < -.12) s = under(w + c, off); else s = vec4(vec3(.16 * room(off)), .6);
        seen[k] = s[k]; seen.a += s.a / 3.;
      }
      vec3 body = seen.rgb * mix(vec3(1.05, 1.05, 1.1), vec3(.95, .74, 1.5), tint) * 1.05 + mix(vec3(.15, .15, .17), vec3(.2, .09, .5), tint) * (.75 + .5 * (1. - face));
      // Light runs along the rounded edges: on the lamp's side from without, on the other from within.
      vec3 back = reflect(v, n); float edge = 1. - smoothstep(.55, .98, n.y);
      body += room(back) * (shine * 1.6 + .34 * edge) * vec3(.97, .97, 1.);
      body += edge * .4 * pow(max(dot(normalize(vec3(n.x, 0., n.z) + 1e-4), normalize(vec3(.6, 0., -.45))), 0.), 3.) * mix(vec3(.75, .76, .82), vec3(.72, .52, 1.), tint);
      float alpha = max(seen.a, .55); all += cover * vec4(body, alpha);
    }
    return all;
  }
  void main() {
    vec2 at = (gl_FragCoord.xy - middle) / unit; pixel = 1. / unit; float cover, more;
    lamp = normalize(vec3(-.5 + lean.x * .25, 1., .28 + lean.y * .2));
    vec4 all = look(at + vec2(.25, .1) * pixel, cover);
    // What is seen through the glass has finer lines than a point.
    if (cover > 0.) all = (all + look(at + vec2(-.25, .35) * pixel, more) + look(at + vec2(.05, -.35) * pixel, more)) / 3.;
    all.rgb += (fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233))) * 43758.5453) - .5) / 255. * all.a;
    // What is still on its way down comes out of nothing, not from behind an edge.
    color = vec4(min(all.rgb, all.a), all.a) * glow * smoothstep(0., .26, tall - gl_FragCoord.y / unit);
  }`;

  /// How far each place is from the edge of the X, inwards below zero, and how much
  /// it belongs to the violet stroke.
  function letter() {
    const N = 512, FINE = 1024, WIDE = 2.56 * 390 / .86, far = new Float32Array(N * N * 2);
    const draw = (side, which) => {
      const c = document.createElement("canvas"); c.width = c.height = side;
      const g = c.getContext("2d", { willReadFrequently: true }); g.scale(side / WIDE, side / WIDE); g.translate(WIDE / 2 - 512, WIDE / 2 - 512);
      for (const s of which) g.fill(new Path2D(s));
      return g.getImageData(0, 0, side, side).data;
    };
    const ink = draw(FINE, STROKES), violet = draw(64, [STROKES[1]]), steel = draw(64, [STROKES[0]]), BIG = 1e9;
    // The squared distance to the nearest place that is marked, a row at a time and
    // then a column at a time (Felzenszwalb and Huttenlocher).
    const line = (f, n, out) => {
      const v = new Int32Array(n), z = new Float64Array(n + 1); let k = 0; z[0] = -Infinity; z[1] = Infinity;
      for (let q = 1; q < n; q++) {
        let s;
        do { const r = v[k]; s = (f[q] + q * q - f[r] - r * r) / (2 * q - 2 * r); } while (s <= z[k] && --k > -1);
        v[++k] = q; z[k] = s; z[k + 1] = Infinity;
      }
      k = 0; for (let q = 0; q < n; q++) { while (z[k + 1] < q) k++; out[q] = (q - v[k]) ** 2 + f[v[k]]; }
    };
    const away = near => {
      const rows = new Float32Array(FINE * FINE), f = new Float64Array(FINE), o = new Float64Array(FINE), all = new Float32Array(N * N), every = FINE / N;
      for (let y = 0; y < FINE; y++) { for (let x = 0; x < FINE; x++) f[x] = near(ink[(y * FINE + x) * 4 + 3] / 255); line(f, FINE, o); rows.set(o, y * FINE); }
      for (let i = 0; i < N; i++) { const x = i * every + every / 2; for (let y = 0; y < FINE; y++) f[y] = rows[y * FINE + x]; line(f, FINE, o); for (let j = 0; j < N; j++) all[j * N + i] = Math.sqrt(o[j * every + every / 2]); }
      return all;
    };
    // A point that the edge goes through says how far from its middle that is.
    const out = away(a => a === 0 ? BIG : Math.max(0, .5 - a) ** 2), within = away(a => a === 1 ? BIG : Math.max(0, a - .5) ** 2);
    for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) {
      const i = y * N + x, s = (Math.floor(y / 8) * 64 + Math.floor(x / 8)) * 4 + 3;
      far[2 * i] = (out[i] - within[i]) / FINE * 2.56;
      far[2 * i + 1] = violet[s] * (1 - steel[s] / 255) / 255;
    }
    // Steps of the drawing would be ribs in the glass; and the change from one
    // colour of it to the other is soft.
    for (const [part, reach] of [[0, 2], [0, 2], [1, 9], [1, 9]]) for (const by of [1, N]) {
      const was = far.slice();
      for (let i = reach * by; i < N * N - reach * by; i++) { let sum = 0; for (let k = -reach; k <= reach; k++) sum += was[2 * (i + k * by) + part]; far[2 * i + part] = sum / (2 * reach + 1); }
    }
    return { N, far };
  }

  return class {
    /// `chosen` is told which plate is out, by name, or null.
    constructor(canvas, { calm = false, chosen = () => {} } = {}) {
      const gl = canvas.getContext("webgl2", { alpha: true, antialias: false, powerPreference: "low-power" });
      if (!gl) throw new Error("no WebGL");
      Object.assign(this, { canvas, gl, calm, chosen, one: null, seen: false, came: false, frame: 0, last: 0, lean: [0, 0], leanTo: [0, 0] });
      // Each with where it is, how fast, and where to: how far it is lifted, how much
      // it is the one, and the height it comes from. The last of `up` is the X.
      this.up = [0, 0, 0, 0, 0, AIR].map(h => [h, 0, h]); this.out = NAMES.map(() => [0, 0, 0]); this.fall = [...NAMES, "x"].map(() => [calm ? 0 : 1, 0, calm ? 0 : 1]);
      const p = this.program = gl.createProgram();
      for (const [kind, text] of [[gl.VERTEX_SHADER, "#version 300 es\nvoid main() { gl_Position = vec4(vec2(gl_VertexID & 1, gl_VertexID >> 1) * 4. - 1., 0., 1.); }"], [gl.FRAGMENT_SHADER, FRAGMENT]]) {
        const s = gl.createShader(kind); gl.shaderSource(s, text); gl.compileShader(s); gl.attachShader(p, s);
        if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
      }
      gl.linkProgram(p); gl.useProgram(p);
      this.at = new Proxy({}, { get: (o, k) => o[k] ??= gl.getUniformLocation(p, k) });
      const texture = (unit, filter) => {
        gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
        for (const [k, v] of [[gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE], [gl.TEXTURE_MIN_FILTER, filter], [gl.TEXTURE_MAG_FILTER, gl.LINEAR]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
      };
      const { N, far } = letter();
      texture(0, gl.LINEAR); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RG16F, N, N, 0, gl.RG, gl.FLOAT, far); gl.uniform1i(this.at.letter, 0);
      texture(1, gl.LINEAR_MIPMAP_LINEAR); gl.uniform1i(this.at.logos, 1);
      new ResizeObserver(() => { this.resize(); this.draw(); }).observe(canvas);
      new IntersectionObserver(([e]) => { this.seen = e.isIntersecting; if (e.intersectionRatio > .35 && !this.came) { this.came = true; this.fall.forEach(f => { f[2] = 0; }); } this.wake(); }, { threshold: [0, .4] }).observe(canvas);
    }
    async load(folder) {
      const sheet = document.createElement("canvas"); sheet.width = CELL * NAMES.length; sheet.height = CELL;
      const g = sheet.getContext("2d"), pictures = await Promise.all(NAMES.map(async n => { const i = new Image(); i.src = `${folder}/${n}.svg`; await i.decode(); return i; }));
      pictures.forEach((p, i) => g.drawImage(p, i * CELL + 10, 10, CELL - 20, CELL - 20));
      const { gl } = this; gl.activeTexture(gl.TEXTURE1); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, sheet); gl.generateMipmap(gl.TEXTURE_2D); this.draw();
    }
    resize() {
      const { canvas } = this, scale = this.scale = 2;
      this.width = canvas.clientWidth; this.height = canvas.clientHeight;
      canvas.width = Math.round(this.width * scale); canvas.height = Math.round(this.height * scale);
      this.unit = Math.min(this.width / WIDTH, this.height / HEIGHT);
    }
    /// Whether a place of the canvas is on a plate's outline at that height.
    covers(x, y, high) {
      const a = (x - this.width / 2) / this.unit, t = (Math.cos(TILT) * high - this.height / this.unit + GROUND + y / this.unit) / Math.sin(TILT);
      const [p, q] = [t + a, t - a].map(v => Math.max(0, Math.abs(v) * Math.SQRT1_2 - 1 + ROUND));
      return Math.hypot(p, q) <= ROUND + .02;
    }
    /// The plate that is meant there. Those at and below the one that is out stay
    /// where they are, and between two of them it stays out: none comes and goes.
    find(x, y) {
      for (let i = NAMES.length - 1; i >= 0; i--) for (let k = 0; k <= 4; k++) if (this.covers(x, y, i * THICK + this.up[i][2] + k * THICK / 4)) return NAMES[i];
      for (let high = 0; high < NAMES.length * THICK + OPEN + NEAR; high += .1) if (this.covers(x, y, high)) return this.one;
      return null;
    }
    take(name) {
      if (name === this.one) return;
      this.one = name; const at = NAMES.indexOf(name), opens = at >= 0 && at < NAMES.length - 1;
      this.out.forEach((o, i) => { o[2] = i === at ? 1 : 0; });
      this.up.forEach((u, i) => { u[2] = i < NAMES.length ? (opens && i > at ? OPEN : 0) : opens ? OPEN + NEAR : AIR; });
      if (this.calm) for (const s of [...this.out, ...this.up]) [s[0], s[1]] = [s[2], 0];
      this.chosen(name); this.calm ? this.draw() : this.wake();
    }
    /// Where the pointer is over it, from -1 to 1 each way: the lamps follow.
    light(x, y) { if (!this.calm) { this.leanTo = [x, y]; this.wake(); } }
    wake() {
      if (this.frame || !this.seen || this.calm) return;
      this.last = 0;
      const turn = now => {
        const step = this.last ? Math.min(.033, (now - this.last) / 1000) : 1 / 60; this.last = now;
        const moves = this.move(step); this.draw();
        this.frame = this.seen && moves ? requestAnimationFrame(turn) : 0;
      };
      this.frame = requestAnimationFrame(turn);
    }
    move(step) {
      let moves = false;
      const spring = (s, stiff, damp) => {
        for (let k = 0; k < 4; k++) { s[1] += ((s[2] - s[0]) * stiff - s[1] * damp) * step / 4; s[0] += s[1] * step / 4; }
        if (Math.abs(s[2] - s[0]) < .0004 && Math.abs(s[1]) < .004) { s[0] = s[2]; s[1] = 0; } else moves = true;
      };
      this.out.forEach(s => spring(s, 150, 20)); this.up.forEach(s => spring(s, 120, 19));
      // From the ground up, each a little softer than the one below.
      this.fall.forEach((s, i) => spring(s, 70 - i * 7, 15 - i * .7));
      this.lean = this.lean.map((v, i) => { const d = this.leanTo[i] - v; if (Math.abs(d) < .002) return this.leanTo[i]; moves = true; return v + d * (1 - Math.exp(-step * 7)); });
      return moves;
    }
    draw() {
      const { gl, at } = this; if (!this.width) return;
      gl.viewport(0, 0, this.canvas.width, this.canvas.height);
      // None goes through the one below it, however they are on their way.
      let below = 0; const heights = [...NAMES, "x"].map((_, i) => (below = Math.max(below, i * THICK + this.up[i][0] + this.fall[i][0] * (.5 + i * .5))));
      gl.uniform2fv(at.plates, NAMES.flatMap((_, i) => [heights[i] + THICK / 2, Math.min(1, Math.max(0, this.out[i][0]))])); gl.uniform1f(at.glassAt, heights[5] + LETTER_THICK / 2);
      gl.uniform2f(at.middle, this.canvas.width * .5, GROUND * this.unit * this.scale); gl.uniform1f(at.tall, this.height / this.unit); gl.uniform1f(at.unit, this.unit * this.scale);
      gl.uniform1f(at.blur, Math.max(0, Math.log2(CELL / (.8 * this.unit * this.scale)) + .1)); gl.uniform2f(at.lean, ...this.lean); gl.uniform1f(at.glow, 1 - this.fall[0][0] ** 2);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    }
  };
})();
