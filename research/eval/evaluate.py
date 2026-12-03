"""Evaluate Agogik beat timing against ASAP ground truth on MAESTRO audio.

usage: evaluate.py <eval_dir> <agogik_binary> <config_name> [extra agogik args...]
Writes <eval_dir>/<id>/<config>.curve.json and prints a JSON summary to results/<config>.json
"""
import json, os, subprocess, sys, concurrent.futures as cf
import numpy as np
from scipy.stats import spearmanr

EVAL, BIN, NAME = sys.argv[1], sys.argv[2], sys.argv[3]
EXTRA = sys.argv[4:]
SPLIT = os.environ.get("SPLIT")  # dev / test / None
AUDIO = os.environ.get("AUDIO", "audio.wav")
RESULTS = os.environ.get("RESULTS", os.path.join(os.path.dirname(os.path.abspath(__file__)), "results"))


def run(pid):
    d = os.path.join(EVAL, pid)
    gt = json.load(open(os.path.join(d, "gt.json")))
    if SPLIT and gt["split"] != SPLIT:
        return None
    if gt["annCount"] != gt["scoreAnnCount"]:
        return {"id": pid, "split": gt["split"], "excluded": "ASAP performance/score beat counts differ"}
    out = os.path.join(d, NAME + ".curve.json")
    diag = os.path.join(d, NAME + ".diag.json")
    if not os.path.exists(out):
        p = subprocess.run([BIN, "analyze", "--score", os.path.join(d, "score.musicxml"),
                            "--audio", os.path.join(d, AUDIO), "--out", out, "--diag", diag] + EXTRA,
                           capture_output=True, text=True)
        if p.returncode != 0:
            return {"id": pid, "split": gt["split"], "error": p.stderr.strip()[-300:]}
    c = json.load(open(out))
    dg = json.load(open(diag))
    est = {round(b["position"], 3): b for b in c["beats"]}
    rows = []
    for b in gt["beats"]:
        k = round(b["position"], 3)
        e = est.get(k)
        if e is None:
            continue
        rows.append((e["time"] - b["time"], e["interpolated"], e["level"], b["velMax"], e.get("bpm"), b["time"]))
    # tempo error: compare local tempo from consecutive matched beats
    gt_t = {round(b["position"], 3): b["time"] for b in gt["beats"]}
    tempo_err = []
    keys = sorted(k for k in gt_t if k in est)
    for a, b in zip(keys, keys[1:]):
        g = gt_t[b] - gt_t[a]
        m = est[b]["time"] - est[a]["time"]
        if g > 0.05:
            tempo_err.append(abs(np.log2(g / m)) if m > 0 else 1.0)
    lv = [(r[2], r[3]) for r in rows if r[3] is not None and not r[1]]
    rho = spearmanr([x for x, _ in lv], [y for _, y in lv]).statistic if len(lv) > 10 else None
    return {"id": pid, "split": gt["split"], "composer": gt["composer"], "title": gt["title"],
            "gtBeats": len(gt["beats"]), "matched": len(rows), "errors": [r[0] for r in rows],
            "interp": [r[1] for r in rows], "tempoLogErr": tempo_err, "levelVelRho": rho,
            "confidence": c["confidence"], "repeatMode": c["repeatMode"], "gridBeats": c["gridBeats"], "pathCost": dg["pathMeanCost"],
            "seconds": dg["seconds"], "duration": dg["duration"], "partial": dg["partial"]}


def summarize(items):
    excluded = [x["id"] for x in items if x and "excluded" in x]
    items = [x for x in items if x and "excluded" not in x]
    ok = [x for x in items if x and "errors" in x]
    # The ground truth maps onto our beat grid only when both use the same grid (same repeats and meter).
    covered = [x for x in ok if x["matched"] >= 0.95 * x["gtBeats"] and abs(x["gridBeats"] - x["gtBeats"]) <= 6]
    e = np.concatenate([np.abs(x["errors"]) for x in covered]) if covered else np.array([])
    onset_mask = np.concatenate([~np.array(x["interp"], dtype=bool) for x in covered]) if covered else np.array([])
    piece_median = [float(np.median(np.abs(x["errors"]))) for x in covered]
    te = np.concatenate([x["tempoLogErr"] for x in covered]) if covered else np.array([])
    rhos = [x["levelVelRho"] for x in covered if x["levelVelRho"] is not None]

    def stats(a):
        if len(a) == 0:
            return {}
        return {"n": int(len(a)), "meanMs": float(np.mean(a) * 1000), "medianMs": float(np.median(a) * 1000),
                "p90Ms": float(np.percentile(a, 90) * 1000), "within25": float(np.mean(a <= 0.025)),
                "within50": float(np.mean(a <= 0.05)), "within100": float(np.mean(a <= 0.1))}
    rt = [x["seconds"] / x["duration"] for x in ok]
    return {"config": NAME, "args": EXTRA, "audio": AUDIO, "split": SPLIT or "all", "performances": len(items),
            "excluded": excluded,
            "analysed": len(ok), "covered": len(covered),
            "errors": [x for x in items if x and "error" in x],
            "uncovered": [(x["id"], x["matched"], x["gtBeats"], x["repeatMode"]) for x in ok if x not in covered],
            "allBeats": stats(e), "onsetBeats": stats(e[onset_mask]) if len(e) else {},
            "pieceMedianOfMediansMs": float(np.median(piece_median) * 1000) if piece_median else None,
            "tempoAbsLog2Err": {"median": float(np.median(te)) if len(te) else None,
                                "within5pct": float(np.mean(te <= np.log2(1.05))) if len(te) else None},
            "levelVelocitySpearman": {"median": float(np.median(rhos)) if rhos else None,
                                      "mean": float(np.mean(rhos)) if rhos else None, "n": len(rhos)},
            "realTimeFactor": {"median": float(np.median(rt)) if rt else None},
            "perPiece": [{k: x[k] for k in ("id", "split", "composer", "matched", "gtBeats", "confidence",
                                            "repeatMode", "pathCost")}
                         | {"medianMs": float(np.median(np.abs(x["errors"])) * 1000) if x["errors"] else None}
                         for x in ok]}


if __name__ == "__main__":
    ids = sorted(p for p in os.listdir(EVAL) if os.path.exists(os.path.join(EVAL, p, "gt.json")))
    with cf.ThreadPoolExecutor(int(os.environ.get("JOBS", "2"))) as ex:
        items = list(ex.map(run, ids))
    items = [x for x in items if x is not None]
    s = summarize(items)
    os.makedirs(RESULTS, exist_ok=True)
    json.dump(s, open(os.path.join(RESULTS, NAME + ".json"), "w"), indent=1)
    brief = {k: s[k] for k in ("config", "split", "performances", "analysed", "covered", "allBeats", "onsetBeats",
                                "pieceMedianOfMediansMs", "tempoAbsLog2Err", "levelVelocitySpearman", "realTimeFactor")}
    print(json.dumps(brief, indent=1))
    if s["errors"]:
        print("ERRORS:", [(x["id"], x["error"][:120]) for x in s["errors"]][:10])
    if s["uncovered"]:
        print("UNCOVERED:", s["uncovered"][:20])
