#!/bin/bash
# Bygger TScribe, sätter ihop .app-mappen, signerar och installerar i /Applications (avsnitt 10.3).
# Starta aldrig appen med swift run eller ur Xcode: då hamnar behörigheter och notiser på fel identitet.
# Signeras med det självsignerade certifikatet TScribe Signering (10.2), så att signeringskravet
# är detsamma från bygge till bygge och behörigheten inte frågas om efter en ombyggnad (10.1).
#
#   --forsiktigt  (10.9) rör den installerade appen först när bygget har lyckats, och avbryter
#                 med avslutskod 3 om appen spelar in eller transkriberar (filen upptagen, 9.2;
#                 platsen kan pekas ut med TSCRIBE_UPPTAGEN). Används av installera.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
FORSIKTIGT=0
[ "${1:-}" = "--forsiktigt" ] && FORSIKTIGT=1
UPPTAGEN="${TSCRIBE_UPPTAGEN:-$HOME/Library/Application Support/TScribe/upptagen}"

IDENTITET="TScribe Signering"
if ! security find-identity -p codesigning | grep -q "\"$IDENTITET\""; then
  echo "Certifikatet $IDENTITET saknas. Kör skript/skapa-certifikat.sh först." >&2
  exit 1
fi

swift build -c release --arch arm64
BINMAPP="$(swift build -c release --arch arm64 --show-bin-path)"

# Stämplarna i 10.7: var appen är byggd ifrån och vilken version. Före signeringen; de ändrar inte
# signeringskravet, som bara bygger på paket-id och certifikat (10.1).
stampla() {
  local pb=/usr/libexec/PlistBuddy egna=false
  [ -n "$(git status --porcelain)" ] && egna=true
  "$pb" -c "Add :TScribeKodmapp string $(git rev-parse --show-toplevel)" "$1"
  "$pb" -c "Add :TScribeCommit string $(git rev-parse HEAD)" "$1"
  "$pb" -c "Add :TScribeCommitDatum string $(git log -1 --format=%cI)" "$1"
  "$pb" -c "Add :TScribeEgnaAndringar bool $egna" "$1"
}

# Sätter ihop och signerar en app: bygg_app <namn> <plist> <paket-id>
bygg_app() {
  local NAMN="$1" PLIST="$2" ID="$3"
  local APP="bygge/$NAMN.app"
  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp "$BINMAPP/$NAMN" "$APP/Contents/MacOS/$NAMN"
  cp "$PLIST" "$APP/Contents/Info.plist"
  [ "$NAMN" = TScribe ] && stampla "$APP/Contents/Info.plist"
  codesign --force --sign "$IDENTITET" --identifier "$ID" "$APP"
}

bygg_app TScribeSpelare Resurser/Spelare-Info.plist se.eqe.tscribe.spelare
bygg_app TScribe Resurser/Info.plist se.eqe.tscribe
APP="bygge/TScribe.app"
codesign -d -r- "$APP"                       # skriver ut signeringskravet

# Strax före bytet (10.9 punkt 5): pågår en inspelning eller transkribering byts ingenting, och den
# färdigbyggda appen ligger kvar i bygge/.
if [ $FORSIKTIGT -eq 1 ] && [ -f "$UPPTAGEN" ]; then
  pid="$(tr -dc '0-9' < "$UPPTAGEN")"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    echo "TScribe är upptagen (process $pid) – appen byts inte." >&2
    exit 3
  fi
fi

# Spelarappen för kedjeprovet (14.3), intill huvudappen.
rm -rf /Applications/TScribeSpelare.app
ditto bygge/TScribeSpelare.app /Applications/TScribeSpelare.app

if [ $FORSIKTIGT -eq 1 ]; then
  # Den nya appen kopieras bredvid först, så att den gamla finns kvar tills bytet (10.9 punkt 6).
  rm -rf /Applications/TScribe.app.ny
  ditto "$APP" /Applications/TScribe.app.ny
fi
# -a: tar med förfäderna, annars hoppar pkill och pgrep över appen när skriptet är startat från den (10.9).
pkill -a -x TScribe || true
# Vänta tills den gamla processen är borta (högst 10 sekunder); annars kan open misslyckas
# med fel -600 när den nya appen startas medan den gamla håller på att avslutas.
for _ in $(seq 1 20); do pgrep -a -x TScribe >/dev/null || break; sleep 0.5; done
if [ $FORSIKTIGT -eq 1 ]; then
  rm -rf /Applications/TScribe.app.gammal
  [ -d /Applications/TScribe.app ] && mv /Applications/TScribe.app /Applications/TScribe.app.gammal
  mv /Applications/TScribe.app.ny /Applications/TScribe.app
  rm -rf /Applications/TScribe.app.gammal
else
  rm -rf /Applications/TScribe.app
  ditto "$APP" /Applications/TScribe.app
fi
open /Applications/TScribe.app
