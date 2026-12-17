# test-driver

A test-only addon that plays a **scenario written in a config file** and ends the log with one line you can grep:
`[TestDriver] RESULT PASS`, `RESULT FAIL (n of m checks passed, ...)` or `RESULT INCONCLUSIVE`. For tests that must run without a person
(overnight, in a loop, before a release). It is the next step after [`templates/probe/`](../probe/), which is one
hard-coded run: here the steps live in `scenario.cfg`, so a new test is a new text file, not a new build.
Never ship it with a mod.

Run both on your own computer: `build.sh` needs Mono's `mcs`, which the ksp-moddev image does not have.

```sh
./build.sh /path/to/KSP                                  # out/TestDriver.dll (mcs against KSP's own libraries; or KSP_DIR=/path/to/KSP ./build.sh)
SAVE_FROM=/path/to/KSP/saves/mysave ./run.sh /path/to/KSP scenario.cfg
```

With steps of your own, keep them and their build in your project: `BUILD_DIR=/my/tests/out EXTRA_CS=/my/tests/MySteps.cs
./build.sh /path/to/KSP`, then `BUILD_DIR=/my/tests/out ./run.sh ...` installs that DLL (or name it with `DRIVER_DLL`).

`run.sh` copies the driver (and the save) into the install, opens the game in a window, waits for it to close, prints the
`RESULT` line and the failed `ASSERT` lines, and takes everything out again (the screenshots of `shot` steps stay in
`Screenshots/`). The save given in `SAVE_FROM` is copied and made writable; the source is not touched.

| Exit | Meaning |
|---|---|
| 0 | PASS: `RESULT PASS`, at least one `ASSERT PASS`, no `[TestDriver] ... FAIL` line |
| 1 | FAIL: `RESULT FAIL`, **any** `[TestDriver] ... FAIL` line (also `FAIL: no offer after 240 s` from a step of yours), or more than `MAX_EXC` exceptions |
| 2 | no result: crash, hang, `MAX_S` timeout, `KSP.log` quiet for `IDLE_S` seconds, no main menu in `MENU_S` seconds |
| 3 | INCONCLUSIVE: no failure, but nothing was proved (no `expect` passed), or a `require` was not met. A test that tested nothing is not green. |

The last line `run.sh` prints is always `== done rc=N`, with the same exit code (also on a refused start, a timeout, Ctrl+C
or TERM): a script that runs it in the background can wait for `done rc=` in its output.

More settings of `run.sh` (all tested with a fake KSP in `tools/test-templates.sh`): `HIDE="GameData/SomeMod"` moves paths out of the
install for the round (a missing-mod test) and puts them back at the end, also on Ctrl+C or a crash; `PUT="/src/pack=GameData/ContractPacks/X"`
installs a pack under test and removes it (a `PUT` inside a `HIDE` path is refused); `KEEP_SAVE=1` (with `KEEP_LOG`) keeps the round's
save in `OUT_DIR/save`, replacing the one of an earlier round, so that the next round can start from it with `SAVE_FROM`; `IDLE_S` stops a round whose `KSP.log` went quiet (after `IDLE_AFTER_S`, default 90); `GCENV="VAR=value ..."` is extra environment for the game only (Mono's
Boehm GC reads `GC_FREE_SPACE_DIVISOR`, `GC_INITIAL_HEAP_SIZE`, `GC_PRINT_STATS`, `GC_LOG_FILE`... and `MONO_GC_PARAMS`). No spaces
inside the paths of `HIDE` and `PUT`. Everything is checked before the install is changed: a refused start leaves nothing behind.
If a hidden path was recreated during the round (another mod writing its folder), `run.sh` does not move the mod into it:
the mod stays in `.hidden-by-run-sh` with a warning, never deleted, and the next run refuses to start until you put it back.

Settings (environment): `MAX_S` (default 900), `MENU_S` and `MAX_EXC` (default off), `KEEP_LOG=1` (keeps `KSP.log`,
`Player.log`, `heartbeat.txt` and `result.txt` in `OUT_DIR`, default `./testdriver-<scenario>-<date-time>`), `KSP_LAUNCH`
(a wrapper in front of the game), `STOP_S` (seconds to wait for the game to quit before KILL, default 60), `POLL_S` (seconds between
the checks of `run.sh`, default 5), `PLAYER_LOG` (the Unity `Player.log` that `KEEP_LOG` copies, default
`~/.config/unity3d/Squad/Kerbal Space Program/Player.log`), `OUT_DIR` (where `KEEP_LOG` writes). With the 140
mods of a full install, one round took about 5 minutes. On a timeout the whole process group of the game is stopped
before anything is removed, also when `KSP_LAUNCH` is a wrapper that quits first.

To wait from another shell (`moddev-wait`, in the ksp-moddev image or from `bin/`):
- a result: `moddev-wait --log /path/to/KSP/KSP.log --idle 300 'RESULT (PASS|FAIL|INCONCLUSIVE)'` (`--from-start` if the round may be over
  already; `--scene NAME` waits for a scene instead of a pattern);
- the end of `run.sh`, run in the background: `moddev-wait --log run.out --no-process-check 'done rc='` (`--no-process-check` keeps
  waiting when the game is not running);
- the game to quit, before the next round: `moddev-wait --process-exit KSP.x86_64 --timeout 600` (exit 0 once it is gone).

`tools/test-templates.sh` tests `run.sh` with a fake KSP.

## Steps

One `STEP { do = ... }` node per step, one key per line (KSP's config reader does not take several on one line):

| do | keys | what it does |
|---|---|---|
| `wait` | `seconds` | pause |
| `log` | `text` | a line in the log |
| `open` | `scene` | `SPACECENTER`, `SPH`, `VAB`, `TRACKSTATION`, `MAINMENU`; waits until the scene is ready |
| `cycle` | `scenes` | `open` each scene of the comma list, in turn |
| `var` | `key`, `set` or `from` | `from = funds, reputation, science, scene, vessels, kerbals`, `situation` or `active-vessel` (situation and name of the active vessel); `from = type`, `of = Namespace.Type` gives 1/0; `from = static`, `of = Namespace.Type.Member` reads a static field, property or method |
| `expect` | `key`, `value`, `op` | `ASSERT PASS/FAIL`; `op` is `eq` (default), `ne`, `contains`, `ge`, `le`. Only a passed `expect` counts as proof for PASS |
| `require` (not a mod dependency) | as `expect` (also `state`, `var = name=value`) | a precondition, not a proof: `REQUIRE MET` and the round goes on (it does not count towards PASS); `REQUIRE NOT MET` ends the round at once as `RESULT INCONCLUSIVE` (exit 3), e.g. the offer the test is about never came. A check that failed before still makes it FAIL |
| `save` | | save the game now |
| `shot` | `name` | `Screenshots/testdriver-<scenario>-<name>.png` |
| `offer` | `contract`, `seconds` (180), `accept` (true) | at the Space Center, waits for an offer of `contract` (a Contract Configurator `CONTRACT_TYPE` name, also found in CC's own queue, or a stock contract class) and accepts it; **proof:** `Offered`, then `Active`. No offer in time: `FAIL: no offer of X` with the offered and active contracts (a full `maxSimultaneous` of the group shows there); `var offer` = its title |
| `bounce` | `scenes`, `times`, `settle` | back and forth between two scenes with a short settle |
| `force` | `of`, `value`, `hold` | set a static field or property (`Namespace.Type.Member`) and read it back (`ASSERT`); no `value` = `True`, held every frame |
| `force` | `scenario`, `field`, `value` | set a field of a loaded `ScenarioModule` and read it back |
| `commnet-diag` | | logs every `CommNetHome` (name, lat/lon, distance to the active vessel, `isKSC`, origin) and the active vessel's `IsConnected`, `SignalStrength`, `IsConnectedHome`, `ControlPath` |
| `expect` | `state` | a proof about the game state: `antenna-extended`, `kerbal-in-roster` (`name`, `status`), `crew-active`, `parachute-armed`, `docking-port-free`, `vessels` (`value`: vessels with a docking port in physics range), `commnet-connected` (`value`) |
| `expect` | `var = name=value` | short form of `key` + `value` |

### Contract steps

For tests of contract packs (Contract Configurator or stock). `contract` is the CC `CONTRACT_TYPE` name (the save's `subtype`) or a
stock class name, as in `offer`. Funds before and after are logged (`funds A -> B (delta D)`).

| do | keys | what it does; proof |
|---|---|---|
| `accept` | `contract` | accepts an offered contract (use `offer ... accept = false` before, to check its price first); **proof:** it is `Active` |
| `complete` | `contract`, `settle` (4) | `SetComplete()` on every parameter of the active contract, children first; **proof:** it is `Completed` (otherwise the parameters still open are logged) |
| `cancel`, `fail` | `contract` | `Cancel()` / `Fail()` on the active contract; **proof:** its state changed |
| `decline` | `contract` | `Decline()` on the offer, so that a new one is generated; **proof:** its state changed |
| `offers` | `has`, `not`, `wait` (60), `prefix` | lists the offers (`ContractSystem` and CC's queue) and the active contracts whose type starts with `prefix`; `has = A,B` waits until all are offered; **proof:** each `has` is offered and each `not` is not. A `not` without any `has` is checked on the first read, so put a `has` with it (or wait before it) if the offers may still be generating |
| `store` | `key`, `set` | writes an integer in CC's persistent store and reads it back (CC's `PersistentDataStore`: points, flags of a pack) |
| `var` | `key`, `from = store`, `of = name` | reads a value from that store (`(unset)` when absent, `(no store)` without CC), for `expect` |

### Picture steps

| do | keys | what it does; proof |
|---|---|---|
| `measure` | `box = label, x, y, w, h` (repeat), `of` (spread), `op` (ge), `value` | mean and spread of the brightness in boxes of the last `shot` (pixels from the top-left, not scaled); sets `label.mean` and `label.spread`; with `value` each box is a proof (a flat box, spread near 0, is an empty picture) |
| `teleport` | `latitude`, `longitude`, `offset` (5 m north), `height` (2 m above the terrain) | moves the active vessel with the stock "Set Position" cheat; `height` is above the terrain, not sea level |
| `wait-parameter` | `parameter`, `seconds` (120), `contract` | waits until a parameter with that ID is Complete in an active contract (it may already be); `contract` limits it to that type and also looks at the ones `Completed` during this round, not those the save already had (needed when the last parameter completes the contract); **proof:** it completed in time |
| `close-pause` | | closes the pause menu and un-pauses the flight (a quick-loaded flight, e.g. with QuickStart, starts paused) |

### Flight steps

| do | keys | what it does; proof |
|---|---|---|
| `launch` | `craft` (in the save's `Ships/` or an absolute path), `site`, `crew` | onto the pad with Available crew that is **not inactive** (a CrewRandR vacation Kerbal leaves the vessel without control); `var crew` = the names |
| `focus` | `vessel` | opens the flight scene on a vessel of the save |
| `fly` | `seconds`, `throttle`, `stage` | full throttle, next stage, a log line every 10 s |
| `land` | `seconds`, `chutes`, `warp` | deploys the parachutes and waits; **proof:** `LANDED`/`SPLASHED` after `FLYING`/`SUB_ORBITAL` |
| `dock` | `target`, `gap`, `seconds`, `direct` | the active vessel's free port is turned and put `gap` m from the target's free port; **proof:** `onPartCouple`/`onDockingComplete` fired and both ports are in one vessel. Start from a save with the two vessels already close (a few tens of metres) in orbit |
| `recover` | `vessel`, `seconds` | recovers the active (or named) vessel; **proof:** `onVesselRecovered` for it |
| `eva` | `name` | that Kerbal (or the first) goes on EVA; **proof:** the active vessel is that Kerbal |

Assert what the scenario prepared before using it (`expect state = docking-port-free`, `parachute-armed`, `crew-active`):
a round that starts from a wrong state proves nothing. The flight steps, `commnet-diag` and the state checks ran in
KSP 1.12.5 (landing, docking, recovery and EVA passed on their first round); `force` was only compiled.

Known limits of the state checks (they check less than their names say):
- `parachute-armed` passes for any parachute that is not cut, including one still stowed;
- `kerbal-in-roster` checks the name and `status`, not the type: an `Unowned` Kerbal with `status = Available` passes;
- `land` takes the first `LANDED`, even in a bounce (`FLYING -> LANDED -> FLYING` in the same second).

Your mod's own steps go in a second `.cs` file (`partial void AddSteps() { steps["mystep"] = MyStep; }`; `build.sh` builds
every `.cs` here, `EXTRA_CS` adds more). A copy elsewhere can keep its own `build.sh` (template `.cs` + its file) and call
this `run.sh` with `DRIVER_DLL=its/out/TestDriver.dll` and `EXTRA=folder` (packs, crafts).
To listen to a KSP event in your steps, use `On(GameEvents.onVesselRecovered, (pv, quick) => ...)`, never
`GameEvents.X.Add(...)` directly: `mcs` compiles a lambda that captures nothing as a static method, `EventData.Add` throws
on its null `Target` and the driver goes silent at the first event. `On` is safe with any handler and removes it when the
round ends. Don't copy `TestDriver.cs` or `run.sh` into your project: a fix made in the template then never reaches the
copy. What is missing in the template goes into the template.
A step of your own must not reuse the name of a built-in one (`accept`, `complete`, `measure`...): the built-in `switch` wins and yours is never called.
Inside your steps (read your mod's state, call it, change it), use `Prove(...)` for the check that is the point of the
test (it counts towards PASS, like `expect`) and `Assert(...)` for plumbing (it can fail the round, never pass it).

Settings at the top of the scenario: `save` (leave it out to run from the main menu), `settle` (seconds to wait after
each scene), `scenewait` (seconds `open`, `cycle` and `bounce` wait for a scene, default 180; the save made when leaving a
scene counts in it), `timeout`.

## What is built in, and why

- **The runner lives on a `DontDestroyOnLoad` object.** A coroutine on a scene's addon dies with the scene, silently, and the
  round "hangs" with the game running.
- **"Scene ready" is `GameEvents.onLevelWasLoadedGUIReady`.** `HighLogic.LoadedScene` already holds the target while the
  scene is still loading. Waiting on it passed at once, minutes too early.
- **A step that throws** is logged with the stack, counted as a failure, and the scenario goes on.
- **Heartbeat:** a background thread writes `GameData/zzTestDriver/PluginData/heartbeat.txt` every 5 s: frames, coroutine
  ticks, memory, scene, step. A quiet log with frames still rising is a dead coroutine, not a hung game.
- **Watchdog:** after `timeout` seconds the round ends with `RESULT FAIL`; the result is also in `PluginData/result.txt`.
- **No PASS without proof:** a round with no failure and no passed `expect`/`Prove` ends `RESULT INCONCLUSIVE`. Scenes
  that load and saves that open are not a test of your mod (a regression once reported 7 of 7 green with one round that
  had checked nothing).
- **Build:** `-nostdlib` against KSP's own `mscorlib` (see [docs/headless-lessons.md](../../docs/headless-lessons.md)).

## Not covered

Flying a real trajectory (no autopilot: `fly` is full throttle and staging), rendezvous (start `dock` from a save with
the vessels already close), screens that need a click, anything that needs the pixels to be judged by eye.
