# Sicurezza

Controlli: `scripts/security.py` (sorgenti, sito, storia del repository) e `Tests/SecurityTests.swift`
(ingressi ostili, manifest privacy, Info.plist). Non è un test di penetrazione.

## Superficie

- L'app non apre connessioni di rete e non ha librerie di terze parti.
- L'unico file che arriva da fuori è la LUT `.cube`, scelta dall'utente.
- Nessuno schema URL e nessuna cartella condivisa con altre app. Il Rullino si scrive, non si legge.

## Trovato e corretto il 30/12/2026

| Problema | Effetto | Correzione |
|---|---|---|
| `LUT_3D_SIZE` enorme | l'app si chiudeva | dimensione ammessa da 2 a 128 |
| Valori `nan` o infiniti accettati | immagine inutilizzabile | LUT rifiutata |
| File LUT senza limite di dimensione | memoria esaurita | massimo 100 MB |
| `systemUptime` non dichiarato nel manifest privacy | avviso di Apple al caricamento | dichiarato (35F9.1) |
| Registro eventi senza limite | spazio occupato | ricomincia oltre 5 MB |

## Noto

- Le versioni 1.0 e 1.1 hanno ancora i problemi delle LUT e del registro (non usano `systemUptime`).
- Il registro eventi e le riprese non ancora salvate stanno in Documents, quindi entrano nel backup.
