import { Arrow } from './arrow.js?v=4d235983'
import { Field } from './field.js?v=b1cd5770'

// The mascot looks around for the page.
const $ = selector => document.querySelector(selector), root = document.documentElement
const still = matchMedia('(prefers-reduced-motion: reduce)').matches, night = matchMedia('(prefers-color-scheme: dark)')
const dark = () => root.dataset.theme ? root.dataset.theme === 'dark' : night.matches
const lost = new Arrow($('.pointer'), true), field = new Field($('.field'), 'calm', 3, width => width >= 960 && [.6, 1, .3, .8])
let last = performance.now()

function frame(now) {
  const dt = Math.min((now - last) / 1000, .1)
  lost.look = [Math.sin(now / 900) * .9, Math.sin(now / 1500) * .4]
  lost.step(dt, now)
  lost.draw()
  field.draw(still ? 0 : dt, dark() ? .56 : 1, lost)
  last = now
  if (!still) requestAnimationFrame(frame)
}
addEventListener('resize', () => { lost.fit(); field.fit(); if (still) requestAnimationFrame(frame) })
requestAnimationFrame(frame)
