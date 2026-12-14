# TScribe – design

TScribe är en liten Mac-app i menyraden. Den spelar in ljudet från webbläsaren medan du lyssnar på en sändning och transkriberar hela inspelningen lokalt med KB-Whisper när du stoppar. Det här dokumentet beskriver hur appen ska byggas, steg för steg, i en lokal session på en Mac. Ingen kod finns ännu.

## Så läser du dokumentet

Dokumentet skrevs i en molnsession utan macOS. Påståenden om API:er, flaggor och filnamn har kontrollerats mot källor där det gick:

- **whisper.cpp**: `examples/cli/cli.cpp`, `src/whisper.cpp`, `models/download-ggml-model.sh` och `README.md` på grenen `master` i `ggml-org/whisper.cpp`, lästa 2026-12-14.
- **Apples dokumentation**: sidorna för de API:er som nämns, lästa samma dag. Lägsta macOS-version står inom parentes efter API-namnet när den är hämtad därifrån.

Allt annat är märkt **(att verifiera på Macen)**. Det gäller bland annat allt om Hugging Face och Homebrew, som inte gick att nå, och allt om hur macOS faktiskt beter sig. Varje sådan punkt har ett byggsteg där den prövas. Om en punkt visar sig vara fel: följ reservvägen som står intill, och rätta dokumentet.

## 1. Översikt

Flödet för användaren:

1. Du startar sändningen i Safari och väljer **Spela in från Safari** i menyn.
2. Ikonen får en röd prick och menyn visar hur länge inspelningen har pågått.
3. Du väljer **Stoppa och transkribera…**, anger ett namn om du vill och bekräftar.
4. En notis kommer när texten är klar. Ett klick på notisen öppnar texten.
5. **Senaste transkript** öppnar den senaste texten igen.

Inne i appen går ljudet den här vägen:

```
Safari ──ScreenCaptureKit──▶ AVAssetWriter ──▶ inspelning.mov   (fragmenterad, tål krasch)
                                                    │  vid stopp
                                                    ├──▶ ljud.m4a        (ompackning utan omkodning)
                                                    └──▶ ljud-16k.wav    (16 kHz mono, tillfällig)
                                                              │
                                              whisper-cli ◀───┘
                                                    │
                                     transkript.txt + transkript.srt ──▶ notis
```

Grunddata:

| | |
|---|---|
| Appnamn | TScribe |
| Paket-id | `se.eqe.tscribe` |
| Lägsta macOS | 14.0 (se avsnitt 2.3) |
| Arkitektur | arm64 |
| Språk i gränssnittet | Svenska, hårdkodade strängar |
| Sandlåda | Nej |
| Nätverk | Bara för att hämta modellfiler från huggingface.co |

## 2. Ljudfångst

### 2.1 De två alternativen

| | ScreenCaptureKit | Core Audios processtappar |
|---|---|---|
| Lägsta macOS | 13.0 för ljud (`SCStreamConfiguration.capturesAudio`, `SCStreamOutputType.audio`) | 14.2 (`AudioHardwareCreateProcessTap`, `NSAudioCaptureUsageDescription`) |
| Behörighet | Inspelning av skärm och systemljud. Samma behörighet som för att filma skärmen, fast appen bara använder ljudet. | Enbart inspelning av systemljud. Kräver nyckeln `NSAudioCaptureUsageDescription` i Info.plist. Frågan kommer första gången inspelningen startar. |
| Återkommande påminnelse | macOS 15 och senare påminner med jämna mellanrum (omkring en gång i månaden) om att appen kan spela in skärm och ljud, och du får bekräfta på nytt **(att verifiera på Macen)**. Undantaget `com.apple.developer.persistent-content-capture` (macOS 14.4) ges bara till VNC-appar efter ansökan hos Apple och är inte aktuellt. | Ingen känd påminnelse **(att verifiera på Macen)**. |
| Urval av ljud | Per app: `SCContentFilter(display:including:exceptingWindows:)` (12.3). Systemet räknar själv in appens hjälpprocesser **(att verifiera på Macen)**. | Per process. Safari spelar upp ljud i en hjälpprocess (visas som ”Safari Grafik och media”, paket-id troligen `com.apple.WebKit.GPU`), inte i huvudprocessen **(att verifiera på Macen)**. Appen måste själv hitta rätt processer och bygga om tappen när de startas om. På macOS 26 finns `CATapDescription.bundleIDs` och `isProcessRestoreEnabled`, som förenklar detta. |
| Dokumentation | God. Många exempel. | Tunn: en exempelsida hos Apple (”Capturing system audio with Core Audio taps”) och i övrigt rubriker utan text. |
| Kod | Cirka 100 rader. Ljudet kommer som `CMSampleBuffer` och kan skickas rakt till `AVAssetWriter`. | Cirka 300 rader. Tapp, aggregerad enhet, IO-procedur, egen omvandling till `CMSampleBuffer` eller `AVAudioFile`. |
| Biverkan | Systemet visar sin inspelningssymbol i menyraden under inspelning **(att verifiera på Macen)**. Strömmen kräver en skärm i filtret, så en bild på 2×2 punkter fångas och kastas. | Ingen bild fångas. |

Ingen av dem spelar in mikrofonen. Ingen av dem kan skilja på flikar: allt ljud från appen kommer med.

### 2.2 Rekommendation

**Bygg med ScreenCaptureKit.** Skälen:

- Den hanterar Safaris hjälpprocesser utan egen kod. En tapp som missar rätt process ger en tyst inspelning, och det är det dyraste felet appen kan göra.
- Den är väl dokumenterad, och ljudet kommer i ett format som passar skrivningen till fil direkt.
- Den fungerar från macOS 13, så valet beror inte på vilken version Macen har.

Priset är den tyngre behörigheten och, på macOS 15 och senare, den återkommande påminnelsen. Påminnelsen är systemets egen och går inte att stänga av för en app utan Apples undantag. Den är en annan sak än kravet att frågan inte ska komma tillbaka efter varje ombyggnad; det kravet löses av signeringen (avsnitt 10).

**Fångsten ligger bakom ett protokoll** så att den kan bytas utan att resten av appen rörs:

```swift
protocol Ljudfangst: AnyObject {
    /// Startar fångst av allt ljud från appen med det angivna paket-id:t.
    /// Kastar Fangstfel.appenArInteIgang eller Fangstfel.behorighetSaknas.
    func starta(paketID: String,
                vidLjud: @escaping (CMSampleBuffer) -> Void,
                vidAvbrott: @escaping (Error?) -> Void) async throws
    func stoppa() async
}
```

**När tappen ska byggas i stället** (extrasteg A i avsnitt 14):

- Byggsteg 3 visar att ScreenCaptureKit inte får med Safaris ljud, eller
- ägaren vill inte ha den återkommande påminnelsen och Macen har macOS 14.2 eller senare.

### 2.3 Lägsta macOS-version

Byggmålet är macOS 14.0. ScreenCaptureKit kräver 13.0 för ljud, `MenuBarExtra` 13.0, `SettingsLink` 14.0 och `AVAssetWriter.initialMovieFragmentInterval` 14.0. Med processtappar blir kravet 14.2. Byggsteg 0 läser av Macens version med `sw_vers`. Är den äldre än 14.0: stanna och rapportera.

### 2.4 Så sätts ScreenCaptureKit upp

```swift
// 1. Hämta det som går att fånga. Kastar fel om behörigheten saknas.
let innehall = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                                                        // metodnamnet: att verifiera på Macen
// 2. Hitta appen.
guard let app = innehall.applications.first(where: { $0.bundleIdentifier == paketID }),
      let skarm = innehall.displays.first
else { throw Fangstfel.appenArInteIgang }

// 3. Filter: bara den appen.
let filter = SCContentFilter(display: skarm, including: [app], exceptingWindows: [])

// 4. Inställningar: ljud på, bilden så liten och gles som möjligt.
let inst = SCStreamConfiguration()
inst.capturesAudio = true
inst.sampleRate = 48_000            // stöds: 8000, 16000, 24000, 48000
inst.channelCount = 2               // stöds: 1 eller 2
inst.excludesCurrentProcessAudio = true
inst.width = 2; inst.height = 2
inst.minimumFrameInterval = CMTime(value: 1, timescale: 1)   // en bild i sekunden
inst.queueDepth = 3                                           // att verifiera på Macen

// 5. Ström med ljudutgång på egen kö.
let strom = SCStream(filter: filter, configuration: inst, delegate: self)
try strom.addStreamOutput(self, type: .audio, sampleHandlerQueue: ljudko)
try await strom.startCapture()
```

Att verifiera på Macen i byggsteg 3:

- Om strömmen klagar i loggen när ingen bildutgång är tillagd. Lägg i så fall till en utgång av typen `.screen` som kastar bilderna.
- Om ljudbuffertar kommer även när Safari är tyst (tysta buffertar) eller uteblir. Skrivningen till fil använder buffertarnas egna tidsstämplar, så båda fallen ger rätt tidslinje.
- Att systemets volym och val av högtalare eller hörlurar inte påverkar det inspelade ljudet. En flik som är tystad i Safari ger däremot tystnad.
- Vad som händer när Safari avslutas under inspelning: `stream(_:didStopWithError:)` eller tystnad.

### 2.5 Tystnadsvakt

Appen räknar ut ljudnivån i varje buffert. Om ingen buffert har haft en nivå över −60 dBFS under 20 sekunder visas en varningsrad i menyn och en notis skickas en gång per inspelning (strängar i avsnitt 7 och 8). Inspelningen fortsätter. Vakten finns för att en tyst inspelning ska märkas efter 20 sekunder och inte efter 30 minuter.

## 3. Skrivning till fil som tål krasch

### 3.1 Problemet

En vanlig `.m4a` har sitt innehållsregister (`moov`) sist i filen. Registret skrivs när filen stängs. Om appen tvångsavslutas finns ljuddatan på disk men ingen spelare kan läsa den.

### 3.2 Lösningen: fragmenterad QuickTime-fil under inspelning

Under inspelning skrivs ljudet till `inspelning.mov` med `AVAssetWriter` och `movieFragmentInterval`. Apples dokumentation: fragmentskrivning gör att en delvis skriven film går att öppna och spela om skrivningen avbryts. Registret skrivs då först, och varje fragment bär sitt eget register.

```swift
let skrivare = try AVAssetWriter(outputURL: mapp.appendingPathComponent("inspelning.mov"),
                                 fileType: .mov)
skrivare.initialMovieFragmentInterval = CMTime(seconds: 1, preferredTimescale: 600)  // macOS 14.0
skrivare.movieFragmentInterval        = CMTime(seconds: 5, preferredTimescale: 600)

let ingang = AVAssetWriterInput(mediaType: .audio, outputSettings: [
    AVFormatIDKey: kAudioFormatMPEG4AAC,
    AVSampleRateKey: 48_000,
    AVNumberOfChannelsKey: 2,
    AVEncoderBitRateKey: 96_000,
])
ingang.expectsMediaDataInRealTime = true
skrivare.add(ingang)
skrivare.startWriting()
// Vid första bufferten: skrivare.startSession(atSourceTime: buffertens tidsstämpel)
// Därefter för varje buffert: if ingang.isReadyForMoreMediaData { ingang.append(buffert) }
```

- En krasch förlorar högst det senaste fragmentet, alltså upp till 5 sekunder (1 sekund i början).
- `inspelning.mov` går att spela i QuickTime Player som den är.
- Fragmentskrivning gäller QuickTime-filer. Därför är arbetsfilen `.mov` och inte `.m4a`.
- Storlek: 96 kbit/s ger cirka 22 MB för 30 minuter.

### 3.3 Vid stopp: ompackning till m4a

1. `ingang.markAsFinished()` och `await skrivare.finishWriting()`.
2. `AVAssetExportSession` med `AVAssetExportPresetPassthrough` och `outputFileType = .m4a` skriver `ljud.m4a`. Ljudet kodas inte om, så det tar några sekunder **(att verifiera på Macen: att genomsläpp från fragmenterad .mov till .m4a godtas)**. Reservväg: förinställningen `AVAssetExportPresetAppleM4A`, som kodar om.
3. När `ljud.m4a` finns och har samma längd som källan (±1 sekund) tas `inspelning.mov` bort.

### 3.4 Efter ett avbrott

En mapp som innehåller `inspelning.mov` är en avbruten inspelning. Appen letar efter sådana vid start och visar dem i menyn (avsnitt 7). Steg 2 och 3 ovan körs då på den avbrutna filen, följt av transkribering som vanligt.

### 3.5 Reservväg om fragmentskrivningen inte håller

Om byggsteg 4 visar att den avbrutna filen inte går att spela: skriv i stället okomprimerat ljud till `inspelning.caf` (48 kHz, 16 bitar, cirka 345 MB för 30 minuter i stereo; välj mono för halva storleken) med `AVAudioFile`, och koda till m4a vid stopp. CAF-formatet tillåter att datablockets längd är okänd, så filen är läsbar utan avslutning **(att verifiera på Macen)**.

## 4. Macen hålls vaken

```swift
let aktivitet = ProcessInfo.processInfo.beginActivity(
    options: [.userInitiated, .idleSystemSleepDisabled],
    reason: "TScribe spelar in")
// ...
ProcessInfo.processInfo.endActivity(aktivitet)
```

- Aktiviteten tas vid start av inspelning och släpps när transkriberingen är klar eller har misslyckats. Den hindrar också App Nap.
- Skärmen får slockna; det påverkar inte inspelningen.
- **Ett stängt lock söver Macen ändå.** Det går inte att hindra från en app. Det står under Känd begränsning (avsnitt 13).
- Prövas med `pmset -g assertions`, som ska visa en rad för TScribe under inspelning och ingen efteråt.

## 5. Omvandling till 16 kHz mono

whisper.cpp vill ha WAV med 16 kHz, mono, 16 bitar. Omvandlingen görs i appen med AVFoundation, direkt från `ljud.m4a`:

```swift
let lasare = try AVAssetReader(asset: AVURLAsset(url: m4a))
let ut = AVAssetReaderAudioMixOutput(audioTracks: ljudspar, audioSettings: [
    AVFormatIDKey: kAudioFormatLinearPCM,
    AVSampleRateKey: 16_000,
    AVNumberOfChannelsKey: 1,
    AVLinearPCMBitDepthKey: 16,
    AVLinearPCMIsFloatKey: false,
    AVLinearPCMIsBigEndianKey: false,
    AVLinearPCMIsNonInterleaved: false,
])
// Läs buffertar från `ut` och skriv dem till ljud-16k.wav med AVAudioFile eller AVAssetWriter(fileType: .wav).
```

- Att `AVAssetReaderAudioMixOutput` både byter samplingsfrekvens och mixar ner till mono med de här inställningarna är **att verifiera på Macen**. Prövas med `afinfo ljud-16k.wav`, som ska visa `1 ch, 16000 Hz, Int16`.
- Reservväg, också Apples egen: `/usr/bin/afconvert -f WAVE -d LEI16@16000 -c 1 ljud.m4a ljud-16k.wav` som underprocess **(att verifiera på Macen)**. Samma kommando är facit när den egna omvandlingen prövas.
- `ljud-16k.wav` är cirka 58 MB för 30 minuter. Den ligger i inspelningens mapp och tas bort när transkriberingen har lyckats.
- Tid: några sekunder för 30 minuter **(att verifiera på Macen)**.

## 6. Transkribering med whisper.cpp

### 6.1 Installation

```
brew install whisper-cpp
```

Programmet heter `whisper-cli` och hamnar i `/opt/homebrew/bin/whisper-cli` **(att verifiera på Macen: formelns namn, programmets namn och att bygget har Metal påslaget)**. En app som startas från Finder ärver inte skalets `PATH`, så appen letar på fasta platser i den här ordningen:

1. Sökvägen i inställningen `whisperSokvag`, om den är satt (dold inställning, sätts med `defaults write`).
2. `/opt/homebrew/bin/whisper-cli`
3. `/usr/local/bin/whisper-cli`

Installationen görs en gång och är det enda terminalkommandot användaren behöver. Appen talar om när programmet saknas (avsnitt 11).

### 6.2 Modellfiler

| Språk | Modell | Fil hos källan | Hämtas från | Storlek | Sparas som |
|---|---|---|---|---|---|
| Svenska | KB-Whisper large (KBLab) | `ggml-model.bin` | `https://huggingface.co/KBLab/kb-whisper-large/resolve/main/ggml-model.bin` | cirka 3,1 GB | `kb-whisper-large.bin` |
| Engelska | OpenAI Whisper large-v3 | `ggml-large-v3.bin` | `https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3.bin` | 2,9 GiB | `whisper-large-v3.bin` |

- Engelska: adressens form och modellnamnet är hämtade ur whisper.cpp:s `download-ggml-model.sh`, storleken ur dess README. Minnesbehovet anges där till cirka 3,9 GB.
- Svenska: filnamnet, adressen och storleken är **att verifiera på Macen**. Öppna `https://huggingface.co/KBLab/kb-whisper-large/tree/main` och läs av namnet på ggml-filen. Där väntas också en kvantiserad variant, `ggml-model-q5_0.bin` på cirka 1,1 GB; den används inte i första hand (se 6.6).
- Plats: `~/Library/Application Support/TScribe/Modeller/`.
- Hämtning: `URLSession` med nedladdningsuppgift till `<namn>.bin.del`, som döps om när den är hel. En avbruten hämtning återupptas med `resumeData` om servern stöder det **(att verifiera på Macen)**, annars börjar den om.
- Kontroll efter hämtning: filens storlek är lika med serverns `Content-Length`, och filen börjar med ggml-formatets kännetecken (fyra byte, `lmgg` läst som text) **(att verifiera på Macen)**. Faller kontrollen tas filen bort och felet visas.
- När: den svenska modellen erbjuds vid första start (menyrad och notis). Den engelska hämtas första gången Engelska väljs. Saknas modellen när du stoppar en inspelning hämtas den då; inspelningen ligger redan säkert på disk.

### 6.3 Anropet

Appen startar `whisper-cli` med `Process`, med argumenten som en lista. Inget skal är inblandat, så citattecken och specialtecken i ordlistan är ofarliga.

```
/opt/homebrew/bin/whisper-cli
  -m  ~/Library/Application Support/TScribe/Modeller/kb-whisper-large.bin
  -f  <mapp>/ljud-16k.wav
  -l  sv
  -t  6
  -bs 5
  -bo 5
  -otxt
  -osrt
  -of <mapp>/transkript
  -pp
  --prompt "<ordlistan>"
  --carry-initial-prompt
```

| Flagga | Betydelse | Varför |
|---|---|---|
| `-m` | Modellfil | Väljs efter språk. |
| `-f` | Ljudfil | 16 kHz mono WAV. |
| `-l sv` eller `-l en` | Språk | Standard i whisper-cli är `en`, så flaggan anges alltid. Ingen automatisk språkdetektering. |
| `-t 6` | Trådar | Standard är högst 4. En M1 Pro har 6 eller 8 prestandakärnor. Kodaren körs på grafikkortet via Metal, så värdet påverkar mest övrigt arbete. |
| `-bs 5`, `-bo 5` | Strålsökning med bredd 5 | Samma som standard, men utskrivet så att det syns var man sänker för fart. |
| `-otxt`, `-osrt` | Skriv text- och undertextfil | Ger `transkript.txt` och `transkript.srt`. |
| `-of` | Utfilens sökväg utan ändelse | |
| `-pp` | Skriv förlopp | Rader av formen `progress =  42%` kommer på stderr; appen läser procenttalet ur dem. |
| `--prompt` | Inledande text till modellen | Bär ordlistan (6.4). Utelämnas när ordlistan är tom. |
| `--carry-initial-prompt` | Skicka med prompten till varje 30-sekundersfönster | Utan flaggan påverkar ordlistan bara den första halvminuten. |

Flaggorna är kontrollerade mot `cli.cpp` på `master`. Homebrews version kan vara äldre: **att verifiera på Macen** med `whisper-cli --help` att `--carry-initial-prompt` finns. Saknas den: uppdatera med `brew upgrade whisper-cpp`. Finns den ändå inte utelämnas flaggan och ordlistan verkar då bara i början.

Grafikkort (Metal) och flash attention är påslagna som standard och rörs inte.

- stdout kastas. stderr skrivs till `~/Library/Logs/TScribe/whisper-<datum>_<tid>.log` och läses rad för rad för förloppet.
- Lyckat resultat = avslutskod 0 **och** båda utfilerna finns **och** `transkript.txt` är inte tom.
- Avbryt = `process.terminate()`. Halvfärdiga utfiler tas bort.

### 6.4 Ordlistan

- Två källor: den fasta listan i inställningarna och fältet i stoppdialogen. Båda är fri text, med termerna skilda av komma.
- Prompten byggs så här: `Namn och termer: <fasta listan>, <inspelningens lista>.` Inspelningens termer står sist.
- **Längdgräns hos modellen:** 223 token. whisper.cpp räknar halva textkontexten (448 / 2 = 224) minus en, och är prompten längre används bara de **sista** 223 token, med en varning i loggen (`initial prompt is too long`). Därför står inspelningens termer sist: det är den fasta listans början som faller bort om något faller bort.
- **Längdgräns i appen:** den fasta listan högst 400 tecken, inspelningens lista högst 200 tecken. Fälten visar en räknare och tar inte emot fler tecken. Omräkningen från tecken till token (ungefär tre tecken per token för svenska namn) är en uppskattning, **att verifiera på Macen** genom att köra med fulla fält och se om varningen kommer. Justera gränserna efter det.
- Om varningen ändå finns i loggen efter en körning visar notisen tillägget i avsnitt 8.
- Prompten tar plats från den text modellen annars minns från föregående fönster. Det är avsikten med gränsen.

### 6.5 Språkval

Språket väljs i menyn (Svenska eller Engelska) och sparas. Stoppdialogen visar valet och låter dig ändra det för just den inspelningen. Det språk som gäller när du bekräftar dialogen styr både `-l` och modellfil.

### 6.6 Går 30 minuter på 10 minuter?

Det här är uppskattningar, inte mätningar. Byggsteg 9 mäter.

- KB-Whisper large har samma uppbyggnad som Whisper large-v3 **(att verifiera på Macen)**, så de två modellerna bör gå lika fort.
- 30 minuter är 60 fönster om 30 sekunder. Med Metal på en M1 Pro bör ett fönster ta ungefär 4–9 sekunder med strålbredd 5 (kodare 1,5–2,5 sekunder, resten avkodare). Det ger **4–9 minuter**, plus en halv minut för att läsa in modellen.
- Bedömning: **realistiskt för båda modellerna, men utan stor marginal.** Tal med mycket text per minut ligger i den övre änden.
- Om mätningen hamnar över 10 minuter, pröva i den här ordningen och mät om efter varje:
  1. `-bs 2 -bo 2` (smalare sökning, något sämre text).
  2. `-bs 1` (girig avkodning).
  3. `-t 8` om Macen har 8 prestandakärnor.
  4. Röstdetektering (`--vad` med en särskild modellfil) som hoppar över tystnad. Kräver en modell till och ingår inte i första versionen.
- Den kvantiserade svenska modellen (`q5_0`) sparar minne och disk men väntas inte bli snabbare med Metal. Den är en utväg om minnet inte räcker (Mac med 16 GB bör klara den fulla).
- Känd svaghet: Whisper kan hitta på text under lång tystnad eller väntmusik, och med `--carry-initial-prompt` kan det den hittar på vara ordlistan. Dyker det upp i proven: lägg till `-sns` (undertrycker token som inte är tal) och pröva igen.

## 7. Menyn

Appen är en `MenuBarExtra` med menystil. Info.plist har `LSUIElement = true`, så appen har ingen Dock-ikon. Menyn byggs om varje gång den öppnas; tiden som visas är alltså tiden då menyn öppnades.

### 7.1 Ikonen

| Tillstånd | Ikon |
|---|---|
| Redo | SF-symbolen `waveform`, mallbild (följer menyradens färg) |
| Spelar in | `waveform` med en röd fylld prick nere till höger. Ritas som en egen `NSImage` med `isTemplate = false`, eftersom mallbilder blir enfärgade **(att verifiera på Macen)**. |
| Arbetar (ompackning, hämtning, transkribering) | SF-symbolen `hourglass`, mallbild |

### 7.2 Tillstånd och menyrader

Appen har ett tillstånd i taget:

```
redo ──Spela in──▶ spelarIn ──Stoppa och transkribera (bekräftad dialog)──▶ arbetar ──klart/fel/avbrutet──▶ redo
```

**Redo**

| Rad | Anmärkning |
|---|---|
| `Spela in från Safari` | Appens namn hämtas från den valda appen. |
| `Senaste transkript` | Grå om inget finns. |
| `Transkribera avbruten inspelning (14 dec 14.32)` | Visas bara om det finns en mapp med ljud men utan transkript; den senaste sådana. |
| `Hämta språkmodellen för svenska (3,1 GB)` | Visas bara om modellen för det valda språket saknas. Texten följer språket: `… för engelska (2,9 GB)`. |
| — | |
| `Språk` ▸ `Svenska` / `Engelska` | Bock vid det valda. |
| `Inställningar…` | |
| — | |
| `Avsluta TScribe` | |

**Spelar in**

| Rad | Anmärkning |
|---|---|
| `Spelar in från Safari – 12.34` | Grå rubrikrad. Tiden som `m.ss`, över en timme `h.mm.ss`. |
| `Inget ljud från Safari de senaste 20 sekunderna` | Visas bara när tystnadsvakten har slagit till. Grå rad med varningssymbol. |
| `Stoppa och transkribera…` | Öppnar stoppdialogen. |
| `Senaste transkript` | |
| — | |
| `Språk` ▸ | Går att ändra under inspelning. |
| `Inställningar…` | Valet av app är låst under inspelning. |
| — | |
| `Avsluta TScribe` | Frågar först, se 7.4. |

**Arbetar**

| Rad | Anmärkning |
|---|---|
| En av: `Sparar ljudet…` · `Hämtar språkmodellen – 1,2 av 3,1 GB` · `Förbereder ljudet…` · `Transkriberar – 42 %` | Grå rubrikrad. |
| `Avbryt transkriberingen` | Ljudet behålls. Inspelningen hamnar under `Transkribera avbruten inspelning`. Under modellhämtning lyder raden `Avbryt hämtningen`. |
| `Spela in från Safari` | Grå. En ny inspelning kan inte startas medan appen arbetar (se avsnitt 13). |
| `Senaste transkript` | |
| — | |
| `Språk` ▸ | Gäller nästa transkribering. |
| `Inställningar…` | |
| — | |
| `Avsluta TScribe` | Frågar först, se 7.4. |

### 7.3 Stoppdialogen

Ett litet fönster som läggs överst (`NSApp.activate` behövs eftersom appen saknar Dock-ikon). **Inspelningen fortsätter medan dialogen är öppen** och stoppas först när du bekräftar. Ett felklick i menyn kostar därför ingenting.

| Del | Text |
|---|---|
| Fönstertitel | `Stoppa och transkribera` |
| Rubrik | `Inspelningen pågår – 31.07` (tiden räknar medan dialogen är öppen) |
| Fält 1, etikett | `Namn` |
| Fält 1, platshållare | `Lämna tomt för att använda klockslaget` |
| Fält 2, etikett | `Namn och facktermer i den här sändningen` |
| Fält 2, platshållare | `Till exempel personnamn, bolagsnamn och produktnamn, skilda av komma` |
| Fält 2, räknare | `0 av 200 tecken` |
| Väljare, etikett | `Språk` med valen `Svenska` och `Engelska`; förvalt är menyns val |
| Förvald knapp (Retur) | `Stoppa och transkribera` |
| Andra knappen (Esc) | `Fortsätt spela in` |

Samma dialog används för en avbruten inspelning, med rubriken `Avbruten inspelning från 14 dec 14.32`, knappen `Transkribera` och knappen `Avbryt`.

### 7.4 Frågor vid Avsluta

| Läge | Text | Knappar |
|---|---|---|
| Spelar in | `En inspelning pågår. Om du avslutar sparas ljudet, men det transkriberas inte nu.` | `Avsluta` · `Fortsätt spela in` |
| Arbetar | `En transkribering pågår. Om du avslutar får du starta den igen från menyn.` | `Avsluta` · `Fortsätt` |

Vid Avsluta under inspelning stängs filen ordentligt (3.3 steg 1–3) innan appen går ner.

## 8. Notiser

Notiser skickas med `UNUserNotificationCenter`. macOS frågar en gång om appen får visa notiser; det är en egen fråga, skild från inspelningsbehörigheten. Appen ber om lov vid första start.

| Händelse | Rubrik | Text | Klick öppnar |
|---|---|---|---|
| Transkriptet är klart | `Transkriptet är klart` | `<mappens namn> – 31 minuter` | `transkript.txt` i det program som är förvalt för textfiler (normalt Textredigeraren) |
| Klart, men ordlistan kortades | `Transkriptet är klart` | `<mappens namn> – 31 minuter. Ordlistan var för lång, början kom inte med.` | `transkript.txt` |
| Transkriberingen misslyckades | `Transkriberingen misslyckades` | `Ljudet är sparat. Välj Transkribera avbruten inspelning i menyn för att försöka igen.` | Mappen i Finder |
| Inspelningen stoppades av sig själv | `Inspelningen stoppades` | Orsaken, se avsnitt 11 | Mappen i Finder |
| Tystnad | `Inget ljud från Safari` | `Inspelningen fortsätter, men inget hörs. Kontrollera att sändningen spelas i Safari och att fliken inte är tystad.` | Ingenting |
| Avbruten inspelning hittad vid start | `En avbruten inspelning finns kvar` | `Välj Transkribera avbruten inspelning i menyn.` | Ingenting |
| Modellen saknas vid första start | `Språkmodellen behöver hämtas` | `Välj Hämta språkmodellen i menyn. Det är 3,1 GB och görs en gång.` | Ingenting |

- Mappens sökväg ligger i notisens `userInfo`. Klicket tas emot i `userNotificationCenter(_:didReceive:withCompletionHandler:)` och öppnas med `NSWorkspace.shared.open`.
- **Senaste transkript** i menyn öppnar samma `transkript.txt`. Sökvägen sparas i inställningarna när ett transkript blir klart. Finns filen inte längre är raden grå.
- Om användaren har nekat notiser fungerar allt annat; texten nås genom **Senaste transkript**.

## 9. Mappar, filer och inställningar

### 9.1 Resultatmappen

```
~/Transkriberingar/
  2026-12-14_Bolaget Q3/
    ljud.m4a
    transkript.txt
    transkript.srt
  2026-12-14_14.32/              ← inget namn angavs: klockslaget då inspelningen startade
    ...
```

- Mappen skapas när inspelningen **startar**, med klockslaget som namn (`ÅÅÅÅ-MM-DD_TT.MM`). Får inspelningen ett namn i stoppdialogen döps mappen om till `ÅÅÅÅ-MM-DD_<namn>`.
- Namnet rensas: `/` och `:` byts mot `-`, blanktecken i början och slutet tas bort, högst 80 tecken.
- Finns mappen redan läggs ` 2`, ` 3` och så vidare till.
- `transkript.txt` är whisper-cli:s textutdata som den är: en rad per avsnitt, utan tidsstämplar. `transkript.srt` är undertextformat med tidsstämplar.

Vad som ligger i mappen i varje läge:

| Läge | Filer |
|---|---|
| Under inspelning, eller efter ett avbrott | `inspelning.mov` |
| Efter stopp, före eller under transkribering | `ljud.m4a` och tillfälligt `ljud-16k.wav` |
| Klart | `ljud.m4a`, `transkript.txt`, `transkript.srt` |

En mapp räknas som **avbruten** om den har `inspelning.mov`, eller `ljud.m4a` utan `transkript.txt`.

### 9.2 Övriga platser

| Vad | Var |
|---|---|
| Modeller | `~/Library/Application Support/TScribe/Modeller/` |
| Loggar | `~/Library/Logs/TScribe/` (appens egen logg `tscribe.log` och en whisper-logg per körning; loggar äldre än 30 dagar tas bort vid start) |
| Inställningar | `UserDefaults`, domänen `se.eqe.tscribe` (filen `~/Library/Preferences/se.eqe.tscribe.plist`) |

### 9.3 Inställningar

| Nyckel | Typ | Standard | Sätts i |
|---|---|---|---|
| `fangstPaketID` | sträng | `com.apple.Safari` | Inställningsfönstret |
| `sprak` | `sv` eller `en` | `sv` | Menyn |
| `ordlista` | sträng, högst 400 tecken | tom | Inställningsfönstret |
| `senasteTranskript` | sökväg | saknas | Appen själv |
| `whisperSokvag` | sökväg | saknas | `defaults write se.eqe.tscribe whisperSokvag <sökväg>` |

### 9.4 Inställningsfönstret

Ett SwiftUI-fönster (`Settings`-scen) som öppnas från menyn med `SettingsLink`. Fönstret kan hamna bakom andra fönster i en app utan Dock-ikon; anropa `NSApp.activate` när det öppnas **(att verifiera på Macen)**.

| Del | Text |
|---|---|
| Fönstertitel | `Inställningar` |
| Väljare | `App att spela in`. Listan har de webbläsare som är installerade (Safari, Chrome, Firefox, Edge, Arc, Brave, efter paket-id) och därunder övriga appar som är igång och har fönster. |
| Hjälptext under väljaren | `Allt ljud från appen spelas in, inte en enskild flik.` |
| Textfält | `Ordlista` med hjälptexten `Namn och facktermer som ofta förekommer, skilda av komma. Skickas med till modellen vid varje transkribering.` och räknaren `0 av 400 tecken` |
| Statusrad 1 | `Svenska (KB-Whisper large): hämtad` eller `inte hämtad` med knappen `Hämta` |
| Statusrad 2 | `Engelska (Whisper large-v3): hämtad` eller `inte hämtad` med knappen `Hämta` |
| Statusrad 3 | `whisper-cli: /opt/homebrew/bin/whisper-cli` eller `whisper-cli saknas. Installera med: brew install whisper-cpp` |
| Statusrad 4 | `Behörighet att spela in ljud: tillåten` eller `inte tillåten` med knappen `Öppna Systeminställningar` |

## 10. Signering och behörighet

### 10.1 Varför frågan annars kommer tillbaka

macOS knyter en behörighet till appens paket-id och dess **signeringskrav** (designated requirement). En app som signeras utan certifikat (ad hoc) får ett krav som bygger på kodens kontrollsumma. Varje ombyggnad ger då en ny kontrollsumma, och systemet ser en ny app och frågar igen. En app som signeras med ett certifikat får ett krav som lyder ungefär `identifier "se.eqe.tscribe" and certificate leaf = H"…"`. Det är detsamma vid varje bygge, så länge paket-id och certifikat är desamma **(att verifiera på Macen i byggsteg 2 och 3)**.

### 10.2 Certifikatet

Ett självsignerat certifikat för kodsignering med namnet `TScribe Signering` skapas en gång i ägarens inloggningsnyckelring. Inget Apple-utvecklarkonto behövs.

Skript, `skript/skapa-certifikat.sh` **(att verifiera på Macen: att macOS egen openssl godtar flaggorna)**:

```bash
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout nyckel.pem -out cert.pem -subj "/CN=TScribe Signering" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning"
openssl pkcs12 -export -inkey nyckel.pem -in cert.pem -out tscribe.p12 -passout pass:tscribe
security import tscribe.p12 -k ~/Library/Keychains/login.keychain-db -P tscribe -T /usr/bin/codesign
rm nyckel.pem cert.pem tscribe.p12
```

Reservväg för hand: Nyckelhanterare ▸ Certifikatassistent ▸ Skapa ett certifikat… med namn `TScribe Signering`, identitetstyp Självsignerad rot, certifikattyp Kodsignering.

- Första gången `codesign` använder nyckeln kan nyckelringen fråga om lov. Välj Tillåt alltid.
- Kontroll: `security find-identity -p codesigning` ska lista `TScribe Signering`. Att den visas som ej betrodd hindrar inte signering **(att verifiera på Macen)**.
- Certifikatet gäller i tio år. Om det skapas om kommer behörighetsfrågan en gång till.
- Den privata nyckeln finns bara i nyckelringen och ska inte checkas in.

### 10.3 Bygge utan Xcode-projekt

Koden är ett Swift-paket. Skriptet `skript/bygg.sh` bygger, sätter ihop `.app`-mappen, signerar och installerar:

```bash
set -euo pipefail
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/TScribe"
APP="bygge/TScribe.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TScribe"
cp Resurser/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign "TScribe Signering" --identifier se.eqe.tscribe "$APP"
codesign -d -r- "$APP"                       # skriver ut signeringskravet
pkill -x TScribe || true
rm -rf /Applications/TScribe.app
ditto "$APP" /Applications/TScribe.app
open /Applications/TScribe.app
```

`Resurser/Info.plist` innehåller minst:

| Nyckel | Värde |
|---|---|
| `CFBundleIdentifier` | `se.eqe.tscribe` |
| `CFBundleName`, `CFBundleExecutable` | `TScribe` |
| `CFBundlePackageType` | `APPL` |
| `CFBundleShortVersionString`, `CFBundleVersion` | `0.1`, `1` |
| `LSMinimumSystemVersion` | `14.0` |
| `LSUIElement` | `true` |
| `NSAudioCaptureUsageDescription` | Bara om processtappar används: `TScribe spelar in ljudet från din webbläsare för att kunna transkribera det.` |

Appen körs alltid från `/Applications/TScribe.app`. Den får inte startas med `swift run` eller direkt ur Xcode: då körs den nakna programfilen utan paket, och behörigheter och notiser hamnar på fel identitet eller fungerar inte.

### 10.4 Xcode eller bara kommandoradsverktygen

Upplägget fungerar med båda. Skillnaderna:

| | Bara kommandoradsverktygen | Full Xcode |
|---|---|---|
| Bygga, signera, köra | Ja, med `skript/bygg.sh` | Ja, med samma skript |
| Redigera och felsöka | Valfri redigerare; felsökning med loggfilen och `log stream` | `Package.swift` kan öppnas i Xcode för redigering och kodkomplettering. Bygget för körning görs ändå med skriptet. |
| Enhetstester (`swift test`) | XCTest följer inte säkert med **(att verifiera på Macen)**. Saknas det hoppas testerna över och stegens manuella prov gäller. | Ja |
| Ikoner | Menyikonen är en SF-symbol. Appikon behövs inte utan Dock-ikon. Inga bildkataloger (`.xcassets`) används, eftersom de kräver Xcode. | Samma |
| Makron | `@Observable` och `#Preview` undviks; tillståndet hålls i en `ObservableObject` med `@Published`. | Samma kod |

### 10.5 Behörighetsfrågan i appen

- Vid **Spela in** anropas först `CGPreflightScreenCaptureAccess()`. Är svaret nej anropas `CGRequestScreenCaptureAccess()`, som visar systemets fråga första gången.
- Efter att behörigheten har slagits på i Systeminställningar behöver appen oftast startas om **(att verifiera på Macen)**. Appen säger det (avsnitt 11).
- För prov: `tccutil reset ScreenCapture se.eqe.tscribe` nollställer behörigheten så att frågan kan framkallas på nytt **(att verifiera på Macen: tjänstens namn)**.

## 11. Felfall

Fel som kräver ett beslut visas som en varningsruta (`NSAlert`). Fel som inträffar när användaren inte tittar kommer som notis.

| Fel | Hur det upptäcks | Vad appen gör | Text |
|---|---|---|---|
| Webbläsaren är inte igång | Paket-id:t finns inte i `SCShareableContent.applications` | Startar ingen inspelning. Varningsruta. | `Safari är inte igång.` / `Starta Safari och sändningen, och välj sedan Spela in igen.` Knapp: `OK` |
| Behörigheten är nekad | `CGPreflightScreenCaptureAccess()` ger nej efter frågan, eller `SCShareableContent` kastar fel | Startar ingen inspelning. Varningsruta. | `TScribe får inte spela in ljud.` / `Öppna Systeminställningar ▸ Integritet och säkerhet ▸ Inspelning av skärm och systemljud och slå på TScribe. Starta sedan om TScribe.` Knappar: `Öppna Systeminställningar` · `Avbryt` |
| Webbläsaren avslutas under inspelning | `stream(_:didStopWithError:)`, eller tystnadsvakten | Stänger filen ordentligt och går till Redo. Notis. Inspelningen ligger under `Transkribera avbruten inspelning`. | `Inspelningen stoppades` / `Safari avslutades. Ljudet fram till dess är sparat.` |
| Disken är nästan full vid start | Ledigt utrymme under 1 GB (`volumeAvailableCapacityForImportantUsage`) | Startar ingen inspelning. Varningsruta. | `Disken är nästan full.` / `Det behövs minst 1 GB ledigt för att spela in och transkribera.` Knapp: `OK` |
| Disken blir full under inspelning | Kontroll var 30:e sekund: under 200 MB ledigt. Eller `AVAssetWriter` får status `.failed`. | Stänger filen medan det ännu finns plats och går till Redo. Notis. | `Inspelningen stoppades` / `Disken är full. Ljudet fram till dess är sparat.` |
| Disken räcker inte för modellen | Ledigt utrymme under modellens storlek plus 1 GB | Hämtar inte. Varningsruta. | `Det finns inte plats för språkmodellen.` / `Den är 3,1 GB. Frigör utrymme och försök igen.` Knapp: `OK` |
| Modellen saknas när du stoppar | Filen finns inte | Hämtar den och fortsätter sedan av sig själv. Menyn visar hämtningen. | (menyraden `Hämtar språkmodellen – …`) |
| Modellhämtningen misslyckas | Fel från `URLSession`, eller kontrollen i 6.2 faller | Ljudet behålls. Notis. Inspelningen ligger under `Transkribera avbruten inspelning`. | `Språkmodellen kunde inte hämtas` / `Kontrollera nätverket. Ljudet är sparat; välj Transkribera avbruten inspelning för att försöka igen.` |
| whisper-cli saknas | Ingen av sökvägarna i 6.1 finns | Ljudet behålls. Varningsruta. | `whisper-cli är inte installerat.` / `Öppna Terminal och kör: brew install whisper-cpp. Ljudet är sparat; välj sedan Transkribera avbruten inspelning.` Knappar: `Kopiera kommandot` · `OK` |
| whisper-cli misslyckas | Avslutskod skild från 0, eller utfil saknas eller är tom | Ljudet och loggen behålls, `ljud-16k.wav` tas bort. Notis. | `Transkriberingen misslyckades` / `Ljudet är sparat. Välj Transkribera avbruten inspelning i menyn för att försöka igen.` |
| Ompackningen till m4a misslyckas | Exporten ger fel, eller längden stämmer inte | `inspelning.mov` behålls och används som källa för omvandlingen till 16 kHz. Transkriberingen fortsätter. Felet loggas. | (ingen text; mappen innehåller då `inspelning.mov` i stället för `ljud.m4a`) |
| Inspelningen är tyst | Tystnadsvakten (2.5) | Fortsätter spela in. Menyrad och notis. | Se avsnitt 7.2 och 8 |
| Appen tvångsavslutas | Mapp med `inspelning.mov` hittas vid nästa start | Notis och menyrad. | Se avsnitt 8 |
| Macen somnar ändå (locket stängs) | Går inte att upptäcka säkert | Strömmen fortsätter eller avbryts när Macen vaknar **(att verifiera på Macen)**. Avbryts den gäller raden om att webbläsaren avslutas, med texten `Inspelningen avbröts. Ljudet fram till dess är sparat.` | |

## 12. Kodens uppdelning

```
Package.swift
Resurser/Info.plist
skript/bygg.sh
skript/skapa-certifikat.sh
Sources/
  TScribeKarna/                 ← ren logik utan gränssnitt, går att testa
    Mappnamn.swift              (datum, rensning av namn, krockar)
    Ordlista.swift              (bygger prompten, gränser)
    WhisperAnrop.swift          (argumentlistan, tolkning av förloppsrader)
    Inspelningsmapp.swift       (vilka filer finns, är mappen avbruten)
  TScribe/
    TScribeApp.swift            (@main, MenuBarExtra, Settings)
    Apptillstand.swift          (ObservableObject: redo / spelarIn / arbetar)
    Meny.swift
    Stoppdialog.swift
    Installningsfonster.swift
    Ljudfangst.swift            (protokollet)
    SkarmfangstLjud.swift       (ScreenCaptureKit)
    Filskrivare.swift           (AVAssetWriter, tystnadsvakt, ompackning)
    Omvandlare.swift            (16 kHz mono)
    Modellhamtare.swift
    Transkriberare.swift        (Process, logg, förlopp)
    Notiser.swift
    Vakenhet.swift
Tests/TScribeKarnaTests/
```

Inspelning och transkribering är skilda objekt som inte känner till varandra; `Apptillstand` kopplar ihop dem. Det gör det möjligt att senare tillåta inspelning under pågående transkribering utan att skriva om dem.

## 13. Ingår inte, och kända begränsningar

Ingår inte i första versionen:

- Text live under sändningen.
- Uppdelning på talare.
- Putsning med språkmodell, eller jämförelse av siffror mot rapporten.
- Uppladdning till sajten.
- Att dra en befintlig ljudfil till ikonen.
- Notarisering och installationspaket.
- Automatisk språkdetektering.
- Inspelning medan en transkribering pågår. Avbryt transkriberingen, spela in, och transkribera den avbrutna efteråt.
- Kö av flera transkriberingar. Menyn erbjuder den senaste avbrutna; äldre ligger kvar som mappar.
- Röstdetektering som hoppar över tystnad.
- Start vid inloggning.

Kända begränsningar:

- Appen spelar in allt ljud från webbläsaren, inte en enskild flik.
- Ett stängt lock söver Macen och avbryter inspelningen.
- Tiden i menyn uppdateras när menyn öppnas, inte medan den är öppen.
- På macOS 15 och senare kan systemet med jämna mellanrum be dig bekräfta att TScribe får spela in **(att verifiera på Macen)**.
- En flik som är tystad i Safari ger en tyst inspelning. Tystnadsvakten varnar efter 20 sekunder.

## 14. Byggsteg

Varje steg byggs med `skript/bygg.sh` och prövas på Macen innan nästa påbörjas. ”Prov” är vad du gör, ”Ska synas” är vad som ska hända. Punkter märkta att verifiera på Macen i avsnitten ovan hör till det steg där de nämns; skriv in utfallet i det här dokumentet.

### Steg 0 – Förutsättningar

Bygg: ingenting.

Prov och vad som ska synas:

1. `sw_vers` – macOS 14.0 eller senare. Anteckna versionen; den avgör om påminnelsen i 2.1 är aktuell (15 och senare) och om extrasteg A är möjligt (14.2 och senare).
2. `xcode-select -p` och `swift --version` – en Swift-verktygskedja finns. Anteckna om det är full Xcode eller bara kommandoradsverktygen.
3. `brew install whisper-cpp`, därefter `ls /opt/homebrew/bin/whisper-cli` – filen finns.
4. `whisper-cli --help` – flaggorna i 6.3 finns alla, särskilt `--carry-initial-prompt`.
5. Öppna `https://huggingface.co/KBLab/kb-whisper-large/tree/main` i webbläsaren – läs av ggml-filens namn och storlek och rätta tabellen i 6.2 om det behövs.

### Steg 1 – Skelett i menyraden

Bygg: `Package.swift`, `Info.plist`, `bygg.sh` (signera ad hoc med `--sign -` tills steg 2), `TScribeApp.swift` med en `MenuBarExtra` som visar hela Redo-menyn enligt 7.2. Bara `Avsluta TScribe` gör något.

Prov: kör `skript/bygg.sh`.

Ska synas: en vågformsikon i menyraden. Ingen ikon i Dock och ingen app i programväxlaren (cmd-tabb). Menyn har raderna i 7.2 på svenska. Avsluta tar bort ikonen.

### Steg 2 – Certifikat och stabil signering

Bygg: `skapa-certifikat.sh`; `bygg.sh` signerar med `TScribe Signering`.

Prov: skapa certifikatet. Bygg två gånger, med en ändrad kodrad emellan. Jämför utskriften från `codesign -d -r-` mellan byggena.

Ska synas: `security find-identity -p codesigning` listar certifikatet. Signeringskravet är ordagrant detsamma båda gångerna och innehåller `identifier "se.eqe.tscribe"` och `certificate leaf`. Appen startar.

### Steg 3 – Fångst av ljud från Safari

Bygg: `Ljudfangst`, `SkarmfangstLjud`, en enkel `Filskrivare` som skriver fragmenterad `inspelning.mov` i `~/Transkriberingar/<datum>_<tid>/`. `Spela in från Safari` startar; en tillfällig rad `Stoppa` stänger filen. Behörighetskontrollen i 10.5.

Prov:

1. Spela ljud i Safari. Välj Spela in. Godkänn systemets fråga (starta om appen om det krävs).
2. Spela in en minut. Under tiden: spela ett annat ljud i en annan app (till exempel Musik) och prata nära Macen.
3. Stoppa och öppna `inspelning.mov` i QuickTime Player.
4. Ändra en kodrad, bygg om, spela in igen.
5. Spela in med hörlurar, och med systemets volym på noll.

Ska synas: filen innehåller Safaris ljud och ingenting annat – varken den andra appen eller rösten. Vid prov 4 kommer **ingen** ny behörighetsfråga. Prov 5 ger ljud i filen. Anteckna om systemet visar en inspelningssymbol och om loggen klagar på saknad bildutgång.

Om Safaris ljud inte kommer med trots behörighet: gå till extrasteg A.

### Steg 4 – Tålighet, vakenhet, röd prick

Bygg: `Vakenhet`; ikonen med röd prick; rubrikraden `Spelar in från Safari – m.ss`; tystnadsvakten med sin menyrad.

Prov:

1. Starta en inspelning. Efter två minuter: `pkill -9 -x TScribe`. Öppna `inspelning.mov` i QuickTime Player.
2. Under en ny inspelning: `pmset -g assertions | grep -i tscribe`. Samma kommando efter stopp.
3. Pausa sändningen i Safari i 30 sekunder under inspelning.

Ska synas: efter 1 går filen att spela och är högst cirka 5 sekunder kortare än den inspelade tiden. Efter 2 finns en rad som hindrar vila under inspelning och ingen efteråt. Efter 3 visar menyn raden om tystnad. Ikonen har röd prick under inspelning, och tiden i menyn stämmer när menyn öppnas.

Om filen i prov 1 inte går att spela: byt till reservvägen i 3.5 och gör om provet.

### Steg 5 – Stoppdialog, namn och m4a

Bygg: `Stoppdialog` enligt 7.3 (ordlistefältet och språkväljaren finns men används ännu inte); `Mappnamn`; ompackningen i 3.3; frågan vid Avsluta under inspelning (7.4).

Prov:

1. Spela in, välj Stoppa och transkribera…, vänta tio sekunder med dialogen öppen, välj Fortsätt spela in. Stoppa sedan på riktigt med namnet `Prov/ett`.
2. Spela in och stoppa utan namn.
3. Spela in och välj Avsluta TScribe, sedan Avsluta.

Ska synas: efter 1 finns mappen `<datum>_Prov-ett` med `ljud.m4a` och ingen `inspelning.mov`; ljudet har inget hack där dialogen var öppen. Efter 2 heter mappen `<datum>_<TT.MM>`. Efter 3 finns `ljud.m4a` i mappen. Filerna går att spela i QuickTime Player och i Finder (mellanslag).

### Steg 6 – Omvandling till 16 kHz mono

Bygg: `Omvandlare`. Körs efter ompackningen och lämnar `ljud-16k.wav` kvar i mappen (tas inte bort ännu).

Prov: spela in fem minuter och stoppa. Kör `afinfo` på `ljud-16k.wav`. Lyssna på filen.

Ska synas: `afinfo` visar en kanal, 16000 Hz, 16 bitars heltal och samma längd som `ljud.m4a` (±1 sekund). Talet hörs tydligt. Omvandlingen tar några sekunder.

### Steg 7 – Hämtning av den svenska modellen

Bygg: `Modellhamtare`; menyraden `Hämta språkmodellen för svenska (3,1 GB)`; rubrikraden med förlopp; `Avbryt hämtningen`; kontrollen i 6.2; felet för för lite diskutrymme.

Prov:

1. Välj Hämta. Öppna menyn några gånger under hämtningen.
2. Avbryt halvvägs och börja om.
3. Stäng av nätverket under en hämtning.

Ska synas: förloppet ökar. Efter färdig hämtning finns `kb-whisper-large.bin` i `Modeller/` med rätt storlek, och menyraden är borta. Efter 2 finns ingen färdig fil förrän hämtningen är hel. Efter 3 kommer notisen om att modellen inte kunde hämtas.

### Steg 8 – Transkribering

Bygg: `WhisperAnrop`, `Transkriberare`. Efter omvandlingen körs whisper-cli enligt 6.3 med `-l sv`, ännu utan `--prompt`. Rubrikraden `Transkriberar – N %`. `Avbryt transkriberingen`. Lyckat resultat tar bort `ljud-16k.wav`.

Prov:

1. Spela in fem minuter svenskt tal (till exempel ett radioprogram i Safari) och stoppa.
2. Starta en till och välj Avbryt transkriberingen mitt i.

Ska synas: efter 1 finns `transkript.txt` och `transkript.srt` i mappen, texten är begriplig svenska, tidsstämplarna i srt-filen stämmer med ljudet, och `ljud-16k.wav` är borta. Procenttalet i menyn ökar. En logg finns i `~/Library/Logs/TScribe/`. Efter 2 finns `ljud.m4a` kvar men inga transkriptfiler.

### Steg 9 – Tidsmätning på 30 minuter

Bygg: appen loggar hur lång tid ompackning, omvandling och whisper-cli tog var för sig.

Prov: spela in 30 minuter svenskt tal och stoppa. Läs tiderna i `tscribe.log`.

Ska synas: från bekräftad stoppdialog till färdigt transkript går högst cirka 10 minuter. Om inte: följ ordningen i 6.6, mät om, och skriv in de flaggor som blev kvar i 6.3.

### Steg 10 – Notis och Senaste transkript

Bygg: `Notiser` med alla notiser i avsnitt 8; `Senaste transkript`.

Prov:

1. Gör en kort inspelning och vänta på notisen. Klicka på den.
2. Välj Senaste transkript.
3. Stäng av notiser för TScribe i Systeminställningar och gör om 1.

Ska synas: appen frågar en gång om lov att visa notiser. Klicket öppnar `transkript.txt`. Senaste transkript öppnar samma fil. Efter 3 kommer ingen notis, men Senaste transkript fungerar.

### Steg 11 – Språk och ordlista

Bygg: språkmenyn; hämtning av den engelska modellen när Engelska väljs första gången; `Ordlista`; `--prompt` och `--carry-initial-prompt`; fältet och språkväljaren i stoppdialogen kopplas in; den fasta ordlistan läses från inställningen (sätts tills vidare med `defaults write`); varningen för för lång ordlista.

Prov:

1. Välj Engelska. Hämta modellen. Spela in fem minuter engelskt tal.
2. Välj Svenska. Spela in ett stycke där ett ovanligt namn sägs flera gånger, även efter den första minuten. Transkribera en gång utan och en gång med namnet i dialogens fält.
3. Fyll båda ordlistefälten till gränsen och transkribera. Sök i whisper-loggen efter `initial prompt is too long`.

Ska synas: efter 1 är texten engelska och `whisper-large-v3.bin` finns i `Modeller/`. Efter 2 stavas namnet rätt genom hela texten när det står i fältet. Efter 3: finns varningen i loggen ska gränserna i 6.4 sänkas tills den uteblir, och notisen ska ha haft tillägget om ordlistan.

### Steg 12 – Inställningsfönstret

Bygg: `Installningsfonster` enligt 9.4.

Prov:

1. Öppna Inställningar…. Skriv en ordlista, stäng, öppna igen.
2. Välj en annan webbläsare, spela ljud i den och spela in.
3. Läs statusraderna.

Ska synas: fönstret kommer överst. Ordlistan finns kvar. Menyraden heter `Spela in från <den valda appen>` och inspelningen innehåller den appens ljud. Statusraderna stämmer med verkligheten.

### Steg 13 – Avbruten inspelning tas upp igen

Bygg: sökningen efter avbrutna mappar vid start; menyraden `Transkribera avbruten inspelning (…)`; dialogen i sin andra form (7.3); notisen vid start.

Prov:

1. Spela in tre minuter och kör `pkill -9 -x TScribe`. Starta appen igen.
2. Välj Transkribera avbruten inspelning, ge ett namn, bekräfta.

Ska synas: efter 1 kommer notisen och menyraden med rätt datum och tid. Efter 2 innehåller mappen `ljud.m4a`, `transkript.txt` och `transkript.srt`; mappen har fått namnet; menyraden är borta; texten täcker tiden fram till avbrottet.

### Steg 14 – Felfall

Bygg: alla rader i avsnitt 11 som inte redan finns.

Prov, ett i taget:

1. Avsluta Safari och välj Spela in.
2. Stäng av behörigheten i Systeminställningar (eller kör `tccutil reset`) och neka frågan. Välj Spela in.
3. Avsluta Safari under en inspelning.
4. Byt tillfälligt namn på modellfilen och stoppa en inspelning.
5. Sätt `whisperSokvag` till en fil som inte finns och ta tillfälligt bort åtkomsten till de andra sökvägarna (eller pröva med ett litet skript som ger avslutskod 1) och stoppa en inspelning.
6. Pröva disk-full genom att tillfälligt höja gränserna i koden över det lediga utrymmet.

Ska synas: texterna i avsnitt 11, ordagrant. I varje fall där en inspelning fanns ligger ljudet kvar och går att transkribera från menyn efter att felet är åtgärdat. Efter 4 hämtas modellen på nytt och transkriberingen fortsätter av sig själv.

### Extrasteg A – Processtappar i stället för ScreenCaptureKit

Görs bara om avsnitt 2.2 säger det. Kräver macOS 14.2.

Bygg: `TappLjud`, en andra implementation av `Ljudfangst`, efter Apples exempel ”Capturing system audio with Core Audio taps”: `CATapDescription` → `AudioHardwareCreateProcessTap` → aggregerad enhet med tappen i `kAudioAggregateDevicePropertyTapList` → IO-procedur som lämnar ljudet vidare. Lägg `NSAudioCaptureUsageDescription` i Info.plist. Börja med att lista systemets ljudprocesser medan Safari spelar och anteckna vilka paket-id:n som faktiskt ger ljud. På macOS 26: pröva `bundleIDs` och `isProcessRestoreEnabled` först.

Prov: samma som steg 3 och steg 4, och dessutom: starta om Safari mitt i en inspelning och börja spela igen.

Ska synas: samma som steg 3 och 4. Behörighetsfrågan gäller bara systemljud. Ljudet kommer tillbaka efter att Safari har startats om.

### Steg 15 – Slutprov: Klart när

Bygg: ingenting. Terminalen är stängd under prov 1.

1. **En riktig sändning på 30 minuter som kräver inloggning spelas in och blir text utan att du rör terminalen.** Logga in på sändningen i Safari, välj Spela in, lyssna i 30 minuter, välj Stoppa och transkribera, ge ett namn, vänta på notisen och klicka på den. Texten öppnas, och mappen innehåller `ljud.m4a`, `transkript.txt` och `transkript.srt`.
2. **Transkriberingen tar högst cirka 10 minuter på din M1 Pro.** Läs tiden för prov 1 i `tscribe.log`.
3. **Behörighetsfrågan kommer en gång, inte efter varje ombyggnad.** Ändra en kodrad, bygg om med `skript/bygg.sh` och spela in en minut. Ingen fråga om inspelningsbehörighet visas.
4. **En avbruten inspelning, där appen tvångsavslutas, går att spela upp och transkribera fram till avbrottet.** Spela in tio minuter, tvångsavsluta appen från Aktivitetskontroll, öppna `inspelning.mov` i QuickTime Player, starta appen och välj Transkribera avbruten inspelning. Ljudet går att spela, och texten täcker tiden fram till högst några sekunder före avbrottet.
