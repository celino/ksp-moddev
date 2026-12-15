#!/bin/bash
# Tests the templates end to end, the way a modder uses them, in a temporary folder (with a space in its path):
#   - templates/mod-repo: new-mod.sh makes ToyMod; validate.py refuses the TODOs, then passes; tools/build.sh (mcs) and
#     dotnet build of Source/ToyMod.csproj compile against the KSP libraries;
#   - templates/test-driver: build.sh compiles; run.sh plays rounds with a FAKE KSP (a script named KSP.x86_64 that writes
#     a KSP.log) and must give the right exit code for PASS, FAIL, INCONCLUSIVE, timeout and the MENU_S / MAX_EXC guards,
#     keep the logs with KEEP_LOG=1, leave no process behind and remove only its own files (paths with spaces), end with
#     "== done rc=N"; the PASS / FAIL / INCONCLUSIVE rules of the driver (TestDriverVerdict.cs, require) run with plain Mono;
#   - bin/moddev-wait (tools/test_moddev_wait.py): a log line, its timeout, and --process-exit with a fake process.
#
#   tools/test-templates.sh [/path/to/KSP]     (or KSP_DIR=/path/to/KSP; inside the ksp-moddev image it is /ksp)
#   TEMPLATES=/other/templates tools/test-templates.sh ...   test another copy of the templates
#   RUN_SH=/my/copy/run.sh tools/test-templates.sh ...      play the fake rounds through a copy's run.sh, which must call
#                                                           "$TESTDRIVER_TEMPLATE/run.sh" (set to the template under test)
#
# Without the KSP libraries (or without mcs / dotnet) the steps that need them are skipped and listed; the fake rounds
# still run. Prints one line per check and ends with "templates: N/N ok" (exit 0) or "templates: N/M ok" (exit 1).
# It refuses to start while a real KSP is running: the fake one has the same process name.
set -uo pipefail
case "${1:-}" in -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0;; esac
here="$(cd "$(dirname "$0")" && pwd)"
tpl="${TEMPLATES:-$here/../templates}"
ksp="${1:-${KSP_DIR:-}}"
[ -d "$tpl/mod-repo" ] && [ -d "$tpl/test-driver" ] || { echo "no templates in $tpl" >&2; exit 1; }
if pgrep -x KSP.x86_64 >/dev/null; then echo "a KSP is running; the fake KSP would be mistaken for it. Try again later." >&2; exit 1; fi
have_ksp=0; [ -n "$ksp" ] && [ -f "$ksp/KSP_Data/Managed/Assembly-CSharp.dll" ] && have_ksp=1

tmp="$(mktemp -d)"; work="$tmp/with space"; mkdir -p "$work" "$tmp/bin"
# every process of a fake round carries this variable: that is how leftovers are found (and only ours are killed)
# (set only on the run.sh command line, so this script's own processes do not carry it)
fake_pids() { grep -lsz "^FAKE_KSP_TAG=$tmp\$" /proc/[0-9]*/environ 2>/dev/null | cut -d/ -f3; }
kill_fakes() { local p; p=$(fake_pids); [ -n "$p" ] && kill -KILL $p 2>/dev/null; return 0; }
trap 'kill_fakes; chmod -R u+w "$tmp"; rm -rf "$tmp"' EXIT
ok=0; total=0; skipped=()
pass() { total=$((total + 1)); ok=$((ok + 1)); echo "ok    $1"; }
fail() { total=$((total + 1)); echo "FAIL  $1"; [ -s "$tmp/out" ] && tail -6 "$tmp/out" | sed 's/^/        /'; }
skip() { skipped+=("$1"); echo "skip  $1: $2"; }
# check NAME CMD...: the command must exit 0
check() { local n="$1"; shift; if "$@" >"$tmp/out" 2>&1; then pass "$n"; else fail "$n"; fi; }

# ---- mod-repo -------------------------------------------------------------------------------------------------------
toy="$work/ToyMod"
check "mod-repo: release.py waits for every CI run and refuses a stale zip" python3 -I -W ignore "$here/test_release_py.py"
check "moddev-wait: a log line, and --process-exit" python3 -I -W ignore "$here/test_moddev_wait.py"
check "mod-repo: new-mod.sh ToyMod" "$tpl/mod-repo/new-mod.sh" ToyMod "$toy" --author "Test Author" --github-user tester
if [ -d "$toy" ]; then
  if (cd "$toy" && python3 tools/validate.py) >"$tmp/out" 2>&1; then fail "mod-repo: validate.py refuses the README TODOs"
  else pass "mod-repo: validate.py refuses the README TODOs"; fi
  sed -i 's/\bTODO\b/Done/g' "$toy/README.md"
  check "mod-repo: validate.py passes once filled in" bash -c 'cd "$1" && python3 tools/validate.py' _ "$toy"
  if [ $have_ksp = 0 ]; then skip "mod-repo: tools/build.sh" "no KSP libraries (give /path/to/KSP or KSP_DIR)"
  elif ! command -v mcs >/dev/null; then skip "mod-repo: tools/build.sh" "no mcs (Mono) here"
  else check "mod-repo: tools/build.sh (mcs)" bash -c 'cd "$1" && tools/build.sh "$2" && test -s GameData/ToyMod/Plugins/ToyMod.dll' _ "$toy" "$ksp"; fi
  if [ $have_ksp = 0 ]; then skip "mod-repo: dotnet build" "no KSP libraries"
  elif ! command -v dotnet >/dev/null; then skip "mod-repo: dotnet build" "no dotnet SDK here"
  else check "mod-repo: dotnet build Source/ToyMod.csproj" bash -c 'cd "$1/Source" && dotnet build -c Release -nologo -v q -p:KspDir="$2" -o "$1/dotnet-out" && test -s "$1/dotnet-out/ToyMod.dll"' _ "$toy" "$ksp"; fi
else skip "mod-repo: the rest" "new-mod.sh made nothing"; fi

# ---- test-driver: build -----------------------------------------------------------------------------------------------
td="$work/test-driver"; cp -rp "$tpl/test-driver" "$td"; rm -rf "$td/out"
[ -n "${RUN_SH:-}" ] && echo "rounds through the copy $RUN_SH"
if [ $have_ksp = 0 ]; then skip "test-driver: build.sh" "no KSP libraries"
elif ! command -v mcs >/dev/null; then skip "test-driver: build.sh" "no mcs (Mono) here"
else check "test-driver: build.sh (mcs)" bash -c '"$1/build.sh" "$2" && test -s "$1/out/TestDriver.dll"' _ "$td" "$ksp"
  # BUILD_DIR: the DLL goes there (a copy with steps of its own keeps its build next to them), and out/ is not touched
  check "test-driver: build.sh with BUILD_DIR" bash -c 'rm -rf "$1/out.keep"; mv "$1/out" "$1/out.keep"
    BUILD_DIR="$3" "$1/build.sh" "$2" && test -s "$3/TestDriver.dll" && test ! -e "$1/out"; rc=$?; mv "$1/out.keep" "$1/out"; exit $rc' \
    _ "$td" "$ksp" "$work/built here"; fi
# the PASS / FAIL / INCONCLUSIVE rule (and require) has no Unity in it: it runs with plain Mono
if ! command -v mcs >/dev/null || ! command -v mono >/dev/null; then skip "test-driver: verdict rules" "no mcs or mono here"
else check "test-driver: verdict rules (PASS, FAIL, INCONCLUSIVE, require)" bash -c 'mcs -nologo -out:"$1/verdict.exe" "$2/test_verdict.cs" "$3/TestDriverVerdict.cs" && mono "$1/verdict.exe"' _ "$tmp" "$here" "$td"; fi
mkdir -p "$td/out"; [ -s "$td/out/TestDriver.dll" ] || echo "fake dll" > "$td/out/TestDriver.dll"   # run.sh only copies it

# ---- test-driver: run.sh with a fake KSP ------------------------------------------------------------------------------
# Spaces on purpose: unquoted, "$tmp/with space/K S P/saves/x" splits into "$tmp/with", "space/K", "S" and "P/saves/x",
# the last three relative to the current folder. The rounds run from "$work", where sentinels wait at those names.
fk="$work/K S P"
mkdir -p "$fk/GameData" "$fk/saves" "$work/space/K" "$work/S"; touch "$tmp/with" "$work/space/K/sentinel" "$work/S/sentinel"
sentinels=("$tmp/with" "$work/space/K/sentinel" "$work/S/sentinel")
cat > "$fk/KSP.x86_64" <<'FAKE'
#!/bin/bash
# fake KSP: behaves as the "fake = <mode>" line of the scenario says, writing KSP.log like the real game
mode=$(sed -n 's/^[[:space:]]*fake[[:space:]]*=[[:space:]]*//p' GameData/zzTestDriver/scenario.cfg | head -1)
L() { echo "[LOG 00:00:00.000] $*" >> KSP.log; }
D() { L "[TestDriver] $*"; }
if [ "$mode" = nomenu ]; then trap '' TERM; L "loading"; sleep 300; exit 0; fi
L "[HighLogic]: =========================== Scene Change : From LOADING to MAINMENU ====================="
[ -n "${PLAYER_LOG:-}" ] && echo "fake Player.log" > "$PLAYER_LOG"
mkdir -p GameData/zzTestDriver/PluginData; echo "frames=1" > GameData/zzTestDriver/PluginData/heartbeat.txt
case "$mode" in
  pass)         D "ASSERT PASS: x eq 1 (got 1)"; D "RESULT PASS (1 of 1 checks passed, 1 expect passed)";;
  fail)         D "ASSERT FAIL: x eq 1 (got 0)"; D "RESULT FAIL (0 of 1 checks passed, 0 expect passed)";;
  inconclusive) D "ASSERT PASS: scene SPH loaded (scene EDITOR)"; D "RESULT INCONCLUSIVE (1 of 1 checks passed, 0 expect passed)";;
  noproof)      D "RESULT PASS (0 of 0 checks passed)";;                       # an older driver: PASS with nothing checked
  waitfail)     D "ASSERT PASS: x eq 1 (got 1)"; D "FAIL: no offer after 240 s"; D "RESULT PASS (1 of 1 checks passed)";;
  extra)        if [ -f GameData/zzTestDriver/extra-marker.txt ] && [ -f GameData/zzTestDriver/TestDriver.dll ]; then D "ASSERT PASS: EXTRA copied"; D "RESULT PASS (1 of 1)"
                else D "ASSERT FAIL: EXTRA copied"; D "RESULT FAIL (0 of 1)"; fi;;
  save)         if [ -w saves/testdriver-run/persistent.sfs ]; then D "ASSERT PASS: save writable"; D "RESULT PASS (1 of 1)"
                else D "ASSERT FAIL: save writable"; D "RESULT FAIL (0 of 1)"; fi;;
  hidepack)     if [ ! -e GameData/HideMe ] && [ -f GameData/ContractPacks/P/pack.txt ]; then D "ASSERT PASS: hidden and put"; D "RESULT PASS (1 of 1)"
                else D "ASSERT FAIL: hidden and put"; D "RESULT FAIL (0 of 1)"; fi;;
  keepsave)     echo "left by the round" > saves/testdriver-run/round-marker.txt; D "ASSERT PASS: x"; D "RESULT PASS (1 of 1)";;
  gcenv)        if [ "${GC_FREE_SPACE_DIVISOR:-}" = 7 ] && [ "${MONO_GC_PARAMS:-}" = max-heap-size=4g ]; then D "ASSERT PASS: GCENV reached the game"; D "RESULT PASS (1 of 1)"
                else D "ASSERT FAIL: GCENV reached the game"; D "RESULT FAIL (0 of 1)"; fi;;
  refused)      D "ASSERT PASS: x"; D "RESULT PASS (1 of 1)";;           # run.sh must refuse to start, so this never runs
  recreate)     mkdir -p GameData/HideMe/PluginData; D "ASSERT PASS: x"; D "RESULT PASS (1 of 1)";;   # another mod remakes a hidden folder
  hidefile)     echo "made by another mod" > GameData/HideMe; D "ASSERT PASS: x"; D "RESULT PASS (1 of 1)";;
  builddir)     if grep -q "from BUILD_DIR" GameData/zzTestDriver/TestDriver.dll; then D "ASSERT PASS: the DLL of BUILD_DIR"; D "RESULT PASS (1 of 1)"
                else D "ASSERT FAIL: the DLL of BUILD_DIR"; D "RESULT FAIL (0 of 1)"; fi;;
  keepsave2)    echo "round 2" >> saves/testdriver-run/round-marker.txt; D "ASSERT PASS: x"; D "RESULT PASS (1 of 1)";;
  require)      D "ASSERT PASS: x eq 1 (got 1)"; D "REQUIRE NOT MET: offered P_X (offers: 0)"
                D "RESULT INCONCLUSIVE (1 of 1 checks passed, 1 expect passed): a require was not met: offered P_X";;
  requirefail)  D "ASSERT FAIL: x eq 1 (got 0)"; D "REQUIRE NOT MET: offered P_X (offers: 0)"
                D "RESULT FAIL (0 of 1 checks passed, 0 expect passed)";;
  hang)         trap '' TERM; L "the game hangs and ignores TERM"; sleep 300;;
  idle)         L "then the log goes quiet"; sleep 300;;
  exc)          for i in $(seq 20); do echo "[EXC 00:00:00.000] NullReferenceException: fake" >> KSP.log; done; sleep 300;;
esac
echo "PASS" > GameData/zzTestDriver/PluginData/result.txt
FAKE
chmod +x "$fk/KSP.x86_64"
# a wrapper like tela-acordada: passes TERM on to the game and quits without waiting for it
cat > "$tmp/bin/fakewrap" <<'WRAP'
#!/bin/bash
"$@" & child=$!
trap 'kill -TERM $child; exit 0' TERM
wait $child
WRAP
chmod +x "$tmp/bin/fakewrap"
src_save="$work/source save"; mkdir -p "$src_save"; echo "GAME {}" > "$src_save/persistent.sfs"; chmod -R a-w "$src_save"

# round MODE WANT_RC [ENV=VALUE...]: one run.sh round, then the checks that hold for every round
round() {
  local mode="$1" want="$2"; shift 2
  local scen="$work/scen-$mode.cfg"
  printf 'TESTDRIVER\n{\n    name = fake\n    save = testdriver-run\n    fake = %s\n}\n' "$mode" > "$scen"
  cd "$work" && env FAKE_KSP_TAG="$tmp" TESTDRIVER_TEMPLATE="$td" POLL_S=1 MAX_S=20 STOP_S=3 PLAYER_LOG="$tmp/Player.log" "$@" "${RUN_SH:-$td/run.sh}" "$fk" "$scen" >"$tmp/out" 2>&1
  local rc=$? why="" f
  [ "$rc" = "$want" ] || why="exit $rc, wanted $want"
  case "$mode" in   # the guard must be what ended the round, not the MAX_S timeout
    nomenu) grep -q "no main menu" "$tmp/out" || why="$why; not stopped by MENU_S";;
    exc)    grep -q "exceptions in KSP.log" "$tmp/out" || why="$why; not stopped by MAX_EXC";;
    idle)   grep -q "KSP.log idle" "$tmp/out" || why="$why; not stopped by IDLE_S";;
    refused) grep -q "== running" "$tmp/out" && why="$why; started instead of refusing";;
    require) grep -q "== INCONCLUSIVE: a require was not met" "$tmp/out" || why="$why; no require message";;
  esac
  [ "$(tail -1 "$tmp/out")" = "== done rc=$rc" ] || why="$why; last line is not '== done rc=$rc'"
  local left; left=$(fake_pids); [ -n "$left" ] && why="$why; processes left: $(ps -o comm= -p $left | tr '\n' ' ')"
  [ -e "$fk/GameData/zzTestDriver" ] && why="$why; zzTestDriver left in GameData"
  [ -e "$fk/saves/testdriver-run" ] && why="$why; test save left"
  for f in "${sentinels[@]}"; do [ -e "$f" ] || why="$why; rm -rf removed $f, not its own"; done
  if [ -z "$why" ]; then pass "run.sh $mode -> $want${*:+ ($*)}"; else echo "$why" >> "$tmp/out"; fail "run.sh $mode -> $want${*:+ ($*)}"; fi
  kill_fakes; rm -rf "$fk/saves/testdriver-run"; return 0   # a leftover save would make every later round fail too
}
round pass 0
round fail 1
round inconclusive 3
round noproof 3
round waitfail 1
round save 0 SAVE_FROM="$src_save"
round hang 2 MAX_S=3
round hang 2 MAX_S=3 KSP_LAUNCH="$tmp/bin/fakewrap"
round nomenu 2 MENU_S=2
round exc 1 MAX_EXC=10
xdir="$work/extra pack"; mkdir -p "$xdir"; echo x > "$xdir/extra-marker.txt"
round extra 0 EXTRA="$xdir"
keep="$work/kept logs"
round pass 0 KEEP_LOG=1 OUT_DIR="$keep"
if [ -f "$keep/KSP.log" ] && [ -f "$keep/Player.log" ] && [ -f "$keep/heartbeat.txt" ] && [ -f "$keep/result.txt" ]; then
  pass "run.sh KEEP_LOG=1 keeps KSP.log, Player.log, heartbeat.txt, result.txt"
else ls -la "$keep" > "$tmp/out" 2>&1; fail "run.sh KEEP_LOG=1 keeps KSP.log, Player.log, heartbeat.txt, result.txt"; fi

# HIDE, PUT, KEEP_SAVE, IDLE_S: the paths come back, the pack goes away, the round's save is kept, a quiet log stops the round
mkdir -p "$fk/GameData/HideMe"; echo keep > "$fk/GameData/HideMe/marker.txt"
pk="$tmp/packut"; mkdir -p "$pk"; echo p > "$pk/pack.txt"
round hidepack 0 HIDE="GameData/HideMe" PUT="$pk=GameData/ContractPacks/P"
[ -f "$fk/GameData/HideMe/marker.txt" ] && [ ! -e "$fk/GameData/ContractPacks/P" ] && [ ! -e "$fk/.hidden-by-run-sh" ] \
  && pass "run.sh HIDE puts the mod back, PUT removes the pack" || { echo "HideMe back: $(ls "$fk/GameData/HideMe" 2>&1); pack: $(ls "$fk/GameData/ContractPacks" 2>&1)" > "$tmp/out"; fail "run.sh HIDE puts the mod back, PUT removes the pack"; }
kd="$work/kept save"
round keepsave 0 KEEP_LOG=1 KEEP_SAVE=1 OUT_DIR="$kd" SAVE_FROM="$src_save"
[ -f "$kd/save/round-marker.txt" ] && pass "run.sh KEEP_SAVE=1 keeps the round's save in OUT_DIR/save" || { ls -la "$kd" > "$tmp/out" 2>&1; fail "run.sh KEEP_SAVE=1 keeps the round's save in OUT_DIR/save"; }
round gcenv 0 GCENV="GC_FREE_SPACE_DIVISOR=7 MONO_GC_PARAMS=max-heap-size=4g"
round gcenv 1 GCENV="not-a-pair"
round idle 2 IDLE_S=3 IDLE_AFTER_S=2 MAX_S=30
round require 3
# run.sh installs the DLL that build.sh made in BUILD_DIR (the same variable keeps the two together)
bd="$work/other build"; mkdir -p "$bd"; echo "fake dll from BUILD_DIR" > "$bd/TestDriver.dll"
round builddir 0 BUILD_DIR="$bd"
round requirefail 1

# a refused start leaves nothing behind: the save of SAVE_FROM is copied only after every check
round gcenv 1 GCENV="not-a-pair" SAVE_FROM="$src_save"
round refused 1 HIDE="GameData/NoSuchMod" SAVE_FROM="$src_save"
round refused 1 PUT="$tmp/nosuchpack=GameData/X" SAVE_FROM="$src_save"
# a PUT inside a HIDE path would be hidden with the mod and put back with it, into the person's install
round refused 1 HIDE="GameData/HideMe" PUT="$pk=GameData/HideMe/Packs/P"
[ -f "$fk/GameData/HideMe/marker.txt" ] && [ ! -e "$fk/GameData/HideMe/Packs" ] && pass "run.sh refuses a PUT inside a HIDE path" \
  || { ls -laR "$fk/GameData/HideMe" > "$tmp/out" 2>&1; fail "run.sh refuses a PUT inside a HIDE path"; }

# a hidden path that the round made again (another mod writing its folder): not moved inside it, not deleted, kept aside
hd="$fk/.hidden-by-run-sh"
for mode in recreate hidefile; do
  round $mode 0 HIDE="GameData/HideMe"
  if [ -f "$hd/GameData/HideMe/marker.txt" ] && [ ! -e "$fk/GameData/HideMe/HideMe" ] && grep -q "could not put back GameData/HideMe" "$tmp/out"; then
    pass "run.sh $mode: the hidden mod stays in .hidden-by-run-sh, with a warning"
  else { ls -laR "$fk/GameData" "$hd"; } > "$tmp/out" 2>&1; fail "run.sh $mode: the hidden mod stays in .hidden-by-run-sh, with a warning"; fi
  rm -rf "$fk/GameData/HideMe"; mkdir -p "$fk/GameData/HideMe"; echo keep > "$fk/GameData/HideMe/marker.txt"; rm -rf "$hd"
done

# a chain of rounds in the same OUT_DIR: OUT_DIR/save is replaced by the newer save, not filled with a copy inside it
round keepsave2 0 KEEP_LOG=1 KEEP_SAVE=1 OUT_DIR="$kd" SAVE_FROM="$kd/save"
if grep -q "round 2" "$kd/save/round-marker.txt" 2>/dev/null && [ ! -e "$kd/save/testdriver-run" ]; then pass "run.sh KEEP_SAVE=1 replaces OUT_DIR/save"
else ls -laR "$kd" > "$tmp/out" 2>&1; fail "run.sh KEEP_SAVE=1 replaces OUT_DIR/save"; fi

# Ctrl+C and TERM: the round stops, the hidden mod comes back, nothing is left, and the exit code says which signal
# (job control on: a background job of a script would otherwise start with INT ignored, and could not trap it)
siground() {
  local sig="$1" want="$2" scen="$work/scen-idle.cfg" rp rc why=""
  rm -f "$fk/KSP.log"
  set -m
  (cd "$work" && exec env FAKE_KSP_TAG="$tmp" TESTDRIVER_TEMPLATE="$td" POLL_S=1 MAX_S=30 STOP_S=3 PLAYER_LOG="$tmp/Player.log" HIDE="GameData/HideMe" "${RUN_SH:-$td/run.sh}" "$fk" "$scen") >"$tmp/out" 2>&1 &
  rp=$!
  set +m
  for _ in $(seq 40); do grep -qs "log goes quiet" "$fk/KSP.log" && break; sleep 0.25; done
  kill -"$sig" "$rp"; wait "$rp"; rc=$?
  [ "$rc" = "$want" ] || why="exit $rc, wanted $want"
  [ -f "$fk/GameData/HideMe/marker.txt" ] && [ ! -e "$hd" ] || why="$why; HideMe not put back"
  [ -e "$fk/GameData/zzTestDriver" ] && why="$why; zzTestDriver left in GameData"
  [ -n "$(fake_pids)" ] && why="$why; processes left"
  [ "$(tail -1 "$tmp/out")" = "== done rc=$want" ] || why="$why; last line is not '== done rc=$want'"
  if [ -z "$why" ]; then pass "run.sh $sig while the game runs -> $want, all cleaned up"; else echo "$why" >> "$tmp/out"; fail "run.sh $sig while the game runs -> $want, all cleaned up"; fi
  kill_fakes; return 0
}
siground INT 130
siground TERM 143

[ ${#skipped[@]} -gt 0 ] && echo "skipped ${#skipped[@]}: ${skipped[*]}"
echo "templates: $ok/$total ok"
[ "$ok" = "$total" ]
