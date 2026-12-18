#!/bin/zsh
# Launch, check and tear down the Sidekick debug instance for a verification run.
#   sk-verify.sh launch [--foreground] [notes-folder]   build, start headless on a scratch copy of the fixtures, wait until usable
#   sk-verify.sh doctor                  read-only: is the running instance worth driving?
#   sk-verify.sh cleanup                 stop the instance this script started, remove scratch state (never evidence)
#   sk-verify.sh evidence <slug>         make and print an evidence folder: .scratch/verify-evidence/<date>-<slug>
# One debug instance at a time: port, scratch bundle and notes copy are fixed.
set -u
REPO="$(cd "$(dirname "$0")/../../.." && pwd)"
PORT=4567
S="${TMPDIR:-/tmp}"; S="${S%/}/sidekick-debug"          # same folder as Scripts/debug-harness/debug-launch.sh
EXE="$S/SidekickDebug.app/Contents/MacOS/Sidekick"
PIDFILE="$S/verify.pid"
URL="http://127.0.0.1:$PORT"

port_pid() { lsof -nP -iTCP:$PORT -sTCP:LISTEN -t 2>/dev/null | head -1; }
pid_exe()  { ps -o comm= -p "$1" 2>/dev/null; }
# True when the pid runs the scratch debug bundle (compared by file identity, so /T//x and /T/x are equal).
is_ours()  { local e; e=$(pid_exe "$1"); [[ -n "$e" && -e "$e" && "$e" -ef "$EXE" ]]; }
locked()   { ioreg -n Root -d1 | grep -q '"CGSSessionScreenIsLocked" = Yes'; }
# A sleeping display paints nothing, so every capture is black (seen on the Mini, which has no monitor).
asleep()   { python3 -c 'import ctypes,ctypes.util as u; g=ctypes.cdll.LoadLibrary(u.find_library("CoreGraphics")); g.CGDisplayIsAsleep.restype=ctypes.c_bool; g.CGMainDisplayID.restype=ctypes.c_uint32; raise SystemExit(0 if g.CGDisplayIsAsleep(g.CGMainDisplayID()) else 1)'; }
wake()     { caffeinate -u -t 2; }                       # declares user activity, which wakes the display
md_count() { (cd "${1:-$S/notes}" 2>/dev/null && find . -maxdepth 2 -type f -name '*.md' -not -path '*/.*' | grep -c .); }   # top level and its folders = the notes the store must list
state()    { curl -s -m 5 "$URL/state"; }
field()    { python3 -c 'import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1], {"d": d, "len": len}))' "$1"; }

case "${1:-}" in
launch)
  # Headless by default: the app never activates and its windows sit behind the desktop, so the run leaves the
  # person's keyboard and screen alone. --foreground only for what needs real focus (see SKILL.md).
  MODE=headless; [[ "${2:-}" == --foreground ]] && { MODE=foreground; shift; }
  NOTES="${2:-$REPO/Scripts/debug-harness/fixtures}"
  if locked; then echo "FAIL: the screen is locked; captures are blank"; exit 1; fi
  if asleep; then wake; asleep && { echo "FAIL: the display is asleep and did not wake; captures would be black"; exit 1; }; fi
  P=$(port_pid)
  if [[ -n "$P" ]] && ! is_ours "$P"; then
    echo "FAIL: port $PORT is held by pid $P ($(pid_exe "$P")), which this script did not start. Not touching it."; exit 1
  fi
  (cd "$REPO" && swift build 2>&1 | tail -1) || exit 1
  "$REPO/Scripts/debug-harness/debug-launch.sh" "$NOTES" $PORT $MODE || exit 1
  case "$(cd "$NOTES" && pwd)" in "$REPO"/*) LIVE="$S/notes" ;; *) LIVE="$(cd "$NOTES" && pwd)" ;; esac   # in-repo folders are copied
  for i in {1..40}; do                                   # ready = harness answers AND the store lists every .md file
    P=$(port_pid)
    if [[ -n "$P" ]] && is_ours "$P" && [[ "$(state | field 'len(d["notes"])' 2>/dev/null)" == "$(md_count "$LIVE")" ]]; then
      echo "$P" > "$PIDFILE"
      echo "READY pid=$P url=$URL notes=$LIVE mode=$MODE"; exit 0
    fi
    sleep 0.5
  done
  echo "FAIL: not ready after 20 s (run: $0 doctor)"; exit 1 ;;

doctor)
  RC=0
  ok()  { echo "ok    $1"; }
  bad() { echo "FAIL  $1"; RC=1; }
  locked && bad "screen is locked" || ok "screen unlocked"
  asleep && bad "display is asleep, captures are black (fix: caffeinate -u -t 2)" || ok "display awake"
  P=$(port_pid)
  if [[ -z "$P" ]]; then bad "nothing listens on $PORT (run: $0 launch)"; exit 1; fi
  is_ours "$P" && ok "port $PORT owned by the scratch debug bundle (pid $P)" || bad "port $PORT owned by pid $P: $(pid_exe "$P") — not our instance, do not drive it"
  [[ -f "$PIDFILE" && "$(cat "$PIDFILE")" == "$P" ]] && ok "pid matches the one launch recorded" || bad "pid $P was not recorded by launch"
  # The bundle copy is re-signed, so its bytes differ from the build output; compare ages instead.
  [[ "$REPO/.build/debug/Sidekick" -nt "$EXE" ]] && bad "bundle binary is older than .build/debug/Sidekick (relaunch)" || ok "bundle binary is the current debug build"
  NEWER=$(find "$REPO/Sources" "$REPO/Package.swift" -newer "$REPO/.build/debug/Sidekick" -type f | head -3)
  [[ -z "$NEWER" ]] && ok "build is newer than every source file" || bad "sources changed after the build: ${NEWER//$'\n'/, } (relaunch)"
  ARGS=$(ps -o args= -p "$P"); FOLDER="${ARGS##*--debug-notes-folder }"
  if [[ "$ARGS" != *"--debug-notes-folder "* ]]; then bad "no --debug-notes-folder: the instance runs on the REAL notes folder, do not drive it"
  elif [[ "$FOLDER" == "$REPO"/* ]]; then bad "notes folder is inside the repo (tracked files): $FOLDER"
  else ok "notes folder: $FOLDER"; fi
  ST=$(state)
  if [[ -z "$ST" ]]; then bad "/state does not answer"; exit 1; fi
  print -r -- "$ST" | field '"ok    state: notes=%d panelVisible=%s appIsActive=%s editorMounted=%s headless=%s" % (len(d["notes"]), d["panelVisible"], d["appIsActive"], d["editor"] is not None, d.get("headless"))'
  if [[ "$(print -r -- "$ST" | field 'd.get("headless")')" == True ]]; then
    [[ "$(print -r -- "$ST" | field 'd["appIsActive"]')" == False ]] && ok "headless: the app is not active" || bad "headless but the app is active: it took focus (cleanup, then launch again)"
  fi
  [[ "$(print -r -- "$ST" | field 'len(d["notes"])')" == "$(md_count "$FOLDER")" ]] || bad "store note count differs from the .md files in $FOLDER"
  exit $RC ;;

cleanup)
  P=""; [[ -f "$PIDFILE" ]] && P=$(cat "$PIDFILE")
  if [[ -n "$P" ]] && is_ours "$P"; then
    kill "$P"; for i in {1..20}; do kill -0 "$P" 2>/dev/null || break; sleep 0.25; done
    kill -0 "$P" 2>/dev/null && { echo "FAIL: pid $P still alive"; exit 1; }
    echo "stopped pid $P"
  else
    echo "no recorded instance running (nothing killed)"
  fi
  case "$S" in */sidekick-debug) rm -rf "$S"; echo "removed $S" ;; esac
  echo "evidence kept in $REPO/.scratch/verify-evidence/" ;;

evidence)
  D="$REPO/.scratch/verify-evidence/$(date +%Y-%m-%d)-${2:?slug required}"
  mkdir -p "$D"; echo "$D" ;;

*) sed -n 2,7p "$0"; exit 2 ;;
esac
