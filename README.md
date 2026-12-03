# Agogik

**Measure the breath of a piano performance.** Agogik matches a recording with its score and measures tempo and dynamics
beat by beat, on the device. Overlay your playing on Rachmaninoff's and Cortot's public-domain recordings, see where you
rushed and where you took time, and see where your interpretation lies among everyone who has played the piece.

ピアノ演奏の「ゆらぎ」を測る iPhone・iPad アプリです。録音を楽譜と照らし合わせ、拍ごとのテンポと強弱を端末の中で測ります。

| | |
|---|---|
| Beat-time accuracy | median **8.3 ms**, 87.4 % within 50 ms on 115 real piano recordings ([details](docs/ACCURACY.md)) |
| Paper | [paper/agogik.pdf](paper/agogik.pdf) (source in [paper/](paper/)) |
| Data format | [docs/DATA_FORMAT.md](docs/DATA_FORMAT.md) |
| Open dataset | beat-level curves contributed by users (separate opt-in) and historical recordings, CC BY 4.0, versioned releases ([dataset/](dataset/)) |
| Privacy | recordings never leave the device; sharing is opt-in ([docs/PRIVACY.md](docs/PRIVACY.md)) |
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
| `research/eval/` | Evaluation on ASAP + MAESTRO, ablations, simulated phone recordings, confidence calibration, report. |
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
