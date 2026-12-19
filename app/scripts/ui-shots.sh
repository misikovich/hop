#!/bin/sh
# Capture Freefall UI screenshots into ../.scratch/ui/, each cropped to a
# Freefall-owned window (the demo stage or an app window), never the desktop.
#
#   scripts/ui-shots.sh [overlay|windows|hop|--wake|all]
#
# Builds the required targets automatically, uses `freefall-client overlay-demo`
# (own backdrop, no input injected) and `FreefallApp --shot NAME` (renders one
# window offscreen-safe and exits). `hop` / `--wake` captures `hop-ready` and
# `hop-working` in light and dark themes from the wake-enabled
# `build/Freefall.app/Contents/MacOS/Freefall` bundle so Voice activation is
# rendered with its active switch state.
set -eu
cd "$(dirname "$0")/.."
OUT="../.scratch/ui"
mkdir -p "$OUT"
FREEFALL_CLIENT=".build/debug/freefall-client"
APP=".build/debug/FreefallApp"
WAKE_APP="build/Freefall.app/Contents/MacOS/Freefall"
WHAT="${1:-all}"
case "$WHAT" in
  overlay|windows|hop|--wake|all) ;;
  -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
  *) echo "usage: $0 [overlay|windows|hop|--wake|all]" >&2; exit 2 ;;
esac

FRAME="$(mktemp -t ffframe)"
trap 'rm -f "$FRAME"' EXIT

wait_for_frame() {  # frame_file pid [timeout_tenths]
  file="$1"; pid="$2"; limit="${3:-100}"
  i=0
  while [ "$i" -lt "$limit" ]; do
    if [ -s "$file" ]; then return 0; fi
    kill -0 "$pid" 2>/dev/null || return 1
    sleep 0.1
    i=$((i + 1))
  done
  return 1
}

wait_for_file() {  # path pid [timeout_tenths]
  file="$1"; pid="$2"; limit="${3:-25}"
  i=0
  while [ "$i" -lt "$limit" ]; do
    if [ -s "$file" ]; then return 0; fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
    i=$((i + 1))
  done
  [ -s "$file" ]
}

build_client() {
  echo "==> swift build -c debug --product freefall-client"
  swift build -c debug --product freefall-client >/dev/null
}

build_app() {
  echo "==> swift build -c debug --product FreefallApp"
  swift build -c debug --product FreefallApp >/dev/null
}

build_wake_app() {
  echo "==> building wake-enabled debug Freefall.app"
  FREEFALL_WAKE=1 FREEFALL_CONFIG=debug FREEFALL_SIGNING="${FREEFALL_SIGNING:-adhoc}" scripts/bundle.sh >/dev/null
}

shot_overlay() {  # state theme delay
  : > "$FRAME"
  "$FREEFALL_CLIENT" overlay-demo --state "$1" --theme "$2" --seconds "$(echo "$3 + 1.5" | bc)" --frame-file "$FRAME" >/dev/null 2>&1 &
  pid=$!
  if wait_for_frame "$FRAME" "$pid"; then
    sleep "$3"
    screencapture -x -R "$(cat "$FRAME")" "$OUT/overlay-$1-$2.png"
  else
    echo "warning: timed out waiting for frame ($1/$2)" >&2
  fi
  wait "$pid" 2>/dev/null || true
  echo "$OUT/overlay-$1-$2.png"
}

shot_sheet() {  # theme
  : > "$FRAME"
  "$FREEFALL_CLIENT" overlay-demo --sheet --theme "$1" --seconds 3.5 --frame-file "$FRAME" >/dev/null 2>&1 &
  pid=$!
  if wait_for_frame "$FRAME" "$pid"; then
    sleep 1.2
    screencapture -x -o -l "$(cat "$FRAME")" "$OUT/buddy-states-$1.png"
  else
    echo "warning: timed out waiting for sheet frame ($1)" >&2
  fi
  wait "$pid" 2>/dev/null || true
  echo "$OUT/buddy-states-$1.png"
}

shot_window() {  # binary name theme [dest]
  bin="$1"; name="$2"; theme="$3"; dest="${4:-$OUT/$name-$theme.png}"
  : > "$FRAME"
  rm -f "$dest"
  "$bin" --shot "$name" --theme "$theme" --frame-file "$FRAME" --out "$dest" >/dev/null 2>&1 &
  pid=$!
  if wait_for_frame "$FRAME" "$pid"; then
    if ! wait_for_file "$dest" "$pid" 25; then
      screencapture -x -o -l "$(cat "$FRAME")" "$dest"
    fi
  else
    echo "warning: timed out waiting for window frame ($name/$theme)" >&2
  fi
  wait "$pid" 2>/dev/null || true
  echo "$dest"
}

if [ "$WHAT" = overlay ] || [ "$WHAT" = all ]; then
  build_client
  for theme in light dark; do shot_sheet "$theme"; done
  shot_overlay listening light 1.6
  shot_overlay thinking light 1.6
  shot_overlay working light 1.05
  shot_overlay waiting light 2.4
  shot_overlay waiting dark 2.4
  shot_overlay paused light 1.6
  shot_overlay error light 1.0
  shot_overlay done light 2.0
fi
if [ "$WHAT" = windows ] || [ "$WHAT" = all ]; then
  build_app
  for theme in light dark; do
    for w in popover popover-demo onboarding onboarding-share onboarding-permissions onboarding-voice onboarding-practice disclosure settings history; do
      shot_window "$APP" "$w" "$theme"
    done
  done
fi
if [ "$WHAT" = hop ] || [ "$WHAT" = --wake ] || [ "$WHAT" = all ]; then
  build_wake_app
  for theme in light dark; do
    for w in hop-ready hop-working; do
      shot_window "$WAKE_APP" "$w" "$theme"
    done
  done
fi
