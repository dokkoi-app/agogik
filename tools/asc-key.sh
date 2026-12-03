#!/bin/bash
# One-time: store an App Store Connect API key (App Manager) in the login keychain for Agogik's tools.
set -e
read -r -p "Key ID: " KID
read -r -p "Issuer ID: " ISS
read -r -p "Path to AuthKey_XXXX.p8: " P8
security add-generic-password -U -s agogik-asc -a key-id -w "$KID"
security add-generic-password -U -s agogik-asc -a issuer-id -w "$ISS"
security add-generic-password -U -s agogik-asc -a private-key -w "$(cat "$P8")"
echo "saved"
