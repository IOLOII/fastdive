/* What happens further down the page, when it comes into view. */
import { $, all, fly, lend, move, over, pause, say, scribble, still, stop, trace, underline, wait } from './app.js?v=3a3b663d'

/** Calls `back` once, when `el` is well inside the window. */
const enter = (el, back, threshold = .9) => {
  const watch = new IntersectionObserver(([e]) => { if (e.isIntersecting) { watch.disconnect(); back() } }, { threshold, rootMargin: '-8% 0px -14%' })
  watch.observe(el)
}
const shape = (name, more = {}) => {
  const el = document.createElementNS('http://www.w3.org/2000/svg', name)
  for (const [k, v] of Object.entries(more)) el.setAttribute(k, v)
  return el
}

// The mascot comes by and underlines a word. When it is busy, the line draws itself.

for (const word of all('.mark')) {
  const sheet = shape('svg', { class: 'line off', 'aria-hidden': 'true', focusable: 'false', preserveAspectRatio: 'none' })
  sheet.append(shape('path', { class: 'edge' }), shape('path'))
  word.append(sheet)
  enter(word, async () => {
    const { width: w, height: h } = word.getBoundingClientRect(), points = underline(w, h)
    sheet.setAttribute('viewBox', `0 0 ${w} ${h}`)
    const there = word.getBoundingClientRect()
    const drawn = await lend([innerWidth, there.top + 180], async mine => {
      await fly(mine, word, [0, 1], 560)
      await scribble(mine, sheet, points, 520)
      await fly(mine, word, [1.25, 1.5], 420)
      await pause(mine, 200)
    })
    if (!drawn) for (const line of trace(sheet, points)) { line.classList.add('alone'); line.getBoundingClientRect(); line.style.strokeDashoffset = 0 }
  })
}

// The recording plays while it is on the screen. The sentence follows it: what is heard lights up, what is done gets a line.

const video = $('.run'), button = $('.replay'), quote = $('.quote'), parts = all('span', quote)
let held = still.matches
const label = () => {
  button.classList.toggle('held', video.paused)
  button.setAttribute('aria-label', video.paused ? 'Play the film' : 'Pause the film')
}
new IntersectionObserver(([e]) => { if (e.isIntersecting && !held) video.play().catch(() => {}); else video.pause() }, { threshold: .4 }).observe(video)
button.addEventListener('click', () => { held = !video.paused; held ? video.pause() : video.play().catch(() => {}) })
for (const event of ['play', 'pause']) video.addEventListener(event, label)
label()
video.addEventListener('play', function follow() {
  if (video.paused) return
  quote.classList.add('live')
  for (const part of parts) {
    part.classList.toggle('spoken', video.currentTime >= part.dataset.said)
    part.classList.toggle('did', video.currentTime >= part.dataset.did)
  }
  requestAnimationFrame(follow)
})

// The drawing draws itself once.

const film = $('.drawing')
if (!still.matches) enter(film, () => film.play().catch(() => {}), .7)

// Stop means stop: it runs around the key until somebody presses it.

const key = $('.key')
const press = async () => { key.classList.add('down'); await wait(170); key.classList.remove('down') }
addEventListener('keydown', e => { if (e.key === 'Escape') press() })
key.addEventListener('click', () => { press(); stop() })
enter(key, () => {
  const r = key.getBoundingClientRect()
  lend([innerWidth, r.top], async mine => {
    // A phone has no Escape, and no room for the words.
    if (innerWidth > 640) say('Press Escape to stop me')
    await fly(mine, key, [1.5, .5], 600)
    await over(mine, 14000, t => {
      const r = key.getBoundingClientRect(), a = t * 2 * Math.PI * 9
      move([r.left + r.width / 2 + Math.cos(a) * r.width, r.top + r.height / 2 + Math.sin(a) * r.height * .85])
    })
  })
}, 1)

// A voice becomes text: each letter starts as a bar of sound.

const sound = $('.sound'), phrases = ['Scroll down a bit', 'What’s this error?', sound.textContent]
let speaking = false
async function speak(text) {
  sound.textContent = ''
  const letters = text.split(' ').flatMap((word, i, words) => {
    const box = document.createElement('span'), signs = [...word].map(sign => { const el = document.createElement('i'), glyph = document.createElement('b'); glyph.textContent = sign; el.append(glyph); return el })
    box.append(...signs)
    sound.append(box, i < words.length - 1 ? ' ' : '')
    return signs
  })
  for (let n = -9; n <= letters.length; n++) {
    letters.forEach((el, i) => {
      // The voice runs through the line, and the text comes right behind it.
      const near = Math.max(0, 1 - Math.abs(i - n - 4.5) / 5.5)
      el.style.setProperty('--loud', Math.max(.2, near * (.55 + Math.random() * .75)))
      el.classList.toggle('text', i < n)
    })
    await wait(62)
  }
}
if (!still.matches) new IntersectionObserver(async ([e]) => {
  if (!e.isIntersecting || speaking) return
  speaking = true
  for (const text of phrases) { await speak(text); await wait(1300) }
  speaking = false
}, { threshold: 1 }).observe(sound)

// The chat comes in, one message after the other.

const thread = $('.thread')
if (!still.matches) {
  thread.classList.add('live')
  enter(thread, async () => { for (const text of all('li', thread)) { text.classList.add('in'); await wait(text.classList.contains('me') ? 900 : 1300) } }, .5)
}
