/* Loose sheets of paper, out of focus and full of grain. They drift, and the voice of a mascot
   runs through them in waves. Without WebGL, the plain colour of the panel stays. */

// The ground, the sheets, and the two light ones.
const inks = {
  calm: ['#1b4152', '#29637a', '#143443', '#235468', '#5f98a6', '#c9b998'],
  listening: ['#6a420f', '#8f5d15', '#4b2d09', '#7c4e12', '#c08a2e', '#e2bd77'],
  thinking: ['#214b36', '#2d6547', '#163627', '#285a3f', '#5c8f5c', '#bdb67e'],
  happy: ['#55203c', '#743050', '#391328', '#642846', '#a9567a', '#d6957f'],
  slate: ['#292d52', '#3f457c', '#1b1e3b', '#353a6a', '#767ab0', '#bf8875'],
  rust: ['#742716', '#9c391f', '#4c160b', '#87301b', '#c9683f', '#e0b089'],
}
const rgb = hex => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255)
const count = 14

const vertex = '#version 300 es\nin vec2 at; void main() { gl_Position = vec4(at, 0, 1); }'
const fragment = `#version 300 es
precision highp float;
uniform vec2 size; uniform float unit, time, light, phase, voice, side; uniform vec3 ground; uniform vec4 arrow;
uniform vec4 sheet[${count}]; uniform float turn[${count}]; uniform vec4 ink[${count}];
out vec4 color;

vec3 noise(uvec2 p) {
  uvec3 v = uvec3(p, p.x ^ p.y) * 1664525u + 1013904223u;
  v += v.yzx * v.zxy; v ^= v >> 16u; v += v.yzx * v.zxy;
  return vec3(v >> 8u) / 16777215.;
}
mat2 rotate(float a) { return mat2(cos(a), sin(a), -sin(a), cos(a)); }

/** How far it is to the outline of the mascot. */
float body(vec2 p) {
  vec2 v[4] = vec2[4](vec2(-.5, -.95), vec2(1.02, .29), vec2(.06, .3), vec2(-.41, 1.0));
  float d = dot(p - v[0], p - v[0]), s = 1.;
  for (int i = 0, j = 3; i < 4; j = i, i++) {
    vec2 e = v[j] - v[i], w = p - v[i], b = w - e * clamp(dot(w, e) / dot(e, e), 0., 1.);
    d = min(d, dot(b, b));
    bvec3 c = bvec3(p.y >= v[i].y, p.y < v[j].y, e.x * w.y > e.y * w.x);
    if (all(c) || all(not(c))) s = -s;
  }
  return s * sqrt(d) - .2;
}

void main() {
  vec2 dot_ = vec2(gl_FragCoord.x, size.y - gl_FragCoord.y);
  vec3 n = noise(uvec2(dot_)), m = noise(uvec2(dot_) + 4096u);
  // Each dot looks a little beside itself, so that all edges come apart in grain.
  vec2 p = (dot_ + (n.xy + m.xy - 1.) * unit * .045) / unit;
  vec3 c = ground;
  for (int i = 0; i < ${count}; i++) {
    float k = float(i);
    vec2 d = abs(rotate(turn[i] + .07 * sin(time * .11 + k)) * (p - sheet[i].xy - .035 * vec2(sin(time * .17 + k * 2.1), cos(time * .13 + k)))) - sheet[i].zw;
    float far = length(max(d, 0.)) + min(max(d.x, d.y), 0.);
    c = mix(c, ink[i].rgb, smoothstep(.05, -.05, far) * ink[i].a);
  }
  // Darker below, and where the words are.
  vec2 uv = dot_ / size;
  c *= mix(1., .62, smoothstep(.45, 1., uv.y)) * mix(1., mix(.74, 1., smoothstep(.2, .75, uv.x)), side);
  if (arrow.z > 0.) {
    float d = body(rotate(arrow.w) * (p * unit - arrow.xy) / arrow.z);
    float wave = smoothstep(.25, .75, .5 + .5 * cos(6.2832 * (d * 1.9 - phase)));
    c += (c * .9 + .05) * wave * exp(-max(d, 0.) * mix(1.5, .75, voice)) * mix(.16, .75, voice);
  }
  // Film grain, laid over it.
  float g = .5 + (n.z + m.z + n.x - 1.5) * .24;
  c = mix(2. * c * g, 1. - 2. * (1. - c) * (1. - g), step(.5, c));
  color = vec4(c * light, 1);
}`

/** The same numbers each time. */
const chance = seed => () => { seed = (seed + 0x6d2b79f5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296 }

export class Field {
  /** `free` is the place without words, for the light sheets: from and to, across and down. Without one, there are none. `side` is how much darker the left is. */
  constructor(canvas, ink, seed, free, side = 1) {
    const gl = this.gl = canvas.getContext('webgl2', { antialias: false, depth: false, powerPreference: 'low-power' })
    Object.assign(this, { canvas, seed, free, side, phase: 0, voice: 0, light: 1, time: seed * 40 })
    this.now = this.to = inks[ink].map(rgb)
    if (!gl) return
    const program = gl.createProgram()
    for (const [kind, text] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
      const shader = gl.createShader(kind)
      gl.shaderSource(shader, text)
      gl.compileShader(shader)
      gl.attachShader(program, shader)
    }
    gl.linkProgram(program)
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) { this.gl = null; return }
    gl.useProgram(program)
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer())
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW)
    gl.enableVertexAttribArray(0)
    gl.vertexAttribPointer(gl.getAttribLocation(program, 'at'), 2, gl.FLOAT, false, 0, 0)
    this.at = new Proxy({}, { get: (known, name) => known[name] ??= gl.getUniformLocation(program, name) })
    this.fit()
  }

  set ink(name) { this.to = inks[name].map(rgb) }

  /** One dot of grain is one point of the page, on every screen. */
  fit() {
    const { gl, canvas } = this
    if (!gl) return
    const w = canvas.width = canvas.clientWidth, h = canvas.height = canvas.clientHeight, unit = this.unit = Math.sqrt(w * h) || 1, r = chance(this.seed)
    const sheets = [], turns = [], spot = this.free(w), [left, right, top, bottom] = spot || [0, 0, 0, 0]
    this.kinds = []
    for (let i = 0; i < count; i++) {
      const pale = i >= count - 4, a = pale ? .08 + r() * .08 : .16 + r() * .2
      const [x, y] = pale ? [left + r() * (right - left), top + r() * (bottom - top)] : [r(), r()]
      sheets.push(x * w / unit, y * h / unit, a, a * (.6 + r() * .5))
      turns.push(-.6 + r() * 1.2)
      this.kinds.push([pale ? 4 + i % 2 : 1 + i % 3, pale ? (spot ? .5 + r() * .3 : 0) : .6 + r() * .4])
    }
    gl.viewport(0, 0, w, h)
    gl.uniform2f(this.at.size, w, h)
    gl.uniform1f(this.at.unit, unit)
    gl.uniform1f(this.at.side, this.side)
    gl.uniform4fv(this.at.sheet, sheets)
    gl.uniform1fv(this.at.turn, turns)
  }

  /** `arrow` is a mascot in front of it, and `light` how bright it should get. */
  draw(dt, light, arrow) {
    const { gl } = this
    if (!gl) return
    const soon = dt ? Math.min(dt * 4, 1) : 1
    this.time += dt
    this.light += (light - this.light) * soon
    this.now = this.now.map((from, i) => from.map((v, k) => v + (this.to[i][k] - v) * soon))
    this.voice += ((arrow?.voice ?? 0) - this.voice) * Math.min(dt * 7, 1)
    this.phase += dt * (.09 + 1.1 * this.voice)
    gl.uniform1f(this.at.time, this.time)
    gl.uniform1f(this.at.light, this.light)
    gl.uniform1f(this.at.phase, this.phase)
    gl.uniform1f(this.at.voice, this.voice)
    gl.uniform3fv(this.at.ground, this.now[0])
    gl.uniform4fv(this.at.ink, this.kinds.flatMap(([kind, much]) => [...this.now[kind], much]))
    if (arrow) {
      const box = this.canvas.getBoundingClientRect(), it = arrow.canvas.getBoundingClientRect(), reach = it.width / 2 / arrow.room
      gl.uniform4f(this.at.arrow, it.left - box.left + it.width / 2 - .08 * reach, it.top - box.top + it.height / 2, reach, arrow.now[4])
    }
    gl.drawArrays(gl.TRIANGLES, 0, 3)
  }
}
