#!/bin/sh
# Installs Fastdive, or brings it up to date:
#
#   curl -fsSL https://fastdive.velofy.co/install.sh | sh
#
# It downloads the newest release from GitHub, checks it twice and puts Fastdive into Applications.
# It needs no password, changes no settings and sends nothing.
#
# Apple has not notarised Fastdive. The two checks here are Velofy's own: the file is the one that
# the release names, and the app was signed with Fastdive's key.
set -eu

from=https://github.com/velofy/fastdive/releases/latest/download
key='identifier "co.velofy.fastdive" and certificate leaf = H"4a705e22696aa05f10e6c92f7bfb2c3d78b509a0"'

stop() {
  echo "Fastdive was not installed: $1" >&2
  exit 1
}

# All of it is read before any of it runs, so a download that breaks off does nothing.
main() {
  [ "$(uname -s)" = Darwin ] || stop "it is an app for the Mac."
  # A Terminal under Rosetta says x86_64 on Apple silicon too.
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] || stop "it needs a Mac with Apple silicon."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || stop "it needs macOS 26 or later."

  to=${FASTDIVE_TO:-/Applications}
  [ -d "$to" ] && [ -w "$to" ] || stop "you may not change $to. Sign in as an administrator, or set FASTDIVE_TO to another folder."
  app=$to/Fastdive.app
  new=$to/.Fastdive.new.app

  work=$(mktemp -d)
  trap 'hdiutil detach -quiet "$work/disk" 2>/dev/null || true; rm -rf "$work" "$new"' EXIT
  trap 'exit 1' HUP INT TERM

  echo "Downloading Fastdive…"
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 -o "$work/Fastdive-mac.dmg" "$from/Fastdive-mac.dmg" || stop "the download failed."
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 -o "$work/SHA256SUMS" "$from/SHA256SUMS" || stop "the download failed."
  (cd "$work" && shasum -a 256 -c SHA256SUMS >/dev/null 2>&1) || stop "the file is not the one that was released."

  mkdir "$work/disk"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/disk" "$work/Fastdive-mac.dmg" >/dev/null 2>&1 || stop "the disk image does not open."
  codesign --verify --strict -R="$key" "$work/disk/Fastdive.app" 2>/dev/null || stop "it does not have Fastdive's signature."

  rm -rf "$new"
  ditto "$work/disk/Fastdive.app" "$new"
  if pgrep -qf "^$app/Contents/MacOS/Fastdive"; then
    osascript -e 'tell application id "co.velofy.fastdive" to quit' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
      pgrep -qf "^$app/Contents/MacOS/Fastdive" || break
      sleep 0.25
    done
    ! pgrep -qf "^$app/Contents/MacOS/Fastdive" || stop "the old one is still busy. Quit Fastdive and try again."
  fi
  rm -rf "$app"
  mv "$new" "$app"

  echo "Fastdive $(defaults read "$app/Contents/Info" CFBundleShortVersionString) is in $to."
  [ -n "${FASTDIVE_QUIET:-}" ] || open "$app"
  echo "Allow the microphone, Accessibility and Screen Recording in its window. Then say: “Fastdive, what is this?”"
}

main
