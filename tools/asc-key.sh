#!/bin/bash
# One-time: store Agogik's App Store Connect API key (App Manager) in the login keychain.
set -euo pipefail
read -r -p "Key ID: " KID
read -r -p "Issuer ID: " ISS
read -r -p "Path to AuthKey_XXXX.p8: " P8
P8="${P8/#\~/$HOME}"
P8="${P8%\"}"; P8="${P8#\"}"; P8="${P8%\'}"; P8="${P8#\'}"
if [ ! -f "$P8" ]; then echo "not found: $P8"; exit 1; fi
grep -q "BEGIN PRIVATE KEY" "$P8" || { echo "not a .p8 key: $P8"; exit 1; }
security add-generic-password -U -s agogik-asc -a key-id -w "$KID"
security add-generic-password -U -s agogik-asc -a issuer-id -w "$ISS"
security add-generic-password -U -s agogik-asc -a private-key -w "$(cat "$P8")"
node "$(dirname "$0")/asc.mjs" key >/dev/null && echo "saved in the keychain (agogik-asc) and checked"
