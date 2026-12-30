# Nuova registrazione video (2.0)

## Perché

`AVCaptureMovieFileOutput` scrive il filmato da sé: non permette di scegliere i canali del microfono, di imprimere la LUT, né di vedere i campioni per spettro e livelli. La 2.0 lo sostituisce con `AVCaptureVideoDataOutput` + `AVCaptureAudioDataOutput` che alimentano un `AVAssetWriter`.

Il rischio principale è perdere qualità o funzioni che oggi arrivano gratis (10 bit, HDR, Apple Log, ProRes, sincronismo audio). Per questo si parte da una prova di fattibilità e il vecchio percorso si toglie solo alla fine.

## Struttura

| Pezzo | Compito |
|---|---|
| `RecordingPipeline` | possiede le due uscite dati dedicate alla registrazione e la loro coda; riceve i campioni |
| `MovieWriter` | stato (fermo, in avvio, in registrazione, in pausa, in chiusura), `AVAssetWriter`, tempi, file |
| `AudioSelector` | dai campioni PCM sceglie i canali, calcola i livelli |
| `VideoBurner` | facoltativo: applica la LUT al fotogramma prima di scriverlo |
| `CameraController` | resta il proprietario della sessione; chiede a `MovieWriter` di partire e fermarsi |

Le uscite di anteprima LUT e di istogramma/zebra restano come sono. La registrazione ha una terza uscita video propria: formato nativo (a 10 bit quando serve), nessuna rotazione dei pixel.

## Scelte

- **Avvio:** il microfono si collega come oggi solo alla registrazione. La sessione di scrittura parte quando sono arrivati sia video sia audio (con un tempo massimo, se l'audio non arriva), così il filmato non inizia muto.
- **Impostazioni:** `recommendedVideoSettings(forVideoCodecType:assetWriterOutputFileType:)` e `recommendedAudioSettingsForAssetWriter`, modificate solo dove serve (PCM, numero di canali).
- **Orientamento:** `transform` sull'ingresso del writer, fissata all'avvio da `captureAngle`. Specchiatura della fotocamera frontale da allineare al comportamento attuale.
- **Pausa:** si scartano i campioni e si sottrae la durata della pausa dai tempi successivi, sia video sia audio.
- **Sicurezza del file:** `movieFragmentInterval` di pochi secondi, così un arresto improvviso non butta via tutta la ripresa. Chiusura dentro un'attività in background se l'app viene sospesa o interrotta.
- **Geotag:** stessi metadati di oggi, su `AVAssetWriter.metadata`.
- **Stato:** tutti i controlli che oggi usano `movieOutput.isRecording` passano allo stato di `MovieWriter`.
- **Fotogrammi persi:** contati e registrati in `EventLog`, per misurare invece di indovinare.

## Funzioni che si appoggiano qui

- **LUT nel video:** `CIContext` su Metal verso un pool di pixel buffer. Prima solo SDR a 8 bit; 10 bit, HDR e Log restano senza LUT finché non è provato. La correzione sRGB della LUT (già nella 1.1) deve valere anche qui.
- **Canali e livelli:** `AudioSelector` lavora su N canali fin dall'inizio. Spettro con `vDSP`.
- **Monitor audio:** le uscite audio attive anche senza writer.
- **Spazio libero:** `volumeAvailableCapacityForImportantUsage`, minuti stimati dal bitrate. Richiede di aggiungere a `PrivacyInfo.xcprivacy` la categoria `DiskSpace` (motivi 85F4.1 e E174.1), altrimenti Apple respinge il caricamento.
- **Stabilizzazione:** `preferredVideoStabilizationMode` sulla connessione video; aggiunge ritardo, da valutare sull'anteprima.

## Da verificare sul telefono (fase 0)

1. 4K a 30 e 60 fps con tre uscite video attive: fotogrammi persi e temperatura.
2. HDR a 10 bit: il file resta HDR come quello attuale (compresi i metadati Dolby Vision)?
3. Sincronismo audio/video su una ripresa di almeno 10 minuti.
4. Stereo e riduzione del vento (iOS 18) con `AVCaptureAudioDataOutput`.
5. Quanti canali arrivano da un'interfaccia USB con la sola sessione di cattura. Se sono al massimo due, per l'USB servirà una sorgente basata su `AVAudioEngine`: `AudioSelector` non deve dipendere da dove arrivano i campioni.
6. PCM in contenitore `.mov`.

Apple Log e ProRes richiedono un iPhone Pro, che al momento non c'è: restano non provati. Finché non lo sono, per quei due formati si può tenere il percorso attuale.

## Fasi

Ognuna finisce con una build da provare.

| Fase | Contenuto | Si considera finita quando |
|---|---|---|
| 0 | Prova: registrazione col writer dietro un interruttore sperimentale | i punti 1–3 hanno una risposta |
| 1 | Parità con oggi: codec, HDR, orientamento, torcia, geotag, QuickTake, interruzioni | un filmato nuovo è indistinguibile da uno vecchio; si toglie `AVCaptureMovieFileOutput` |
| 2 | Pausa, spazio libero, stabilizzazione, otturatore a 180° | |
| 3 | Canali, livelli, monitor audio, qualità | |
| 4 | LUT nel video | regge in 4K o viene limitata a 1080p |
| 5 | Spettro, guide di formato, blocco obiettivo | |

La parte che si può testare senza telefono (stati del writer, calcolo dei tempi in pausa, scelta dei canali, stima dei minuti) va in XCTest.
