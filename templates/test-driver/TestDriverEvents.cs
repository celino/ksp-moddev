// TestDriver, part 3: subscribing to KSP events from your own steps without the mcs trap. See the README, "Your own steps".
//
// KSP's EventData.Add reads the handler's Target. mcs compiles a lambda that captures nothing as a static method, whose
// Target is null, and Add throws a NullReferenceException: the driver goes silent at its first event (seen on 03/12/2026,
// a whole round lost). These helpers wrap your handler in a lambda that captures it, so Target is never null, whatever
// you pass (a lambda, a static method, an instance method). They also remove every handler when the round ends.
//
//   On(GameEvents.onVesselRecovered, (pv, quick) => Log("recovered " + pv.vesselName));
//   On(GameEvents.Contract.onCompleted, c => Log("completed " + c.Title));
//   On(GameEvents.onGameSceneLoadRequested, s => Log("loading " + s));
using System;
using System.Collections.Generic;

public partial class TestDriver
{
    readonly List<Action> unsubscribe = new List<Action>();

    protected void On<T>(EventData<T> ev, Action<T> handler)
    {
        EventData<T>.OnEvent h = x => handler(x);
        ev.Add(h);
        unsubscribe.Add(() => ev.Remove(h));
    }

    protected void On<T, U>(EventData<T, U> ev, Action<T, U> handler)
    {
        EventData<T, U>.OnEvent h = (a, b) => handler(a, b);
        ev.Add(h);
        unsubscribe.Add(() => ev.Remove(h));
    }

    protected void On<T, U, V>(EventData<T, U, V> ev, Action<T, U, V> handler)
    {
        EventData<T, U, V>.OnEvent h = (a, b, c) => handler(a, b, c);
        ev.Add(h);
        unsubscribe.Add(() => ev.Remove(h));
    }

    protected void On(EventVoid ev, Action handler)
    {
        EventVoid.OnEvent h = () => handler();
        ev.Add(h);
        unsubscribe.Add(() => ev.Remove(h));
    }

    // Called by Finish(): a handler left behind would run in the next scene with a finished driver.
    void UnsubscribeAll()
    {
        foreach (var u in unsubscribe)
        {
            try { u(); } catch (Exception) { }
        }
        unsubscribe.Clear();
    }
}
