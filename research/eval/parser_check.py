"""Check the MusicXML parser against ASAP's score MIDI (notes as (quarter position, pitch))."""
import json, os, sys, subprocess, io, urllib.request, csv
import mido
from prepare_asap import tempo_map_seconds_to_quarters
E = sys.argv[1]
B = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "AgogikCore/.build/release/agogik")
RAW = "https://raw.githubusercontent.com/fosfrancesco/asap-dataset/master/"
meta = {r["folder"]: r for r in csv.DictReader(open(sys.argv[2] if len(sys.argv) > 2 else "data/asap/metadata.csv"))}
res = []
for pid in sorted(os.listdir(E)):
    d = os.path.join(E, pid)
    if not os.path.exists(os.path.join(d, "gt.json")): continue
    g = json.load(open(os.path.join(d, "gt.json")))
    mp = os.path.join(d, "score.mid")
    if not os.path.exists(mp):
        open(mp, "wb").write(urllib.request.urlopen(RAW + meta[g["folder"]]["midi_score"]).read())
    mb = open(mp, "rb").read()
    conv = tempo_map_seconds_to_quarters(mb)
    m = mido.MidiFile(file=io.BytesIO(mb))
    t = 0; ref = set()
    for msg in m:
        t += msg.time
        if msg.type == "note_on" and msg.velocity > 0: ref.add((round(conv(t) * 4) / 4, msg.note))
    best = None
    for mode in ("unfold", "none"):
        out = json.loads(subprocess.run([B, "grid", "--score", os.path.join(d, "score.musicxml"), "--repeats", mode], capture_output=True, text=True).stdout)
        # positions of note onsets with pitches are not printed by grid; use onsets list only
        ours = set(round(q * 4) / 4 for q in out["onsets"])
        refpos = set(p for p, _ in ref)
        inter = len(ours & refpos)
        f1 = 2 * inter / (len(ours) + len(refpos))
        if best is None or f1 > best[1]: best = (mode, f1, len(ours), len(refpos))
    res.append((pid, *best))
    print("%-50s %-6s onset-F1 %.3f ours %d ref %d" % (pid[:50], *best), flush=True)
import numpy as np
f = [r[2] for r in res]
print("median F1", np.median(f), "F1>=0.98:", sum(x >= 0.98 for x in f), "/", len(f))
