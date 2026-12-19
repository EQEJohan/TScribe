# TScribe

TScribe är en app i menyraden på Mac. Den spelar in ljudet från webbläsaren och gör text av det, lokalt på datorn.

## Installera på en ny dator

Du behöver: en Mac med Apple Silicon (M1 eller senare) och macOS 14 eller senare, ett konto på datorn som får administrera den, ditt GitHub-konto, cirka 10 GB ledigt utrymme och ungefär en halvtimme.

1. Öppna Terminal (cmd-mellanslag, skriv Terminal, tryck Retur).
2. Klistra in hela raden nedan och tryck Retur.

   ```
   /bin/bash -c 'set -e; [ "$(uname -m)" = arm64 ] || { echo "TScribe kräver en Mac med Apple Silicon."; exit 1; }; K="$HOME/Library/Application Support/TScribe/Kod"; if [ ! -d "$K/.git" ]; then [ -x /opt/homebrew/bin/brew ] || /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"; eval "$(/opt/homebrew/bin/brew shellenv)"; command -v gh >/dev/null || brew install gh; gh auth status --hostname github.com >/dev/null 2>&1 || gh auth login --hostname github.com --git-protocol https --web; mkdir -p "$(dirname "$K")"; gh repo clone EQEJohan/TScribe "$K"; fi; exec /bin/bash "$K/skript/installera.sh"'
   ```

3. Svara på det som kommandot frågar om:
   - **Datorns lösenord**, när Homebrew installeras. Inget syns medan du skriver. Tryck Retur när Homebrew ber dig bekräfta.
   - **Inloggning på GitHub.** Terminal visar en kod på åtta tecken. Tryck Retur, logga in på GitHub i webbläsaren som öppnas, skriv in koden och godkänn.
   - **Nyckelringen** kan fråga om codesign får använda nyckeln TScribe Signering. Skriv datorns lösenord och välj Tillåt alltid.
4. När Terminal skriver `TScribe är installerad.` finns en vågformsikon i menyraden.
5. Välj **Hämta språkmodellen för svenska** i menyn. Det är 3,1 GB och görs en gång per dator.
6. Starta något med ljud i Safari och välj **Spela in från Safari**. macOS frågar en gång om TScribe får spela in skärm och systemljud: öppna Systeminställningar när frågan kommer, slå på TScribe och starta om appen. macOS frågar också en gång om notiser: tillåt dem.

Om något avbryts: kör raden igen. Den hoppar över det som redan är gjort och rör aldrig dina transkript, ordlistor eller inställningar.

## Uppdatera

- **Appen.** När en ny version finns visas **Uppdatera TScribe** i menyn. Välj den när du inte spelar in. Appen byggs om på datorn och startar om av sig själv efter ett par minuter. Det går lika bra att köra raden ovan igen.
- **whisper.** När Homebrew har en nyare version visas **Uppdatera whisper** i menyn. Välj den när du inte spelar in.

Behörigheten att spela in behöver inte ges på nytt efter en uppdatering.

## Bra att veta

- Transkript, ordlistor, inställningar och språkmodeller finns på varje dator för sig. Ingenting synkas mellan datorerna.
- Ta inte bort certifikatet TScribe Signering i Nyckelhanterare. Då frågar macOS om inspelningsbehörigheten igen efter nästa uppdatering.
- Inställningar… i menyn visar vilken version av appen och av whisper som är installerad, och när appen senast kunde söka efter uppdateringar.
- Hur appen är byggd står i `docs/design.md`.
