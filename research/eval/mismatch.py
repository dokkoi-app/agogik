"""Confidence on mismatched pairs: each recording analysed against the score of another piece."""
import json, os, sys, random, subprocess, concurrent.futures as cf
E, B = sys.argv[1], sys.argv[2]
ids = sorted(p for p in os.listdir(E) if os.path.exists(os.path.join(E, p, "gt.json")))
ids = [p for p in ids if json.load(open(os.path.join(E, p, "gt.json")))["split"] == "test"]
rng = random.Random(7)
def run(pid):
    other = rng.choice([q for q in ids if q.split("__")[:2] != pid.split("__")[:2]])
    out = os.path.join(E, pid, "mismatch.curve.json")
    if not os.path.exists(out):
        p = subprocess.run([B, "analyze", "--score", os.path.join(E, other, "score.musicxml"), "--audio", os.path.join(E, pid, "audio.wav"), "--out", out], capture_output=True, text=True)
        if p.returncode != 0: return pid, None
    return pid, json.load(open(out))["confidence"]
with cf.ThreadPoolExecutor(2) as ex:
    res = list(ex.map(run, ids))
matched = {}
full = json.load(open("results/test_full.json"))
for p in full["perPiece"]: matched[p["id"]] = p["confidence"]
neg = [c for _, c in res if c is not None]
pos = [matched[p] for p, _ in res if p in matched]
import numpy as np
def auc(pos, neg):
    s = 0
    for a in pos:
        for b in neg: s += 1 if a > b else (0.5 if a == b else 0)
    return s / (len(pos) * len(neg))
thr = 0.5
out = {"n_matched": len(pos), "n_mismatched": len(neg), "auc": auc(pos, neg),
       "matchedAbove": float(np.mean(np.array(pos) >= thr)), "mismatchedBelow": float(np.mean(np.array(neg) < thr)),
       "threshold": thr, "mismatched": [c for c in neg], "matched": pos}
json.dump(out, open("results/mismatch.json", "w"), indent=1)
print({k: out[k] for k in ("n_matched", "n_mismatched", "auc", "matchedAbove", "mismatchedBelow")})
