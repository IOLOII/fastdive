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
  /** A `deep` one is lit from above and casts a shadow, which needs more room around it. */
  constructor(canvas, deep = false) {
    this.canvas = canvas
    this.deep = deep
    this.room = deep ? 1.75 : 1.2
    this.casts = true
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
    if (this.deep) this.light()
  }

  /** Paints the light and the shadow once. They lie over and under the colour, which can change. */
  light() {
    const w = this.canvas.width, r = this.reach
    const layer = paint => {
      const canvas = document.createElement('canvas'), c = canvas.getContext('2d')
      canvas.width = canvas.height = w
      c.setTransform(r, 0, 0, r, w / 2, w / 2)
      paint(c)
      return canvas
    }
    const cast = (c, color, blur, x, y) => { c.shadowColor = color; c.shadowBlur = blur * r; c.shadowOffsetX = x * r; c.shadowOffsetY = y * r }
    this.under = layer(c => {
      // Only the shadow lands on the canvas. The body that casts it is far outside.
      for (const [alpha, blur, y] of [[.17, .34, .17], [.14, .08, .04]]) {
        cast(c, `rgb(40 16 12 / ${alpha})`, blur, 20, y)
        c.save()
        c.translate(-20, 0)
        c.fill(body)
        c.restore()
      }
    })
    this.over = layer(c => {
      const glow = (x, y, size, color, alpha) => {
        const g = c.createRadialGradient(x, y, 0, x, y, size)
        for (const [at, by] of [[0, 1], [.5, .42], [1, 0]]) g.addColorStop(at, `rgb(${color} / ${alpha * by})`)
        c.fillStyle = g
        c.fillRect(-2, -2, 4, 4)
      }
      c.clip(body)
      glow(-.4, -.8, 1.15, '255 214 170', .42)
      glow(-.4, 1.3, .95, '150 16 20', .26)
      glow(1.15, .5, .7, '170 24 30', .2)
      // Light along the upper edge and shade along the lower one: what lies around the body casts both.
      const around = new Path2D()
      around.rect(-4, -4, 8, 8)
      around.addPath(body)
      for (const edge of [['rgb(150 18 16 / .42)', .15, -.035, -.065], ['rgb(255 240 222 / .8)', .035, .009, .017]]) {
        cast(c, ...edge)
        c.fillStyle = '#000'
        c.fill(around, 'evenodd')
      }
    })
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
    for (const [at, by] of this.deep ? [[0, .06], [.5, 0], [1, -.1]] : [[0, .13], [.45, 0], [1, -.24]]) g.addColorStop(at, shade(by))
    const lay = layer => c.drawImage(layer, -this.room, -this.room, this.room * 2, this.room * 2)
    if (this.deep && this.casts) lay(this.under)
    c.fillStyle = g
    c.fill(body)
    if (this.deep) {
      lay(this.over)
      c.shadowColor = `rgb(${rgb.map(v => Math.round(Math.max(v, 0) * .45)).join(' ')} / .5)`
      c.shadowBlur = .05 * this.reach
      c.shadowOffsetY = .02 * this.reach
    }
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
    c.shadowColor = 'transparent'
  }
}
