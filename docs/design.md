# TScribe – design

TScribe är en liten Mac-app i menyraden. Den spelar in ljudet från webbläsaren medan du lyssnar på en sändning och transkriberar hela inspelningen lokalt med KB-Whisper när du stoppar. Det här dokumentet beskriver hur appen ska byggas, steg för steg. Läsaren är en lokal Claude Code-session på ägarens Mac, som skriver all kod och kör de automatiska testerna där. Ingen kod finns ännu.

## Så läser du dokumentet

Dokumentet skrevs i en molnsession utan macOS. Påståenden om API:er, flaggor och filnamn har kontrollerats mot källor där det gick:

- **whisper.cpp**: `examples/cli/cli.cpp`, `src/whisper.cpp`, `models/download-ggml-model.sh` och `README.md` på grenen `master` i `ggml-org/whisper.cpp`, lästa 2026-12-14.
- **Apples dokumentation**: sidorna för de API:er som nämns, lästa samma dag. Lägsta macOS-version står inom parentes efter API-namnet när den är hämtad därifrån.

- **Homebrew**: `Library/Homebrew/brew.sh`, `utils/auto-update.sh`, `cmd/outdated.rb` och `docs/Manpage.md` i `Homebrew/brew`, och `install.sh` i `Homebrew/install`, lästa på GitHub samma dag. Formeln för whisper-cpp och sajten formulae.brew.sh gick inte att nå.
- **GitHubs kommandoradsverktyg `gh`**: källkoden för `auth login`, `auth setup-git`, `auth status` och `repo clone` i `cli/cli`, läst samma dag.

Allt annat är märkt **(att verifiera på Macen)**. Det gäller bland annat allt om Hugging Face, det mesta om hur Homebrew och `gh` beter sig när de körs, och allt om hur macOS faktiskt beter sig. Varje sådan punkt har ett byggsteg (avsnitt 15) där den prövas. Om en punkt visar sig vara fel: följ reservvägen som står intill, och rätta dokumentet.

### Ändrat i revision 3

Två tillägg från ägaren: appen ska gå att installera på flera datorer, och den ska själv hålla reda på om whisper är aktuellt.

- **Nya avsnitt:** 6.7 (whisper hålls aktuell) och 10.6–10.10 (installation på flera datorer och uppdatering av appen).
- **Ändrade avsnitt:** 1 (grunddata), 6.1, 7.2, 7.4, 8, 9.2–9.4, 10.2, 11, 12, 13, 14.2–14.4.
- **Byggsteg:** steg 0–14, extrasteg A och steg 16 är oförändrade. Steg 15 har fått en mening om vilka felfall som hör till de nya stegen. Steg 17–20 är nya och byggs efter steg 16. Ändringarna i `skript/bygg.sh` görs i steg 17 och 18, inte i steg 1; den som redan har börjat på steg 0 och 1 behöver inte göra om något.

## 1. Översikt

Flödet för användaren:

1. Du startar sändningen i Safari och väljer **Spela in från Safari** i menyn.
2. Ikonen får en röd prick och menyn visar hur länge inspelningen har pågått.
3. Du väljer **Stoppa och transkribera…**, väljer bolag och namn om du vill och bekräftar.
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
| Nätverk | Modellfiler hämtas från huggingface.co. Homebrew frågar sina egna servrar om whisper-cpp (6.7). `git` frågar github.com om en nyare version av appen (10.8). Inget ljud och ingen text lämnar datorn. |
| Installation | Varje dator bygger appen själv med ett kommando (10.6). Ingen notarisering, inget installationspaket. |
| Datorer | Apple Silicon, macOS 14 eller senare. Transkript, ordlistor, inställningar och modeller finns per dator och delas inte. |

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

**Bygg med ScreenCaptureKit.** Ägaren har bekräftat valet och godtagit den återkommande påminnelsen. Skälen:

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

**När tappen ska byggas i stället** (extrasteg A i avsnitt 15):

- Byggsteg 3 visar att ScreenCaptureKit inte får med Safaris ljud, eller
- ägaren ändrar sig om den återkommande påminnelsen och Macen har macOS 14.2 eller senare.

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

*Utfall på Macen, steg 3 (2026-12-14, macOS 26.5):*

- `SCShareableContent.excludingDesktopWindows(_:onScreenWindowsOnly:)` heter så och fungerar med `async`.
- En bildutgång av typen `.screen` som kastar bilderna lades till från början, så frågan om strömmen klagar utan den prövades inte. Den kostar en bild på 2×2 punkter i sekunden.
- **Ljudbuffertar kommer även när appen är tyst.** I kedjeprovet startade inspelningen tre sekunder innan spelaren började spela och fortsatte någon sekund efter; filen blev lika lång som hela inspelningstiden (43,9 sekunder för ett klipp på 39) och inga buffertar tappades.
- Ägarens manuella prov: bara Safaris ljud kom med när en annan app spelade och ägaren pratade, alltså räknas Safaris hjälpprocesser in av systemet (2.1). Hörlurar och systemvolym på noll påverkade inte det inspelade ljudet.
- Vad som händer när Safari avslutas under inspelning är inte prövat än; det görs i steg 15.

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
2. `AVAssetExportSession` med `AVAssetExportPresetPassthrough` och `outputFileType = .m4a` skriver `ljud.m4a`. Ljudet kodas inte om, så det tar några sekunder **(att verifiera på Macen: att genomsläpp från fragmenterad .mov till .m4a godtas)**. Reservväg: förinställningen `AVAssetExportPresetAppleM4A`, som kodar om. *Utfall på Macen, steg 5:* genomsläppet godtas, både för en ordentligt stängd fil och för en fil efter `SIGKILL`; längden blir exakt densamma, och det tar en bråkdel av en sekund för 40 sekunder ljud. Reservvägen finns kvar i koden men har inte behövts.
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
- Skärmen får slockna; det påverkar inte inspelningen. *Utfall på Macen, steg 8: fel.* När skärmen slocknar stoppar ScreenCaptureKit strömmen med `SCStreamErrorDomain -3815` ("Failed to find any displays or windows to capture"), en sekund efter att `pmset -g log` visar `Display is turned off`. Ägarens skärm slocknar efter två minuter. Appen håller därför skärmen tänd så länge en inspelning pågår (en andra aktivitet med `.idleDisplaySleepDisabled`); under transkribering utan inspelning får den slockna. Prövat: 201 sekunder inspelning medan datorn var orörd i 5,5 minuter, utan avbrott. Se Avvikelser, steg 8.
- **Ett stängt lock söver Macen ändå.** Det går inte att hindra från en app. Det står under Känd begränsning (avsnitt 13).
- Att skärmen **låses** (av ägaren eller av en skärmsläckare med lösenord) väntas stoppa strömmen på samma sätt som när skärmen slocknar **(att verifiera på Macen, steg 15)**.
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

- Att `AVAssetReaderAudioMixOutput` både byter samplingsfrekvens och mixar ner till mono med de här inställningarna är **att verifiera på Macen**. Prövas med `afinfo ljud-16k.wav`, som ska visa `1 ch, 16000 Hz, Int16`. *Utfall på Macen, steg 6:* den gör båda; `afinfo` visar `1 ch, 16000 Hz, Int16`.
- Reservväg, också Apples egen: `/usr/bin/afconvert -f WAVE -d LEI16@16000 -c 1 ljud.m4a ljud-16k.wav` som underprocess **(att verifiera på Macen)**. Samma kommando är facit när den egna omvandlingen prövas. *Utfall i steg 6:* kommandot fungerar som det står och ger samma längd som appens omvandling, inom en millisekund (39,5618 mot 39,5614 sekunder). Reservvägen behövs inte.
- `ljud-16k.wav` är cirka 58 MB för 30 minuter. Den ligger i inspelningens mapp och tas bort när transkriberingen har lyckats.
- Tid: några sekunder för 30 minuter **(att verifiera på Macen)**. *Utfall i steg 6:* 0,14 sekunder för 40 sekunder ljud i testet; 30 minuter väntas alltså ta runt sex sekunder. Mäts på riktigt i steg 9.

## 6. Transkribering med whisper.cpp

### 6.1 Installation

```
brew install whisper-cpp
```

Programmet heter `whisper-cli` och hamnar i `/opt/homebrew/bin/whisper-cli`.

*Utfall på Macen, steg 0 (2026-12-14, macOS 26.5):* `brew install whisper-cpp` fungerar, men formeln har bytt namn till **`whisper.cpp`**; det gamla namnet godtas som alias och ger varningen `Formula whisper-cpp was renamed to whisper.cpp.` på stderr. Installerad version 1.9.6. `/opt/homebrew/bin/whisper-cli` är en länk till `../Cellar/whisper.cpp/1.9.6/bin/whisper-cli`, alltså ligger Cellar-mappen under `whisper.cpp`, inte `whisper-cpp` (gäller sökvägen i 6.7). Grafikkortsdelen kommer från formeln `ggml` (1.2.0), som har `libggml-metal.so`; hjälptexten har `--no-gpu` (av som standard) och `--flash-attn` (på som standard). En app

 som startas från Finder ärver inte skalets `PATH`, så appen letar på fasta platser i den här ordningen:

1. Sökvägen i inställningen `whisperSokvag`, om den är satt (dold inställning, sätts med `defaults write`).
2. Sökvägen i inställningen `whisperReserv`, om den är satt. Appen sätter den själv när en ny version inte klarar kontrollen (6.7).
3. `/opt/homebrew/bin/whisper-cli`
4. `/usr/local/bin/whisper-cli`

På ägarens första Mac installeras programmet i byggsteg 0. På övriga datorer gör installationskommandot det (10.6). Därefter håller appen reda på om Homebrew har en nyare version (6.7). Appen talar om när programmet saknas (avsnitt 11).

### 6.2 Modellfiler

| Språk | Modell | Fil hos källan | Hämtas från | Storlek | Sparas som |
|---|---|---|---|---|---|
| Svenska | KB-Whisper large (KBLab) | `ggml-model.bin` | `https://huggingface.co/KBLab/kb-whisper-large/resolve/main/ggml-model.bin` | cirka 3,1 GB | `kb-whisper-large.bin` |
| Engelska | OpenAI Whisper large-v3 | `ggml-large-v3.bin` | `https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3.bin` | 2,9 GiB | `whisper-large-v3.bin` |

- Engelska: adressens form och modellnamnet är hämtade ur whisper.cpp:s `download-ggml-model.sh`, storleken ur dess README. Minnesbehovet anges där till cirka 3,9 GB.
- Svenska: filnamnet, adressen och storleken är **att verifiera på Macen**. Öppna `https://huggingface.co/KBLab/kb-whisper-large/tree/main` och läs av namnet på ggml-filen. Där väntas också en kvantiserad variant, `ggml-model-q5_0.bin` på cirka 1,1 GB; den används inte i första hand (se 6.6).
- *Utfall på Macen, steg 0 (2026-12-14):* förrådet har exakt två ggml-filer, `ggml-model.bin` och `ggml-model-q5_0.bin`. Adresserna i tabellen svarar `HTTP 200` efter en omdirigering till Hugging Faces CDN. Storlekar enligt `Content-Length` i det slutliga svaret: `ggml-model.bin` 3 095 033 483 byte (3,1 GB), `ggml-model-q5_0.bin` 1 081 140 203 byte, `ggml-large-v3.bin` 3 095 033 483 byte (3,1 GB = 2,9 GiB). Det första svaret, omdirigeringen, har ingen `Content-Length` för filen utan `x-linked-size` med samma tal; kontrollen efter hämtning ska alltså använda det slutliga svarets längd. Båda svarar `accept-ranges: bytes`, så återupptagning bör gå (prövas i steg 7).
- Plats: `~/Library/Application Support/TScribe/Modeller/`.
- Hämtning: `URLSession` med nedladdningsuppgift till `<namn>.bin.del`, som döps om när den är hel. En avbruten hämtning återupptas med `resumeData` om servern stöder det **(att verifiera på Macen)**, annars börjar den om. *Utfall i steg 7:* servern stöder det; en hämtning som avbröts efter tio sekunder återupptogs vid 306 096 119 byte av 3 095 033 483.
- Kontroll efter hämtning: filens storlek är lika med serverns `Content-Length`, och filen börjar med ggml-formatets kännetecken (fyra byte, `lmgg` läst som text) **(att verifiera på Macen)**. *Utfall i steg 7:* KB-Whispers fil börjar med `lmgg` och har exakt serverns `Content-Length`; kontrollen godkände den. Faller kontrollen tas filen bort och felet visas.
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
  -mc 0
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
| `-mc` | Tak för textsammanhanget, i token | 0 utan ordlista, annars precis plats för prompten: whisper för då inte vidare tidigare text och kan inte fastna i en upprepning (Avvikelser, steg 14). |
| `--prompt` | Inledande text till modellen | Bär bolagets ordlista (6.4). Utelämnas när inget bolag är valt eller ordlistan är tom. |
| `--carry-initial-prompt` | Skicka med prompten till varje 30-sekundersfönster | Utan flaggan påverkar ordlistan bara den första halvminuten. Utelämnas tillsammans med `--prompt`. |

Flaggorna är kontrollerade mot `cli.cpp` på `master`. Homebrews version kan vara äldre: **att verifiera på Macen** med `whisper-cli --help` att `--carry-initial-prompt` finns. Saknas den: uppdatera med `brew upgrade whisper-cpp`. Finns den ändå inte utelämnas flaggan och ordlistan verkar då bara i början.

*Utfall på Macen, steg 0:* Homebrews `whisper-cli` 1.9.6 har alla flaggor ovan, också `--carry-initial-prompt`, och dessutom `--suppress-nst` (6.6) och `--version`. `whisper-cli --help` ger avslutskod 0.

Grafikkort (Metal) och flash attention är påslagna som standard och rörs inte.

- stdout kastas. stderr skrivs till `~/Library/Logs/TScribe/whisper-<datum>_<tid>.log` och läses rad för rad för förloppet.
- Lyckat resultat = avslutskod 0 **och** båda utfilerna finns **och** `transkript.txt` är inte tom.
- Avbryt = `process.terminate()`. Halvfärdiga utfiler tas bort.

### 6.4 Ordlistan: en per bolag

Ägarens beslut: det finns en ordlista per bolag. Någon gemensam, fast lista finns inte.

- **Val av bolag** görs i stoppdialogen (7.3): du väljer ett bolag som har använts förut eller skriver ett nytt. Bolagets ordlista visas då i dialogen och kan ändras där. När du bekräftar sparas ordlistan på bolaget, och den används nästa gång samma bolag väljs.
- **Ordlistan** är fri text med namn och facktermer skilda av komma.
- **Prompten** till modellen byggs så här: `Namn och termer: <ordlistan>.`
- **Inget bolag valt:** ingen ordlista skickas, och `--prompt` och `--carry-initial-prompt` utelämnas. Ordlistefältet i dialogen är då grått.
- **Tom ordlista på ett valt bolag:** bolaget sparas ändå (så att det finns att välja nästa gång), och flaggorna utelämnas.
- **Jämförelse av bolagsnamn:** utan hänsyn till stora och små bokstäver och till blanktecken i början och slutet. `Bolaget AB` och `bolaget ab ` är samma bolag; stavningen från första gången behålls.

Lagring: filen `~/Library/Application Support/TScribe/ordlistor.json`.

```json
{
  "bolag": [
    { "namn": "Bolaget AB", "ordlista": "Anna Lindqvist, EBITA, Nordenprogrammet", "senastAnvand": "2026-12-14T14:32:00Z" }
  ]
}
```

- Filen skrivs om i sin helhet vid varje ändring: först till en tillfällig fil, som sedan byts mot den riktiga, så att en krasch inte lämnar en halv fil.
- Den är vanlig text och kan säkerhetskopieras eller ändras för hand. Går den inte att läsa startar appen med en tom lista, döper om den trasiga filen till `ordlistor-trasig-<datum>.json` och loggar det.
- Listan i dialogen visas med det senast använda bolaget överst.

Längdgränser:

- **Hos modellen:** 223 token. whisper.cpp räknar halva textkontexten (448 / 2 = 224) minus en. Är prompten längre används bara de **sista** 223 token, med en varning i loggen (`initial prompt is too long`). Det är alltså ordlistans början som faller bort.
- *Utfall på Macen, steg 11:* gränsen är **500 tecken**, se nedan och Avvikelser.
- **I appen:** högst 600 tecken per ordlista. Fältet visar en räknare och tar inte emot fler tecken. Omräkningen från tecken till token (ungefär tre tecken per token för svenska namn) är en uppskattning, **att verifiera på Macen** genom att köra med fullt fält och se om varningen kommer. Justera gränsen efter det. *Utfall i steg 11:* med verkliga namn och termer blir det ungefär 2,3 tecken per token. 520 tecken gav ingen varning, 550 gav 232 token och varningen. Gränsen i appen är därför **500 tecken**; räknaren i dialogen visar `0 av 500 tecken`. Varningen skrivs bara ut med `--carry-initial-prompt`, som appen alltid skickar.
- Om varningen ändå finns i loggen efter en körning visar notisen tillägget i avsnitt 8.
- Prompten tar plats från den text modellen annars minns från föregående fönster. Det är avsikten med gränsen.

### 6.5 Språkval

Språket väljs i menyn (Svenska eller Engelska) och sparas. Stoppdialogen visar valet och låter dig ändra det för just den inspelningen. Det språk som gäller när du bekräftar dialogen styr både `-l` och modellfil.

### 6.6 Går 30 minuter på 10 minuter?

Det här är uppskattningar, inte mätningar. Byggsteg 9 mäter. *Första siffror från steg 8:* 40 sekunder tal på 11–22 sekunder och 200 sekunder på 40 sekunder, inklusive inläsning av modellen.

- KB-Whisper large har samma uppbyggnad som Whisper large-v3 **(att verifiera på Macen)**, så de två modellerna bör gå lika fort.
- 30 minuter är 60 fönster om 30 sekunder. Med Metal på en M1 Pro bör ett fönster ta ungefär 4–9 sekunder med strålbredd 5 (kodare 1,5–2,5 sekunder, resten avkodare). Det ger **4–9 minuter**, plus en halv minut för att läsa in modellen.
- Bedömning: **realistiskt för båda modellerna, men utan stor marginal.** Tal med mycket text per minut ligger i den övre änden.
- *Förhandsmätning i steg 9 (2026-12-14, M1 Pro med 8 prestandakärnor och 2 effektivitetskärnor, 16 GB):* 30,3 minuter upprepat syntetiskt tal (text A med Alva) transkriberades på **5,7 minuter**, 0,19 × realtid, med flaggorna i 6.3 oförändrade (`-t 6 -bs 5 -bo 5`). Ur whisper-loggen: inläsning av modellen 1,8 s, kodaren 0,82 s per fönster (61 fönster), strålsökningens avkodning 262 s, totalt 340 s. Kodaren går alltså fortare än uppskattningen ovan; det mesta av tiden är avkodningen. Ingen av åtgärderna i listan nedan behövs. Det riktiga måttet tas på en sändning i steg 16.
- Om mätningen hamnar över 10 minuter, pröva i den här ordningen och mät om efter varje:
  1. `-bs 2 -bo 2` (smalare sökning, något sämre text).
  2. `-bs 1` (girig avkodning).
  3. `-t 8` om Macen har 8 prestandakärnor.
  4. Röstdetektering (`--vad` med en särskild modellfil) som hoppar över tystnad. Kräver en modell till och ingår inte i första versionen.
- Den kvantiserade svenska modellen (`q5_0`) sparar minne och disk men väntas inte bli snabbare med Metal. Den är en utväg om minnet inte räcker (Mac med 16 GB bör klara den fulla).
- Känd svaghet: Whisper kan hitta på text under lång tystnad eller väntmusik, och med `--carry-initial-prompt` kan det den hittar på vara ordlistan. Dyker det upp i proven: lägg till `-sns` (undertrycker token som inte är tal) och pröva igen.

### 6.7 whisper hålls aktuell

Ägarens beslut: appen kontrollerar vid start och en gång om dygnet om Homebrew har en nyare whisper-cpp. Finns det en visas menyraden `Uppdatera whisper`, och ägaren väljer när. Uppdateringen görs aldrig under en inspelning eller en transkribering. Modellfilerna (KB-Whisper, large-v3) byts aldrig automatiskt.

**Kontrollen.** Appen frågar Homebrew, som redan vet vad som är installerat och hur versioner jämförs:

```
/opt/homebrew/bin/brew outdated --json=v2 --formula whisper-cpp
/opt/homebrew/bin/brew list --versions whisper-cpp
```

- `brew outdated` hämtar själv färska uppgifter innan det svarar, högst en gång per dygn (`HOMEBREW_AUTO_UPDATE_SECS`, standard 86400). Appen behöver därför inget eget nätverksanrop och ingen egen versionsjämförelse.
- Svaret är JSON. Finns en nyare version ser det ut så här; annars är listan `formulae` tom. Fältnamnen är hämtade ur `outdated.rb`; den exakta formen är **att verifiera på Macen**.

```json
{ "formulae": [ { "name": "whisper-cpp", "installed_versions": ["1.8.2"],
                  "current_version": "1.8.3", "pinned": false, "pinned_version": null } ],
  "casks": [] }
```

- `brew list --versions whisper-cpp` ger raden `whisper-cpp 1.8.2`, som är den installerade versionen när inget nyare finns. Versionsnumren här och i resten av dokumentet är exempel.
- *Utfall i steg 19 (Homebrew 2026-12, whisper 1.9.6):* formeln heter nu `whisper.cpp` (se 6.1), och appen frågar under det namnet. `brew outdated --json=v2 --formula whisper.cpp` svarar `{"formulae": [], "casks": []}` med avslutskod 0 när inget nyare finns; med en nyare version har posten fälten ovan, med `"name": "whisper.cpp"`. `brew list --versions whisper.cpp` ger `whisper.cpp 1.9.6`, och avslutskod 1 för en formel som inte finns. Svaren ligger som testdata i `BrewTest`. **Utan nätverk** (`https_proxy=http://127.0.0.1:9`) ger `brew outdated` också avslutskod 0 och en tom lista, men skriver `Error: Failed to download https://formulae.brew.sh/api/internal/packages.arm64_tahoe.jws.json!` på stderr. Avslutskoden räcker alltså inte: `Brew` räknar en rad som börjar med `Error:` på stderr som en misslyckad kontroll, och då ändras ingenting (`BrewTest.natverkNereOchSkrap`). `whisper-cli --version` finns i Homebrews version och ger `whisper.cpp version: 1.9.6`. Kontrollen nedan godkände den installerade `whisper-cli` med KB-Whisper; den riktiga körningen tog 5,0 sekunder. `whisper-cli --help` med den fulla sökvägen i Cellar (`/opt/homebrew/Cellar/whisper.cpp/1.9.6/bin/whisper-cli`) fungerar, vilket är ett första besked om att reservversionen går att köra.
- Miljö för alla anrop till `brew`: `PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin` (en app som startas från Finder har inte skalets `PATH`) och `HOMEBREW_NO_ENV_HINTS=1`. Sökvägen till `brew` kan bytas med den dolda inställningen `brewSokvag`; testerna använder det.

**Så att starten inte blir långsammare.**

- Den första kontrollen görs 15 sekunder efter start, på en egen bakgrundskö (`Process` med `qualityOfService = .utility`). Menyn väntar aldrig på den.
- Det senast kända svaret sparas i inställningarna (9.3), så menyn kan visa raden direkt vid nästa start, innan någon ny kontroll har gjorts.
- Därefter tittar en timer en gång i timmen: har det gått 24 timmar sedan den senaste lyckade kontrollen, eller en timme sedan en misslyckad, görs en ny. En timer per timme i stället för en per dygn, eftersom en Mac som sover hoppar över tider.
- Ingen kontroll görs medan en inspelning pågår eller kön inte är tom. Den görs vid nästa tillfälle.
- Tidsgräns 120 sekunder, därefter avslutas processen.

**Så att nätverksfel inte syns.** Varje fel i kontrollen – inget nätverk, avslutskod skild från 0, svar som inte går att tolka, tidsgränsen, `brew` saknas – ger en rad i `tscribe.log` och ingenting annat. Ingen ruta, ingen notis, och menyn behåller det som senast var känt. Det enda stället där ett fel syns är statusraden i inställningsfönstret (9.4), som visar när kontrollen senast lyckades. Utan nätverk väntas `brew outdated` varna på stderr och svara utifrån de uppgifter det redan har **(att verifiera på Macen)**.

**Vad menyn visar.** Raderna står i 7.2. Både installerad och tillgänglig version visas: `Uppdatera whisper (1.8.2 → 1.8.3)`. Raden går att välja bara när ingen inspelning pågår, kön är tom och ingen annan uppdatering körs; annars är den grå och säger varför. Ingen notis skickas och ikonen ändras inte när en ny version finns. Är formeln låst med `brew pin` (`pinned` är sant) visas ingen rad; inställningsfönstret säger att den är låst.

**Uppdateringen.** När raden väljs:

1. `whisperKontrollBehovs` sätts till sant (9.3), så att kontrollen görs även om appen avslutas eller kraschar mitt i.
2. `brew upgrade --formula whisper-cpp` körs med `HOMEBREW_NO_INSTALL_CLEANUP=1`, så att den gamla versionen ligger kvar i `/opt/homebrew/Cellar/whisper-cpp/<gammal version>/` tills den nya är kontrollerad **(att verifiera på Macen: sökvägen)**. *Utfall i steg 19:* mappen heter `Cellar/whisper.cpp/<version>/`. All utdata skrivs till `~/Library/Logs/TScribe/whisper-uppdatering-<datum>_<tid>.log`. Tidsgräns 20 minuter.
3. Den installerade versionen läses på nytt med `brew list --versions`. Är den densamma som förut har uppdateringen inte gjorts, och det räknas som ett fel (avsnitt 11).
4. Kontrollen nedan körs.
5. Godkänd kontroll: `brew cleanup whisper-cpp` tar bort den gamla versionen, `whisperReserv` töms, `whisperVerifieradVersion` sätts och notisen i avsnitt 8 skickas.

Homebrew kan vid samma tillfälle uppdatera paket som whisper-cpp bygger på. Det är Homebrews eget beteende och hindras inte.

**Under uppdateringen går det att spela in.** En inspelning får aldrig vänta på whisper. Stoppas en inspelning medan uppdateringen eller kontrollen körs läggs jobbet i kön och väntar där; det startar när kontrollen är klar.

**Kontrollen efteråt: fungerar whisper-cli fortfarande med de flaggor designen använder?** Den görs i två delar och tar under en minut.

1. *Flaggorna finns.* `whisper-cli --help` körs. Texten kommer på stderr och avslutskoden är 0 (enligt `cli.cpp`). Texten ska innehålla vart och ett av de långa namnen på flaggorna i 6.3: `--model`, `--file`, `--language`, `--threads`, `--beam-size`, `--best-of`, `--output-txt`, `--output-srt`, `--output-file`, `--print-progress`, `--prompt` och `--carry-initial-prompt`.
2. *En riktig körning.* Appen skapar en kort ljudfil med `/usr/bin/say -o <tillfällig mapp>/prov.aiff "Detta är ett prov av transkriberingen."` (systemets förvalda röst; vad den säger spelar ingen roll), omvandlar den med `Omvandlare` och kör `whisper-cli` med **samma kod som bygger det riktiga anropet** (`WhisperAnrop`), med prompten `Namn och termer: prov.` och modellen för det valda språket. Godkänt när avslutskoden är 0, stderr inte innehåller `error: unknown argument`, båda utfilerna finns och `transkript.txt` inte är tom. Tidsgräns 5 minuter. Raden om okänt argument behövs eftersom `whisper-cli` enligt `cli.cpp` skriver ut hjälptexten och ger avslutskod 0 när det får en flagga det inte känner till.

Finns ingen modell hämtad på datorn görs bara del 1, och det loggas.

Utfallen:

| Utfall | Vad appen gör | Vad användaren får veta |
|---|---|---|
| Båda delarna godkända | Den nya versionen används. | Notisen `whisper är uppdaterat` (avsnitt 8). |
| Bara `--carry-initial-prompt` saknas, resten godkänt | Den nya versionen används utan den flaggan (som i 6.3). | Notisen `whisper är uppdaterat` med tillägget att ordlistan bara verkar i början av varje inspelning. |
| Något annat faller, och den gamla versionen i Cellar klarar samma kontroll | `whisperReserv` sätts till den gamla versionens `whisper-cli`, och den används tills en senare version klarar kontrollen. Den gamla versionen städas inte bort. | Notisen `whisper 1.8.3 fungerar inte med TScribe`. Statusraden i inställningsfönstret säger vilken version som används. |
| Något annat faller, och den gamla versionen finns inte kvar eller klarar inte heller kontrollen | Jobb i kön misslyckas som vid `whisper-cli misslyckas` (avsnitt 11); ljudet sparas alltid. | Varningsrutan `whisper fungerar inte efter uppdateringen` (avsnitt 11) och en grå varningsrad i menyn tills en kontroll går igenom. |

Att den gamla versionen går att köra direkt ur Cellar efter att en ny har länkats in är **att verifiera på Macen** (steg 19). Fungerar det inte stryks tredje raden, och fjärde raden gäller i dess ställe.

**Om whisper byts utanför appen.** Kör någon `brew upgrade` i Terminal byts whisper-cpp utan att appen har valt det. Appen jämför därför den installerade versionen med `whisperVerifieradVersion` vid start och vid varje daglig kontroll. Skiljer de sig, eller är `whisperKontrollBehovs` sant, körs kontrollen ovan så snart inget spelas in och kön är tom. Ligger ett jobb i kön väntar det den minuten.

## 7. Menyn

Appen är en `MenuBarExtra` med menystil. Info.plist har `LSUIElement = true`, så appen har ingen Dock-ikon. Menyn byggs om varje gång den öppnas; tiden som visas är alltså tiden då menyn öppnades.

### 7.1 Ikonen

| Läge | Ikon |
|---|---|
| Vilar: ingen inspelning, tom kö | SF-symbolen `waveform`, mallbild (följer menyradens färg) |
| Spelar in, oavsett om något transkriberas samtidigt | `waveform` med en röd fylld prick nere till höger. Ritas som en egen `NSImage` med `isTemplate = false`, eftersom mallbilder blir enfärgade **(att verifiera på Macen)**. |
| Transkriberar eller hämtar modell, utan inspelning | SF-symbolen `hourglass`, mallbild |

När båda pågår visar ikonen inspelningen. Den röda pricken betyder att ljud tas upp just nu, och det är det som inte får missas. Att något också transkriberas syns i menyn.

### 7.2 Tillstånd och menyrader

Ägarens beslut: en ny inspelning kan startas medan en transkribering pågår. Appen har därför två tillstånd som löper oberoende av varandra:

```
Inspelning:   vilar ──Spela in──▶ spelarIn ──Stoppa och transkribera (bekräftad dialog)──▶ vilar
                                                        │
                                                        ▼ ett jobb läggs sist i kön
Kö:           tom ──▶ [jobb 1 körs] [jobb 2 väntar] …  ──klart/fel/avbrutet──▶ nästa jobb, till sist tom
```

**Kön**

- Ett jobb är en inspelnings mapp tillsammans med det språk och den prompt som gällde när dialogen bekräftades. Ändras språket i menyn eller bolagets ordlista därefter påverkas inte jobb som redan ligger i kön.
- **Ett jobb i taget.** Bara en `whisper-cli` körs åt gången; två samtidiga skulle dela på grafikkort och minne och båda bli långsammare. Jobben körs i den ordning de lades till.
- Det som görs **genast vid stopp**, utanför kön: filen stängs och packas om till `ljud.m4a` (3.3). Det tar några sekunder och ska inte vänta på en pågående transkribering; ljudet ska ligga färdigt på disk direkt.
- Det som görs **i kön**, per jobb: modellen hämtas om den saknas, ljudet omvandlas till 16 kHz, whisper-cli körs.
- Ett jobb som misslyckas eller avbryts stoppar inte kön; nästa jobb startar.
- Kön finns bara i minnet. Avslutas appen blir de jobb som inte är klara avbrutna inspelningar (9.1), som tas upp från menyn.
- Macen hålls vaken (avsnitt 4) så länge en inspelning pågår eller kön inte är tom.
- Kön står still medan whisper uppdateras eller kontrolleras (6.7). Jobb som läggs till under tiden väntar och startar när kontrollen är klar.

**Menyn** byggs av fyra delar uppifrån och ner: inspelningsdelen, ködelen (bara när kön inte är tom), underhållsdelen (bara när det finns något att uppdatera eller en uppdatering körs) och den fasta delen.

Inspelningsdelen när ingen inspelning pågår:

| Rad | Anmärkning |
|---|---|
| `Spela in från Safari` | Appens namn hämtas från den valda appen. Går att välja även när något transkriberas. |

Inspelningsdelen när en inspelning pågår:

| Rad | Anmärkning |
|---|---|
| `Spelar in från Safari – 12.34` | Grå rubrikrad. Tiden som `m.ss`, över en timme `h.mm.ss`. |
| `Inget ljud från Safari de senaste 20 sekunderna` | Visas bara när tystnadsvakten har slagit till. Grå rad med varningssymbol. |
| `Stoppa och transkribera…` | Öppnar stoppdialogen. |

Ködelen:

| Rad | Anmärkning |
|---|---|
| En av: `Hämtar språkmodellen – 1,2 av 3,1 GB` · `Förbereder Bolaget AB Q3…` · `Transkriberar Bolaget AB Q3 – 42 %` | Grå rubrikrad för det jobb som körs. Namnet är mappens namn utan datum. |
| `I kö: 1 inspelning` eller `I kö: 2 inspelningar` | Grå rad. Visas bara när något väntar. |
| `Avbryt transkriberingen` | Avbryter det jobb som körs; nästa i kön startar. Ljudet behålls, och inspelningen hamnar bland de avbrutna. Under modellhämtning lyder raden `Avbryt hämtningen`. |
| `Avbryt alla transkriberingar` | Visas bara när något väntar. Tömmer kön och avbryter det som körs. |
| `Väntar på att whisper uppdateras – Bolaget AB Q3` | Grå rubrikrad i stället för den första raden, när kön står still under en uppdatering eller kontroll av whisper (6.7). |

Underhållsdelen. Den visas bara när minst en av raderna gäller. ”Något pågår” betyder att en inspelning pågår, att kön inte är tom eller att en annan uppdatering körs.

| Rad | Anmärkning |
|---|---|
| `Uppdatera whisper (1.8.2 → 1.8.3)` | Visas när Homebrew har en nyare whisper-cpp (6.7). Installerad version till vänster, tillgänglig till höger. Startar uppdateringen direkt, utan fråga. |
| `Uppdatera whisper (1.8.2 → 1.8.3) – när inget pågår` | Samma rad, grå, när något pågår. Går inte att välja. |
| `Uppdaterar whisper till 1.8.3…` | Grå rubrikrad medan `brew upgrade` körs. |
| `Kontrollerar whisper 1.8.3…` | Grå rubrikrad medan kontrollen i 6.7 körs. |
| `whisper fungerar inte – se Inställningar` | Grå rad med varningssymbol. Visas efter en underkänd kontroll där inte heller den gamla versionen fungerar, tills en kontroll går igenom. |
| `Uppdatera TScribe (version från 14 dec)` | Visas när kodförrådet har en nyare version än den appen är byggd från (10.8). Datumet är den nya versionens. Startar uppdateringen direkt, utan fråga (10.9). |
| `Uppdatera TScribe (version från 14 dec) – när inget pågår` | Samma rad, grå, när något pågår. Går inte att välja. |
| `Uppdaterar TScribe – appen startar om när det är klart` | Grå rubrikrad medan den nya versionen byggs. Det går att spela in under tiden; då skjuts bytet upp (10.9). |

Den fasta delen:

| Rad | Anmärkning |
|---|---|
| `Senaste transkript` | Grå om inget finns. Öppnar det transkript som blev klart senast. |
| `Transkribera avbruten inspelning (14 dec 14.32)` | En rad per mapp som har ljud men saknar transkript och inte ligger i kön; de fem senaste, nyast överst. Öppnar dialogen i 7.3. |
| `Hämta språkmodellen för svenska (3,1 GB)` | Visas bara om modellen för det valda språket saknas och inte redan hämtas. Texten följer språket: `… för engelska (2,9 GB)`. |
| — | |
| `Språk` ▸ `Svenska` / `Engelska` | Bock vid det valda. Gäller inspelningar som stoppas härefter. |
| `Inställningar…` | Valet av app är låst under inspelning. |
| — | |
| `Avsluta TScribe` | Frågar först om något pågår, se 7.4. |

### 7.3 Stoppdialogen

Ett litet fönster som läggs överst (`NSApp.activate` behövs eftersom appen saknar Dock-ikon). **Inspelningen fortsätter medan dialogen är öppen** och stoppas först när du bekräftar. Ett felklick i menyn kostar därför ingenting.

| Del | Text |
|---|---|
| Fönstertitel | `Stoppa och transkribera` |
| Rubrik | `Inspelningen pågår – 31.07` (tiden räknar medan dialogen är öppen) |
| Fält 1, etikett | `Bolag` |
| Fält 1, typ | Kombinationsruta (`NSComboBox`): en lista med tidigare bolag, senast använda överst, och fri inmatning av ett nytt |
| Fält 1, platshållare | `Välj eller skriv ett bolag – lämna tomt för ingen ordlista` |
| Fält 2, etikett | `Ordlista för <bolaget>`; utan valt bolag `Ordlista` |
| Fält 2, platshållare | Med bolag: `Namn och facktermer, skilda av komma`. Utan bolag (fältet är grått): `Välj ett bolag för att använda en ordlista` |
| Fält 2, räknare | `0 av 600 tecken` |
| Fält 2, hjälptext | `Sparas för bolaget och används nästa gång.` |
| Fält 3, etikett | `Namn på inspelningen` |
| Fält 3, platshållare | `Lämna tomt för att använda klockslaget` |
| Väljare, etikett | `Språk` med valen `Svenska` och `Engelska`; förvalt är menyns val |
| Förvald knapp (Retur) | `Stoppa och transkribera` |
| Andra knappen (Esc) | `Fortsätt spela in` |

Så hänger fälten ihop:

- Inget bolag är förvalt. Sändningarna kommer från olika bolag, och ett fel förval ger fel ordlista utan att det märks.
- När ett tidigare bolag väljs fylls fält 2 med dess ordlista. När ett nytt bolag skrivs är fält 2 tomt och öppet.
- Fält 3 fylls med bolagets namn så länge du inte har skrivit något eget där. Du kan lägga till något (`Bolaget AB Q3`) eller byta ut det. Mappens namn följer fält 3 (9.1).
- Ändringar i ordlistan sparas på bolaget när du väljer `Stoppa och transkribera`, inte när du väljer `Fortsätt spela in`.

Samma dialog används för en avbruten inspelning, med rubriken `Avbruten inspelning från 14 dec 14.32`, knappen `Transkribera` och knappen `Avbryt`.

### 7.4 Frågor vid Avsluta

| Läge | Text | Knappar |
|---|---|---|
| Spelar in, tom kö | `En inspelning pågår. Om du avslutar sparas ljudet, men det transkriberas inte nu.` | `Avsluta` · `Fortsätt` |
| Ingen inspelning, ett jobb i kön | `En transkribering pågår. Om du avslutar får du starta den igen från menyn.` | `Avsluta` · `Fortsätt` |
| Ingen inspelning, flera jobb i kön | `3 transkriberingar är inte klara. Om du avslutar får du starta dem igen från menyn.` | `Avsluta` · `Fortsätt` |
| Spelar in, och kön är inte tom | `En inspelning pågår och 2 transkriberingar är inte klara. Om du avslutar sparas ljudet, men inget av det transkriberas nu.` (med ett jobb: `… och en transkribering är inte klar.`) | `Avsluta` · `Fortsätt` |

| whisper uppdateras eller kontrolleras | `whisper uppdateras. Om du avslutar nu görs kontrollen av den nya versionen nästa gång TScribe startar.` | `Avsluta` · `Fortsätt` |
| TScribe uppdateras | `TScribe uppdateras och startar snart om av sig själv. Om du avslutar nu fortsätter uppdateringen ändå.` | `Avsluta` · `Fortsätt` |

Pågår en uppdatering samtidigt som en inspelning eller en transkribering visas frågan om inspelningen eller transkriberingen; den väger tyngst. Avslutas appen medan `brew upgrade` körs får Homebrew göra klart, och kontrollen görs vid nästa start eftersom `whisperKontrollBehovs` är sant (6.7).

Vid Avsluta under inspelning stängs filen ordentligt (3.3 steg 1–3) innan appen går ner. Den whisper-process som körs avslutas, och dess halvfärdiga utfiler tas bort.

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
| whisper är uppdaterat och kontrollerat | `whisper är uppdaterat` | `Version 1.8.3 är installerad och kontrollerad.` | Ingenting |
| Uppdaterat, men `--carry-initial-prompt` saknas | `whisper är uppdaterat` | `Version 1.8.3 är installerad. Ordlistan verkar bara i början av varje inspelning med den här versionen.` | Ingenting |
| Den nya versionen klarar inte kontrollen, den gamla används | `whisper 1.8.3 fungerar inte med TScribe` | `TScribe använder version 1.8.2 tills vidare. Du behöver inte göra något.` | Loggen från kontrollen |
| `brew upgrade` misslyckades | `whisper kunde inte uppdateras` | `Version 1.8.2 används som förut. Klicka för att se loggen.` | Loggen från uppdateringen |
| Appen har startat i en ny version | `TScribe är uppdaterad` | `Version från 14 dec 2026 (a1b2c3d).` | Ingenting |
| Bytet av app sköts upp | `Uppdateringen av TScribe väntar` | `En inspelning eller transkribering pågick när den nya versionen var färdigbyggd. Välj Uppdatera TScribe igen när den är klar.` | Ingenting |
| Uppdateringen av appen misslyckades | `TScribe kunde inte uppdateras` | Orsaken, se avsnitt 11 | `uppdatering.log` |

- **En notis per transkript.** Varje notis har mappens sökväg som identitet, så att en ny notis inte ersätter en äldre när flera transkript blir klara efter varandra.
- Mappens sökväg ligger i notisens `userInfo`. Klicket tas emot i `userNotificationCenter(_:didReceive:withCompletionHandler:)` och öppnas med `NSWorkspace.shared.open`.
- **Senaste transkript** i menyn öppnar samma `transkript.txt`. Sökvägen sparas i inställningarna när ett transkript blir klart. Finns filen inte längre är raden grå.
- Om användaren har nekat notiser fungerar allt annat; texten nås genom **Senaste transkript**.
- Ingen notis skickas när en ny version av whisper eller av appen *finns*. Det syns bara som en rad i menyn (7.2). Notiserna ovan gäller det som händer efter att du har valt att uppdatera.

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
- Namnet är det som står i dialogens fält `Namn på inspelningen`. Fältet fylls med bolagets namn när ett bolag väljs och kan ändras (7.3). Bolaget styr alltså mappens namn bara som förslag; det finns ingen undermapp per bolag.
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
| Ordlistor per bolag | `~/Library/Application Support/TScribe/ordlistor.json` (format i 6.4) |
| Loggar | `~/Library/Logs/TScribe/` (appens egen logg `tscribe.log` och en whisper-logg per körning; loggar äldre än 30 dagar tas bort vid start) |
| Inställningar | `UserDefaults`, domänen `se.eqe.tscribe` (filen `~/Library/Preferences/se.eqe.tscribe.plist`) |
| Koden, på en dator som bara använder appen | `~/Library/Application Support/TScribe/Kod/` (en klon av kodförrådet, med byggresultatet i `.build/` och `bygge/`; se 10.7) |
| Markering att appen är upptagen | `~/Library/Application Support/TScribe/upptagen` (finns så länge en inspelning pågår eller kön inte är tom; innehåller appens process-id; se 10.9) |
| Logg från uppdatering av appen | `~/Library/Logs/TScribe/uppdatering.log` (skrivs över vid varje uppdatering) |
| Loggar från uppdatering av whisper | `~/Library/Logs/TScribe/whisper-uppdatering-<datum>_<tid>.log` |

Allt i tabellen finns per dator. Ingenting delas eller synkas mellan datorerna, inte heller `~/Transkriberingar/`. Installationskommandot och uppdateringarna rör aldrig transkript, ordlistor, inställningar eller modeller.

### 9.3 Inställningar

| Nyckel | Typ | Standard | Sätts i |
|---|---|---|---|
| `fangstPaketID` | sträng | `com.apple.Safari` | Inställningsfönstret |
| `sprak` | `sv` eller `en` | `sv` | Menyn |
| `senasteTranskript` | sökväg | saknas | Appen själv |
| `whisperSokvag` | sökväg | saknas | `defaults write se.eqe.tscribe whisperSokvag <sökväg>` |
| `whisperReserv` | sökväg | saknas | Appen själv, när en ny version inte klarar kontrollen (6.7) |
| `whisperInstallerad` | sträng, t.ex. `1.8.2` | saknas | Appen själv, vid varje kontroll |
| `whisperTillganglig` | sträng, t.ex. `1.8.3` | saknas | Appen själv; saknas när inget nyare finns |
| `whisperVerifieradVersion` | sträng | saknas | Appen själv, efter godkänd kontroll |
| `whisperKontrollBehovs` | sant eller falskt | falskt | Appen själv, före `brew upgrade` |
| `whisperKontrolleradSenast` | tidpunkt | saknas | Appen själv, efter varje lyckad fråga till Homebrew |
| `appTillgangligCommit`, `appTillgangligDatum` | sträng, datum | saknas | Appen själv, när kodförrådet har en nyare version (10.8) |
| `appKontrolleradSenast` | tidpunkt | saknas | Appen själv, efter varje lyckad fråga till kodförrådet |
| `appKontrollFel` | `inloggning`, `kodmappSaknas`, `annat` eller saknas | saknas | Appen själv; visas i inställningsfönstret |
| `senastKordCommit` | sträng | saknas | Appen själv, vid start; används för notisen `TScribe är uppdaterad` |
| `kontrolleraUppdateringar` | sant eller falskt | sant | `defaults write`; falskt stänger av båda kontrollerna |
| `brewSokvag` | sökväg | `/opt/homebrew/bin/brew` | `defaults write`; används av testerna |
| `kodmapp` | sökväg | saknas | `defaults write`; går före `TScribeKodmapp` i Info.plist (10.7); används av testerna |

Var appen är byggd ifrån står inte i inställningarna utan i appens Info.plist (10.7), så att uppgiften följer den installerade appen.

### 9.4 Inställningsfönstret

Ett SwiftUI-fönster (`Settings`-scen) som öppnas från menyn med `SettingsLink`. Fönstret kan hamna bakom andra fönster i en app utan Dock-ikon; anropa `NSApp.activate` när det öppnas **(att verifiera på Macen)**. *Utfall i steg 12:* med `NSApp.activate` och `orderFrontRegardless` när fönstret visas kommer det överst; ägaren har prövat det.

| Del | Text |
|---|---|
| Fönstertitel | `Inställningar` |
| Väljare | `App att spela in`. Listan har de webbläsare som är installerade (Safari, Chrome, Firefox, Edge, Arc, Brave, efter paket-id) och därunder övriga appar som är igång och har fönster. |
| Hjälptext under väljaren | `Allt ljud från appen spelas in, inte en enskild flik.` |
| Avsnitt | `Ordlistor`. Till vänster en lista med bolagen, senast använda överst. Till höger det valda bolagets ordlista i ett textfält med räknaren `0 av 600 tecken`. Under listan knapparna `Lägg till bolag…` och `Ta bort`. |
| Hjälptext under ordlistan | `Namn och facktermer, skilda av komma. Skickas med till modellen när bolaget väljs vid stopp.` |
| Fråga vid Ta bort | `Ta bort Bolaget AB och dess ordlista?` Knappar: `Ta bort` · `Avbryt` |
| Tom lista | `Inga bolag ännu. De läggs till när du väljer ett bolag vid stopp.` |
| Statusrad 1 | `Svenska (KB-Whisper large): hämtad` eller `inte hämtad` med knappen `Hämta` |
| Statusrad 2 | `Engelska (Whisper large-v3): hämtad` eller `inte hämtad` med knappen `Hämta` |
| Statusrad 3 | `whisper-cli: /opt/homebrew/bin/whisper-cli` eller `whisper-cli saknas. Installera med: brew install whisper-cpp` |
| Statusrad 4 | `Behörighet att spela in ljud: tillåten` eller `inte tillåten` med knappen `Öppna Systeminställningar` |
| Statusrad 5, whisper-version | En av: `whisper 1.8.2 – senaste versionen. Kontrollerad 14 dec 09.12.` · `whisper 1.8.2 – version 1.8.3 finns.` med knappen `Uppdatera` (grå när något pågår) · `whisper 1.8.2 används – version 1.8.3 fungerar inte med TScribe.` · `whisper 1.8.3 fungerar inte. Kör i Terminal: brew reinstall whisper-cpp` med knappen `Kontrollera igen` · `whisper 1.8.2 – låst i Homebrew (brew pin), kontrolleras inte.` · `Homebrew hittades inte – whisper kontrolleras inte.` |
| Statusrad 6, appens version | En av: `TScribe – version från 12 dec 2026 (a1b2c3d). Kontrollerad 14 dec 09.12.` · `TScribe – version från 12 dec 2026 (a1b2c3d). Version från 14 dec finns.` med knappen `Uppdatera` (grå när något pågår) · `… Kunde inte kontrollera: den här datorn är inte inloggad på GitHub. Kör installationskommandot i Terminal igen.` · `… Kunde inte kontrollera: kodmappen saknas. Kör installationskommandot i Terminal igen.` · `… Byggd från en kodmapp med egna ändringar – uppdateras för hand.` |
| Knapp under statusraderna | `Sök efter uppdateringar nu`. Gör båda kontrollerna direkt. Grå medan en inspelning pågår eller kön inte är tom. Det här är det enda stället där en misslyckad kontroll visas: raden får då tillägget `Senaste försöket misslyckades 14 dec 10.05.` |

Datum i statusraderna skrivs som i menyn (`14 dec 09.12`). Har ingen kontroll lyckats ännu står `Inte kontrollerad ännu.` i stället för `Kontrollerad …`.

Ordlistorna går alltså att ändra på två ställen: i stoppdialogen, där det oftast sker, och här, där det också går att ta bort ett bolag. Ett bolag byter inte namn; ta bort det och lägg till ett nytt.

## 10. Signering och behörighet

### 10.1 Varför frågan annars kommer tillbaka

macOS knyter en behörighet till appens paket-id och dess **signeringskrav** (designated requirement). En app som signeras utan certifikat (ad hoc) får ett krav som bygger på kodens kontrollsumma. Varje ombyggnad ger då en ny kontrollsumma, och systemet ser en ny app och frågar igen. En app som signeras med ett certifikat får ett krav som lyder ungefär `identifier "se.eqe.tscribe" and certificate leaf = H"…"`. Det är detsamma vid varje bygge, så länge paket-id och certifikat är desamma **(att verifiera på Macen i byggsteg 2 och 3)**.

*Utfall på Macen, steg 2 och 3:* kravet var ordagrant detsamma efter ombyggnad (steg 2), och behörigheten följde med: kedjeprovets fall `ombyggd` byggde om appen med en ändrad källrad och spelade sedan in utan att tillståndet blev `behorighetSaknas` (steg 3).

### 10.2 Certifikatet

Ägarens beslut: ett självsignerat certifikat för kodsignering, med namnet `TScribe Signering`, skapas en gång i ägarens inloggningsnyckelring. Inget Apple-utvecklarkonto behövs. Sessionen kör skriptet, men ägaren måste vara med: nyckelringen kan fråga efter lösenord.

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
- *Utfall på Macen, steg 2 (2026-12-14):* skriptet fungerar som det står med macOS egen `/usr/bin/openssl` (LibreSSL 3.3.6); ingen flagga behövde ändras. `security import` frågade inte efter något. Certifikatet listas som `"TScribe Signering" (CSSMERR_TP_NOT_TRUSTED)` under Matching identities och inte under Valid identities, och signering fungerar ändå. Första gången `codesign` använde nyckeln frågade nyckelringen efter inloggningslösenordet (Macens lösenord), och ägaren valde Tillåt alltid; därefter inga fler frågor. Signeringskravet blev `identifier "se.eqe.tscribe" and certificate leaf = H"8e9fe62a…"` och var ordagrant detsamma efter en ombyggnad med en ändrad källrad (10.1 bekräftat för själva kravet; att behörigheten följer med prövas i steg 3).
- Certifikatet gäller i tio år. Om det skapas om kommer behörighetsfrågan en gång till.
- Den privata nyckeln finns bara i nyckelringen och ska inte checkas in.
- **Varje dator har sitt eget certifikat.** Det skapas av samma skript första gången installationskommandot körs på datorn (10.6) och flyttas aldrig mellan datorer. Signeringskravet skiljer sig därför mellan datorerna men är detsamma från bygge till bygge på en och samma dator, och det är det behörigheten hänger på (10.10).

### 10.3 Bygge utan Xcode-projekt

Koden är ett Swift-paket. Skriptet `skript/bygg.sh` bygger, sätter ihop `.app`-mappen, signerar och installerar. Utdraget visar huvudappen; spelarappen för kedjeprovet (14.3) sätts ihop och signeras på samma sätt, med `Resurser/Spelare-Info.plist`, till `/Applications/TScribeSpelare.app`.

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
| `CFBundleURLTypes` | Schemat `tscribe`. Lyds bara i provläge (14.3). |
| `NSAudioCaptureUsageDescription` | Bara om processtappar används: `TScribe spelar in ljudet från din webbläsare för att kunna transkribera det.` |

I steg 17 och 18 får skriptet två tillägg: det stämplar Info.plist med var appen är byggd ifrån (10.7), och det får flaggan `--forsiktigt` för uppdateringar (10.9). Utan flaggan gör det som ovan.

Appen körs alltid från `/Applications/TScribe.app`. Den får inte startas med `swift run` eller direkt ur Xcode: då körs den nakna programfilen utan paket, och behörigheter och notiser hamnar på fel identitet eller fungerar inte.

### 10.4 Xcode eller bara kommandoradsverktygen

Upplägget fungerar med båda. Skillnaderna:

| | Bara kommandoradsverktygen | Full Xcode |
|---|---|---|
| Bygga, signera, köra | Ja, med `skript/bygg.sh` | Ja, med samma skript |
| Redigera och felsöka | Valfri redigerare; felsökning med loggfilen och `log stream` | `Package.swift` kan öppnas i Xcode för redigering och kodkomplettering. Bygget för körning görs ändå med skriptet. |
| Tester på nivå 1 (`swift test`) | Ja, med `skript/test.sh` (utfall i steg 0, se 14.2). | Ja |
| Ikoner | Menyikonen är en SF-symbol. Appikon behövs inte utan Dock-ikon. Inga bildkataloger (`.xcassets`) används, eftersom de kräver Xcode. | Samma |
| Makron | `@Observable` och `#Preview` undviks; tillståndet hålls i en `ObservableObject` med `@Published`. | Samma kod |

### 10.5 Behörighetsfrågan i appen

- Vid **Spela in** anropas först `CGPreflightScreenCaptureAccess()`. Är svaret nej anropas `CGRequestScreenCaptureAccess()`, som visar systemets fråga första gången.
- Efter att behörigheten har slagits på i Systeminställningar behöver appen oftast startas om **(att verifiera på Macen)**. Appen säger det (avsnitt 11).
- För prov: `tccutil reset ScreenCapture se.eqe.tscribe` nollställer behörigheten så att frågan kan framkallas på nytt **(att verifiera på Macen: tjänstens namn)**.

### 10.6 Installation på flera datorer: ett kommando

Ägarens beslut: varje dator bygger appen själv, med ett enda kommando. Det kostar ingenting, kräver inget Apple-utvecklarkonto och ingen notarisering. Varje dator behöver kommandoradsverktygen och Homebrew, får sitt eget självsignerade certifikat och uppdateras genom att kommandot körs igen eller från en menyrad i appen (10.9).

Ägaren har också bestämt: alla datorerna är Apple Silicon-Macar med macOS 14 eller senare, och transkript, ordlistor och inställningar finns per dator och delas inte.

Varför det fungerar utan notarisering: en app som byggs på datorn där den körs har inte den karantänmärkning som nedladdade appar får, så Gatekeeper prövar den inte **(att verifiera på Macen, steg 20)**.

**Kommandot har två delar.** Startraden klistras in i Terminal och skaffar koden. Skriptet `skript/installera.sh` i koden gör resten. Startraden behövs eftersom kodförrådet är privat: skriptet går inte att hämta förrän datorn är inloggad på GitHub (10.8).

Startraden, som den står i README:

```
/bin/bash -c 'set -e; [ "$(uname -m)" = arm64 ] || { echo "TScribe kräver en Mac med Apple Silicon."; exit 1; }; K="$HOME/Library/Application Support/TScribe/Kod"; if [ ! -d "$K/.git" ]; then [ -x /opt/homebrew/bin/brew ] || /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"; eval "$(/opt/homebrew/bin/brew shellenv)"; command -v gh >/dev/null || brew install gh; gh auth status --hostname github.com >/dev/null 2>&1 || gh auth login --hostname github.com --git-protocol https --web; mkdir -p "$(dirname "$K")"; gh repo clone EQEJohan/TScribe "$K"; fi; exec /bin/bash "$K/skript/installera.sh"'
```

Den gör detta, och hoppar över det som redan är gjort:

1. Stannar med ett meddelande om Macen inte är Apple Silicon.
2. Finns koden redan på sin plats (10.7) går den direkt till punkt 6.
3. Installerar Homebrew med Homebrews eget installationsskript om `/opt/homebrew/bin/brew` saknas. Det skriptet installerar också Xcodes kommandoradsverktyg om de saknas (enligt `install.sh`) och frågar efter datorns lösenord.
4. Installerar `gh` med Homebrew och loggar in på GitHub om datorn inte redan är inloggad (`gh auth login --web`: en engångskod visas i Terminal och skrivs in i webbläsaren).
5. Klonar kodförrådet till `~/Library/Application Support/TScribe/Kod/`.
6. Lämnar över till `skript/installera.sh`.

Att raden går igenom på en ny Mac är **att verifiera på Macen** (steg 20); den är bara syntaxkontrollerad med `bash -n`.

*Utfall på ägarens utvecklingsdator, steg 17:* punkt 6 behövde ingen inloggning. `git ls-remote origin` fungerade redan, eftersom git:s inloggningshjälp är `osxkeychain` med en sparad inloggning; `gh` användes inte.

**`skript/installera.sh`** körs från den kodmapp det ligger i. Varje punkt kontrollerar först och gör något bara om det behövs:

| Nr | Kontrollerar | Gör om det saknas | Frågar ägaren efter |
|---|---|---|---|
| 1 | `uname -m` är `arm64` och `sw_vers -productVersion` är 14.0 eller senare | Stannar: `TScribe kräver en Mac med Apple Silicon och macOS 14 eller senare.` | – |
| 2 | Att appen inte är upptagen: filen `upptagen` (9.2) finns inte, eller dess process-id lever inte | Stannar med avslutskod 3: `TScribe spelar in eller transkriberar. Vänta tills det är klart och kör kommandot igen.` | – |
| 3 | `/opt/homebrew/bin/brew` finns | Kör Homebrews installationsskript | Datorns lösenord och ett Retur. Kontot måste få administrera datorn. |
| 4 | `xcode-select -p` ger en sökväg och `swift --version` fungerar | Kör `xcode-select --install`, som öppnar systemets installationsruta, och stannar: `Installera kommandoradsverktygen i rutan som öppnades och kör sedan kommandot igen.` Behövs normalt inte, eftersom punkt 3 redan har installerat dem. | Ett klick i rutan |
| 5 | `brew list --versions whisper-cpp` ger en rad | `brew install whisper-cpp`. En version som redan finns uppgraderas inte här; det gör menyraden (6.7). | – |
| 6 | `git ls-remote origin` fungerar utan att fråga (med `GIT_TERMINAL_PROMPT=0`) | `brew install gh`, `gh auth login --hostname github.com --git-protocol https --web`, `gh auth setup-git --hostname github.com` | Inloggning på GitHub i webbläsaren, med engångskoden från Terminal |
| 7 | Kodmappen står på grenen `main` och har inga egna ändringar (`git status --porcelain` är tom) | Är det så: `git pull --ff-only origin main`, och om skriptet självt ändrades startar det om sig med `exec`. Är det inte så (ägarens utvecklingsdator): skriver `Kodmappen har egna ändringar – bygger det som finns.` och hämtar ingenting. | – |
| 8 | `security find-identity -p codesigning` listar `TScribe Signering` | Kör `skript/skapa-certifikat.sh` (10.2). **Ett certifikat som finns skapas aldrig om**; då skulle behörighetsfrågan komma tillbaka. | Nyckelringen kan fråga efter inloggningslösenordet, och första gången `codesign` använder nyckeln: Tillåt alltid |
| 9 | – | `skript/bygg.sh --forsiktigt` (10.9): bygger, signerar, byter appen i `/Applications` och startar den | – |
| 10 | – | Skriver avslutningstexten nedan | – |

Avslutningstexten:

```
TScribe är installerad.
Det som återstår görs i appen, en gång på den här datorn:
  1. Välj Hämta språkmodellen för svenska i menyn (3,1 GB).
  2. Välj Spela in från Safari. macOS frågar om TScribe får spela in skärm och systemljud.
     Slå på TScribe i Systeminställningar och starta om appen.
  3. Tillåt notiser när macOS frågar.
```

Vid en omkörning där appen redan fanns lyder första raden `TScribe är uppdaterad.` och resten skrivs inte.

**Det är ofarligt att köra kommandot igen.** Det är också så en avbruten installation återupptas och ett av de två sätten att uppdatera. Skriptet

- installerar inget som redan finns och uppgraderar inget annat än appen,
- skapar aldrig om certifikatet,
- rör aldrig `~/Transkriberingar/`, ordlistorna, inställningarna, modellerna eller behörigheterna,
- hämtar kod bara framåt (`--ff-only`) och aldrig över egna ändringar,
- stannar om appen spelar in eller transkriberar.

Med flaggan `--torrkorning` gör skriptet ingenting utom att skriva en rad per punkt, `finns` eller `skulle göras`. Testerna använder den (14.2).

Startad från appen (10.9) får skriptet flaggan `--fran-appen`. Då görs inget som kräver en människa vid Terminal: saknas något i punkt 3–6 eller 8 avslutas skriptet med en kod som appen översätter till en text (avsnitt 11).

| Avslutskod | Betydelse |
|---|---|
| 0 | Klart. |
| 3 | Appen var upptagen. Inget har bytts. |
| 4 | Kodmappen har egna ändringar eller står inte på `main` (bara med `--fran-appen`). |
| 5 | Något saknas som kräver Terminal: Homebrew, kommandoradsverktygen, whisper-cpp eller certifikatet (bara med `--fran-appen`). |
| 6 | Koden kunde inte hämtas: inget nätverk, eller datorn är inte inloggad på GitHub. |
| annat | Bygget eller signeringen misslyckades. |

Tid och utrymme, som uppskattningar **(att verifiera på Macen, steg 20)**: en halvtimme första gången, det mesta nedladdning, och cirka 10 GB med kommandoradsverktyg, Homebrew, whisper-cpp, byggresultat och den svenska modellen. En omkörning tar ett par minuter.

### 10.7 Var koden ligger

- **På en dator som bara använder appen:** `~/Library/Application Support/TScribe/Kod/`. Mappen syns inte i Finder om man inte letar, den följer med i säkerhetskopior och den kan tas bort; då hämtar startraden den på nytt.
- **På ägarens utvecklingsdator:** där den lokala sessionen har sin klon. `installera.sh` använder alltid den kodmapp det självt ligger i.

Appen får veta var den är byggd ifrån genom att `bygg.sh` skriver in det i den byggda appens Info.plist, före signeringen:

| Nyckel | Värde | Hämtas med |
|---|---|---|
| `TScribeKodmapp` | Kodmappens sökväg | `git rev-parse --show-toplevel` |
| `TScribeCommit` | Den version appen är byggd från | `git rev-parse HEAD` |
| `TScribeCommitDatum` | Den versionens datum | `git log -1 --format=%cI` |
| `TScribeEgnaAndringar` | Sant om kodmappen hade ändringar som inte är incheckade | `git status --porcelain` |

Värdena skrivs med `/usr/libexec/PlistBuddy` **(att verifiera på Macen)**. De ändrar inte signeringskravet, som bara bygger på paket-id och certifikat (10.1). Appens version visas som datum och kort versionsnummer, `version från 12 dec 2026 (a1b2c3d)`; `CFBundleShortVersionString` behålls som den är.

### 10.8 Hur appen får veta att en nyare version finns

**Vad det privata kodförrådet betyder.** En fråga från appen rakt till GitHub, utan inloggning, får svaret att förrådet inte finns. Appen kan alltså inte bara hämta en fil med versionsnumret. Någon inloggning måste finnas på varje dator, och det finns tre ställen att lägga den:

| Alternativ | Vad användaren gör på varje dator | Bedömning |
|---|---|---|
| **Privat förråd, inloggning med `gh`** (valt) | Loggar in på GitHub i webbläsaren en gång under installationen, med en engångskod. | Inloggningen sparas i nyckelringen av `gh`. Appen har ingen egen hemlighet. |
| Publikt förråd | Ingenting. Startraden blir en kort `curl`-rad. | Enklast, men koden och det här dokumentet blir läsbara för alla. Det är ägarens beslut och går inte säkert att ta tillbaka. |
| Privat förråd, läsnyckel som kopieras till varje dator | Flyttar en nyckelfil till datorn (AirDrop eller USB) och håller reda på den. | Fler steg och en hemlighet att tappa bort. |

Frågan är ställd till ägaren. Tills svaret kommer gäller det första alternativet. Väljer ägaren ett publikt förråd ändras bara startraden och punkt 6 i `installera.sh`, som då aldrig behöver göra något; kontrollen nedan är densamma.

**Kontrollen.** Appen frågar inte GitHub själv. Den ber `git` i kodmappen göra det, och `git` använder den inloggning som `gh` har ställt in på datorn (`gh auth setup-git` skriver in `gh` med full sökväg som git:s inloggningshjälp, enligt källkoden):

```
/usr/bin/git -C <kodmapp> fetch --quiet origin main
/usr/bin/git -C <kodmapp> rev-list --count <TScribeCommit>..origin/main
/usr/bin/git -C <kodmapp> log -1 --format=%H%n%cI origin/main
```

- Ger den andra raden ett tal större än noll finns en nyare version. Den tredje radens svar sparas i `appTillgangligCommit` och `appTillgangligDatum` (9.3), och menyraden `Uppdatera TScribe (version från 14 dec)` visas.
- Miljö: `GIT_TERMINAL_PROMPT=0`, så att `git` aldrig väntar på ett lösenord som ingen kan skriva in, och samma `PATH` som i 6.7.
- **När:** tillsammans med whisper-kontrollen (6.7): 15 sekunder efter start, därefter en gång om dygnet, i bakgrunden, aldrig medan en inspelning pågår eller kön inte är tom. Tidsgräns 60 sekunder.
- **Fel syns inte.** Inget nätverk, ingen inloggning, ingen kodmapp: en rad i `tscribe.log`, `appKontrollFel` sätts, och statusraden i inställningsfönstret (9.4) säger vad som är fel. Ingen ruta och ingen notis. Att skilja ”inte inloggad” från ”inget nätverk” görs på felutskriften från `git` **(att verifiera på Macen)**; går det inte att skilja dem visas den allmänna texten.
- *Utfall i steg 18:* utan nätverk (`https_proxy=http://127.0.0.1:9`) skriver `git fetch` `fatal: unable to access '…': Failed to connect to 127.0.0.1 port 9 after 0 ms: Couldn't connect to server` och ger avslutskod 128. Utan inloggning skriver git, med `GIT_TERMINAL_PROMPT=0`, `could not read Username … terminal prompts disabled` (och för ett privat förråd som inte syns: `Repository not found`). De två felen går alltså att skilja på texten; `Appkontroll.tolkaFel` gör det.
- Ingen kontroll görs om `TScribeEgnaAndringar` är sant (utvecklingsdatorn mitt i ett arbete) eller om `kontrolleraUppdateringar` är falskt.
- `/usr/bin/git` finns på varje dator som har byggt appen, eftersom kommandoradsverktygen krävs för bygget.

### 10.9 Uppdatering från menyn

Menyraden `Uppdatera TScribe (version från 14 dec)` gör samma sak som att köra kommandot igen. Den går att välja bara när ingen inspelning pågår, kön är tom och whisper inte uppdateras; annars är den grå med tillägget `– när inget pågår` (7.2).

En app kan inte byta ut sig själv medan den kör. Därför startar den skriptet som en egen process och låter skriptet göra bytet:

1. Appen startar `/bin/bash <kodmapp>/skript/installera.sh --fran-appen` med `Process`. **Utdata går till filen `~/Library/Logs/TScribe/uppdatering.log`, inte till ett rör.** Ett rör skulle brytas när appen avslutas, och skriptet skulle dö mitt i bytet.
2. Menyn visar `Uppdaterar TScribe – appen startar om när det är klart`. Appen fungerar som vanligt medan den nya versionen hämtas och byggs, ett par minuter.
3. Skriptet hämtar koden och kör `bygg.sh --forsiktigt`.
4. `bygg.sh --forsiktigt` bygger och signerar den nya appen i kodmappen. **Först när det har lyckats** rörs den installerade appen. Misslyckas bygget körs den gamla versionen vidare, orörd.
5. Strax före bytet läser skriptet filen `upptagen` (9.2; i provläge den fil som appen pekar ut med miljövariabeln `TSCRIBE_UPPTAGEN`). Pågår en inspelning eller en transkribering avbryts bytet med avslutskod 3, och den färdigbyggda appen ligger kvar i kodmappen.
6. Annars: den nya appen kopieras till `/Applications/TScribe.app.ny`, den gamla appen avslutas (`pkill -x TScribe`, och skriptet väntar tills processen är borta, högst 10 sekunder), mapparna byter plats och den nya appen startas med `open`.
7. Den nya appen ser vid start att `TScribeCommit` skiljer sig från `senastKordCommit` och skickar notisen `TScribe är uppdaterad` (avsnitt 8). Första gången på en dator, när `senastKordCommit` saknas, skickas ingen notis.

Det som ändras i `bygg.sh` jämfört med 10.3: stämplingen i 10.7 (steg 17), och flaggan `--forsiktigt` med punkt 5 och 6 ovan (steg 18). Utan flaggan gör skriptet som förut, så den lokala sessionens arbetssätt ändras inte.

**En inspelning eller transkribering som pågår:**

- *När raden väljs:* den går inte att välja.
- *Som startar medan den nya versionen byggs:* inspelningen får starta. Den får aldrig vänta på en uppdatering. Bytet skjuts då upp (punkt 5), appen får avslutskod 3 från skriptet och skickar notisen `Uppdateringen av TScribe väntar`. Menyraden finns kvar, och nästa försök går fort eftersom det mesta redan är byggt.
- *Luckan mellan kontrollen i punkt 5 och avslutet i punkt 6* är någon sekund. Startar en inspelning just då avbryts den, och ljudet fram till dess finns kvar som en avbruten inspelning (3.4). Det godtas som känd begränsning.

Appen får skriptets avslutskod bara när bytet *inte* blev av; annars är appen redan avslutad. Koderna 3–6 och övriga översätts till texterna i avsnitt 11.

Att skriptet lever vidare när appen som startade det avslutas, och att `codesign` får använda nyckeln utan ny fråga när det startas från appen och inte från Terminal, är **att verifiera på Macen** (steg 18). *Utfall i steg 18:* båda stämmer. I `sjalvuppdatering` levde skriptet vidare efter att appen avslutats, bytte appen och startade den nya; `codesign` frågade inte, och signeringskravet var detsamma efteråt.

### 10.10 Behörigheten: en gång per dator, och den överlever uppdateringar

- Inspelningsbehörigheten hör till datorn. Den ges en gång på varje dator, första gången **Spela in** väljs där (10.5). Den går inte att ta med från en annan dator.
- Den överlever uppdateringar av samma skäl som den överlever ombyggnader (10.1): varje bygge på datorn signeras med datorns eget certifikat, så signeringskravet är detsamma. Det gäller både uppdatering från menyn och omkörning av kommandot.
- Den överlever inte att certifikatet tas bort ur nyckelringen eller att datorn installeras om. Då skapar `installera.sh` ett nytt certifikat, och frågan kommer en gång till.
- Frågan om notiser är också en per dator.
- På macOS 15 och senare kommer systemets återkommande påminnelse (2.1) på varje dator för sig.

Prövas automatiskt av fallen `ombyggd` och `sjalvuppdatering` (14.3), och av ägaren på den andra datorn i steg 20.

### 10.11 README

`README.md` i kodförrådets rot är det en människa följer på den andra datorn. Den läses på github.com, inloggad. Texten, ordagrant:

````markdown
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
````

Raden i README och raden i 10.6 ska vara teckenlika; `InstallationTest` (14.2) jämför dem.

## 11. Felfall

Fel som kräver ett beslut visas som en varningsruta (`NSAlert`). Fel som inträffar när användaren inte tittar kommer som notis.

| Fel | Hur det upptäcks | Vad appen gör | Text |
|---|---|---|---|
| Webbläsaren är inte igång | Paket-id:t finns inte i `SCShareableContent.applications` | Startar ingen inspelning. Varningsruta. | `Safari är inte igång.` / `Starta Safari och sändningen, och välj sedan Spela in igen.` Knapp: `OK` |
| Behörigheten är nekad | `CGPreflightScreenCaptureAccess()` ger nej efter frågan, eller `SCShareableContent` kastar fel | Startar ingen inspelning. Varningsruta. | `TScribe får inte spela in ljud.` / `Öppna Systeminställningar ▸ Integritet och säkerhet ▸ Inspelning av skärm och systemljud och slå på TScribe. Starta sedan om TScribe.` Knappar: `Öppna Systeminställningar` · `Avbryt` |
| Webbläsaren avslutas under inspelning | `stream(_:didStopWithError:)`, eller tystnadsvakten | Stänger filen ordentligt och avslutar inspelningen; kön påverkas inte. Notis. Inspelningen ligger under `Transkribera avbruten inspelning`. | `Inspelningen stoppades` / `Safari avslutades. Ljudet fram till dess är sparat.` |
| Disken är nästan full vid start | Ledigt utrymme under 1 GB (`volumeAvailableCapacityForImportantUsage`) | Startar ingen inspelning. Varningsruta. | `Disken är nästan full.` / `Det behövs minst 1 GB ledigt för att spela in och transkribera.` Knapp: `OK` |
| Disken blir full under inspelning | Kontroll var 30:e sekund: under 200 MB ledigt. Eller `AVAssetWriter` får status `.failed`. | Stänger filen medan det ännu finns plats och avslutar inspelningen; kön påverkas inte. Notis. | `Inspelningen stoppades` / `Disken är full. Ljudet fram till dess är sparat.` |
| Disken räcker inte för modellen | Ledigt utrymme under modellens storlek plus 1 GB | Hämtar inte. Varningsruta. | `Det finns inte plats för språkmodellen.` / `Den är 3,1 GB. Frigör utrymme och försök igen.` Knapp: `OK` |
| Modellen saknas när du stoppar | Filen finns inte | Hämtar den och fortsätter sedan av sig själv. Menyn visar hämtningen. | (menyraden `Hämtar språkmodellen – …`) |
| Modellhämtningen misslyckas | Fel från `URLSession`, eller kontrollen i 6.2 faller | Ljudet behålls. Notis. Inspelningen ligger under `Transkribera avbruten inspelning`. | `Språkmodellen kunde inte hämtas` / `Kontrollera nätverket. Ljudet är sparat; välj Transkribera avbruten inspelning för att försöka igen.` |
| whisper-cli saknas | Ingen av sökvägarna i 6.1 finns | Ljudet behålls. Varningsruta. | `whisper-cli är inte installerat.` / `Öppna Terminal och kör: brew install whisper-cpp. Ljudet är sparat; välj sedan Transkribera avbruten inspelning.` Knappar: `Kopiera kommandot` · `OK` |
| whisper-cli misslyckas | Avslutskod skild från 0, eller utfil saknas eller är tom | Ljudet och loggen behålls, `ljud-16k.wav` tas bort. Notis. | `Transkriberingen misslyckades` / `Ljudet är sparat. Välj Transkribera avbruten inspelning i menyn för att försöka igen.` |
| Ompackningen till m4a misslyckas | Exporten ger fel, eller längden stämmer inte | `inspelning.mov` behålls och används som källa för omvandlingen till 16 kHz. Transkriberingen fortsätter. Felet loggas. | (ingen text; mappen innehåller då `inspelning.mov` i stället för `ljud.m4a`) |
| Inspelningen är tyst | Tystnadsvakten (2.5) | Fortsätter spela in. Menyrad och notis. | Se avsnitt 7.2 och 8 |
| Appen tvångsavslutas | Mapp med `inspelning.mov` hittas vid nästa start | Notis och menyrad. | Se avsnitt 8 |
| Kontrollen av whisper-version misslyckas | `brew outdated` ger fel, svarar inte inom 120 sekunder eller ger ett svar som inte går att tolka; eller `brew` saknas | Loggar. Behåller det som senast var känt. Försöker igen om en timme. | (ingen text; statusrad 5 i 9.4 visar när kontrollen senast lyckades) |
| `brew upgrade` misslyckas | Avslutskod skild från 0, tidsgränsen 20 minuter, eller samma version installerad efteråt | Kör kontrollen i 6.7 på det som nu är installerat. Går den igenom används det som förut. Notis. Menyraden `Uppdatera whisper` finns kvar. | `whisper kunde inte uppdateras` / `Version 1.8.2 används som förut. Klicka för att se loggen.` |
| Ny whisper klarar inte kontrollen, den gamla gör det | Kontrollen i 6.7 | Använder den gamla versionen (`whisperReserv`). Notis. | `whisper 1.8.3 fungerar inte med TScribe` / `TScribe använder version 1.8.2 tills vidare. Du behöver inte göra något.` |
| Ingen whisper klarar kontrollen | Kontrollen i 6.7, på den nya och den gamla versionen | Varningsruta. Grå varningsrad i menyn. Inspelning fungerar som vanligt. Jobb i kön misslyckas som raden `whisper-cli misslyckas`, och ljudet sparas. Kontrollen görs om vid varje start, vid varje daglig kontroll och från inställningsfönstret. | `whisper fungerar inte efter uppdateringen.` / `Du kan spela in som vanligt och ljudet sparas, men det går inte att transkribera förrän whisper fungerar igen. Öppna Terminal och kör: brew reinstall whisper-cpp. Hjälper inte det: vänta på nästa version, som TScribe erbjuder i menyn.` Knappar: `Kopiera kommandot` · `Öppna loggen` · `OK` |
| Uppdatering av whisper väljs när något pågår | Tillståndet | Raden går inte att välja. I provläge: felkoden `upptagen`. | (menyraden med tillägget `– när inget pågår`) |
| Kontrollen av appens version misslyckas | `git fetch` ger fel eller svarar inte inom 60 sekunder; kodmappen saknas | Loggar och sätter `appKontrollFel`. Försöker igen om en timme. | (ingen text utom statusrad 6 i 9.4) |
| Uppdateringen av appen: bygget misslyckas | `installera.sh --fran-appen` ger en annan avslutskod än 0 och 3–6 | Den gamla versionen körs vidare, orörd. Notis. Menyraden finns kvar. | `TScribe kunde inte uppdateras` / `Den gamla versionen körs vidare. Klicka för att se loggen.` |
| Uppdateringen av appen: något pågick vid bytet | Avslutskod 3 | Inget byts. Notis. Menyraden finns kvar. | `Uppdateringen av TScribe väntar` / `En inspelning eller transkribering pågick när den nya versionen var färdigbyggd. Välj Uppdatera TScribe igen när den är klar.` |
| Uppdateringen av appen: egna ändringar i kodmappen | Avslutskod 4 | Inget byts. Notis. | `TScribe kunde inte uppdateras` / `Kodmappen har egna ändringar. Uppdatera för hand i Terminal.` |
| Uppdateringen av appen: något saknas på datorn | Avslutskod 5 | Inget byts. Notis. | `TScribe kunde inte uppdateras` / `Något som behövs för att bygga appen saknas på den här datorn. Kör installationskommandot i Terminal igen.` |
| Uppdateringen av appen: koden kunde inte hämtas | Avslutskod 6 | Inget byts. Notis. | `TScribe kunde inte uppdateras` / `Koden kunde inte hämtas. Kontrollera nätverket. Hjälper inte det: kör installationskommandot i Terminal igen, så loggas datorn in på GitHub på nytt.` |
| Installationskommandot körs medan appen är upptagen | Filen `upptagen` med ett levande process-id | Skriptet stannar med avslutskod 3 och rör ingenting. | (i Terminal) `TScribe spelar in eller transkriberar. Vänta tills det är klart och kör kommandot igen.` |
| Macen somnar ändå (locket stängs) | Går inte att upptäcka säkert | Strömmen fortsätter eller avbryts när Macen vaknar **(att verifiera på Macen)**. Avbryts den gäller raden om att webbläsaren avslutas, med texten `Inspelningen avbröts. Ljudet fram till dess är sparat.` | |

## 12. Kodens uppdelning

```
Package.swift
Resurser/Info.plist
Resurser/Spelare-Info.plist
README.md                       (texten i 10.11)
skript/bygg.sh
skript/skapa-certifikat.sh
skript/installera.sh            (10.6)
skript/kedjeprov.sh
Sources/
  TScribeKarna/                 ← allt utan gränssnitt och utan fångst; prövas med swift test
    Mappnamn.swift              (datum, rensning av namn, krockar)
    Bolagsregister.swift        (ordlistor.json: läsa, skriva, jämföra bolagsnamn)
    Ordlista.swift              (bygger prompten, gräns)
    WhisperAnrop.swift          (argumentlistan, tolkning av förloppsrader)
    Inspelningsmapp.swift       (vilka filer finns, är mappen avbruten)
    Filskrivare.swift           (AVAssetWriter, tystnadsvakt, ompackning)
    Omvandlare.swift            (16 kHz mono)
    Modellhamtare.swift
    Transkriberare.swift        (Process, logg, förlopp)
    Transkriberingsko.swift     (ett jobb i taget, i tur och ordning)
    Textjamforelse.swift        (normalisering och andel felaktiga ord, för testerna)
    Underhallsregler.swift      (när en kontroll ska göras, när en uppdatering får startas, menyradernas texter)
    Brew.swift                  (anropen till brew, tolkning av svaren)
    WhisperKontroll.swift       (kontrollen i 6.7: flaggorna i hjälptexten, provkörningen, utfallen)
    WhisperUppdatering.swift    (brew upgrade, reservversionen, städning)
    Appversion.swift            (läser Info.plist-nycklarna i 10.7, anropen till git, tolkning av svaren)
    Upptagenmarkering.swift     (filen upptagen: skriva, ta bort, läsa)
  TScribe/                      ← appen
    TScribeApp.swift            (@main, MenuBarExtra, Settings)
    Apptillstand.swift          (ObservableObject: inspelningens läge och kön)
    Meny.swift
    Stoppdialog.swift
    Installningsfonster.swift
    Ljudfangst.swift            (protokollet)
    SkarmfangstLjud.swift       (ScreenCaptureKit)
    Notiser.swift
    Vakenhet.swift
    Provlage.swift              (startargument, URL-kommandon, tillståndsfil; avsnitt 14.3)
    Underhall.swift             (timern, de två kontrollerna, start av uppdateringarna; kopplar kärnans delar till Apptillstand)
  TScribeSkrivprov/             ← hjälpprogram för testet av kraschtålighet (14.2)
  TScribeSpelare/               ← liten spelarapp för kedjeprovet (14.3)
Tests/TScribeKarnaTests/
Tests/Hjalpskript/              ← låtsat brew och låtsade whisper-cli för testerna (14.2, 14.3)
```

Inspelning och transkribering är skilda objekt som inte känner till varandra; `Apptillstand` kopplar ihop dem och äger kön (7.2). Bygg dem så från början, även om kön och den samtidiga inspelningen slås på först i steg 14. Allt som går att pröva utan fångst ligger i `TScribeKarna`, så att testerna på nivå 1 når det.

## 13. Ingår inte, och kända begränsningar

Ingår inte i första versionen:

- Text live under sändningen.
- Uppdelning på talare.
- Putsning med språkmodell, eller jämförelse av siffror mot rapporten.
- Uppladdning till sajten.
- Att dra en befintlig ljudfil till ikonen.
- Notarisering och installationspaket. Appen sprids till ägarens egna datorer genom att varje dator bygger den (10.6); det ingår. Den går inte att ge till någon som inte har tillgång till kodförrådet.
- Synkning av transkript, ordlistor, inställningar eller modeller mellan datorerna.
- Intel-Macar och macOS äldre än 14.
- Uppdatering utan att du väljer det. Appen visar att en uppdatering finns; den installerar aldrig något själv, varken av appen eller av whisper.
- Automatiskt byte av modellfiler. KB-Whisper och large-v3 hämtas en gång och ligger kvar tills du tar bort dem.
- Att gå tillbaka till en äldre version av appen från menyn.
- Automatisk språkdetektering.
- Flera inspelningar samtidigt, och flera transkriberingar samtidigt. En inspelning och en transkribering kan pågå samtidigt; övriga transkriberingar väntar i kö.
- En kö som överlever att appen avslutas. Jobb som inte är klara blir avbrutna inspelningar.
- Röstdetektering som hoppar över tystnad.
- Start vid inloggning.

Kända begränsningar:

- Appen spelar in allt ljud från webbläsaren, inte en enskild flik.
- Ett stängt lock söver Macen och avbryter inspelningen. Ägaren har godtagit det som känd begränsning.
- Tiden i menyn uppdateras när menyn öppnas, inte medan den är öppen.
- På macOS 15 och senare kan systemet med jämna mellanrum be dig bekräfta att TScribe får spela in **(att verifiera på Macen)**. Ägaren har godtagit det.
- En transkribering som körs medan en inspelning pågår kan gå långsammare, och en inspelning som görs under en transkribering prövas särskilt för hack i ljudet (steg 14).
- En flik som är tystad i Safari ger en tyst inspelning. Tystnadsvakten varnar efter 20 sekunder.
- Varje dator bygger appen själv. Första installationen tar omkring en halvtimme och kräver kommandoradsverktygen, Homebrew, ett konto som får administrera datorn och cirka 10 GB.
- Så länge kodförrådet är privat måste varje dator vara inloggad på GitHub. Försvinner inloggningen slutar appen i tysthet att hitta nya versioner; det syns bara i inställningsfönstret.
- Inspelningsbehörigheten och notisfrågan ges en gång per dator. Tas certifikatet `TScribe Signering` bort ur nyckelringen kommer behörighetsfrågan tillbaka efter nästa uppdatering.
- En ny version syns bara som en rad i menyn. Ingen notis skickas, och ikonen ändras inte.
- Startar en inspelning i samma sekund som appen byts vid en uppdatering avbryts den; ljudet fram till dess finns kvar (10.9).
- `Uppdatera whisper` låter Homebrew uppdatera även de paket whisper-cpp bygger på. Går den nya versionen inte att använda faller appen tillbaka på den gamla om den går att köra **(att verifiera på Macen)**; annars går det inte att transkribera förrän whisper är lagat.
- Appen kan inte hindra att whisper byts utanför appen, till exempel av `brew upgrade` i Terminal mitt under en transkribering. Den upptäcker bytet efteråt och kontrollerar den nya versionen (6.7).
- Kontrollen av whisper prövar flaggorna och en kort körning, inte textens kvalitet och inte formen på förloppsraderna. Ändras förloppsraderna i en ny version visar menyn `Transkriberar …` utan procenttal.

## 14. Tester

Testerna har tre nivåer. Nivå 1 och 2 körs av den session som bygger, på ägarens Mac. Nivå 3 görs av ägaren. Varje byggsteg i avsnitt 15 anger vilket automatiskt test som hör till steget.

### 14.1 Kända ljudklipp

Testerna behöver tal där facit är känt. Klippen **skapas vid testkörningen** med macOS eget `say` och checkas inte in. Facit är den mening som matades in.

```
say -v Alva     -o klipp-sv.aiff "<svensk provtext>"
say -v Samantha -o klipp-en.aiff "<engelsk provtext>"
```

- Provtexterna ligger i `Tests/TScribeKarnaTests/Provtexter.swift`: två olika svenska (A och B; A är den som avses där inget annat sägs) och en engelsk, vardera cirka 40 sekunder tal, vanliga ord, inga siffror, inga förkortningar och inga egennamn.
- Rösternas namn och att de är installerade är **att verifiera på Macen** med `say -v '?'`. Saknas en svensk röst: be ägaren hämta en i Systeminställningar ▸ Hjälpmedel ▸ Talat innehåll.
- *Utfall på Macen, steg 0:* `Alva` (sv_SE) och `Samantha` (en_US) finns båda. Namnen ovan gäller.
- Jämförelsen görs av `Textjamforelse`: gemener, skiljetecken bort, blanktecken hopslagna, därefter andelen felaktiga ord (insatta, strukna och utbytta ord delat med antalet ord i facit). Testet godkänns vid högst 0,15. Gränsen är en uppskattning för syntetiskt tal, **att verifiera på Macen**; anteckna det uppmätta värdet och sätt gränsen strax över. *Utfall i steg 8:* text A med Alva gav 0,017 i nivå 1 och 0,000 i kedjeprovet (där ljudet gått genom fångsten och AAC); fem upprepningar av A och B (200 sekunder) gav 0,015. Gränsen sattes först till 0,05 i `TranskriberingTest` och i `kedjeprov.sh` (`GRANS`). *Steg 11:* engelska gav 0,018 i nivå 1 och 0,009 i kedjeprovet. Under steg 11 gav en körning av den svenska kedjan 0,058: whisper tappade en bisats och bytte ett ord, med samma ljud som annars ger 0,000–0,017. Gränsen är därför höjd till **0,10**, som fortfarande fångar ett ljud som är fel på riktigt.

### 14.2 Nivå 1 – utan fångst

Körs med `swift test`. Testerna skrivs med Swift Testing (`import Testing`). Byggsteg 0 prövar om `swift test` fungerar på Macen:

- **Full Xcode:** fungerar.
- **Bara kommandoradsverktygen:** *utfall på Macen, steg 0:* ägarens Mac har bara kommandoradsverktygen (Swift 6.3.3). Ramverket `Testing` finns där (`/Library/Developer/CommandLineTools/Library/Developer/Frameworks/Testing.framework`) men ligger utanför sökvägen, så ett naket `swift test` ger `no such module 'Testing'`. Med ramverkets mapp utpekad för kompilatorn och länkaren fungerar det, och ett test som faller ger avslutskod 1. **`skript/test.sh` gör det och ersätter `swift test` i alla steg** (se Avvikelser). De två vägarna nedan behövs alltså inte. Ursprunglig text: osäkert. Fungerar det inte finns två vägar. Antingen installerar ägaren Xcode (gratis i App Store, över 10 GB). Eller så flyttas kontrollerna till ett körbart mål `tscribe-prov` som kör dem i tur och ordning och ger avslutskod 0 eller 1; `swift run tscribe-prov` ersätter då `swift test` i alla steg.

| Test | Vad det prövar | Hur |
|---|---|---|
| `MappnamnTest` | Datumformat, rensning av `/` och `:`, högst 80 tecken, tillägg av ` 2` vid krock, klockslag när namnet är tomt | Rena funktioner mot en tillfällig mapp |
| `BolagsregisterTest` | Spara och läsa `ordlistor.json`, jämförelse av bolagsnamn, ordning efter senast använd, trasig fil ger tom lista och omdöpt fil | Tillfällig mapp |
| `OrdlistaTest` | Prompten byggs rätt, gränsen 600 tecken, tom ordlista ger ingen prompt | Rena funktioner |
| `WhisperAnropTest` | Argumentlistan för svenska och engelska, med och utan ordlista; tolkning av rader som `progress =  42%` | Rena funktioner |
| `InspelningsmappTest` | Mappens läge (pågående, avbruten, klar) utifrån vilka filer som finns | Tillfällig mapp med tomma filer |
| `KraschTest` | **Ljudfilen går att spela efter att skrivaren tvångsavslutats** | Testet startar hjälpprogrammet `TScribeSkrivprov` som underprocess. Det läser `klipp-sv.aiff` i en slinga och matar `Filskrivare` med buffertar i verklig takt. När programmet har meddelat att 20 sekunder är skrivna skickar testet `SIGKILL`. Därefter öppnas `inspelning.mov` med `AVURLAsset`: längden ska vara minst 14 sekunder, och hela filen ska gå att läsa med `AVAssetReader` utan fel. |
| `OmpackningTest` | Ompackningen till m4a | En ordentligt stängd `inspelning.mov` packas om. `ljud.m4a` ska ha samma längd (±1 sekund) och gå att läsa. Samma sak på den avbrutna filen från `KraschTest`. |
| `OmvandlingTest` | **Omvandlingen till 16 kHz mono** | `ljud.m4a` omvandlas. Resultatet läses med `AVAudioFile`: 16 000 Hz, en kanal, 16 bitars heltal, samma längd (±1 sekund). Ljudet får inte vara tyst (effektivvärde över −40 dBFS). |
| `TranskriberingTest` | **whisper ger väntad text på ett känt klipp** | `klipp-sv.aiff` omvandlas och körs genom `Transkriberare` med den svenska modellen. `transkript.txt` jämförs med facit (högst 0,15 felaktiga ord). `transkript.srt` ska ha minst ett avsnitt med tider i stigande ordning. Samma sak för engelska om den modellen är hämtad. |
| `ModellkontrollTest` | Kontrollen av en hämtad fil: fel storlek och fel inledning avvisas | Små påhittade filer; ingen hämtning över nätet |
| `UnderhallsreglerTest` | När en kontroll ska göras (24 timmar efter en lyckad, en timme efter en misslyckad, aldrig under inspelning eller med jobb i kön, aldrig när `kontrolleraUppdateringar` är falskt); när en uppdatering får startas; menyradernas texter i varje läge | Rena funktioner: tillstånd och klockslag in, beslut och text ut |
| `BrewTest` | Tolkningen av svaren från `brew`: nyare version finns, tom lista, låst formel, svar som inte går att tolka; raden från `brew list --versions` med en version, med flera och tom | Rena funktioner mot sparade exempelsvar |
| `WhisperKontrollTest` | **Kontrollen av flaggorna i 6.7** | Hjälptexten ur `cli.cpp` ligger sparad som testdata. Hel text: godkänd. Utan raden för `--carry-initial-prompt`: godkänd med anmärkning. Utan raden för `--output-srt`: underkänd. Utdata med `error: unknown argument` och avslutskod 0: underkänd. Därtill tabellen över utfall i 6.7 som ren funktion. |
| `WhisperUppdateringTest` | **Gången i 6.7 från början till slut** | Körs mot ett låtsat `brew` och låtsade `whisper-cli` i `Tests/Hjalpskript/` (skalskript som svarar som de riktiga och skriver upp vilka anrop de fick). Fallen: lyckad uppgradering städar och tömmer `whisperReserv`; uppgradering med avslutskod 1 lämnar allt som det var; samma version efteråt räknas som fel; ny version utan `--output-srt` med den gamla kvar sätter `whisperReserv` och städar inte; ingen version fungerar ger underkänt. `whisperKontrollBehovs` är sant under gången och falskt efteråt. |
| `AppversionTest` | Kontrollen i 10.8 | Testet skapar ett tomt förråd och en klon av det i en tillfällig mapp. Ingen ny version: noll. En ny incheckning i ursprunget: en nyare version med rätt datum. Kodmappen borta: `kodmappSaknas`. Ursprunget oåtkomligt: `annat`, inom tidsgränsen och utan att något väntar på inmatning. |
| `UpptagenmarkeringTest` | Filen `upptagen` skrivs och tas bort; ett process-id som inte lever räknas som ledigt | Tillfällig mapp |
| `InstallationTest` | `installera.sh` och startraden | `bash -n` godtar skriptet och startraden. Startraden i `README.md` och i 10.6 är teckenlika. `installera.sh --torrkorning` i kodmappen ger en rad per punkt och avslutskod 0. |

- `TranskriberingTest` hoppas över, och säger det tydligt, om `whisper-cli` eller modellfilen saknas. Före byggsteg 8 är det väntat.
- Hela nivå 1 tar under en minut utan `TranskriberingTest` och ett par minuter med (modellen ska läsas in).

### 14.3 Nivå 2 – hela kedjan, styrd av ett skript

`skript/kedjeprov.sh` kör den riktiga, signerade appen i `/Applications` genom hela kedjan utan att någon klickar. En spelarprocess spelar ett känt klipp, appen spelar in den processen i stället för Safari, stoppas eller dödas, och texten jämförs med facit.

**Förutsättningar, gjorda en gång för hand:** ägaren har godkänt inspelningsbehörigheten för TScribe (byggsteg 3), och den svenska modellen är hämtad (byggsteg 7).

**Spelaren.** `TScribeSpelare.app` är en egen liten app (paket-id `se.eqe.tscribe.spelare`) som öppnar ett litet fönster, spelar ljudfilen den får som startargument med `AVAudioPlayer` och avslutar sig när filen är slut. `bygg.sh` bygger och signerar den intill huvudappen. En egen app används i stället för `afplay`, eftersom ScreenCaptureKit väljer bland appar med paket-id, och ett kommandoradsprogram väntas inte finnas med i listan **(att verifiera på Macen)**. *Utfall i steg 3:* spelarappen finns i `SCShareableContent.applications` och dess ljud spelas in; `afplay` prövades inte. Med processtappar (extrasteg A) duger `afplay`.

**Styrning utan klick: provläge med URL-kommandon.** Appen startas med ett startargument som slår på provläget, och tar därefter emot kommandon som URL:er.

```
open -n /Applications/TScribe.app --args --provlage --rot <tillfällig mapp>
open "tscribe://spela-in?paket=se.eqe.tscribe.spelare"
open "tscribe://stoppa?namn=Kedjeprov&bolag=Provbolaget&ordlista=…&sprak=sv"
open "tscribe://transkribera-avbruten?namn=Kedjeprov"
open "tscribe://hamta-modell?sprak=sv"
open "tscribe://avbryt"            # avbryter det jobb som körs; avbryt?alla=1 tömmer också kön
open "tscribe://kontrollera?vad=whisper"    # eller vad=app; gör kontrollen i 6.7 respektive 10.8 nu
open "tscribe://uppdatera-whisper"
open "tscribe://uppdatera-app"
open "tscribe://avsluta"
```

Kommandona läggs till i den takt byggstegen behöver dem; varje steg säger vilka.

Varför den här lösningen:

- **Appen måste startas som app, genom `open`.** Behörigheten hör till appens signerade paket. Startas programfilen direkt från ett skal räknar macOS skalets program som ansvarigt, och provet skulle pröva fel behörighet. Det utesluter ett rent kommandoradsläge.
- **Startargument räcker inte ensamma.** De når bara en app som startar, inte en som redan är igång, och provet behöver ge kommandon under körning (starta, stoppa, döda, ta upp igen).
- **En URL når en app som är igång,** går att skicka med `open` från vilket skript som helst och kräver ingen egen kanal mellan processer.
- **URL-kommandona lyds bara i provläge.** Schemat `tscribe` står i Info.plist (`CFBundleURLTypes`), men en app som startats utan `--provlage` loggar och struntar i dem. Annars kunde en länk på en webbsida starta eller stoppa en inspelning.

I provläge gäller dessutom:

- Allt som appen skriver hamnar under `--rot`: `<rot>/Transkriberingar/`, `<rot>/ordlistor.json` och `<rot>/tillstand.json`. Ägarens riktiga mappar och ordlistor rörs inte. Modellerna läses från den vanliga platsen.
- Inga dialoger och inga varningsrutor visas. Det som dialogen skulle ha frågat om kommer med i URL:en. Fel skrivs till tillståndsfilen.
- Appen **ber aldrig om behörighet**. Den anropar bara `CGPreflightScreenCaptureAccess()`. Saknas behörigheten blir tillståndet `fel` med koden `behorighetSaknas`. Så visar provet, utan att någon tittar, om frågan skulle ha kommit tillbaka.
- De dagliga kontrollerna (6.7 och 10.8) görs inte av sig själva. De görs bara på kommandot `kontrollera`, så att proven inte beror på nätverket eller på vad Homebrew råkar ha den dagen. Undantaget är startargumentet `--kontroller`, som slår på dem för fallet `whisper-koll`.
- Inställningarna `brewSokvag`, `whisperSokvag` och `kodmapp` sätts i provläge på samma sätt som `whisperSokvag` i fallet `fel`, och pekar då på de låtsade programmen i `Tests/Hjalpskript/` eller på en tillfällig kodmapp. Filen `upptagen` ligger under `--rot`.
- Efter varje övergång skrivs `tillstand.json`, som skriptet läser tills väntat läge nås eller tiden går ut:

```json
{
  "tillstand": "redo | spelarIn | arbetar | spelarInOchArbetar | fel",
  "mapp": "<den pågående inspelningens mapp, eller null>",
  "ko": [ { "mapp": "<sökväg>", "steg": "vantar | hamtarModell | forbereder | transkriberar" } ],
  "klara": [ "<sökväg till transkript.txt>" ],
  "fel": "<kod eller null>",
  "senastKlar": "<sökväg till transkript.txt eller null>",
  "whisper": { "installerad": "1.8.2", "tillganglig": "1.8.3 eller null",
               "steg": "null | uppdaterar | kontrollerar",
               "kontroll": "null | godkand | godkandUtanCarry | reserv | underkand" },
  "app": { "commit": "<TScribeCommit>", "tillganglig": "<commit eller null>",
           "steg": "null | uppdaterar" }
}
```

`redo` betyder att ingen inspelning pågår och att kön är tom. Fälten `ko` och `klara` läggs till i steg 14; före det är kön högst ett jobb lång. Fältet `app` läggs till i steg 18 och `whisper` i steg 19. En uppdatering som pågår ändrar inte `tillstand`; den syns i `steg`.

**Vad skriptet gör.** Varje fall kan köras för sig: `skript/kedjeprov.sh <fall>`. Utan argument körs alla.

| Fall | Gång | Godkänt när |
|---|---|---|
| `hel` | Skapa klippet. Starta appen i provläge. Starta spelaren. `spela-in`. Vänta tills spelaren är klar. `stoppa`. Vänta på `redo`. | Mappen `<datum>_Kedjeprov` innehåller `ljud.m4a`, `transkript.txt` och `transkript.srt` och ingenting annat. Texten har högst 0,15 felaktiga ord mot facit. `ordlistor.json` innehåller `Provbolaget` med ordlistan från URL:en. |
| `bara-appen` | Som `hel`, men samtidigt spelar `afplay` det engelska klippet. | Som `hel`, och dessutom finns inget av fem utvalda ord ur den engelska provtexten i transkriptet. |
| `dodad` | Starta, spela in 20 sekunder, `pkill -9 -x TScribe`. Kontrollera filen. Starta appen i provläge igen. `transkribera-avbruten`. Vänta på `redo`. | `inspelning.mov` går att läsa och är minst 14 sekunder. Efter omstart finns de tre filerna, `inspelning.mov` är borta, och texten stämmer med facits början (högst 0,15 felaktiga ord mot lika många ord ur facit som transkriptet har). |
| `ombyggd` | Lägg till en kommentarsrad i en källfil. Kör `bygg.sh`. Jämför signeringskravet (`codesign -d -r-`) före och efter. Kör `hel`. Ta bort kommentarsraden. | Signeringskravet är ordagrant detsamma. `hel` går igenom, det vill säga tillståndet blir aldrig `behorighetSaknas`. |
| `vaken` | Under `hel`: `pmset -g assertions` under inspelning och efter `redo`. | En rad för TScribe finns under inspelning och ingen efteråt. |
| `samtidigt` | Två olika svenska provtexter, A och B. Spela in A och `stoppa`. Medan A transkriberas: starta spelaren med B, `spela-in`, vänta, `stoppa`. Läs under tiden antalet `whisper-cli`-processer med `pgrep` en gång i sekunden. Vänta på `redo`. | Båda mapparna har sina tre filer. A:s text stämmer med facit A och B:s med facit B (högst 0,15 felaktiga ord), vilket också visar att inspelningen av B inte fick hack av den pågående transkriberingen. Aldrig mer än en `whisper-cli` var igång. `klara` har två poster, A först. Raden för vakenhet fanns kvar hela tiden och är borta efteråt. |
| `avbryt-i-ko` | Som `samtidigt`, men skicka `avbryt` när B har lagts i kön och A ännu körs. Därefter en omgång till där `avbryt?alla=1` skickas i samma läge. | Första omgången: A har `ljud.m4a` men inga transkriptfiler, B blir klar. Andra omgången: ingen av dem har transkriptfiler, båda har `ljud.m4a`, och tillståndet blir `redo`. |
| `fel` | `spela-in` med ett paket-id som inte är igång. `stoppa` med `whisperSokvag` satt till ett skript som ger avslutskod 1. | Tillståndet blir `fel` med koden `appenArInteIgang` respektive `whisperMisslyckades`. I det andra fallet finns `ljud.m4a` kvar. |

Fallen nedan hör till revision 3 (steg 17–19). De körs inte när skriptet startas utan argument, eftersom de bygger om eller byter den installerade appen eller tar flera minuter; de körs med sitt namn, eller alla med `skript/kedjeprov.sh underhall`.

| Fall | Gång | Godkänt när |
|---|---|---|
| `installera-igen` | Anteckna signeringskravet, antalet certifikat med namnet `TScribe Signering`, kontrollsummor för `ordlistor.json` och inställningsfilen och en lista över `~/Transkriberingar/`. Kör `skript/installera.sh` två gånger. Starta därefter appen i provläge, `spela-in`, och kör skriptet en tredje gång. `stoppa`. | Efter de två första: allt det antecknade är oförändrat, och `TScribeCommit` i den installerade appens Info.plist är kodmappens `HEAD`. Den tredje ger avslutskod 3, appen har samma process-id som före, och inspelningen blir klar som i `hel`. |
| `sjalvuppdatering` | 1. Gör en bar kopia av kodförrådet i en tillfällig mapp och en klon av kopian; bygg och installera från klonen. 2. Lägg en tom incheckning i kopian. 3. Starta appen i provläge, `kontrollera?vad=app`. 4. `spela-in`, `uppdatera-app`, `stoppa`, vänta på `redo`. 5. `uppdatera-app`; medan `app.steg` är `uppdaterar`: `spela-in`; vänta tills `app.steg` är tomt; `stoppa`, vänta på `redo`. 6. `uppdatera-app` och vänta tills TScribe har ett nytt process-id. 7. Kör `hel`. 8. Bygg om från den riktiga kodmappen med `bygg.sh`, så att allt är som före provet. | 3: `app.tillganglig` är den nya incheckningen. 4: `fel` är `upptagen` och ingen uppdatering startade. 5: `fel` är `uppdateringUppskjuten`, appen har samma process-id, och inspelningen blev klar. 6: den installerade appens `TScribeCommit` är den nya incheckningen, signeringskravet är ordagrant detsamma som före, och `uppdatering.log` finns. 7: `hel` går igenom utan `behorighetSaknas`. |
| `whisper-koll` | Låtsat `brew`. (a) Det svarar efter 30 sekunder att version 9.9.9 finns; starta appen med `--kontroller`. (b) Det ger avslutskod 1, som utan nätverk; `kontrollera?vad=whisper`. (c) Det svarar med skräp; `kontrollera?vad=whisper`. | (a) `redo` nås inom 5 sekunder efter start, alltså utan att vänta på kontrollen, och inom en minut är `whisper.tillganglig` `9.9.9`. (b) och (c): `whisper.tillganglig` är oförändrad, `fel` är tomt, och `tscribe.log` har en rad om försöket. |
| `whisper-uppdatering` | Låtsat `brew`, vars `upgrade` byter vilken `whisper-cli` som räknas som installerad. (a) Bytet går till ett skal runt den riktiga `whisper-cli`. (b) Till en vars hjälptext saknar `--output-srt`; den gamla finns kvar. (c) Som (b), men den gamla är borta. (d) `upgrade` ger avslutskod 1. (e) `uppdatera-whisper` under en inspelning. (f) `upgrade` sover 20 sekunder; under tiden `spela-in` och `stoppa`. | (a) `whisper.kontroll` är `godkand`, `whisperReserv` är tom, och `cleanup` anropades. (b) `reserv`; `whisperReserv` pekar på den gamla; `hel` går igenom efteråt. (c) `underkand`; `hel` ger `whisperMisslyckades` och `ljud.m4a` finns kvar. (d) `fel` är `whisperUppdateringMisslyckades` och `whisper.kontroll` är `godkand`. (e) `fel` är `upptagen`, och `upgrade` anropades aldrig. (f) Inspelningen startade genast; jobbet stod som `vantar` tills `whisper.steg` var tomt, och blev sedan klart med rätt text. |

Skriptet skriver en rad per fall (`GODKÄNT` eller `UNDERKÄNT` och varför) och ger avslutskod 0 bara om alla gick igenom. Hela provet tar några minuter.

Provläget prövar inte det som bara finns i gränssnittet: menyn, dialogen, varningsrutorna, notisernas klick och själva behörighetsfrågan. Det prövar inte heller startraden på en ny Mac, det riktiga `brew upgrade` eller inloggningen på GitHub; de hör till nivå 3.

### 14.4 Nivå 3 – det som förblir manuellt

- **En riktig sändning på 30 minuter bakom inloggning i Safari.** Den prövar det inget skript når: Safaris hjälpprocesser, en riktig ström, 30 minuters uthållighet, och att du inte behöver terminalen.
- **Tiden på M1 Pro.** Läses ur `tscribe.log` efter samma körning.
- Systemets behörighetsfråga första gången, och frågan om notiser.
- Att mikrofonen inte kommer med (prata under en inspelning).
- Menyns utseende, den röda pricken, dialogens fält och texter, varningsrutornas texter, klick på en notis.
- Hur ett stängt lock och en tystad flik beter sig.
- **Installationen på en andra dator, efter README och inget annat** (steg 20): startraden på en Mac som saknar allt, inloggningen på GitHub, behörighetsfrågan en gång, och att den inte kommer tillbaka efter en uppdatering från menyn.
- En riktig uppdatering av whisper, nästa gång Homebrew faktiskt har en nyare version. Den går inte att framkalla; utfallet antecknas i 6.7 när det har hänt.
- Menyraderna och statusraderna för uppdateringar, och notisernas texter.

### 14.5 GitHub Actions

Kontinuerlig integration är valfri och stegen vilar inte på den. Enligt uppgift från ägarens huvudsession: GitHubs egna macOS-maskiner kan bygga och köra nivå 1, men kan inte ge inspelningsbehörigheten, så nivå 2 går inte där; en macOS-minut kostar tio gånger en Linux-minut; och kontots Actions är för närvarande stoppade av ett betalningsfel. `TranskriberingTest` skulle dessutom hoppas över där, eftersom modellen på 3 GB saknas. Ingen arbetsflödesfil ingår i första versionen.

## 15. Byggsteg

**Vem som bygger.** En lokal Claude Code-session på ägarens Mac skriver all kod och kör de automatiska testerna, steg för steg efter det här dokumentet. Ingen molnsession bygger. Sessionen kan bygga och köra, men den måste **be ägaren** om det enda klick som ger inspelningsbehörigheten och om allt som kräver lösenord. Varje steg har därför en rad ”Ägaren behövs för”. Samla sådant till stegets början, så att ägaren inte behöver sitta med.

**Så är ett steg uppbyggt.**

- *Bygg* – vad som läggs till.
- *Automatiskt test* – vad sessionen kör själv. Steget är inte klart förrän det går igenom, tillsammans med alla tidigare stegs tester.
- *Manuellt prov* – det ägaren ser efter, när något sådant finns. Hålls kort.
- *Ägaren behövs för* – klick, lösenord och annat som sessionen inte kan göra.

**Ändrat i revision 3.** Steg 0–14, extrasteg A och steg 16 är oförändrade. Steg 15 har fått en mening. Steg 17–20 är nya och byggs i nummerordning efter steg 16; de ändrar ingenting i det som steg 16 prövar. `skript/bygg.sh` ändras i steg 17 och 18.

Varje steg byggs med `skript/bygg.sh`. Punkter märkta att verifiera på Macen i avsnitten ovan hör till det steg där de nämns; skriv in utfallet i det här dokumentet och checka in ändringen tillsammans med stegets kod.

### Steg 0 – Förutsättningar

Bygg: ett tomt Swift-paket med ett enda test som alltid går igenom.

Automatiskt test:

1. `sw_vers` – macOS 14.0 eller senare, annars stanna och rapportera. Anteckna versionen: 15 eller senare betyder att påminnelsen i 2.1 är aktuell, 14.2 eller senare att extrasteg A är möjligt, 26 eller senare att `CATapDescription.bundleIDs` finns.
2. `xcode-select -p` – avgör vad som är installerat.
   - Sökvägen slutar på `Xcode.app/Contents/Developer`: **full Xcode**. Allt i dokumentet fungerar.
   - Sökvägen är `/Library/Developer/CommandLineTools`: **bara kommandoradsverktygen**. Bygge, signering och nivå 2 fungerar. Om nivå 1 fungerar avgörs av nästa punkt.
   - Ingen sökväg: be ägaren köra `xcode-select --install`.
3. `swift --version` och `swift test` i det tomma paketet. Går testet inte att köra med bara kommandoradsverktygen: välj en av de två vägarna i 14.2 och skriv in valet där.
4. `ls /opt/homebrew/bin/whisper-cli` – finns den inte: `brew install whisper-cpp`.
5. `whisper-cli --help` – flaggorna i 6.3 finns alla, särskilt `--carry-initial-prompt`.
6. `say -v '?'` – en svensk och en engelsk röst finns. Rätta röstnamnen i 14.1.
7. `curl -sI` mot adresserna i 6.2 – båda svarar, och `Content-Length` stämmer ungefär med tabellen. Rätta filnamn och storlek för KB-Whisper om det behövs.

Ägaren behövs för: installation av kommandoradsverktygen eller Xcode om de saknas; installation av Homebrew om det saknas (frågar efter lösenord); hämtning av en svensk röst om ingen finns.

### Steg 1 – Skelett i menyraden

Bygg: `Package.swift` med målen i avsnitt 12, `Info.plist`, `bygg.sh` (signera ad hoc med `--sign -` tills steg 2), `TScribeApp.swift` med en `MenuBarExtra` som visar menyn i viloläge enligt 7.2. Bara `Avsluta TScribe` gör något. `Mappnamn` och `Inspelningsmapp` i kärnan.

Automatiskt test: `MappnamnTest` och `InspelningsmappTest`. Efter `bygg.sh`: `pgrep -x TScribe` ger en process, och `plutil -p /Applications/TScribe.app/Contents/Info.plist` visar `LSUIElement` sann och rätt paket-id.

Manuellt prov: en vågformsikon finns i menyraden. Ingen ikon i Dock och ingen app i programväxlaren (cmd-tabb). Menyn har raderna i 7.2 på svenska. Avsluta tar bort ikonen.

Ägaren behövs för: en blick på menyn.

### Steg 2 – Certifikat och stabil signering

Bygg: `skapa-certifikat.sh`; `bygg.sh` signerar med `TScribe Signering`.

Automatiskt test: `security find-identity -p codesigning` listar certifikatet. Bygg två gånger med en ändrad kommentarsrad emellan och jämför utskriften från `codesign -d -r-`: den ska vara ordagrant densamma och innehålla `identifier "se.eqe.tscribe"` och `certificate leaf`. `codesign --verify --strict /Applications/TScribe.app` ger avslutskod 0.

Ägaren behövs för: att skapa certifikatet. Sessionen kör skriptet, men nyckelringen kan fråga efter inloggningslösenordet, och första gången `codesign` använder nyckeln frågar nyckelringen om lov – ägaren väljer Tillåt alltid. Fungerar inte skriptet skapar ägaren certifikatet för hand i Nyckelhanterare enligt 10.2.

### Steg 3 – Fångst av ljud från Safari, och provläget

Bygg: `Ljudfangst`, `SkarmfangstLjud`, `Filskrivare` (skriver fragmenterad `inspelning.mov` i en mapp med starttidens namn). `Spela in från Safari` startar; en tillfällig menyrad `Stoppa` stänger filen. Behörighetskontrollen i 10.5. `Provlage` med kommandona `spela-in`, `stoppa` (stänger tills vidare bara filen) och `avsluta`, och tillståndsfilen. `TScribeSpelare`. `TScribeSkrivprov`. Första versionen av `kedjeprov.sh`.

Automatiskt test:

- Nivå 1: `KraschTest` (prövar `Filskrivare` utan fångst).
- Nivå 2, efter att ägaren har godkänt behörigheten: en förenklad `hel` som slutar vid stängd fil – `inspelning.mov` finns, är ungefär lika lång som klippet och är inte tyst. `ombyggd` – signeringskravet är detsamma och tillståndet blir inte `behorighetSaknas` efter ombyggnad. **Det här är första beskedet om Klart när-punkten om behörigheten.**

Manuellt prov, med Safari:

1. Spela ljud i Safari och välj Spela in. Systemets fråga kommer. Godkänn den (starta om appen om det krävs).
2. Spela in en minut. Spela under tiden ett annat ljud i en annan app och prata nära Macen. Stoppa och lyssna på `inspelning.mov` i QuickTime Player: bara Safaris ljud ska höras.
3. Spela in en gång med hörlurar och en gång med systemets volym på noll: ljudet ska finnas i filen.

Anteckna om systemet visar en inspelningssymbol och om loggen klagar på saknad bildutgång (2.4).

Om Safaris ljud inte kommer med trots behörighet: gå till extrasteg A.

Ägaren behövs för: **klicket som ger inspelningsbehörigheten** (Systeminställningar ▸ Integritet och säkerhet ▸ Inspelning av skärm och systemljud), en gång. De tre manuella proven.

### Steg 4 – Tålighet, vakenhet, röd prick

Bygg: `Vakenhet`; ikonen med röd prick; rubrikraden `Spelar in från Safari – m.ss`; tystnadsvakten med sin menyrad; sökningen efter avbrutna mappar (ännu utan menyrad, bara i tillståndsfilen).

Automatiskt test:

- Nivå 1: `KraschTest` igen, och ett test av tystnadsvakten: `Filskrivare` matas med 25 sekunder tysta buffertar och ska ha slagit larm efter 20.
- Nivå 2: `vaken`. Första halvan av `dodad`: efter `pkill -9` går `inspelning.mov` att läsa och är minst 14 sekunder.

Om den dödade filen inte går att läsa: byt till reservvägen i 3.5 och kör om.

Manuellt prov: ikonen har röd prick under inspelning, och tiden i menyn stämmer när menyn öppnas. Pausa sändningen i 30 sekunder: menyn visar raden om tystnad.

Ägaren behövs för: en blick på ikonen och menyn.

### Steg 5 – Stoppdialog, namn och m4a

Bygg: `Stoppdialog` enligt 7.3 (bolagsfältet, ordlistan och språkväljaren visas men används ännu inte); ompackningen i 3.3; mappen döps om efter namnet; frågan vid Avsluta under inspelning (7.4). Provlägets `stoppa` tar emot `namn`.

Automatiskt test:

- Nivå 1: `OmpackningTest`.
- Nivå 2: `hel` fram till m4a – mappen heter `<datum>_Kedjeprov`, innehåller `ljud.m4a` och ingen `inspelning.mov`, och längden stämmer. En körning med `namn=Prov/ett` ger mappen `<datum>_Prov-ett`. En körning utan namn ger `<datum>_<TT.MM>`. `avsluta` under inspelning lämnar en `ljud.m4a`.

Manuellt prov: välj Stoppa och transkribera…, vänta tio sekunder med dialogen öppen, välj Fortsätt spela in, och stoppa sedan på riktigt. Ljudet har inget hack där dialogen var öppen. Dialogens texter stämmer med 7.3.

Ägaren behövs för: provet med dialogen.

### Steg 6 – Omvandling till 16 kHz mono

Bygg: `Omvandlare`. Körs efter ompackningen och lämnar tills vidare `ljud-16k.wav` kvar i mappen.

Automatiskt test:

- Nivå 1: `OmvandlingTest`. Därtill en jämförelse mot facit: samma fil omvandlad med `afconvert` (kommandot i avsnitt 5) ska ha samma längd som appens.
- Nivå 2: `hel` – `ljud-16k.wav` finns och `afinfo` visar en kanal, 16000 Hz, 16 bitars heltal.

Ägaren behövs för: ingenting.

### Steg 7 – Hämtning av den svenska modellen

Bygg: `Modellhamtare`; menyraden `Hämta språkmodellen för svenska (3,1 GB)`; rubrikraden med förlopp; `Avbryt hämtningen`; kontrollen i 6.2; felet för för lite diskutrymme. Provlägeskommandot `hamta-modell?sprak=sv`.

Automatiskt test:

- Nivå 1: `ModellkontrollTest`.
- Nivå 2: `hamta-modell` och vänta på `redo` (tar flera minuter). `kb-whisper-large.bin` finns i `Modeller/` med samma storlek som serverns `Content-Length`, och ingen `.del`-fil finns kvar. Ett andra anrop avbryts efter tio sekunder med `avbryt`: ingen färdig fil har då skapats eller förstörts.

Manuellt prov: förloppet i menyn ökar när menyn öppnas på nytt.

Ägaren behövs för: ingenting, utom nätverk och 3 GB ledigt.

### Steg 8 – Transkribering

Bygg: `WhisperAnrop`, `Transkriberare`, `Textjamforelse`. Efter omvandlingen körs whisper-cli enligt 6.3 med `-l sv`, ännu utan `--prompt`. Rubrikraden `Transkriberar – N %`. `Avbryt transkriberingen`. Lyckat resultat tar bort `ljud-16k.wav`. Provlägets `stoppa` kör nu hela vägen; kommandot `avbryt` gäller även transkriberingen.

Automatiskt test:

- Nivå 1: `WhisperAnropTest` och `TranskriberingTest` (svenska).
- Nivå 2: `hel` i sin helhet och `bara-appen`. Därtill: `avbryt` mitt i en transkribering lämnar `ljud.m4a` men inga transkriptfiler.

Anteckna det uppmätta värdet för andelen felaktiga ord och rätta gränsen i 14.1.

Manuellt prov: spela in fem minuter riktigt svenskt tal i Safari (till exempel ett radioprogram) och läs texten. Den ska vara begriplig, och tidsstämplarna i srt-filen ska stämma med ljudet.

Ägaren behövs för: att läsa texten från det riktiga provet.

### Steg 9 – Tidsmätning på 30 minuter

Bygg: appen loggar hur lång tid ompackning, omvandling och whisper-cli tog var för sig.

Automatiskt test: en förhandsmätning utan fångst. Skapa 30 minuter tal genom att upprepa `klipp-sv.aiff` till en fil, omvandla den och kör `Transkriberare`. Skriv ut tiden. Den är en fingervisning: upprepat syntetiskt tal är inte en riktig sändning.

Manuellt prov: det riktiga måttet tas i steg 16. Om förhandsmätningen redan ligger över 10 minuter: följ ordningen i 6.6, mät om, och skriv in de flaggor som blev kvar i 6.3.

Ägaren behövs för: ingenting.

### Steg 10 – Notis och Senaste transkript

Bygg: `Notiser` med alla notiser i avsnitt 8; `Senaste transkript`.

Automatiskt test: nivå 2, `hel` – `senastKlar` i tillståndsfilen pekar på `transkript.txt`, och inställningen `senasteTranskript` är satt (i provläge under `--rot`). Att notisen har begärts syns i `tscribe.log`.

Manuellt prov:

1. Gör en kort inspelning och vänta på notisen. Klicka på den: `transkript.txt` öppnas.
2. Välj Senaste transkript: samma fil öppnas.

Ägaren behövs för: klicket som tillåter notiser (frågan kommer en gång) och de två proven.

### Steg 11 – Språk och bolagens ordlistor

Bygg: språkmenyn; hämtning av den engelska modellen när Engelska väljs första gången; `Bolagsregister` och `Ordlista`; `--prompt` och `--carry-initial-prompt`; bolagsfältet, ordlistan och språkväljaren i stoppdialogen kopplas in enligt 6.4 och 7.3; varningen för för lång ordlista. Provlägets `stoppa` tar emot `bolag`, `ordlista` och `sprak`.

Automatiskt test:

- Nivå 1: `BolagsregisterTest`, `OrdlistaTest`, `WhisperAnropTest` (med ordlista), `TranskriberingTest` för engelska.
- Nivå 2: `hel` med `bolag=Provbolaget` och en ordlista – `ordlistor.json` under `--rot` innehåller bolaget och ordlistan, och whisper-loggen visar att `--prompt` användes. En andra körning med samma bolag utan `ordlista` i URL:en använder den sparade. En körning utan bolag har ingen `--prompt` i loggen. En körning med en ordlista på 600 tecken: sök i whisper-loggen efter `initial prompt is too long`; finns den ska gränsen i 6.4 sänkas tills den uteblir.
- Nivå 2 på engelska: `hel` med det engelska klippet och `sprak=en`.

Manuellt prov: spela in ett stycke där ett ovanligt namn sägs flera gånger, även efter den första minuten. Transkribera en gång utan bolag och en gång med ett bolag vars ordlista har namnet. Namnet ska stavas rätt genom hela texten andra gången. Välj samma bolag vid nästa stopp: ordlistan är ifylld.

Ägaren behövs för: provet med namnet.

### Steg 12 – Inställningsfönstret

Bygg: `Installningsfonster` enligt 9.4, med valet av app, avsnittet Ordlistor och statusraderna.

Automatiskt test: nivå 1 – `BolagsregisterTest` utökas med borttagning av ett bolag. Nivå 2 – `hel` går fortfarande igenom (valet av app i inställningarna påverkar inte provlägets `paket`).

Manuellt prov:

1. Öppna Inställningar…: fönstret kommer överst.
2. Ändra ett bolags ordlista, stäng och öppna igen: ändringen finns kvar, även i stoppdialogen. Ta bort ett bolag: det är borta ur dialogens lista.
3. Välj en annan webbläsare, spela ljud i den och spela in: menyraden heter `Spela in från <den valda appen>` och inspelningen innehåller den appens ljud.
4. Statusraderna stämmer med verkligheten.

Ägaren behövs för: de fyra proven.

### Steg 13 – Avbruten inspelning tas upp igen

Bygg: menyraden `Transkribera avbruten inspelning (…)`; dialogen i sin andra form (7.3); notisen vid start. Provlägeskommandot `transkribera-avbruten`.

Automatiskt test: nivå 2, `dodad` i sin helhet.

Manuellt prov: spela in tre minuter, tvångsavsluta appen och starta den igen. Notisen och menyraden visar rätt datum och tid. Välj raden, välj bolag och namn, bekräfta: mappen får namnet och de tre filerna, och menyraden försvinner.

Ägaren behövs för: provet.

### Steg 14 – Inspelning under transkribering, och kön

Bygg: `Apptillstand` delas i inspelning och kö enligt 7.2; `Transkriberingsko` i kärnan (ett jobb i taget, i tur och ordning, fel och avbrott släpper fram nästa); ompackningen görs genast vid stopp, utanför kön; menyns ködel; `Avbryt alla transkriberingar`; flera rader för avbrutna inspelningar; frågorna vid Avsluta i 7.4; en notis per transkript; ikonen enligt 7.1; vakenheten hålls så länge något pågår. Tillståndsfilen får fälten `ko` och `klara`.

Automatiskt test:

- Nivå 1: `TranskriberingskoTest`. Kön körs med en låtsad transkriberare som tar en halv sekund per jobb: tre jobb blir klara i den ordning de lades till; aldrig mer än ett jobb körs samtidigt; ett jobb som misslyckas släpper fram nästa; `avbryt` på det som körs släpper fram nästa; `avbryt alla` tömmer kön; ett jobb behåller det språk och den prompt det fick när det lades till, även om inställningen ändras efteråt.
- Nivå 2: `samtidigt` och `avbryt-i-ko` (14.3).

Manuellt prov:

1. Spela in två minuter från Safari och stoppa. Välj genast Spela in igen, spela in två minuter till och stoppa. Menyn visar under tiden både inspelningen och transkriberingen, och efter andra stoppet `I kö: 1 inspelning`. Ikonen har röd prick så länge inspelningen pågår och timglas därefter.
2. Två notiser kommer, en per transkript, och var och en öppnar sin egen text.
3. Välj Avsluta TScribe medan båda pågår: frågan har texten i 7.4.

Ägaren behövs för: de tre proven.

### Steg 15 – Felfall

Bygg: alla rader i avsnitt 11 som inte redan finns. Raderna om uppdatering av whisper och av appen och om installationskommandot hör inte hit; de byggs i steg 17–19. *(Meningen är tillagd i revision 3.)*

Automatiskt test:

- Nivå 1: disk-full-gränserna prövas som rena funktioner (ledigt utrymme in, beslut ut).
- Nivå 2: `fel`. Därtill: `spelaren` dödas under inspelning – tillståndet återgår till `redo` med en stängd fil, eller tystnadsvakten slår till; anteckna vilket (2.4). Modellfilen döps tillfälligt om före `stoppa` – modellen hämtas på nytt och transkriberingen fortsätter av sig själv (tar flera minuter; körs bara på begäran, `kedjeprov.sh modell-saknas`).

Manuellt prov, för texterna i varningsrutorna:

1. Avsluta Safari och välj Spela in.
2. Stäng av behörigheten i Systeminställningar och välj Spela in. Slå sedan på den igen.
3. Sätt `whisperSokvag` till en fil som inte finns, se till att de andra sökvägarna inte nås, och stoppa en inspelning.

Texterna ska stämma ordagrant med avsnitt 11. I varje fall där en inspelning fanns ligger ljudet kvar och går att transkribera från menyn efter att felet är åtgärdat.

Ägaren behövs för: de tre proven, och klicken i Systeminställningar i prov 2.

### Extrasteg A – Processtappar i stället för ScreenCaptureKit

Görs bara om avsnitt 2.2 säger det. Kräver macOS 14.2.

Bygg: `TappLjud`, en andra implementation av `Ljudfangst`, efter Apples exempel ”Capturing system audio with Core Audio taps”: `CATapDescription` → `AudioHardwareCreateProcessTap` → aggregerad enhet med tappen i `kAudioAggregateDevicePropertyTapList` → IO-procedur som lämnar ljudet vidare. Lägg `NSAudioCaptureUsageDescription` i Info.plist. Börja med att lista systemets ljudprocesser medan Safari spelar och anteckna vilka paket-id:n som faktiskt ger ljud. På macOS 26: pröva `bundleIDs` och `isProcessRestoreEnabled` först. Provlägets behörighetskontroll måste göras på annat sätt, eftersom `CGPreflightScreenCaptureAccess()` gäller den andra behörigheten: starta tappen och räkna en inspelning som helt saknar ljud som `behorighetSaknas` **(att verifiera på Macen)**.

Automatiskt test: nivå 2 – `hel`, `bara-appen`, `dodad` och `ombyggd`, med spelaren som källa. Därtill: spelaren startas om mitt i en inspelning, och ljudet från den andra omgången finns med.

Manuellt prov: de tre proven i steg 3, med Safari. Starta dessutom om Safari mitt i en inspelning och börja spela igen: ljudet kommer tillbaka.

Ägaren behövs för: klicket som ger behörigheten för systemljud, en gång, och proven med Safari.

### Steg 16 – Slutprov: Klart när

Bygg: ingenting.

Automatiskt test, före det manuella: hela nivå 1 (`swift test`) och hela nivå 2 (`skript/kedjeprov.sh`) går igenom i en följd.

Manuellt prov, av ägaren. Terminalen är stängd under prov 1.

1. **En riktig sändning på 30 minuter som kräver inloggning spelas in och blir text utan att du rör terminalen.** Logga in på sändningen i Safari, välj Spela in, lyssna i 30 minuter, välj Stoppa och transkribera, välj bolag och namn, vänta på notisen och klicka på den. Texten öppnas, och mappen innehåller `ljud.m4a`, `transkript.txt` och `transkript.srt`.
2. **Transkriberingen tar högst cirka 10 minuter på din M1 Pro.** Sessionen läser tiden för prov 1 i `tscribe.log`.
3. **Behörighetsfrågan kommer en gång, inte efter varje ombyggnad.** Redan prövat automatiskt av `ombyggd`. Ägaren bekräftar det med ögat: sessionen ändrar en kodrad och bygger om, ägaren spelar in en minut från Safari, och ingen fråga om inspelningsbehörighet visas.
4. **En avbruten inspelning, där appen tvångsavslutas, går att spela upp och transkribera fram till avbrottet.** Redan prövat automatiskt av `dodad`. Ägaren gör det en gång på riktigt: spela in tio minuter från Safari, tvångsavsluta appen från Aktivitetskontroll, öppna `inspelning.mov` i QuickTime Player, starta appen och välj Transkribera avbruten inspelning. Ljudet går att spela, och texten täcker tiden fram till högst några sekunder före avbrottet.

Ägaren behövs för: alla fyra.

### Steg 17 – Installation med ett kommando, och README *(nytt i revision 3)*

Bygg: `skript/installera.sh` enligt 10.6, med `--fran-appen` och `--torrkorning`. `bygg.sh` stämplar Info.plist enligt 10.7. `Appversion` läser stämplarna. `Upptagenmarkering`: appen skriver filen `upptagen` när en inspelning startar eller ett jobb läggs i kön och tar bort den när inget pågår och vid avslut. `README.md` med texten i 10.11. Statusrad 6 i inställningsfönstret, tills vidare bara med versionen.

Automatiskt test:

- Nivå 1: `InstallationTest`, `UpptagenmarkeringTest`.
- Nivå 2: `installera-igen`. Efter `bygg.sh`: `plutil -p /Applications/TScribe.app/Contents/Info.plist` visar de fyra nycklarna i 10.7, och `TScribeCommit` är lika med `git rev-parse HEAD`. `ombyggd` går fortfarande igenom, vilket visar att stämplarna inte ändrar signeringskravet.

Anteckna i 10.6 vad punkt 6 gjorde på den här datorn: om `git ls-remote origin` redan fungerade eller om inloggning med `gh` behövdes.

Manuellt prov: läs README från början till slut som om du satt vid den andra datorn. Inställningsfönstret visar versionen med datum och kort nummer.

Ägaren behövs för: att läsa README. Inloggning på GitHub i webbläsaren, om punkt 6 behöver den på den här datorn. Svaret på frågan om kodförrådet ska vara privat eller publikt (10.8) behövs inte för att bygga steget.

### Steg 18 – Appen hittar och installerar sin egen uppdatering *(nytt i revision 3)*

Bygg: `Underhallsregler`; `Underhall` med timern; anropen till `git` i `Appversion` (10.8); underhållsdelen i menyn med raderna för appen (7.2); `bygg.sh --forsiktigt` (10.9); starten av `installera.sh --fran-appen` med utdata till fil; notiserna `TScribe är uppdaterad`, `Uppdateringen av TScribe väntar` och `TScribe kunde inte uppdateras` (avsnitt 8); raderna om appens uppdatering i avsnitt 11; frågan vid Avsluta (7.4); statusrad 6 i sin helhet och knappen `Sök efter uppdateringar nu` (9.4). Provlägets `kontrollera?vad=app` och `uppdatera-app`; fältet `app` i tillståndsfilen.

Automatiskt test:

- Nivå 1: `UnderhallsreglerTest`, `AppversionTest`.
- Nivå 2: `sjalvuppdatering`. Det besvarar också de två punkterna att verifiera i 10.9: att skriptet lever vidare när appen avslutas, och att `codesign` inte frågar på nytt.

Anteckna hur felutskriften från `git fetch` ser ut utan nätverk (pröva med `https_proxy=http://127.0.0.1:9`) och rätta 10.8 om de två felen inte går att skilja åt.

Manuellt prov. Sessionen bygger och installerar appen, och skjuter därefter upp en liten incheckning till `main` (till exempel dokumentets anteckningar för steget).

1. Öppna Inställningar… och välj `Sök efter uppdateringar nu`. Statusraden säger att en version finns, och menyn har raden `Uppdatera TScribe (version från …)`.
2. Starta en inspelning: raden är grå med tillägget `– när inget pågår`. Stoppa inspelningen och vänta tills transkriberingen är klar.
3. Välj raden. Menyn visar `Uppdaterar TScribe – appen startar om när det är klart`. Efter ett par minuter försvinner ikonen och kommer tillbaka, och notisen `TScribe är uppdaterad` visas.
4. Spela in en minut från Safari: ingen fråga om inspelningsbehörighet visas.

Ägaren behövs för: de fyra proven. Nyckelringen kan fråga en gång när `codesign` för första gången körs från appen; välj Tillåt alltid och anteckna att frågan kom.

### Steg 19 – whisper hålls aktuell *(nytt i revision 3)*

Bygg: `Brew`, `WhisperKontroll`, `WhisperUppdatering` (6.7); de låtsade programmen i `Tests/Hjalpskript/`; raderna för whisper i menyns underhållsdel och raden `Väntar på att whisper uppdateras` i ködelen (7.2); kön står still under uppdatering och kontroll; notiserna om whisper (avsnitt 8); raderna om whisper i avsnitt 11; frågan vid Avsluta (7.4); statusrad 5 (9.4); sökordningen med `whisperReserv` (6.1); jämförelsen mot `whisperVerifieradVersion` vid start. Provlägets `kontrollera?vad=whisper` och `uppdatera-whisper`; startargumentet `--kontroller`; fältet `whisper` i tillståndsfilen.

Automatiskt test:

- Nivå 1: `BrewTest`, `WhisperKontrollTest`, `WhisperUppdateringTest`.
- Nivå 2: `whisper-koll` och `whisper-uppdatering`.
- Mot det riktiga Homebrew, en gång, för punkterna att verifiera i 6.7:
  1. `brew outdated --json=v2 --formula whisper-cpp` och `brew list --versions whisper-cpp`: svaren tolkas av `Brew`. Skriv in den verkliga formen i 6.7 och lägg svaren som testdata i `BrewTest`.
  2. Samma kommando med `https_proxy=http://127.0.0.1:9`, som efterliknar ett nätverk som är nere: anteckna avslutskod och utskrift, och att appen behandlar det som en misslyckad kontroll utan att något syns.
  3. Kontrollen i 6.7 mot den installerade `whisper-cli` med den riktiga modellen: godkänd. Anteckna hur lång tid den tog.
  4. `whisper-cli --version`: anteckna om flaggan finns i Homebrews version (den finns i `cli.cpp` på `master`).
  5. Kör `whisper-cli --help` med den fulla sökvägen i Cellar (`/opt/homebrew/Cellar/whisper-cpp/<version>/bin/whisper-cli`): fungerar det är det ett första besked om att reservversionen i 6.7 går att köra. Hela beskedet kommer först vid en riktig uppgradering.

Manuellt prov:

1. Sessionen sätter tillfälligt `whisperTillganglig` till `9.9.9` med `defaults write`. Menyn visar `Uppdatera whisper (<installerad> → 9.9.9)`. Under en inspelning är raden grå med tillägget `– när inget pågår`.
2. Välj raden när inget pågår. Eftersom ingen nyare version finns på riktigt kommer notisen `whisper kunde inte uppdateras`, och en kort inspelning transkriberas som vanligt efteråt. Sessionen tar bort värdet.
3. Statusrad 5 i inställningsfönstret visar den installerade versionen och när den kontrollerades.
4. Nästa gång Homebrew har en nyare version på riktigt: välj `Uppdatera whisper`, vänta på notisen `whisper är uppdaterat`, och anteckna i 6.7 hur det gick och om den gamla versionen låg kvar i Cellar under kontrollen. Det här provet har ingen tidsgräns och hindrar inte steg 20.

Ägaren behövs för: prov 1–3, och prov 4 när tillfället kommer.

### Steg 20 – Slutprov på en andra dator *(nytt i revision 3)*

Bygg: ingenting nytt. Det som proven visar rättas i `installera.sh`, i startraden och i README, och i 10.6–10.11.

Automatiskt test, på den första datorn före det manuella: hela nivå 1, hela nivå 2 och `skript/kedjeprov.sh underhall` går igenom i en följd. På den andra datorn, efter prov 1: `"$HOME/Library/Application Support/TScribe/Kod/skript/installera.sh" --torrkorning` skriver `finns` på varje rad, och `codesign -d -r- /Applications/TScribe.app` visar ett krav med `identifier "se.eqe.tscribe"` och `certificate leaf`.

Manuellt prov, av ägaren vid den andra datorn, med README som enda hjälp:

1. **Installationen.** Följ README från punkt 1. Vågformsikonen finns i menyraden när Terminal skriver `TScribe är installerad.` Anteckna hur lång tid det tog, varje fråga som kom, och allt i README som inte stämde. Ingen varning från Gatekeeper visas när appen startar.
2. **Första inspelningen.** Hämta den svenska modellen från menyn. Spela in två minuter från Safari: behörighetsfrågan kommer en gång. Stoppa, och vänta på notisen och texten.
3. **Kommandot en gång till.** Klistra in startraden igen. Den slutar med `TScribe är uppdaterad.` utan att fråga om något. Transkriptet från prov 2 och bolagets ordlista finns kvar, och nästa inspelning startar utan behörighetsfråga.
4. **Uppdatering från menyn.** Sessionen på den första datorn skjuter upp en liten incheckning. På den andra datorn: Inställningar… ▸ `Sök efter uppdateringar nu`, välj `Uppdatera TScribe` i menyn, vänta på notisen `TScribe är uppdaterad`. Spela in en minut: ingen behörighetsfråga.
5. **Per dator.** Bolaget och ordlistan från prov 2 finns inte på den första datorn, och den första datorns bolag finns inte på den andra.

Ägaren behövs för: alla fem, och för den andra datorn. Datorns lösenord, inloggningen på GitHub och klicket som ger inspelningsbehörigheten kan bara ägaren ge.

## Avvikelser

Val som inte står i designen, eller där Macen inte betedde sig som designen sa. Nyast sist.

### Steg 0 (2026-12-14)

Macen: macOS 26.5 (25F71), arm64, bara kommandoradsverktygen (`/Library/Developer/CommandLineTools`), Swift 6.3.3, Homebrew fanns, cirka 77 GB ledigt. Följder enligt steg 0 punkt 1: påminnelsen i 2.1 är aktuell (15 eller senare), extrasteg A är möjligt (14.2 eller senare), och `CATapDescription.bundleIDs` finns (26 eller senare).

- **`skript/test.sh` i stället för ett naket `swift test`.** Med bara kommandoradsverktygen hittar inte `swift test` ramverket Swift Testing, fast det finns installerat (14.2). Skriptet pekar ut ramverkets mapp med `-Xswiftc -F`, `-Xlinker -F` och `-Xlinker -rpath` utifrån `xcode-select -p` och skickar övriga argument vidare till `swift test`. Valt framför de två vägarna i 14.2 eftersom testerna då förblir vanliga Swift Testing-tester, ingen Xcode på över 10 GB behövs och inget eget testprogram behöver underhållas. Med full Xcode finns ramverket på sökvägen och flaggorna gör ingen skada. Överallt där dokumentet säger `swift test` avses `skript/test.sh`.
- **Formeln heter nu `whisper.cpp`.** `brew install`, `brew outdated` och `brew list` godtar fortfarande `whisper-cpp`, men svaren innehåller det nya namnet (`whisper.cpp 1.9.6`) och stderr en varning om namnbytet. `Brew` (steg 19) ska därför godta båda namnen i svaren och inte räkna varningen som fel. Anropen i designen behålls med `whisper-cpp` tills vidare, eftersom aliaset fungerar; byts de mot `whisper.cpp` sker det i steg 19. Cellar-sökvägen i 6.7 är `/opt/homebrew/Cellar/whisper.cpp/<version>/`.
- **Storleken på den engelska modellen.** Filen är 3 095 033 483 byte, alltså 3,1 GB eller 2,9 GiB. Texterna som användaren ser (`… för engelska (2,9 GB)`) står ordagrant i designen och behålls; den svenska texten säger 3,1 GB om en fil av exakt samma storlek. Ägaren kan välja att rätta den engelska texten till 3,1 GB.
- **`Package.swift` har i steg 0 bara kärnan och dess tester.** Målen för appen och hjälpprogrammen läggs till i steg 1 och 3, som designen säger. Lägsta plattform är macOS 14 redan nu.
- **`.gitignore`** utesluter byggresultat (`.build/`, `bygge/`), modellfiler, ljudfiler och certifikatfiler, så att de inte kan checkas in av misstag.

### Steg 1 (2026-12-14)

- **Menyn i steg 1** har raderna för viloläget: `Spela in från Safari`, `Senaste transkript` (grå), `Hämta språkmodellen för svenska (3,1 GB)` (eftersom modellen saknas), `Språk` ▸ `Svenska`/`Engelska` med bock enligt `sprak`, `Inställningar…` och `Avsluta TScribe`. Bara Avsluta gör något. Raderna `Transkribera avbruten inspelning (…)` kommer i steg 13, som designen säger; `Inställningar…` får sitt fönster och `SettingsLink` i steg 12.
- **Hjälpprogrammen** `TScribeSkrivprov` och `TScribeSpelare` läggs till i `Package.swift` i steg 3, där de byggs; tomma mål nu skulle bara vara kod utan uppgift.
- **`Info.plist`** har redan schemat `tscribe` (`CFBundleURLTypes`); appen lyssnar inte på det förrän provläget byggs i steg 3.
- **`Inspelningsmapp`**: en mapp som både har `inspelning.mov` och `transkript.txt` räknas som avbruten, eftersom 9.1 säger att `inspelning.mov` gör en mapp avbruten. Avbrutna mappar sorteras efter när mappen skapades, alltså när inspelningen startade, eftersom namnet inte längre bär klockslaget när inspelningen har fått ett namn.
- Efter `bygg.sh` på ägarens Mac: `pgrep -x TScribe` ger en process, och `plutil` visar `LSUIElement` sann och `CFBundleIdentifier` `se.eqe.tscribe`. Byggtiden i release var cirka 45 sekunder första gången.

### Steg 2 (2026-12-14)

- **`skapa-certifikat.sh` vägrar skapa om certifikatet.** Finns `TScribe Signering` redan avslutar skriptet med en rad om det, så att det är ofarligt att köra igen (10.2, 10.6 punkt 8). Nyckelfilerna skrivs i en tillfällig mapp som tas bort även om skriptet avbryts.
- **`bygg.sh` stannar med ett meddelande om certifikatet saknas,** i stället för att `codesign` ger ett mindre begripligt fel.
- **`bygg.sh` väntar på att den gamla appen har avslutats** (högst 10 sekunder) innan den nya startas. Första bygget i steg 2 fick annars `_LSOpenURLsWithCompletionHandler() failed with error -600` från `open`, eftersom den gamla processen ännu inte var borta. Samma väntan står redan i 10.9 punkt 6 för `--forsiktigt`.

### Steg 3 (2026-12-14)

- **Hela paketet byggs i Swift 5-läge** (`swiftLanguageModes: [.v5]`). Swift 6-läget gör kontrollen av samtidighet strikt, och ScreenCaptureKits återanrop, `AVAssetWriter` och SwiftUI hade krävt många markeringar utan att göra appen säkrare: all skrivning till fil sker ändå på `Filskrivare`s egen kö. Verktygsversionen är fortfarande 6.0.
- **Provtexterna ligger som textfiler** i `Tests/Provtexter/` (`sv-a.txt`, `sv-b.txt`, `en.txt`) och läses av `Provtexter.swift`. Då kan `kedjeprov.sh` använda samma facit utan att tolka Swift-kod. Texterna är skrivna enligt 14.1: vanliga ord, inga siffror, förkortningar eller egennamn. `say -v Alva` gör cirka 39 sekunder av text A.
- **`TScribeSkrivprov` har två kommandon:** `skriv` för `KraschTest` som designen säger, och `mat`, som läser en ljudfil till slut med `AVAssetReader` och skriver längd och effektivvärde. Kedjeprovet använder `mat` för att kontrollera att `inspelning.mov` går att läsa och inte är tyst.
- **`Ljudverktyg`** i kärnan läser ett klipp i fångstens format (48 kHz, två kanaler, flyttal) och gör `CMSampleBuffer` av det, och mäter en fil. Både `KraschTest` och `TScribeSkrivprov` använder det.
- **`Logg`** skriver `tscribe.log` (9.2) redan nu; städningen av loggar äldre än 30 dagar kommer senare.
- **`Filskrivare.stang()` tar bort filen och kastar `ingetLjud`** om ingen buffert alls kom, så att en tom `inspelning.mov` inte blir en avbruten inspelning som inte går att öppna.
- **Varningsrutorna för `Safari är inte igång` och `TScribe får inte spela in ljud`** (avsnitt 11) finns redan, med texterna ordagrant, eftersom ägaren behövde dem när behörigheten gavs. Övriga felfall kommer i steg 15.
- **`kedjeprov.sh`** har i steg 3 fallen `hel` (förenklad: slutar vid stängd fil och kontrollerar att `inspelning.mov` går att läsa, är minst lika lång som klippet och högst tolv sekunder längre, och inte är tyst) och `ombyggd`. Spelaren startas med `--vanta 3`, så att inspelningen hinner börja innan klippet spelas.
- **`KraschTest` på Macen:** efter `SIGKILL` vid 20 skrivna sekunder gick 15,96 sekunder att läsa, effektivvärde −14 dBFS. Fragmentskrivningen håller alltså, och reservvägen i 3.5 behövs inte.
- Ägaren rapporterade inte om systemet visar en inspelningssymbol i menyraden; det antecknas när det är känt.

### Steg 4 (2026-12-14)

- **Tystnadsvakten ligger i kärnan** (`Tystnadsvakt`) och matas av `Filskrivare` med varje bufferts nivå och tidsstämpel. Den räknar på buffertarnas tid, inte på klockan, eftersom ScreenCaptureKit skickar buffertar även när appen är tyst (2.4, utfall i steg 3). Menyraden visas så länge det är tyst och försvinner när ljudet kommer tillbaka; `harSlagitTill` gäller hela inspelningen, så att notisen i steg 10 bara skickas en gång.
- **Ikonen med röd prick** ritas som en bild som inte är mallbild, där vågformen tonas i menyradens textfärg (`labelColor`) när bilden ritas, så att den följer ljus och mörk menyrad. Ägaren har sett den i menyraden.
- **Tiden i menyn:** under inspelning räknar appen upp ett värde en gång i sekunden, så att menyn har rätt tid när den öppnas. Det kostar en uppdatering i sekunden under inspelning och ingenting annars.
- **Tillståndsfilen** har två fält utöver 14.3: `avbrutna` (sökvägarna till de avbrutna mappar som hittades vid start, 3.4) och `tyst` (tystnadsvakten är utlöst). Kedjeprovets `dodad` läser `avbrutna`.
- **Vakenheten släpps vid stopp** tills transkriberingen finns (steg 8); därefter släpps den när transkriberingen är klar, som avsnitt 4 säger.
- **`kedjeprov.sh`** har fått fallen `vaken` och `dodad` (första halvan, och dessutom att mappen hittas som avbruten vid nästa start). Utfall på Macen: `pmset -g assertions` visar `PreventUserIdleSystemSleep named: "TScribe spelar in"` under inspelning och ingenting efteråt (avsnitt 4 bekräftat). Efter `pkill -9` vid 20 sekunder gick 15,96 sekunder att läsa.

### Steg 5 (2026-12-14)

- **Stoppdialogen är ett SwiftUI-fönster** i ett `NSWindow` på flytande nivå, med `NSComboBox` för bolaget (7.3). Bolagslistan är tom tills `Bolagsregister` finns i steg 11. Fält 3 följer bolagets namn så länge det inte har ändrats för hand, redan nu. Ordlistefältet tar inte emot fler än 600 tecken. Bolag, ordlista och språk skickas med till stoppet men används först i steg 11.
- **Fönstrets stängningsknapp betyder Fortsätt spela in,** liksom Esc. Inget stoppas utan att du har valt Stoppa och transkribera.
- **Ompackningen görs också när strömmen stoppas av systemet,** och vid Avsluta. En sådan mapp får inget nytt namn och ligger kvar som avbruten (`ljud.m4a` utan transkript) tills steg 13 tar upp den.
- **Omdöpningen görs efter ompackningen,** med `Mappnamn.ledigt(…, utom:)` så att en mapp aldrig krockar med sig själv. Misslyckas den behåller mappen klockslaget och felet loggas.
- **Frågan vid Avsluta** (7.4) visas bara utanför provläge. I provläge stänger `avsluta` filen och packar om den utan fråga.
- **`kedjeprov.sh`** har fått fallet `namn`: `namn=Prov/ett` ger `<datum>_Prov-ett`, utan namn blir det `<datum>_<TT.MM>`, och `avsluta` under inspelning lämnar `ljud.m4a` och ingen `inspelning.mov`. `hel` kontrollerar nu att mappen heter `<datum>_Kedjeprov` och bara innehåller `ljud.m4a`.

### Steg 6 (2026-12-14)

- **Omvandlingen görs direkt efter stoppet,** utanför den kö som ännu inte finns (steg 14), och tillståndsfilen säger `arbetar` under tiden och `redo` efteråt. Så betyder `redo` redan nu att inget bearbetas, som 14.3 säger. En ny inspelning kan startas under omvandlingen.
- **Källan är `ljud.m4a`, eller `inspelning.mov` om ompackningen misslyckades** (avsnitt 11).
- **En halvfärdig `ljud-16k.wav` tas bort** om omvandlingen misslyckas.
- **`kedjeprov.sh` `hel`** kontrollerar nu att mappen innehåller `ljud.m4a` och `ljud-16k.wav` och inget annat, och att `afinfo` visar `1 ch, 16000 Hz, Int16`.

### Steg 7 (2026-12-14)

- **Den svenska modellen är hämtad** till `~/Library/Application Support/TScribe/Modeller/kb-whisper-large.bin`, 3 095 033 483 byte. Hämtningen tog 101 sekunder på ägarens nätverk, och kontrollen i 6.2 godkände filen.
- **`Content-Length` läses ur det slutliga svaret** efter omdirigeringen till Hugging Faces CDN (utfall i steg 0); svarar servern med något annat än 200 eller 206 räknas det som nätverksfel.
- **Återupptagningen gäller inom samma körning av appen.** Hämtaren sparas per språk, och dess `resumeData` hålls i minnet. Avslutas appen börjar nästa hämtning om från början; designen kräver inte mer.
- **Ikonen visar timglaset** (7.1) medan en modell hämtas utan inspelning, och tillståndsfilen säger `arbetar`. Fältet `ko` med steget `hamtarModell` kommer med kön i steg 14.
- **Provlägets `avbryt`** avbryter tills vidare bara hämtningen; transkriberingen tillkommer i steg 8.
- **`kedjeprov.sh modell`** körs bara med sitt namn, eftersom det hämtar 3 GB första gången. Det hämtar den svenska modellen och kontrollerar storleken mot serverns, avbryter en hämtning av den engelska efter tio sekunder (ingen färdig fil skapas, den svenska rörs inte, ingen `.del` blir kvar) och prövar återupptagningen.
- **Felnotisen `Språkmodellen kunde inte hämtas`** (avsnitt 11) kommer med notiserna i steg 10; tills dess loggas felet och provläget får koden `modellhamtningMisslyckades`. Varningsrutan för för lite utrymme finns redan, med texten ordagrant.
- **Det manuella provet** (förloppet i menyn ökar) gjordes inte, eftersom den svenska modellen hämtades av kedjeprovet innan ägaren hann titta. Det går att se när den engelska modellen hämtas i steg 11.

### Steg 8 (2026-12-14)

- **Skärmen hålls tänd under inspelning.** Avsnitt 4 sa att skärmen får slockna, men ScreenCaptureKit stoppar strömmen när den gör det (utfall i avsnitt 4). Det upptäcktes när ett kedjeprov avbröts efter 30 sekunder, mitt i en inspelning, i samma sekund som skärmen slocknade. Ändringen är den minsta som håller: `Vakenhet` tar en andra aktivitet, `.idleDisplaySleepDisabled`, från start till stopp av inspelningen. Ett lock som stängs eller en skärm som låses stoppar inspelningen ändå; det första är en känd begränsning sedan förut, det andra prövas i steg 15. Reservvägen, om ägaren hellre vill att skärmen ska få slockna, är processtapparna i extrasteg A, som inte beror på skärmen. `kedjeprov.sh vaken` kontrollerar nu båda raderna i `pmset -g assertions`.
- **Jobbet körs direkt efter stoppet,** tills kön finns (steg 14): modellen hämtas om den saknas, ljudet omvandlas, whisper-cli körs. Tillståndet är `arbetar` under tiden. Ett jobb behåller det språk som gällde när stoppet bekräftades.
- **Menyns ködel** visar `Förbereder <namn>…` under omvandlingen och `Transkriberar <namn> – N %` under whisper (7.2), med namnet utan datum; före den första förloppsraden står raden utan procent. whisper-cli 1.9.6 skriver förloppet sällan för korta inspelningar (för 40 sekunder bara 75 och 100 %).
- **Vakenheten släpps när transkriberingen är klar** eller har misslyckats (avsnitt 4).
- **Avsluta under inspelning** stänger filen och packar om den men transkriberar inte (7.4). En whisper-process som körs när appen avslutas avbryts, och dess halvfärdiga utfiler tas bort.
- **Varningsrutan `whisper-cli är inte installerat.`** finns redan, med texten ordagrant. Notiserna vid lyckad och misslyckad transkribering kommer i steg 10; tills dess loggas utfallet, och provläget får koderna `whisperMisslyckades`, `whisperSaknas` och `omvandlingMisslyckades`.
- **`senastKlar`** i tillståndsfilen sätts redan nu när ett transkript blir klart.
- **`TScribeSkrivprov jamfor`** räknar andelen felaktiga ord åt kedjeprovet med samma `Textjamforelse` som testerna.
- **`kedjeprov.sh`**: `hel` går nu hela vägen och jämför texten med facit; nya fall `bara-appen` (afplay spelar det engelska klippet samtidigt; orden shopkeepers, baker, children, neighbours och river får inte finnas i transkriptet) och `avbryt`. Spelaren startas nu med en väntan tills dess process finns, eftersom ScreenCaptureKit annars ibland inte hittade den direkt efter en ombyggnad.
- **Ägarens prov** med fem minuter riktigt svenskt tal: texten är begriplig och tiderna i srt-filen stämmer.

### Steg 9 (2026-12-14)

- **Tidsraden i `tscribe.log`:** efter varje lyckad transkribering skrivs en rad `Tider för <mapp>: ljud N min, ompackning X s, omvandling Y s, whisper-cli Z s (Q × realtid)`. Det är den raden steg 16 läser.
- **Förhandsmätningen är ett test som bara körs på begäran,** eftersom den tar sex minuter: `TSCRIBE_TIDSMATNING=1 skript/test.sh --filter TidsmatningTest`. Annars hoppas det över och säger det. Resultatet står i 6.6.

### Steg 10 (2026-12-15)

- **Notiser i provläge visas inte.** Begäran skrivs i `tscribe.log` (`Notis begärd: <rubrik> / <text> (provläge, visas inte)`) men skickas inte till macOS, så att ägaren inte får en notis per kedjeprov. Det är den raden `hel` letar efter. Klicket på en notis prövas bara för hand, som 14.3 säger.
- **Inställningarna ligger i provläge i `<rot>/installningar.plist`.** Steg 10 kräver att `senasteTranskript` sätts under `--rot`; designen sa inte hur. Alla inställningar läses och skrivs genom `Installningar`, som i provläge använder den filen i stället för appens vanliga inställningar.
- **Minuterna i notisen** avrundas till närmaste hela minut, med `1 minut` i singular, och under en halv minut räknas som en minut.
- **Notisen `Språkmodellen behöver hämtas`** skickas vid varje start där modellen för det valda språket saknas, inte bara vid den första. Designen har ingen inställning som minns att den skickats, och en start utan modell är sällsynt.
- **Notisen `Språkmodellen kunde inte hämtas`** (avsnitt 11) skickas bara när en inspelning väntade på modellen. Texten säger att ljudet är sparat, vilket inte stämmer när hämtningen startades från menyn.
- **`Inspelningen stoppades`** skickas när strömmen stoppas av systemet, med orsaken `<app> avslutades. Ljudet fram till dess är sparat.` Den fulla disken (avsnitt 11) är inte byggd än.
- **Notiserna för uppdateringar och för avbrutna inspelningar vid start** finns som funktioner i `Notiser` men skickas först från de steg som bygger händelserna (12, 17–20).
- *Utfall på Macen:* macOS svarade först `inte tillåtna` utan att ägaren såg någon fråga, troligen för att frågan kom när ingen satt vid datorn. Ägaren slog på notiserna i Systeminställningar ▸ Notiser. Därefter godkände ägaren båda proven: klicket på notisen och Senaste transkript öppnar `transkript.txt`.

### Steg 11 (2026-12-15)

- **whisper-cli startas med `posix_spawn`, inte med `Process`.** `Process` skickar argumenten i sönderdelad form (NFD), så att å blir a följt av en ring. En ordlista med å, ä och ö blev då längre i token (517 tecken gav 247 token i appen men inget varningsläge när samma text skickades oförändrad), och modellen fick se andra tecken än de som skrevs. `Programstart` i kärnan skickar strängens egna byte och återställer signalhanteringen i barnprocessen, så att SIGTERM alltid verkar. `ProgramstartTest` prövar båda.
- **Ordlistegränsen är 500 tecken** (6.4).
- **Gränsen för andelen felaktiga ord är 0,10** (14.1).
- **Prompten:** en avslutande punkt eller ett avslutande komma i ordlistan tas bort, så att prompten slutar med en enda punkt. Radbrytningar i fältet blir mellanslag.
- **I provläge ligger ordlistorna i `<rot>/ordlistor.json`**, som 14.3 säger.
- **Fält 2 i dialogen** fylls med bolagets ordlista när namnet i fält 1 är ett sparat bolag (utan hänsyn till stora och små bokstäver), och töms om namnet sedan ändras till ett nytt bolag.
- **Provlägets `stoppa` utan `ordlista`** behåller den sparade ordlistan; med `ordlista=` (tom) töms den.
- **`kedjeprov.sh`**: nya fall `engelska` (hela kedjan med det engelska klippet och `sprak=en`) och `ordlista` (fyra korta inspelningar i samma rot: med bolag och ordlista, samma bolag med annan stavning utan ordlista, utan bolag, och en ordlista med verkliga namn på 500 tecken). Skriptet vägrar att köra med låst skärm och håller skärmen tänd med `caffeinate` medan det körs.
- *Utfall på Macen:* med låst skärm går det inte att starta en inspelning; ScreenCaptureKit hittar inga fönster och appen svarar `appenArInteIgang`. Det hör till steg 15.
- *Utfall på Macen, ordlistans verkan:* ett syntetiskt klipp på 58 sekunder där `Hjalmar Qvarfordt` sägs sex gånger och `Zethraeus Mekaniska` två gånger. Utan ordlista: 0 av 6 och 0 av 2 rätt (`Kvarfort`, `Zethreus`), andel felaktiga ord 0,144. Med ordlistan: 6 av 6 och 2 av 2, också efter de första 30 sekunderna, andel 0,076. Ägarens prov med riktigt tal gav rätt namn redan utan ordlista; vanliga namn behöver den inte.
- *Ägarens prov:* ordlistan fylls i när samma bolag väljs igen.

### Steg 12 (2026-12-15)

- **Statusrad 5 och 6 och knappen `Sök efter uppdateringar nu`** byggs med uppdateringarna i steg 17–20. Fönstret har i övrigt allt i 9.4.
- **`Lägg till bolag…`** öppnar en ruta med rubriken `Lägg till bolag`, fältet `Bolagets namn` och knapparna `Lägg till` och `Avbryt`. Designen anger inte de texterna. Ett namn som redan finns lägger inte till något, utan markerar det befintliga bolaget.
- **En ordlista som ändras i fönstret sparas direkt**, och bolaget räknas inte som använt; ordningen i listan ändras alltså inte.
- **Räknaren** visar `0 av 500 tecken`, efter gränsen i 6.4.
- **Övriga appar i väljaren** är de vanliga appar som har ett fönster på skärmen, i bokstavsordning efter webbläsarna. Den valda appen finns alltid med i listan, också när den inte är igång.
- **Statusraderna** läses om varannan sekund medan fönstret är öppet.
- *Ägarens prov:* alla fyra godkända – fönstret kommer överst, ändrade och borttagna bolag syns i stoppdialogen, inspelning från en annan webbläsare fungerar och menyraden följer valet, och statusraderna stämmer.

### Steg 13 (2026-12-15)

- **Notisen vid start** skickas bara när en mapp med `inspelning.mov` hittas, alltså en inspelning som avbröts mitt i. En mapp med bara `ljud.m4a`, där transkriberingen misslyckades eller avbröts, står i menyn men ger ingen notis vid varje start; den fick redan en notis när det hände.
- **Datum och klockslag i menyraden och dialogen** är när mappen skapades, det vill säga när inspelningen startade. Omdöpningen bevarar det.
- **Lämnas namnet tomt i dialogens andra form** behåller mappen sitt namn, i stället för att få klockslaget.
- **Fönstertiteln i dialogens andra form** är `Transkribera avbruten inspelning`; designen anger bara rubriken och knapparna.
- **Raderna är grå medan en inspelning eller transkribering pågår,** tills kön finns (steg 14).
- **Provlägets `transkribera-avbruten`** tar den senaste avbrutna, eller den som `mapp=<mappens namn>` anger, och i övrigt samma parametrar som `stoppa`.
- **`kedjeprov.sh dodad`** går nu i sin helhet. Jämförelsen mot facits början görs av `TScribeSkrivprov jamfor-borjan`. Spelaren väntar tre sekunder innan talet börjar, som i `hel`; utan det föll de första orden utanför inspelningen och jämförelsen blev förskjuten. *Utfall:* 15,96 sekunder läsbara efter `pkill -9` vid 20 sekunder, och efter omstart 0,022 felaktiga ord mot facits början.
- *Ägarens prov:* tre minuter från Safari, tvångsavslutat och omstartat; notisen och menyraden visade rätt tid, och mappen fick namnet och de tre filerna.

### Steg 14 (2026-12-15)

- **Kön** är en egen typ i kärnan (`Transkriberingsko`), som kör ett jobb i taget i den ordning de lagts till. Ett jobb bär mappen, språket, prompten och, för en inspelning som just stoppats, ompackningen. Språk och ordlista bestäms alltså när jobbet läggs i kön, inte när det körs. En misslyckad eller avbruten transkribering släpper fram nästa.
- **Avsluta med bara kö** (ingen inspelning): efter frågan i 7.4 avslutas appen direkt. Den pågående transkriberingen avbryts och dess `ljud-16k.wav` tas bort; `ljud.m4a` finns kvar, så inspelningen står bland de avbrutna vid nästa start.
- **En avbruten inspelning som tas upp igen** packas om utanför kön och läggs sedan sist i den; den syns inte bland de avbrutna i menyn under tiden.
- **Upprepningsslinga i långa inspelningar.** Ägarens första riktiga inspelning, 104 minuter engelska, transkriberades rätt i 22 minuter; därefter skrev whisper samma mening, `We're going to be a little bit more creative.`, i resten av inspelningen. Ljudet var jämnt omkring −20 dBFS hela vägen. Orsaken är att whisper för vidare den text den nyss skrivit som sammanhang till nästa fönster och kan fastna i den. Samma 20 minuter körda om med dagens flaggor fastnade igen, i en annan mening; med `-mc 0` (inget textsammanhang) blev de 200 rader utan upprepning, med lika många skiljetecken. Appen skickar därför alltid `-mc` (`--max-context`) i 6.3:
  - **utan ordlista:** `-mc 0`;
  - **med ordlista:** ett tak som räcker till prompten men nästan inget mer, ordlistans tecken delat med 1,8, plus 1, högst 224. Taket räknas med prompten inräknad: `-mc 0` tillsammans med `--carry-initial-prompt` stängde av ordlistan helt (`Hjalmar Kvarfurt` i stället för `Hjalmar Qvarfordt`), medan ett tak på promptens längd behöll den. `kedjeprov.sh ordlista` går igenom med 500 tecken och utan varning.
  - *Utfall:* hela 104-minutersinspelningen körd om med `-mc 0` gav ungefär 17 000 ord, 640–890 ord per fem minuter hela vägen och ingen upprepad rad, på 12,3 minuter (0,12 × realtid). Skiljetecknen blir glesare i en del avsnitt, mest i frågestunden.
  - Kontrollen av flaggorna i steg 19 bör ta med `--max-context`.
  - Ett kedjeprov med lång inspelning läggs inte till: slingan går inte att framkalla med syntetiskt tal på beställning, och skyddet är argumentet, som provas i `WhisperAnropTest`.
- *Ägarens prov, väntar:* två inspelningar efter varandra (menyraden `I kö: 1 inspelning`, ikonen), två notiser som var och en öppnar sin text, och frågan i 7.4 vid Avsluta. Ägaren tar dem i ett svep när alla steg är byggda.

### Steg 15 (2026-12-19)

- **Diskutrymmet** prövas som rena funktioner i `Diskutrymme` (kärnan): minst 1 GB för att starta, under 200 MB stoppas inspelningen, kontroll var 30:e sekund räknat i appens sekundklocka. Utrymmet läses på den volym där `Transkriberingar` ligger (eller närmaste mapp som finns).
- **Ett skrivfel i `AVAssetWriter`** under inspelningen räknas som full disk och ger samma stopp och notis.
- **Felkoden `diskNastanFull`** i tillståndsfilen när starten stoppas av disken; den läggs till listan i 14.3.
- **Strömmen stoppas av systemet:** finns appen kvar bland de körande programmen blir notisens text `Inspelningen avbröts. Ljudet fram till dess är sparat.` (sista raden i avsnitt 11), annars `<app> avslutades. …`. Så skiljs en Mac som somnat från en webbläsare som avslutats, utan att något mer behöver upptäckas.
- **Provlägets inställningar** för felen, i `<rot>/installningar.plist`: `provLedigtUtrymme` (byte, läses om vid varje kontroll) låtsar en full disk, och `whisperUtanFastaPlatser` = `1` gör att bara `whisperSokvag` och `whisperReserv` räknas, så att `whisperSaknas` går att framkalla. Appen läser nu `whisperSokvag` och `whisperReserv` via inställningarna, så att de i provläge ligger under `--rot`; tidigare lästes de alltid ur appens vanliga inställningar.
- **`kedjeprov.sh fel`** prövar, utöver de två fallen i 14.4, `whisperSaknas`, disken vid start och disken under inspelning. **`kedjeprov.sh spelare-dodad`** är spelaren som dödas under inspelning. `modell-saknas` är ett annat namn på det befintliga fallet `modell`.
- **Varningsrutan för andra startfel** (mappen eller filen kunde inte skapas) visas inte; inget fel i avsnitt 11 beskriver det, och orsaken står i loggen.
- *Utfall, spelaren dödas (2.4):* strömmen stoppas inte; tystnadsvakten slår till efter 20 sekunder. När en app försvinner utan att avslutas på vanligt sätt märker ScreenCaptureKit det alltså inte. Fallet `fel` går igenom med alla fem delarna.
- *Ägarens prov, väntar:* de tre proven med varningsrutorna i steg 15.

### Steg 17 (2026-12-19)

- **`installera.sh`** följer tabellen i 10.6. En punkt som bara kontrollerar (1, 2) skriver `finns` när kontrollen går igenom. I punkt 7 betyder `finns` att ingen kod hämtas (egna ändringar eller annan gren än `main`). `--torrkorning` skriver alltid tio rader och avslutar med 0, också om punkt 2 eller 4 skulle ha stannat.
- **`bygg.sh --forsiktigt`** är byggt redan här (10.9 punkt 4–6), eftersom punkt 9 anropar det: kontrollen av `upptagen` strax före bytet och bytet via `TScribe.app.ny`. Utan flaggan gör `bygg.sh` som förut. Spelarappen byts först efter kontrollen, så att ingenting i `/Applications` rörs när appen är upptagen.
- **Stämplarna** skrivs med PlistBuddy på den byggda appens Info.plist, före signeringen. `TScribeEgnaAndringar` är ett sant/falskt-värde.
- **`Appversion`** läser stämplarna och ger `version från 12 dec 2026 (a1b2c3d)`; saknas de står `okänd version`. Statusrad 6 visar versionen och, när kodmappen hade egna ändringar, tillägget i 9.4. Kontrollen mot kodförrådet kommer i steg 18.
- **Filen `upptagen`** skrivs och tas bort på samma ställe som Macen hålls vaken: när en inspelning startar, när kön ändras och när en inspelning slutar. Den tas också bort vid avslut. En fil med ett process-id som inte lever räknas som ledig, både i `Upptagenmarkering` och i skripten. I provläge ligger den under `--rot`.
- **`AppversionTest`** prövar i det här steget bara stämplarna och texten; kontrollen i 10.8 kommer i steg 18.
- **`kedjeprov.sh installera-igen`** kör det riktiga skriptet två gånger på den här datorn och sedan en tredje gång under en inspelning, med `TSCRIBE_UPPTAGEN` pekande på provlägets fil. Det ingår i den vanliga listan.
- *Ägarens prov, väntar:* läsa README som vid den andra datorn, och se versionen i inställningsfönstret.

### Steg 18 (2026-12-19)

- **Steg 15–18 är incheckade i en och samma incheckning.** Kedjeprovet för steg 15 kördes medan koden för steg 17 och 18 redan låg i samma filer (`Apptillstand.swift`, `kedjeprov.sh`), och fallet `ombyggd` byggde då in den; stegen gick inte att skilja åt i efterhand. Alla prov för steg 15–18 kördes på den gemensamma koden innan den checkades in.
- **`Underhall`** är en egen klass i appen, som menyn och inställningsfönstret läser. Den äger kontrollen av appens version, uppdateringen från menyn och texterna till statusrad 6; whisper läggs till i steg 19.
- **Tidpunkten för ett misslyckat försök** sparas i den extra inställningen `appKontrollMisslyckadSenast`, så att statusraden kan säga `Senaste försöket misslyckades …` också efter en omstart. Tider sparas som ISO 8601-text.
- **`Korning`** i kärnan kör ett program med tidsgräns, utan inmatning och med miljön i 6.7 (`PATH`, `GIT_TERMINAL_PROMPT=0`, `HOMEBREW_NO_ENV_HINTS=1`). Både kontrollen mot kodförrådet och anropen till Homebrew går genom den.
- **Felkoderna i provläge** när appens uppdatering inte blev av: `uppdateringUppskjuten` (avslutskod 3) och `appUppdateringMisslyckades` (övriga). Uppdateringen vald under arbete ger `upptagen`.
- **Notisen `TScribe är uppdaterad`** skickas också i provläge (den loggas då bara), eftersom `senastKordCommit` läses ur provlägets inställningar.
- **`pkill` och `pgrep` med `-a`** i `bygg.sh`. Utan flaggan hoppar de på macOS över sina egna förfäder, och när skriptet startas från appen är appen en förfader: den avslutades aldrig, bytet gjordes ändå, och `open` aktiverade bara den gamla processen. Hittat av `sjalvuppdatering`, steg 6.
- **`kedjeprov.sh sjalvuppdatering`** följer 14.3. Klonen får bara det som är incheckat, så provet kräver att arbetet är incheckat; det körs därför efter den lokala incheckningen och före push.

### Steg 19 (2026-12-19)

- **Formelnamnet `whisper.cpp`** används i alla anrop till Homebrew, och `Brew` godtar båda namnen i svaret. Texterna till användaren (`brew install whisper-cpp`, `brew reinstall whisper-cpp`) står kvar ordagrant, eftersom det gamla namnet fungerar som alias.
- **`Error:` på stderr** räknas som en misslyckad kontroll (6.7, utfall i steg 19).
- **`--max-context` är med bland flaggorna** som kontrollen kräver, eftersom appen använder `-mc` sedan steg 14.
- **Den riktiga körningen får veta om `--carry-initial-prompt` ska med.** Saknas flaggan i hjälptexten görs körningen utan den, och jobben körs sedan utan den så länge `whisperKontrollUtfall` är `godkandUtanCarry` (gäller inte reservversionen).
- **En tidigare reserv som fortfarande fungerar används vidare**, när varken den nya eller den nyss gamla versionen klarar kontrollen; annars töms `whisperReserv` vid underkänt, så att en trasig reserv inte väljs före den installerade.
- **Statusrad 5 utan någon kontroll ännu** lyder `whisper 1.9.6 – inte kontrollerad ännu.`; 9.4 har ingen text för det läget.
- **Jämförelsen mot `whisperVerifieradVersion` vid start** görs 15 sekunder efter start, med kontrollen mot Homebrew, och i provläge bara med `--kontroller`, som de dagliga kontrollerna. Första gången på en dator är `whisperVerifieradVersion` tom, så kontrollen körs då en gång.
- **Knappen `Sök efter uppdateringar nu`** kontrollerar både appen och whisper. Statusrad 5 har knappen `Uppdatera` när en nyare version finns och `Kontrollera igen` efter underkänt.
- **Varningsrutan `whisper fungerar inte efter uppdateringen.`** visas när utfallet blir underkänt efter att inte ha varit det, inte vid varje start; menyraden står kvar så länge.
- **Felkoderna i provläge:** `whisperUppdateringMisslyckades` när `brew upgrade` inte blev av, och `upptagen` när uppdateringen valdes under arbete.
- **Kedjeprovens låtsade whisper** är ett skal runt det riktiga `whisper-cli`, så att `hel` går att köra med reserven; (c), (d) och följande får ett eget låtsat prefix. I (f) jämförs texten med facits början, eftersom inspelningen är kort (som i `dodad`).
- *Ägarens prov, väntar:* prov 1–3, och prov 4 när Homebrew har en nyare version.
