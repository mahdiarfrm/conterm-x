// The first screen: an X of steel beads. Threads run into the ends of its strokes
// from both sides, with something on its way along them now and then. From time
// to time it comes apart into a cloud that turns, and is put together again.
"use strict";
const Hero = (() => {
  const BALLS = 9000, DEPTH = 150, LINES = 104, BEADS = 260;
  // The two strokes, as in the icon, whose side is 1024.
  const STROKES = ["M122 122H472V158C428 163 402 180 418 215L748 795C780 846 822 862 902 864V902H552V866C604 860 622 840 600 800L275 225C243 178 200 163 122 160Z",
    "M608 122H878V160C812 164 775 176 745 218L352 800C322 844 350 860 410 866V902H138V866C200 862 236 840 270 792L658 222C684 182 662 164 608 160Z"];

  /// The surface of the X, `count` points of it: [x, y, z].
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
        if (edge || k === 0 || k === layers) all.push([(x - 512) / 390, (512 - y) / 390, (k / layers - .5) * DEPTH / 390]);
      return all;
    };
    let low = 9, high = 50, best = at(high);
    for (let i = 0; i < 9; i++) { const mid = (low + high) / 2, all = at(mid); if (all.length > count) low = mid; else { high = mid; best = all; } }
    return { points: best, pitch: high / 390 };
  }

  // Seconds of coming apart: by `MIDDLE` all is in the cloud, at the end all of it
  // stands, and it does so for a while.
  const MIDDLE = 2.5, END = 4.8, STAY = 8;
  const SHARED = `
  precision highp float;
  uniform vec2 view, lean; uniform float scale, at, now, turned, shown; uniform vec3 letterAt, finger;
  float ease(float t) { t = clamp(t, 0., 1.); return t * t * t * (t * (t * 6. - 15.) + 10.); }
  mat2 turn(float a) { return mat2(cos(a), -sin(a), sin(a), cos(a)); }
  // What the pointer comes near to gives way.
  vec2 aside(vec2 place, float wide, float much) {
    vec2 off = place - finger.xy; float far = length(off);
    return off / max(far, 1.) * finger.z * smoothstep(wide, 0., far) * much;
  }
  vec4 seen(vec2 place, float z) { return vec4(place.x / view.x * 2. - 1., 1. - place.y / view.y * 2., -z * .3, 1.); }`;
  const VERTEX = `#version 300 es
  ${SHARED}
  layout(location=0) in vec3 inLetter; layout(location=1) in vec4 chance;
  uniform float pitch, wide; out vec4 light;
  void main() {
    // The ends of the strokes leave first and are back last.
    float inner = 1. - min(1., length(inLetter.xy) / 1.35);
    float loose = at > ${MIDDLE.toFixed(2)} ? 1. - ease((at - ${MIDDLE.toFixed(2)} - .45 * (1. - inner) - .2 * chance.w) / 1.6) : ease((at - .5 * inner - .2 * chance.w) / 1.5);
    float own = length(inLetter.xz), out_ = mix(.1, wide, pow(chance.x, .72)), far = mix(own, out_, loose);
    // The cloud has four arms, as the X has, which trail behind its middle.
    float arm = floor(chance.y * 4.) * 1.5708 - out_ * 1.5, stray = fract(chance.y * 4.) - .5; stray *= abs(stray) * 2.3;
    float start = atan(inLetter.z, inLetter.x), angle = start + turned + loose * (arm + stray - start);
    float high = (chance.z - .5) * 2.; high *= abs(high) * mix(.5, .08, out_ / wide);
    vec3 p = vec3(far * cos(angle), mix(inLetter.y, high, loose), far * sin(angle));
    p.xz = turn(lean.x) * p.xz; p.yz = turn(lean.y - loose * .45) * p.yz;
    float near = 1. / (1. - p.z * .16), size = mix(pitch * 1.06, mix(.008, .022, pow(chance.w, 4.)), smoothstep(0., .8, loose)) * letterAt.z * near;
    vec2 place = letterAt.xy + vec2(p.x, -p.y) * letterAt.z * near; place += aside(place, 120., 30.);
    gl_Position = seen(place, p.z); gl_PointSize = max(size * scale, 1.5) * shown;
    // What arrives by the threads goes on to the middle as light.
    float comes = pow(.5 + .5 * sin(length(inLetter.xy) * 4.2 + now * 1.3), 14.);
    light = vec4((1. - loose) * comes * .55, loose, p.z, 0.);
  }`;
  const FRAGMENT = `#version 300 es
  precision highp float;
  in vec4 light; out vec4 color;
  void main() {
    vec2 p = gl_PointCoord * 2. - 1.; float far = length(p), cover = clamp((1. - far) / fwidth(far) + .5, 0., 1.);
    vec3 n = vec3(p.x, -p.y, sqrt(max(0., 1. - min(dot(p, p), 1.))));
    // Brushed steel in a white room: lit from the upper left, dark towards its rim.
    vec3 lamp = normalize(vec3(-.42, .62, .66)); float lit = max(dot(n, lamp), 0.), rim = pow(1. - n.z, 2.);
    vec3 metal = mix(vec3(.13, .13, .15), vec3(.86, .86, .88), pow(lit, 1.25)) + vec3(.2) * rim * smoothstep(.1, -.9, n.y);
    metal *= .5 + .5 * smoothstep(-.45, .35, light.z);
    metal += pow(max(dot(n, normalize(lamp + vec3(0., 0., 1.))), 0.), 42.) * .75 + light.x * vec3(.34, .34, .36);
    // What is far away in the cloud goes over into the ground.
    metal = mix(metal, vec3(.9, .9, .91), light.y * smoothstep(.35, -1.5, light.z) * .82);
    if (cover < .02) discard;
    color = vec4(metal, cover);
  }`;
  // Four ribbons of threads, one to each end of the X, that turn slowly about themselves.
  const THREADS = `#version 300 es
  ${SHARED}
  uniform int beads; uniform float room, parted; out float ink;
  float dice(float n) { return fract(sin(n * 127.1) * 43758.5453); }
  void main() {
    int line = gl_VertexID / beads; float own = float(line), arm = float(line % 4), across = (float(line / 4) + .5) / ${(LINES / 4).toFixed(1)} - .5;
    vec2 way = vec2(arm < 2. ? -1. : 1., mod(arm, 2.) < 1. ? 1. : -1.);
    float pace = .7 + .6 * dice(own), s = fract((float(gl_VertexID % beads) + .5) / float(beads) + now * .012 * pace), g = ease(s);
    // The end of a stroke, as the X stands now. While that is apart they end in the air.
    vec3 tip = vec3(way.x * .99, way.y * .95, 0.); tip.xz = turn(lean.x + turned) * tip.xz;
    tip = mix(tip, vec3(way.x * 1.25, way.y * .5, 0.), parted);
    float r = letterAt.z, from = way.x * (view.x * .5 + 24.), twist = (1. - s) * 2.4 + now * .15 + arm * 1.9;
    float spread = mix(room * .46, r * mix(.085, .5, parted), g) * across;
    vec2 place = vec2(mix(from, tip.x * r, s), -mix(way.y * room * (.27 + .03 * sin(now * .17 + arm)), tip.y * r, g));
    place.y += spread * cos(twist) + sin(s * 5. - now * .45 + arm * 2.1 + across * 1.2) * room * .03 * (1. - g); place += letterAt.xy;
    float deep = sin(twist) * across * 2. * (1. - g);
    place += aside(place, 150., 42. * (1. - g * .7));
    // Something on its way to the X: a dot with a tail.
    float sent = fract(now * .1 * pace + dice(own + 31.)) * 1.3 - .1, behind = (sent - s) * abs(from - tip.x * r);
    float news = dice(own + 7.) < .42 && behind > 0. ? exp(-behind / 26.) : 0.;
    ink = (mix(.34, .6, .5 + .5 * deep) + .5 * news) * smoothstep(0., .1, s) * (1. - smoothstep(mix(.975, .35, parted), 1., s));
    gl_Position = seen(place, 0.); gl_PointSize = (mix(1.5, 2.3, .5 + .5 * deep) + 2.4 * news * news) * scale * shown;
  }`;
  const THREAD = `#version 300 es
  precision highp float;
  in float ink; out vec4 color;
  void main() { float far = length(gl_PointCoord * 2. - 1.); color = vec4(vec3(.1, .1, .12), ink * clamp((1. - far) / fwidth(far) + .5, 0., 1.)); }`;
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
    /// `places()` says where the X stands, [x, y, half its height], and how high the
    /// room is that the threads have.
    constructor(canvas, places) {
      const gl = canvas.getContext("webgl2", { alpha: false, antialias: true, powerPreference: "low-power" });
      if (!gl) throw new Error("no WebGL");
      // It begins as the cloud that becomes the X.
      Object.assign(this, { canvas, gl, places, at: MIDDLE - .4, finger: [0, 0, 0], reach: 0, lean: [0, 0], shown: 0 });
      const program = (v, f) => {
        const p = gl.createProgram();
        for (const [kind, text] of [[gl.VERTEX_SHADER, v], [gl.FRAGMENT_SHADER, f]]) {
          const s = gl.createShader(kind); gl.shaderSource(s, text); gl.compileShader(s); gl.attachShader(p, s);
          if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
        }
        gl.linkProgram(p);
        return new Proxy({ p }, { get: (o, k) => k === "p" ? o.p : o[k] ??= gl.getUniformLocation(p, k) });
      };
      this.beads = program(VERTEX, FRAGMENT); this.threads = program(THREADS, THREAD);
      this.ground = program("#version 300 es\nvoid main() { gl_Position = vec4(vec2(gl_VertexID & 1, gl_VertexID >> 1) * 4. - 1., .999, 1.); }", GROUND);
      const { points, pitch } = letter(BALLS); this.pitch = pitch; this.count = points.length;
      this.letter = gl.createVertexArray(); this.none = gl.createVertexArray(); gl.bindVertexArray(this.letter);
      [points, points.map(() => [Math.random(), Math.random(), Math.random(), Math.random()])].forEach((list, i) => {
        gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer()); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(list.flat()), gl.STATIC_DRAW);
        gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, list[0].length, gl.FLOAT, false, 0, 0);
      });
      this.resize();
    }
    resize() {
      const { canvas } = this, scale = this.scale = Math.min(2, devicePixelRatio || 1);
      this.width = canvas.clientWidth; this.height = canvas.clientHeight;
      canvas.width = Math.round(this.width * scale); canvas.height = Math.round(this.height * scale);
    }
    /// Comes apart now, if it stands.
    part() { if (this.at >= END) this.at = 0; }
    /// As it is when nothing moves.
    stand() { this.at = END + STAY / 2; this.shown = 1; }
    draw(now, step) {
      const { gl, ground } = this, { letter: place, room } = this.places();
      this.at += step; if (this.at > END + STAY) this.at = 0;
      if (step) this.shown = Math.min(1, this.shown + step * 1.4);
      const near = 1 - Math.exp(-step * 5), ease = t => { t = Math.min(1, Math.max(0, t)); return t * t * t * (t * (t * 6 - 15) + 10); };
      this.reach += (this.finger[2] - this.reach) * near;
      this.lean = this.lean.map((v, i) => v + ((this.finger[2] ? (this.finger[i] / (i ? this.height : this.width) - .5) : 0) - v) * near);
      const parted = ease(this.at / 1.8) * (1 - ease((this.at - MIDDLE - .2) / 1.9)), r = place[2];
      gl.viewport(0, 0, this.canvas.width, this.canvas.height); gl.bindVertexArray(this.none);
      gl.disable(gl.DEPTH_TEST); gl.disable(gl.SAMPLE_ALPHA_TO_COVERAGE); gl.useProgram(ground.p);
      gl.uniform2f(ground.view, this.width, this.height); gl.uniform1f(ground.scale, this.scale);
      gl.uniform4f(ground.shadow, place[0], place[1] + r * 1.12, r * 1.1, 22 + r * .1); gl.uniform1f(ground.weight, .26 * (1 - .8 * parted) * this.shown);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
      // Twice round as it is apart, and a little to and fro as it stands.
      const sway = Math.sin(now * .5) * .26;
      const shared = (p, turned) => {
        gl.useProgram(p.p); gl.uniform2f(p.view, this.width, this.height); gl.uniform1f(p.scale, this.scale); gl.uniform1f(p.at, this.at); gl.uniform1f(p.now, now); gl.uniform1f(p.shown, this.shown);
        gl.uniform3f(p.letterAt, ...place); gl.uniform3f(p.finger, this.finger[0], this.finger[1], this.reach); gl.uniform2f(p.lean, this.lean[0] * .8, .08 + this.lean[1] * .4); gl.uniform1f(p.turned, turned);
      };
      const t = this.threads, beads = Math.round(Math.min(BEADS, Math.max(30, (this.width / 2 - r) / 3.1)));
      shared(t, sway); gl.uniform1i(t.beads, beads); gl.uniform1f(t.room, room); gl.uniform1f(t.parted, parted);
      gl.enable(gl.BLEND); gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA); gl.drawArrays(gl.POINTS, 0, beads * LINES); gl.disable(gl.BLEND);
      const b = this.beads; gl.bindVertexArray(this.letter); shared(b, ease(this.at / (END + .4)) * 4 * Math.PI + sway);
      gl.uniform1f(b.pitch, this.pitch); gl.uniform1f(b.wide, Math.min(1.75, this.width * .44 / r));
      gl.clear(gl.DEPTH_BUFFER_BIT); gl.enable(gl.DEPTH_TEST); gl.depthFunc(gl.LEQUAL); gl.enable(gl.SAMPLE_ALPHA_TO_COVERAGE);
      gl.drawArrays(gl.POINTS, 0, this.count);
    }
  };
})();
