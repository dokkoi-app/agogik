#!/bin/bash
# Snapshot the open dataset (CC BY 4.0) into the repository and publish it as a GitHub release.
# With the Zenodo GitHub integration switched on for dokkoi-app/agogik, every release gets its own DOI.
set -euo pipefail
cd "$(dirname "$0")/.."
API=$(node -e 'console.log(JSON.parse(require("fs").readFileSync("Agogik/Resources/server.json","utf8")).api)')
[ -n "$API" ] || { echo "server.json has no API URL"; exit 1; }
VER=${1:-$(date +%Y.%m)}
DIR=dataset/releases/$VER
mkdir -p "$DIR"
curl -fsS "$API/dataset/curves.csv" -o "$DIR/agogik-curves.csv"
curl -fsS "$API/dataset/curves.jsonl" -o "$DIR/agogik-curves.jsonl"
cp docs/DATA_FORMAT.md "$DIR/DATA_FORMAT.md"
cp LICENSE-DATA "$DIR/LICENSE"
N=$(($(wc -l < "$DIR/agogik-curves.jsonl")))
git add "$DIR" && git commit -q -m "Dataset release $VER ($N curves)" && git push -q
gh release create "dataset-v$VER" "$DIR/agogik-curves.csv" "$DIR/agogik-curves.jsonl" \
  --title "Agogik interpretation dataset $VER" \
  --notes "Beat-level tempo and dynamics, $N curves (shared performances and public-domain historical recordings). CC BY 4.0. See DATA_FORMAT.md."
echo "released dataset $VER ($N curves)"
