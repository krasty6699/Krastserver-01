#!/bin/bash
# ES: Elimina SOLO el antiguo repositorio Borg sin cifrar (copia en claro de los datos), comprobando que el actual queda intacto; pide escribir ELIMINA.
# EN: Deletes ONLY the old unencrypted Borg repository (a plaintext copy of the data), checking that the current one stays intact; asks to type ELIMINA.
# IT: Elimina SOLO il vecchio repository Borg non cifrato (copia in chiaro dei dati), controllando che quello attuale resti intatto; chiede di scrivere ELIMINA.
# ----------------------------------------------------------------------
# =====================================================================
# elimina-vecchio-repo.sh (25/11/2026) — toglie SOLO borg_critico.NONE.bak dal disco del backup critico
# È il vecchio repository Borg con encryption=none (copia in CHIARO dei dati), fermo al 26/10:
# l'addendum dice "Migrato il 26/10. Vecchio repo `none` in borg_critico.NONE.bak". Il repository
# attuale (borg_critico, repokey) NON viene toccato.
# Uso (sudo -i):
#   bash ~krasty/punto1/dischi/elimina-vecchio-repo.sh            -> DRY-RUN (sola lettura, ro,noload)
#   bash ~krasty/punto1/dischi/elimina-vecchio-repo.sh --apply    -> elimina (chiede di scrivere ELIMINA)
#   sempre con:  2>&1 | tee ~krasty/punto1/dischi/<dry|apply>.log
# =====================================================================
set -uo pipefail
set +H
MODE=dry; [ "${1:-}" = "--apply" ] && MODE=apply
UUID=DISK_UUID_CRITICAL
DEV=/dev/disk/by-uuid/$UUID
MNT=/mnt/backup_critico
VECCHIO=borg_critico.NONE.bak
ATTUALE=borg_critico
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }

say "=== elimina-vecchio-repo.sh  modalità: $MODE ==="
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$HOME" = /root ] || die "usa 'sudo -i' (regola K)"
[ "$(hostname)" = krastserver-01 ] || die "va lanciato su krastserver-01"
exec 9>>/run/krasty-backup.lock
flock -n 9 || die "un backup sta usando i dischi: riprova più tardi"
pgrep -x borg >/dev/null && die "borg in esecuzione"
[ -b "$DEV" ] || die "disco del critico assente (presa spenta?)"
mountpoint -q "$MNT" && die "$MNT è già montato: situazione inattesa"

set -a; source /root/.backup-secrets; set +a   # solo BORG_PASSPHRASE, mai stampata
OLDMODE=$(stat -c %a "$MNT")
smonta(){ mountpoint -q "$MNT" && { umount "$MNT" || umount -l "$MNT"; }; chmod "$OLDMODE" "$MNT"; }
trap smonta EXIT

if [ "$MODE" = dry ]; then
  chmod 755 "$MNT"; mount -o ro,noload "$DEV" "$MNT" || die "mount in sola lettura fallito"
else
  chmod 755 "$MNT"; mount "$MNT" || die "mount fallito"
fi
findmnt -rn -o TARGET,SOURCE,OPTIONS "$MNT" | sed 's/^/   montato: /'
[ -d "$MNT/$ATTUALE" ] || die "manca il repository ATTUALE $ATTUALE: mi fermo senza toccare niente"
[ -d "$MNT/$VECCHIO" ] || die "$VECCHIO non c'è (già tolto?)"
[ "$(realpath "$MNT/$VECCHIO")" = "$MNT/$VECCHIO" ] || die "$VECCHIO è un link: non lo seguo"

say "--- $VECCHIO: struttura (primi 2 livelli) e dimensione"
find "$MNT/$VECCHIO" -maxdepth 2 | sed "s#$MNT/##" | head -20 | sed 's/^/   /'
echo "   dimensione: $(du -sh "$MNT/$VECCHIO" | cut -f1), file: $(find "$MNT/$VECCHIO" -type f | wc -l), ultima modifica: $(date -r "$MNT/$VECCHIO" '+%Y-%m-%d %H:%M')"
CFG=$(find "$MNT/$VECCHIO" -maxdepth 2 -name config -type f | head -1)
if [ -n "$CFG" ]; then
  echo "   config trovato: ${CFG#$MNT/}"
  grep -E '^\[repository\]|^version|^segments_per_dir' "$CFG" | sed 's/^/      /'   # niente chiavi
  RVECCHIO=$(dirname "$CFG")
  echo "   archivi nel vecchio repository (encryption none: nessuna passphrase):"
  BORG_PASSPHRASE= borg list --bypass-lock --short "$RVECCHIO" 2>&1 | sed 's/^/      /' | head -5
  echo "      totale archivi: $(BORG_PASSPHRASE= borg list --bypass-lock --short "$RVECCHIO" 2>/dev/null | wc -l)"
else
  echo "   NESSUN file config: non sembra un repository Borg"
fi
say "--- diagnosi: borg list sul repository ATTUALE, con i messaggi d'errore visibili"
borg list --bypass-lock --short --last 3 "$MNT/$ATTUALE" 2>&1 | sed 's/^/   /' | head -10
df -h "$MNT" | tail -1 | awk '{print "   spazio PRIMA: " $3 " usato, " $4 " libero (" $5 ")"}'

if [ "$MODE" = dry ]; then say "DRY-RUN: nessuna modifica. Per eliminare: --apply"; exit 0; fi

# ---------- ELIMINAZIONE ----------
echo
echo "   Stai per eliminare DEFINITIVAMENTE $MNT/$VECCHIO (il vecchio repository NON cifrato)."
echo "   Il repository attuale $ATTUALE NON viene toccato."
read -rp "   Scrivi ELIMINA per procedere: " RISP
[ "$RISP" = "ELIMINA" ] || die "nessuna modifica (risposta: '$RISP')"
say "elimino $VECCHIO (su USB 2 può richiedere qualche minuto)..."
rm -rf --one-file-system -- "$MNT/$VECCHIO" || die "rm fallito"
sync
[ ! -e "$MNT/$VECCHIO" ] && say "   $VECCHIO eliminato" || die "$VECCHIO ancora presente"
[ -d "$MNT/$ATTUALE" ] && say "   $ATTUALE intatto: $(du -sh "$MNT/$ATTUALE" | cut -f1)" || die "ATTENZIONE: $ATTUALE non trovato"
df -h "$MNT" | tail -1 | awk '{print "   spazio DOPO: " $3 " usato, " $4 " libero (" $5 ")"}'
ls -la "$MNT" | sed 's/^/   /'
say "=== FATTO. Il disco viene smontato e la cartella richiusa ($OLDMODE). Puoi spegnere la presa dall'app Tapo."
