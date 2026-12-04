#!/bin/bash
# Build the paper and pack the arXiv source bundle (paper/arxiv-source.tar.gz).
set -euo pipefail
cd "$(dirname "$0")"
latexmk -pdf -interaction=nonstopmode -halt-on-error agogik.tex >/dev/null
tar czf arxiv-source.tar.gz agogik.tex agogik.bbl refs.bib table_accuracy.tex table_composers.tex table_v2.tex figures/*.pdf
echo "paper/agogik.pdf and paper/arxiv-source.tar.gz are ready"
