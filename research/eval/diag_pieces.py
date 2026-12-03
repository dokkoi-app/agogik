import json, os, sys, subprocess, numpy as np
E, NAME, SPLIT = sys.argv[1], sys.argv[2], sys.argv[3]
B = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "AgogikCore/.build/release/agogik")
for pid in sorted(os.listdir(E)):
    d = os.path.join(E, pid)
    if not os.path.exists(os.path.join(d, "gt.json")): continue
    g = json.load(open(os.path.join(d, "gt.json")))
    if g["split"] != SPLIT or g["annCount"] != g["scoreAnnCount"]: continue
    cf = os.path.join(d, NAME + ".curve.json")
    if not os.path.exists(cf): continue
    c = json.load(open(cf))
    est = {round(b["position"], 3): b["time"] for b in c["beats"]}
    e = np.array([est[round(b["position"], 3)] - b["time"] for b in g["beats"] if round(b["position"], 3) in est])
    grid = {}
    for m in ("unfold", "none"):
        out = subprocess.run([B, "grid", "--score", os.path.join(d, "score.musicxml"), "--repeats", m], capture_output=True, text=True).stdout
        grid[m] = len(json.loads(out)["beats"])
    print("%-48s gt %4d grid u%4d n%4d | %s matched %4d mean %6.1f >100ms %.3f conf %.2f" % (pid[:48], len(g["beats"]), grid["unfold"], grid["none"], c["repeatMode"][:2], len(e), np.mean(abs(e))*1000 if len(e) else -1, np.mean(abs(e) > 0.1) if len(e) else -1, c["confidence"]))
