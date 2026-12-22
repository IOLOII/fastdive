/* The app's own mascot: a white ball with two eyes that lie on a real sphere. The same
   numbers as Ball.swift and face.rt in the source. */
const unit = p => { const l = Math.hypot(...p); return p.map(v => v / l) }
const clamp = (v, a, b) => Math.min(Math.max(v, a), b)

export const moods = {
  calm: (x, y) => [1, 0, x, y, 0, 1],
  listening: (x, y, v) => [1.06 + .12 * v, 0, x * .5, y * .5 - .15, .14, 1 + .05 * v],
  thinking: (x, y, v, t) => [.95, 0, t % 2600 < 1300 ? .75 : -.75, -.85, 0, 1],
  working: (x, y) => [.9, 0, x, y, 0, 1],
  asking: () => [1.15, 0, 0, .1, -.16, 1.03],
  happy: (x, y) => [1, 1, x * .5, y * .5, 0, 1.05],
}

export class Ball {
  constructor(canvas, room = 1.28) {
    this.canvas = canvas
    this.room = room
    this.now = [1, 0, 0, 0, 0, 1]
    this.speed = [0, 0, 0, 0, 0, 0]
    this.mood = 'calm'
    this.look = [0, 0]
    this.voice = 0
    this.blink = 1.6
    this.fit()
  }

  fit() {
    const size = this.canvas.clientWidth, dpr = Math.min(devicePixelRatio || 1, 2)
    this.canvas.width = this.canvas.height = Math.round(size * dpr)
    this.radius = this.canvas.width / 2 / this.room
  }

  step(dt, time) {
    dt = clamp(dt, .001, .05)
    this.blink -= dt
    const to = moods[this.mood](clamp(this.look[0], -1, 1), clamp(this.look[1], -1, 1), this.voice, time)
    to[4] += .5 * to[2] * to[3]
    if (this.blink < 0 && this.mood !== 'happy') { to[0] = 0; if (this.blink < -.1) this.blink = 1.8 + Math.random() * 3.5 }
    for (let half = 0; half < 2; half++) for (let i = 0; i < 6; i++) {
      const [k, c] = i < 2 ? [620, 44] : [170, 19], h = dt / 2
      this.speed[i] += ((to[i] - this.now[i]) * k - this.speed[i] * c) * h
      this.now[i] += this.speed[i] * h
    }
  }

  draw() {
    const c = this.canvas.getContext('2d'), w = this.canvas.width, [open, joy, lx, ly, tilt, size] = this.now, r = this.radius * size
    c.setTransform(1, 0, 0, 1, 0, 0)
    c.clearRect(0, 0, w, w)
    c.translate(w / 2, w / 2)
    const light = [r * (.12 + .1 * lx), -r * (.36 - .06 * ly)]
    const g = c.createRadialGradient(...light, 0, ...light, r * 1.5)
    for (const [at, v] of [[0, 255], [.38, 251], [.72, 230], [1, 194]]) g.addColorStop(at, `rgb(${v} ${v} ${v})`)
    c.fillStyle = g
    c.beginPath(); c.arc(0, 0, r, 0, 7); c.fill()
    const f = unit([lx * .42, ly * .42, 1]), right = unit([f[2], 0, -f[0]])
    const down = [f[1] * right[2] - f[2] * right[1], f[2] * right[0] - f[0] * right[2], f[0] * right[1] - f[1] * right[0]]
    const cos = Math.cos(tilt), sin = Math.sin(tilt), j = clamp(joy, 0, 1), thick = .135 - .07 * j, lid = Math.max(open, .28)
    c.fillStyle = '#18181a'
    c.beginPath()
    for (const side of [-1, 1]) for (let s = 0; s <= 20; s++) {
      const t = s / 10 - 1, u = side * .31 + .17 * t * j, v = .17 * t * Math.max(open, 0) * (1 - j) + (.05 - .14 * (1 - t * t)) * j
      for (let i = 0; i < 24; i++) {
        const a = i / 12 * Math.PI, pu = u + thick * Math.cos(a), pv = v + thick * Math.sin(a) * lid
        const x = pu * cos - pv * sin, y = pu * sin + pv * cos
        const p = unit(f.map((n, k) => n + x * right[k] + y * down[k]))
        i ? c.lineTo(p[0] * r, p[1] * r) : c.moveTo(p[0] * r, p[1] * r)
      }
      c.closePath()
    }
    c.fill()
  }
}
