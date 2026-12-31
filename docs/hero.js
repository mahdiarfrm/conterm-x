// The first screen: a window that is closed, falls into beads, gathers as the X
// while its shell runs on, and comes back on the iPhone. The pictures are cut
// into tiles, and each tile is one point: flat while it is part of a picture,
// a ball while it is on its way or part of the X.
"use strict";
const Hero = (() => {
  // Tiles of the window and of the phone, each about as many as there are points.
  const WINDOW = [128, 74], PHONE = [70, 148], COUNT = PHONE[0] * PHONE[1];
  // Balls of the X: fewer, so that each can be seen. Tiles that share one become it.
  const BALLS = 2300, DEPTH = 150;
  // The two strokes, as in the icon, whose side is 1024.
  const STROKES = ["M122 122H472V158C428 163 402 180 418 215L748 795C780 846 822 862 902 864V902H552V866C604 860 622 840 600 800L275 225C243 178 200 163 122 160Z",
    "M608 122H878V160C812 164 775 176 745 218L352 800C322 844 350 860 410 866V902H138V866C200 862 236 840 270 792L658 222C684 182 662 164 608 160Z"];

  /// The surface of the X, `count` points of it: [x, y, z, share of the thin stroke].
  function letter(count) {
    const g = document.createElement("canvas").getContext("2d"), paths = STROKES.map(d => new Path2D(d));
    const inside = (x, y) => paths.some(p => g.isPointInPath(p, x, y));
    const at = pitch => {
      const rows = Math.round(780 / pitch), layers = Math.round(DEPTH / pitch), flat = [];
      for (let row = 0; row <= rows; row++) {
        const y = 125 + 774 * row / rows, spans = []; let from = null;
        for (let x = 100; x <= 924; x += 2) {
          const is = inside(x, y);
          if (is && from === null) from = x;
          if (!is && from !== null) { spans.push([from, x - 2]); from = null; }
        }
        for (const [a, b] of spans) {
          const n = Math.max(1, Math.round((b - a - pitch * .8) / pitch));
          for (let i = 0; i <= n; i++) {
            const x = a + pitch * .4 + (b - a - pitch * .8) * i / n;
            flat.push([x, y, i === 0 || i === n || !inside(x, y - pitch) || !inside(x, y + pitch)]);
          }
        }
      }
      const all = [];
      for (let k = 0; k <= layers; k++) for (const [x, y, edge] of flat)
        if (edge || k === 0 || k === layers) all.push([(x - 512) / 390, (512 - y) / 390, (k / layers - .5) * DEPTH / 390, g.isPointInPath(paths[1], x, y) ? 1 : 0]);
      return all;
    };
    let low = 9, high = 50, best = at(high);
    for (let i = 0; i < 9; i++) { const mid = (low + high) / 2, all = at(mid); if (all.length > count) low = mid; else { high = mid; best = all; } }
    return { points: best, pitch: high / 390 };
  }

  const VERTEX = `#version 300 es
  precision highp float;
  layout(location=0) in vec2 inWindow; layout(location=1) in vec4 inLetter; layout(location=2) in vec2 inPhone; layout(location=3) in vec4 chance;
  uniform vec2 view; uniform float scale, time, since; uniform ivec2 way; uniform vec4 windowAt, phoneAt; uniform vec3 letterAt; uniform vec2 turn; uniform float pitch; uniform vec3 finger;
  uniform vec2 tiles[2];
  out float flatness; out float swell; out vec2 tile; out vec3 light; flat out int picture;
  // Where a point is in one of the three forms: place and depth, and its size.
  vec4 form(int which) {
    if (which == 1) {
      vec3 p = inLetter.xyz; float a = turn.x, b = turn.y;
      p.xz = mat2(cos(a), -sin(a), sin(a), cos(a)) * p.xz;
      p.yz = mat2(cos(b), -sin(b), sin(b), cos(b)) * p.yz;
      float near = 1. / (1. - p.z * .16);
      return vec4(letterAt.xy + vec2(p.x, -p.y) * letterAt.z * near, p.z, pitch * letterAt.z * near * 1.06);
    }
    vec4 box = which == 0 ? windowAt : phoneAt; vec2 at = which == 0 ? inWindow : inPhone;
    return vec4(box.xy + at * box.zw, 0., box.z / tiles[which / 2].x);
  }
  float ease(float t) { return t < .5 ? 4. * t * t * t : 1. - pow(2. - 2. * t, 3.) / 2.; }
  void main() {
    vec4 a = form(way.x), b = form(way.y);
    // Closing begins at the red button; the way back begins at the top.
    float wait = way.x == 0 ? distance(a.xy, windowAt.xy) / windowAt.z * .95 : way.x == 1 ? (a.y - letterAt.y + letterAt.z) / letterAt.z * .3 : distance(a.xy, phoneAt.xy + phoneAt.zw * .5) / phoneAt.w * .7;
    float t = clamp((since - wait - chance.x * .28) / (1. + chance.y * .45), 0., 1.), e = ease(t), air = sin(3.14159 * e);
    vec4 p = mix(a, b, e);
    float bend = (chance.z - .5) * 2.;
    p.xy += air * vec2(cos(chance.w * 6.283 + e * 3.), sin(chance.w * 6.283 + e * 2.)) * (18. + 90. * chance.z * chance.z) * vec2(1., .8);
    p.y += air * 46. * bend; p.z += air * bend * .9;
    float round_ = way.x == 1 && way.y == 1 ? 1. : max(way.x == 1 ? 1. - smoothstep(.72, 1., t) : smoothstep(0., .3, t), 0.);
    if (way.x != 1 && way.y != 1) round_ = smoothstep(0., .3, t) * (1. - smoothstep(.72, 1., t));
    if (way.x == way.y && way.x != 1) round_ = 0.;
    if (way.y == 1 && way.x != 1) round_ = smoothstep(0., .3, t);
    // In the air the balls are smaller than their tiles, so that they part.
    p.w *= 1. - .3 * air;
    vec2 off = p.xy - finger.xy; float far = length(off), push = finger.z * round_ * smoothstep(120., 0., far);
    p.xy += off / max(far, 1.) * push * 34.; p.z += push * .5;
    gl_Position = vec4(p.x / view.x * 2. - 1., 1. - p.y / view.y * 2., -p.z * .4, 1.);
    flatness = 1. - round_; swell = 1. + flatness / (p.w * scale) * 1.5;
    gl_PointSize = p.w * scale * swell;
    bool ends = t > .5; picture = ends ? way.y : way.x; if (picture == 1) picture = ends ? way.x : way.y;
    tile = picture == 0 ? inWindow : inPhone;
    // The thin stroke is violet, as in the logo, and a light runs along it.
    float run = fract(time * .16) * 3.6 - 1.8, along = inLetter.y - run;
    float glow = inLetter.w * (.34 + .66 * exp(-along * along * 7.)) * (way.y == 1 ? smoothstep(.8, 1., t) : way.x == 1 ? 1. - smoothstep(0., .3, t) : 0.);
    light = vec3(glow, chance.x, p.z);
  }`;
  const FRAGMENT = `#version 300 es
  precision highp float;
  in float flatness; in float swell; in vec2 tile; in vec3 light; flat in int picture;
  uniform sampler2D windowPicture, phonePicture; uniform vec2 tiles[2]; out vec4 color;
  void main() {
    vec2 p = gl_PointCoord * 2. - 1.;
    // A little larger than its place, or lines would show between two of them.
    vec4 cut = picture == 0 ? texture(windowPicture, tile + p * .5 * swell / tiles[0]) : texture(phonePicture, tile + p * .5 * swell / tiles[1]);
    vec2 q = max(abs(p) - flatness, 0.); float far = length(q) / max(1. - flatness, .001);
    float cover = flatness > .995 ? 1. : clamp((1. - far) / fwidth(far) + .5, 0., 1.);
    vec3 n = vec3(p.x, -p.y, sqrt(max(0., 1. - min(dot(p, p), 1.))));
    // Brushed steel in a white room: lit from the upper left, dark towards its rim.
    vec3 lamp = normalize(vec3(-.42, .62, .66)); float lit = max(dot(n, lamp), 0.), rim = pow(1. - n.z, 2.);
    vec3 metal = mix(vec3(.13, .13, .15), vec3(.86, .86, .88), pow(lit, 1.25)) + vec3(.2) * rim * smoothstep(.1, -.9, n.y);
    metal *= .5 + .5 * smoothstep(-.45, .35, light.z);
    float shine = pow(max(dot(n, normalize(lamp + vec3(0., 0., 1.))), 0.), 42.); metal += shine * .75;
    vec3 violet = mix(vec3(.17, .05, .5), vec3(.62, .4, 1.), pow(lit, 1.1)) + shine * .6;
    metal = mix(metal, violet, clamp(light.x * 1.15, 0., 1.));
    vec3 c = mix(metal, cut.rgb / max(cut.a, .001), smoothstep(0., .55, flatness));
    float a = cover * mix(1., cut.a, flatness);
    if (a < .02) discard;
    color = vec4(c, a);
  }`;
  // The ground behind it, with the shadow of what stands there.
  const GROUND = `#version 300 es
  precision highp float;
  uniform vec2 view; uniform float scale; uniform vec4 shadow; uniform float weight; out vec4 color;
  void main() {
    vec2 p = vec2(gl_FragCoord.x / scale, view.y - gl_FragCoord.y / scale), u = p / view;
    float c = mix(.985, .86, smoothstep(.0, 1.1, length((u - vec2(.5, .36)) * vec2(.95, 1.05))));
    vec2 q = (p - shadow.xy) / shadow.zw; c -= weight * exp(-dot(q, q) * 2.2);
    c += (fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233))) * 43758.5453) - .5) / 160.;
    color = vec4(vec3(c, c, c + .004), 1.);
  }`;

  return class {
    /// `places()` says where the three forms stand, in points of the canvas.
    constructor(canvas, pictures, places) {
      const gl = canvas.getContext("webgl2", { alpha: false, antialias: true, powerPreference: "low-power" });
      if (!gl) throw new Error("no WebGL");
      Object.assign(this, { canvas, gl, places, from: 0, to: 0, begun: -9, finger: [0, 0, 0], reach: 0, lean: [0, 0], weight: 1 });
      const program = (v, f) => {
        const p = gl.createProgram();
        for (const [kind, text] of [[gl.VERTEX_SHADER, v], [gl.FRAGMENT_SHADER, f]]) {
          const s = gl.createShader(kind); gl.shaderSource(s, text); gl.compileShader(s); gl.attachShader(p, s);
          if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
        }
        gl.linkProgram(p);
        return new Proxy({ p }, { get: (o, k) => k === "p" ? o.p : o[k] ??= gl.getUniformLocation(p, k) });
      };
      this.beads = program(VERTEX, FRAGMENT);
      this.ground = program("#version 300 es\nvoid main() { gl_Position = vec4(vec2(gl_VertexID & 1, gl_VertexID >> 1) * 4. - 1., .999, 1.); }", GROUND);
      this.fill();
      pictures.forEach((picture, i) => {
        gl.activeTexture(gl.TEXTURE0 + i); gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
        gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, picture);
        for (const [k, v] of [[gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE], [gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
        gl.generateMipmap(gl.TEXTURE_2D);
      });
      this.resize();
    }
    fill() {
      const gl = this.gl, { points, pitch } = letter(BALLS); this.pitch = pitch;
      const grid = ([w, h]) => Array.from({ length: COUNT }, (_, i) => { const n = i % (w * h); return [(n % w + .5) / w, (Math.floor(n / w) + .5) / h]; });
      // Points keep to their side on the way from one form to the next.
      const loose = list => list.map(p => [p, p[0] + (Math.random() - .5) * .35]).sort((a, b) => a[1] - b[1]).map(p => p[0]);
      const x = Array.from({ length: COUNT }, (_, i) => points[i % points.length]);
      const columns = [loose(grid(WINDOW)), loose(x), loose(grid(PHONE)), x.map(() => [Math.random(), Math.random(), Math.random(), Math.random()])];
      columns.forEach((list, i) => {
        gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(list.flat()), gl.STATIC_DRAW);
        gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, list[0].length, gl.FLOAT, false, 0, 0);
      });
    }
    resize() {
      const { canvas } = this, scale = this.scale = Math.min(2, devicePixelRatio || 1);
      this.width = canvas.clientWidth; this.height = canvas.clientHeight;
      canvas.width = Math.round(this.width * scale); canvas.height = Math.round(this.height * scale);
    }
    /// Goes to a form: 0 the window, 1 the X, 2 the phone.
    go(form, now, atOnce = false) { this.from = atOnce ? form : this.to; this.to = form; this.begun = atOnce ? now - 9 : now; }
    draw(now, step) {
      const { gl, beads: b, ground, places: ask } = this, at = ask(), since = now - this.begun;
      const near = 1 - Math.exp(-step * 5);
      this.reach += (this.finger[2] - this.reach) * near;
      this.lean = this.lean.map((v, i) => v + ((this.finger[2] ? (this.finger[i] / (i ? this.height : this.width) - .5) : 0) - v) * near);
      const stand = [at.window, [at.letter[0] - at.letter[2], at.letter[1] - at.letter[2], 2 * at.letter[2], 2 * at.letter[2]], at.phone], share = Math.min(1, Math.max(0, (since - .3) / 1.5));
      const box = stand[this.from].map((v, i) => v + (stand[this.to][i] - v) * share), dip = 1 - .75 * Math.sin(Math.PI * share);
      gl.viewport(0, 0, this.canvas.width, this.canvas.height);
      gl.disable(gl.DEPTH_TEST); gl.disable(gl.SAMPLE_ALPHA_TO_COVERAGE); gl.useProgram(ground.p);
      gl.uniform2f(ground.view, this.width, this.height); gl.uniform1f(ground.scale, this.scale);
      gl.uniform4f(ground.shadow, box[0] + box[2] / 2, box[1] + box[3] + 14, box[2] * .56, 34 + box[3] * .05); gl.uniform1f(ground.weight, .34 * dip);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
      gl.clear(gl.DEPTH_BUFFER_BIT); gl.enable(gl.DEPTH_TEST); gl.depthFunc(gl.LEQUAL); gl.enable(gl.SAMPLE_ALPHA_TO_COVERAGE); gl.useProgram(b.p);
      gl.uniform2f(b.view, this.width, this.height); gl.uniform1f(b.scale, this.scale); gl.uniform1f(b.time, now); gl.uniform1f(b.since, since);
      gl.uniform2i(b.way, this.from, this.to); gl.uniform4f(b.windowAt, ...at.window); gl.uniform4f(b.phoneAt, ...at.phone); gl.uniform3f(b.letterAt, ...at.letter);
      gl.uniform2f(b.turn, Math.sin(now * .45) * .42 + this.lean[0] * .9, .1 + this.lean[1] * .5); gl.uniform1f(b.pitch, this.pitch);
      gl.uniform3f(b.finger, this.finger[0], this.finger[1], this.reach); gl.uniform2fv(b.tiles, [...WINDOW, ...PHONE]);
      gl.uniform1i(b.windowPicture, 0); gl.uniform1i(b.phonePicture, 1);
      gl.drawArrays(gl.POINTS, 0, COUNT);
    }
  };
})();
