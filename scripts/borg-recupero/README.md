# Recuperare i backup esterni dopo una cancellazione malevola

Vale per un repository Borg 1.x su BorgBase usato con una chiave **append-only**. Provato il 07/12/2026 su un repository separato con dati finti: 2 archivi cancellati + `compact`, recuperati con hash identici.

**Prima regola: NON compattare.** Niente "Compact repository" dal pannello, niente comandi Borg di scrittura con una chiave Full access: renderebbero definitiva la cancellazione.

1. Da una macchina PULITA (KrasDebi, non il server): creare una chiave SSH nuova.
2. Pannello BorgBase (2FA): aggiungere la chiave, assegnarla al repository in **Full access**; togliere la chiave del server compromesso.
3. Edit repository → Advanced → **Enable SFTP access**. Con SFTP acceso la chiave append-only viene rifiutata, anche da Borg (osservato).
4. Scaricare la copia grezza (serve spazio pari al repository): `sftp -i CHIAVE ID@ID.repo.borgbase.com`, poi `get -Rp repo copia/`.
5. Leggere `copia/repo/transactions` (orari in UTC) e scegliere l'ultima transazione PRIMA dell'attacco.
6. `bash recupero.sh copia/repo ripristino NUMERO`: lavora su una seconda copia, la prima resta come prova.
7. Con `BORG_REPO` = percorso assoluto di `ripristino`: `borg list`, `borg check --verify-data`, `borg extract`.
8. Spegnere SFTP e togliere la chiave di recupero.

Limiti: si torna solo a stati successivi al passaggio ad append-only; non protegge dalla lettura (chi è root ha la passphrase); lo spazio esterno cresce finché non si compatta, da fare solo dopo aver controllato gli archivi.
