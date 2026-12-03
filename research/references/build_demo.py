import os
"""Sample data for App Store screenshots only (shown when the app runs with -AgogikScreenshot).
Derived from the Rachmaninoff 1921 curve of the Minute Waltz with smooth synthetic changes."""
import json, math, random, copy
CAT = os.path.join(os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..")), "Agogik/Resources/Catalog")
ref = json.load(open(f"{CAT}/references/rachmaninoff-1921-op64-1.json"))
rng = random.Random(42)

def smooth_noise(n, scale, corr=0.85):
    x, out = 0.0, []
    for _ in range(n):
        x = corr * x + rng.gauss(0, scale)
        out.append(x)
    return out

def variant(name, tempo_scale, tempo_noise, dyn_shift, features, rid, student=None, cls=None, day=0):
    c = copy.deepcopy(ref)
    c["id"] = rid; c["source"] = "self"; c["performer"] = None; c["year"] = None
    c["flags"] = []; c["confidence"] = 0.93
    beats = c["beats"]; n = len(beats)
    noise = smooth_noise(n, tempo_noise)
    dn = smooth_noise(n, 0.8, 0.7)
    t = beats[0]["time"]
    for i, b in enumerate(beats):
        f = tempo_scale * math.exp(noise[i])
        for (a, z, amt) in features:
            if a <= b["index"] <= z:
                f *= 1 + amt
        for k in ("bpm", "qpm"):
            if b.get(k): b[k] = round(b[k] * f, 2)
        b["relLevel"] = round(b["relLevel"] * 0.8 + dyn_shift + dn[i], 2)
        b["level"] = round(-24 + b["relLevel"], 2)
        b["time"] = round(t, 4)
        if b.get("qpm") and i + 1 < n:
            span = beats[i + 1]["position"] - b["position"]
            t += 60 * span / b["qpm"]
        else:
            t += 0.25
    bp = sorted(b["bpm"] for b in beats if b.get("bpm"))
    c["medianBPM"] = round(bp[len(bp) // 2], 2)
    return {"id": rid, "pieceID": "chopin-op64-1", "createdAt": "2026-12-0%dT19:40:00Z" % (3 - day), "label": name,
            "curve": c, "student": student, "classCode": cls}

records = [
    variant("Your performance", 0.80, 0.025, 0.5, [(140, 147, -0.20), (36, 41, 0.12), (300, 305, -0.15)], "demo-own"),
    variant("Dec 1", 0.76, 0.03, 0.0, [(140, 147, -0.10)], "demo-own-2", day=2),
    variant("Dec 2", 0.83, 0.03, 0.2, [(150, 156, 0.10)], "demo-s1", "Aoi S.", "DEMO23", 1),
    variant("Dec 2", 0.74, 0.035, -0.5, [(140, 150, -0.18)], "demo-s2", "Ken T.", "DEMO23", 1),
    variant("Dec 1", 0.79, 0.03, 0.4, [(60, 70, 0.12)], "demo-s3", "Mia L.", "DEMO23", 2),
]
json.dump(records, open(f"{CAT}/demo.json", "w"), separators=(",", ":"))

# distribution of 64 synthetic pianists
N = 64
curves = [variant("x", rng.uniform(0.62, 0.98), rng.uniform(0.02, 0.06), rng.uniform(-1, 1), [], "d%d" % k)["curve"] for k in range(N)]
def q(v, p):
    v = sorted(v); pos = (len(v) - 1) * p; lo = int(pos); hi = min(lo + 1, len(v) - 1)
    return v[lo] + (v[hi] - v[lo]) * (pos - lo)
beats = []
for i, b in enumerate(ref["beats"]):
    tv = [math.log2(c["beats"][i]["bpm"] / c["medianBPM"]) for c in curves if c["beats"][i].get("bpm")]
    lv = [c["beats"][i]["relLevel"] for c in curves]
    if len(tv) >= 3:
        beats.append({"i": b["index"], "n": len(tv), "tempo": [round(q(tv, p), 4) for p in (0.1, 0.25, 0.5, 0.75, 0.9)],
                      "level": [round(q(lv, p), 2) for p in (0.1, 0.25, 0.5, 0.75, 0.9)]})
def rub(c):
    v = sorted(abs(math.log2(b["bpm"] / c["medianBPM"])) for b in c["beats"] if b.get("bpm")); return v[len(v) // 2]
def dr(c):
    v = sorted(b["relLevel"] for b in c["beats"]); return q(v, 0.9) - q(v, 0.1)
dist = {"pieceKey": ref["pieceKey"], "n": N, "flagged": 3, "beats": beats,
        "medianBPM": sorted(round(c["medianBPM"], 2) for c in curves), "rubato": sorted(round(rub(c), 4) for c in curves),
        "dynamicRange": sorted(round(dr(c), 2) for c in curves), "references": []}
json.dump(dist, open(f"{CAT}/demo-distribution.json", "w"), separators=(",", ":"))
print("ok", len(records), len(beats))
