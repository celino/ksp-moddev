// TestDriver, part 6: what a test about the picture needs. Made generic from an earlier pilot of a test about portraits.
//
//   shot      name = label                         (TestDriver.cs) the screenshot is also kept for `measure`
//   measure   box = label, x, y, w, h  [box = ...]  [op = ge|le  value = 0.05  of = spread|mean]
//             boxes in screen pixels from the top-left of the LAST `shot`, not scaled (KSP's UI keeps its pixel size when the
//             window is smaller). Logs "measure label: mean M spread S (WxH px)" and sets var label.mean / label.spread.
//             A box whose spread is close to 0 is flat: an empty picture (0.037 empty against 0.322 with an image, in the pilot).
//             With `value`, each box is also a proof: its `of` (default spread) must be >= (`ge`, default) or <= (`le`) value.
//   teleport  latitude = -6.5  longitude = -141.7  [offset = 5]  [height = 2]
//             moves the active vessel next to a point with the stock "Set Position" cheat; `offset` metres to the north, `height`
//             metres ABOVE THE TERRAIN (asl = false: passing the terrain altitude as sea level put the Kerbal at twice the height and
//             he fell from 2.6 km; seen 13/10/2026)
//   wait-parameter  parameter = WP0  [seconds = 120] [contract = TYPE]   waits until a parameter with that ID is Complete in an
//             Active contract; `contract` limits it to that type and also looks at the ones completed during this round (they are
//             in ContractsFinished; those the save already had do not count); proof: it completed in time
//   close-pause                                    closes the pause menu and un-pauses the flight (QuickStart pauses on arrival,
//             enablePauseOnFlight, and a screenshot of the pause menu measures nothing)
using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Contracts;
using UnityEngine;

public partial class TestDriver
{
    Texture2D lastShot;

    void Measure(ConfigNode step)
    {
        if (lastShot == null) { Assert("measure", false, "no screenshot yet: put a `shot` step before"); return; }
        double limit = Num(step, "value", double.NaN);
        string op = step.GetValue("op") ?? "ge", of = step.GetValue("of") ?? "spread";
        foreach (string spec in step.GetValues("box"))
        {
            string[] f = spec.Split(new[] { ',' });
            int x, y, w, h;
            if (f.Length != 5 || !int.TryParse(f[1].Trim(), out x) || !int.TryParse(f[2].Trim(), out y) || !int.TryParse(f[3].Trim(), out w) || !int.TryParse(f[4].Trim(), out h))
            { Assert("measure", false, "write box = label, x, y, w, h (got '" + spec + "')"); continue; }
            string label = f[0].Trim();
            w = Math.Min(w, lastShot.width - x); h = Math.Min(h, lastShot.height - y);
            if (w <= 0 || h <= 0) { Assert("measure " + label, false, "box outside the " + lastShot.width + "x" + lastShot.height + " screenshot"); continue; }
            Color[] px = lastShot.GetPixels(x, lastShot.height - y - h, w, h);   // GetPixels counts from the bottom-left
            double sum = 0, sq = 0;
            foreach (Color c in px) { double l = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b; sum += l; sq += l * l; }
            double mean = sum / px.Length, spread = Math.Sqrt(Math.Max(0, sq / px.Length - mean * mean));
            vars[label + ".mean"] = mean.ToString("0.###", CultureInfo.InvariantCulture);
            vars[label + ".spread"] = spread.ToString("0.###", CultureInfo.InvariantCulture);
            Log("   measure " + label + ": mean " + mean.ToString("F3", CultureInfo.InvariantCulture) + " spread " + spread.ToString("F3", CultureInfo.InvariantCulture) + " (" + w + "x" + h + " px)");
            if (!double.IsNaN(limit))
            {
                double got = of == "mean" ? mean : spread;
                Prove("measure " + label + " " + of + " " + op + " " + Fmt(limit), op == "le" ? got <= limit : got >= limit, "got " + got.ToString("F3", CultureInfo.InvariantCulture));
            }
        }
    }

    void Teleport(ConfigNode step)
    {
        Vessel v = FlightGlobals.ActiveVessel;
        if (v == null || !FlightGlobals.ready) { Assert("teleport", false, "no active vessel in flight"); return; }
        if (!step.HasValue("latitude") || !step.HasValue("longitude")) { Assert("teleport", false, "write latitude and longitude"); return; }
        CelestialBody body = v.mainBody;
        double lat = Num(step, "latitude", 0), lon = Num(step, "longitude", 0);
        double offsetDeg = Num(step, "offset", 5) / (2 * Math.PI * body.Radius) * 360;
        double height = Num(step, "height", 2);
        Log("   moving to " + (lat + offsetDeg).ToString("F6", CultureInfo.InvariantCulture) + ", " + lon.ToString("F6", CultureInfo.InvariantCulture) + ", " + Fmt(height) + " m above the terrain");
        FlightGlobals.fetch.SetVesselPosition(FlightGlobals.Bodies.IndexOf(body), lat + offsetDeg, lon, height, v.transform.up, false, true, 1.0);
    }

    IEnumerable<Contract> FinishedThisRound()
    {
        var finished = ContractSystem.Instance.ContractsFinished;
        if (finished == null) return new Contract[0];
        return finished.Where(c => c.ContractState == Contract.State.Completed && (finishedBefore == null || !finishedBefore.Contains(c.ContractGuid)));
    }

    // Contracts already finished before the round's first step (from the save): they are no proof for wait-parameter.
    HashSet<Guid> finishedBefore;

    void RememberFinishedContracts()
    {
        if (finishedBefore != null || ContractSystem.Instance == null || ContractSystem.Instance.ContractsFinished == null) return;
        finishedBefore = new HashSet<Guid>(ContractSystem.Instance.ContractsFinished.Select(c => c.ContractGuid));
    }

    IEnumerator WaitParameter(ConfigNode step)
    {
        string id = step.GetValue("parameter");
        if (string.IsNullOrEmpty(id)) { Assert("wait-parameter", false, "write parameter = <parameter ID>"); yield break; }
        double seconds = Num(step, "seconds", 120);
        string ctype = step.GetValue("contract");
        bool done = false;
        On(GameEvents.Contract.onParameterChange, (c, p) => { if (p.ID == id && p.State == ParameterState.Complete && (string.IsNullOrEmpty(ctype) || ContractTypeName(c) == ctype)) { Log("   parameter " + id + " of '" + c.Title + "' is Complete"); done = true; } });
        for (double t = 0; !done && t < seconds; t += 0.5)
        {
            if (ContractSystem.Instance != null)
            {
                // Active contracts; with `contract`, also the ones completed during this round (a contract that has just completed
                // leaves Contracts for ContractsFinished at once). Without it, another contract with the same ID would pass.
                var seen = ContractSystem.Instance.Contracts.Where(c => c.ContractState == Contract.State.Active);
                bool typed = !string.IsNullOrEmpty(ctype);
                if (typed) seen = seen.Concat(FinishedThisRound());
                // the parameter first: ContractTypeName serializes the whole contract
                var hit = seen.FirstOrDefault(c => AnyComplete(c, id) && (!typed || ContractTypeName(c) == ctype));
                if (hit != null) { Log("   parameter " + id + " of '" + hit.Title + "' is Complete (contract " + hit.ContractState + ")"); done = true; }
            }
            if (!done) yield return new WaitForSecondsRealtime(0.5f);
        }
        if (!done && ContractSystem.Instance != null)   // say where it looked: a wrong ID, or the contract left Contracts
        {
            int active = ContractSystem.Instance.Contracts.Count(c => c.ContractState == Contract.State.Active);
            var fin = string.IsNullOrEmpty(ctype) ? new List<Contract>() : FinishedThisRound().ToList();
            Log("   looked in " + active + " active contracts and " + fin.Count + " completed in this round");
            Contract last = fin.LastOrDefault(c => ContractTypeName(c) == ctype);
            if (last != null) { Log("   last completed " + ctype + ":"); for (int i = 0; i < last.ParameterCount; i++) LogParameter(last.GetParameter(i), "      "); }
        }
        Prove("parameter " + id + " complete", done, done ? "" : "not complete in " + Fmt(seconds) + " s");
    }

    static bool AnyComplete(Contract c, string id)
    {
        for (int i = 0; i < c.ParameterCount; i++) if (ParamComplete(c.GetParameter(i), id)) return true;
        return false;
    }

    static bool ParamComplete(ContractParameter p, string id)
    {
        if (p.ID == id && p.State == ParameterState.Complete) return true;
        for (int i = 0; i < p.ParameterCount; i++) if (ParamComplete(p.GetParameter(i), id)) return true;
        return false;
    }

    static void ClosePauseMenu()
    {
        if (PauseMenu.exists && PauseMenu.isOpen) { PauseMenu.Close(); Log("   closed the pause menu"); }
        if (HighLogic.LoadedSceneIsFlight && FlightDriver.Pause) FlightDriver.SetPause(false);   // only in flight: FlightDriver has no state elsewhere
    }
}
