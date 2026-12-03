"""Build the bundled catalog: public-domain scores (PDMX, CC0 / public domain) and historical
recordings released in 1925 or earlier (Internet Archive, Great 78 Project), measured with the
Agogik engine. Tempo values of historical curves are corrected for disc speed assuming A4 = 440 Hz
(the transfer's pitch offset is measured by the engine); onset times stay on the transfer's timeline.
"""
import json, os, subprocess, shutil, sys
SRC = os.environ.get("AGOGIK_DATA", "data")  # pdmx/ and refs/ (see README in research/)
REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
BIN = f"{REPO}/AgogikCore/.build/release/agogik"
OUT = f"{REPO}/Agogik/Resources/Catalog"
DATA = f"{REPO}/dataset/references"
os.makedirs(f"{OUT}/scores", exist_ok=True); os.makedirs(f"{OUT}/references", exist_ok=True); os.makedirs(DATA, exist_ok=True)
chosen = json.load(open(f"{SRC}/pdmx/chosen.json"))

PIECES = [
  # id, pdmx key, title, title ja, composer, composer ja
  ("chopin-op64-1", "chopin-op64-1", "Waltz in D-flat major, Op. 64 No. 1 “Minute”", "ワルツ 変ニ長調 Op. 64-1「小犬」", "Frédéric Chopin", "ショパン"),
  ("chopin-op64-2", "chopin-op64-2a", "Waltz in C-sharp minor, Op. 64 No. 2", "ワルツ 嬰ハ短調 Op. 64-2", "Frédéric Chopin", "ショパン"),
  ("chopin-op69-2", "chopin-op69-2b", "Waltz in B minor, Op. 69 No. 2", "ワルツ ロ短調 Op. 69-2", "Frédéric Chopin", "ショパン"),
  ("chopin-op10-5", "chopin-op10-5", "Étude in G-flat major, Op. 10 No. 5 “Black Keys”", "練習曲 変ト長調 Op. 10-5「黒鍵」", "Frédéric Chopin", "ショパン"),
  ("debussy-fille", "debussy-fille", "La fille aux cheveux de lin", "亜麻色の髪の乙女", "Claude Debussy", "ドビュッシー"),
  ("debussy-gradus", "debussy-gradus", "Doctor Gradus ad Parnassum", "グラドゥス・アド・パルナッスム博士", "Claude Debussy", "ドビュッシー"),
  ("bach-bwv846", "bach-bwv846b", "Prelude in C major, BWV 846", "前奏曲 ハ長調 BWV 846", "Johann Sebastian Bach", "バッハ"),
  ("beethoven-elise", "beethoven-elise", "Für Elise, WoO 59", "エリーゼのために WoO 59", "Ludwig van Beethoven", "ベートーヴェン"),
  ("chopin-op28-4", "chopin-op28-4", "Prelude in E minor, Op. 28 No. 4", "前奏曲 ホ短調 Op. 28-4", "Frédéric Chopin", "ショパン"),
  ("chopin-op9-2", "chopin-op9-2a", "Nocturne in E-flat major, Op. 9 No. 2", "夜想曲 変ホ長調 Op. 9-2", "Frédéric Chopin", "ショパン"),
  ("satie-gymnopedie-1", "satie-gymno1", "Gymnopédie No. 1", "ジムノペディ 第1番", "Erik Satie", "サティ"),
  ("schumann-traumerei", "schumann-traumerei", "Träumerei, Op. 15 No. 7", "トロイメライ Op. 15-7", "Robert Schumann", "シューマン"),
]

REFS = [
  # piece id, ref id, recording file, trim end (s), performer, year, label, archive identifier
  ("chopin-op64-1", "rachmaninoff-1921-op64-1", "rach_minute", None, "Rachmaninoff", 1921, "Victor matrix 64971",
   "78_valse-in-d-flat-major_sergei-rachmaninoff-chopin_gbia0012582a"),
  ("chopin-op64-2", "cortot-1925-op64-2", "cortot_642", None, "Cortot", 1925, "Victor matrix 1101A",
   "78_waltz-in-c-sharp-minor_alfred-cortot-chopin_gbia0189037a"),
  ("chopin-op69-2", "rachmaninoff-1923-op69-2", "rach_692", None, "Rachmaninoff", 1923, "Victor matrix 972B",
   "78_waltz-in-b-minor_sergei-rachmaninoff-chopin_gbia0189014b"),
  ("chopin-op10-5", "cortot-1923-op10-5", "cortot_105", 94.9, "Cortot", 1923, "Victor matrix 561B",
   "78_etude-in-g-flat-major-black-keys-etude-in-g-flat-major-the-butterfly_alfred-co_gbia0188974b"),
  ("debussy-fille", "cortot-1919-fille", "cortot_fille", 97.5, "Cortot", 1919, "Victor matrix 64956",
   "78_a-la-fille-aux-cheveux-de-lin-the-maiden-with-flaxen-hair-b-mnestrels-mins_gbia0519434a"),
  ("debussy-gradus", "rachmaninoff-1921-gradus", "rach_gradus", None, "Rachmaninoff", 1921, "Victor matrix 813A",
   "78_doctor-gradus-ad-parnassum_sergei-rachmaninoff-claude-a-debussy_gbia3032358a"),
]

def run(*a):
    p = subprocess.run(a, capture_output=True, text=True)
    if p.returncode != 0: raise SystemExit(p.stderr)
    return p.stdout

catalog = []
summary = []
for pid, key, title, title_ja, comp, comp_ja in PIECES:
    shutil.copy(f"{SRC}/pdmx/chosen/{key}.mxl", f"{OUT}/scores/{pid}.mxl")
    meta = chosen[key]
    lic = "CC0 1.0" if meta["license"] == "cc-zero" else "Public Domain Mark 1.0"
    src = f"MusicXML from PDMX (Long et al., 2025), MuseScore score {os.path.basename(meta['path'])[:-5]}, {lic}"
    refs = []
    for (rp, rid, rec, trim, performer, year, label, ident) in REFS:
        if rp != pid: continue
        flac = f"{SRC}/refs/{rec}.flac"
        wav = f"/tmp/{rid}.wav"; m4a = f"{OUT}/references/{rid}.m4a"
        tr = ["-t", str(trim)] if trim else []
        run("ffmpeg", "-loglevel", "error", "-y", "-i", flac, *tr, "-vn", "-ac", "1", "-ar", "22050", "-sample_fmt", "s16", wav)
        run("ffmpeg", "-loglevel", "error", "-y", "-i", flac, *tr, "-vn", "-ac", "1", "-ar", "44100", "-c:a", "aac", "-b:a", "64k", m4a)
        cj = f"/tmp/{rid}.json"; dj = f"/tmp/{rid}.diag.json"
        run(BIN, "analyze", "--score", f"{OUT}/scores/{pid}.mxl", "--audio", wav, "--out", cj, "--diag", dj,
            "--source", "reference", "--performer", performer, "--year", str(year))
        c = json.load(open(cj)); d = json.load(open(dj))
        cents = c["transposition"] * 100 + c["tuningCents"]
        factor = 2 ** (-cents / 1200)
        for b in c["beats"]:
            for k in ("bpm", "qpm"):
                if b.get(k) is not None: b[k] = round(b[k] * factor, 3)
        c["medianBPM"] = round(c["medianBPM"] * factor, 3)
        c["flags"] = sorted(set(c["flags"] + ["speed-corrected"]))
        c["id"] = rid
        c["title"] = title; c["composer"] = comp
        json.dump(c, open(f"{OUT}/references/{rid}.json", "w"), separators=(",", ":"))
        json.dump(c, open(f"{DATA}/{rid}.json", "w"), indent=1)
        src_url = f"https://archive.org/details/{ident}"
        refs.append({"id": rid, "performer": performer, "year": year, "label": f"{label} ({year})",
                     "audioFile": f"{rid}.m4a", "curveFile": f"{rid}.json", "source": src_url})
        summary.append({"piece": pid, "reference": rid, "confidence": round(c["confidence"], 3), "pathCost": round(d["pathMeanCost"], 3),
                        "pitchOffsetCents": round(cents, 1), "tempoFactor": round(factor, 4), "medianBPM": c["medianBPM"],
                        "beats": len(c["beats"]), "repeatMode": c["repeatMode"], "source": src_url})
        print(pid, rid, "conf %.2f cost %.3f cents %+.0f factor %.3f" % (c["confidence"], d["pathMeanCost"], cents, factor))
    catalog.append({"id": pid, "title": title, "titleJa": title_ja, "composer": comp, "composerJa": comp_ja,
                    "scoreFile": f"{pid}.mxl", "scoreSource": src, "references": refs})
json.dump({"pieces": catalog}, open(f"{OUT}/catalog.json", "w"), ensure_ascii=False, indent=1)
json.dump(summary, open(f"{DATA}/summary.json", "w"), indent=1)
