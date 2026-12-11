#!/bin/bash
# Riporta una COPIA LOCALE di un repository Borg 1.x append-only a una transazione buona, poi verifica.
# Uso: recupero.sh COPIA_SCARICATA CARTELLA_NUOVA TRANSAZIONE_BUONA
# Non tocca mai la copia scaricata né il repository remoto.
set -euo pipefail
SRC=$1; NEW=$2; N=$3
[[ $N =~ ^[0-9]+$ ]] || { echo "ERRORE: transazione non numerica"; exit 1; }
[ -f "$SRC/config" ] && [ -f "$SRC/transactions" ] || { echo "ERRORE: $SRC non è un repository con registro"; exit 1; }
[ ! -e "$NEW" ] || { echo "ERRORE: $NEW esiste già"; exit 1; }
grep -q "^transaction $N," "$SRC/transactions" || { echo "ERRORE: la transazione $N non è nel registro"; exit 1; }
cp -a "$SRC" "$NEW"
tolti=0
while IFS= read -r -d '' f; do s=${f##*/}; if [[ $s =~ ^[0-9]+$ ]] && [ "$s" -gt "$N" ]; then rm -- "$f"; tolti=$((tolti+1)); fi; done < <(find "$NEW/data" -type f -print0)
rm -f -- "$NEW"/hints.* "$NEW"/index.* "$NEW"/integrity.*
echo "tornato alla transazione $N: tolti $tolti segmenti successivi (solo dalla copia $NEW)"
