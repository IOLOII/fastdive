#!/bin/zsh -l
# Gets FaceTime calls ready for Fastdive. The app opens this in Terminal, once.
cd "${0:h}" || exit 1
rm -f .ready
say() { print -P "\n%B$1%b"; }
stop() { say "$1"; print "Fix that, then press Set Up in Fastdive again."; exit 1; }

command -v node >/dev/null || stop "Calls need Node 22 or 24. Get it at https://nodejs.org."
major=$(node -p 'process.versions.node.split(".")[0]')
[[ $major == 22 || $major == 24 ]] || stop "Calls need Node 22 or 24, and this Mac has $(node --version)."

say "1 of 4  Getting the parts"
npm ci --omit=dev --no-audit --no-fund --loglevel=error || stop "npm could not get the parts."

say "2 of 4  Signing in to Chert"
# It says so in words only: the command succeeds also when nobody is signed in.
signed_in() { npx --no-install chert whoami --json 2>/dev/null | grep -q '"signed_in":true'; }
signed_in || npx --no-install chert login
signed_in || stop "Chert did not sign you in."
npx --no-install chert whoami

say "3 of 4  Connecting LiveKit, which carries the sound"
umask 077
touch .env.local
grep -q '^AGENT_NAME=' .env.local || print "AGENT_NAME=fastdive-$(openssl rand -hex 3)" >> .env.local
if ! grep -q '^LIVEKIT_API_SECRET=.' .env.local && ! npx --no-install chert livekit; then
  print "\nChert has no LiveKit keys for this project, so use your own project."
  print "Make one for free at https://cloud.livekit.io, then paste its three values here."
  read -r "url?LIVEKIT_URL: "
  read -r "key?LIVEKIT_API_KEY: "
  read -rs "secret?LIVEKIT_API_SECRET (it stays hidden): "
  print
  [[ -n $url && -n $key && -n $secret ]] || stop "All three values are needed."
  print -r -- "LIVEKIT_URL=$url
LIVEKIT_API_KEY=$key
LIVEKIT_API_SECRET=$secret" >> .env.local
fi

say "4 of 4  Checking the line"
npx --no-install chert doctor || print "\nThe line is not ready yet. Fastdive tries again by itself."

touch .ready
say "Done. In a few seconds you can FaceTime your line. You can close this window."
