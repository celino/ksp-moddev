// TestDriver, part 5: the life of a contract, step by step, and Contract Configurator's persistent store. See the README.
//
//   accept    contract = TYPE                  Accept() an offered contract (the same as `offer` with accept = true, for a contract
//                                              that was offered by an earlier `offer ... accept = false`); logs funds before and after
//   complete  contract = TYPE                  SetComplete() on every parameter of the active contract, children first
//   cancel    contract = TYPE                  Cancel() the active contract
//   fail      contract = TYPE                  Fail() the active contract
//   decline   contract = TYPE                  Decline() the offered contract (so that a new one is generated)
//   offers    [has = A,B] [not = C] [wait = 60] [prefix = SAF]
//                                              lists what is offered (ContractSystem and CC's queue); has = waits until all are offered
//   store     key = name  set = n              CC's PersistentDataStore: store an int
//   var       key = x  from = store  of = name read a value from CC's PersistentDataStore ("(unset)" when absent, "(no store)" without CC)
//
// complete proves the contract is Completed; cancel, fail and decline each prove that it left the state it was in (a contract
// that did not move proves nothing); accept proves it is Active. Funds before and after are always logged ("funds A -> B (delta D)").
// `contract` is CC's CONTRACT_TYPE name (the save's "subtype") or a stock class name, as in `offer`.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using Contracts;
using UnityEngine;

public partial class TestDriver
{
    static double FundsNow { get { return Funding.Instance != null ? Funding.Instance.Funds : double.NaN; } }

    static Contract FindIn(Contract.State state, string type)
    {
        if (ContractSystem.Instance == null) return null;
        return ContractSystem.Instance.Contracts.FirstOrDefault(k => k.ContractState == state && ContractTypeName(k) == type);
    }

    // The offered contract: in ContractSystem, else CC's queue (offered by hand, as the Mission Control list would).
    static Contract OfferedContract(string type)
    {
        string where;
        return FindOffer(type, out where);
    }

    string NeedContract(ConfigNode step, string stepName)
    {
        string type = step.GetValue("contract");
        if (string.IsNullOrEmpty(type)) Assert(stepName, false, "write contract = <CONTRACT_TYPE name>");
        return type;
    }

    IEnumerator ContractAccept(ConfigNode step)
    {
        string type = NeedContract(step, "accept"); if (type == null) yield break;
        Contract c = OfferedContract(type);
        if (c == null) { Assert("accept " + type, false, "FAIL: no such offer; " + ContractCensus()); yield break; }
        double before = FundsNow;
        c.Accept();
        yield return new WaitForSecondsRealtime(3f);
        Log("   accepted " + type + ": funds " + Fmt(before) + " -> " + Fmt(FundsNow) + " (delta " + Fmt(FundsNow - before) + ")");
        Prove("accept " + type, c.ContractState == Contract.State.Active, "state " + c.ContractState);
    }

    IEnumerator ContractComplete(ConfigNode step)
    {
        string type = NeedContract(step, "complete"); if (type == null) yield break;
        Contract c = FindIn(Contract.State.Active, type);
        if (c == null) { Assert("complete " + type, false, "FAIL: no such active contract; " + ContractCensus()); yield break; }
        double before = FundsNow;
        for (int i = 0; i < c.ParameterCount; i++) CompleteParameter(c.GetParameter(i));
        yield return new WaitForSecondsRealtime((float)Num(step, "settle", 4));
        Log("   after SetComplete: " + type + " " + c.ContractState + "; funds " + Fmt(before) + " -> " + Fmt(FundsNow) + " (delta " + Fmt(FundsNow - before) + ")");
        if (c.ContractState == Contract.State.Active)
            for (int i = 0; i < c.ParameterCount; i++) LogParameter(c.GetParameter(i), "      ");
        Prove("complete " + type, c.ContractState == Contract.State.Completed, "state " + c.ContractState);
    }

    // cancel, fail, decline: one call on the contract, then check that it moved
    IEnumerator ContractEnd(ConfigNode step, string what)
    {
        string type = NeedContract(step, what); if (type == null) yield break;
        Contract c = what == "decline" ? OfferedContract(type) : FindIn(Contract.State.Active, type);
        if (c == null) { Assert(what + " " + type, false, "FAIL: no such " + (what == "decline" ? "offer" : "active contract") + "; " + ContractCensus()); yield break; }
        Contract.State was = c.ContractState;
        double before = FundsNow;
        if (what == "cancel") c.Cancel(); else if (what == "fail") c.Fail(); else c.Decline();
        yield return new WaitForSecondsRealtime(3f);
        Log("   " + what + " " + type + ": " + was + " -> " + c.ContractState + "; funds " + Fmt(before) + " -> " + Fmt(FundsNow) + " (delta " + Fmt(FundsNow - before) + ")");
        Prove(what + " " + type, c.ContractState != was, "state " + was + " -> " + c.ContractState);
    }

    // Every offered contract: ContractSystem's (stock ones, and CC's once offered) and CC's queue (no duplicate of the same object).
    static List<Contract> OfferedContracts()
    {
        var all = new List<Contract>();
        if (ContractSystem.Instance != null) all.AddRange(ContractSystem.Instance.Contracts.Where(k => k.ContractState == Contract.State.Offered));
        foreach (Contract k in CcQueue()) if (k.ContractState == Contract.State.Offered && !all.Contains(k)) all.Add(k);
        return all;
    }

    IEnumerator ContractOffers(ConfigNode step)
    {
        string prefix = step.GetValue("prefix") ?? "";
        string[] want = (step.GetValue("has") ?? "").Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries).Select(s => s.Trim()).ToArray();
        string[] unwanted = (step.GetValue("not") ?? "").Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries).Select(s => s.Trim()).ToArray();
        double limit = Num(step, "wait", 60);
        List<string> offered = null;
        for (double t = 0; t <= limit; t += 5)
        {
            offered = OfferedContracts().Select(ContractTypeName).Where(x => x.StartsWith(prefix)).OrderBy(x => x).ToList();
            if (want.All(w => offered.Contains(w))) break;
            yield return new WaitForSecondsRealtime(5f);
        }
        Log("   OFFERS (" + offered.Count + "): " + string.Join(" ", offered.ToArray()));
        if (ContractSystem.Instance != null) Log("   ACTIVE: " + string.Join(" ", ContractSystem.Instance.Contracts.Where(k => k.ContractState == Contract.State.Active).Select(ContractTypeName).Where(x => x.StartsWith(prefix)).ToArray()));
        foreach (string w in want) Prove("offered " + w, offered.Contains(w), "offers: " + offered.Count);
        foreach (string u in unwanted) Prove("not offered " + u, !offered.Contains(u), "offers: " + offered.Count);
    }

    static void CompleteParameter(ContractParameter p)
    {
        for (int i = 0; i < p.ParameterCount; i++) CompleteParameter(p.GetParameter(i));
        try { typeof(ContractParameter).GetMethod("SetComplete", BindingFlags.NonPublic | BindingFlags.Public | BindingFlags.Instance).Invoke(p, null); }
        catch (Exception ex) { Log("   SetComplete failed on " + (p.ID ?? p.GetType().Name) + ": " + ex.Message); }
    }

    static void LogParameter(ContractParameter p, string indent)
    {
        Log(indent + (p.ID ?? p.GetType().Name) + " [" + p.GetType().Name + "] " + p.State + (p.Optional ? " (optional)" : ""));
        for (int i = 0; i < p.ParameterCount; i++) LogParameter(p.GetParameter(i), indent + "   ");
    }

    // ---- Contract Configurator's PersistentDataStore (ContractConfigurator.PersistentDataStore), by reflection
    static object CcStore()
    {
        Type t = FindType("ContractConfigurator.PersistentDataStore");
        PropertyInfo ip = t == null ? null : t.GetProperty("Instance", BindingFlags.Public | BindingFlags.Static);
        return ip == null ? null : ip.GetValue(null, null);
    }

    static string StoreRead(string key)
    {
        object s = CcStore();
        if (s == null) return "(no store)";
        Type t = s.GetType();
        if (!(bool)t.GetMethod("HasKey").Invoke(s, new object[] { key })) return "(unset)";
        var args = new object[] { key, null };
        object v = t.GetMethods().First(m => m.Name == "Retrieve" && m.GetParameters().Length == 2).Invoke(s, args);
        return v == null ? "null" : v.ToString();
    }

    void StoreSet(ConfigNode step)
    {
        string key = step.GetValue("key");
        int n;
        object s = CcStore();
        if (string.IsNullOrEmpty(key) || !int.TryParse(step.GetValue("set"), out n)) { Assert("store", false, "write key = name and set = integer"); return; }
        if (s == null) { Assert("store " + key, false, "no Contract Configurator PersistentDataStore"); return; }
        s.GetType().GetMethods().First(m => m.Name == "Store" && m.IsGenericMethodDefinition).MakeGenericMethod(typeof(int)).Invoke(s, new object[] { key, n });
        string back = StoreRead(key);
        Assert("store " + key + " = " + n, back == n.ToString(), "reads back " + back);
    }
}
