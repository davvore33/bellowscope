# Roadmap

Obiettivo: pubblicazione pubblica sull'App Store, app gratuita, interfaccia in italiano + inglese.

## ✅ Nome pubblico: risolto — "Bellowscope"

"Rangefinder" era già usato da più app sull'App Store (es. "Rangefinder" di Stefano Caschi — misurazione distanze, id369171302; "Rangefinder Camera Rangefinder", id1497926874), quindi in Fase 3 è stato scelto un primo nome pubblico alternativo, "Viewbench". Apple ha poi respinto anche quello in fase di submission (conflitto sulla localizzazione inglese, non visibile da una ricerca normale sullo Store), e il nome pubblico è stato cambiato una seconda volta in **"Bellowscope"** — quello con cui l'app è stata effettivamente sottomessa per la revisione il 2026-12-29.

Il nome del progetto/codice resta "Rangefinder" internamente (bundle ID `local.rangefinder.Rangefinder`, repo GitHub, titolo del progetto Xcode): cambiarlo comporterebbe rifare la registrazione dell'app su App Store Connect e spostare l'URL della privacy policy/supporto (ospitato su questo stesso repo), quindi è stato lasciato così deliberatamente. Il nome pubblico/App Store resta invece "Bellowscope" ovunque (scheda Store, nome visualizzato sulla Home, documentazione, pagine privacy/supporto).

## Fase 0 — Fatto

Prototipo funzionante: foto/video con fotocamera posteriore e anteriore, zoom continuo 0.5×-10× (dietro) / 2× (davanti), formati JPEG/HEIF/RAW, video fino a 4K, flash/HDR/Live Photo/timer/griglia, tocco per fuoco/esposizione, QuickTake, LUT `.cube` con anteprima live e incorporazione nelle foto, istogramma RGB, zebra, livella, supporto opzionale per accessorio Bluetooth esterno (dial zoom + scatto fisico). Compilato e testato su iPhone reale e su simulatore. Repo privato su GitHub, un solo commit iniziale.

## Fase 1 — Fondamenta tecniche

- Pulizia del warning noto (`Timer.scheduledTimer` non-Sendable)
- Test automatici dove ha senso (parser LUT, matematica dello zoom — non la pipeline camera, che richiede hardware)
- Verifica che le impostazioni (LUT scelta, formato foto/video) sopravvivano al riavvio dell'app
- Messaggi chiari quando l'utente nega i permessi fotocamera/microfono/foto, invece del solo errore generico
- Accessibilità di base (etichette VoiceOver sui controlli principali) — richiesta anche in review Apple

## Fase 2 — Localizzazione IT + EN

- Migrazione a String Catalog (`.xcstrings`) di Xcode
- Estrazione di tutte le stringhe ora hardcoded in italiano ("FOTO", "VIDEO", "Errore fotocamera", overlay)
- Traduzione in inglese, incluse le usage-description di Info.plist (fotocamera/microfono/foto)

## Fase 3 — Identità e conformità Store

- Nome pubblico definitivo (vedi sopra) + icona definitiva (quella attuale è un placeholder generato in sessione)
- Privacy manifest (`PrivacyInfo.xcprivacy`, obbligatorio da Apple)
- Privacy policy pubblicata (obbligatoria per un'app che accede a fotocamera/microfono/foto)
- Screenshot nelle dimensioni richieste, descrizione, parole chiave, URL di supporto
- Export compliance (dichiarazione standard, l'app usa solo la crittografia di sistema iOS)

## Fase 4 — Rifinitura UX

- Onboarding leggero al primo avvio (spiega import LUT e l'accessorio Bluetooth opzionale)
- Verifica termica/batteria con registrazione 4K prolungata + LUT live
- Eventuale crash reporting minimale (da bilanciare con la privacy label, visto che l'app è gratuita senza tracking)

## Fase 5 — Beta e lancio

- TestFlight interno (tu), poi esterno (qualche fotografo) per feedback pre-pubblicazione
- Correzioni dai feedback
- Submission su App Store Connect → review Apple → pubblicazione

## Backlog post-v1 (non blocca il lancio)

Ritratto, Panorama, Notte, raffica, supporto iPad, widget, telecomando da Apple Watch.

## Versione 2.0

**Stato al 2026-12-30:** audio e video sono implementati (build 12), da provare sul telefono. Il nuovo registratore è dietro un interruttore in Sperimentale; quello di sistema si toglie dopo la prova. Matrice delle funzioni in [design/features.md](design/features.md).

La 1.1 non viene pubblicata: il suo contenuto (completo e provato sull'iPhone, build 11) esce nella 2.0 insieme all'audio, per completare l'app anche per il video.

### Già fatto

- Misurazione Ampia/Zona, blocco AE, compensazione EV
- Modi di esposizione P, S (ISO automatici) e M
- Posizione GPS in foto e video (opzionale, spenta di default)
- Riordino dell'interfaccia: menu rapido Q, fuoco/esposizione/WB sopra lo scatto, ghiera fuoco solo in MF
- ProRAW sui dispositivi che lo supportano
- Zebra spostata tra le funzioni sperimentali
- Profili C1-C3, separati per Foto e Video, e ripartenza pulita a ogni avvio
- Microfono collegato solo durante la registrazione

## Problemi noti nella 1.0

- Il microfono viene collegato già all'avvio: aprendo l'app la musica di altre app si ferma, e se la si fa ripartire l'anteprima resta congelata (per sbloccarla va chiusa e riaperta l'app). Ricavato dal codice e segnalato sull'iPhone il 2026-12-30; corretto nella 2.0 (in Video il microfono si collega solo durante la registrazione).
- Le LUT vengono applicate su valori lineari invece che sRGB, quindi i colori non sono quelli attesi. Ricavato dal codice, non confrontato sul telefono; corretto nella 2.0.

### Da fare: audio

- Interruttore "Monitor audio" in Video, spento di default e salvabile in C1-C3: collega il microfono già in anteprima. Con un avviso visibile: "col monitor acceso la musica si ferma"
- Livelli (VU) con picco, una barra per canale
- Spettro delle frequenze (verificare sul telefono che conviva con la registrazione)
- Selettore dei canali del microfono: quali canali registrare, con i livelli di ciascuno; va disegnato per N canali, perché in seguito arriveranno i microfoni e le interfacce USB
- Mono/Stereo sul microfono interno (stereo da iOS 18, dove supportato)
- Qualità: AAC standard o alto, e PCM non compresso (da verificare sul dispositivo)
- Riduzione del rumore del vento (iOS 18, con lo stereo)
- Qualità e canali persistiti come i formati, fuori dai profili
- A tendere: supporto ai microfoni USB (e scelta tra frontale, posteriore, in basso, esterno)

### Da fare: video

- Spazio libero e minuti residui
- Stabilizzazione: spenta, standard, cinematica
- Pausa e ripresa in un solo file
- LUT impressa nel video (opzionale), da provare in 4K per prestazioni e calore
- Otturatore a 180° (tempo legato agli fps)
- Guide di formato (2.39, 9:16, 1:1), rimandabili se serve
- Blocco dell'obiettivo in registrazione, rimandabile se serve

## Versione 3.0 — Analisi dei fotogrammi

- Analisi dei fotogrammi riscritta in codice nativo (Metal o C/C++, da decidere)
- Zebra più veloce, poi fuori da "Sperimentale"
- Focus peaking per il fuoco manuale
- Forma d'onda e falsi colori

## Versione successiva

- Rallentatore a 120 e 240 fps
- Passaggio di fuoco programmato tra due punti e zoom a velocità costante
- Registrazione su SSD esterno e uscita pulita su monitor
- Timecode e anteprima anamorfica
- Ripresa frontale e posteriore insieme
- Modalità Cinema con sfocatura (da verificare cosa permette Apple)
- Foto alla risoluzione massima del sensore (48 MP dove disponibile)
- Bracketing di esposizione
- Formati 4:3, 3:2, 16:9, 1:1
- Raffica e intervallometro

Da valutare: la modalità Notte di Apple non è disponibile alle app di terzi, Panorama andrebbe costruito da zero, Ritratto richiede i dati di profondità.
