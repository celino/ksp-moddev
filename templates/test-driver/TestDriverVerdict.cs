// TestDriver, the verdict: how a round's counts become PASS, FAIL or INCONCLUSIVE. No Unity here on purpose, so that
// tools/test-templates.sh can run these rules with plain Mono (tools/test_verdict.cs).
//
//   FAIL          any check failed (also when a require was not met after it: the failure stands)
//   INCONCLUSIVE  a `require` was not met (the round stopped there: what it tests could not happen), or nothing was proved
//   PASS          no failure and at least one proof (expect, Prove)
// No line written here contains "FAIL:": run.sh reads that in a driver line as a failure.
public static class TestDriverVerdict
{
    public static string Result(int failed, int proofs, string unmet)
    {
        return failed > 0 ? "FAIL" : unmet != null || proofs == 0 ? "INCONCLUSIVE" : "PASS";
    }

    public static string ResultLine(int checks, int failed, int proofs, string unmet)
    {
        string result = Result(failed, proofs, unmet);
        string why = result != "INCONCLUSIVE" ? ""
            : unmet != null ? ": a require was not met: " + unmet + "; the round proves nothing either way"
            : ": nothing was proved; add an expect step";
        return "RESULT " + result + " (" + (checks - failed) + " of " + checks + " checks passed, " + proofs + " expect passed)" + why;
    }

    public static string RequireLine(string label, bool ok, string detail)
    {
        return "REQUIRE " + (ok ? "MET" : "NOT MET") + ": " + label + (detail.Length > 0 ? " (" + detail + ")" : "");
    }
}
