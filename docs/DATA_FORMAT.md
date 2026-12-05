# Agogik data format

Version: `agogik.performance/1`, engine `agogik-core 1.0.0`.
This document defines every field, its unit and how it is computed, so that curves from the app,
the CSV export and the open dataset can be used and compared without the app.

## 1. Beat grid

All measurements are indexed on the **beat grid of a score**, not on time.

- The score is read from MusicXML (`.musicxml`, `.xml` or compressed `.mxl`). All parts and staves are merged.
- **Beat unit.** For a time signature *n/d* the beat is the notated beat: one 1/*d* note, except compound meters
  (*d* ≥ 8 and *n* ∈ {6, 9, 12, …}, i.e. *n* > 3 and divisible by 3), where the beat is a dotted note (3/*d*) and
  there are *n*/3 beats. Examples: 3/4 → 3 quarter beats; 2/2 → 2 half beats; 6/8 → 2 dotted-quarter beats; 3/8 → 3 eighth beats.
- **Pickup (anacrusis) measures** are aligned to the end of the measure: a one-beat pickup in 3/4 contains beat 3 only.
- **Repeats.** Two grids exist for a score with repeats: `unfold` (repeats and voltas played as written) and
  `none` (repeats skipped, last ending taken). The engine chooses the grid that matches the recording
  (`repeatMode`). D.C./D.S. jumps are not unfolded.
- **Beat index** (`index`, `beat_index`) counts beats from 0 in performance order.
- **Labels.** `measure` is the printed measure number, `beat` the 1-based beat in the measure, and `pass` the
  repeat pass (1 the first time, 2 when repeated). Human label: `12.3`, or `12'.3` on the second pass.
- **Score position** (`position`, `score_position_quarters`): quarter notes from the start of the grid.

### Piece key

`pieceKey` identifies an edition and grid: a 64-bit FNV-1a hash (16 hex digits) over the measure lengths,
repeat/volta flags and every non-grace note (measure, onset in 1/960 quarters, MIDI pitch), plus the suffix
`-r` when the grid is `unfold` for a score that has repeats. Curves can be compared beat by beat only when their
`pieceKey` is equal. Titles, layout and encoding details do not change the key.

## 2. Per-performance JSON (`agogik.performance/1`)

| Field | Type | Meaning |
|---|---|---|
| `format` | string | `agogik.performance/1` |
| `id` | string | UUID of the measurement |
| `pieceKey` | string | see above |
| `title`, `composer` | string | from the score (or the catalog) |
| `source` | `self` \| `reference` \| `imported` | own playing; public-domain historical recording; someone else's recording imported by the user |
| `performer`, `year` | string, int | references and imported recordings only |
| `engine` | string | engine version, e.g. `agogik-core 1.0.0` |
| `repeatMode` | `unfold` \| `none` | grid used |
| `gridBeats` | int | number of beats in the full grid of `pieceKey` |
| `medianBPM` | number | median of `beats[].bpm` |
| `tuningCents` | number | measured tuning of the recording relative to A4 = 440 Hz, in cents (−50…+50) |
| `transposition` | int | semitone shift between score and recording detected by the engine (e.g. old discs at the wrong speed) |
| `confidence` | number 0–1 | match quality, see §5 |
| `flags` | [string] | `low-confidence`, `partial`, `transposed`, `speed-corrected` |
| `beats` | [object] | one per measured beat, see below |

Each element of `beats`:

| Field | Unit | Definition |
|---|---|---|
| `index` | — | beat index in the grid |
| `measure`, `beat`, `pass` | — | labels, see §1 |
| `position` | quarter notes | score position of the beat |
| `time` | s | onset time of the beat in the recording (from the start of the file) |
| `bpm` | beats per minute | local tempo from this beat to the next: `60 × (Δposition / beatUnit) / Δtime`. Absent for the last beat, and absent when it differs from the median of the neighbouring ±4 beats by more than a factor of 2.2 (an alignment glitch; `time` is kept) |
| `qpm` | quarter notes per minute | `60 × Δposition / Δtime` |
| `level` | dBFS | A-weighted attack level: maximum of the frame level (1024-sample Hann window, 5 ms hop, A-weighting per IEC 61672) from 20 ms before the beat to `min(250 ms, 0.8 × IOI)` after it |
| `relLevel` | dB | `level` minus the median `level` of the performance; recordings made at different gains become comparable |
| `interpolated` | bool | true when no note starts on the beat (rests, held notes); the time is interpolated linearly in score position between the neighbouring note onsets |
| `edited` | bool, optional | true when the beat time was corrected by hand in the app; tempo on both sides of the beat is measured again from the corrected time. The original measurement is kept on the device. Absent in curves measured before version 1.2 |

### How the beat time is measured

1. Audio is mixed to mono and resampled to 22 050 Hz (Kaiser-windowed sinc).
2. Features at 50 frames/s: log-compressed chroma and an 88-bin log pitch spectrum (4096-sample window), and
   decaying locally normalised chroma onset features (Ewert, Müller & Grosche 2009) from a 1024-sample, 5 ms-hop spectrogram.
   The tuning offset is estimated from spectral peaks and applied to the pitch mapping.
3. The same features are synthesised from the score (harmonic templates, note decay), on a clock that follows the
   score's tempo marks and is stretched to the recording's length.
4. Multiscale dynamic time warping aligns the two (full DTW at ≤ 1000 frames, then banded DTW at full resolution),
   with up to 3 s of unrelated sound allowed before the first and after the last note, automatic choice of the
   repeat grid, and an open end when the recording stops before the end of the score.
5. For each group of notes that start together, the onset is refined within ±120 ms of the DTW estimate:
   positive spectral change at the partials of those notes, weighted by a Gaussian prior (σ = 50 ms), peak
   picked with parabolic interpolation; a refinement is accepted only if the peak is at least 3× the local median.
   A constant offset of −7 ms calibrated on the development split is applied.
6. Beat times are taken from the onset at the beat or interpolated between neighbouring onsets.

Accuracy of these times is reported in [ACCURACY.md](ACCURACY.md).

## 3. CSV export (app)

One row per beat and performance, UTF-8, comma separated, header:

```
piece_key,title,composer,source,performer,engine,beat_index,measure,beat,pass,score_position_quarters,time_s,tempo_bpm,tempo_qpm,level_dbfs,level_rel_db,interpolated,edited
```

Empty `tempo_bpm`/`tempo_qpm` mean "not defined" (last beat, or a tempo outlier as in §2). `interpolated` and `edited` are `1` or `0`. The `edited` column was added at the end in version 1.2.

## 4. Open dataset (server)

Historical reference curves, and shared curves whose users separately chose "Also include in the open dataset"
(off by default), are published as an open dataset under **CC BY 4.0** (attribution: *Agogik contributors*), as CSV
and JSON Lines, and archived per release on Zenodo with a DOI. Sharing to a piece's distribution alone does not put a
curve in the dataset. From one device, only the latest shared curve of each piece is kept: sharing a new one withdraws
the earlier one, so a pianist who practises a piece often is counted once.

A shared curve contains **only** tempo and relative level per beat, the piece title and key, the engine version,
the repeat grid, the first beat index and the confidence. No audio, no absolute times, no account, no device identifier.
The sharing date is kept at day resolution.

CSV columns:

```
curve_id,piece_key,catalog_id,title,composer,kind,performer,year,engine,repeat_mode,confidence,flagged,flag_reason,shared_on,beat_index,tempo_bpm,level_rel_db
```

- `kind`: `self` (a user's own playing) or `reference` (historical recording).
- `tempo_bpm`, `level_rel_db`: as in §2; values outside 3–900 BPM are stored as empty.
- `flagged`, `flag_reason`: curves kept in the dataset but excluded from distributions (see §5).

JSON Lines: one object per curve with the same information and arrays `tempoBPM`, `levelRelDB` starting at `firstBeat`.

### Distributions

For each `pieceKey`, the distribution served to the app uses unflagged `self` curves only:

- per beat: quantiles (10, 25, 50, 75, 90 %) of `log2(bpm / medianBPM)` (tempo relative to each performance's own pace)
  and of `relLevel`, for beats with at least 3 curves;
- per performance: `medianBPM`, tempo variation (median of `|log2(bpm / medianBPM)|`) and dynamic range
  (90th − 10th percentile of `relLevel`).

## 5. Quality and flags

`confidence` combines the mean DTW path cost, the share of onsets confirmed by refinement, the share of beats whose
tempo departs from the local median by more than a factor 2.2, and the longest one-axis stall of the path:

```
confidence = sigmoid((0.98 − cost) / 0.05) × (0.6 + 0.4 × clamp((refined − 0.5) / 0.4)) × max(0, 1 − 4 × outliers) × (1 − 0.5 × clamp((stall − 6 s) / 14 s))
```

Curves with `confidence < 0.5` are marked `low-confidence`, are not shared by the app and are excluded from distributions.
The server additionally flags `implausible-tempo` (more than 10 % of beats beyond ±1.2 octaves of the performance's own median tempo)
and `outlier` (when a piece has at least 8 curves and the median absolute deviation from the distribution median exceeds 0.35 octave).

## 6. Historical reference curves

Reference recordings are commercial discs released in 1925 or earlier (public domain), transferred by the
Internet Archive's Great 78 Project. Disc speed is unknown, so the engine's measured pitch offset
(`transposition × 100 + tuningCents`) is used to correct tempo values to concert pitch A4 = 440 Hz
(`bpm × 2^(−cents/1200)`); `time` stays on the transfer's own timeline so that playback stays in sync. Such curves carry
the flag `speed-corrected`. Per-reference details are in `dataset/references/summary.json`.

## Sonic Visualiser layers

The app exports the beats of a take as a time-instants layer (`… beats.svl`, labelled `measure.beat`), the local tempo as a
time-values layer (`… tempo.svl`, beats per minute of the notated beat) and the beats as plain `time,label` lines (`… beats.csv`).
Frames are at 44,100 Hz. In Sonic Visualiser, open the recording, then use File > Import Annotation Layer for each file.
