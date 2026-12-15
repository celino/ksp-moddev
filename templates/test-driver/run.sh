#!/bin/bash
# Runs one TestDriver scenario on the desktop, in a window, and prints the RESULT line.
#   ./run.sh /path/to/KSP scenario.cfg            (build first: ./build.sh /path/to/KSP)
#   SAVE_FROM=/path/to/saves/mysave ./run.sh ...   copies that save to saves/<save = in the scenario> for the run
#   KSP_LAUNCH=tela-acordada ./run.sh ...          a command to put in front of ./KSP.x86_64 (e.g. keep the screen awake)
#   MAX_S=900 ./run.sh ...                         give up after this many seconds (default 900)
#   MENU_S=600 ./run.sh ...                        fail when the main menu is not reached in this many seconds (default off)
#   MAX_EXC=50 ./run.sh ...                        stop and fail when KSP.log has more than this many [EXC] lines (default off)
#   POLL_S=5 ./run.sh ...                          seconds between the checks above (default 5)
#   DRIVER_DLL=/path/TestDriver.dll ./run.sh ...  the driver to install (default <BUILD_DIR>/TestDriver.dll, as build.sh
#                                                  writes it; BUILD_DIR defaults to out/ next to this script)
#   EXTRA=/path/folder ./run.sh ...                its contents go into GameData/zzTestDriver too (packs, crafts, data)
#   KEEP_LOG=1 ./run.sh ...                        keep KSP.log, Player.log, heartbeat.txt and result.txt of the round in
#                                                  OUT_DIR (default ./testdriver-<scenario file>-<date-time>)
#   KEEP_SAVE=1 ./run.sh ...                       with KEEP_LOG: also keep the round's saves/<save> in OUT_DIR/save, so the next
#                                                  round can start from it (SAVE_FROM=<OUT_DIR>/save): a chain of rounds
#   PUT="/src/pack=GameData/ContractPacks/X" ./run.sh ...
#                                                  space-separated src=dest pairs (no spaces inside a path; dest relative to the install) copied in for the
#                                                  round and removed at the end (a pack under test, a mod build); refuses a dest that exists
#   HIDE="GameData/SomeMod GameData/Other" ./run.sh ...   (space-separated, no spaces inside a path)
#                                                  paths (relative to the install) moved aside for the round, to simulate a missing mod;
#                                                  put back at the end, also on Ctrl+C or a crash (a refused start if an earlier run left them)
#   GCENV="GC_FREE_SPACE_DIVISOR=6 GC_PRINT_STATS=1" ./run.sh ...   (space-separated VAR=value, no spaces inside a value)
#                                                  extra environment for the game only (garbage collector settings of Mono's
#                                                  Boehm GC, MONO_GC_PARAMS...); printed at the start of the round
#   IDLE_S=240 ./run.sh ...                        stop when KSP.log has not grown for this many seconds, after the first IDLE_AFTER_S
#                                                  (default 90) seconds (default off)
# Adds GameData/zzTestDriver (and the copied save) to the install and removes them at the end, also on Ctrl+C.
# Exit code: 0 = PASS (RESULT PASS, at least one ASSERT PASS, no FAIL line of the driver)
#            1 = FAIL (RESULT FAIL, any "[TestDriver] ... FAIL" line, or more than MAX_EXC exceptions)
#            2 = no result (crash, hang, timeout, no main menu in MENU_S)
#            3 = INCONCLUSIVE (the round finished without failures but proved nothing: no expect passed)
#            The last line is always "== done rc=N" with that exit code (also on a refused start, a timeout, Ctrl+C or TERM).
# Watch it from outside with:  moddev-wait --log /path/to/KSP/KSP.log 'RESULT (PASS|FAIL)'
# or, for run.sh's own output:  moddev-wait --log run.out --no-process-check 'done rc='
set -uo pipefail
armed=0   # 1 once run.sh starts changing the install: from then on every exit cleans up
finish() { local rc=$?; [ "$armed" = 1 ] && cleanup; echo "== done rc=$rc"; exit "$rc"; }
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
here="$(cd "$(dirname "$0")" && pwd)"
ksp="${1:-}"; scen="${2:-}"; dll="${DRIVER_DLL:-${BUILD_DIR:-$here/out}/TestDriver.dll}"
[ -x "$ksp/KSP.x86_64" ] && [ -f "$scen" ] && [ -f "$dll" ] || { echo "usage: $0 /path/to/KSP scenario.cfg   (after ./build.sh; driver: $dll)" >&2; exit 1; }
[ -z "${EXTRA:-}" ] || [ -d "$EXTRA" ] || { echo "EXTRA=$EXTRA is not a folder" >&2; exit 1; }
if pgrep -x KSP.x86_64 >/dev/null; then echo "KSP is running; wait for it" >&2; exit 1; fi
dest="$ksp/GameData/zzTestDriver"
[ -e "$dest" ] && { echo "$dest already exists; not touching it" >&2; exit 1; }
save=$(sed -n 's/^[[:space:]]*save[[:space:]]*=[[:space:]]*\([^[:space:]/]*\).*/\1/p' "$scen" | head -1)
copied=""
# every check comes before the first change to the install: a refused start leaves nothing behind
if [ -n "${SAVE_FROM:-}" ]; then
  [ -n "$save" ] || { echo "SAVE_FROM is set but the scenario has no save = line" >&2; exit 1; }
  [ -e "$ksp/saves/$save" ] && { echo "$ksp/saves/$save already exists; not touching it" >&2; exit 1; }
fi
hide_dir="$ksp/.hidden-by-run-sh"; hidden=(); put=()
[ -e "$hide_dir" ] && { echo "$hide_dir exists: an earlier run did not put its mods back; look inside and restore by hand" >&2; exit 1; }
for kv in ${PUT:-}; do
  [ -e "${kv%%=*}" ] || { echo "PUT: no ${kv%%=*}" >&2; exit 1; }
  [ -e "$ksp/${kv#*=}" ] && { echo "PUT: $ksp/${kv#*=} already exists; not touching it" >&2; exit 1; }
  for p in ${HIDE:-}; do   # it would be hidden with the mod, and put back with it into the install
    case "${kv#*=}/" in "${p%/}"/*) echo "PUT: ${kv#*=} is inside the hidden path $p" >&2; exit 1;; esac
  done
done
for p in ${HIDE:-}; do [ -e "$ksp/$p" ] || { echo "HIDE: no $ksp/$p" >&2; exit 1; }; done
for kv in ${GCENV:-}; do [[ "$kv" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || { echo "GCENV: '$kv' is not VAR=value" >&2; exit 1; }; done
pid=""
# KSP_LAUNCH may be a wrapper: $pid is then the wrapper, not the game. The launch gets its own process
# group (setsid), and the whole group is stopped and waited for before anything is removed.
stop_game() {
  [ -n "$pid" ] && pgrep -g "$pid" >/dev/null || return 0
  kill -TERM -- "-$pid" 2>/dev/null
  for _ in $(seq "${STOP_S:-60}"); do pgrep -g "$pid" >/dev/null || return 0; sleep 1; done
  echo "== KSP did not stop: killing it"
  kill -KILL -- "-$pid" 2>/dev/null; sleep 1
}
player_log="${PLAYER_LOG:-$HOME/.config/unity3d/Squad/Kerbal Space Program/Player.log}"
keep_logs() {
  [ "${KEEP_LOG:-0}" = 1 ] || return 0
  local out="${OUT_DIR:-$PWD/testdriver-$(basename "$scen" .cfg)-$(date +%Y%m%d-%H%M%S)}"
  mkdir -p "$out" || return 0
  for f in "$ksp/KSP.log" "$player_log" "$dest/PluginData/heartbeat.txt" "$dest/PluginData/result.txt"; do
    [ -f "$f" ] && cp -p "$f" "$out/"
  done
  if [ "${KEEP_SAVE:-0}" = 1 ] && [ -n "$save" ] && [ -d "$ksp/saves/$save" ]; then   # replaces the save of an earlier round
    rm -rf "$out/save.new"; cp -rp "$ksp/saves/$save" "$out/save.new" && rm -rf "$out/save" && mv "$out/save.new" "$out/save"
  fi
  echo "== logs kept in $out"
}
cleanup() {
  stop_game; keep_logs
  rm -rf "$dest" ${copied:+"$copied"}; echo "== removed the driver${copied:+ and the test save}"
  for d in ${put[@]+"${put[@]}"}; do rm -rf "$d"; done
  local p left=0
  for p in ${hidden[@]+"${hidden[@]}"}; do
    [ -e "$hide_dir/$p" ] || [ -L "$hide_dir/$p" ] || continue
    if [ -e "$ksp/$p" ] || [ -L "$ksp/$p" ]; then   # made again during the round: mv would put the mod inside it
      echo "== WARNING: could not put back $p: $ksp/$p exists again; the mod is still in $hide_dir" >&2; left=1
    else
      mkdir -p "$ksp/$(dirname "$p")" && mv "$hide_dir/$p" "$ksp/$p" && echo "== put back $p" \
        || { echo "== WARNING: could not put back $p; the mod is still in $hide_dir" >&2; left=1; }
    fi
  done
  if [ ${#hidden[@]} -gt 0 ] && [ $left = 0 ]; then   # only the note and empty folders: never rm -rf a mod
    rm -f "$hide_dir/README.txt"; find "$hide_dir" -depth -type d -empty -delete 2>/dev/null
  fi
  return 0
}
armed=1
if [ -n "${SAVE_FROM:-}" ]; then
  copied="$ksp/saves/$save"; cp -rp "$SAVE_FROM" "$copied"
  chmod -R u+w "$copied"   # the game has to write to it, also when the source save is read-only
fi
for kv in ${PUT:-}; do put+=("$ksp/${kv#*=}"); mkdir -p "$(dirname "$ksp/${kv#*=}")"; cp -rp "${kv%%=*}" "$ksp/${kv#*=}"; echo "== put ${kv#*=}"; done
if [ -n "${HIDE:-}" ]; then
  mkdir -p "$hide_dir"; printf 'run.sh moved these paths out of the install for a missing-mod round. Move them back to the same relative path.\n' > "$hide_dir/README.txt"
  for p in $HIDE; do hidden+=("$p"); mkdir -p "$hide_dir/$(dirname "$p")"; mv "$ksp/$p" "$hide_dir/$p"; echo "== hidden $p (put back at the end)"; done
fi
mkdir -p "$dest"; [ -n "${EXTRA:-}" ] && cp -rp "$EXTRA"/. "$dest/"
cp -p "$dll" "$dest/TestDriver.dll"; cp -p "$scen" "$dest/scenario.cfg"
rm -f "$ksp/KSP.log"
echo "== running $(basename "$scen"): KSP opens in a window and closes by itself; don't click it"
[ -n "${GCENV:-}" ] && echo "== game environment: $GCENV"
# shellcheck disable=SC2086   # GCENV is a list of VAR=value words on purpose
(cd "$ksp" && exec env ${GCENV:-} setsid ${KSP_LAUNCH:-} ./KSP.x86_64 -screen-fullscreen 0 -screen-width 1280 -screen-height 720 >/dev/null 2>&1) &
pid=$!; start=$(date +%s); guard=""
while kill -0 "$pid" 2>/dev/null; do
  sleep "${POLL_S:-5}"
  el=$(( $(date +%s) - start ))
  if (( el > ${MAX_S:-900} )); then guard=timeout; echo "== timeout after ${el}s: stopping KSP (pid $pid)"; break; fi
  if (( ${IDLE_S:-0} > 0 && el > ${IDLE_AFTER_S:-90} )); then
    last=$(stat -c %Y "$ksp/KSP.log" 2>/dev/null || echo "$(date +%s)")
    if (( $(date +%s) - last > IDLE_S )); then guard=timeout; echo "== KSP.log idle for more than ${IDLE_S}s: stopping KSP"; break; fi
  fi
  if (( ${MENU_S:-0} > 0 && el > MENU_S )) && ! grep -aqE 'Scene Change : From [A-Z]+ to MAINMENU' "$ksp/KSP.log" 2>/dev/null; then
    guard=menu; echo "== no main menu after ${el}s (MENU_S=$MENU_S): stopping KSP"; break
  fi
  if (( ${MAX_EXC:-0} > 0 )); then
    exc=$(grep -ac '^\[EXC ' "$ksp/KSP.log" 2>/dev/null); exc=${exc:-0}
    if (( exc > MAX_EXC )); then guard=exc; echo "== $exc exceptions in KSP.log (MAX_EXC=$MAX_EXC): stopping KSP"; break; fi
  fi
done
stop_game   # the wrapper may be gone while the game is still writing the log
line=$(grep -a '\[TestDriver\] RESULT' "$ksp/KSP.log" 2>/dev/null | tail -1)
echo "${line:-no RESULT line in KSP.log (crash or hang; see heartbeat.txt and Player.log)}"
fails=$(grep -aE '\[TestDriver\] (ASSERT FAIL|.*FAIL:)' "$ksp/KSP.log" 2>/dev/null | head -10)
[ -n "$fails" ] && echo "$fails"
passes=$(grep -ac '\[TestDriver\] ASSERT PASS' "$ksp/KSP.log" 2>/dev/null); passes=${passes:-0}
case "$guard" in exc) exit 1;; timeout|menu) exit 2;; esac
case "$line" in
  *"RESULT FAIL"*) exit 1;;
  *"RESULT PASS"*|*"RESULT INCONCLUSIVE"*)
    [ -n "$fails" ] && { echo "== FAIL: the driver logged a failure above, so this is not a PASS"; exit 1; }
    unmet=$(grep -a '\[TestDriver\] REQUIRE NOT MET' "$ksp/KSP.log" 2>/dev/null | head -1)
    [ -n "$unmet" ] && { echo "== INCONCLUSIVE: a require was not met, so the round proves nothing either way: ${unmet#*REQUIRE NOT MET: }"; exit 3; }
    case "$line" in *"RESULT INCONCLUSIVE"*) echo "== INCONCLUSIVE: nothing was proved (no expect passed)"; exit 3;; esac
    (( passes > 0 )) || { echo "== INCONCLUSIVE: RESULT PASS without any ASSERT PASS line"; exit 3; }
    exit 0;;
  *) exit 2;;
esac
