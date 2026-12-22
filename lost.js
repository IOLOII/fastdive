import { Ball } from './ball.js'

// The ball looks around for the page.
const ball = new Ball(document.querySelector('.ball')), still = matchMedia('(prefers-reduced-motion: reduce)').matches
let last = performance.now()
addEventListener('resize', () => ball.fit())
requestAnimationFrame(function frame(now) {
  ball.look = [Math.sin(now / 900) * .9, Math.sin(now / 1500) * .4]
  ball.step((now - last) / 1000, now)
  ball.draw()
  last = now
  if (!still) requestAnimationFrame(frame)
})
