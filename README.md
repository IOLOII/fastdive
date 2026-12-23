# Fastdive

Talk to your Mac and watch it work. Fastdive is a small companion for macOS: a pointer with a face. It listens all the time, looks at your screen when you ask, does what you said, talks back and draws on the screen, with the [Claude Code](https://code.claude.com/docs) that you already have, or with your own key for the Claude API or Google Gemini.

**[Download for Mac](https://github.com/velofy/fastdive/releases/latest/download/Fastdive-mac.dmg)** · [fastdive.velofy.co](https://fastdive.velofy.co)

It is an open source answer to OpenAI's Skydive, for people who use Claude.

## Use it

1. Drag Fastdive to Applications and open it. Apple has not notarised it, so macOS blocks the first start: open System Settings, then Privacy & Security, and choose Open Anyway.
2. Fastdive finds your Claude Code and connects. If you do not have it, the setup window helps you install it and sign in, or you choose **Claude API** or **Google Gemini** there and paste a key.
3. Allow the microphone, Accessibility and Screen Recording.
4. Talk. "Fastdive, what is this?" or just "Open my calendar". When you stop, it starts.

It answers aloud, and you can go on without its name: "And the second one?" Talk over it and it listens. Say "no, the small one" while it works and it changes course. English, Hindi and both in one sentence work, and so do the other languages of macOS dictation, one at a time.

Say "show me how to…" and it points at the next thing to press, and leaves the pressing to you. Say "stop", press Escape, click, type or grab the mouse, and it lets go.

It also draws. Say "circle what I still have to fill" or "sketch how this works", and it scribbles on the screen by hand. The drawing stays, and your clicks go through it. Say "clear it", press Escape, or use the X that comes up beside it.

Its colour tells what it does: blue listens, violet thinks, orange works, amber asks you something, pink is done.

In the menu:

- **Always Listen** keeps the ear open. Off, it listens when you press **Control-Option-D** or choose Talk to Fastdive. You can also hold the keys while you talk.
- **Only When I Say “Fastdive”** is for rooms with other people. Then all but "stop" needs its name, also the answer to its question. Without it, a sentence that sounds like a request is enough.
- **Speak Its Answers** turns the voice off. It is silent by itself while you are in a call or the sound is muted. It takes the best voice on your Mac. macOS has much better ones to download, in System Settings under Accessibility.
- **Thinks With** changes between Claude Code, the Claude API and Google Gemini.

It needs macOS 26 or later on Apple silicon.

## What it will not do without you

- It asks before it sends, posts, pays, orders, deletes or discards, and before Return in a chat or a terminal. Only a click says yes.
- It never types into a password field and never answers a permission question of macOS.
- It leaves password managers out of the picture and out of the list.
- **Ask Before Every Action**, in the menu, makes it ask before everything.

No list of rules is complete. Watch it work, as you would watch a new colleague.

## Where things go

- Your voice becomes text on the Mac itself, with Apple's speech model. The sound goes nowhere and is not kept. Siri and Dictation can stay off.
- Words that are not meant for Fastdive are forgotten on the spot. It goes by its name, by whether a sentence sounds like a request, and by whether you two are talking already. It can be wrong about that. **Only When I Say “Fastdive”** makes it strict. While another app uses the microphone or plays sound on the speakers, it wants the name, or a request right after you two talked.
- The ear closes while the screen is locked or asleep. macOS shows its orange dot for as long as it is open.
- A picture of the screen, the names of the controls in the front window and your words go to what you chose to think with: when you ask, and after its steps. That can begin in the short silence before Fastdive is sure that you are done. With Claude Code they go to Anthropic through your own account and count toward your plan. With a key they go straight to Anthropic or to Google, and you pay there for what you use. With a free key, Google may use them to improve its products, and people there may read them.
- A key is kept in your login keychain. It goes to its own provider and nowhere else. **Remove Key** in the setup window deletes it.
- Velofy gets nothing. Fastdive writes no pictures, words or history to disk, and Claude Code runs with its session files off. After ten quiet minutes the session ends.

## How it works

```
you speak ─► Voice ─► engine ─► claude (one warm session, Sonnet 5.6)
                        ▲  │            │
             Eyes ──────┘  └─► Hands ◄──┘ steps, while they are still being written
```

| Part | Where | What it does |
| --- | --- | --- |
| Engine | `core/src/*.rt` | Decides everything: reads the screen, talks to Claude Code, weighs each step, asks, stops. Written in [Rattle](https://github.com/anthropics/rattle). |
| Promises | `core/src/kernel.rt` | Four functions with contracts that the Rattle compiler proves. |
| Mac parts | `Sources/FastdiveKit` | Eyes (accessibility tree and picture), Hands (pointer, keys, menus), Watch (your takeover), and the session: Claude Code, the Claude API or Gemini. |
| App | `Sources/Fastdive` | Menu bar, mascot, voice, ears, drawings, setup. |
| Probe | `Sources/fastdive-probe` | Tries the parts from the command line. |

It is fast because nothing waits for its turn. Claude Code is already running when you speak. The list and the picture of the screen go with your words, so Claude's first answer is a step and not a look around. Each step runs as soon as it is complete, while Claude still writes the next one. And Claude starts at your first short silence: if you go on talking, what it had is thrown away unseen.

### The proof

Rattle's compiler proves that the engine is memory safe, and that these always hold:

- nothing runs after Stop, and nothing left over from an earlier request runs
- a step above the allowed risk runs only after a yes
- the pointer never leaves the screen
- a glide of the pointer never takes longer than 180 ms

Rattle is a research preview and builds only for x86-64 Linux. The Mac app compiles the same files with Rust, and `core/portable/build.rs` takes the contracts out for it. The proof does not cover that build, the C interface, the Swift parts, or whether the risk rules in `core/src/guard.rt` name every risky button.

## Build it

You need macOS 26, the Command Line Tools and Rust.

```sh
scripts/build-app.sh          # dist/Fastdive.app and dist/Fastdive-mac.dmg
cd core && cargo test         # the engine's checks: whole requests, played from both sides
swift test                    # the sessions with a key, against a provider that is only played
tools/rattle.sh check         # the same engine, compiled by Rattle in a container
tools/rattle.sh prove         # with the proofs
```

## Thanks

Fastdive began as a rewrite of [Dive Makeup](https://github.com/web-casa/divemakeup) by web-casa, a cross-platform companion in Go. The code here is new, and it keeps lessons from there: the risky words in eight languages, the care around password fields, and how to type and click on a Mac without surprises. See [NOTICE](NOTICE).

Apache License 2.0. Not affiliated with Anthropic, Google, OpenAI or Apple.
