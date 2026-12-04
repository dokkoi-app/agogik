"""Prepare the ASAP x MAESTRO evaluation set for Agogik.

For every ASAP piece that has a MAESTRO audio recording, one performance is selected
(deterministically). The script downloads only that WAV from the MAESTRO v3 archive via HTTP
range requests, cuts the segment of the piece, mixes to mono, resamples to 22.05 kHz and writes
ground truth (beat positions in quarter notes, beat times in seconds, MIDI velocities near each beat).

ASAP: Foscarin et al., ISMIR 2020 (CC BY-NC-SA 4.0). MAESTRO v3: Hawthorne et al., ICLR 2019 (CC BY-NC-SA 4.0).
Audio is used for evaluation only and is not redistributed.
"""
import csv, io, json, os, random, sys, concurrent.futures as cf
import urllib.request
import numpy as np
import soundfile as sf
import mido
import remotezip
from scipy.signal import resample_poly

RAW = "https://raw.githubusercontent.com/fosfrancesco/asap-dataset/master/"
MAESTRO = "https://storage.googleapis.com/magentadata/datasets/maestro/v3.0.0/maestro-v3.0.0.zip"
OUT = sys.argv[1] if len(sys.argv) > 1 else "data/eval"
META = sys.argv[2] if len(sys.argv) > 2 else "data/asap/metadata.csv"
SR = 22050


def fetch(path):
    with urllib.request.urlopen(RAW + path) as r:
        return r.read()


def onsets_and_velocities(midi_bytes):
    m = mido.MidiFile(file=io.BytesIO(midi_bytes))
    t = 0.0
    notes = []
    for msg in m:
        t += msg.time
        if msg.type == "note_on" and msg.velocity > 0:
            notes.append((t, msg.note, msg.velocity))
    return notes


def tempo_map_seconds_to_quarters(midi_bytes):
    m = mido.MidiFile(file=io.BytesIO(midi_bytes))
    tpb = m.ticks_per_beat
    events = []  # (tick, tempo)
    for tr in m.tracks:
        tick = 0
        for msg in tr:
            tick += msg.time
            if msg.type == "set_tempo":
                events.append((tick, msg.tempo))
    events.sort()
    if not events or events[0][0] != 0:
        events.insert(0, (0, 500000))
    # piecewise segments: (start_sec, start_quarter, sec_per_quarter)
    segs = []
    sec, q = 0.0, 0.0
    for i, (tick, tempo) in enumerate(events):
        if i > 0:
            ptick, ptempo = events[i - 1]
            dq = (tick - ptick) / tpb
            sec += dq * ptempo / 1e6
            q += dq
        segs.append((sec, q, tempo / 1e6))

    def conv(s):
        seg = segs[0]
        for x in segs:
            if x[0] <= s + 1e-9:
                seg = x
        return seg[1] + (s - seg[0]) / seg[2]
    return conv


def parse_ann(text):
    out = []
    for line in text.strip().split("\n"):
        parts = line.split("\t")
        out.append((float(parts[0]), parts[2] if len(parts) > 2 else ""))
    return out


def main():
    rows = [r for r in csv.DictReader(open(META)) if r["maestro_audio_performance"]]
    by = {}
    for r in rows:
        by.setdefault(r["folder"], []).append(r)
    folders = sorted(by)
    rng = random.Random(20261203)
    dev = set(rng.sample(folders, 20))
    chosen = []
    for f in folders:
        perfs = sorted(by[f], key=lambda r: r["midi_performance"])
        chosen.append((f, perfs[rng.randrange(len(perfs))], "dev" if f in dev else "test"))
    main_items(chosen)


def main_items(chosen):
    os.makedirs(OUT, exist_ok=True)
    import threading
    local = threading.local()

    def zipfile():
        if not hasattr(local, "z"):
            local.z = remotezip.RemoteZip(MAESTRO)
            local.names = set(local.z.namelist())
        return local.z, local.names

    def work(item):
        folder, r, split = item
        pid = folder.replace("/", "__") + "__" + os.path.basename(r["midi_performance"])[:-4]
        d = os.path.join(OUT, pid)
        if os.path.exists(os.path.join(d, "gt.json")):
            return pid, "cached"
        os.makedirs(d, exist_ok=True)
        try:
            xml = fetch(r["xml_score"])
            open(os.path.join(d, "score.musicxml"), "wb").write(xml)
            ann = parse_ann(fetch(r["performance_annotations"]).decode())
            sann = parse_ann(fetch(r["midi_score_annotations"]).decode())
            smidi = fetch(r["midi_score"])
            pmidi = fetch(r["midi_performance"])
            conv = tempo_map_seconds_to_quarters(smidi)
            notes = onsets_and_velocities(pmidi)
            last = max(n[0] for n in notes)
            z, names = zipfile()
            wav = "maestro-v3.0.0/" + r["maestro_audio_performance"].replace("{maestro}/", "")
            mid = "maestro-v3.0.0/" + r["maestro_midi_performance"].replace("{maestro}/", "")
            if wav not in names or mid not in names:
                return pid, "missing audio"
            # Offset between ASAP performance time and MAESTRO time, found by matching MIDI notes.
            mnotes = onsets_and_velocities(z.read(mid))
            first = notes[: min(40, len(notes))]
            cands = [mt - first[0][0] for (mt, mp, mv) in mnotes if mp == first[0][1]]
            mset = {}
            for (mt, mp, mv) in mnotes:
                mset.setdefault(mp, []).append(mt)
            def score(off):
                c = 0
                for (t, p, v) in first:
                    if any(abs(t + off - x) < 0.005 for x in mset.get(p, [])):
                        c += 1
                return c
            best = max(cands, key=score) if cands else None
            if best is None or score(best) < 0.8 * len(first):
                return pid, "offset not found"
            offset = best
            with z.open(wav) as fh:
                data, sr = sf.read(io.BytesIO(fh.read()), dtype="float32", always_2d=True)
            a = int(max(0, offset) * sr)
            last_beat = max(t for (t, _) in ann)
            b = int(min(len(data), (offset + min(last + 2.0, last_beat + 6.0)) * sr))
            seg = data[a:b].mean(axis=1)
            from math import gcd
            g = gcd(SR, sr)
            seg = resample_poly(seg, SR // g, sr // g).astype(np.float32)
            sf.write(os.path.join(d, "audio.wav"), seg, SR, subtype="PCM_16")
            shift = max(0, offset) - offset  # if offset < 0 the segment starts later than ASAP 0
            beats = []
            for (t, lab), (st, _) in zip(ann, sann):
                vel = [v for (nt, p, v) in notes if t - 0.03 <= nt <= t + 0.05]
                beats.append({"time": t - shift, "position": conv(st), "label": lab,
                              "velMax": max(vel) if vel else None, "velMean": float(np.mean(vel)) if vel else None})
            gt = {"id": pid, "split": split, "folder": folder, "composer": r["composer"], "title": r["title"],
                  "performance": os.path.basename(r["midi_performance"]), "maestro": wav, "maestroOffset": offset,
                  "duration": len(seg) / SR, "beats": beats, "annCount": len(ann), "scoreAnnCount": len(sann)}
            json.dump(gt, open(os.path.join(d, "gt.json"), "w"))
            return pid, "ok %.0fs" % (len(seg) / SR)
        except Exception as e:  # keep going; failures are reported
            return pid, "error %r" % e

    with cf.ThreadPoolExecutor(3) as ex:
        for pid, status in ex.map(work, chosen):
            print(pid, status, flush=True)


if __name__ == "__main__":
    main()
