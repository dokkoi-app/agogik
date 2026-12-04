"""Violin accuracy on KRAISLER (Kim et al., CC BY 4.0): real violin recordings with note onset annotations.

1. Score to recording: each violin stem (dry and hall rooms) is aligned to its violin part (MusicXML); the onset time the
   engine gives each score note is compared with the annotated onset of the same note (notes paired in order by pitch).
2. Recording to recording: the hall stem is time-warped chunk by chunk (2-5 notes per chunk, a different tempo for
   each, with occasional held-back and pushed chunks) and aligned to the dry stem without a score. The annotated
   onsets of the dry stem are carried over through the time map and compared with where the warp put them.
Five tracks (fixed seed) form a development split used to choose the violin settings; the other 15 are the test split.
Usage: python3 -I evaluate_violin.py <KRAISLER dir> <work dir> <agogik binary> <name> [score|recording] [extra args...]
"""
import csv, json, os, random, subprocess, sys, bisect
import numpy as np
import soundfile as sf

K, W, B, NAME, MODE = sys.argv[1:6]
EXTRA = sys.argv[6:]
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "results")
TRACKS = ["%02d" % i for i in range(1, 21)]
DEV = sorted(random.Random(20261204).sample(TRACKS, 5))
SPLIT = os.environ.get("SPLIT", "test")


def gt_notes(t):
    rows = list(csv.DictReader(open(os.path.join(K, "annotation_csv", t + "_notes_VN.csv"))))
    groups = []
    for r in sorted(rows, key=lambda r: float(r["onset"])):
        on, p = float(r["onset"]), int(float(r["midi"]))
        if groups and on - groups[-1][0] < 0.03:
            groups[-1][1].append(p)
        else:
            groups.append([on, [p]])
    return groups


def pair(score, gt):
    """Needleman-Wunsch on pitch sets: index pairs (score group, gt group) that share a pitch."""
    n, m = len(score), len(gt)
    S = np.zeros((n + 1, m + 1))
    S[:, 0] = -np.arange(n + 1); S[0, :] = -np.arange(m + 1)
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            match = 1 if set(score[i - 1][1]) & set(gt[j - 1][1]) else -1
            S[i, j] = max(S[i - 1, j - 1] + match, S[i - 1, j] - 1, S[i, j - 1] - 1)
    i, j, out = n, m, []
    while i > 0 and j > 0:
        match = 1 if set(score[i - 1][1]) & set(gt[j - 1][1]) else -1
        if S[i, j] == S[i - 1, j - 1] + match:
            if match > 0:
                out.append((i - 1, j - 1))
            i, j = i - 1, j - 1
        elif S[i, j] == S[i - 1, j] - 1:
            i -= 1
        else:
            j -= 1
    return out[::-1]


def score_mode(t, room):
    xml = os.path.join(K, "score_musicxml", t + "_VN.musicxml")
    wav = os.path.join(K, "performance_wav", "%s_VN_%s.wav" % (t, room))
    g = json.loads(subprocess.run([B, "grid", "--score", xml], capture_output=True, text=True).stdout)
    diag = os.path.join(W, "diag_%s_%s.json" % (t, room))
    r = subprocess.run([B, "analyze", "--score", xml, "--audio", wav, "--out", os.path.join(W, "c.json"), "--diag", diag] + EXTRA,
                       capture_output=True, text=True)
    if r.returncode != 0:
        return None
    on = {round(o["q"], 4): o["t"] for o in json.load(open(diag))["onsets"]}
    score = [(q, p) for q, p in g["groups"]]
    gt = gt_notes(t)
    errs = [on[round(score[i][0], 4)] - gt[j][0] for i, j in pair(score, gt) if round(score[i][0], 4) in on]
    return {"track": t, "room": room, "errors": errs, "notes": len(gt), "paired": len(errs), "log": r.stdout.strip()}


def warp(t, seed):
    """Time-warp the hall stem chunk by chunk; returns (take path, mapping of dry onset -> warped onset)."""
    import librosa
    x, sr = sf.read(os.path.join(K, "performance_wav", t + "_VN_hall.wav"), dtype="float32", always_2d=True)
    x = x.mean(axis=1)
    gt = gt_notes(t)
    onsets = [g[0] for g in gt]
    rng = random.Random(seed)
    bounds = [0.0]
    k = 0
    while k < len(onsets):
        bounds.append(onsets[k]); k += rng.randint(2, 5)
    bounds.append(len(x) / sr)
    bounds = sorted(set(bounds))
    level = 1.0
    out, new_bounds, t_new = [], [0.0], 0.0
    fade = int(0.01 * sr)
    for a, b in zip(bounds, bounds[1:]):
        level = min(1.15, max(0.87, level * np.exp(rng.gauss(0, 0.05))))
        f = level
        u = rng.random()
        if u < 0.15:
            f *= 1.3        # held back
        elif u < 0.25:
            f *= 0.85       # pushed
        seg = x[int(a * sr):int(b * sr)]
        if len(seg) > 2048:
            seg = librosa.effects.time_stretch(seg, rate=1 / f)
        if out and len(seg) > fade and len(out[-1]) > fade:
            ramp = np.linspace(0, 1, fade, dtype=np.float32)
            seg = seg.copy(); seg[:fade] *= ramp
            out[-1] = out[-1].copy(); out[-1][-fade:] *= ramp[::-1]
        out.append(seg.astype(np.float32))
        t_new += len(seg) / sr
        new_bounds.append(t_new)
    y = np.concatenate(out)
    path = os.path.join(W, "%s_take.wav" % t)
    sf.write(path, y, sr, subtype="PCM_16")
    def m(tt):
        i = max(0, min(len(bounds) - 2, bisect.bisect_right(bounds, tt) - 1))
        fr = (tt - bounds[i]) / max(1e-9, bounds[i + 1] - bounds[i])
        return new_bounds[i] + fr * (new_bounds[i + 1] - new_bounds[i])
    return path, [(o, m(o)) for o in onsets]


def interp(x, xs, ys):
    if x <= xs[0]: return ys[0] + x - xs[0]
    if x >= xs[-1]: return ys[-1] + x - xs[-1]
    k = bisect.bisect_right(xs, x) - 1
    return ys[k] + (x - xs[k]) / max(1e-9, xs[k + 1] - xs[k]) * (ys[k + 1] - ys[k])


def recording_mode(t):
    take, truth = warp(t, int(t) * 101)
    mp = os.path.join(W, "map_%s.json" % t)
    r = subprocess.run([B, "compare", "--model", os.path.join(K, "performance_wav", t + "_VN_dry.wav"), "--take", take,
                        "--out", mp, "--instrument", "violin"] + EXTRA, capture_output=True, text=True)
    if r.returncode != 0:
        return None
    m = json.load(open(mp))
    errs = [interp(a, m["model"], m["take"]) - b for a, b in truth if m["model"][0] - 0.05 <= a <= m["model"][-1] + 0.05]
    return {"track": t, "errors": errs, "notes": len(truth), "paired": len(errs), "cost": m["meanCost"],
            "confidence": m["confidence"], "log": r.stdout.strip()}


def main():
    os.makedirs(W, exist_ok=True)
    tracks = DEV if SPLIT == "dev" else [t for t in TRACKS if t not in DEV]
    res = []
    for t in tracks:
        items = [score_mode(t, room) for room in ("dry", "hall")] if MODE == "score" else [recording_mode(t)]
        for r in items:
            if r is None:
                print(t, "failed", flush=True); continue
            print(t, r.get("room", ""), "paired %d/%d" % (r["paired"], r["notes"]),
                  "median %.1f ms" % (1000 * np.median(np.abs(r["errors"]))), r["log"][-60:], flush=True)
            res.append(r)
    e = np.abs(np.concatenate([r["errors"] for r in res]))
    summary = {"split": SPLIT, "mode": MODE, "recordings": len(res), "notes": int(e.size),
               "median_ms": float(np.median(e) * 1000), "mean_ms": float(np.mean(e) * 1000), "p90_ms": float(np.percentile(e, 90) * 1000),
               "within25": float(np.mean(e <= 0.025)), "within50": float(np.mean(e <= 0.05)), "within100": float(np.mean(e <= 0.1)),
               "paired": float(sum(r["paired"] for r in res) / sum(r["notes"] for r in res)),
               "per_recording_median_ms": float(np.median([np.median(np.abs(r["errors"])) for r in res]) * 1000)}
    os.makedirs(OUT, exist_ok=True)
    json.dump({"summary": summary, "dev": DEV, "results": res}, open(os.path.join(OUT, NAME + ".json"), "w"))
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
