"""Prepare piano recording-to-recording pairs from ASAP x MAESTRO.

For ASAP pieces with at least two MAESTRO recordings by different performances, two performances are chosen
(deterministically) and prepared exactly like prepare_asap.py does (audio segment at 22.05 kHz, ground-truth beats).
Pieces in prepare_asap.py's development split are left out, so nothing here was used to tune the engine.
Usage: python3 -I prepare_pairs.py <out_dir> <asap metadata.csv> [pairs]
"""
import csv, os, random, sys
import concurrent.futures as cf
import prepare_asap as P

OUT = sys.argv[1]
META = sys.argv[2]
N = int(sys.argv[3]) if len(sys.argv) > 3 else 24


def main():
    rows = [r for r in csv.DictReader(open(META)) if r["maestro_audio_performance"]]
    by = {}
    for r in rows:
        by.setdefault(r["folder"], []).append(r)
    folders = sorted(by)
    rng = random.Random(20261203)
    dev = set(rng.sample(folders, 20))          # same development split as prepare_asap.py
    multi = [f for f in folders if f not in dev and len({r["maestro_audio_performance"] for r in by[f]}) >= 2]
    rng2 = random.Random(20261204)
    chosen = sorted(rng2.sample(multi, min(N, len(multi))))
    items = []
    for f in chosen:
        perfs = sorted(by[f], key=lambda r: r["midi_performance"])
        seen, pick = set(), []
        for r in rng2.sample(perfs, len(perfs)):
            if r["maestro_audio_performance"] not in seen:
                seen.add(r["maestro_audio_performance"]); pick.append(r)
            if len(pick) == 2:
                break
        items += [(f, r, "pair") for r in pick]
    P.OUT = OUT
    os.makedirs(OUT, exist_ok=True)
    print(len(multi), "pieces with two or more recordings;", len(chosen), "chosen", flush=True)
    # reuse prepare_asap's worker by running its main() body on our selection
    P.main_items(items)


if __name__ == "__main__":
    main()
