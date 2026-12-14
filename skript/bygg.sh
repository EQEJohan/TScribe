#!/bin/bash
# Bygger TScribe, sätter ihop .app-mappen, signerar och installerar i /Applications (avsnitt 10.3).
# Starta aldrig appen med swift run eller ur Xcode: då hamnar behörigheter och notiser på fel identitet.
# Signeras med det självsignerade certifikatet TScribe Signering (10.2), så att signeringskravet
# är detsamma från bygge till bygge och behörigheten inte frågas om efter en ombyggnad (10.1).
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITET="TScribe Signering"
if ! security find-identity -p codesigning | grep -q "\"$IDENTITET\""; then
  echo "Certifikatet $IDENTITET saknas. Kör skript/skapa-certifikat.sh först." >&2
  exit 1
fi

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
# Vänta tills den gamla processen är borta (högst 10 sekunder); annars kan open misslyckas
# med fel -600 när den nya appen startas medan den gamla håller på att avslutas.
for _ in $(seq 1 20); do pgrep -x TScribe >/dev/null || break; sleep 0.5; done
rm -rf /Applications/TScribe.app
ditto "$APP" /Applications/TScribe.app
open /Applications/TScribe.app
