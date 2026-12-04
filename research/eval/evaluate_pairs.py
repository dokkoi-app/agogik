"""Recording-to-recording accuracy: two recordings of the same piece, no score.

For every pair (A, B) prepared by prepare_pairs.py, B is aligned to A with `agogik compare` (A is the model),
each ground-truth beat time of A is carried over to B through the time map, and the result is compared with B's own
ground-truth beat time. Both directions are measured. Mismatched pairs (A with a recording of another piece) measure
how well the confidence tells a wrong model from a right one.
Usage: python3 -I evaluate_pairs.py <pairs_dir> <agogik binary> <name> [extra compare args...]
"""
import json, os, subprocess, sys, bisect, random, tempfile
import concurrent.futures as cf
import numpy as np

D, B, NAME = sys.argv[1], sys.argv[2], sys.argv[3]
EXTRA = sys.argv[4:]
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "results")


def interp(x, xs, ys):
    if len(xs) == 1:
        return ys[0] + x - xs[0]
    if x <= xs[0]:
        return ys[0] + x - xs[0]
    if x >= xs[-1]:
        return ys[-1] + x - xs[-1]
    k = bisect.bisect_right(xs, x) - 1
    fr = (x - xs[k]) / max(1e-9, xs[k + 1] - xs[k])
    return ys[k] + fr * (ys[k + 1] - ys[k])


def run(model, take):
    fd, path = tempfile.mkstemp(suffix=".json")
    os.close(fd)
    r = subprocess.run([B, "compare", "--model", os.path.join(D, model, "audio.wav"), "--take", os.path.join(D, take, "audio.wav"),
                        "--out", path] + EXTRA, capture_output=True, text=True)
    if r.returncode != 0:
        return None
    m = json.load(open(path))
    os.remove(path)
    return m


def pair_errors(a, b):
    ga, gb = json.load(open(os.path.join(D, a, "gt.json"))), json.load(open(os.path.join(D, b, "gt.json")))
    if len(ga["beats"]) != len(gb["beats"]):
        return a, b, None, "beat count differs"
    m = run(a, b)
    if m is None:
        return a, b, None, "failed"
    errs = []
    for x, y in zip(ga["beats"], gb["beats"]):
        if m["model"][0] - 0.05 <= x["time"] <= m["model"][-1] + 0.05:
            errs.append(interp(x["time"], m["model"], m["take"]) - y["time"])
    return a, b, {"errors": errs, "cost": m["meanCost"], "confidence": m["confidence"], "refined": sum(m["refined"]) / max(1, len(m["refined"])),
                  "partial": m["partial"], "beats": len(ga["beats"]), "covered": len(errs)}, "ok"


def main():
    ids = sorted(d for d in os.listdir(D) if os.path.exists(os.path.join(D, d, "gt.json")))
    by = {}
    for i in ids:
        by.setdefault(json.load(open(os.path.join(D, i, "gt.json")))["folder"], []).append(i)
    pairs = [tuple(v) for v in by.values() if len(v) == 2]
    jobs = [(a, b) for a, b in pairs] + [(b, a) for a, b in pairs]
    rng = random.Random(7)
    folders = list(by)
    wrong = []
    for f in folders:
        g = rng.choice([x for x in folders if x != f])
        wrong.append((by[f][0], by[g][0]))
    res, mism = [], []
    with cf.ThreadPoolExecutor(int(os.environ.get("JOBS", "2"))) as ex:
        for a, b, r, status in ex.map(lambda p: pair_errors(*p), jobs):
            print(a, "->", b, status, "" if r is None else "median %.1f ms" % (1000 * np.median(np.abs(r["errors"]))), flush=True)
            if r:
                r.update(model=a, take=b)
                res.append(r)
        for (a, b), m in zip(wrong, ex.map(lambda p: run(*p), wrong)):
            if m:
                mism.append({"model": a, "take": b, "cost": m["meanCost"], "confidence": m["confidence"]})
    allerr = np.abs(np.concatenate([r["errors"] for r in res]))
    summary = {"pairs": len(pairs), "directions": len(res), "beats": int(allerr.size),
               "median_ms": float(np.median(allerr) * 1000), "mean_ms": float(np.mean(allerr) * 1000),
               "p90_ms": float(np.percentile(allerr, 90) * 1000),
               "within25": float(np.mean(allerr <= 0.025)), "within50": float(np.mean(allerr <= 0.05)),
               "within100": float(np.mean(allerr <= 0.1)),
               "per_pair_median_ms": float(np.median([np.median(np.abs(r["errors"])) for r in res]) * 1000),
               "coverage": float(sum(r["covered"] for r in res) / sum(r["beats"] for r in res))}
    os.makedirs(OUT, exist_ok=True)
    json.dump({"summary": summary, "results": res, "mismatched": mism}, open(os.path.join(OUT, NAME + ".json"), "w"))
    print(json.dumps(summary, indent=1))
    if mism:
        print("right pairs cost: %s" % np.percentile([r["cost"] for r in res], [0, 5, 50, 95, 100]).round(3))
        print("wrong pairs cost: %s" % np.percentile([m["cost"] for m in mism], [0, 5, 50, 95, 100]).round(3))
        print("wrong pairs with confidence >= 0.5: %d of %d" % (sum(m["confidence"] >= 0.5 for m in mism), len(mism)))
        print("right pairs with confidence >= 0.5: %d of %d" % (sum(r["confidence"] >= 0.5 for r in res), len(res)))


if __name__ == "__main__":
    main()
