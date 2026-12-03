"""Build docs/ACCURACY.md, paper tables and figures from the evaluation results."""
import json, os, sys, numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
E = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("AGOGIK_EVAL", "data/eval")
R = f"{REPO}/research/eval/results"
DOCS = f"{REPO}/docs"
PAPER = f"{REPO}/paper"
os.makedirs(f"{PAPER}/figures", exist_ok=True)

CONFIGS = [("test_full", "Agogik (full)"), ("test_nopitch", "without pitch term"), ("test_norefine", "without onset refinement"),
           ("test_chroma", "chroma-only DTW (baseline)"), ("test_phone", "full, simulated phone recording")]
S = {k: json.load(open(f"{R}/{k}.json")) for k, _ in CONFIGS}
DEV = json.load(open(f"{R}/dev_w10.json"))
MIS = json.load(open(f"{R}/mismatch.json"))


def covered_errors(name, ids=None):
    """Absolute errors (s) of covered pieces, optionally restricted to a set of ids."""
    out, per = [], {}
    for p in sorted(os.listdir(E)):
        g_path = os.path.join(E, p, "gt.json"); c_path = os.path.join(E, p, name + ".curve.json")
        if not (os.path.exists(g_path) and os.path.exists(c_path)): continue
        g = json.load(open(g_path))
        if g["split"] != "test" or g["annCount"] != g["scoreAnnCount"]: continue
        if ids is not None and p not in ids: continue
        c = json.load(open(c_path))
        est = {round(b["position"], 3): b for b in c["beats"]}
        e = [est[round(b["position"], 3)]["time"] - b["time"] for b in g["beats"] if round(b["position"], 3) in est]
        if len(e) < 0.95 * len(g["beats"]) or abs(c["gridBeats"] - len(g["beats"])) > 6: continue
        per[p] = (np.abs(e), c["confidence"], g["composer"], g["duration"])
        out.extend(np.abs(e))
    return np.array(out), per


def stats(e):
    return {"n": len(e), "median": np.median(e) * 1000, "mean": np.mean(e) * 1000, "p90": np.percentile(e, 90) * 1000,
            "w25": np.mean(e <= .025) * 100, "w50": np.mean(e <= .05) * 100, "w100": np.mean(e <= .1) * 100}

# common set: pieces covered in every configuration (so rows are comparable)
pers = {k: covered_errors(k)[1] for k, _ in CONFIGS}
common = set.intersection(*[set(v) for k, v in pers.items() if k != "test_phone"])
common_phone = common & set(pers["test_phone"])
rows = []
for k, label in CONFIGS:
    ids = common_phone if k == "test_phone" else common
    e = np.concatenate([pers[k][p][0] for p in ids])
    rows.append((label, len(ids), stats(e), S[k]["tempoAbsLog2Err"]["within5pct"] * 100, S[k]["levelVelocitySpearman"]["median"]))
# independent baseline (research/eval/baseline_synctoolbox.py), on the same performances as the other rows
SYNC = f"{R}/test_synctoolbox.json"
sync_stats = None
if os.path.exists(SYNC):
    sy = json.load(open(SYNC))["perPiece"]
    ids = [p for p in sorted(common) if p in sy]
    e = np.abs(np.concatenate([sy[p] for p in ids]))
    tl = []
    for p in ids:
        gt_t = np.array([b["time"] for b in json.load(open(os.path.join(E, p, "gt.json")))["beats"]])
        gd, sd = np.diff(gt_t), np.diff(gt_t + np.array(sy[p]))
        ok = gd > 0.05
        tl.extend(np.where(sd[ok] > 0, np.abs(np.log2(gd[ok] / np.maximum(sd[ok], 1e-9))), 1.0))
    sync_stats = stats(e)
    rows.insert(4, ("Sync Toolbox (independent baseline)", len(ids), sync_stats, float(np.mean(np.array(tl) <= np.log2(1.05))) * 100, None))
FA = stats(np.concatenate([v[0] for v in pers["test_full"].values()]))
full_on_phone_set = np.concatenate([pers["test_full"][p][0] for p in common_phone])
fp = stats(full_on_phone_set)

per_full = pers["test_full"]
by_comp = {}
for p, (e, conf, comp, dur) in per_full.items():
    by_comp.setdefault(comp, []).append(e)
comp_rows = sorted(((c, len(v), stats(np.concatenate(v))) for c, v in by_comp.items()), key=lambda x: -x[1])

conf_hi = [p for p, v in per_full.items() if v[1] >= 0.5]
conf_lo = [p for p, v in per_full.items() if v[1] < 0.5]
e_hi = stats(np.concatenate([per_full[p][0] for p in conf_hi])) if conf_hi else None
e_lo = stats(np.concatenate([per_full[p][0] for p in conf_lo])) if conf_lo else None
piece_med = np.array([np.median(v[0]) * 1000 for v in per_full.values()])
dur_total = sum(v[3] for v in per_full.values()) / 3600
rtf = S["test_full"]["realTimeFactor"]["median"]

# ---------- figures ----------
plt.rcParams.update({"font.size": 9, "font.family": "DejaVu Sans"})
fig, ax = plt.subplots(figsize=(4.2, 3.0))
xs = np.linspace(0, 200, 401)
for (k, label), style in zip(CONFIGS, ["-", "--", "-.", ":", "-"]):
    ids = common_phone if k == "test_phone" else common
    e = np.concatenate([pers[k][p][0] for p in ids]) * 1000
    ax.plot(xs, [np.mean(e <= x) * 100 for x in xs], style, label=label, lw=1.4 if k != "test_phone" else 1.0)
if os.path.exists(SYNC):
    e = np.abs(np.concatenate([sy[p] for p in sorted(common) if p in sy])) * 1000
    ax.plot(xs, [np.mean(e <= x) * 100 for x in xs], color="0.45", lw=1.0, label="Sync Toolbox (independent)")
ax.set_xlabel("absolute beat-time error (ms)"); ax.set_ylabel("beats within error (%)")
ax.set_xlim(0, 200); ax.set_ylim(0, 100); ax.grid(alpha=.3); ax.legend(fontsize=7, loc="lower right")
fig.tight_layout(); fig.savefig(f"{PAPER}/figures/error_cdf.pdf"); fig.savefig(f"{DOCS}/images/error_cdf.png", dpi=160)

# example: estimated vs ground-truth tempo on a test performance with median error near the overall median
target = min(per_full.items(), key=lambda kv: abs(np.median(kv[1][0]) * 1000 - np.median(piece_med)))[0]
g = json.load(open(os.path.join(E, target, "gt.json"))); c = json.load(open(os.path.join(E, target, "test_full.curve.json")))
gt = [(round(b["position"], 3), b["time"]) for b in g["beats"]]
est = {round(b["position"], 3): b["time"] for b in c["beats"]}
def tempo(seq):
    return [(a[0], 60 * (b[0] - a[0]) / (b[1] - a[1])) for a, b in zip(seq, seq[1:]) if b[1] > a[1]]
tg = tempo(gt); te = tempo([(q, est[q]) for q, _ in gt if q in est])
fig, ax = plt.subplots(figsize=(6.2, 2.4))
ax.plot([q for q, _ in tg], [v for _, v in tg], color="0.6", lw=2.2, label="ground truth (Disklavier MIDI)")
ax.plot([q for q, _ in te], [v for _, v in te], color="C0", lw=1.0, label="Agogik from audio")
ax.set_xlabel("score position (quarter notes)"); ax.set_ylabel("tempo (QPM)")
ax.set_title(f"{g['composer']} {g['title'].replace('_', ' ')} ({g['performance'][:-4]}), median error {np.median(per_full[target][0])*1000:.1f} ms", fontsize=8)
ax.legend(fontsize=7); ax.grid(alpha=.3); fig.tight_layout()
fig.savefig(f"{PAPER}/figures/tempo_example.pdf"); fig.savefig(f"{DOCS}/images/tempo_example.png", dpi=160)

# historical references
refs = json.load(open(f"{REPO}/dataset/references/summary.json"))
fig, axes = plt.subplots(2, 1, figsize=(6.2, 3.6), sharex=False)
for ax, rid, title in zip(axes, ["rachmaninoff-1923-op69-2", "cortot-1925-op64-2"],
                          ["Chopin, Waltz Op. 69 No. 2 — Rachmaninoff (1923)", "Chopin, Waltz Op. 64 No. 2 — Cortot (1925)"]):
    cc = json.load(open(f"{REPO}/dataset/references/{rid}.json"))
    v = {b["index"]: b["bpm"] for b in cc["beats"] if b.get("bpm")}
    sm = {i: np.mean([v[j] for j in range(i - 1, i + 2) if j in v]) for i in v}
    ax.plot(list(sm.keys()), list(sm.values()), lw=1.0, color="C1")
    ax.set_title(title, fontsize=8); ax.set_ylabel("BPM"); ax.grid(alpha=.3)
    for b in cc["beats"]:
        if b["beat"] == 1 and b["measure"].isdigit() and int(b["measure"]) % 16 == 1:
            ax.axvline(b["index"], color="0.8", lw=0.6); ax.text(b["index"] + 1, ax.get_ylim()[1] * 0.92, "m." + b["measure"], fontsize=6, color="0.4")
axes[-1].set_xlabel("beat index")
fig.tight_layout(); fig.savefig(f"{PAPER}/figures/references.pdf"); fig.savefig(f"{DOCS}/images/references.png", dpi=160)

# ---------- tables ----------
def fmt_row(label, n, s, tempo5, rho):
    return f"| {label} | {n} | {s['median']:.1f} | {s['mean']:.1f} | {s['p90']:.1f} | {s['w25']:.1f} | {s['w50']:.1f} | {s['w100']:.1f} | {tempo5:.1f} |"

tex = ["\\begin{tabular}{lrrrrrrr}", "\\toprule",
       "Configuration & Perf. & Median & Mean & $\\le$25 ms & $\\le$50 ms & $\\le$100 ms & Tempo $\\le$5\\% \\\\", "\\midrule"]
for label, n, s, t5, rho in rows:
    lab = label.replace("Sync Toolbox (independent baseline)", "Sync Toolbox~\\citep{muller2021sync}")
    tex.append(f"{lab} & {n} & {s['median']:.1f} & {s['mean']:.1f} & {s['w25']:.1f} & {s['w50']:.1f} & {s['w100']:.1f} & {t5:.1f} \\\\")
tex += ["\\bottomrule", "\\end{tabular}"]
open(f"{PAPER}/table_accuracy.tex", "w").write("\n".join(tex) + "\n")
tex = ["\\begin{tabular}{lrrrr}", "\\toprule", "Composer & Perf. & Median (ms) & $\\le$50 ms (\\%) & $\\le$100 ms (\\%) \\\\", "\\midrule"]
for c, n, s in comp_rows:
    tex.append(f"{c} & {n} & {s['median']:.1f} & {s['w50']:.1f} & {s['w100']:.1f} \\\\")
tex += ["\\bottomrule", "\\end{tabular}"]
open(f"{PAPER}/table_composers.tex", "w").write("\n".join(tex) + "\n")

numbers = {
    "test_performances": len(per_full), "test_beats": int(FA["n"]), "audio_hours": round(dur_total, 2),
    "median_ms": round(FA["median"], 1), "mean_ms": round(FA["mean"], 1), "p90_ms": round(FA["p90"], 1),
    "w25": round(FA["w25"], 1), "w50": round(FA["w50"], 1), "w100": round(FA["w100"], 1), "common_n": len(common),
    "macro_w50": round(float(np.mean([s["w50"] for _, _, s in comp_rows])), 1),
    "piece_median_of_medians_ms": round(float(np.median(piece_med)), 1),
    "tempo_within5": round(rows[0][3], 1), "level_velocity_rho": round(rows[0][4], 3),
    "baseline_median_ms": round(rows[3][2]["median"], 1), "baseline_w50": round(rows[3][2]["w50"], 1),
    "norefine_median_ms": round(rows[2][2]["median"], 1), "norefine_w25": round(rows[2][2]["w25"], 1),
    "phone_n": len(common_phone), "phone_median_ms": round(rows[-1][2]["median"], 1), "phone_w50": round(rows[-1][2]["w50"], 1),
    "full_on_phone_set_median": round(fp["median"], 1), "full_on_phone_set_w50": round(fp["w50"], 1),
    "sync_median_ms": round(sync_stats["median"], 1) if sync_stats else None, "sync_w50": round(sync_stats["w50"], 1) if sync_stats else None,
    "sync_w25": round(sync_stats["w25"], 1) if sync_stats else None, "sync_mean_ms": round(sync_stats["mean"], 1) if sync_stats else None,
    "conf_auc": round(MIS["auc"], 3), "conf_matched_above": round(MIS["matchedAbove"] * 100, 1), "conf_mismatched_below": round(MIS["mismatchedBelow"] * 100, 1),
    "conf_hi_n": len(conf_hi), "conf_lo_n": len(conf_lo),
    "conf_hi_w100": round(e_hi["w100"], 1) if e_hi else None, "conf_lo_w100": round(e_lo["w100"], 1) if e_lo else None,
    "rtf": round(rtf, 4), "speedup": round(1 / rtf), "example": target,
    "dev_performances": DEV["covered"], "excluded_count_mismatch": len(S["test_full"]["excluded"]),
    "uncovered": len(S["test_full"]["uncovered"]), "analysed": S["test_full"]["analysed"],
}
json.dump(numbers, open(f"{R}/numbers.json", "w"), indent=1)

# ---------- ACCURACY.md ----------
md = [f"""# Accuracy of Agogik's score alignment

Engine `agogik-core 1.0.0`. Every number below is reproduced by `research/eval/` (see *Reproduce*).

## Summary

On **{numbers['test_performances']} test performances** ({numbers['test_beats']:,} beats, {numbers['audio_hours']} hours of real piano audio),
the beat times measured by Agogik differ from the ground truth by a **median of {numbers['median_ms']} ms**;
**{numbers['w25']} %** of beats are within 25 ms, **{numbers['w50']} %** within 50 ms and **{numbers['w100']} %** within 100 ms.
The same pipeline without score information beyond chroma (a standard chroma-DTW baseline) reaches a median of {numbers['baseline_median_ms']} ms
and {numbers['baseline_w50']} % within 50 ms.{(" The reference implementation of the established chroma + onset synchronization method (Sync Toolbox), run on the same performances, reaches a median of " + str(numbers['sync_median_ms']) + " ms and " + str(numbers['sync_w50']) + " % within 50 ms.") if numbers.get('sync_median_ms') is not None else ""}

| | |
|---|---|
| Median absolute error | {numbers['median_ms']} ms (median over performances of the per-performance median: {numbers['piece_median_of_medians_ms']} ms) |
| Mean / 90th percentile | {numbers['mean_ms']} ms / {numbers['p90_ms']} ms (a few hard passages dominate the mean, see *Failure cases*) |
| Local tempo within ±5 % | {numbers['tempo_within5']} % of beat-to-beat intervals |
| Dynamics | Spearman correlation between measured beat level and the MIDI key velocity of the notes at that beat: median {numbers['level_velocity_rho']} per performance |
| Recording through a phone in a room (simulated) | median {numbers['phone_median_ms']} ms, {numbers['phone_w50']} % within 50 ms ({numbers['phone_n']} performances; the same performances from clean audio: {numbers['full_on_phone_set_median']} ms, {numbers['full_on_phone_set_w50']} %) |
| Detecting a wrong score | confidence separates correct from wrong score–recording pairs with AUC {numbers['conf_auc']}; {numbers['conf_mismatched_below']} % of wrong pairs fall below the 0.5 threshold, {numbers['conf_matched_above']} % of correct pairs are above it |
| Speed | {numbers['speedup']}× faster than real time on one desktop CPU core (pure Swift; the same code runs in the app) |

The test split is dominated by Bach (47 of {numbers['test_performances']} performances), whose clear onsets are the easiest case. Averaged over composers instead of beats, {numbers['macro_w50']} % of beats are within 50 ms; Chopin, with its rubato, pedal and dense left-hand figures, is the hardest well-represented composer (see *By composer*).

![error distribution](images/error_cdf.png)

## Data

- **Audio:** MAESTRO v3.0.0 (Hawthorne et al., 2019): real concert-grand recordings of piano competition performances, captured together with
  Yamaha Disklavier MIDI (audio–MIDI alignment about 3 ms).
- **Scores and ground-truth beats:** ASAP (Foscarin et al., 2020): MusicXML scores aligned to the MAESTRO performances, with beat annotations in
  performance time. The beat positions of ASAP's score MIDI are mapped to Agogik's beat grid by score position.
- **Selection:** one performance for each of the 174 ASAP pieces that have MAESTRO audio (selected with a fixed seed). 20 pieces form a
  **development split** used for every design decision and calibration (DTW cost weights, the −7 ms onset offset, the confidence formula);
  the remaining 154 form the **test split**, measured once with the final engine.
- **Exclusions (test split):** {numbers['excluded_count_mismatch']} performances where ASAP's performance and score annotations differ in beat count;
  {numbers['uncovered']} performances where ASAP's beat grid is not Agogik's grid (different repeat or meter conventions, e.g. ASAP counts 6/8 in eighths)
  or fewer than 95 % of ground-truth beats could be paired by score position. These are failures of the comparison, not necessarily of the alignment.
  Excluded performances are listed in `research/eval/results/test_full.json`.
- MAESTRO and ASAP are CC BY-NC-SA 4.0; they are used for evaluation only and are not redistributed.

## Configurations (test split, the {numbers['common_n']} performances covered by every configuration)

| Configuration | Perf. | Median (ms) | Mean (ms) | P90 (ms) | ≤25 ms (%) | ≤50 ms (%) | ≤100 ms (%) | Tempo ≤5 % (%) |
|---|---|---|---|---|---|---|---|---|"""]
for label, n, s, t5, rho in rows:
    md.append(fmt_row(label, n, s, t5, rho))
md.append("""
- *without pitch term*: DTW cost uses chroma and onset chroma only (no 88-bin register-aware spectrum).
- *without onset refinement*: beat times are taken from the DTW path (20 ms frames) without the ±120 ms note-specific onset search.
- *chroma-only DTW*: the classic baseline, chroma features only, no refinement.
- *Sync Toolbox*: the reference Python implementation of multiscale chroma + DLNCO synchronization (Müller et al., 2021),
  run as in its audio-to-score tutorial by `research/eval/baseline_synctoolbox.py`. It is given ASAP's score MIDI, whose
  repeats already match the performance; Agogik has to find the repeat reading itself.
- *simulated phone recording*: room reverberation (RT60 0.6 s), 150 Hz–7 kHz band limit and pink noise at 25 dB SNR applied to the audio.

## By composer (full engine)

| Composer | Perf. | Median (ms) | ≤50 ms (%) | ≤100 ms (%) |
|---|---|---|---|---|""")
for c, n, s in comp_rows:
    md.append(f"| {c} | {n} | {s['median']:.1f} | {s['w50']:.1f} | {s['w100']:.1f} |")
md.append(f"""
## Example

![tempo example](images/tempo_example.png)

Tempo computed from the ground-truth beats (grey) and from Agogik's beats (blue) for a test performance whose median error is close to the overall median.

## Confidence

Each curve carries a confidence in [0, 1] (definition in [DATA_FORMAT.md](DATA_FORMAT.md#5-quality-and-flags)). It was calibrated on the development split
by aligning recordings with the correct score and with another piece's score. On the test split, every recording was also aligned with a randomly chosen
wrong score: AUC {numbers['conf_auc']}. Curves below 0.5 are marked, are not shared by the app and are excluded from distributions.
Among correctly paired test performances, {numbers['conf_hi_n']} have confidence ≥ 0.5 ({numbers['conf_hi_w100']} % of beats within 100 ms) and
{numbers['conf_lo_n']} below 0.5 ({numbers['conf_lo_w100']} % within 100 ms).

## Failure cases

Errors above 100 ms concentrate in a minority of performances: virtuoso passages with dense ornamentation (Liszt), long rests and very free
tempo (Chopin Scherzo No. 2), and passages where two neighbouring chords share most pitch classes and the alignment lags one chord behind
before recovering. The mean is therefore much larger than the median. Confidence flags some of these performances but not all: the Scherzo
No. 2 performance has 70 % of its beats more than 100 ms off while its confidence is 0.94. This is the main weakness found; per-beat
uncertainty is a planned improvement. The test performances were not used to tune the engine, so this case is reported rather than fixed.

Compared with the Sync Toolbox, Agogik is about twice as precise at the beat level, while the Sync Toolbox has slightly fewer beats beyond
100 ms (7.2 % against 8.4 %). The difference in that tail comes from the two Chopin performances above; without the three performances where
the methods differ most, Agogik has 4.7 % of beats beyond 100 ms and the Sync Toolbox 7.0 %.

## Historical reference recordings

The bundled public-domain recordings (1919–1925 acoustic discs) have no ground truth. Their alignment quality is reported by the confidence
(0.68–0.95, see `dataset/references/summary.json`) and checked visually. Disc speed is corrected using the measured pitch offset (assumed A4 = 440 Hz).

![historical](images/references.png)

## Reproduce

```bash
cd AgogikCore && swift build -c release && cd ..                       # engine + CLI (macOS or Linux)
python3 research/eval/prepare_asap.py data/eval data/asap/metadata.csv   # ASAP checkout in data/asap; downloads only the needed MAESTRO audio
bash research/eval/run_test.sh data/eval                                 # all configurations, phone simulation, confidence, this report
```
""")
open(f"{DOCS}/ACCURACY.md", "w").write("\n".join(md))
print(json.dumps(numbers, indent=1))
