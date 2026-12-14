#!/bin/bash
# Nivå 2 (14.3): kör den riktiga, signerade appen i /Applications genom kedjan utan att någon klickar.
# Spelarappen spelar ett känt klipp, appen spelar in den i provläge, och resultatet kontrolleras.
#
#   skript/kedjeprov.sh [fall …]     utan fall körs alla som hör till grundprovet
#
# Steg 3: fallen hel (förenklad: slutar vid stängd fil) och ombyggd.
# Förutsättning: ägaren har godkänt inspelningsbehörigheten för TScribe.
set -uo pipefail
cd "$(dirname "$0")/.."
KOD="$(pwd)"
APP=/Applications/TScribe.app
SPELARE=/Applications/TScribeSpelare.app
SPELARE_ID=se.eqe.tscribe.spelare

RESULTAT=()
UNDERKANDA=0
godkant()   { echo "GODKÄNT    $1"; RESULTAT+=("GODKÄNT    $1"); }
underkant() { echo "UNDERKÄNT  $1 – $2"; RESULTAT+=("UNDERKÄNT  $1 – $2"); UNDERKANDA=$((UNDERKANDA + 1)); }

verktyg() {
  local bin
  bin="$(swift build -c release --arch arm64 --show-bin-path)/TScribeSkrivprov"
  [ -x "$bin" ] || swift build -c release --arch arm64 --product TScribeSkrivprov >/dev/null
  "$bin" "$@"
}

# Läser ett fält ur tillstand.json (tom sträng för null).
falt() { plutil -extract "$2" raw -o - "$1/tillstand.json" 2>/dev/null || true; }

# vanta_pa <rot> <tillstand> <sekunder>: väntar tills tillståndet nås. Ger 1 vid timeout eller fel.
vanta_pa() {
  local rot="$1" mal="$2" max="$3" i=0 t
  while [ "$i" -lt $((max * 2)) ]; do
    t="$(falt "$rot" tillstand)"
    [ "$t" = "$mal" ] && return 0
    if [ "$t" = "fel" ] && [ "$mal" != "fel" ]; then return 1; fi
    sleep 0.5; i=$((i + 1))
  done
  return 1
}

starta_app() {
  local rot="$1"
  pkill -x TScribe 2>/dev/null
  for _ in $(seq 1 20); do pgrep -x TScribe >/dev/null || break; sleep 0.5; done
  open -n "$APP" --args --provlage --rot "$rot"
  vanta_pa "$rot" redo 15
}

avsluta_app() {
  open "tscribe://avsluta"
  for _ in $(seq 1 20); do pgrep -x TScribe >/dev/null || return 0; sleep 0.5; done
  pkill -x TScribe
}

skapa_klipp() { # skapa_klipp <rot> <provtext> <röst>
  say -v "$3" -o "$1/klipp-$2.aiff" "$(cat "$KOD/Tests/Provtexter/$2.txt")"
  echo "$1/klipp-$2.aiff"
}

# Klippets längd i sekunder, avrundad nedåt.
langd() { verktyg mat "$1" | awk '/^LANGD/ { print int($2) }'; }

fall_hel() {
  local namn="${1:-hel}" rot klipp klipplangd mapp m l db
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  klipp="$(skapa_klipp "$rot" sv-a Alva)"
  klipplangd="$(langd "$klipp")"
  if ! starta_app "$rot"; then underkant "$namn" "appen nådde inte redo i provläge"; return; fi
  open -n "$SPELARE" --args "$klipp" --vanta 3
  sleep 1
  open "tscribe://spela-in?paket=$SPELARE_ID"
  if ! vanta_pa "$rot" spelarIn 15; then
    underkant "$namn" "inspelningen startade inte (fel: $(falt "$rot" fel))"; pkill -x TScribeSpelare; avsluta_app; return
  fi
  # Vänta tills spelaren är klar (klippet + väntan + marginal).
  for _ in $(seq 1 $((klipplangd + 20))); do pgrep -x TScribeSpelare >/dev/null || break; sleep 1; done
  sleep 1
  open "tscribe://stoppa"
  if ! vanta_pa "$rot" redo 20; then underkant "$namn" "stoppet nådde inte redo"; avsluta_app; return; fi
  avsluta_app

  mapp="$(find "$rot/Transkriberingar" -mindepth 1 -maxdepth 1 -type d | head -1)"
  if [ -z "$mapp" ] || [ ! -f "$mapp/inspelning.mov" ]; then underkant "$namn" "inspelning.mov saknas"; return; fi
  m="$(verktyg mat "$mapp/inspelning.mov")"
  l="$(echo "$m" | awk '/^LANGD/ { print $2 }')"
  db="$(echo "$m" | awk '/^LANGD/ { print $6 }')"
  echo "  $namn: klippet $klipplangd s, inspelningen: $m"
  if [ -z "$l" ]; then underkant "$namn" "inspelning.mov går inte att läsa: $m"; return; fi
  # Inspelningen börjar före klippet (spelaren väntar 3 s) och slutar någon sekund efter det.
  if ! awk -v l="$l" -v k="$klipplangd" 'BEGIN { exit !(l >= k && l <= k + 12) }'; then
    underkant "$namn" "längden $l s stämmer inte med klippets $klipplangd s"; return
  fi
  if ! awk -v d="$db" 'BEGIN { exit !(d > -40) }'; then underkant "$namn" "inspelningen är tyst ($db dBFS)"; return; fi
  godkant "$namn"
  rm -rf "$rot"
}

fall_ombyggd() {
  local fore efter kalla="$KOD/Sources/TScribe/TScribeApp.swift"
  fore="$(codesign -d -r- "$APP" 2>&1 | grep designated)"
  cp "$kalla" "$kalla.orig"
  echo "// ombyggd: tillfällig rad från kedjeprov.sh" >> "$kalla"
  "$KOD/skript/bygg.sh" >/dev/null 2>&1; local kod=$?
  mv "$kalla.orig" "$kalla"
  if [ $kod -ne 0 ]; then underkant ombyggd "bygg.sh misslyckades"; return; fi
  efter="$(codesign -d -r- "$APP" 2>&1 | grep designated)"
  if [ "$fore" != "$efter" ]; then underkant ombyggd "signeringskravet ändrades: '$fore' → '$efter'"; return; fi
  local fore_antal=$UNDERKANDA
  fall_hel "ombyggd (hel efter ombyggnad)"
  if [ $UNDERKANDA -eq $fore_antal ]; then godkant ombyggd; else underkant ombyggd "hel gick inte igenom efter ombyggnad"; fi
}

FALL=("$@")
[ ${#FALL[@]} -eq 0 ] && FALL=(hel ombyggd)
for f in "${FALL[@]}"; do
  case "$f" in
    hel) fall_hel ;;
    ombyggd) fall_ombyggd ;;
    *) underkant "$f" "okänt fall" ;;
  esac
done

echo
printf '%s\n' "${RESULTAT[@]}"
[ $UNDERKANDA -eq 0 ]
