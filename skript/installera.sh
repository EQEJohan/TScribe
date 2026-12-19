#!/bin/bash
# Installerar eller uppdaterar TScribe på den här datorn (avsnitt 10.6). Körs från den kodmapp det
# ligger i. Varje punkt kontrollerar först och gör något bara om det behövs, så det är ofarligt att
# köra skriptet igen. Rör aldrig ~/Transkriberingar, ordlistorna, inställningarna, modellerna eller
# behörigheterna, och skapar aldrig om certifikatet.
#
#   --torrkorning  gör ingenting; skriver en rad per punkt, "finns" eller "skulle göras"
#   --fran-appen   startat från menyraden Uppdatera TScribe (10.9): inget som kräver en människa
#                  vid Terminal; saknas något avslutas skriptet med en kod (avsnitt 11)
#
# Avslutskoder: 0 klart, 3 appen var upptagen, 4 egna ändringar eller inte main (bara --fran-appen),
# 5 något saknas som kräver Terminal (bara --fran-appen), 6 koden kunde inte hämtas, annat: bygget.
set -uo pipefail

TORR=0
FRAN_APPEN=0
for a in "$@"; do
  case "$a" in
    --torrkorning) TORR=1 ;;
    --fran-appen) FRAN_APPEN=1 ;;
    *) echo "Okänd flagga: $a" >&2; exit 2 ;;
  esac
done

KOD="$(cd "$(dirname "$0")/.." && pwd)"
cd "$KOD"
SKRIPT="$KOD/skript/installera.sh"
UPPTAGEN="${TSCRIBE_UPPTAGEN:-$HOME/Library/Application Support/TScribe/upptagen}"
export GIT_TERMINAL_PROMPT=0
[ -x /opt/homebrew/bin/brew ] && eval "$(/opt/homebrew/bin/brew shellenv)"
FANNS_APPEN=0
[ -d /Applications/TScribe.app ] && FANNS_APPEN=1

# punkt <nr> <vad> finns|gor: i torrkörning skrivs raden och 1 returneras när något skulle göras.
punkt() {
  if [ $TORR -eq 1 ]; then
    if [ "$3" = finns ]; then echo "$1 $2: finns"; else echo "$1 $2: skulle göras"; fi
  fi
  [ "$3" = finns ]
}
# Behöver en människa: med --fran-appen avslutas skriptet med koden.
behover_terminal() { [ $FRAN_APPEN -eq 1 ] && { echo "$1" >&2; exit "$2"; }; return 0; }

appen_upptagen() {
  [ -f "$UPPTAGEN" ] || return 1
  local pid
  pid="$(tr -dc '0-9' < "$UPPTAGEN")"
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

# 1. Apple Silicon och macOS 14 eller senare.
if [ "$(uname -m)" = arm64 ] && [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ]; then
  punkt 1 "Mac och macOS" finns
else
  echo "TScribe kräver en Mac med Apple Silicon och macOS 14 eller senare."; exit 1
fi

# 2. Appen spelar inte in och transkriberar inte.
if appen_upptagen; then
  punkt 2 "appen är ledig" gor || true
  if [ $TORR -eq 0 ]; then
    echo "TScribe spelar in eller transkriberar. Vänta tills det är klart och kör kommandot igen."; exit 3
  fi
else
  punkt 2 "appen är ledig" finns
fi

# 3. Homebrew.
if [ -x /opt/homebrew/bin/brew ]; then
  punkt 3 Homebrew finns
elif punkt 3 Homebrew gor || [ $TORR -eq 1 ]; then :
else
  behover_terminal "Homebrew saknas." 5
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || exit 1
  eval "$(/opt/homebrew/bin/brew shellenv)"
fi

# 4. Kommandoradsverktygen.
if xcode-select -p >/dev/null 2>&1 && swift --version >/dev/null 2>&1; then
  punkt 4 kommandoradsverktygen finns
elif punkt 4 kommandoradsverktygen gor || [ $TORR -eq 1 ]; then :
else
  behover_terminal "Kommandoradsverktygen saknas." 5
  xcode-select --install
  echo "Installera kommandoradsverktygen i rutan som öppnades och kör sedan kommandot igen."; exit 1
fi

# 5. whisper-cpp. En version som finns uppgraderas inte här (6.7).
if command -v brew >/dev/null && [ -n "$(brew list --versions whisper-cpp 2>/dev/null)" ]; then
  punkt 5 whisper-cpp finns
elif punkt 5 whisper-cpp gor || [ $TORR -eq 1 ]; then :
else
  behover_terminal "whisper-cpp saknas." 5
  brew install whisper-cpp || exit 1
fi

# 6. Kodförrådet går att nå utan att git frågar efter något.
if git ls-remote origin >/dev/null 2>&1; then
  punkt 6 "inloggning på GitHub" finns
elif punkt 6 "inloggning på GitHub" gor || [ $TORR -eq 1 ]; then :
else
  behover_terminal "Kodförrådet går inte att nå." 6
  command -v gh >/dev/null || brew install gh || exit 1
  gh auth login --hostname github.com --git-protocol https --web || exit 6
  gh auth setup-git --hostname github.com || exit 6
  git ls-remote origin >/dev/null 2>&1 || { echo "Koden kunde inte hämtas."; exit 6; }
fi

# 7. Ny kod, bara framåt och aldrig över egna ändringar.
if [ "$(git rev-parse --abbrev-ref HEAD)" = main ] && [ -z "$(git status --porcelain)" ]; then
  if punkt 7 "hämta ny kod" gor || [ $TORR -eq 1 ]; then :
  else
    fore="$(git hash-object "$SKRIPT")"
    git pull --quiet --ff-only origin main || { echo "Koden kunde inte hämtas."; exit 6; }
    if [ "$(git hash-object "$SKRIPT")" != "$fore" ]; then exec /bin/bash "$SKRIPT" "$@"; fi
  fi
else
  punkt 7 "hämta ny kod" finns || true
  if [ $TORR -eq 0 ]; then
    behover_terminal "Kodmappen har egna ändringar eller står inte på main." 4
    echo "Kodmappen har egna ändringar – bygger det som finns."
  fi
fi

# 8. Certifikatet. Ett certifikat som finns skapas aldrig om (10.2).
if security find-identity -p codesigning | grep -q '"TScribe Signering"'; then
  punkt 8 certifikatet finns
elif punkt 8 certifikatet gor || [ $TORR -eq 1 ]; then :
else
  behover_terminal "Certifikatet saknas." 5
  "$KOD/skript/skapa-certifikat.sh" || exit 1
fi

# 9. Bygg, signera och byt appen (10.9): den installerade rörs först när bygget har lyckats.
if [ $TORR -eq 1 ]; then
  echo "9 bygga och installera appen: skulle göras"
  echo "10 avslutningstexten: skulle göras"
  exit 0
fi
TSCRIBE_UPPTAGEN="$UPPTAGEN" "$KOD/skript/bygg.sh" --forsiktigt
kod=$?
if [ $kod -ne 0 ]; then
  [ $kod -eq 3 ] && echo "TScribe spelar in eller transkriberar. Vänta tills det är klart och kör kommandot igen."
  exit $kod
fi

# 10. Avslutningstexten.
if [ $FANNS_APPEN -eq 1 ]; then
  echo "TScribe är uppdaterad."
else
  cat <<'TEXT'
TScribe är installerad.
Det som återstår görs i appen, en gång på den här datorn:
  1. Välj Hämta språkmodellen för svenska i menyn (3,1 GB).
  2. Välj Spela in från Safari. macOS frågar om TScribe får spela in skärm och systemljud.
     Slå på TScribe i Systeminställningar och starta om appen.
  3. Tillåt notiser när macOS frågar.
TEXT
fi
exit 0
