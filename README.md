# fastdive.velofy.co

The site for [Fastdive](https://github.com/velofy/fastdive). Static HTML, CSS and JavaScript, served by GitHub Pages from this branch. No build step, no analytics, no cookies.

- `install.sh` is what the line on the page runs. It gets the newest release, so a release has to keep the names `Fastdive-mac.dmg` and `SHA256SUMS`, and the app has to keep its signing key.
- `arrow.js` draws the app's own mascot, with the same numbers as `Mascot.swift` and `face.rt`.
- `field.js` paints the coloured paper: sheets out of focus with film grain, drifting slowly, in the colours of the SignedBooks site. The voice of a mascot runs through them in waves. Light sheets stay away from words.
- `app.js` runs the page: the panels, the big mascots, and the small one that does what was asked. Escape or a click stops it, as in the app.
- `scenes.js` holds what happens further down, when it comes into view.
- `assets/run.mp4` is one take of the app at real speed on our own test form. `assets/show.mp4` is drawn by the app's own ink code (`Ink.swift`) over a picture of our own savings chart. The stills are from the app too.
- The first panel changes its colour with the mood of the mascot: petrol at rest, ochre when it listens, green when it thinks, aubergine when it is happy.
- Without JavaScript, or for people who prefer less motion, everything is there and nothing moves by itself.
- Fonts: Parkinsans and Commit Mono, both under the SIL Open Font License (`fonts/`).
- `stamp.py` puts a version behind the address of each style and script, because the host lets browsers keep every file for ten minutes. Run it before each commit, or people who come back get the new page with the old styles.
