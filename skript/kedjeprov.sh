#!/bin/bash
# Nivå 2 (14.3): kör den riktiga, signerade appen i /Applications genom kedjan utan att någon klickar.
# Spelarappen spelar ett känt klipp, appen spelar in den i provläge, och resultatet kontrolleras.
#
#   skript/kedjeprov.sh [fall …]     utan fall körs alla som hör till grundprovet
#
# Fall hittills: hel, engelska, ordlista, bara-appen, avbryt, namn (namnen på mapparna och avsluta under
# inspelning), ombyggd, vaken och dodad (filen efter pkill -9, att den hittas som avbruten vid nästa start,
# och transkribera-avbruten). Fallet modell körs bara med sitt namn.
# Förutsättning: ägaren har godkänt inspelningsbehörigheten för TScribe.
set -uo pipefail
cd "$(dirname "$0")/.."
KOD="$(pwd)"
APP=/Applications/TScribe.app
# Högsta andel felaktiga ord mot facit (14.1); satt strax över det uppmätta värdet, se Avvikelser steg 8.
GRANS=0.10
SPELARE=/Applications/TScribeSpelare.app
SPELARE_ID=se.eqe.tscribe.spelare

RESULTAT=()
UNDERKANDA=0

# Skärmen måste vara tänd och olåst: ScreenCaptureKit hittar inga fönster annars (utfall i steg 8 och 11).
# Under körningen hålls skärmen tänd, så att den inte slocknar och låses medan ingen rör datorn.
if ioreg -n Root -d1 -a | grep -A1 CGSSessionScreenIsLocked | grep -q '<true/>'; then
  echo "Skärmen är låst. Lås upp datorn och kör igen."
  exit 2
fi
caffeinate -dimu -w $$ &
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

# Startar spelaren och väntar tills dess process finns och har hunnit visa sitt fönster, så att
# ScreenCaptureKit hittar den. Efter en ombyggnad tar första starten av den nya spelaren längre tid.
starta_spelare() {
  open -n "$SPELARE" --args "$@"
  for _ in $(seq 1 20); do pgrep -x TScribeSpelare >/dev/null && break; sleep 0.5; done
  sleep 1
}

starta_app() { # starta_app <rot> [fler startargument]
  local rot="$1"; shift
  pkill -x TScribe 2>/dev/null
  for _ in $(seq 1 20); do pgrep -x TScribe >/dev/null || break; sleep 0.5; done
  open -n "$APP" --args --provlage --rot "$rot" "$@"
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
  local namn="${1:-hel}" rot klipp klipplangd mapp m l db loggrader
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  [ -n "${FORE_START:-}" ] && "$FORE_START" "$rot"
  loggrader="$(wc -l < "$HOME/Library/Logs/TScribe/tscribe.log" 2>/dev/null || echo 0)"
  klipp="$(skapa_klipp "$rot" "${HEL_TEXT:-sv-a}" "${HEL_ROST:-Alva}")"
  klipplangd="$(langd "$klipp")"
  if ! starta_app "$rot"; then underkant "$namn" "appen nådde inte redo i provläge"; return; fi
  starta_spelare "$klipp" --vanta 3
  open "tscribe://spela-in?paket=$SPELARE_ID"
  if ! vanta_pa "$rot" spelarIn 15; then
    underkant "$namn" "inspelningen startade inte (fel: $(falt "$rot" fel))"; pkill -x TScribeSpelare; avsluta_app; return
  fi
  [ -n "${UNDER_INSPELNING:-}" ] && "$UNDER_INSPELNING" "$rot"
  [ -n "${STORNING:-}" ] && "$STORNING" "$rot"
  # Vänta tills spelaren är klar (klippet + väntan + marginal).
  for _ in $(seq 1 $((klipplangd + 20))); do pgrep -x TScribeSpelare >/dev/null || break; sleep 1; done
  sleep 1
  open "tscribe://stoppa?namn=Kedjeprov${HEL_PARAM:-}"
  sleep 1
  if ! vanta_pa "$rot" redo 600; then underkant "$namn" "stoppet nådde inte redo"; avsluta_app; return; fi
  if [ -n "$(falt "$rot" fel)" ]; then underkant "$namn" "felet $(falt "$rot" fel)"; avsluta_app; return; fi
  [ -n "${EFTER_STOPP:-}" ] && "$EFTER_STOPP" "$rot"
  avsluta_app

  mapp="$rot/Transkriberingar/$(date +%Y-%m-%d)_Kedjeprov"
  if [ ! -d "$mapp" ]; then underkant "$namn" "mappen heter inte <datum>_Kedjeprov: $(ls "$rot/Transkriberingar")"; return; fi
  if [ -e "$mapp/inspelning.mov" ]; then underkant "$namn" "inspelning.mov finns kvar"; return; fi
  if [ "$(ls "$mapp" | tr '\n' ' ')" != "ljud.m4a transkript.srt transkript.txt " ]; then underkant "$namn" "mappen innehåller inte ljud.m4a, transkript.txt och transkript.srt och inget annat: $(ls "$mapp" | tr '\n' ' ')"; return; fi
  # Steg 10: senastKlar, inställningen senasteTranskript och notisen.
  if [ "$(falt "$rot" senastKlar)" != "$mapp/transkript.txt" ]; then underkant "$namn" "senastKlar pekar inte på transkript.txt: $(falt "$rot" senastKlar)"; return; fi
  if [ "$(plutil -extract senasteTranskript raw "$rot/installningar.plist" 2>/dev/null)" != "$mapp/transkript.txt" ]; then underkant "$namn" "inställningen senasteTranskript är inte satt under --rot"; return; fi
  if ! tail -n +$((loggrader + 1)) "$HOME/Library/Logs/TScribe/tscribe.log" | grep -q "Notis begärd: Transkriptet är klart / $(basename "$mapp") – 1 minut"; then underkant "$namn" "ingen notis begärd i tscribe.log"; return; fi
  andel="$(verktyg jamfor "$KOD/Tests/Provtexter/${HEL_TEXT:-sv-a}.txt" "$mapp/transkript.txt" | awk '/^ANDEL/ { print $2 }')"
  echo "  $namn: andel felaktiga ord $andel"
  if ! awk -v a="$andel" -v g="$GRANS" 'BEGIN { exit !(a != "" && a <= g) }'; then underkant "$namn" "andelen felaktiga ord $andel är över $GRANS"; return; fi
  if [ -n "${KONTROLL_TEXT:-}" ] && ! "$KONTROLL_TEXT" "$mapp/transkript.txt"; then underkant "$namn" "texten klarade inte fallets kontroll"; return; fi
  m="$(verktyg mat "$mapp/ljud.m4a")"
  l="$(echo "$m" | awk '/^LANGD/ { print $2 }')"
  db="$(echo "$m" | awk '/^LANGD/ { print $6 }')"
  echo "  $namn: klippet $klipplangd s, inspelningen: $m"
  if [ -z "$l" ]; then underkant "$namn" "ljud.m4a går inte att läsa: $m"; return; fi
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

# Kort inspelning av spelaren: spela_in_kort <rot> <klipp> <stoppkommando>. Ger 1 om något inte nåddes.
spela_in_kort() {
  local rot="$1" klipp="$2" stopp="$3"
  starta_spelare "$klipp"
  open "tscribe://spela-in?paket=$SPELARE_ID"
  vanta_pa_nagot "$rot" "spelarIn spelarInOchArbetar" 15 || { pkill -x TScribeSpelare; return 1; }
  sleep "${KORT_SEK:-6}"
  open "$stopp"
  pkill -x TScribeSpelare
}

# Namnen på mapparna (9.1) och Avsluta under inspelning (7.4).
fall_namn() {
  local rot klipp idag t mapp
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  klipp="$(skapa_klipp "$rot" sv-a Alva)"
  idag="$(date +%Y-%m-%d)"
  t="$rot/Transkriberingar"
  if ! starta_app "$rot"; then underkant namn "appen nådde inte redo i provläge"; return; fi

  spela_in_kort "$rot" "$klipp" "tscribe://stoppa?namn=Prov/ett" && vanta_pa "$rot" redo 30 \
    || { underkant namn "inspelningen med namn=Prov/ett gick inte igenom"; avsluta_app; return; }
  if [ ! -f "$t/${idag}_Prov-ett/ljud.m4a" ]; then underkant namn "namn=Prov/ett gav inte ${idag}_Prov-ett: $(ls "$t")"; avsluta_app; return; fi

  spela_in_kort "$rot" "$klipp" "tscribe://stoppa" && vanta_pa "$rot" redo 30 \
    || { underkant namn "inspelningen utan namn gick inte igenom"; avsluta_app; return; }
  mapp="$(ls "$t" | grep -E "^${idag}_[0-9]{2}\.[0-9]{2}( [0-9]+)?$" | head -1)"
  if [ -z "$mapp" ] || [ ! -f "$t/$mapp/ljud.m4a" ]; then underkant namn "utan namn blev det inte <datum>_<TT.MM>: $(ls "$t" | tr '\n' ' ')"; avsluta_app; return; fi
  rm -rf "${t:?}/$mapp"

  spela_in_kort "$rot" "$klipp" "tscribe://avsluta" || { underkant namn "inspelningen före avsluta startade inte"; avsluta_app; return; }
  for _ in $(seq 1 40); do pgrep -x TScribe >/dev/null || break; sleep 0.5; done
  if pgrep -x TScribe >/dev/null; then underkant namn "appen avslutades inte"; pkill -x TScribe; return; fi
  mapp="$(ls "$t" | grep -E "^${idag}_[0-9]{2}\.[0-9]{2}( [0-9]+)?$" | head -1)"
  if [ -z "$mapp" ] || [ ! -f "$t/$mapp/ljud.m4a" ] || [ -e "$t/$mapp/inspelning.mov" ]; then
    underkant namn "avsluta under inspelning lämnade ingen ljud.m4a: $(ls "$t/$mapp" 2>/dev/null | tr '\n' ' ')"; return
  fi
  godkant namn
  rm -rf "$rot"
}

# Bara den inspelade appen kommer med: samtidigt spelar afplay det engelska klippet (14.3).
BARA_ORD=(shopkeepers baker children neighbours river)
storning_afplay() { afplay "$(skapa_klipp "$1" en Samantha)" & }
inga_engelska_ord() {
  local ord
  for ord in "${BARA_ORD[@]}"; do
    if grep -qi "$ord" "$1"; then echo "  bara-appen: ordet $ord från det engelska klippet finns i transkriptet"; return 1; fi
  done
}
fall_bara_appen() {
  local fore=$UNDERKANDA
  STORNING=storning_afplay KONTROLL_TEXT=inga_engelska_ord fall_hel "bara-appen (hel)"
  pkill -x afplay 2>/dev/null
  if [ $UNDERKANDA -eq $fore ]; then godkant bara-appen; else underkant bara-appen "se raden ovan"; fi
}

# avbryt mitt i en transkribering lämnar ljud.m4a men inga transkriptfiler (steg 8).
fall_avbryt() {
  local rot klipp mapp
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  klipp="$(skapa_klipp "$rot" sv-a Alva)"
  if ! starta_app "$rot"; then underkant avbryt "appen nådde inte redo i provläge"; return; fi
  spela_in_kort "$rot" "$klipp" "tscribe://stoppa?namn=Avbryt" || { underkant avbryt "inspelningen startade inte"; avsluta_app; return; }
  for _ in $(seq 1 60); do pgrep -x whisper-cli >/dev/null && break; sleep 0.5; done
  if ! pgrep -x whisper-cli >/dev/null; then underkant avbryt "whisper-cli startade aldrig"; avsluta_app; return; fi
  open "tscribe://avbryt"
  if ! vanta_pa "$rot" redo 30; then underkant avbryt "avbrottet nådde inte redo"; avsluta_app; return; fi
  sleep 1
  if pgrep -x whisper-cli >/dev/null; then underkant avbryt "whisper-cli kör fortfarande"; avsluta_app; return; fi
  avsluta_app
  mapp="$rot/Transkriberingar/$(date +%Y-%m-%d)_Avbryt"
  if [ "$(ls "$mapp" | tr '\n' ' ')" != "ljud.m4a " ]; then underkant avbryt "mappen innehåller inte bara ljud.m4a: $(ls "$mapp" | tr '\n' ' ')"; return; fi
  godkant avbryt
  rm -rf "$rot"
}

# Engelska (steg 11): hela kedjan med det engelska klippet och sprak=en.
fall_engelska() {
  local fore=$UNDERKANDA
  if [ ! -f "$HOME/Library/Application Support/TScribe/Modeller/whisper-large-v3.bin" ]; then
    underkant engelska "den engelska modellen är inte hämtad"; return
  fi
  HEL_TEXT=en HEL_ROST=Samantha HEL_PARAM="&sprak=en" fall_hel "engelska (hel)"
  if [ $UNDERKANDA -eq $fore ]; then godkant engelska; else underkant engelska "se raden ovan"; fi
}

# Ordlistor per bolag (6.4, steg 11). Fyra korta inspelningar i samma rot.
senaste_whisperlogg() { ls -t "$HOME/Library/Logs/TScribe/"whisper-*.log | head -1; }
ordlista_kort() {
  local rot="$1" klipp="$2" param="$3" fore
  fore="$(senaste_whisperlogg)"
  spela_in_kort "$rot" "$klipp" "tscribe://stoppa?$param" || return 1
  sleep 1
  vanta_pa "$rot" redo 120 || return 1
  [ -z "$(falt "$rot" fel)" ] || return 1
  [ "$(senaste_whisperlogg)" != "$fore" ]
}
fall_ordlista() {
  local rot klipp logg lista lang
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  klipp="$(skapa_klipp "$rot" sv-a Alva)"
  lista="Anna Lindqvist, EBITA, Nordenprogrammet"
  if ! starta_app "$rot"; then underkant ordlista "appen nådde inte redo i provläge"; return; fi

  # 1. Med bolag och ordlista: ordlistor.json under --rot, och --prompt i whisper-loggen.
  if ! ordlista_kort "$rot" "$klipp" "namn=O1&bolag=Provbolaget&ordlista=Anna%20Lindqvist,%20EBITA,%20Nordenprogrammet"; then
    underkant ordlista "körning 1 gick inte igenom (fel: $(falt "$rot" fel))"; avsluta_app; return; fi
  if [ "$(plutil -extract bolag.0.namn raw "$rot/ordlistor.json")" != Provbolaget ] \
     || [ "$(plutil -extract bolag.0.ordlista raw "$rot/ordlistor.json")" != "$lista" ]; then
    underkant ordlista "ordlistor.json innehåller inte bolaget och ordlistan"; avsluta_app; return; fi
  logg="$(senaste_whisperlogg)"
  if ! head -1 "$logg" | grep -q -- "--prompt Namn och termer: $lista. --carry-initial-prompt"; then
    underkant ordlista "körning 1: --prompt saknas i $logg"; avsluta_app; return; fi

  # 2. Samma bolag, annan stavning, utan ordlista: den sparade används.
  if ! ordlista_kort "$rot" "$klipp" "namn=O2&bolag=%20provbolaget"; then
    underkant ordlista "körning 2 gick inte igenom"; avsluta_app; return; fi
  if ! head -1 "$(senaste_whisperlogg)" | grep -q -- "--prompt Namn och termer: $lista."; then
    underkant ordlista "körning 2 använde inte den sparade ordlistan"; avsluta_app; return; fi
  if [ "$(plutil -extract bolag raw "$rot/ordlistor.json")" != 1 ]; then
    underkant ordlista "bolaget sparades två gånger"; avsluta_app; return; fi

  # 3. Utan bolag: ingen --prompt.
  if ! ordlista_kort "$rot" "$klipp" "namn=O3"; then underkant ordlista "körning 3 gick inte igenom"; avsluta_app; return; fi
  if head -1 "$(senaste_whisperlogg)" | grep -q -- "--prompt"; then
    underkant ordlista "körning 3 utan bolag har --prompt"; avsluta_app; return; fi

  # 4. En ordlista med verkliga namn och termer, lika lång som gränsen i appen (6.4; 500 tecken efter
  #    mätningen i steg 11): whisper-cli får inte varna att prompten är för lång.
  lang="$(python3 -I -c 'import urllib.parse as u
n = ["Anna Lindqvist","Erik Åkesson","Nordenprogrammet","EBITA","Karin Sjöberg","Västerbotten","Per Hägglund","rörelsemarginal","Lars Öhrström","Kvarnström","Sandvik","Epiroc","organisk tillväxt","Maria Bergqvist","kassaflöde","Johan Fröberg","Skellefteå","nettoskuld","Ulf Ekström","Sörmland","Göran Wikström","utdelningsandel","Lena Ljungqvist","Höganäs","bruttomarginal","Mikael Nyström","Atlas Copco","orderingång"]
s = ", ".join(n)
while len(s) < 1000: s += ", " + s
print(u.quote(s[:500]))')"
  if ! ordlista_kort "$rot" "$klipp" "namn=O4&bolag=Langt&ordlista=$lang"; then
    underkant ordlista "körning 4 gick inte igenom"; avsluta_app; return; fi
  logg="$(senaste_whisperlogg)"
  echo "  ordlista: 500 tecken, $(grep -c 'initial prompt is too long' "$logg") varningar; $(grep -m1 -o 'initial prompt is too long[^)]*)' "$logg")"
  if grep -q 'initial prompt is too long' "$logg"; then
    underkant ordlista "en ordlista på 500 tecken är för lång för modellen: sänk gränsen i 6.4"; avsluta_app; return; fi
  avsluta_app
  godkant ordlista
  rm -rf "$rot"
}

# Inspelning under transkribering (steg 14). Hjälpare: spela in ett helt klipp och stoppa med namn.
spela_in_helt() {
  local rot="$1" klipp="$2" namn="$3" l
  l="$(langd "$klipp")"
  starta_spelare "$klipp" --vanta 3
  open "tscribe://spela-in?paket=$SPELARE_ID"
  vanta_pa_nagot "$rot" "spelarIn spelarInOchArbetar" 15 || { pkill -x TScribeSpelare; return 1; }
  for _ in $(seq 1 $((l + 20))); do pgrep -x TScribeSpelare >/dev/null || break; sleep 1; done
  sleep 1
  open "tscribe://stoppa?namn=$namn"
  sleep 1
}
vanta_pa_nagot() {
  local rot="$1" lagen="$2" sekunder="$3" t l
  for _ in $(seq 1 $((sekunder * 2))); do
    t="$(falt "$rot" tillstand)"
    for l in $lagen; do [ "$t" = "$l" ] && return 0; done
    sleep 0.5
  done
  return 1
}
andel_mot() { verktyg jamfor "$KOD/Tests/Provtexter/$1.txt" "$2" | awk '/^ANDEL/ { print $2 }'; }
inom_grans() { awk -v a="$1" -v g="$GRANS" 'BEGIN { exit !(a != "" && a <= g) }'; }

fall_samtidigt() {
  local rot a b mest=0 vaken_hela=ja n logg da db
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  a="$(skapa_klipp "$rot" sv-a Alva)"; b="$(skapa_klipp "$rot" sv-b Alva)"
  if ! starta_app "$rot"; then underkant samtidigt "appen nådde inte redo i provläge"; return; fi
  logg="$rot/vakt.txt"
  ( while :; do echo "$(pgrep -x whisper-cli | wc -l | tr -d ' ') $(pmset -g assertions | grep -c 'PreventUserIdleSystemSleep named: "TScribe spelar in"')"; sleep 1; done ) > "$logg" &
  local vakt=$!
  spela_in_helt "$rot" "$a" A || { kill $vakt; underkant samtidigt "inspelning A startade inte"; avsluta_app; return; }
  # A transkriberas nu; B spelas in under tiden.
  if [ "$(falt "$rot" tillstand)" != arbetar ]; then echo "  samtidigt: efter stoppet av A är tillståndet $(falt "$rot" tillstand)"; fi
  spela_in_helt "$rot" "$b" B || { kill $vakt; underkant samtidigt "inspelning B startade inte (fel: $(falt "$rot" fel))"; avsluta_app; return; }
  if ! vanta_pa "$rot" redo 600; then kill $vakt; underkant samtidigt "nådde inte redo"; avsluta_app; return; fi
  sleep 2
  kill $vakt
  local klara_a klara_b
  klara_a="$(plutil -extract klara.0 raw "$rot/tillstand.json")"; klara_b="$(plutil -extract klara.1 raw "$rot/tillstand.json")"
  avsluta_app
  mest="$(awk '{ if ($1 > m) m = $1 } END { print m + 0 }' "$logg")"
  # Vakenheten ska finnas från första raden där whisper eller inspelningen syns till sista raden med whisper.
  # Sekunder utan vakenhet mellan den första och den sista sekunden då whisper-cli kördes.
  n="$(awk '{ w[NR] = $1; v[NR] = $2; if ($1 > 0) { if (!f) f = NR; l = NR } } END { for (i = f; i <= l; i++) if (v[i] == 0) t++; print t + 0 }' "$logg")"
  local d; d="$rot/Transkriberingar/$(date +%Y-%m-%d)"
  da="$(andel_mot sv-a "${d}_A/transkript.txt")"; db="$(andel_mot sv-b "${d}_B/transkript.txt")"
  echo "  samtidigt: högst $mest whisper-cli samtidigt; andel A $da, B $db; sekunder utan vakenhet under arbetet $n"
  for m in "${d}_A" "${d}_B"; do
    if [ "$(ls "$m" 2>/dev/null | tr '\n' ' ')" != "ljud.m4a transkript.srt transkript.txt " ]; then underkant samtidigt "$(basename "$m") har inte de tre filerna: $(ls "$m" 2>/dev/null | tr '\n' ' ')"; return; fi
  done
  if [ "$mest" -gt 1 ]; then underkant samtidigt "$mest whisper-cli kördes samtidigt"; return; fi
  if ! inom_grans "$da" || ! inom_grans "$db"; then underkant samtidigt "andelen felaktiga ord är för hög (A $da, B $db)"; return; fi
  if [ "$klara_a" != "${d}_A/transkript.txt" ] || [ "$klara_b" != "${d}_B/transkript.txt" ]; then underkant samtidigt "klara har inte A och B i den ordningen: $klara_a, $klara_b"; return; fi
  if [ "$n" -gt 0 ]; then underkant samtidigt "vakenheten saknades $n sekunder medan något pågick"; return; fi
  if pmset -g assertions | grep -q 'TScribe spelar in'; then underkant samtidigt "vakenheten finns kvar efteråt"; return; fi
  godkant samtidigt
  rm -rf "$rot"
}

# avbryt i kön (steg 14): A transkriberas, B ligger i kön. Först avbryt, sedan avbryt?alla=1.
avbryt_omgang() {
  local rot="$1" a="$2" b="$3" kommando="$4" na="$5" nb="$6"
  spela_in_helt "$rot" "$a" "$na" || return 1
  KORT_SEK=2 spela_in_kort "$rot" "$b" "tscribe://stoppa?namn=$nb" || return 2
  for _ in $(seq 1 40); do [ "$(plutil -extract ko raw "$rot/tillstand.json" 2>/dev/null)" = 2 ] && break; sleep 0.5; done
  [ "$(plutil -extract ko raw "$rot/tillstand.json")" = 2 ] || return 3
  open "$kommando"
  sleep 1
  vanta_pa "$rot" redo 300 || return 4
}
fall_avbryt_i_ko() {
  local rot a b d svar
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  # A är text A och B efter varandra (80 sekunder), så att A fortfarande transkriberas när B läggs i kön.
  a="$rot/klipp-ab.aiff"
  say -v Alva -o "$a" "$(cat "$KOD/Tests/Provtexter/sv-a.txt" "$KOD/Tests/Provtexter/sv-b.txt")"
  b="$(skapa_klipp "$rot" sv-b Alva)"
  d="$rot/Transkriberingar/$(date +%Y-%m-%d)"
  if ! starta_app "$rot"; then underkant avbryt-i-ko "appen nådde inte redo i provläge"; return; fi
  avbryt_omgang "$rot" "$a" "$b" "tscribe://avbryt" A1 B1; svar=$?
  if [ $svar -ne 0 ]; then underkant avbryt-i-ko "första omgången gick inte igenom (steg $svar, tillstånd $(falt "$rot" tillstand))"; avsluta_app; return; fi
  avbryt_omgang "$rot" "$a" "$b" "tscribe://avbryt?alla=1" A2 B2; svar=$?
  if [ $svar -ne 0 ]; then underkant avbryt-i-ko "andra omgången gick inte igenom (steg $svar, tillstånd $(falt "$rot" tillstand))"; avsluta_app; return; fi
  avsluta_app
  if [ "$(ls "${d}_A1" | tr '\n' ' ')" != "ljud.m4a " ]; then underkant avbryt-i-ko "A1 har inte bara ljud.m4a: $(ls "${d}_A1" | tr '\n' ' ')"; return; fi
  if [ "$(ls "${d}_B1" | tr '\n' ' ')" != "ljud.m4a transkript.srt transkript.txt " ]; then underkant avbryt-i-ko "B1 blev inte klar: $(ls "${d}_B1" | tr '\n' ' ')"; return; fi
  for m in A2 B2; do
    if [ "$(ls "${d}_$m" | tr '\n' ' ')" != "ljud.m4a " ]; then underkant avbryt-i-ko "$m har inte bara ljud.m4a: $(ls "${d}_$m" | tr '\n' ' ')"; return; fi
  done
  godkant avbryt-i-ko
  rm -rf "$rot"
}

# Hämtning av den svenska modellen (steg 7). Tar flera minuter första gången; körs bara med sitt namn.
MODELLER="$HOME/Library/Application Support/TScribe/Modeller"
fall_modell() {
  local rot sv en vantad fore efter aterupptog
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  sv="$MODELLER/kb-whisper-large.bin"; en="$MODELLER/whisper-large-v3.bin"
  vantad="$(curl -sIL https://huggingface.co/KBLab/kb-whisper-large/resolve/main/ggml-model.bin | tr -d '\r' | awk 'tolower($1)=="content-length:" { v=$2 } END { print v }')"
  if ! starta_app "$rot"; then underkant modell "appen nådde inte redo i provläge"; return; fi
  open "tscribe://hamta-modell?sprak=sv"
  sleep 2
  if ! vanta_pa "$rot" redo 2700; then underkant modell "hämtningen nådde inte redo (fel: $(falt "$rot" fel))"; avsluta_app; return; fi
  if [ -n "$(falt "$rot" fel)" ]; then underkant modell "hämtningen gav felet $(falt "$rot" fel)"; avsluta_app; return; fi
  if [ ! -f "$sv" ]; then underkant modell "kb-whisper-large.bin finns inte"; avsluta_app; return; fi
  if [ "$(stat -f %z "$sv")" != "$vantad" ]; then underkant modell "storleken $(stat -f %z "$sv") är inte serverns $vantad"; avsluta_app; return; fi
  if ls "$MODELLER"/*.del >/dev/null 2>&1; then underkant modell ".del-fil finns kvar"; avsluta_app; return; fi
  echo "  modell: kb-whisper-large.bin $(stat -f %z "$sv") byte, som serverns Content-Length"

  # Ett andra anrop avbryts efter tio sekunder: ingen färdig fil skapas eller förstörs.
  fore="$(stat -f '%z %m' "$sv")"
  if [ -f "$en" ]; then echo "  modell: den engelska modellen finns redan; avbrottsprovet hoppas över"; else
    open "tscribe://hamta-modell?sprak=en"; sleep 10; open "tscribe://avbryt"
    if ! vanta_pa "$rot" redo 30; then underkant modell "avbrottet nådde inte redo"; avsluta_app; return; fi
    if [ -f "$en" ]; then underkant modell "en färdig engelsk modell skapades trots avbrottet"; avsluta_app; return; fi
    efter="$(stat -f '%z %m' "$sv")"
    if [ "$fore" != "$efter" ]; then underkant modell "den svenska modellen ändrades av avbrottet"; avsluta_app; return; fi
    if ls "$MODELLER"/*.del >/dev/null 2>&1; then underkant modell ".del-fil finns kvar efter avbrottet"; avsluta_app; return; fi
    # Återupptagning (att verifiera i 6.2): starta igen och se om servern fortsätter där den slutade.
    open "tscribe://hamta-modell?sprak=en"; sleep 6; open "tscribe://avbryt"; vanta_pa "$rot" redo 30
    aterupptog="$(grep 'återupptog vid' "$HOME/Library/Logs/TScribe/tscribe.log" | tail -1)"
    echo "  modell: återupptagning: ${aterupptog:-ingen rad om återupptagning i loggen}"
  fi
  avsluta_app
  godkant modell
  rm -rf "$rot"
}

# pmset -g assertions: en rad för TScribe under inspelning och ingen efteråt (avsnitt 4).
VAKEN_UNDER=""; VAKEN_EFTER=""
vaken_under() {
  sleep 2
  local a; a="$(pmset -g assertions)"
  if echo "$a" | grep -q 'PreventUserIdleSystemSleep named: "TScribe spelar in"' \
     && echo "$a" | grep -q 'PreventUserIdleDisplaySleep named: "TScribe spelar in'; then
    VAKEN_UNDER=ja; else VAKEN_UNDER=nej; fi
}
vaken_efter() { sleep 1; pmset -g assertions | grep -c 'TScribe spelar in' >/dev/null && VAKEN_EFTER=ja || VAKEN_EFTER=nej; }
fall_vaken() {
  local fore=$UNDERKANDA
  UNDER_INSPELNING=vaken_under EFTER_STOPP=vaken_efter fall_hel "vaken (hel)"
  if [ $UNDERKANDA -ne $fore ]; then underkant vaken "hel gick inte igenom"; return; fi
  if [ "$VAKEN_UNDER" != ja ]; then underkant vaken "ingen rad för TScribe i pmset under inspelning"; return; fi
  if [ "$VAKEN_EFTER" != nej ]; then underkant vaken "raden för TScribe fanns kvar efter stopp"; return; fi
  godkant vaken
}

# Spela in 20 sekunder, pkill -9, kontrollera filen, starta igen och se att mappen räknas som avbruten.
fall_dodad() {
  local rot klipp mapp m l
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  klipp="$(skapa_klipp "$rot" sv-a Alva)"
  if ! starta_app "$rot"; then underkant dodad "appen nådde inte redo i provläge"; return; fi
  starta_spelare "$klipp" --vanta 3   # så att inspelningen har börjat när talet börjar
  open "tscribe://spela-in?paket=$SPELARE_ID"
  if ! vanta_pa "$rot" spelarIn 15; then underkant dodad "inspelningen startade inte (fel: $(falt "$rot" fel))"; pkill -x TScribeSpelare; avsluta_app; return; fi
  mapp="$(falt "$rot" mapp)"
  sleep 20
  pkill -9 -x TScribe
  pkill -x TScribeSpelare
  sleep 1
  m="$(verktyg mat "$mapp/inspelning.mov")"
  l="$(echo "$m" | awk '/^LANGD/ { print $2 }')"
  echo "  dodad: efter pkill -9: $m"
  if [ -z "$l" ]; then underkant dodad "inspelning.mov går inte att läsa: $m"; return; fi
  if ! awk -v l="$l" 'BEGIN { exit !(l >= 14) }'; then underkant dodad "bara $l s gick att läsa"; return; fi
  if ! starta_app "$rot"; then underkant dodad "appen nådde inte redo efter omstart"; return; fi
  if ! plutil -extract avbrutna json -o - "$rot/tillstand.json" | grep -qF "$(basename "$mapp")"; then
    underkant dodad "mappen fanns inte bland avbrutna efter omstart"; avsluta_app; return
  fi
  # Andra halvan (steg 13): transkribera-avbruten, utan namn, så att mappen behåller sitt namn.
  open "tscribe://transkribera-avbruten"
  sleep 1
  if ! vanta_pa "$rot" redo 300; then underkant dodad "transkribera-avbruten nådde inte redo"; avsluta_app; return; fi
  if [ -n "$(falt "$rot" fel)" ]; then underkant dodad "felet $(falt "$rot" fel)"; avsluta_app; return; fi
  if plutil -extract avbrutna json -o - "$rot/tillstand.json" | grep -qF "$(basename "$mapp")"; then
    underkant dodad "mappen finns kvar bland avbrutna efter transkriberingen"; avsluta_app; return
  fi
  avsluta_app
  if [ "$(ls "$mapp" | tr '\n' ' ')" != "ljud.m4a transkript.srt transkript.txt " ]; then
    underkant dodad "mappen innehåller inte de tre filerna och inget annat: $(ls "$mapp" | tr '\n' ' ')"; return; fi
  andel="$(verktyg jamfor-borjan "$KOD/Tests/Provtexter/sv-a.txt" "$mapp/transkript.txt" | awk '/^ANDEL/ { print $2 }')"
  echo "  dodad: andel felaktiga ord mot facits början $andel"
  if ! awk -v a="$andel" -v g="$GRANS" 'BEGIN { exit !(a != "" && a <= g) }'; then underkant dodad "andelen felaktiga ord $andel är över $GRANS"; return; fi
  godkant dodad
  rm -rf "$rot"
}

# Inställningar under --rot (14.3); appen läser filen på nytt vid varje användning.
satt_installning() { # satt_installning <rot> <nyckel> <värde>
  local f="$1/installningar.plist"
  [ -f "$f" ] || plutil -create xml1 "$f"
  plutil -remove "$2" "$f" 2>/dev/null; plutil -insert "$2" -string "$3" "$f"
}
loggen_efter() { tail -n +$(($1 + 1)) "$HOME/Library/Logs/TScribe/tscribe.log"; }
loggrader() { wc -l < "$HOME/Library/Logs/TScribe/tscribe.log" 2>/dev/null || echo 0; }

# Felfallen i avsnitt 11 som går att framkalla i provläge (steg 15).
fall_fel() {
  local rot klipp idag mapp l antal fore=$UNDERKANDA
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  klipp="$(skapa_klipp "$rot" sv-a Alva)"
  idag="$rot/Transkriberingar/$(date +%Y-%m-%d)"
  printf '#!/bin/sh\nexit 1\n' > "$rot/whisper-fel"; chmod +x "$rot/whisper-fel"
  if ! starta_app "$rot"; then underkant fel "appen nådde inte redo i provläge"; return; fi

  # 1. Appen är inte igång.
  open "tscribe://spela-in?paket=se.eqe.finns-inte"
  vanta_pa "$rot" fel 15
  [ "$(falt "$rot" fel)" = "appenArInteIgang" ] || underkant "fel (appen är inte igång)" "felkoden är $(falt "$rot" fel)"

  # 2. whisper-cli misslyckas: ljud.m4a ligger kvar, ljud-16k.wav tas bort.
  satt_installning "$rot" whisperSokvag "$rot/whisper-fel"
  spela_in_kort "$rot" "$klipp" "tscribe://stoppa?namn=Misslyckad" || underkant "fel (whisper misslyckas)" "inspelningen startade inte"
  vanta_pa "$rot" fel 60
  mapp="${idag}_Misslyckad"
  [ "$(falt "$rot" fel)" = "whisperMisslyckades" ] || underkant "fel (whisper misslyckas)" "felkoden är $(falt "$rot" fel)"
  [ "$(ls "$mapp" 2>/dev/null | tr '\n' ' ')" = "ljud.m4a " ] || underkant "fel (whisper misslyckas)" "mappen innehåller: $(ls "$mapp" 2>/dev/null | tr '\n' ' ')"

  # 3. whisper-cli saknas helt.
  satt_installning "$rot" whisperSokvag "$rot/finns-inte"
  satt_installning "$rot" whisperUtanFastaPlatser 1
  spela_in_kort "$rot" "$klipp" "tscribe://stoppa?namn=Saknas" || underkant "fel (whisper saknas)" "inspelningen startade inte"
  vanta_pa "$rot" fel 60
  mapp="${idag}_Saknas"
  [ "$(falt "$rot" fel)" = "whisperSaknas" ] || underkant "fel (whisper saknas)" "felkoden är $(falt "$rot" fel)"
  [ "$(ls "$mapp" 2>/dev/null | tr '\n' ' ')" = "ljud.m4a " ] || underkant "fel (whisper saknas)" "mappen innehåller: $(ls "$mapp" 2>/dev/null | tr '\n' ' ')"
  plutil -remove whisperSokvag "$rot/installningar.plist"; plutil -remove whisperUtanFastaPlatser "$rot/installningar.plist"

  # 4. Disken är nästan full vid start: ingen inspelning, ingen ny mapp.
  antal="$(ls "$rot/Transkriberingar" | wc -l)"
  satt_installning "$rot" provLedigtUtrymme 999999999
  open "tscribe://spela-in?paket=$SPELARE_ID"
  vanta_pa "$rot" fel 15
  [ "$(falt "$rot" fel)" = "diskNastanFull" ] || underkant "fel (disken vid start)" "felkoden är $(falt "$rot" fel)"
  [ "$(ls "$rot/Transkriberingar" | wc -l)" = "$antal" ] || underkant "fel (disken vid start)" "en mapp skapades ändå"
  satt_installning "$rot" provLedigtUtrymme 1000000000

  # 5. Disken blir full under inspelning: inspelningen stoppas inom 30 sekunder och ljudet är sparat.
  l="$(loggrader)"
  starta_spelare "$klipp"
  open "tscribe://spela-in?paket=$SPELARE_ID"
  if vanta_pa_nagot "$rot" "spelarIn" 15; then
    sleep 3
    satt_installning "$rot" provLedigtUtrymme 199999999
    if vanta_pa "$rot" redo 40; then
      mapp="$(ls -d "$idag"_* 2>/dev/null | grep -v "_Misslyckad\|_Saknas" | tail -1)"
      [ -n "$mapp" ] && [ -f "$mapp/ljud.m4a" ] || underkant "fel (disken under inspelning)" "ljud.m4a saknas: $(ls "$rot/Transkriberingar" | tr '\n' ' ')"
      loggen_efter "$l" | grep -q "Notis begärd: Inspelningen stoppades / Disken är full. Ljudet fram till dess är sparat." \
        || underkant "fel (disken under inspelning)" "ingen notis om full disk"
      falt "$rot" avbrutna | grep -q "$(basename "$mapp")" || plutil -p "$rot/tillstand.json" | grep -q "$(basename "$mapp")" \
        || underkant "fel (disken under inspelning)" "mappen står inte bland de avbrutna"
    else
      underkant "fel (disken under inspelning)" "inspelningen stoppades inte (tillstånd $(falt "$rot" tillstand))"
    fi
  else
    underkant "fel (disken under inspelning)" "inspelningen startade inte"
  fi
  pkill -x TScribeSpelare
  avsluta_app
  if [ $UNDERKANDA -eq $fore ]; then godkant fel; rm -rf "$rot"; fi
}

# Spelaren dödas under inspelning (steg 15, 2.4): strömmen stoppas, eller tystnadsvakten slår till.
fall_spelare_dodad() {
  local rot klipp l utfall
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  klipp="$(skapa_klipp "$rot" sv-a Alva)"
  if ! starta_app "$rot"; then underkant spelare-dodad "appen nådde inte redo i provläge"; return; fi
  l="$(loggrader)"
  starta_spelare "$klipp"
  open "tscribe://spela-in?paket=$SPELARE_ID"
  if ! vanta_pa "$rot" spelarIn 15; then underkant spelare-dodad "inspelningen startade inte"; pkill -x TScribeSpelare; avsluta_app; return; fi
  sleep 5
  pkill -9 -x TScribeSpelare
  utfall=""
  for _ in $(seq 1 60); do
    [ "$(falt "$rot" tillstand)" = "redo" ] && { utfall="strömmen stoppades"; break; }
    [ "$(falt "$rot" tyst)" = "true" ] && { utfall="tystnadsvakten slog till"; break; }
    sleep 0.5
  done
  if [ -z "$utfall" ]; then underkant spelare-dodad "varken stopp eller tystnad inom 30 sekunder"; avsluta_app; return; fi
  echo "  spelare-dodad: $utfall"
  if [ "$utfall" = "strömmen stoppades" ]; then
    if ! loggen_efter "$l" | grep -q "Notis begärd: Inspelningen stoppades / TScribeSpelare avslutades. Ljudet fram till dess är sparat."; then
      underkant spelare-dodad "ingen notis om att spelaren avslutades"; avsluta_app; return
    fi
    if ! ls "$rot"/Transkriberingar/*/ljud.m4a >/dev/null 2>&1; then underkant spelare-dodad "ingen ljud.m4a sparades"; avsluta_app; return; fi
  else
    open "tscribe://stoppa?namn=Dodad"; vanta_pa "$rot" redo 120
  fi
  avsluta_app
  godkant spelare-dodad
  rm -rf "$rot"
}

# Installationskommandot körs igen (steg 17, 10.6): inget av det som ska vara orört ändras, och en
# körning medan appen spelar in stannar med avslutskod 3 utan att röra appen.
fall_installera_igen() {
  local rot klipp krav certs sum lista pid kod mapp i
  krav="$(codesign -d -r- /Applications/TScribe.app 2>&1 | grep designated)"
  certs="$(security find-identity -p codesigning | grep -c '"TScribe Signering"')"
  sum="$(shasum "$HOME/Library/Application Support/TScribe/ordlistor.json" "$HOME/Library/Preferences/se.eqe.tscribe.plist" 2>/dev/null)"
  lista="$(ls -R "$HOME/Transkriberingar" 2>/dev/null)"
  for i in 1 2; do
    if ! "$KOD/skript/installera.sh" >"$TMPDIR/installera-$i.log" 2>&1; then
      underkant installera-igen "körning $i gav fel: $(tail -3 "$TMPDIR/installera-$i.log" | tr '\n' ' ')"; return
    fi
  done
  [ "$(codesign -d -r- /Applications/TScribe.app 2>&1 | grep designated)" = "$krav" ] || { underkant installera-igen "signeringskravet ändrades"; return; }
  [ "$(security find-identity -p codesigning | grep -c '"TScribe Signering"')" = "$certs" ] || { underkant installera-igen "antalet certifikat ändrades"; return; }
  [ "$(shasum "$HOME/Library/Application Support/TScribe/ordlistor.json" "$HOME/Library/Preferences/se.eqe.tscribe.plist" 2>/dev/null)" = "$sum" ] \
    || { underkant installera-igen "ordlistorna eller inställningarna ändrades"; return; }
  [ "$(ls -R "$HOME/Transkriberingar" 2>/dev/null)" = "$lista" ] || { underkant installera-igen "~/Transkriberingar ändrades"; return; }
  [ "$(plutil -extract TScribeCommit raw /Applications/TScribe.app/Contents/Info.plist)" = "$(git -C "$KOD" rev-parse HEAD)" ] \
    || { underkant installera-igen "TScribeCommit är inte kodmappens HEAD"; return; }
  tail -1 "$TMPDIR/installera-2.log" | grep -q "^TScribe är uppdaterad.$" || { underkant installera-igen "andra körningen skrev inte TScribe är uppdaterad."; return; }

  # Tredje körningen, medan appen spelar in.
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  klipp="$(skapa_klipp "$rot" sv-a Alva)"
  if ! starta_app "$rot"; then underkant installera-igen "appen nådde inte redo i provläge"; return; fi
  starta_spelare "$klipp"
  open "tscribe://spela-in?paket=$SPELARE_ID"
  if ! vanta_pa "$rot" spelarIn 15; then underkant installera-igen "inspelningen startade inte"; pkill -x TScribeSpelare; avsluta_app; return; fi
  [ -f "$rot/upptagen" ] || { underkant installera-igen "filen upptagen skrevs inte"; pkill -x TScribeSpelare; avsluta_app; return; }
  pid="$(pgrep -x TScribe)"
  TSCRIBE_UPPTAGEN="$rot/upptagen" "$KOD/skript/installera.sh" >"$TMPDIR/installera-3.log" 2>&1; kod=$?
  if [ $kod -ne 3 ]; then underkant installera-igen "tredje körningen gav avslutskod $kod, inte 3"; pkill -x TScribeSpelare; avsluta_app; return; fi
  [ "$(pgrep -x TScribe)" = "$pid" ] || { underkant installera-igen "appen fick ett nytt process-id"; pkill -x TScribeSpelare; return; }
  sleep 2
  open "tscribe://stoppa?namn=Installera"
  pkill -x TScribeSpelare
  if ! vanta_pa "$rot" redo 120; then underkant installera-igen "inspelningen blev inte klar"; avsluta_app; return; fi
  [ -f "$rot/upptagen" ] && { underkant installera-igen "filen upptagen finns kvar när inget pågår"; avsluta_app; return; }
  avsluta_app
  mapp="$rot/Transkriberingar/$(date +%Y-%m-%d)_Installera"
  [ -s "$mapp/transkript.txt" ] || { underkant installera-igen "inget transkript: $(ls "$mapp" 2>/dev/null | tr '\n' ' ')"; return; }
  godkant installera-igen
  rm -rf "$rot"
  open /Applications/TScribe.app
}

# vanta_falt <rot> <fält> <värde> <sekunder>: väntar tills ett fält i tillstand.json har värdet.
vanta_falt() {
  local i
  for i in $(seq 1 $(($4 * 2))); do [ "$(falt "$1" "$2")" = "$3" ] && return 0; sleep 0.5; done
  return 1
}

# Appen hittar och installerar sin egen uppdatering (steg 18, 10.8–10.9), mot en kopia av kodförrådet.
fall_sjalvuppdatering() {
  local t bar klon arbete rot klipp krav ny pid fore=$UNDERKANDA
  t="$(mktemp -d /tmp/tscribe-sjalv.XXXXXX)"
  bar="$t/kopia.git"; klon="$t/klon"; arbete="$t/arbete"
  krav="$(codesign -d -r- /Applications/TScribe.app 2>&1 | grep designated)"
  # 1. En bar kopia och en klon av den; bygg och installera från klonen.
  git clone -q --bare "$KOD" "$bar" && git clone -q "$bar" "$klon" || { underkant sjalvuppdatering "kopian gick inte att göra"; return; }
  if ! "$klon/skript/bygg.sh" >"$t/bygg-1.log" 2>&1; then underkant sjalvuppdatering "bygget från klonen misslyckades: $(tail -2 "$t/bygg-1.log" | tr '\n' ' ')"; return; fi
  # 2. En tom incheckning i kopian.
  git clone -q "$bar" "$arbete"
  git -C "$arbete" -c user.name=Prov -c user.email=prov@example.invalid commit -q --allow-empty -m "Prov: tom incheckning"
  git -C "$arbete" push -q origin main
  ny="$(git -C "$arbete" rev-parse HEAD)"
  # 3. Kontrollen hittar den.
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
  klipp="$(skapa_klipp "$rot" sv-a Alva)"
  if ! starta_app "$rot"; then underkant sjalvuppdatering "appen nådde inte redo i provläge"; return; fi
  open "tscribe://kontrollera?vad=app"
  vanta_falt "$rot" app.tillganglig "$ny" 60 || { underkant sjalvuppdatering "steg 3: app.tillganglig är '$(falt "$rot" app.tillganglig)', inte $ny"; avsluta_app; return; }
  # 4. Under en inspelning: ingen uppdatering.
  starta_spelare "$klipp"
  open "tscribe://spela-in?paket=$SPELARE_ID"
  vanta_pa "$rot" spelarIn 15 || { underkant sjalvuppdatering "steg 4: inspelningen startade inte"; avsluta_app; return; }
  open "tscribe://uppdatera-app"; sleep 2
  [ "$(falt "$rot" fel)" = upptagen ] || underkant sjalvuppdatering "steg 4: fel är '$(falt "$rot" fel)', inte upptagen"
  [ -z "$(falt "$rot" app.steg)" ] || underkant sjalvuppdatering "steg 4: en uppdatering startade"
  open "tscribe://stoppa?namn=Sjalv1"; pkill -x TScribeSpelare
  vanta_pa_nagot "$rot" "redo fel" 120
  # 5. En inspelning som startar medan den nya versionen byggs skjuter upp bytet.
  pid="$(pgrep -x TScribe)"
  open "tscribe://uppdatera-app"
  vanta_falt "$rot" app.steg uppdaterar 15 || { underkant sjalvuppdatering "steg 5: uppdateringen startade inte (fel '$(falt "$rot" fel)')"; avsluta_app; return; }
  starta_spelare "$klipp"
  open "tscribe://spela-in?paket=$SPELARE_ID"
  vanta_pa_nagot "$rot" "spelarIn spelarInOchArbetar" 15 || { underkant sjalvuppdatering "steg 5: inspelningen startade inte"; avsluta_app; return; }
  vanta_falt "$rot" app.steg "" 600 || { underkant sjalvuppdatering "steg 5: uppdateringen blev aldrig klar"; avsluta_app; return; }
  [ "$(falt "$rot" fel)" = uppdateringUppskjuten ] || underkant sjalvuppdatering "steg 5: fel är '$(falt "$rot" fel)', inte uppdateringUppskjuten"
  [ "$(pgrep -x TScribe)" = "$pid" ] || { underkant sjalvuppdatering "steg 5: appen fick ett nytt process-id"; return; }
  open "tscribe://stoppa?namn=Sjalv2"; pkill -x TScribeSpelare
  vanta_pa_nagot "$rot" "redo fel" 120
  [ -s "$rot/Transkriberingar/$(date +%Y-%m-%d)_Sjalv2/transkript.txt" ] || underkant sjalvuppdatering "steg 5: inspelningen blev inte klar"
  # 6. Nu byts appen.
  open "tscribe://uppdatera-app"
  for _ in $(seq 1 600); do p="$(pgrep -x TScribe)"; [ -n "$p" ] && [ "$p" != "$pid" ] && break; sleep 1; done
  [ -n "$p" ] && [ "$p" != "$pid" ] || { underkant sjalvuppdatering "steg 6: appen startade aldrig om"; return; }
  [ "$(plutil -extract TScribeCommit raw /Applications/TScribe.app/Contents/Info.plist)" = "$ny" ] || underkant sjalvuppdatering "steg 6: den installerade appen är inte den nya versionen"
  [ "$(codesign -d -r- /Applications/TScribe.app 2>&1 | grep designated)" = "$krav" ] || underkant sjalvuppdatering "steg 6: signeringskravet ändrades"
  [ -f "$HOME/Library/Logs/TScribe/uppdatering.log" ] || underkant sjalvuppdatering "steg 6: uppdatering.log saknas"
  # 7. Den nya appen fungerar utan ny behörighetsfråga.
  fall_hel "sjalvuppdatering (hel efter uppdatering)"
  # 8. Tillbaka till den riktiga kodmappen.
  "$KOD/skript/bygg.sh" >"$t/bygg-2.log" 2>&1 || underkant sjalvuppdatering "ombygget från kodmappen misslyckades"
  if [ $UNDERKANDA -eq $fore ]; then godkant sjalvuppdatering; rm -rf "$t" "$rot"; fi
}

# Ett låtsat Homebrew (Tests/Hjalpskript/) under <mapp>, med whisper 1.9.6 som ett skal runt det riktiga.
ny_brew() { "$KOD/Tests/Hjalpskript/ny-brew.sh" "$1" 1.9.6 "${2:-skal}"; }
brewfil() { printf '%s' "$3" > "$1/prov/$2"; }

# whisper-koll (14.3): kontrollen mot Homebrew, och att fel inte syns.
fall_whisper_koll() {
  local rot p brew borjan fore=$UNDERKANDA rader
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"; p="$rot/brew"
  brew="$(ny_brew "$p")"
  brewfil "$p" nasta 9.9.9; brewfil "$p" outdated-sov 30
  satt_installning "$rot" brewSokvag "$brew"
  # (a) Svaret dröjer 30 sekunder; redo ska nås utan att vänta på det.
  borjan=$(date +%s)
  if ! starta_app "$rot" --kontroller; then underkant whisper-koll "(a) appen nådde inte redo"; return; fi
  [ $(( $(date +%s) - borjan )) -le 5 ] || underkant whisper-koll "(a) redo nåddes först efter $(( $(date +%s) - borjan )) s"
  vanta_falt "$rot" whisper.tillganglig 9.9.9 75 || underkant whisper-koll "(a) whisper.tillganglig är '$(falt "$rot" whisper.tillganglig)', inte 9.9.9"
  rm -f "$p/prov/outdated-sov"
  # (b) Avslutskod 1, som utan nätverk.
  brewfil "$p" outdated-kod 1
  rader="$(loggrader)"
  open "tscribe://kontrollera?vad=whisper"; sleep 4
  [ "$(falt "$rot" whisper.tillganglig)" = 9.9.9 ] || underkant whisper-koll "(b) whisper.tillganglig ändrades till '$(falt "$rot" whisper.tillganglig)'"
  [ -z "$(falt "$rot" fel)" ] || underkant whisper-koll "(b) fel är '$(falt "$rot" fel)'"
  loggen_efter "$rader" | grep -q "Kontrollen av whisper misslyckades" || underkant whisper-koll "(b) ingen rad om försöket i tscribe.log"
  # (c) Skräp i svaret.
  rm -f "$p/prov/outdated-kod"; brewfil "$p" outdated-skrap 1
  rader="$(loggrader)"
  open "tscribe://kontrollera?vad=whisper"; sleep 4
  [ "$(falt "$rot" whisper.tillganglig)" = 9.9.9 ] || underkant whisper-koll "(c) whisper.tillganglig ändrades till '$(falt "$rot" whisper.tillganglig)'"
  [ -z "$(falt "$rot" fel)" ] || underkant whisper-koll "(c) fel är '$(falt "$rot" fel)'"
  loggen_efter "$rader" | grep -q "Kontrollen av whisper misslyckades" || underkant whisper-koll "(c) ingen rad om försöket i tscribe.log"
  avsluta_app
  if [ $UNDERKANDA -eq $fore ]; then godkant whisper-koll; rm -rf "$rot"; fi
}

# Väntar tills ingen uppdatering eller kontroll av whisper pågår.
vanta_whisper_klar() {
  local i
  for i in $(seq 1 $(($2 * 2))); do [ -z "$(falt "$1" whisper.steg)" ] && [ -n "$(falt "$1" whisper.kontroll)" ] && return 0; sleep 0.5; done
  return 1
}
uppdatera_whisper() { # uppdatera_whisper <rot>: startar och väntar tills gången är klar
  open "tscribe://uppdatera-whisper"; sleep 1
  for _ in $(seq 1 20); do [ -n "$(falt "$1" whisper.steg)" ] && break; sleep 0.5; done
  vanta_whisper_klar "$1" 300
}
installning() { plutil -extract "$2" raw "$1/installningar.plist" 2>/dev/null || true; }
WU_BREW=""; WU_RESERV=""
wu_installningar() { satt_installning "$1" brewSokvag "$WU_BREW"; [ -n "$WU_RESERV" ] && satt_installning "$1" whisperReserv "$WU_RESERV"; }

# whisper-uppdatering (14.3): gången i 6.7 mot ett låtsat brew.
fall_whisper_uppdatering() {
  local rot p brew klipp idag n fore=$UNDERKANDA vantade
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"; p="$rot/brew-ab"
  klipp="$(skapa_klipp "$rot" sv-a Alva)"; idag="$rot/Transkriberingar/$(date +%Y-%m-%d)"
  brew="$(ny_brew "$p")"
  satt_installning "$rot" brewSokvag "$brew"
  if ! starta_app "$rot"; then underkant whisper-uppdatering "appen nådde inte redo"; return; fi
  # (a) Till ett skal runt den riktiga.
  brewfil "$p" nasta 9.9.10; brewfil "$p" nasta-typ skal
  uppdatera_whisper "$rot" || underkant whisper-uppdatering "(a) gången blev aldrig klar"
  [ "$(falt "$rot" whisper.kontroll)" = godkand ] || underkant whisper-uppdatering "(a) kontrollen är '$(falt "$rot" whisper.kontroll)'"
  [ -z "$(installning "$rot" whisperReserv)" ] || underkant whisper-uppdatering "(a) whisperReserv är satt"
  grep -q "^cleanup" "$p/prov/anrop.log" || underkant whisper-uppdatering "(a) cleanup anropades inte"
  # (b) Till en utan --output-srt; den gamla finns kvar.
  brewfil "$p" nasta 9.9.11; brewfil "$p" nasta-typ utan-srt
  uppdatera_whisper "$rot" || underkant whisper-uppdatering "(b) gången blev aldrig klar"
  [ "$(falt "$rot" whisper.kontroll)" = reserv ] || underkant whisper-uppdatering "(b) kontrollen är '$(falt "$rot" whisper.kontroll)'"
  WU_RESERV="$(installning "$rot" whisperReserv)"
  [ "$WU_RESERV" = "$p/Cellar/whisper.cpp/9.9.10/bin/whisper-cli" ] || underkant whisper-uppdatering "(b) whisperReserv är '$WU_RESERV'"
  avsluta_app
  n=$UNDERKANDA
  WU_BREW="$brew" FORE_START=wu_installningar fall_hel "whisper-uppdatering (b, hel med reserven)"
  [ $UNDERKANDA -eq $n ] || underkant whisper-uppdatering "(b) hel gick inte igenom med reserven"
  WU_RESERV=""
  # (c) Som (b), men den gamla är borta: ett nytt prefix.
  p="$rot/brew-c"; brew="$(ny_brew "$p")"
  satt_installning "$rot" brewSokvag "$brew"; plutil -remove whisperReserv "$rot/installningar.plist" 2>/dev/null
  brewfil "$p" nasta 9.9.12; brewfil "$p" nasta-typ utan-srt; brewfil "$p" gamla-bort 1
  if ! starta_app "$rot"; then underkant whisper-uppdatering "(c) appen nådde inte redo"; return; fi
  uppdatera_whisper "$rot" || underkant whisper-uppdatering "(c) gången blev aldrig klar"
  [ "$(falt "$rot" whisper.kontroll)" = underkand ] || underkant whisper-uppdatering "(c) kontrollen är '$(falt "$rot" whisper.kontroll)'"
  spela_in_kort "$rot" "$klipp" "tscribe://stoppa?namn=Underkand" || underkant whisper-uppdatering "(c) inspelningen startade inte"
  vanta_pa "$rot" fel 120
  [ "$(falt "$rot" fel)" = whisperMisslyckades ] || underkant whisper-uppdatering "(c) fel är '$(falt "$rot" fel)', inte whisperMisslyckades"
  [ -f "${idag}_Underkand/ljud.m4a" ] || underkant whisper-uppdatering "(c) ljud.m4a saknas"
  # (d) upgrade ger avslutskod 1: ett nytt prefix med ett fungerande skal.
  p="$rot/brew-d"; brew="$(ny_brew "$p")"; satt_installning "$rot" brewSokvag "$brew"
  brewfil "$p" nasta 9.9.13; brewfil "$p" upgrade-kod 1
  uppdatera_whisper "$rot" || underkant whisper-uppdatering "(d) gången blev aldrig klar"
  [ "$(falt "$rot" fel)" = whisperUppdateringMisslyckades ] || underkant whisper-uppdatering "(d) fel är '$(falt "$rot" fel)'"
  [ "$(falt "$rot" whisper.kontroll)" = godkand ] || underkant whisper-uppdatering "(d) kontrollen är '$(falt "$rot" whisper.kontroll)'"
  rm -f "$p/prov/upgrade-kod"
  # (e) Under en inspelning.
  : > "$p/prov/anrop.log"
  starta_spelare "$klipp"
  open "tscribe://spela-in?paket=$SPELARE_ID"
  vanta_pa_nagot "$rot" "spelarIn spelarInOchArbetar" 15 || underkant whisper-uppdatering "(e) inspelningen startade inte"
  open "tscribe://uppdatera-whisper"; sleep 2
  [ "$(falt "$rot" fel)" = upptagen ] || underkant whisper-uppdatering "(e) fel är '$(falt "$rot" fel)', inte upptagen"
  grep -q "^upgrade" "$p/prov/anrop.log" && underkant whisper-uppdatering "(e) upgrade anropades"
  open "tscribe://stoppa?namn=UnderInspelning"; pkill -x TScribeSpelare
  vanta_pa_nagot "$rot" "redo fel" 180
  # (f) upgrade sover 20 sekunder; under tiden en kort inspelning.
  brewfil "$p" upgrade-sov 20; brewfil "$p" nasta-typ skal
  open "tscribe://uppdatera-whisper"
  vanta_falt "$rot" whisper.steg uppdaterar 10 || underkant whisper-uppdatering "(f) uppdateringen startade inte (fel '$(falt "$rot" fel)')"
  # Spelaren väntar 3 sekunder innan klippet börjar, så att inspelningen får med början (som i hel).
  starta_spelare "$klipp" --vanta 3
  open "tscribe://spela-in?paket=$SPELARE_ID"
  vanta_pa_nagot "$rot" "spelarIn spelarInOchArbetar" 10 || underkant whisper-uppdatering "(f) inspelningen startade inte genast"
  sleep 11; open "tscribe://stoppa?namn=Vantar"; pkill -x TScribeSpelare
  vantade=nej
  for _ in $(seq 1 120); do
    [ -z "$(falt "$rot" whisper.steg)" ] && break
    plutil -extract ko json -o - "$rot/tillstand.json" 2>/dev/null | grep -q '"steg":"vantar"' && vantade=ja
    plutil -extract ko json -o - "$rot/tillstand.json" 2>/dev/null | grep -qE '"steg":"(forbereder|transkriberar)"' && { underkant whisper-uppdatering "(f) jobbet startade medan whisper uppdaterades"; break; }
    sleep 0.5
  done
  [ "$vantade" = ja ] || underkant whisper-uppdatering "(f) jobbet stod aldrig som vantar"
  vanta_pa_nagot "$rot" "redo fel" 300
  [ -s "${idag}_Vantar/transkript.txt" ] || underkant whisper-uppdatering "(f) transkriptet saknas"
  andel="$(verktyg jamfor-borjan "$KOD/Tests/Provtexter/sv-a.txt" "${idag}_Vantar/transkript.txt" | awk '/^ANDEL/ { print $2 }')"
  echo "  whisper-uppdatering (f): andel felaktiga ord mot facits början $andel"
  inom_grans "$andel" || underkant whisper-uppdatering "(f) andelen felaktiga ord $andel är över $GRANS"
  avsluta_app
  if [ $UNDERKANDA -eq $fore ]; then godkant whisper-uppdatering; rm -rf "$rot"; fi
}

FALL=("$@")
[ ${#FALL[@]} -eq 0 ] && FALL=(hel engelska ordlista samtidigt avbryt-i-ko bara-appen avbryt namn ombyggd vaken dodad fel spelare-dodad installera-igen sjalvuppdatering whisper-koll whisper-uppdatering)
for f in "${FALL[@]}"; do
  case "$f" in
    hel) fall_hel ;;
    ombyggd) fall_ombyggd ;;
    namn) fall_namn ;;
    bara-appen) fall_bara_appen ;;
    avbryt) fall_avbryt ;;
    engelska) fall_engelska ;;
    ordlista) fall_ordlista ;;
    samtidigt) fall_samtidigt ;;
    avbryt-i-ko) fall_avbryt_i_ko ;;
    vaken) fall_vaken ;;
    modell|modell-saknas) fall_modell ;;
    dodad) fall_dodad ;;
    fel) fall_fel ;;
    spelare-dodad) fall_spelare_dodad ;;
    installera-igen) fall_installera_igen ;;
    sjalvuppdatering) fall_sjalvuppdatering ;;
    whisper-koll) fall_whisper_koll ;;
    whisper-uppdatering) fall_whisper_uppdatering ;;
    *) underkant "$f" "okänt fall" ;;
  esac
done

echo
printf '%s\n' "${RESULTAT[@]}"
[ $UNDERKANDA -eq 0 ]
