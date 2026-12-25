<p align="center">
  <a href="https://fastdive.velofy.co/"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo-dark.svg">
    <img alt="Fastdive" src="docs/images/logo-light.svg" width="380">
  </picture></a>
</p>

<p align="center"><strong>Talk to your Mac and watch it work.</strong></p>

<p align="center">
  <a href="https://github.com/velofy/fastdive/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/velofy/fastdive?color=F55C33&label=release"></a>
  <img alt="Runs on macOS 15 or later" src="https://img.shields.io/badge/macOS-15_or_later-18181A?logo=apple&logoColor=white">
  <img alt="Written in Swift" src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white">
  <a href="docs/HOW-IT-WORKS.md#the-proof"><img alt="Engine proved with Rattle" src="https://img.shields.io/badge/engine-proved_with_Rattle-18181A"></a>
  <a href="#imessage-and-facetime-with-chert"><img alt="iMessage and FaceTime line with Chert" src="https://img.shields.io/badge/iMessage_%26_FaceTime-with_Chert-34C759?logo=imessage&logoColor=white"></a>
  <a href="LICENSE"><img alt="License: Apache 2.0" src="https://img.shields.io/badge/license-Apache_2.0-18181A"></a>
</p>

<p align="center">
  <a href="https://github.com/velofy/fastdive/releases/latest/download/Fastdive-mac.dmg"><strong>Download for Mac</strong></a> ·
  <a href="https://fastdive.velofy.co/">Website</a> ·
  <a href="#install">Install</a> ·
  <a href="#imessage-and-facetime-with-chert">iMessage and FaceTime</a> ·
  <a href="#free-pro-and-max">Pricing</a> ·
  <a href="#if-something-doesnt-work">Help</a> ·
  <a href="docs/HOW-IT-WORKS.md">How it works</a>
</p>

<p align="center">
  <img alt="Fastdive fills in a form after one spoken sentence: it types a name and a city, picks a plan, ticks a box and saves" src="docs/images/run.webp" width="760">
</p>

Fastdive is a small companion for the Mac: a pointer with a face. It's always listening, looks at your screen when you ask, does what you said, talks back and draws on the screen. It thinks with the Claude Code you already have.

**Away from your Mac?** Host Fastdive on a line from [Chert](https://chert.dev/), then text it on iMessage or call it on FaceTime. [How that works](#imessage-and-facetime-with-chert)

## Install

You need a Mac with Apple silicon and macOS 15 or later.

> **This fork (`macos15-compat`)** replaces the macOS 26-only `SpeechAnalyzer` /
> `SpeechTranscriber` pipeline with `SFSpeechRecognizer` + `requiresOnDeviceRecognition`,
> and removes the two macOS 26-only `.buttonSizing(.flexible)` calls. Speech still stays on
> your Mac, but partial results are slower and fewer languages support on-device recognition.
> The upstream installer at `fastdive.velofy.co/install.sh` still requires macOS 26; build
> this fork with `scripts/build-app.sh` (or use the DMG from this branch's releases).

Paste this into Terminal (official upstream, macOS 26+):

```sh
curl -fsSL https://fastdive.velofy.co/install.sh | sh
```

[The script](https://fastdive.velofy.co/install.sh) downloads the newest release, checks its checksum and signature, puts Fastdive in Applications and opens it. Run it again to update.

Or use Homebrew:

```sh
brew install --cask velofy/tap/fastdive
```

Then:

1. **Connect it.** Fastdive finds your Claude Code by itself. If it isn't there, the setup window has a button that installs it and one to sign in.
2. **Allow three things** in the setup window. After Screen Recording, reopen Fastdive.

| Permission | What for |
| --- | --- |
| Microphone | To hear you. The sound stays on your Mac. |
| Accessibility | To read the controls, move the pointer and type. |
| Screen Recording | To see what's on the screen when you ask. |

Now say **"Fastdive, what is this?"**

### Or let Claude Code do it

Paste this into [Claude Code](https://code.claude.com/docs):

```text
Install Fastdive on this Mac and get it running. It's a free, open source voice companion that works through my Claude Code: https://github.com/velofy/fastdive

1. Check that this Mac has Apple silicon and macOS 26 or later. If not, stop and tell me.
2. Read https://fastdive.velofy.co/install.sh. It downloads the newest release from GitHub, checks its checksum and signature, and puts Fastdive in Applications. Tell me that Apple hasn't notarised Fastdive, and ask me before you go on.
3. Run it without opening the app yet: curl -fsSL https://fastdive.velofy.co/install.sh | FASTDIVE_QUIET=1 sh
4. Run "claude auth status" without showing my account details. If I'm not signed in, ask me to run "claude auth login" myself.
5. Open Fastdive. Its setup window asks for the microphone, Accessibility and Screen Recording. Ask me to allow all three myself, and to reopen Fastdive after Screen Recording. Don't change privacy settings for me.
6. When it runs, tell me to say: "Fastdive, what is this?"
```

### Why does macOS warn me about the disk image?

Apple hasn't notarised Fastdive, which means that Apple hasn't checked it. Browsers mark what they download, and macOS stops a marked app that Apple hasn't checked. It says so about any such app, whatever is in it.

`curl` doesn't mark its files, and Velofy's Homebrew tap takes the mark off. You then trust Velofy instead of Apple's check, so both make sure that you get the released file, and [the source](https://github.com/velofy/fastdive) is open.

If you still prefer the [disk image](https://github.com/velofy/fastdive/releases/latest/download/Fastdive-mac.dmg): drag Fastdive to Applications, open it and click **Done** in the warning, not Move to Trash. Then open System Settings, go to Privacy & Security, scroll down and choose **Open Anyway**.

## Things to say

| Say | And it |
| --- | --- |
| "Fastdive, open my calendar" | does it. You can leave the name out when it's clear that you ask for something. |
| "Click Save", "scroll down", "new tab" | does it at once, without a model. |
| "And the second one?" | goes on with the conversation. |
| "No, the small one" | changes course while it works. |
| "Show me how to add a folder" | points at the next thing to press, and leaves the pressing to you. |
| "Circle what I still have to fill" | draws on the screen by hand. "Clear it" wipes the ink. |
| "Stop" | lets go. Escape, a click, a key or a grab of the mouse do the same. |

You can talk over it, and it listens. English, Hindi and both in one sentence work. If you ask in Hinglish, you read Hinglish. It also understands the other languages of macOS dictation, one at a time.

Its colour tells what it does: blue listens, violet thinks, orange works, amber asks you something, pink is done.

<p align="center">
  <img alt="A savings chart with a ring, an arrow and handwriting drawn on top of it" src="docs/images/show.webp" width="430">
  <img alt="Fastdive asks before it deletes a customer" src="docs/images/question.webp" width="430">
</p>

<a id="call-your-mac"></a>
## iMessage and FaceTime, with Chert

[Chert](https://chert.dev/) gives Fastdive a line of its own. Text it on iMessage or call it on FaceTime from anywhere: it does the work on your Mac and answers the same way.

> **You:** Send Paul the San Francisco quotes.<br>
> **Fastdive:** Send this? 6 files to Paul. Reply yes or no.<br>
> **You:** yes

Chert is a separate paid service with a free 24-hour trial. To set it up:

1. Get a shared line in the [Chert app](https://app.chert.dev) and verify your phone.
2. Make a project key on its Developer page.
3. In Fastdive's menu, choose **Set Up a Phone Line…** and paste the project ID, the key and your number. Now you can text it.
4. For FaceTime, press **Set Up** next to **FaceTime calls**. It opens Terminal once, to sign in with Chert's own command line tool and to connect LiveKit, which carries the sound. This needs Node 22 or 24.

- **Only your number can text it.** Everybody you verify on the line can call it, so verify only yourself.
- **A yes comes by text.** Before it sends, pays or deletes, it texts your number and waits, also during a call. A voice isn't enough. "Stop" always works.
- **The Mac has to be on and unlocked.** Fastdive keeps its screen awake while the line is on.
- **Whoever sits at the Mac goes first.** A key or a grab of the mouse stops it, and it tells you so.
- **It answers with words.** To get a file, ask it to email the file to you.
- On a shared line, a call lasts up to five minutes. What isn't done by then arrives as a text.

## Free, Pro and Max

This app is Free, and all of it is here. Two paid plans are planned, where Velofy pays for the AI. They aren't out yet, and what's in them can still change.

| | Free | Pro, planned | Max, planned |
| --- | --- | --- | --- |
| **Price** | $0 | $20 a month, or $16 a month billed yearly | $100 a month, or $80 a month billed yearly |
| **The AI** | Your Claude Code or your own key | Included, no key | Included, with five times as much use |
| **Faster answers**, from faster servers | | Yes | Yes |
| **A memory** of people, files and how you like things done | | Yes | Yes |
| **Work in the cloud**, also while your Mac sleeps | | | Yes |
| **A FaceTime number**, to call your Fastdive and get work done | [With your own Chert line](#imessage-and-facetime-with-chert) | | Included |

[**Book a call**](https://cal.com/anishfyi) to be among the first. The rest of this page is about Free, also [where things go](#where-things-go).

## Choose what it thinks with

<p>
  <img alt="Claude Code, the default" src="https://img.shields.io/badge/Claude_Code-the_default-D97757?logo=claude&logoColor=white">
  <img alt="Claude API, with your key" src="https://img.shields.io/badge/Claude_API-your_key-D97757?logo=claude&logoColor=white">
  <img alt="Google Gemini, with your key" src="https://img.shields.io/badge/Google_Gemini-your_key-4285F4?logo=googlegemini&logoColor=white">
  <img alt="OpenAI, with your key" src="https://img.shields.io/badge/OpenAI-your_key-18181A">
</p>

Change it in the menu, under **Thinks With**. Claude Code counts toward your Claude plan. For the others, paste a key in the setup window. Fastdive sees whose key it is and connects to that one. It's kept in your login keychain, goes only to its own provider, and **Remove Key** deletes it. You pay the provider for what you use.

## Choose its voice

Fastdive speaks with one natural voice in every language. It runs on your Mac, for free and without a key, and it can say Hindi and English in one sentence. Fastdive gets it by itself after setup: once, 122 MB from Hugging Face, and never over a phone's hotspot or a network with a data limit. Until it's there, you can read the answers.

There are five male voices and five female ones. To pick another one, or to stop or remove the download, open **Setup** and click **Choose** next to **Speaks with**.

The model is [Supertonic 3](https://huggingface.co/FluidInference/supertonic-3-coreml) by Supertone. It learned 31 languages: Arabic, Bulgarian, Croatian, Czech, Danish, Dutch, English, Estonian, Finnish, French, German, Greek, Hindi, Hungarian, Indonesian, Italian, Japanese, Korean, Latvian, Lithuanian, Polish, Portuguese, Romanian, Russian, Slovak, Slovenian, Spanish, Swedish, Turkish, Ukrainian and Vietnamese. With the sounds of Hindi, it also says Marathi, Bengali, Gujarati, Punjabi, Tamil, Telugu, Kannada and Malayalam, with an accent. It can't speak Chinese, Thai, Hebrew or Urdu yet, so you read those answers. Its [licence](https://huggingface.co/FluidInference/supertonic-3-coreml/blob/main/LICENSE) has rules for its use. For example, you may not use it to pretend to be somebody else.

You can also take OpenAI, Google or ElevenLabs there and paste a key. If Fastdive already thinks with your OpenAI or Google key, it uses that one. You pay the company for what you use. No other voice ever steps in: if yours fails, you can read the answer.

## The menu

| Item | What it does |
| --- | --- |
| Always Listen | Keeps the ear open. When it's off, press or hold **Control-Option-D** and talk. |
| Only When I Say "Fastdive" | For rooms with other people. Then everything but "stop" needs its name. |
| Speak Its Answers | Turns the voice off or on. It's silent by itself during calls and while the sound is muted. |
| Microphone | Picks one. **Automatic** prefers the one in your Mac. |
| Only Show Me How | It points, and you press. |
| Ask Before Every Action | It asks before each step, not only the risky ones. |
| Answer My Phone Line | Turns your line on or off, once you have one. |

## If something doesn't work

The first line of the menu says what state Fastdive is in.

| What you see | What to do |
| --- | --- |
| It doesn't hear you | Look for the orange dot in the menu bar. If it's missing, turn on **Always Listen**. If it's there, choose another **Microphone** in the menu. Some headsets send no sound. |
| It hears you but doesn't answer | Say "Fastdive" first. It ignores what doesn't sound like a request, and wants its name while a film or a call is on. |
| "Needs your permission" | Open **Setup** and allow what's missing. After Screen Recording, reopen Fastdive. |
| A permission is on, but it still asks | Remove Fastdive from that list in System Settings with the minus button, then allow it again. |
| "Claude Code is signed out" | Run `claude auth login` in Terminal. |
| It answers, but you hear nothing | Turn up the sound, and check **Speak Its Answers**. |
| It doesn't answer your line | Open **Phone Line…** in the menu. It says what's wrong. Check that the Mac is unlocked. |
| Its voice sounds flat | [Choose another one](#choose-its-voice). |
| Another voice than the one you chose speaks | Open **Setup**. It says what's wrong under **Speaks with**. |

Still stuck? [Open an issue](https://github.com/velofy/fastdive/issues) and say what the first line of the menu shows.

## What it won't do without you

- It asks before it sends, posts, pays, orders, deletes or discards, and before Return in a chat or a terminal. At the Mac, only a click says yes. On your phone line, only a text from your number does.
- It never types into a password field and never answers a permission question of macOS.
- It leaves password managers out of the picture and out of the list.

No list of rules is complete. Watch it work, as you would watch a new colleague.

## Where things go

- **Your voice** becomes text on the Mac itself. The sound goes nowhere and isn't kept. Words that aren't for Fastdive are forgotten on the spot. It can be wrong about which those are, and **Only When I Say "Fastdive"** makes it strict.
- **Your screen** goes to what you chose to think with, when you ask and after each step: a picture, and the names of the controls in the front window. That can begin in the short silence before Fastdive is sure that you're done. With a free Google key, Google may use it to improve its products, and people there may read it.
- **What it says** becomes sound on the Mac itself. Its voice is one download from Hugging Face, which sees your IP address like any website, and nothing that you or Fastdive say. If you choose a voice from OpenAI, Google or ElevenLabs, the words that Fastdive says aloud go to that company, with your own key. With a free Google key, Google may use them, and people there may read them.
- **Your phone line**, if you set one up, takes your texts and calls through Chert, and the sound of a call through LiveKit. Your words are still recognized on the Mac.
- **The ear closes** while the screen is locked or asleep. macOS shows its orange dot for as long as it's open.
- **Velofy gets nothing.** Fastdive writes no pictures, words or history to disk (with a phone line, only the IDs of the texts it has read), and Claude Code runs with its session files off.

## Build it

You need macOS 15, the Command Line Tools and Rust.

```sh
scripts/build-app.sh          # dist/Fastdive.app and dist/Fastdive-mac.dmg
cd core && cargo test         # the engine's checks: whole requests, played from both sides
swift test                    # the sessions and voices with a key, against a provider that is only played
tools/rattle.sh prove         # the engine, compiled and proved by Rattle in a container
```

[How it works](docs/HOW-IT-WORKS.md) explains the parts, the speed and what the proof covers.

<p align="center">
  <a href="https://velofy.co/"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/velofy-dark.svg">
    <img alt="Velofy" src="docs/images/velofy-light.svg" width="44">
  </picture></a>
</p>

<p align="center">Made by <a href="https://velofy.co/">Velofy</a>. Apache License 2.0.<br>Not affiliated with Anthropic, Google, OpenAI, ElevenLabs or Apple. Their names and logos belong to them.</p>
