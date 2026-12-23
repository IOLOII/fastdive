import { Arrow, tip } from './arrow.js?v=4d235983'
import { Field } from './field.js?v=b1cd5770'

export const $ = (s, from = document) => from.querySelector(s)
export const all = (s, from = document) => [...from.querySelectorAll(s)]
export const still = matchMedia('(prefers-reduced-motion: reduce)')
export const wait = ms => new Promise(done => setTimeout(done, ms))
export const middle = el => { const r = el.getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2] }
const root = document.documentElement

// The light switch

const dark = () => (root.dataset.theme ?? (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light')) === 'dark'
$('.switch').addEventListener('click', () => {
  root.dataset.theme = dark() ? 'light' : 'dark'
  try { localStorage.setItem('light', root.dataset.theme) } catch {}
  wake()
})

// Panels of coloured paper. Two of them are rooms with a big mascot: it watches the pointer, or the small one while that works, and its mood is the colour of the room.

const between = (a, b) => a + Math.random() * (b - a)

/** Where a panel has no words. */
const free = { side: [.6, 1, .3, .8], top: [.62, 1, .04, .36], corner: [.62, 1, -.04, .03] }

class Panel {
  constructor(el, seed) {
    this.el = el
    this.field = new Field($('.field', el), el.dataset.ink, seed + 3, width => width >= 960 && free[el.dataset.free], el.dataset.free === 'corner' ? 0 : 1)
    new IntersectionObserver(([e]) => { this.seen = e.isIntersecting; if (this.seen) wake() }).observe(el)
  }

  fit() { this.field.fit() }
  frame(dt) { this.field.draw(still.matches ? 0 : dt, dark() ? .56 : 1, this.mascot) }
}

class Room extends Panel {
  constructor(el, seed) {
    super(el, seed)
    this.rest = el.dataset.mood
    this.mascot = new Arrow($('.pointer', el), true)
    this.bubble = $('.heard', el)
    this.fidget = 3
    this.pokes = 0
    this.mascot.mood = this.rest
    this.mascot.canvas.addEventListener('click', e => { if (this.mascot.hit(e.clientX, e.clientY)) this.poke() })
  }

  /** Its own room has an ink for each mood. The other one keeps its ink. */
  feel(mood = this.rest) {
    this.mascot.mood = mood
    if (!('fixed' in this.el.dataset)) this.field.ink = mood
  }

  fit() { super.fit(); this.mascot.fit() }

  say(text) {
    if (text) this.bubble.textContent = text
    this.bubble.classList.toggle('on', !!text)
  }

  frame(dt, now) {
    const it = this.mascot, to = guide.hidden ? mouse : at, [x, y] = middle(it.canvas)
    // With nobody there, it looks around a little.
    it.look = to ? [(to[0] - x) / 620, (to[1] - y) / 480] : [-.35 + Math.sin(now / 1900) * .5, -.2 + Math.sin(now / 2700) * .35]
    // It never sits quite still.
    if ((this.fidget -= dt) < 0) { this.fidget = between(3, 7); it.kick(between(-1.3, 1.3), between(0, 1.1)) }
    it.step(dt, now)
    it.draw()
    super.frame(dt)
  }

  poke() {
    this.mascot.kick(this.pokes % 2 ? -4 : 4, 2.6)
    perform(async mine => {
      this.feel('happy')
      this.say(['Hello!', 'That tickles.', 'Now ask me something.'][this.pokes++ % 3])
      this.mascot.voice = 1
      await pause(mine, 350)
      this.mascot.voice = 0
      await pause(mine, 1500)
    })
  }
}

const guide = $('.guide'), words = $('p', guide), ink = $('.ink')
guide.hidden = false
const small = new Arrow($('canvas', guide))
guide.hidden = true
const panels = all('.panel').map((el, i) => new (el.matches('.room') ? Room : Panel)(el, i)), rooms = panels.filter(panel => panel.mascot)
const question = $('.question'), asker = new Arrow($('canvas', question))
asker.mood = 'asking'

let mouse = null, at = [0, 0], last = 0, running = false

addEventListener('pointermove', e => {
  if (e.pointerType === 'touch') return
  mouse = [e.clientX, e.clientY]
  for (const { mascot, seen } of rooms) if (seen && e.target === mascot.canvas) mascot.canvas.style.cursor = mascot.hit(...mouse) ? 'pointer' : ''
}, { passive: true })
document.addEventListener('pointerleave', () => { mouse = null })
addEventListener('resize', () => {
  for (const panel of panels) panel.fit()
  ink.classList.add('off')
  wake()
})

function frame(now) {
  const dt = Math.min((now - last) / 1000, .05), working = !guide.hidden
  last = now
  for (const panel of panels) if (panel.seen) panel.frame(dt, now)
  if (question.open) { asker.step(dt, now); asker.draw() }
  if (working) {
    small.look = [-.8, -.8]
    small.step(dt, now)
    small.draw()
    // Its tip is what points.
    const size = small.canvas.clientWidth, reach = size / 2 / small.room, x = at[0] - (tip[0] - .08) * reach, y = at[1] - tip[1] * reach
    small.canvas.style.transform = `translate(${x - size / 2}px, ${y - size / 2}px)`
    // Its words go to the right, or to the left, or below where neither has room.
    const wide = words.offsetWidth, right = x + 30, left = at[0] - 14 - wide, fits = right + wide <= innerWidth - 8
    const [to, down] = fits ? [right, 0] : left >= 8 ? [left, 0] : [Math.max(8, innerWidth - 8 - wide), 46]
    words.style.transform = `translate(${to}px, ${y + down - words.offsetHeight / 2}px)`
  }
  running = working || question.open || (!still.matches && panels.some(panel => panel.seen))
  if (running) requestAnimationFrame(frame)
}
function wake() {
  if (running) return
  running = true
  last = performance.now()
  requestAnimationFrame(frame)
}
wake()

// The small mascot does one thing at a time. A new one, Escape or a click ends the one before.

let turn = 0
class Stopped extends Error {}
const live = mine => { if (mine !== turn) throw new Stopped() }
export const pause = async (mine, ms) => { await wait(ms); live(mine) }
export const say = text => { words.textContent = text; if (text) $('[role="status"]').textContent = text }

function done() {
  guide.hidden = true
  say('')
  root.classList.remove('gone')
  if (question.open) question.close()
  for (const room of rooms) { room.feel(); room.say(''); room.mascot.voice = 0 }
  for (const b of all('[data-ask]')) b.removeAttribute('aria-pressed')
}

/** Runs `work` until its end, or until something else takes over. Says whether it got to the end. */
async function perform(work) {
  const mine = ++turn
  done()
  try {
    await work(mine)
    done()
    return true
  } catch (stopped) {
    if (!(stopped instanceof Stopped)) throw stopped
    return false
  }
}

function appear(place, mood = 'working') {
  at = [Math.max(20, Math.min(place[0], innerWidth - 60)), Math.max(20, Math.min(place[1], innerHeight - 60))]
  small.mood = mood
  guide.hidden = false
  wake()
}

/** For the scenes further down: the small mascot, if it has nothing to do. */
export async function lend(place, work) {
  if (still.matches || !guide.hidden || question.open || rooms.some(room => room.seen && room.mascot.mood !== room.rest)) return false
  return perform(mine => { appear(place); return work(mine) })
}

/** Calls `each` with 0 to 1 while `ms` pass. */
export async function over(mine, ms, each) {
  for (let start = performance.now(), t = 0; t < 1;) {
    t = still.matches ? 1 : Math.min((performance.now() - start) / ms, 1)
    each(t)
    await new Promise(requestAnimationFrame)
    live(mine)
  }
}

/** Goes to a spot of `el`, which may move meanwhile. */
export async function fly(mine, el, [u, v] = [.5, .5], ms = 480) {
  const from = [...at]
  await over(mine, ms, t => {
    const r = el.getBoundingClientRect(), e = 1 - (1 - t) ** 3
    at = [from[0] + (r.left + r.width * u - from[0]) * e, from[1] + (r.top + r.height * v - from[1]) * e]
  })
}

export const move = place => { at = place }

async function show(mine, el) {
  const r = el.getBoundingClientRect()
  if (r.top >= 90 && r.bottom <= innerHeight - 90) return
  el.scrollIntoView({ behavior: still.matches ? 'auto' : 'smooth', block: 'center' })
  for (let y = NaN, same = 0; same < 6;) { await pause(mine, 40); same = scrollY === y ? same + 1 : 0; y = scrollY }
}

/** Draws by hand, with the mascot as the pen. All lines of `sheet` get the same way: the edge, and the ink on it. */
export async function scribble(mine, sheet, points, ms) {
  const lines = trace(sheet, points), length = lines[0].getTotalLength()
  await over(mine, ms, t => {
    const p = lines[0].getPointAtLength(length * t), r = sheet.getBoundingClientRect()
    for (const line of lines) line.style.strokeDashoffset = length * (1 - t)
    at = [r.left + p.x, r.top + p.y]
  })
}

/** Lays a line on `sheet`, not visible yet. */
export function trace(sheet, points) {
  const mid = (a, b) => `${(a[0] + b[0]) / 2} ${(a[1] + b[1]) / 2}`, lines = all('path', sheet)
  const way = `M${points[0].join(' ')}` + points.slice(1, -1).map((p, i) => `Q${p.join(' ')} ${i + 3 === points.length ? points.at(-1).join(' ') : mid(p, points[i + 2])}`).join('')
  for (const line of lines) {
    line.setAttribute('d', way)
    line.style.strokeDasharray = line.style.strokeDashoffset = line.getTotalLength()
  }
  sheet.classList.remove('off')
  return lines
}

/** There, and back a little lower: for something this wide and high, and never quite the same twice. */
export const underline = (w, h) => [[0, 1], [.12, .95], [.28, .99], [.5, .93], [.72, .98], [.9, .93], [1.02, .93], [1.03, .98], [.86, 1.01], [.6, 1], [.36, 1.04], [.24, 1.03]].map(([u, v]) => [w * u, h * (v + (Math.random() - .5) * .02)])

// Requests: heard, thought about, and done on the page itself

/** The big mascot listens when the request is in its room. Elsewhere, the small one does. */
async function hear(mine, button) {
  const text = button.textContent.replace(/[“”]/g, '').split(' '), room = rooms.find(r => r.seen && r.el.contains(button))
  button.setAttribute('aria-pressed', 'true')
  const r = button.getBoundingClientRect()
  if (room) room.feel('listening'); else appear([r.right - 18, r.bottom + 6], 'listening')
  const ear = room ? room.mascot : small
  for (let i = 1; i <= text.length; i++) {
    const heard = text.slice(0, i).join(' ')
    if (room) room.say(heard); else words.textContent = heard
    ear.voice = between(.4, 1)
    await pause(mine, 150)
  }
  ear.voice = 0
  await pause(mine, 340)
  if (room) room.feel('thinking'); else small.mood = 'thinking'
  await pause(mine, 620)
  if (!room) return void (small.mood = 'working')
  room.say('')
  room.feel()
  appear(middle(room.mascot.canvas))
}

const film = $('.drawing')
const view = { getBoundingClientRect: () => ({ left: 0, top: 0, width: innerWidth, height: innerHeight }) }

const acts = {
  async lights(mine) {
    const was = dark()
    say('Click the light switch')
    await show(mine, $('.switch'))
    await fly(mine, $('.switch'))
    $('.switch').click()
    await pause(mine, 260)
    say(was ? 'They were off already, so I turned them on.' : 'The lights are off.')
  },
  async underline(mine) {
    say('That’s easy')
    const best = $('h1 span')
    await show(mine, best)
    await fly(mine, best, [0, 1])
    const r = best.getBoundingClientRect()
    await scribble(mine, ink, underline(r.width, r.height).map(([x, y]) => [x + r.left + scrollX, y + r.top + scrollY]), 620)
    say('This is the best part.')
  },
  async delete(mine) {
    say('I ask before that one.')
    await fly(mine, view)
    await pause(mine, 300)
    say('')
    question.returnValue = ''
    question.showModal()
    asker.fit()
    await new Promise(answer => question.addEventListener('close', answer, { once: true }))
    live(mine)
    if (question.returnValue !== 'yes') return say('Then I won’t.')
    say('')
    root.classList.add('gone')
    await pause(mine, 1300)
    say('It’s gone.')
    await pause(mine, 1500)
    small.mood = 'happy'
    say('I kept a copy.')
    root.classList.remove('gone')
  },
  async draw(mine) {
    // The film begins with the mascot in this place.
    say('')
    await show(mine, film)
    film.pause()
    film.currentTime = 0
    await fly(mine, film, [.874, .853])
    guide.hidden = true
    await film.play()
    await pause(mine, film.duration * 1000 - 1400)
  },
  async clear(mine) {
    say('Clean again.')
    film.pause()
    film.currentTime = 0
  },
}

async function ask(button) {
  await perform(async mine => {
    await hear(mine, button)
    await acts[button.dataset.ask](mine)
    small.mood = 'happy'
    for (const room of rooms) if (room.seen) room.feel('happy')
    await pause(mine, 2400)
  })
}

for (const b of all('[data-ask]')) b.addEventListener('click', () => ask(b))
for (const b of all('button', question)) b.addEventListener('click', () => question.close(b.value))

// As in the app: Escape stops it, and so does a click.
export async function stop() {
  if (guide.hidden && !rooms.some(room => room.mascot.mood !== room.rest)) return
  const mine = ++turn, there = !guide.hidden
  root.classList.remove('gone')
  ink.classList.add('off')
  say('Stopped.')
  small.mood = 'calm'
  await wait(there ? 900 : 0)
  if (mine === turn) done()
}
addEventListener('keydown', e => { if (e.key === 'Escape' && !question.open) stop() })
addEventListener('pointerdown', e => { if (!e.target.closest('button, dialog, .pointer')) stop() })

// It does the first request by itself, unless somebody is quicker.
if (!still.matches) setTimeout(() => {
  if (turn === 0 && scrollY < 80 && !document.hidden) ask($('[data-ask="underline"]'))
}, 1500)

// The lines for Terminal and the prompt for Claude Code. The mascot says what to do with them.

for (const b of all('[data-copy]')) b.addEventListener('click', async () => {
  const label = $('span', b), text = $(b.dataset.copy)
  b.name ||= label.textContent
  const copied = await navigator.clipboard.writeText(text.textContent).then(() => true, () => false)
  if (!copied) {
    // Without the clipboard, it is marked, ready for Command-C.
    getSelection().selectAllChildren(text)
    text.scrollIntoView({ block: 'center' })
  }
  b.style.minWidth = `${b.offsetWidth}px`
  label.textContent = copied ? 'Copied' : 'Press Command-C'
  b.classList.add('done')
  clearTimeout(b.timer)
  b.timer = setTimeout(() => { label.textContent = b.name; b.classList.remove('done') }, 3200)
  if (copied) perform(async mine => {
    const [x, y] = middle(b)
    for (const room of rooms) if (room.seen) { room.feel('happy'); room.mascot.kick(3, 2) }
    appear([x + 60, y + 170], 'happy')
    say(b.dataset.then)
    await fly(mine, b, [.9, .94])
    await pause(mine, 2600)
  })
})
