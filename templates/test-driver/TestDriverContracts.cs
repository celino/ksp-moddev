// TestDriver, part 4: the offer step (wait for a contract offer at the Space Center, accept it). See the README.
//
//   STEP
//   {
//       do = offer
//       contract = SSC_SalvageRun     // Contract Configurator CONTRACT_TYPE name (the save's "subtype"), or a stock class name
//       seconds = 180                 // how long to wait (default 180)
//       accept = true                 // default true; false only checks that it is offered
//   }
//
// Contract Configurator keeps its offers in its own queue (ContractPreLoader.contracts); Mission Control shows them next
// to the stock ones, and accepting one moves it to ContractSystem.Contracts. So the step looks in both and calls
// Accept() like the button does (moving it by hand as well saved it twice: two identical contracts, both paid).
// No offer in time = "FAIL: no offer of X": the round proved nothing about X. Before the round, check the pack and the
// save with cc-pack-check: a full contract group (maxSimultaneous counts offered and active) makes the offer impossible.
// Proof: the contract is Offered (and Active after accept). var offer = its title.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using Contracts;
using UnityEngine;

public partial class TestDriver
{
    IEnumerator Offer(ConfigNode step)
    {
        string wanted = step.GetValue("contract");
        if (string.IsNullOrEmpty(wanted)) { Assert("offer", false, "write contract = <CONTRACT_TYPE name>"); yield break; }
        double seconds = Num(step, "seconds", 180);
        bool accept = (step.GetValue("accept") ?? "true").ToLowerInvariant() != "false";
        Contract found = null;
        for (double t = 0; ; t += 5)
        {
            string where;
            found = FindOffer(wanted, out where);
            if (found != null || t >= seconds) break;
            if (t % 30 == 0) Log("   waiting for " + wanted + " (" + Fmt(t) + " s): " + ContractCensus());
            yield return new WaitForSecondsRealtime(5f);
        }
        if (found == null)
        {
            Assert("offer " + wanted, false, "FAIL: no offer of " + wanted + " after " + Fmt(seconds) + " s; " + ContractCensus());
            yield break;
        }
        vars["offer"] = found.Title;
        Prove("offer " + wanted, found.ContractState == Contract.State.Offered, "'" + found.Title + "', state " + found.ContractState);
        if (!accept) yield break;
        found.Accept();
        yield return null;
        Prove("accept " + wanted, found.ContractState == Contract.State.Active, "state " + found.ContractState);
    }

    // The contract's type name: CC's CONTRACT_TYPE name (saved as "subtype"), else the stock class name.
    static string ContractTypeName(Contract c)
    {
        var n = new ConfigNode();
        try { c.Save(n); } catch (Exception) { return c.GetType().Name; }
        return n.GetValue("subtype") ?? c.GetType().Name;
    }

    static Contract FindOffer(string wanted, out string where)
    {
        where = "";
        if (ContractSystem.Instance != null)
        {
            foreach (Contract c in ContractSystem.Instance.Contracts)
                if (c.ContractState == Contract.State.Offered && ContractTypeName(c) == wanted) { where = "ContractSystem"; return c; }
        }
        foreach (Contract c in CcQueue())
        {
            if (ContractTypeName(c) != wanted) continue;
            if (c.ContractState != Contract.State.Offered) c.Offer();
            where = "Contract Configurator's queue";
            return c;
        }
        return null;
    }

    // Contract Configurator's offer queue, by reflection (empty without CC).
    static List<Contract> CcQueue()
    {
        var result = new List<Contract>();
        Type t = FindType("ContractConfigurator.ContractPreLoader");
        if (t == null) return result;
        PropertyInfo ip = t.GetProperty("Instance", BindingFlags.Public | BindingFlags.Static);
        object inst = ip == null ? null : ip.GetValue(null, null);
        FieldInfo f = t.GetField("contracts", BindingFlags.NonPublic | BindingFlags.Instance);
        var list = inst == null || f == null ? null : f.GetValue(inst) as IList;
        if (list != null)
            foreach (object o in list) { var c = o as Contract; if (c != null) result.Add(c); }
        return result;
    }

    // "offered: A x2, B; active: C" over ContractSystem and CC's queue: what may be holding a group limit.
    static string ContractCensus()
    {
        var offered = new List<string>(); var active = new List<string>();
        if (ContractSystem.Instance != null)
            foreach (Contract c in ContractSystem.Instance.Contracts)
            {
                if (c.ContractState == Contract.State.Offered) offered.Add(ContractTypeName(c));
                else if (c.ContractState == Contract.State.Active) active.Add(ContractTypeName(c));
            }
        foreach (Contract c in CcQueue()) offered.Add(ContractTypeName(c));
        return "offered: " + Group(offered) + "; active: " + Group(active);
    }

    static string Group(List<string> names)
    {
        if (names.Count == 0) return "none";
        return string.Join(", ", names.GroupBy(n => n).OrderBy(g => g.Key)
            .Select(g => g.Count() > 1 ? g.Key + " x" + g.Count() : g.Key).ToArray());
    }
}
