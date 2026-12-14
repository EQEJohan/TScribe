#!/bin/bash
# Bygger TScribe, sätter ihop .app-mappen, signerar och installerar i /Applications (avsnitt 10.3).
# Starta aldrig appen med swift run eller ur Xcode: då hamnar behörigheter och notiser på fel identitet.
# Steg 1: signeras ad hoc (--sign -). Från steg 2 med certifikatet TScribe Signering.
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITET="-"

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/TScribe"
APP="bygge/TScribe.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TScribe"
cp Resurser/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign "$IDENTITET" --identifier se.eqe.tscribe "$APP"
codesign -d -r- "$APP"                       # skriver ut signeringskravet
pkill -x TScribe || true
rm -rf /Applications/TScribe.app
ditto "$APP" /Applications/TScribe.app
open /Applications/TScribe.app
