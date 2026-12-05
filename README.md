# Agogik

**Make the timing of a performance visible, for lessons.** Agogik lines up a student's take with the teacher's model recording, without a
score, and names what a teacher puts into words: held back (ため), lengthened (伸ばし), pause (間), moving ahead (勢い). Notes the teacher
leaves on the model show on every take; model and notes travel to the student as a file. Piano and violin. With a score (MusicXML), each
take is also measured beat by beat on its own; public-domain recordings by Rachmaninoff and Cortot are included.
Version 1.2 adds a lesson screen for an iPad on the music stand, records per student (how close each week's takes came to the model),
hand correction of beats, and Sonic Visualiser layers (.svl) for research.

レッスンで言葉にしていた表現（ため・伸ばし・間・勢い）を、録音から目に見える形にする iPhone・iPad アプリです。先生の見本と生徒の演奏を、楽譜なしで照らし合わせます。ピアノとバイオリンに対応。
1.2 では、譜面台の iPad で使うレッスン画面、生徒ごとの記録（毎週の録音が見本にどれだけ近づいたか）、拍の手修正、Sonic Visualiser 用の書き出しを加えました。

| | |
|---|---|
| Recording to recording (no score) | piano, two different pianists: median **10.3 ms**, 90.6 % within 50 ms (17,766 beats) ([details](docs/ACCURACY.md#version-11-without-a-score-and-the-violin)) |
| Score to recording | piano: median **8.3 ms**, 87.4 % within 50 ms (115 recordings); violin: median 20.9 ms, 74.4 % within 50 ms (30 recordings) |
| Named expressions | definitions and thresholds: [docs/EXPRESSIONS.md](docs/EXPRESSIONS.md) |
| Paper | [paper/agogik.pdf](paper/agogik.pdf) (source in [paper/](paper/)) |
| Data format | [docs/DATA_FORMAT.md](docs/DATA_FORMAT.md) |
| Open dataset | beat-level curves contributed by users (separate opt-in) and historical recordings, CC BY 4.0, versioned releases ([dataset/](dataset/)) |
| Privacy | recordings stay on the device unless the user sends a lesson file to someone; sharing curves is opt-in ([docs/PRIVACY.md](docs/PRIVACY.md)) |
| Conservatories and music schools | [docs/FOR_INSTITUTIONS.md](docs/FOR_INSTITUTIONS.md) |

![tempo example](docs/images/tempo_example.png)

## How it differs from related tools

| Tool | What it is | Agogik |
|---|---|---|
| Piano Precision (Jiang, mdw Vienna) | desktop research software built on Sonic Visualiser, score-aligned annotation | runs on an iPhone, for practising pianists and teachers as well as researchers |
| PerformScore (KAIST, ISMIR 2017 demo) | web visualisation of several performances against the score | records and measures the user's own playing, on the device |
| CHARM Mazurka project tools | Sonic Visualiser plugins and a research corpus of Chopin mazurkas | an open, growing corpus of any piece, contributed by users (opt-in) |
| MIDI practice apps (e.g. PianoTrace) | compare MIDI from a digital piano with a MusicXML score | uses the sound of an acoustic piano through the microphone |
| AI feedback apps (e.g. SORAMI) | upload or record and receive an assessment | measures, never grades; beat-level numbers with published accuracy |

## Repository

| Path | What |
|---|---|
| `AgogikCore/` | Swift package: MusicXML/MXL parser, audio features, multiscale DTW alignment, onset refinement, curves, comparison. Runs on iOS, macOS and Linux. Includes the `agogik` command-line tool. |
| `Agogik/`, `Agogik.xcodeproj` | The iOS app (SwiftUI, Swift Charts). |
| `worker/` | Cloudflare Worker + D1: opt-in curve sharing, per-beat distributions, public growth page and dataset export. |
| `research/eval/` | Evaluation on ASAP + MAESTRO (score and recording-to-recording), KRAISLER (violin), ablations, simulated phone recordings, confidence calibration, report. |
| `research/references/` | Building the bundled scores (PDMX) and historical reference curves (Great 78 Project). |
| `dataset/` | Reference curves and dataset releases. |
| `paper/` | Technical report (LaTeX; `paper/arxiv.sh` builds the PDF and the arXiv source bundle). |
| `tools/` | Release tooling: App Store upload and metadata, screenshots, dataset releases. |

## Command line

```bash
cd AgogikCore
swift build -c release
.build/release/agogik analyze --score piece.mxl --audio performance.wav --out curve.json
.build/release/agogik csv curve.json [more.json ...] > curves.csv
swift test
```

`compare --model a.wav --take b.wav [--instrument piano|violin] --out map.json --report report.json` lines up two recordings
without a score and writes the time map and the named expressions. `profile --audio a.wav` lists onsets and pauses.
`analyze` also takes `--instrument violin`.

`analyze` expects mono or stereo WAV; any sample rate is resampled to 22.05 kHz. Options: `--repeats unfold|none`
(default: chosen automatically), `--from`/`--to` (beat range), `--source self|reference|imported`, `--performer`, `--year`,
`--diag diag.json`.

## Bundled content

Scores are taken from PDMX (CC0 or public domain). Historical recordings come from the Internet Archive's Great 78 Project
and were released in 1925 or earlier; they are in the public domain in the United States, the European Union and Japan.
Sources are listed in `Agogik/Resources/Catalog/catalog.json`, and the legal basis for each item in
[docs/RIGHTS.md](docs/RIGHTS.md).

## Licence

Code: MIT ([LICENSE](LICENSE)). Data (reference curves, dataset releases): CC BY 4.0 ([LICENSE-DATA](LICENSE-DATA)).
Cite with [CITATION.cff](CITATION.cff).
