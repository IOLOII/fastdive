import { Arrow } from './arrow.js'

// The mascot looks around for the page.
const lost = new Arrow(document.querySelector('.pointer'), true), still = matchMedia('(prefers-reduced-motion: reduce)').matches
let last = performance.now()
addEventListener('resize', () => lost.fit())
requestAnimationFrame(function frame(now) {
  lost.look = [Math.sin(now / 900) * .9, Math.sin(now / 1500) * .4]
  lost.step((now - last) / 1000, now)
  lost.draw()
  last = now
  if (!still) requestAnimationFrame(frame)
})
