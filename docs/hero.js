// The first screen: an X of steel balls that turns, comes apart into a cloud that
// circles, and is put together again, as the X or as a picture of the app. A
// picture is cut into tiles, and each tile is one point: flat while it is part
// of the picture, a ball while it is in the cloud or part of the X.
"use strict";
const Hero = (() => {
  // Tiles of the window and of the phone, each about as many as there are points.
  const WINDOW = [128, 74], PHONE = [70, 148], COUNT = PHONE[0] * PHONE[1];
  // Balls of the X: fewer, so that each can be seen. Tiles that share one become it.
  const BALLS = 2300, DEPTH = 150;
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

  // A way from one form to the next, in seconds: by `MIDDLE` all is in the cloud, whatever
  // it was, and at the end all of it stands.
  const MIDDLE = 2.1, END = 3.7;
  const VERTEX = `#version 300 es
  precision highp float;
  layout(location=0) in vec2 inWindow; layout(location=1) in vec3 inLetter; layout(location=2) in vec2 inPhone; layout(location=3) in vec4 chance;
  uniform vec2 view; uniform float scale, at, turned, pitch, wide, shown; uniform ivec2 way; uniform vec4 windowAt, phoneAt; uniform vec3 letterAt; uniform vec2 lean; uniform vec3 finger;
  uniform vec2 tiles[2];
  out float flatness; out float swell; out vec2 tile; out vec4 light; flat out int isAfter;
  float ease(float t) { t = clamp(t, 0., 1.); return t * t * t * (t * (t * 6. - 15.) + 10.); }
  mat2 turn(float a) { return mat2(cos(a), -sin(a), sin(a), cos(a)); }
  // Where a point is on the way between the letter and the cloud, as both turn
  // about their upright middle. In the letter's size, y upwards, z to the front.
  vec3 between(float loose) {
    float own = length(inLetter.xz), out_ = mix(.1, wide, pow(chance.x, .72)), far = mix(own, out_, loose);
    // The cloud has four arms, as the X has, which trail behind its middle.
    float arm = floor(chance.y * 4.) * 1.5708 - out_ * 1.5, stray = fract(chance.y * 4.) - .5; stray *= abs(stray) * 2.3;
    float start = atan(inLetter.z, inLetter.x), angle = start + turned + loose * (arm + stray - start);
    float high = (chance.z - .5) * 2.; high *= abs(high) * mix(.62, .1, out_ / wide);
    vec3 p = vec3(far * cos(angle), mix(inLetter.y, high, loose), far * sin(angle));
    p.xz = turn(lean.x) * p.xz; p.yz = turn(lean.y - loose * .45) * p.yz;
    return p;
  }
  void main() {
    bool after = at > ${MIDDLE}; int form = after ? way.y : way.x;
    vec4 box = form == 0 ? windowAt : phoneAt; vec2 in_ = form == 0 ? inWindow : inPhone;
    // The ends of the strokes and the rim of a picture leave first and are back last.
    float inner = form == 1 ? 1. - min(1., length(inLetter.xy) / 1.35) : 1. - length(in_ - .5) * 1.4;
    float loose = after ? 1. - ease((at - ${MIDDLE} - .3 * (1. - inner) - .15 * chance.w) / 1.05) : ease((at - (form == 1 ? .8 : .05) - .4 * inner - .15 * chance.w) / .72);
    vec3 p; float size, grain = letterAt.z * mix(.009, .026, pow(chance.w, 4.));
    if (form == 1) { p = between(loose); size = pitch * letterAt.z * 1.06; }
    else {
      vec2 flat_ = (box.xy + in_ * box.zw - letterAt.xy) / letterAt.z;
      p = mix(vec3(flat_.x, -flat_.y, 0.), between(1.), loose); size = box.z / tiles[form / 2].x;
    }
    float near = 1. / (1. - p.z * (form == 1 ? .16 : .16 * loose));
    size = mix(size, grain, smoothstep(0., .8, loose)) * near;
    vec2 place = letterAt.xy + vec2(p.x, -p.y) * letterAt.z * near;
    float round_ = form == 1 ? 1. : smoothstep(0., .22, loose);
    vec2 off = place - finger.xy; float far = length(off), push = finger.z * round_ * smoothstep(130., 0., far);
    place += off / max(far, 1.) * push * 36.; p.z += push * .5;
    gl_Position = vec4(place.x / view.x * 2. - 1., 1. - place.y / view.y * 2., -p.z * .3, 1.);
    flatness = 1. - round_; swell = 1. + flatness / (size * scale) * 1.5;
    gl_PointSize = size * scale * swell * shown;
    tile = in_; isAfter = after ? 1 : 0;
    // A light runs over the letter once it stands.
    float along = (inLetter.x + inLetter.y) * .5 + 1.5 - (at - ${END} + .5) * 1.9;
    light = vec4(form == 1 ? (1. - loose) * exp(-along * along * 9.) : 0., loose, p.z, chance.x);
  }`;
  const FRAGMENT = `#version 300 es
  precision highp float;
  in float flatness; in float swell; in vec2 tile; in vec4 light; flat in int isAfter;
  uniform sampler2D before_, after_; uniform vec2 cuts[2]; out vec4 color;
  void main() {
    vec2 p = gl_PointCoord * 2. - 1.;
    // A little larger than its place, or lines would show between two of them.
    vec4 cut = isAfter == 0 ? texture(before_, tile + p * .5 * swell / cuts[0]) : texture(after_, tile + p * .5 * swell / cuts[1]);
    vec2 q = max(abs(p) - flatness, 0.); float far = length(q) / max(1. - flatness, .001);
    float cover = flatness > .995 ? 1. : clamp((1. - far) / fwidth(far) + .5, 0., 1.);
    vec3 n = vec3(p.x, -p.y, sqrt(max(0., 1. - min(dot(p, p), 1.))));
    // Brushed steel in a white room: lit from the upper left, dark towards its rim.
    vec3 lamp = normalize(vec3(-.42, .62, .66)); float lit = max(dot(n, lamp), 0.), rim = pow(1. - n.z, 2.);
    vec3 metal = mix(vec3(.13, .13, .15), vec3(.86, .86, .88), pow(lit, 1.25)) + vec3(.2) * rim * smoothstep(.1, -.9, n.y);
    metal *= .5 + .5 * smoothstep(-.45, .35, light.z);
    float shine = pow(max(dot(n, normalize(lamp + vec3(0., 0., 1.))), 0.), 42.); metal += shine * .75 + light.x * vec3(.34, .34, .36);
    // What is far away in the cloud goes over into the ground.
    metal = mix(metal, vec3(.9, .9, .91), light.y * smoothstep(.35, -1.5, light.z) * .82);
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

  const X = { kind: 1 };
  return class {
    static X = X;
    /// `places()` says where the three kinds of form stand, in points of the canvas.
    constructor(canvas, places) {
      const gl = canvas.getContext("webgl2", { alpha: false, antialias: true, powerPreference: "low-power" });
      if (!gl) throw new Error("no WebGL");
      // It begins as the cloud that becomes the X.
      Object.assign(this, { canvas, gl, places, from: X, to: X, next: null, at: MIDDLE - .5, finger: [0, 0, 0], reach: 0, lean: [0, 0], shown: 0 });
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
      this.resize();
    }
    /// A form that is a picture: `kind` 0 for one of a window, 2 for one of the iPhone.
    form(kind, picture) {
      const gl = this.gl, texture = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, texture); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, picture);
      for (const [k, v] of [[gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE], [gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
      gl.generateMipmap(gl.TEXTURE_2D);
      return { kind, texture };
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
    get stands() { return this.at >= END && !this.next; }
    /// Goes to a form. What is still in the cloud goes there at once; what is on
    /// its way out of it arrives first, sooner than it would.
    go(form, atOnce = false) {
      if (atOnce) Object.assign(this, { from: form, to: form, next: null, at: END + 9 });
      else if (this.at < MIDDLE) this.to = form;
      else if (this.at < END) this.next = form;
      else this.begin(form);
    }
    begin(form) { Object.assign(this, { from: this.to, to: form, next: null, at: 0 }); }
    draw(now, step) {
      const { gl, beads: b, ground, places: ask } = this, at = ask();
      this.at += step * (this.next ? 2 : 1); this.shown = step ? Math.min(1, this.shown + step * 1.6) : 1;
      if (this.next && this.at >= END) this.begin(this.next);
      const near = 1 - Math.exp(-step * 5), ease = t => { t = Math.min(1, Math.max(0, t)); return t * t * t * (t * (t * 6 - 15) + 10); };
      this.reach += (this.finger[2] - this.reach) * near;
      this.lean = this.lean.map((v, i) => v + ((this.finger[2] ? (this.finger[i] / (i ? this.height : this.width) - .5) : 0) - v) * near);
      const r = at.letter[2], stand = { 0: at.window, [X.kind]: [at.letter[0] - r, at.letter[1] - r, 2 * r, 2 * r], 2: at.phone };
      const share = ease((this.at - .5) / 2.6), box = stand[this.from.kind].map((v, i) => v + (stand[this.to.kind][i] - v) * share);
      const cloud = ease(this.at / 1.6) * (1 - ease((this.at - MIDDLE) / 1.6));
      gl.viewport(0, 0, this.canvas.width, this.canvas.height);
      gl.disable(gl.DEPTH_TEST); gl.disable(gl.SAMPLE_ALPHA_TO_COVERAGE); gl.useProgram(ground.p);
      gl.uniform2f(ground.view, this.width, this.height); gl.uniform1f(ground.scale, this.scale);
      gl.uniform4f(ground.shadow, box[0] + box[2] / 2, box[1] + box[3] + 14, box[2] * .56, 34 + box[3] * .05); gl.uniform1f(ground.weight, .34 * (1 - .7 * cloud) * this.shown);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
      gl.clear(gl.DEPTH_BUFFER_BIT); gl.enable(gl.DEPTH_TEST); gl.depthFunc(gl.LEQUAL); gl.enable(gl.SAMPLE_ALPHA_TO_COVERAGE); gl.useProgram(b.p);
      gl.uniform2f(b.view, this.width, this.height); gl.uniform1f(b.scale, this.scale); gl.uniform1f(b.at, this.at);
      gl.uniform2i(b.way, this.from.kind, this.to.kind); gl.uniform4f(b.windowAt, ...at.window); gl.uniform4f(b.phoneAt, ...at.phone); gl.uniform3f(b.letterAt, ...at.letter);
      // Three times round on each way, and a little to and fro as it stands.
      gl.uniform1f(b.turned, ease(this.at / (END + .5)) * 6 * Math.PI + Math.sin(now * .6) * .24);
      gl.uniform2f(b.lean, this.lean[0] * .9, .1 + this.lean[1] * .5); gl.uniform1f(b.pitch, this.pitch); gl.uniform1f(b.wide, Math.min(2.3, this.width * .47 / r));
      gl.uniform3f(b.finger, this.finger[0], this.finger[1], this.reach); gl.uniform2fv(b.tiles, [...WINDOW, ...PHONE]);
      [[this.from, b.before_], [this.to, b.after_]].forEach(([form, place], i) => { gl.activeTexture(gl.TEXTURE0 + i); gl.bindTexture(gl.TEXTURE_2D, form.texture ?? null); gl.uniform1i(place, i); });
      gl.uniform2fv(b.cuts, [this.from, this.to].flatMap(f => f.kind === 2 ? PHONE : WINDOW));
      gl.uniform1f(b.shown, this.shown);
      gl.drawArrays(gl.POINTS, 0, COUNT);
    }
  };
})();
