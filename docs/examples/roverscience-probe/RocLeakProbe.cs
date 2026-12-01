// Test-only addon (never shipped): enters the flight scene 3 times (each reload destroys the previous
// ROC_Class instance), then fires VesselSituation.onLand 10 times and quits. Count the
// "Exception handling event VesselSituation.OnLand in class ROC_Class" lines in KSP.log.
using System.Collections;
using UnityEngine;

[KSPAddon(KSPAddon.Startup.MainMenu, true)]
public class RocLeakProbe : MonoBehaviour
{
    static int flights = 0;

    void Start()
    {
        DontDestroyOnLoad(this);
        GameEvents.onLevelWasLoadedGUIReady.Add(OnScene);
        StartCoroutine(Begin());
    }

    IEnumerator Begin()
    {
        yield return new WaitForSeconds(5f);
        GoFlight();
    }

    void GoFlight()
    {
        Game game = GamePersistence.LoadGame("persistent", "default", true, false);
        HighLogic.SaveFolder = "default";
        // A vessel in the save the test runs with; change the name to one in yours.
        int idx = game.flightState.protoVessels.FindIndex(p => p.vesselName.StartsWith("SEP Central Station"));
        Debug.Log("[ROCPROBE] start flight, vessel index " + idx);
        FlightDriver.StartAndFocusVessel(game, idx);
    }

    void OnScene(GameScenes scene)
    {
        Debug.Log("[ROCPROBE] scene " + scene);
        if (scene == GameScenes.FLIGHT)
        {
            flights++;
            StartCoroutine(InFlight());
        }
    }

    IEnumerator InFlight()
    {
        yield return new WaitForSeconds(15f);
        int rocs = FindObjectsOfType<RoverScience.ROC_Class>().Length;
        Debug.Log("[ROCPROBE] flight " + flights + ", live ROC_Class objects: " + rocs);
        if (flights < 3)
        {
            GoFlight();
            yield break;
        }
        // Headless, the focused vessel may not load; any vessel object will do for the event.
        Vessel v = FlightGlobals.ActiveVessel ?? (FlightGlobals.Vessels.Count > 0 ? FlightGlobals.Vessels[0] : null);
        CelestialBody body = v != null && v.mainBody != null ? v.mainBody : FlightGlobals.GetHomeBody();
        Debug.Log("[ROCPROBE] vessels: " + FlightGlobals.Vessels.Count + ", using: " + (v != null ? v.vesselName : "null"));
        for (int i = 0; i < 10; i++)
        {
            Debug.Log("[ROCPROBE] fire onLand " + i);
            try { GameEvents.VesselSituation.onLand.Fire(v, body); }
            catch (System.Exception e) { Debug.Log("[ROCPROBE] fire threw " + e.GetType().Name); }
            yield return null;
        }
        Debug.Log("[ROCPROBE] done");
        yield return new WaitForSeconds(2f);
        Application.Quit();
    }
}
