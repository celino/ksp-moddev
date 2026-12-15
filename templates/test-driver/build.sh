#!/bin/bash
# Builds out/TestDriver.dll against the KSP install's own libraries (mcs, mono).
#   ./build.sh /path/to/KSP        (or KSP_DIR=/path/to/KSP ./build.sh)
#   BUILD_DIR=/my/tests/out EXTRA_CS=/my/tests/MySteps.cs ./build.sh ...   build elsewhere (default out/ next to this script),
#                                  e.g. a project's own steps with its build next to them; run.sh reads the same BUILD_DIR
# -nostdlib with KSP's mscorlib is on purpose: with the system one, calls such as Split(',') bind to
# overloads KSP's runtime does not have and fail at run time, inside a coroutine, with no message.
# The DLL name is the assembly name: build to <BUILD_DIR>/TestDriver.dll, do not rename the output.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
ksp="${1:-${KSP_DIR:-}}"
[ -d "$ksp/KSP_Data/Managed" ] || { echo "usage: $0 /path/to/KSP" >&2; exit 1; }
m="$ksp/KSP_Data/Managed"
out="${BUILD_DIR:-$here/out}"
mkdir -p "$out"
refs=(mscorlib System System.Core Assembly-CSharp Assembly-CSharp-firstpass
      UnityEngine UnityEngine.CoreModule UnityEngine.IMGUIModule UnityEngine.ScreenCaptureModule
      UnityEngine.ImageConversionModule UnityEngine.PhysicsModule UnityEngine.UI)
args=(); for r in "${refs[@]}"; do args+=("-r:$m/$r.dll"); done
# every .cs here (TestDriver.cs, TestDriverSteps.cs and your own steps); EXTRA_CS adds files from elsewhere
mcs -nostdlib -target:library -debug- -out:"$out/TestDriver.dll" "${args[@]}" "$here"/*.cs ${EXTRA_CS:-}
echo "built $out/TestDriver.dll"
