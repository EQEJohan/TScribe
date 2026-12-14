# TScribe – instruktioner för sessionen som bygger

TScribe är en Mac-app i menyraden som spelar in ljudet från webbläsaren och transkriberar det
lokalt med whisper.cpp. Hela designen står i `docs/design.md`. Läs den i sin helhet innan du
skriver något. Den här filen säger hur du arbetar; designen säger vad som ska byggas.

Du är en lokal Claude Code-session på ägarens Mac. Du skriver all kod och kör testerna här.
Ingen molnsession bygger, och ingen annan granskar det du checkar in.

## Arbetsgång

1. Följ avsnitt 15, Byggsteg, i nummerordning: steg 0 till steg 16, därefter steg 17 till 20.
   Hoppa över Extrasteg A om inte steg 3 visar att Safaris ljud inte kommer med.
2. Ta reda på var bygget står innan du börjar: `git log --oneline` visar vilka steg som är
   incheckade ("Steg N: ..."). Fortsätt med nästa.
3. Ett steg är klart när dess automatiska test går igenom tillsammans med alla tidigare stegs
   tester. Gå inte vidare med ett test som faller.
4. Checka in och pusha till `main` efter varje steg, med stegets nummer först i meddelandet:
   `Steg 3: fångst av ljud från Safari, och provläget`. Ägaren följer bygget genom de
   incheckningarna.
5. Bygg och kör alltid med `skript/bygg.sh`. Starta aldrig appen med `swift run` eller direkt
   ur Xcode: då hamnar behörigheter och notiser på fel identitet.

## Ägaren

- Fråga ägaren bara om det som står på stegets rad "Ägaren behövs för": klick, lösenord och
  manuella prov. Samla det i början av steget och säg exakt vad som ska göras och var.
- Allt annat avgör du själv. Skriv ett val som inte står i designen under rubriken
  "Avvikelser" sist i `docs/design.md`, med vad du valde och varför.
- Öppna varje fråga med en eller två meningar i klartext om vad som står på spel för den som
  använder appen. Filnamn och detaljer kommer efteråt, om de behövs.
- När du stannar, efter ett steg eller för att du behöver ägaren, svara med en rad per steg:
  `Steg N OK`, `Steg N FEL` med vad som hände, eller `Steg N väntar på dig` med vad som behövs.

## Designen

- Det som är märkt "att verifiera på Macen" kontrollerar du i det steg där det nämns:
  KB-Whispers filnamn och storlek på Hugging Face, Homebrew-paketet `whisper-cpp`, röster för
  `say`, och hur macOS faktiskt beter sig. Skriv in utfallet i `docs/design.md` och checka in
  det tillsammans med stegets kod.
- Avvik från designen bara när något inte fungerar som den säger. Följ då reservvägen som står
  intill, om det finns en, och skriv in avvikelsen under "Avvikelser".
- Ändra inte ägarens beslut: Safari som standard, KB-Whisper large för svenska och Whisper
  large-v3 för engelska, en ordlista per bolag, eget certifikat, inspelning under
  transkribering, privat repo, och att varje dator bygger appen själv. Verkar ett av dem
  omöjligt, stanna och säg det.
- Alla texter som användaren ser står ordagrant i designen. Använd dem som de står.

## Gör aldrig

- Ta bort, hoppa över eller försvaga ett test för att få grönt.
- Checka in modeller, ljudfiler, certifikat, nycklar eller lösenord.
- Skicka ljud eller text från en inspelning någonstans. Nätet används bara för modellfiler,
  Homebrew och git.
- Röra ägarens riktiga mappar i testerna (`~/Transkriberingar`, ordlistorna, inställningarna).
  Testerna kör i provläget, som skriver i en tillfällig mapp.
- Skriva om historiken på `main` (ingen force-push, ingen rebase av pushade incheckningar).
- Bygga något som står under "Ingår inte" i designen.
