# RoverScience probe

The test-only addon from [the RoverScience example](../../ai-workflow.md#proving-it). It is never shipped with
a mod. It enters the flight scene three times and fires `VesselSituation.onLand` ten times. Then it logs
`[ROCPROBE] done` and quits the game. Each scene reload destroys the previous `ROC_Class`. With the bug, the dead
copies still answer the event and throw.

**Which copy this is:** the file that ran when the comparison was repeated on 22 October 2026, with one comment
added. That run gave the same 20 → 0 as the runs before the pull request. The copy from those first runs was not
kept.

## Build

In the ksp-moddev image, against the RoverScience DLL you are testing (either build will do, since the probe only
uses the `ROC_Class` type):

```sh
dotnet build -c Release RocLeakProbe.csproj -p:RoverScienceDll=/work/build/out/RoverScienceCont.dll
```

`RoverScienceDll` defaults to the copy in `$KSP_DIR/GameData/RoverScience/Plugins/`.

## Run

Use the `moddev-ab` command in [Proving it](../../ai-workflow.md#proving-it), with `out/RocLeakProbe.dll`. Then
count `Exception handling event VesselSituation.OnLand in class ROC_Class` in each `KSP.log`, or read
`compare.md`.

## Change before you run it

- **The vessel name.** `GoFlight()` looks for a vessel whose name starts with `SEP Central Station`. That vessel
  was in the save the test used. Put a vessel from your save there.
- **The live copy throws too.** Without a screen no vessel loads, so the event fires with a null vessel. The live
  `ROC_Class` then throws 10 times in both runs. Those 10 come from the test, not from the bug.
