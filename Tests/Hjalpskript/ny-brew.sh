#!/bin/bash
# Bygger ett låtsat Homebrew-prefix: ny-brew.sh <mapp> <installerad version> [typ]. Skriver brew-sökvägen.
set -e
H="$(cd "$(dirname "$0")" && pwd)"
P="$1"; mkdir -p "$P/bin" "$P/prov/mallar"
cp "$H/brew" "$P/bin/brew"; chmod +x "$P/bin/brew"
for t in hel utan-srt skal; do sed "s|@HJALP@|$H/whisper-hjalp.txt|" "$H/whisper-$t" > "$P/prov/mallar/whisper-$t"; done
echo "$2" > "$P/prov/installerad"
"$P/bin/brew" prov-installera "$2" "${3:-hel}" >/dev/null
: > "$P/prov/anrop.log"
echo "$P/bin/brew"
