import { Arrow, tip } from './arrow.js'

const $ = (s, from = document) => from.querySelector(s)
const root = document.documentElement
const still = matchMedia('(prefers-reduced-motion: reduce)')
const wait = ms => new Promise(done => setTimeout(done, ms))

// The light switch

const dark = () => (root.dataset.theme ?? (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light')) === 'dark'
$('.switch').addEventListener('click', () => {
  root.dataset.theme = dark() ? 'light' : 'dark'
  try { localStorage.setItem('light', root.dataset.theme) } catch {}
})

// The big mascot watches the pointer, or the small one while that works

const big = new Arrow($('.pointer'), true)
const guide = $('.guide'), words = $('p', guide), ink = $('.ink path'), heard = $('.heard')
guide.hidden = false
const small = new Arrow($('canvas', guide))
guide.hidden = true

let mouse = null, at = [0, 0], seen = true, last = 0

addEventListener('pointermove', e => { if (e.pointerType !== 'touch') mouse = [e.clientX, e.clientY] }, { passive: true })
document.addEventListener('pointerleave', () => { mouse = null })
new IntersectionObserver(([e]) => { seen = e.isIntersecting; if (seen) wake() }).observe($('.first'))
addEventListener('resize', () => { big.fit(); wake() })

const middle = el => { const r = el.getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2] }

function frame(now) {
  const dt = Math.min((now - last) / 1000, .05), working = !guide.hidden
  last = now
  if (seen) {
    const to = working ? at : mouse, [x, y] = middle(big.canvas)
    // With nobody there, it looks around a little.
    big.look = to ? [(to[0] - x) / 620, (to[1] - y) / 480] : [-.35 + Math.sin(now / 1900) * .5, -.2 + Math.sin(now / 2700) * .35]
    // On a dark page a shadow would only leave rings.
    big.casts = !dark()
    big.step(dt, now)
    big.draw()
  }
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
  running = (seen && !still.matches) || working
  if (running) requestAnimationFrame(frame)
}
let running = false
function wake() {
  if (running) return
  running = true
  last = performance.now()
  requestAnimationFrame(frame)
}
wake()

// Requests: heard, thought about, and done on the page itself

let turn = 0
class Stopped extends Error {}
const live = mine => { if (mine !== turn) throw new Stopped() }
const pause = async (mine, ms) => { await wait(ms); live(mine) }

async function glide(mine, el, spot = [.5, .5]) {
  const r0 = el.getBoundingClientRect()
  if (r0.top < 90 || r0.bottom > innerHeight - 90) {
    el.scrollIntoView({ behavior: still.matches ? 'auto' : 'smooth', block: 'center' })
    for (let y = NaN, same = 0; same < 6;) { await pause(mine, 40); same = scrollY === y ? same + 1 : 0; y = scrollY }
  }
  const r = el.getBoundingClientRect(), from = [...at], to = [r.left + r.width * spot[0], r.top + r.height * spot[1]]
  await over(mine, 480, t => { const e = 1 - (1 - t) ** 3; at = [from[0] + (to[0] - from[0]) * e, from[1] + (to[1] - from[1]) * e] })
}

/** Calls `each` with 0 to 1 while `ms` pass. */
async function over(mine, ms, each) {
  for (let start = performance.now(), t = 0; t < 1;) {
    t = still.matches ? 1 : Math.min((performance.now() - start) / ms, 1)
    each(t)
    await new Promise(requestAnimationFrame)
    live(mine)
  }
}

/** Draws by hand, with the mascot as the pen. The ink lies on the page and scrolls with it. */
async function scribble(mine, points, ms) {
  const mid = (a, b) => `${(a[0] + b[0]) / 2} ${(a[1] + b[1]) / 2}`
  ink.setAttribute('d', `M${points[0].join(' ')}` + points.slice(1, -1).map((p, i) => `Q${p.join(' ')} ${i + 3 === points.length ? points.at(-1).join(' ') : mid(p, points[i + 2])}`).join(''))
  const length = ink.getTotalLength()
  ink.style.strokeDasharray = length
  ink.style.strokeDashoffset = length
  ink.parentNode.classList.remove('off')
  await over(mine, ms, t => {
    const p = ink.getPointAtLength(length * t)
    ink.style.strokeDashoffset = length * (1 - t)
    at = [p.x - scrollX, p.y - scrollY]
  })
}

// Once around and a bit, never quite the same twice.
function circle(el) {
  const r = el.getBoundingClientRect(), [x, y] = middle(el), a = r.width / 2 + 24, b = r.height / 2 + 20
  return Array.from({ length: 30 }, (_, i) => {
    const turn = .5 + i / 29 * 6.6, grow = 1 + i / 29 * .07 + (Math.random() - .5) * .02
    const round = v => Math.sign(v) * Math.abs(v) ** .8
    return [x + scrollX + round(Math.cos(turn)) * a * grow, y + scrollY + round(Math.sin(turn)) * b * grow]
  })
}

// There, and back a little lower.
function underline(el) {
  const r = el.getBoundingClientRect(), y = r.bottom + scrollY - r.height * .04, x = r.left + scrollX
  return [[0, .04], [.12, -.01], [.28, .03], [.5, -.03], [.72, .02], [.9, -.03], [1.02, -.03], [1.03, .02], [.86, .05], [.6, .04], [.36, .08], [.24, .07]].map(([u, v]) => [x + r.width * u, y + r.height * (v + (Math.random() - .5) * .02)])
}

const say = text => { words.textContent = text; $('[role="status"]').textContent = text }

const acts = {
  async lights(mine) {
    const was = dark()
    say('Click the light switch')
    await glide(mine, $('.switch'))
    $('.switch').click()
    await pause(mine, 260)
    say(was ? 'They were off already, so I turned them on.' : 'The lights are off.')
  },
  async download(mine) {
    say('It’s further down')
    const button = $('#download-button')
    await glide(mine, button, [.98, 1.2])
    await scribble(mine, circle(button), 620)
    say('Right here.')
  },
  async underline(mine) {
    say('That’s easy')
    const best = $('h1 span')
    await glide(mine, best, [0, 1])
    await scribble(mine, underline(best), 560)
    say('This is the best part.')
  },
}

function done() {
  guide.hidden = true
  ink.parentNode.classList.add('off')
  big.mood = 'calm'
  big.voice = 0
  heard.classList.remove('on')
  for (const b of document.querySelectorAll('[data-ask]')) { b.disabled = false; b.removeAttribute('aria-pressed') }
}

async function ask(button) {
  const mine = ++turn
  for (const b of document.querySelectorAll('[data-ask]')) b.disabled = true
  button.setAttribute('aria-pressed', 'true')
  try {
    big.mood = 'listening'
    heard.textContent = ''
    heard.classList.add('on')
    for (const word of button.textContent.replace(/[“”]/g, '').split(' ')) {
      heard.textContent += (heard.textContent && ' ') + word
      big.voice = .4 + Math.random() * .6
      await pause(mine, 150)
    }
    big.voice = 0
    await pause(mine, 380)
    big.mood = 'thinking'
    await pause(mine, 750)
    heard.classList.remove('on')
    const from = middle(big.canvas)
    at = [Math.min(from[0], innerWidth - 60), Math.min(from[1], innerHeight - 60)]
    big.mood = 'calm'
    small.mood = 'working'
    guide.hidden = false
    wake()
    await acts[button.dataset.ask](mine)
    small.mood = 'happy'
    await pause(mine, 2800)
    done()
  } catch (stopped) {
    if (!(stopped instanceof Stopped)) throw stopped
  }
}

for (const b of document.querySelectorAll('[data-ask]')) b.addEventListener('click', () => ask(b))

// As in the app: Escape stops it, and so does a click.
async function stop() {
  if (guide.hidden && big.mood === 'calm') return
  const mine = ++turn
  ink.parentNode.classList.add('off')
  say('Stopped.')
  small.mood = 'calm'
  await wait(guide.hidden ? 0 : 900)
  if (mine === turn) done()
}
addEventListener('keydown', e => { if (e.key === 'Escape') stop() })
addEventListener('pointerdown', e => { if (!e.target.closest('[data-ask], [data-copy]')) stop() })

// The line for Terminal and the prompt for Claude Code. The mascot says what to do with them.

for (const b of document.querySelectorAll('[data-copy]')) b.addEventListener('click', async () => {
  const label = $('span', b), prompt = $(b.dataset.copy)
  b.name ||= label.textContent
  const copied = await navigator.clipboard.writeText(prompt.textContent).then(() => true, () => false)
  if (!copied) {
    // Without the clipboard, it is marked, ready for Command-C.
    getSelection().selectAllChildren(prompt)
    prompt.scrollIntoView({ block: 'center' })
  }
  b.style.minWidth = `${b.offsetWidth}px`
  label.textContent = copied ? 'Copied' : 'Press Command-C'
  b.classList.add('done')
  clearTimeout(b.timer)
  b.timer = setTimeout(() => { label.textContent = b.name; b.classList.remove('done') }, 3200)
  if (copied) tell(b, b.dataset.then)
})

/** The mascot comes to `el` and says something. */
async function tell(el, text) {
  const mine = ++turn, [x, y] = middle(el)
  done()
  at = [x + 60, Math.min(y + 170, innerHeight - 60)]
  small.mood = 'happy'
  say(text)
  guide.hidden = false
  wake()
  try {
    await glide(mine, el, [.9, .94])
    await pause(mine, 2600)
    done()
  } catch (stopped) {
    if (!(stopped instanceof Stopped)) throw stopped
  }
}

// The recording plays while it is on the screen

const video = $('.run'), button = $('.replay')
let held = still.matches
const label = () => {
  button.classList.toggle('held', video.paused)
  button.setAttribute('aria-label', video.paused ? 'Play the film' : 'Pause the film')
}
new IntersectionObserver(([e]) => { if (e.isIntersecting && !held) video.play().catch(() => {}); else video.pause() }, { threshold: .4 }).observe(video)
button.addEventListener('click', () => { held = !video.paused; held ? video.pause() : video.play().catch(() => {}) })
for (const event of ['play', 'pause']) video.addEventListener(event, label)
label()
