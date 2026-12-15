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
  local namn="${1:-hel}" rot klipp klipplangd mapp m l db loggrader
  rot="$(mktemp -d /tmp/tscribe-prov.XXXXXX)"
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
  vanta_pa "$rot" spelarIn 15 || { pkill -x TScribeSpelare; return 1; }
  sleep 6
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

FALL=("$@")
[ ${#FALL[@]} -eq 0 ] && FALL=(hel engelska ordlista bara-appen avbryt namn ombyggd vaken dodad)
for f in "${FALL[@]}"; do
  case "$f" in
    hel) fall_hel ;;
    ombyggd) fall_ombyggd ;;
    namn) fall_namn ;;
    bara-appen) fall_bara_appen ;;
    avbryt) fall_avbryt ;;
    engelska) fall_engelska ;;
    ordlista) fall_ordlista ;;
    vaken) fall_vaken ;;
    modell) fall_modell ;;
    dodad) fall_dodad ;;
    *) underkant "$f" "okänt fall" ;;
  esac
done

echo
printf '%s\n' "${RESULTAT[@]}"
[ $UNDERKANDA -eq 0 ]
