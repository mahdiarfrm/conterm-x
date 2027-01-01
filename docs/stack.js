// What Conterm X is built on: thick plates, one for each project, with the X of
// clear glass on top. One that is pointed at slides out. It is a single picture
// of a small scene, drawn only when something in it has moved.
"use strict";
const Stack = (() => {
  const NAMES = ["tailscale", "lua", "neovim", "webkit", "ghostty"], CELL = 256;
  // In halves of a plate's side. The stairs of it leave each logo in sight.
  const THICK = .2, GAP = .34, STEP = .4, OUT = .9, LETTER_GAP = .98, LETTER_THICK = .26, TILT = .68, YAW = .52;
  // The icon's two strokes, whose side is 1024: the steel one and the violet one.
  const STROKES = ["M122 122H472V158C428 163 402 180 418 215L748 795C780 846 822 862 902 864V902H552V866C604 860 622 840 600 800L275 225C243 178 200 163 122 160Z",
    "M608 122H878V160C812 164 775 176 745 218L352 800C322 844 350 860 410 866V902H138V866C200 862 236 840 270 792L658 222C684 182 662 164 608 160Z"];

  const FRAGMENT = `#version 300 es
  precision highp float;
  uniform vec2 middle; uniform float unit, glassAt, glow, blur; uniform vec2 lean;
  /// Of each plate: how far it is out, its height, and how much it is the one.
  uniform vec3 plates[5]; uniform sampler2D letter, logos; out vec4 color;
  const float HALF = ${THICK / 2}, ROUND = .27, RIM = .03, C = ${Math.cos(TILT)}, S = ${Math.sin(TILT)}, A = ${Math.cos(YAW)}, B = ${Math.sin(YAW)};
  const vec3 RIGHT = vec3(A, 0., -B), UP = vec3(-S * B, C, -S * A), INTO = vec3(-C * B, -S, -C * A);
  /// The X is turned to who looks at it, and stands a little to the back.
  const mat2 TURN = mat2(A, B, -B, A); const vec2 BACK = vec2(.42, -.5);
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
      float up = plates[j].y - HALF - p.y; vec2 q = p.xz + lamp.xz / lamp.y * up - vec2(0., plates[j].x);
      light *= 1. - .62 * smoothstep(.06 + up * .55, -.06 - up * .55, plate2(q)) / (1. + up * .55);
    }
    return light;
  }
  vec4 stand(vec3 p, vec3 v, int i) {
    vec3 q = p - vec3(0., plates[i].y, plates[i].x); vec2 a = max(abs(q.xz) - (1. - ROUND), 0.);
    vec2 side = length(a) > 0. ? normalize(a) * sign(q.xz) : abs(q.x) > abs(q.z) ? vec2(sign(q.x), 0.) : vec2(0., sign(q.z));
    vec2 w = max(vec2(plate2(q.xz), abs(q.y) - HALF) + RIM, 0.);
    vec3 n = normalize(vec3(side.x * w.x, sign(q.y) * w.y + 1e-4, side.y * w.x));
    float top = smoothstep(.8, 1., n.y), one = plates[i].z, lit = max(dot(n, lamp), 0.);
    vec3 body = mix(vec3(.185, .182, .208), vec3(.33, .32, .375), one);
    // Satin: lighter towards the lamp.
    body *= 1. + .32 * top * (-q.x * .5 - q.z * .2);
    vec3 c = body * (.34 + 1.05 * lit) * mix(1., open(p, i), .9);
    c += vec3(.95, .95, 1.) * .085 * room(reflect(v, n)) * (1. - top * .8);
    // The logo lies in the plate, near the corner that is in front.
    vec2 at = (q.xz - vec2(-.5, .56)) / .34;
    if (top > .5 && max(abs(at.x), abs(at.y)) < 1.) {
      vec2 uv = at * .5 + .5;
      float ink = textureLod(logos, vec2((float(i) + uv.x) / 5., uv.y), blur).r;
      c = mix(c, vec3(.9, .9, .93) * (.42 + .5 * lit) * mix(1., open(p, i), .8) * (1. + .12 * one), ink);
    }
    if (i == 4 && top > .5) {
      // The glass keeps little of the light, and gives it its own colour.
      float up = glassAt - p.y; vec2 s = p.xz + lamp.xz / lamp.y * up; vec2 x = texture(letter, TURN * (s - BACK) * .39 + .5).rg;
      float in_ = smoothstep(.09, -.07, x.r), edge = exp(-pow((x.r + .05) * 22., 2.));
      c *= 1. - .5 * in_; c += in_ * mix(vec3(.04), vec3(.26, .12, .62), x.g) * .9 + edge * .05;
    }
    return vec4(c, 1.);
  }
  /// What a ray comes to that goes downwards: the plates from the top to the ground.
  vec4 under(vec3 o, vec3 v) {
    vec4 all = vec4(0.);
    for (int i = 4; i >= 0 && all.a < .996; i--) {
      vec3 c = vec3(0., plates[i].y, plates[i].x); float t = (c.y + HALF - o.y) / v.y, end = (c.y - HALF - o.y) / v.y;
      if (end < 0.) continue;
      t = max(t, 0.); float near = 1e3, at = t;
      for (int k = 0; k < 18 && t <= end; k++) {
        vec3 q = o + v * t - c; float d = solid(vec2(plate2(q.xz), abs(q.y) - HALF), RIM);
        if (d < near) { near = d; at = t; }
        if (d < .0008) break;
        t += d;
      }
      float cover = 1. - smoothstep(0., pixel, near);
      if (cover > 0.) all += (1. - all.a) * cover * stand(o + v * at, v, i);
    }
    // And the shadow on that.
    float t = (plates[0].y - .42 - o.y) / v.y; vec2 q = (o + v * t).xz - vec2(-.25, .25);
    all.a += (1. - all.a) * .5 * smoothstep(.75, -.8, plate2(q * .86));
    return all;
  }
  const float TALL = ${LETTER_THICK / 2}, BEND = .105;
  float glass(vec3 q) { return solid(vec2(texture(letter, TURN * q.xz * .39 + .5).r, abs(q.y) - TALL), BEND); }
  vec4 look(vec2 at, out float cover) {
    vec3 o = RIGHT * at.x + UP * at.y - INTO * 9., v = INTO;
    vec3 c = vec3(BACK.x, glassAt, BACK.y); float t = (glassAt + TALL - o.y) / v.y, end = (glassAt - TALL - o.y) / v.y, near = 1e3, hit = t;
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
    color = vec4(min(all.rgb, all.a), all.a) * glow * smoothstep(0., .34, middle.y / .45 / unit - gl_FragCoord.y / unit);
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
      // Each with where it is, how fast, and where to: out, and the height it comes from.
      this.out = NAMES.map(() => [0, 0, 0]); this.fall = [...NAMES, "x"].map(() => [calm ? 0 : 1, 0, calm ? 0 : 1]);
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
      this.unit = Math.min(this.width / 4.3, this.height / 5.3);
    }
    /// Where plate `i` lies: how far it is out to the front, and its height.
    rest(i) { return [STEP * (2 - i), (i - 2.25) * (THICK + GAP)]; }
    /// The plate at a place of the canvas. The one that is out is looked for where
    /// it is, and the rest where they belong, so that none comes and goes.
    find(x, y) {
      const a = (x - this.width / 2) / this.unit, b = (this.height * .55 - y) / this.unit, C = Math.cos(TILT), S = Math.sin(TILT), A = Math.cos(YAW), B = Math.sin(YAW);
      const on = (i, out) => {
        const [z, high] = this.rest(i), t = (high + THICK / 2 - C * b) / -S;
        return Math.max(Math.abs(A * a - S * B * b - C * B * t), Math.abs(-B * a - S * A * b - C * A * t - z - out)) < 1.04;
      };
      const now = NAMES.indexOf(this.one);
      if (now >= 0 && on(now, OUT)) return this.one;
      for (let i = NAMES.length - 1; i >= 0; i--) if (on(i, 0)) return NAMES[i];
      return null;
    }
    take(name) {
      if (name === this.one) return;
      this.one = name; this.out.forEach((o, i) => { o[2] = NAMES[i] === name ? 1 : 0; if (this.calm) [o[0], o[1]] = [o[2], 0]; });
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
      this.out.forEach(s => spring(s, 150, 20));
      // From the ground up, each a little softer than the one below.
      this.fall.forEach((s, i) => spring(s, 70 - i * 7, 15 - i * .7));
      this.lean = this.lean.map((v, i) => { const d = this.leanTo[i] - v; if (Math.abs(d) < .002) return this.leanTo[i]; moves = true; return v + d * (1 - Math.exp(-step * 7)); });
      return moves;
    }
    draw() {
      const { gl, at } = this; if (!this.width) return;
      gl.viewport(0, 0, this.canvas.width, this.canvas.height);
      const all = NAMES.flatMap((_, i) => { const [z, high] = this.rest(i), o = this.out[i][0]; return [z + o * OUT, high + this.fall[i][0] * (.5 + i * .42), Math.min(1, Math.max(0, o))]; });
      gl.uniform3fv(at.plates, all); gl.uniform1f(at.glassAt, this.rest(4)[1] + THICK / 2 + LETTER_GAP + LETTER_THICK / 2 + this.fall[5][0] * 3);
      gl.uniform2f(at.middle, this.canvas.width * .5, this.canvas.height * .45); gl.uniform1f(at.unit, this.unit * this.scale);
      gl.uniform1f(at.blur, Math.max(0, Math.log2(CELL / (.68 * this.unit * this.scale)) + .4)); gl.uniform2f(at.lean, ...this.lean); gl.uniform1f(at.glow, 1 - this.fall[0][0] ** 2);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    }
  };
})();
