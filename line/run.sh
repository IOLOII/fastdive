#!/bin/zsh -l
# Keeps calls on the line coming to Fastdive. The app starts this, and it ends with the app.
cd "${0:h}" || exit 1
node --env-file=.env.local agent.mjs start >agent.log 2>&1 &
agent=$!
# The line opens when the agent is there to answer.
sleep 3
npx --no-install chert dev --json </dev/null 2>&1 &
line=$!
finish() {
  trap - TERM INT HUP
  # Chert frees the line when it is told to stop, and that takes a moment.
  kill -INT $line 2>/dev/null
  for i in {1..80}; do kill -0 $line 2>/dev/null || break; sleep 0.1; done
  kill $agent $line 2>/dev/null
  exit 0
}
trap finish TERM INT HUP
# The app holds the other end of this pipe. It closes when the app does, for whatever reason.
{ cat >/dev/null; kill -TERM $$ 2>/dev/null; } <&0 &
while kill -0 $agent 2>/dev/null && kill -0 $line 2>/dev/null; do sleep 1; done
finish
