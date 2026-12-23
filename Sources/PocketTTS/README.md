# Pocket TTS

The part of [FluidAudio](https://github.com/FluidInference/FluidAudio) that runs small Pocket TTS models such as Phonon 31m: version 0.18.8, commit `7e73ea3`, Apache License 2.0 (`LICENSE`). The text part is a port of [xn-ptts](https://github.com/gradium-ai/xn-ptts) by Gradium, Apache License 2.0.

It is a copy, because the whole package links all of its speech code into the app, and some of that comes from eSpeak, which is under the GPL. Nothing here does.

Files that differ from the original say so in their first line. All others are the same, so for a newer version, copy them again and look at the six that differ.
