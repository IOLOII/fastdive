# How Fastdive works

```
you speak ─► Voice ─► engine ─► Claude (one warm session, Sonnet 5.6)
                        ▲  │            │
             Eyes ──────┘  └─► Hands ◄──┘ steps, while they are still being written
```

| Part | Where | What it does |
| --- | --- | --- |
| Engine | `core/src/*.rt` | Decides everything: reads the screen, talks to Claude Code, weighs each step, asks, stops. Written in [Rattle](https://github.com/anthropics/rattle). |
| Promises | `core/src/kernel.rt` | Four functions with contracts that the Rattle compiler proves. |
| Mac parts | `Sources/FastdiveKit` | Eyes (accessibility tree and picture), Hands (pointer, keys, menus), Watch (your takeover), and the session: Claude Code, or the API of Claude, Gemini or OpenAI. |
| App | `Sources/Fastdive` | Menu bar, mascot, voice, ears, drawings, setup. |
| Probe | `Sources/fastdive-probe` | Tries the parts from the command line. |

## Why it's fast

Nothing waits for its turn.

- Claude Code is already running when you speak.
- The voice runs on the Neural Engine, and makes a whole sentence at once. In our tests, the sound was there 50 to 140 ms after the words, in every language, and about a fifth of a second later when the voice had to be loaded into memory first. It speaks while Claude still writes.
- Claude writes Hindi in Devanagari, because the voice reads it right only like that. `core/src/latin.rt` shows it in the letters that people type.
- The list and the picture of the screen go with your words, so Claude's first answer is a step and not a look around.
- Each step runs as soon as it is complete, while Claude still writes the next one.
- The screen is read while you fall silent, so it's ready when your words are.
- Claude starts at your first short silence. If you go on talking, what it had is thrown away unseen.
- "Open Notes and write milk" opens Notes as soon as you're done, while Claude still thinks about the rest.
- When the new screen itself shows that typing, a choice or a tick worked, Fastdive says so at once and Claude doesn't look again. On a played form, "set the plan to large" took 1.8 seconds from request to spoken answer instead of 3.0 (medians of 4 and 5 real requests). A click on a button like Save still gets the second look.
- Plain requests need no model at all, also several in one sentence: "open Safari", "scroll down", "new tab", "volume up", "google the weather in Delhi", or "click Save" when exactly one control in front has that name. In our tests with a recorded voice, the click came 0.25 to 0.4 seconds after the last word, and 1.3 to 1.4 seconds when Claude chose it. These steps are weighed like all others, so "click Send" still asks first. When the name is not clear, Claude takes over.

After ten quiet minutes the session ends, and the next request starts a new one.

## The proof

Rattle's compiler proves that the engine is memory safe, and that these always hold:

- nothing runs after Stop, and nothing left over from an earlier request runs
- a step above the allowed risk runs only after a yes
- the pointer never leaves the screen
- a glide of the pointer never takes longer than 180 ms

Rattle is a research preview and builds only for x86-64 Linux. The Mac app compiles the same files with Rust, and `core/portable/build.rs` takes the contracts out for it. The proof does not cover that build, the C interface, the Swift parts, or whether the risk rules in `core/src/guard.rt` name every risky button.
