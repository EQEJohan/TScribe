# TScribe – design

TScribe är en liten Mac-app i menyraden. Den spelar in ljudet från webbläsaren medan du lyssnar på en sändning och transkriberar hela inspelningen lokalt med KB-Whisper när du stoppar. Det här dokumentet beskriver hur appen ska byggas, steg för steg. Läsaren är en lokal Claude Code-session på ägarens Mac, som skriver all kod och kör de automatiska testerna där. Ingen kod finns ännu.

## Så läser du dokumentet

Dokumentet skrevs i en molnsession utan macOS. Påståenden om API:er, flaggor och filnamn har kontrollerats mot källor där det gick:

- **whisper.cpp**: `examples/cli/cli.cpp`, `src/whisper.cpp`, `models/download-ggml-model.sh` och `README.md` på grenen `master` i `ggml-org/whisper.cpp`, lästa 2026-12-14.
- **Apples dokumentation**: sidorna för de API:er som nämns, lästa samma dag. Lägsta macOS-version står inom parentes efter API-namnet när den är hämtad därifrån.

Allt annat är märkt **(att verifiera på Macen)**. Det gäller bland annat allt om Hugging Face och Homebrew, som inte gick att nå, och allt om hur macOS faktiskt beter sig. Varje sådan punkt har ett byggsteg (avsnitt 15) där den prövas. Om en punkt visar sig vara fel: följ reservvägen som står intill, och rätta dokumentet.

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
| `--prompt` | Inledande text till modellen | Bär bolagets ordlista (6.4). Utelämnas när inget bolag är valt eller ordlistan är tom. |
| `--carry-initial-prompt` | Skicka med prompten till varje 30-sekundersfönster | Utan flaggan påverkar ordlistan bara den första halvminuten. Utelämnas tillsammans med `--prompt`. |

Flaggorna är kontrollerade mot `cli.cpp` på `master`. Homebrews version kan vara äldre: **att verifiera på Macen** med `whisper-cli --help` att `--carry-initial-prompt` finns. Saknas den: uppdatera med `brew upgrade whisper-cpp`. Finns den ändå inte utelämnas flaggan och ordlistan verkar då bara i början.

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
- **I appen:** högst 600 tecken per ordlista. Fältet visar en räknare och tar inte emot fler tecken. Omräkningen från tecken till token (ungefär tre tecken per token för svenska namn) är en uppskattning, **att verifiera på Macen** genom att köra med fullt fält och se om varningen kommer. Justera gränsen efter det.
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

**Menyn** byggs av tre delar uppifrån och ner: inspelningsdelen, ködelen (bara när kön inte är tom) och den fasta delen.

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

- **En notis per transkript.** Varje notis har mappens sökväg som identitet, så att en ny notis inte ersätter en äldre när flera transkript blir klara efter varandra.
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

### 9.3 Inställningar

| Nyckel | Typ | Standard | Sätts i |
|---|---|---|---|
| `fangstPaketID` | sträng | `com.apple.Safari` | Inställningsfönstret |
| `sprak` | `sv` eller `en` | `sv` | Menyn |
| `senasteTranskript` | sökväg | saknas | Appen själv |
| `whisperSokvag` | sökväg | saknas | `defaults write se.eqe.tscribe whisperSokvag <sökväg>` |

### 9.4 Inställningsfönstret

Ett SwiftUI-fönster (`Settings`-scen) som öppnas från menyn med `SettingsLink`. Fönstret kan hamna bakom andra fönster i en app utan Dock-ikon; anropa `NSApp.activate` när det öppnas **(att verifiera på Macen)**.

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

Ordlistorna går alltså att ändra på två ställen: i stoppdialogen, där det oftast sker, och här, där det också går att ta bort ett bolag. Ett bolag byter inte namn; ta bort det och lägg till ett nytt.

## 10. Signering och behörighet

### 10.1 Varför frågan annars kommer tillbaka

macOS knyter en behörighet till appens paket-id och dess **signeringskrav** (designated requirement). En app som signeras utan certifikat (ad hoc) får ett krav som bygger på kodens kontrollsumma. Varje ombyggnad ger då en ny kontrollsumma, och systemet ser en ny app och frågar igen. En app som signeras med ett certifikat får ett krav som lyder ungefär `identifier "se.eqe.tscribe" and certificate leaf = H"…"`. Det är detsamma vid varje bygge, så länge paket-id och certifikat är desamma **(att verifiera på Macen i byggsteg 2 och 3)**.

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
- Certifikatet gäller i tio år. Om det skapas om kommer behörighetsfrågan en gång till.
- Den privata nyckeln finns bara i nyckelringen och ska inte checkas in.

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

Appen körs alltid från `/Applications/TScribe.app`. Den får inte startas med `swift run` eller direkt ur Xcode: då körs den nakna programfilen utan paket, och behörigheter och notiser hamnar på fel identitet eller fungerar inte.

### 10.4 Xcode eller bara kommandoradsverktygen

Upplägget fungerar med båda. Skillnaderna:

| | Bara kommandoradsverktygen | Full Xcode |
|---|---|---|
| Bygga, signera, köra | Ja, med `skript/bygg.sh` | Ja, med samma skript |
| Redigera och felsöka | Valfri redigerare; felsökning med loggfilen och `log stream` | `Package.swift` kan öppnas i Xcode för redigering och kodkomplettering. Bygget för körning görs ändå med skriptet. |
| Tester på nivå 1 (`swift test`) | Osäkert **(att verifiera på Macen)**. Byggsteg 0 prövar det; reservvägarna står i 14.2. | Ja |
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
| Macen somnar ändå (locket stängs) | Går inte att upptäcka säkert | Strömmen fortsätter eller avbryts när Macen vaknar **(att verifiera på Macen)**. Avbryts den gäller raden om att webbläsaren avslutas, med texten `Inspelningen avbröts. Ljudet fram till dess är sparat.` | |

## 12. Kodens uppdelning

```
Package.swift
Resurser/Info.plist
Resurser/Spelare-Info.plist
skript/bygg.sh
skript/skapa-certifikat.sh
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
  TScribeSkrivprov/             ← hjälpprogram för testet av kraschtålighet (14.2)
  TScribeSpelare/               ← liten spelarapp för kedjeprovet (14.3)
Tests/TScribeKarnaTests/
```

Inspelning och transkribering är skilda objekt som inte känner till varandra; `Apptillstand` kopplar ihop dem och äger kön (7.2). Bygg dem så från början, även om kön och den samtidiga inspelningen slås på först i steg 14. Allt som går att pröva utan fångst ligger i `TScribeKarna`, så att testerna på nivå 1 når det.

## 13. Ingår inte, och kända begränsningar

Ingår inte i första versionen:

- Text live under sändningen.
- Uppdelning på talare.
- Putsning med språkmodell, eller jämförelse av siffror mot rapporten.
- Uppladdning till sajten.
- Att dra en befintlig ljudfil till ikonen.
- Notarisering och installationspaket.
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
- Jämförelsen görs av `Textjamforelse`: gemener, skiljetecken bort, blanktecken hopslagna, därefter andelen felaktiga ord (insatta, strukna och utbytta ord delat med antalet ord i facit). Testet godkänns vid högst 0,15. Gränsen är en uppskattning för syntetiskt tal, **att verifiera på Macen**; anteckna det uppmätta värdet och sätt gränsen strax över.

### 14.2 Nivå 1 – utan fångst

Körs med `swift test`. Testerna skrivs med Swift Testing (`import Testing`). Byggsteg 0 prövar om `swift test` fungerar på Macen:

- **Full Xcode:** fungerar.
- **Bara kommandoradsverktygen:** osäkert, **att verifiera på Macen**. Fungerar det inte finns två vägar. Antingen installerar ägaren Xcode (gratis i App Store, över 10 GB). Eller så flyttas kontrollerna till ett körbart mål `tscribe-prov` som kör dem i tur och ordning och ger avslutskod 0 eller 1; `swift run tscribe-prov` ersätter då `swift test` i alla steg.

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

- `TranskriberingTest` hoppas över, och säger det tydligt, om `whisper-cli` eller modellfilen saknas. Före byggsteg 8 är det väntat.
- Hela nivå 1 tar under en minut utan `TranskriberingTest` och ett par minuter med (modellen ska läsas in).

### 14.3 Nivå 2 – hela kedjan, styrd av ett skript

`skript/kedjeprov.sh` kör den riktiga, signerade appen i `/Applications` genom hela kedjan utan att någon klickar. En spelarprocess spelar ett känt klipp, appen spelar in den processen i stället för Safari, stoppas eller dödas, och texten jämförs med facit.

**Förutsättningar, gjorda en gång för hand:** ägaren har godkänt inspelningsbehörigheten för TScribe (byggsteg 3), och den svenska modellen är hämtad (byggsteg 7).

**Spelaren.** `TScribeSpelare.app` är en egen liten app (paket-id `se.eqe.tscribe.spelare`) som öppnar ett litet fönster, spelar ljudfilen den får som startargument med `AVAudioPlayer` och avslutar sig när filen är slut. `bygg.sh` bygger och signerar den intill huvudappen. En egen app används i stället för `afplay`, eftersom ScreenCaptureKit väljer bland appar med paket-id, och ett kommandoradsprogram väntas inte finnas med i listan **(att verifiera på Macen)**. Med processtappar (extrasteg A) duger `afplay`.

**Styrning utan klick: provläge med URL-kommandon.** Appen startas med ett startargument som slår på provläget, och tar därefter emot kommandon som URL:er.

```
open -n /Applications/TScribe.app --args --provlage --rot <tillfällig mapp>
open "tscribe://spela-in?paket=se.eqe.tscribe.spelare"
open "tscribe://stoppa?namn=Kedjeprov&bolag=Provbolaget&ordlista=…&sprak=sv"
open "tscribe://transkribera-avbruten?namn=Kedjeprov"
open "tscribe://hamta-modell?sprak=sv"
open "tscribe://avbryt"            # avbryter det jobb som körs; avbryt?alla=1 tömmer också kön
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
- Efter varje övergång skrivs `tillstand.json`, som skriptet läser tills väntat läge nås eller tiden går ut:

```json
{
  "tillstand": "redo | spelarIn | arbetar | spelarInOchArbetar | fel",
  "mapp": "<den pågående inspelningens mapp, eller null>",
  "ko": [ { "mapp": "<sökväg>", "steg": "vantar | hamtarModell | forbereder | transkriberar" } ],
  "klara": [ "<sökväg till transkript.txt>" ],
  "fel": "<kod eller null>",
  "senastKlar": "<sökväg till transkript.txt eller null>"
}
```

`redo` betyder att ingen inspelning pågår och att kön är tom. Fälten `ko` och `klara` läggs till i steg 14; före det är kön högst ett jobb lång.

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

Skriptet skriver en rad per fall (`GODKÄNT` eller `UNDERKÄNT` och varför) och ger avslutskod 0 bara om alla gick igenom. Hela provet tar några minuter.

Provläget prövar inte det som bara finns i gränssnittet: menyn, dialogen, varningsrutorna, notisernas klick och själva behörighetsfrågan.

### 14.4 Nivå 3 – det som förblir manuellt

- **En riktig sändning på 30 minuter bakom inloggning i Safari.** Den prövar det inget skript når: Safaris hjälpprocesser, en riktig ström, 30 minuters uthållighet, och att du inte behöver terminalen.
- **Tiden på M1 Pro.** Läses ur `tscribe.log` efter samma körning.
- Systemets behörighetsfråga första gången, och frågan om notiser.
- Att mikrofonen inte kommer med (prata under en inspelning).
- Menyns utseende, den röda pricken, dialogens fält och texter, varningsrutornas texter, klick på en notis.
- Hur ett stängt lock och en tystad flik beter sig.

### 14.5 GitHub Actions

Kontinuerlig integration är valfri och stegen vilar inte på den. Enligt uppgift från ägarens huvudsession: GitHubs egna macOS-maskiner kan bygga och köra nivå 1, men kan inte ge inspelningsbehörigheten, så nivå 2 går inte där; en macOS-minut kostar tio gånger en Linux-minut; och kontots Actions är för närvarande stoppade av ett betalningsfel. `TranskriberingTest` skulle dessutom hoppas över där, eftersom modellen på 3 GB saknas. Ingen arbetsflödesfil ingår i första versionen.

## 15. Byggsteg

**Vem som bygger.** En lokal Claude Code-session på ägarens Mac skriver all kod och kör de automatiska testerna, steg för steg efter det här dokumentet. Ingen molnsession bygger. Sessionen kan bygga och köra, men den måste **be ägaren** om det enda klick som ger inspelningsbehörigheten och om allt som kräver lösenord. Varje steg har därför en rad ”Ägaren behövs för”. Samla sådant till stegets början, så att ägaren inte behöver sitta med.

**Så är ett steg uppbyggt.**

- *Bygg* – vad som läggs till.
- *Automatiskt test* – vad sessionen kör själv. Steget är inte klart förrän det går igenom, tillsammans med alla tidigare stegs tester.
- *Manuellt prov* – det ägaren ser efter, när något sådant finns. Hålls kort.
- *Ägaren behövs för* – klick, lösenord och annat som sessionen inte kan göra.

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

Bygg: alla rader i avsnitt 11 som inte redan finns.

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
