# Agogik interpretation dataset

Beat-level tempo and dynamics of piano performances, measured by Agogik and indexed on the score's beat grid, so that
performances of the same piece can be compared beat by beat.

- **Contents:** curves that users of the app chose to contribute to the open dataset (a separate choice from sharing to
  the in-app distribution, off by default; no audio, no personal data) and curves measured from public-domain historical
  recordings. From one device, only the latest curve of each piece is kept. Each curve carries the engine version and a confidence; curves flagged as likely
  failed alignments are included with their flag so that they can be filtered.
- **Format:** one row per beat (CSV) or one curve per line (JSON Lines). See [DATA_FORMAT.md](../docs/DATA_FORMAT.md#4-open-dataset-server).
- **Live export:** `/dataset/curves.csv` and `/dataset/curves.jsonl` on the Agogik server; the growth of the dataset per piece is
  shown on the server's home page.
- **Releases:** versioned snapshots in `releases/<version>/`, published as GitHub releases `dataset-v<version>` and
  archived on Zenodo, each with its own DOI. Cite the release you used.
- **Licence:** CC BY 4.0. Attribution: *Agogik contributors*.

## Historical reference curves

`references/` holds the curves of the recordings bundled with the app, with `summary.json` listing source, confidence,
measured pitch offset and the speed correction applied (assuming A4 = 440 Hz).

| Piece | Performer | Year | Confidence |
|---|---|---|---|
| Chopin, Waltz Op. 64 No. 1 | Rachmaninoff | 1921 | 0.89 |
| Chopin, Waltz Op. 64 No. 2 | Cortot | 1925 | 0.80 |
| Chopin, Waltz Op. 69 No. 2 | Rachmaninoff | 1923 | 0.95 |
| Chopin, Etude Op. 10 No. 5 | Cortot | 1923 | 0.95 |
| Debussy, La fille aux cheveux de lin | Cortot | 1919 | 0.91 |
| Debussy, Doctor Gradus ad Parnassum | Rachmaninoff | 1921 | 0.68 |
