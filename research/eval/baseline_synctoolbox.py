"""Independent baseline: synctoolbox (Müller et al.), memory-restricted multiscale DTW with chroma + DLNCO features
(Ewert et al. 2009), following the library's audio-to-score tutorial. Score side: ASAP's score MIDI; its beat
annotations are warped to the recording and compared with the ground-truth performance beats.

    python3 -I research/eval/baseline_synctoolbox.py <eval_dir> [jobs]

Writes research/eval/results/test_synctoolbox.json (same covered performances as report.py)."""
import json, os, sys, urllib.request
from multiprocessing import Pool
import numpy as np

E = sys.argv[1]
JOBS = int(sys.argv[2]) if len(sys.argv) > 2 else 2
R = os.path.join(os.path.dirname(os.path.abspath(__file__)), "results")
ASAP = "https://raw.githubusercontent.com/fosfrancesco/asap-dataset/master"
FS, RATE = 22050, 50


def covered(pid):
    g_path, c_path = os.path.join(E, pid, "gt.json"), os.path.join(E, pid, "test_full.curve.json")
    if not (os.path.exists(g_path) and os.path.exists(c_path)):
        return False
    g = json.load(open(g_path))
    if g["split"] != "test" or g["annCount"] != g["scoreAnnCount"]:
        return False
    c = json.load(open(c_path))
    est = {round(b["position"], 3) for b in c["beats"]}
    matched = sum(round(b["position"], 3) in est for b in g["beats"])
    return matched >= 0.95 * len(g["beats"]) and abs(c["gridBeats"] - len(g["beats"])) <= 6


def run(pid):
    import librosa, pretty_midi, pandas as pd, time
    from synctoolbox.dtw.mrmsdtw import sync_via_mrmsdtw
    from synctoolbox.dtw.utils import compute_optimal_chroma_shift, shift_chroma_vectors, make_path_strictly_monotonic
    from synctoolbox.feature.csv_tools import df_to_pitch_features, df_to_pitch_onset_features
    from synctoolbox.feature.chroma import pitch_to_chroma, quantize_chroma, quantized_chroma_to_CENS
    from synctoolbox.feature.dlnco import pitch_onset_features_to_DLNCO
    from synctoolbox.feature.pitch import audio_to_pitch_features
    from synctoolbox.feature.pitch_onset import audio_to_pitch_onset_features
    from synctoolbox.feature.utils import estimate_tuning
    d = os.path.join(E, pid)
    g = json.load(open(os.path.join(d, "gt.json")))
    ann_path = os.path.join(d, "midi_score_annotations.txt")
    if not os.path.exists(ann_path):
        urllib.request.urlretrieve(f"{ASAP}/{g['folder']}/midi_score_annotations.txt", ann_path)
    score_beats = [float(l.split("\t")[0]) for l in open(ann_path) if l.strip()]
    if len(score_beats) != len(g["beats"]):
        return pid, None
    t0 = time.time()
    audio, _ = librosa.load(os.path.join(d, "audio.wav"), sr=FS, mono=True)
    tuning = estimate_tuning(audio, FS)
    f_pitch = audio_to_pitch_features(f_audio=audio, Fs=FS, tuning_offset=tuning, feature_rate=RATE, verbose=False)
    f_chroma = quantize_chroma(f_chroma=pitch_to_chroma(f_pitch=f_pitch))
    f_onset = audio_to_pitch_onset_features(f_audio=audio, Fs=FS, tuning_offset=tuning, verbose=False)
    f_dlnco = pitch_onset_features_to_DLNCO(f_peaks=f_onset, feature_rate=RATE, feature_sequence_length=f_chroma.shape[1], visualize=False)
    pm = pretty_midi.PrettyMIDI(os.path.join(d, "score.mid"))
    rows = [(n.start, n.end - n.start, n.pitch, n.velocity, "piano") for inst in pm.instruments for n in inst.notes]
    df = pd.DataFrame(rows, columns=["start", "duration", "pitch", "velocity", "instrument"]).sort_values("start")
    s_chroma = quantize_chroma(f_chroma=pitch_to_chroma(f_pitch=df_to_pitch_features(df, feature_rate=RATE)))
    s_dlnco = pitch_onset_features_to_DLNCO(f_peaks=df_to_pitch_onset_features(df), feature_rate=RATE,
                                            feature_sequence_length=s_chroma.shape[1], visualize=False)
    shift = compute_optimal_chroma_shift(quantized_chroma_to_CENS(f_chroma, 201, 50, RATE)[0],
                                         quantized_chroma_to_CENS(s_chroma, 201, 50, RATE)[0])
    s_chroma, s_dlnco = shift_chroma_vectors(s_chroma, shift), shift_chroma_vectors(s_dlnco, shift)
    wp = sync_via_mrmsdtw(f_chroma1=f_chroma, f_onset1=f_dlnco, f_chroma2=s_chroma, f_onset2=s_dlnco,
                          input_feature_rate=RATE, step_weights=np.array([1.5, 1.5, 2.0]), threshold_rec=10 ** 6, verbose=False)
    wp = make_path_strictly_monotonic(wp)
    est = np.interp(np.array(score_beats) * RATE, wp[1], wp[0]) / RATE
    errors = (est - np.array([b["time"] for b in g["beats"]])).tolist()
    return pid, {"errors": errors, "seconds": time.time() - t0, "duration": len(audio) / FS}


if __name__ == "__main__":
    ids = [p for p in sorted(os.listdir(E)) if covered(p)]
    with Pool(JOBS) as pool:
        out = dict(pool.map(run, ids))
    ok = {k: v for k, v in out.items() if v}
    e = np.abs(np.concatenate([v["errors"] for v in ok.values()]))
    summary = {"config": "synctoolbox MrMsDTW chroma+DLNCO (score MIDI with ASAP's repeat structure)", "performances": len(ok),
               "skipped": [k for k, v in out.items() if not v], "beats": int(len(e)),
               "medianMs": float(np.median(e) * 1000), "meanMs": float(np.mean(e) * 1000), "p90Ms": float(np.percentile(e, 90) * 1000),
               "within25": float(np.mean(e <= .025)), "within50": float(np.mean(e <= .05)), "within100": float(np.mean(e <= .1)),
               "realTimeFactor": float(np.median([v["seconds"] / v["duration"] for v in ok.values()])),
               "perPiece": {k: v["errors"] for k, v in ok.items()}}
    json.dump(summary, open(os.path.join(R, "test_synctoolbox.json"), "w"))
    print(json.dumps({k: v for k, v in summary.items() if k != "perPiece"}, indent=1))
