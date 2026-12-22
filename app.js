import { Ball } from './ball.js'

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

// The ball watches the pointer, or the small one while that works

const big = new Ball($('.ball'))
const guide = $('.guide'), arrow = $('.arrow'), words = $('p', guide), ring = $('.ring'), heard = $('.heard')
guide.hidden = false
const small = new Ball($('canvas', guide), 1.28)
guide.hidden = true

let mouse = null, tip = [0, 0], place = [0, 0], speed = [0, 0], seen = true, last = 0

addEventListener('pointermove', e => { if (e.pointerType !== 'touch') mouse = [e.clientX, e.clientY] }, { passive: true })
document.addEventListener('pointerleave', () => { mouse = null })
new IntersectionObserver(([e]) => { seen = e.isIntersecting; if (seen) wake() }).observe($('.first'))
addEventListener('resize', () => { big.fit(); wake() })

const middle = el => { const r = el.getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2] }

function frame(now) {
  const dt = Math.min((now - last) / 1000, .05), working = !guide.hidden
  last = now
  if (seen) {
    const at = working ? place : mouse, [x, y] = middle(big.canvas)
    // With nobody there, it looks around a little.
    big.look = at ? [(at[0] - x) / 620, (at[1] - y) / 480] : [Math.sin(now / 1900) * .7, -.35 + Math.sin(now / 2700) * .35]
    big.step(dt, now)
    big.draw()
  }
  if (working) {
    const to = [Math.min(tip[0] + 40, innerWidth - 30), Math.min(tip[1] + 34, innerHeight - 30)]
    for (let i = 0; i < 2; i++) {
      speed[i] += ((to[i] - place[i]) * 420 - speed[i] * 36) * Math.min(dt, .033)
      place[i] += speed[i] * Math.min(dt, .033)
    }
    small.look = [(tip[0] - place[0]) / 60, (tip[1] - place[1]) / 60]
    small.step(dt, now)
    small.draw()
    arrow.style.transform = `translate(${tip[0] - 3}px, ${tip[1] - 2}px)`
    small.canvas.style.transform = `translate(${place[0] - 27}px, ${place[1] - 27}px)`
    const left = place[0] + 32 + words.offsetWidth > innerWidth - 8
    words.style.transform = `translate(${left ? place[0] - 32 - words.offsetWidth : place[0] + 32}px, ${place[1] - words.offsetHeight / 2}px)`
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

async function glide(mine, el, at = [.5, .5]) {
  const r0 = el.getBoundingClientRect()
  if (r0.top < 90 || r0.bottom > innerHeight - 90) {
    el.scrollIntoView({ behavior: still.matches ? 'auto' : 'smooth', block: 'center' })
    for (let y = NaN, same = 0; same < 6;) { await pause(mine, 40); same = scrollY === y ? same + 1 : 0; y = scrollY }
  }
  const r = el.getBoundingClientRect(), from = [...tip], to = [r.left + r.width * at[0], r.top + r.height * at[1]]
  const time = still.matches ? 0 : 520
  for (let start = performance.now(), t = 0; t < 1;) {
    t = time ? Math.min((performance.now() - start) / time, 1) : 1
    const e = 1 - (1 - t) ** 3
    tip = [from[0] + (to[0] - from[0]) * e, from[1] + (to[1] - from[1]) * e]
    await new Promise(requestAnimationFrame)
    live(mine)
  }
}

function circle(el) {
  const follow = () => {
    if (ring.hidden) return
    const r = el.getBoundingClientRect()
    ring.style.width = `${r.width + 20}px`
    ring.style.height = `${r.height + 20}px`
    ring.style.borderRadius = `calc(${getComputedStyle(el).borderRadius} + 10px)`
    ring.style.transform = `translate(${r.left - 10}px, ${r.top - 10}px)`
    requestAnimationFrame(follow)
  }
  ring.hidden = false
  follow()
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
    await glide(mine, $('#download-button'), [.8, .7])
    circle($('#download-button'))
    say('Right here.')
  },
  async stop(mine) {
    say('I’ll show you')
    await glide(mine, $('.key kbd'), [.6, .6])
    circle($('.key kbd'))
    say('Press Escape, or just grab the mouse.')
  },
}

function done() {
  guide.hidden = ring.hidden = true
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
    tip = [Math.min(from[0], innerWidth - 60), Math.min(from[1], innerHeight - 60)]
    place = [...tip]
    speed = [0, 0]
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
  ring.hidden = true
  say('Stopped.')
  small.mood = 'calm'
  await wait(guide.hidden ? 0 : 900)
  if (mine === turn) done()
}
addEventListener('keydown', e => { if (e.key === 'Escape') stop() })
addEventListener('pointerdown', e => { if (!e.target.closest('[data-ask]')) stop() })

// The recording plays while it is on the screen

const video = $('.run'), button = $('.replay')
let held = still.matches
const label = () => { button.textContent = video.paused ? 'Play' : 'Pause' }
new IntersectionObserver(([e]) => { if (e.isIntersecting && !held) video.play().catch(() => {}); else video.pause() }, { threshold: .4 }).observe(video)
button.addEventListener('click', () => { held = !video.paused; held ? video.pause() : video.play().catch(() => {}) })
for (const event of ['play', 'pause']) video.addEventListener(event, label)
label()
