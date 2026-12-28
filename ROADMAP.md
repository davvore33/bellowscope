# Roadmap

Obiettivo: pubblicazione pubblica sull'App Store, app gratuita, interfaccia in italiano + inglese.

## ⚠️ Nome pubblico da decidere

"Rangefinder" è già usato da più app sull'App Store (es. "Rangefinder" di Stefano Caschi — misurazione distanze, id369171302; "Rangefinder Camera Rangefinder", id1497926874). Apple richiede un nome pubblico univoco sulla scheda Store, quindi non potremo pubblicare con questo nome così com'è. Il nome del progetto/codice può restare "Rangefinder" internamente — serve solo scegliere un nome pubblico diverso prima della Fase 3 (icona definitiva, screenshot, scheda Store). Non blocca le Fasi 1-2.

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

Ritratto, Panorama, Notte, raffica, supporto iPad, widget, telecomando da Apple Watch, ProRAW se il device lo supporta.
