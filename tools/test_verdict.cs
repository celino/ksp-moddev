// Tests of templates/test-driver/TestDriverVerdict.cs, the rule that turns a round's counts into PASS, FAIL or INCONCLUSIVE.
// The rule has no Unity in it, so it runs here with plain Mono (tools/test-templates.sh builds and runs this file):
//   mcs -out:verdict.exe tools/test_verdict.cs templates/test-driver/TestDriverVerdict.cs && mono verdict.exe
// Prints one line per case and exits 1 if any is wrong.
using System;

static class VerdictTest
{
    static int bad;

    static void Case(string name, int failed, int proofs, string unmet, string want, string mustContain)
    {
        string got = TestDriverVerdict.Result(failed, proofs, unmet);
        string line = TestDriverVerdict.ResultLine(failed + proofs, failed, proofs, unmet);
        bool ok = got == want && line.StartsWith("RESULT " + want + " ") && (mustContain == null || line.Contains(mustContain))
                  && !line.Contains("FAIL:");   // run.sh reads "FAIL:" in a driver line as a failure
        if (!ok) bad++;
        Console.WriteLine((ok ? "ok    " : "WRONG ") + name + ": " + got + " | " + line);
    }

    static int Main()
    {
        Case("a proof and no failure", 0, 1, null, "PASS", null);
        Case("nothing proved", 0, 0, null, "INCONCLUSIVE", "nothing was proved");
        Case("a failure", 1, 0, null, "FAIL", null);
        Case("a require not met, after a proof", 0, 2, "offered P_X", "INCONCLUSIVE", "a require was not met: offered P_X");
        Case("a require not met, after a failure", 1, 0, "offered P_X", "FAIL", null);
        string met = TestDriverVerdict.RequireLine("offered P_X", true, "offers: 3");
        string notMet = TestDriverVerdict.RequireLine("offered P_X", false, "offers: 0");
        bool lines = met == "REQUIRE MET: offered P_X (offers: 3)" && notMet == "REQUIRE NOT MET: offered P_X (offers: 0)";
        if (!lines) bad++;
        Console.WriteLine((lines ? "ok    " : "WRONG ") + "require lines: " + met + " | " + notMet);
        Console.WriteLine(bad == 0 ? "verdict: all ok" : "verdict: " + bad + " wrong");
        return bad == 0 ? 0 : 1;
    }
}
