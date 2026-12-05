# Accuracy of Agogik's score alignment

Engine `agogik-core 1.0.0` for the score alignment of piano recordings (unchanged in 1.1.0). Every number below is reproduced by `research/eval/` (see *Reproduce*).

## Summary

On **115 test performances** (46,034 beats, 7.72 hours of real piano audio),
the beat times measured by Agogik differ from the ground truth by a **median of 8.3 ms**;
**78.8 %** of beats are within 25 ms, **87.4 %** within 50 ms and **91.6 %** within 100 ms.
The same pipeline without score information beyond chroma (a standard chroma-DTW baseline) reaches a median of 31.5 ms
and 65.7 % within 50 ms. The reference implementation of the established chroma + onset synchronization method (Sync Toolbox), run on the same performances, reaches a median of 16.1 ms and 84.7 % within 50 ms.

| | |
|---|---|
| Median absolute error | 8.3 ms (median over performances of the per-performance median: 7.4 ms) |
| Mean / 90th percentile | 64.6 ms / 72.7 ms (a few hard passages dominate the mean, see *Failure cases*) |
| Local tempo within ±5 % | 69.7 % of beat-to-beat intervals |
| Dynamics | Spearman correlation between measured beat level and the MIDI key velocity of the notes at that beat: median 0.812 per performance |
| Recording through a phone in a room (simulated) | median 9.3 ms, 85.3 % within 50 ms (114 performances; the same performances from clean audio: 8.4 ms, 87.4 %) |
| Detecting a wrong score | confidence separates correct from wrong score–recording pairs with AUC 0.992; 100.0 % of wrong pairs fall below the 0.5 threshold, 95.3 % of correct pairs are above it |
| Speed | 126× faster than real time on one desktop CPU core (pure Swift; the same code runs in the app) |

The test split is dominated by Bach (47 of 115 performances), whose clear onsets are the easiest case. Averaged over composers instead of beats, 84.9 % of beats are within 50 ms; Chopin, with its rubato, pedal and dense left-hand figures, is the hardest well-represented composer (see *By composer*).

![error distribution](images/error_cdf.png)

## Data

- **Audio:** MAESTRO v3.0.0 (Hawthorne et al., 2019): real concert-grand recordings of piano competition performances, captured together with
  Yamaha Disklavier MIDI (audio–MIDI alignment about 3 ms).
- **Scores and ground-truth beats:** ASAP (Foscarin et al., 2020): MusicXML scores aligned to the MAESTRO performances, with beat annotations in
  performance time. The beat positions of ASAP's score MIDI are mapped to Agogik's beat grid by score position.
- **Selection:** one performance for each of the 174 ASAP pieces that have MAESTRO audio (selected with a fixed seed). 20 pieces form a
  **development split** used for every design decision and calibration (DTW cost weights, the −7 ms onset offset, the confidence formula);
  the remaining 154 form the **test split**, measured once with the final engine.
- **Exclusions (test split):** 4 performances where ASAP's performance and score annotations differ in beat count;
  35 performances where ASAP's beat grid is not Agogik's grid (different repeat or meter conventions, e.g. ASAP counts 6/8 in eighths)
  or fewer than 95 % of ground-truth beats could be paired by score position. These are failures of the comparison, not necessarily of the alignment.
  Excluded performances are listed in `research/eval/results/test_full.json`.
- MAESTRO and ASAP are CC BY-NC-SA 4.0; they are used for evaluation only and are not redistributed.

## Configurations (test split, the 114 performances covered by every configuration)

| Configuration | Perf. | Median (ms) | Mean (ms) | P90 (ms) | ≤25 ms (%) | ≤50 ms (%) | ≤100 ms (%) | Tempo ≤5 % (%) |
|---|---|---|---|---|---|---|---|---|
| Agogik (full) | 114 | 8.4 | 64.8 | 73.1 | 78.7 | 87.4 | 91.6 | 69.7 |
| without pitch term | 114 | 8.3 | 72.5 | 77.5 | 79.0 | 87.3 | 91.2 | 69.7 |
| without onset refinement | 114 | 13.8 | 69.4 | 78.3 | 69.9 | 85.1 | 91.6 | 63.5 |
| chroma-only DTW (baseline) | 114 | 31.5 | 116.7 | 226.1 | 42.2 | 65.7 | 81.8 | 40.5 |
| Sync Toolbox (independent baseline) | 114 | 16.1 | 51.4 | 73.2 | 66.9 | 84.7 | 92.8 | 53.5 |
| full, simulated phone recording | 114 | 9.3 | 77.3 | 90.4 | 75.4 | 85.3 | 90.6 | 66.8 |

- *without pitch term*: DTW cost uses chroma and onset chroma only (no 88-bin register-aware spectrum).
- *without onset refinement*: beat times are taken from the DTW path (20 ms frames) without the ±120 ms note-specific onset search.
- *chroma-only DTW*: the classic baseline, chroma features only, no refinement.
- *Sync Toolbox*: the reference Python implementation of multiscale chroma + DLNCO synchronization (Müller et al., 2021),
  run as in its audio-to-score tutorial by `research/eval/baseline_synctoolbox.py`. It is given ASAP's score MIDI, whose
  repeats already match the performance; Agogik has to find the repeat reading itself.
- *simulated phone recording*: room reverberation (RT60 0.6 s), 150 Hz–7 kHz band limit and pink noise at 25 dB SNR applied to the audio.

## By composer (full engine)

| Composer | Perf. | Median (ms) | ≤50 ms (%) | ≤100 ms (%) |
|---|---|---|---|---|
| Bach | 47 | 5.4 | 98.6 | 99.2 |
| Beethoven | 22 | 7.6 | 92.8 | 95.7 |
| Chopin | 16 | 13.8 | 71.6 | 77.7 |
| Schubert | 10 | 8.7 | 91.0 | 96.6 |
| Haydn | 7 | 6.9 | 93.9 | 97.9 |
| Liszt | 6 | 11.0 | 81.6 | 88.3 |
| Mozart | 2 | 4.9 | 97.4 | 99.1 |
| Rachmaninoff | 2 | 18.2 | 73.5 | 85.1 |
| Schumann | 2 | 13.1 | 86.8 | 95.0 |
| Scriabin | 1 | 25.9 | 61.8 | 71.8 |

## Example

![tempo example](images/tempo_example.png)

Tempo computed from the ground-truth beats (grey) and from Agogik's beats (blue) for a test performance whose median error is close to the overall median.

## Confidence

Each curve carries a confidence in [0, 1] (definition in [DATA_FORMAT.md](DATA_FORMAT.md#5-quality-and-flags)). It was calibrated on the development split
by aligning recordings with the correct score and with another piece's score. On the test split, every recording was also aligned with a randomly chosen
wrong score: AUC 0.992. Curves below 0.5 are marked, are not shared by the app and are excluded from distributions.
Among correctly paired test performances, 111 have confidence ≥ 0.5 (91.8 % of beats within 100 ms) and
4 below 0.5 (86.3 % within 100 ms).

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

---

# Version 1.1: without a score, and the violin

Engine `agogik-core 1.1.0` adds two things, each measured below: lining up a recording with **another recording** of the same
music (the teacher's model, or an earlier take) without any score, and **violin** recordings, with or without a score.
Numbers are reproduced by `research/eval/evaluate_pairs.py` and `research/eval/evaluate_violin.py`.

## Recording to recording, piano (no score)

Two recordings of the same piece by **different pianists**: for 22 ASAP pieces that have two MAESTRO recordings (none of them in the
development split of version 1, so nothing here was used to tune the engine), recording B is aligned to recording A, the ground-truth beat
times of A are carried over to B through the time map, and compared with B's own ground-truth beats. Both directions are measured
(38 alignments, 17,766 beats; 3 pieces could not be paired because the two performances differ in beat count, e.g. one plays a repeat).

| Configuration | Alignments | Median (ms) | Mean (ms) | P90 (ms) | ≤25 ms (%) | ≤50 ms (%) | ≤100 ms (%) |
|---|---|---|---|---|---|---|---|
| Agogik (DTW + onset matching in both recordings) | 38 | 10.3 | 27.9 | 47.8 | 77.4 | 90.6 | 96.1 |
| without onset matching (DTW path only) | 38 | 11.3 | 28.3 | 47.6 | 77.2 | 90.7 | 96.1 |

How it works: both recordings go through the same features as score alignment (chroma, onset chroma, an 88-band register-aware spectrum),
aligned by multiscale DTW, allowing either recording to stop early. The model's onsets are then found again in the take: around the DTW
estimate (±120 ms), the take's energy rise is weighted by the frequency bands that rose at the model's onset, and the peak is taken.
Because both sides are measured with the same detector, no calibration offset is needed.

**Wrong model.** Each recording was also aligned with a recording of another piece. Path cost separates the two cleanly: right pairs
0.26–0.49, wrong pairs 0.79–1.28. With the confidence threshold of 0.5, all
38 right pairs pass and none of the 24 wrong pairs does. The app then says the take does not seem to be the same music as the model.

## Violin with a score

Data: KRAISLER (Kim et al., KAIST; CC BY 4.0): 20 excerpts played live by a professional violinist with piano in isolated rooms, with clean
violin stems, MusicXML of the violin part and annotated note onsets. Five excerpts (fixed seed) form the development split used to choose
the violin settings; the other 15, in two rooms each (dry and hall), are the test split (4,586 notes). The onset the engine gives each
score note is compared with the annotated onset of the same note (notes paired in order by pitch, 96.7 % paired).

| Configuration | Recordings | Median (ms) | Mean (ms) | P90 (ms) | ≤25 ms (%) | ≤50 ms (%) | ≤100 ms (%) |
|---|---|---|---|---|---|---|---|
| Agogik, violin settings | 30 | 20.9 | 75.4 | 135.5 | 55.3 | 74.4 | 86.9 |
| same recordings with the piano settings | 30 | 28.2 | 80.5 | 146.1 | 44.7 | 73.5 | 86.4 |

Violin settings: written notes keep their level while they sound (no piano decay), stronger upper partials, and the onset search is
calibrated to the annotations (−25 ms: the annotated onset is where the bow starts, before the energy rise). The violin is harder than the
piano: a bowed note can start softly, and a slur changes pitch without a new attack. Accuracy is lower than for the piano
(piano: 87.4 % within 50 ms), and the app says so on the screen of a violin piece measured on a score.

## Violin recording to recording (no score)

KRAISLER has one performance of each excerpt, so a second performance was made from it: the hall-room stem, cut into chunks of 2–5 notes
at annotated onsets, each chunk time-stretched by its own factor (a slowly wandering tempo of ±13 %, with held-back chunks ×1.3 and pushed
chunks ×0.85), then aligned without a score to the dry-room stem. The annotated onsets are carried over and compared with where the warp put
them (2,361 notes, 15 test excerpts).

| Configuration | Recordings | Median (ms) | Mean (ms) | P90 (ms) | ≤25 ms (%) | ≤50 ms (%) | ≤100 ms (%) |
|---|---|---|---|---|---|---|---|
| Agogik, violin | 15 | 8.0 | 18.0 | 39.3 | 82.8 | 92.8 | 96.9 |

This is a favourable test: the two recordings are the same performance (same intonation, bowing and vibrato) in different rooms with
different timing, not two violinists. It shows that the time map follows strong local changes of tempo on a bowed instrument; a test with
two different violinists is still to be done.

**Two different violinists (December 2026):** not measured yet. A fair test needs two violinists playing the same music with note onsets
annotated by hand, under a licence that allows use with this app. The openly available sets checked do not meet this: KRAISLER has one
violinist; ARME Virtuoso Strings has one first and one second violinist playing different parts, under a non-commercial licence; the Bach
Violin Dataset has 17 violinists, but its note times come from automatic alignment, not from annotation. Until then, results for
violin lessons should be read with the score-based violin numbers above in mind.

## Named expressions

What the app calls ため (held back), 伸ばし (lengthened), 間 (pause) and 勢い (moving ahead) are defined in
[EXPRESSIONS.md](EXPRESSIONS.md), with their thresholds.

## Reproduce (version 1.1)

```bash
cd AgogikCore && swift build -c release && cd ..
python3 research/eval/prepare_pairs.py data/pairs data/asap/metadata.csv 24
python3 -I research/eval/evaluate_pairs.py data/pairs AgogikCore/.build/release/agogik pairs_full
python3 -I research/eval/evaluate_pairs.py data/pairs AgogikCore/.build/release/agogik pairs_norefine --no-refine
# KRAISLER from Zenodo (record 21082251): violin stems, MusicXML and annotations in data/KRAISLER
python3 -I research/eval/evaluate_violin.py data/KRAISLER data/vwork AgogikCore/.build/release/agogik test_vscore score --instrument violin
python3 -I research/eval/evaluate_violin.py data/KRAISLER data/vwork AgogikCore/.build/release/agogik test_vrecording recording
```
