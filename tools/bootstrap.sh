#!/bin/bash
# First release of Agogik from this Mac: GitHub repository, Cloudflare (D1 + Worker), then tools/asc-upload.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=dokkoi-app/agogik

# 1) git + GitHub
if [ ! -d .git ]; then git init -q -b main; fi
# dotfiles travel without the dot in the zip; a newer zip replaces the earlier ones
if [ -f gitignore.txt ]; then mv -f gitignore.txt .gitignore; fi
if [ -f zenodo.json ]; then mv -f zenodo.json .zenodo.json; fi
git add -A
git diff --cached --quiet || git commit -q -m "Agogik 1.0"
if ! git remote get-url origin >/dev/null 2>&1; then
  if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
    gh repo view "$REPO" >/dev/null 2>&1 || gh repo create "$REPO" --public --description "Agogik: beat-level tempo and dynamics of piano performances, aligned with the score" >/dev/null
  else
    echo "Create https://github.com/$REPO (public, empty), then press Enter."; open "https://github.com/new?name=agogik&visibility=public" || true; read -r _
  fi
  git remote add origin "https://github.com/$REPO.git"
fi
git push -u origin main

# 2) Cloudflare D1 + Worker
cd worker
npm install --silent
# Wrangler needs Node.js 22.12 or later. With an older Node, run it on Node 22 fetched by npx (nothing is installed globally).
if node -e 'const [a,b]=process.versions.node.split(".").map(Number);process.exit(a>22||(a===22&&b>=12)?0:1)'; then
  wr() { npx wrangler "$@"; }
else
  echo "Node $(node -v) is older than Wrangler needs; running Wrangler on Node 22 through npx."
  wr() { npx -y node@22 node_modules/wrangler/bin/wrangler.js "$@"; }
fi
if grep -q REPLACE_WITH_D1_ID wrangler.toml; then
  ID=$(wr d1 list --json | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const x=(s.trim()?JSON.parse(s):[]).find(d=>d.name==="agogik");console.log(x?x.uuid:"")})' || true)
  if [ -z "$ID" ]; then
    wr d1 create agogik >/dev/null
    ID=$(wr d1 list --json | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{console.log(JSON.parse(s).find(d=>d.name==="agogik").uuid)})')
  fi
  node -e 'const fs=require("fs");const f="wrangler.toml";fs.writeFileSync(f,fs.readFileSync(f,"utf8").replace("REPLACE_WITH_D1_ID",process.argv[1]))' "$ID"
fi
wr d1 execute agogik --remote --file=seed/references.sql >/dev/null
URL=$( (wr deploy 2>&1 | tee /dev/stderr | grep -Eo 'https://[a-zA-Z0-9.-]+\.workers\.dev' | head -1) || true )
cd ..
if [ -n "$URL" ]; then
  printf '{"api": "%s"}\n' "$URL" > Agogik/Resources/server.json
  node -e 'const fs=require("fs");const f="release-notes/1.0.json";const j=JSON.parse(fs.readFileSync(f,"utf8"));j.marketingUrl=process.argv[1];fs.writeFileSync(f,JSON.stringify(j,null,1))' "$URL"
fi
git add -A && git diff --cached --quiet || { git commit -q -m "Server URL and D1 database"; git push -q; }

# One-time switches that need the account owner's browser session (each opens on its page):
#  - Cloudflare Workers Builds: connect dokkoi-app/agogik (root directory: worker) so that every push deploys the Worker.
#  - Zenodo: switch on dokkoi-app/agogik so that every dataset release gets a DOI.
echo "Opening Cloudflare (Workers Builds: connect dokkoi-app/agogik, root directory worker) and Zenodo (switch on dokkoi-app/agogik)."
open "https://dash.cloudflare.com/?to=/:account/workers/services/view/agogik/production/settings" || true
open "https://zenodo.org/account/settings/github/" || true

# 3) App Store
bash tools/asc-upload.sh
