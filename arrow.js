/* The app's own mascot: a soft pointer with a face. The same numbers as Arrow.swift and
   face.rt in the source. */
const clamp = (v, a, b) => Math.min(Math.max(v, a), b)

// Eyes, joy, look, tilt, size and smile, then the colour.
const moods = {
  calm: (x, y) => [1, 0, x, y, 0, 1, .35, 245, 92, 51],
  listening: (x, y, v) => [1.06 + .12 * v, 0, x * .5, y * .5 - .15, .1, 1 + .04 * v, .6, 33, 125, 245],
  thinking: (x, y, v, t) => { const s = t % 2600 < 1300 ? .75 : -.75; return [.95, 0, s, -.85, .09 * s, 1, 0, 125, 87, 232] },
  working: (x, y) => [.9, 0, x, y, 0, 1, .3, 245, 92, 51],
  happy: (x, y) => [1, 1, x * .5, y * .5, 0, 1.04, 1.3, 237, 69, 133],
}

const corners = [[-.67, -1.27, .22], [1.34, .43, .19], [.19, .43, .38], [-.54, 1.36, .21]]
export const body = new Path2D()
body.moveTo(-.605, 0)
corners.forEach(([x, y, r], i) => { const next = corners[(i + 1) % 4]; body.arcTo(x, y, next[0], next[1], r) })
body.closePath()

/** Where its pointed end is, from its middle, for a body with a size of 1. */
export const tip = [-.55, -.94]

export class Arrow {
  constructor(canvas, room = 1.2) {
    this.canvas = canvas
    this.room = room
    this.now = moods.calm(0, 0)
    this.speed = this.now.map(() => 0)
    this.mood = 'calm'
    this.look = [0, 0]
    this.voice = 0
    this.blink = 1.6
    this.fit()
  }

  fit() {
    const size = this.canvas.clientWidth, dpr = Math.min(devicePixelRatio || 1, 2)
    this.canvas.width = this.canvas.height = Math.round(size * dpr)
    this.reach = this.canvas.width / 2 / this.room
  }

  step(dt, time) {
    dt = clamp(dt, .001, .05)
    this.blink -= dt
    const to = moods[this.mood](clamp(this.look[0], -1, 1), clamp(this.look[1], -1, 1), this.voice, time)
    if (this.blink < 0 && this.mood !== 'happy') { to[0] = 0; if (this.blink < -.1) this.blink = 1.8 + Math.random() * 3.5 }
    for (let half = 0; half < 2; half++) for (let i = 0; i < to.length; i++) {
      const [k, c] = i < 2 ? [620, 44] : i > 6 ? [120, 22] : [170, 19], h = dt / 2
      this.speed[i] += ((to[i] - this.now[i]) * k - this.speed[i] * c) * h
      this.now[i] += this.speed[i] * h
    }
  }

  draw() {
    const c = this.canvas.getContext('2d'), w = this.canvas.width, [open, joy, x, y, tilt, size, smile, ...rgb] = this.now
    const shade = by => `rgb(${rgb.map(v => Math.round(v + ((by > 0 ? 255 : 0) - v) * Math.abs(by))).join(' ')})`
    c.setTransform(1, 0, 0, 1, 0, 0)
    c.clearRect(0, 0, w, w)
    c.translate(w / 2 - .08 * this.reach, w / 2)
    c.rotate(tilt)
    c.scale(this.reach * size, this.reach * size)
    const g = c.createLinearGradient(.45, -.6, -.55, .95)
    for (const [at, by] of [[0, .13], [.45, 0], [1, -.24]]) g.addColorStop(at, shade(by))
    c.fillStyle = g
    c.fill(body)
    // The face leans with the long side, and slides to where it looks.
    c.translate(.045 + .075 * x, -.17 + .07 * y)
    c.rotate(-.21)
    c.strokeStyle = '#fff'
    c.lineCap = c.lineJoin = 'round'
    const line = (width, at) => {
      c.lineWidth = width
      c.beginPath()
      for (let i = 0; i <= 12; i++) c.lineTo(...at(i / 6 - 1))
      c.stroke()
    }
    const j = clamp(joy, 0, 1), o = Math.max(open, 0)
    for (const side of [-1, 1]) {
      c.save()
      c.translate(side * (.205 - .012 * Math.abs(x)), 0)
      c.scale(1, clamp(o * 2.2, .3, 1))
      line((.146 - .062 * j) * (1 - side * (.1 + .1 * x)), t => [.095 * t * j, .105 * t * o * (1 - j) + (.05 - .13 * (1 - t * t)) * j])
      c.restore()
    }
    c.translate(.02 * x, .325 + .02 * y)
    line(.052, t => [(.105 + .035 * j) * t, .06 * smile * (1 - t * t)])
  }
}
