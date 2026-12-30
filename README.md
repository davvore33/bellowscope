# Bellowscope

Una fotocamera per iOS pensata per chi scatta sul serio: controlli manuali completi, LUT da color grading professionale, e gli strumenti da set (istogramma, zebra, livella) che l'app Fotocamere di sistema non offre.

> Nota sul nome: l'app si chiama **Bellowscope** sull'App Store. Il progetto Xcode, il bundle ID (`local.rangefinder.Rangefinder`) e questo repository si chiamano ancora "Rangefinder" — il nome interno scelto all'inizio del progetto, prima che "Rangefinder" risultasse già in uso da altre app sull'App Store. Cambiarlo ora romperebbe l'identità dell'app già inviata in revisione ad Apple (bundle ID fisso, e l'URL della privacy policy/supporto ospitato su questo stesso repo), quindi resta così deliberatamente.

## Funzionalità

**Foto e video**
- Fotocamera posteriore e anteriore, con cambio al volo.
- Zoom continuo e interpolato da 0.5× a 10× (dietro) / 2× (davanti), senza salti di inquadratura nemmeno quando attraversa il cambio di obiettivo fisico.
- Formati foto: JPEG, HEIF, RAW.
- Video: risoluzione e fps selezionabili, fino al 4K.
- Flash (auto/on/off), HDR, Live Photo, timer (3s/10s), griglia dei terzi.
- Modi di esposizione P, S (ISO automatici) e M, compensazione EV e blocco AE.
- Misurazione su tutta la scena o in una zona, tocco per mettere a fuoco.
- Posizione GPS in foto e video, solo se la attivi.
- QuickTake: tieni premuto lo scatto in modalità Foto per registrare un video al volo.
- Feedback di scatto immediato (flash a schermo + vibrazione).

**LUT da color grading**
- Importazione di LUT 3D in formato `.cube` (lo stesso standard usato da DaVinci Resolve).
- Libreria organizzata in cartelle, navigabile dal selettore.
- Anteprima live sul mirino e LUT incorporata direttamente nelle foto salvate (i video restano a colori nativi).

**Strumenti da set**
- Istogramma in tempo reale, sui tre canali colore.
- Zebra pattern per individuare le zone di luce bruciata (sperimentale).
- Livella digitale per l'orizzonte.

**Accessorio esterno (opzionale)**
Supporto opzionale per un accessorio Bluetooth esterno compatibile: un dial per lo zoom (via GameController, richiede AssistiveTouch attivo) e un pulsante di scatto fisico che non tocca il volume di sistema (richiede iOS 17.2+). Nessun accessorio è necessario per usare l'app: sono entrambi controlli aggiuntivi rispetto a quelli a schermo.

## Stato

Prototipo funzionante, già compilato e testato su iPhone reale. Nato come costola di un progetto di ricerca precedente, ora sviluppato come app a sé stante.

## Test e copertura

```sh
scripts/coverage.py
```

Esegue i test e fallisce se la copertura cala rispetto a `design/coverage-baseline.json` o se la matrice in [design/features.md](design/features.md) cita test che non esistono. Dopo aver aggiunto codice e test, `--update` alza la soglia.
