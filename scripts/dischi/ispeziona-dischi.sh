#!/bin/bash
# ES: Inspección de SOLO LECTURA de los discos de copia (ro,noload: ni siquiera se reaplica el journal): espacio, carpetas y repositorios Borg.
# EN: READ-ONLY inspection of the backup disks (ro,noload: not even a journal replay): space, folders and Borg repositories.
# IT: Ispezione in SOLA LETTURA dei dischi di backup (ro,noload: nemmeno il replay del journal): spazio, cartelle e repository Borg.
# ----------------------------------------------------------------------
# =====================================================================
# ispeziona-dischi.sh (25/11/2026) — SOLA LETTURA dei 2 dischi di backup
# Monta in sola lettura (ro,noload: nemmeno il replay del journal), mostra spazio, cartelle
# di primo livello e ogni repository Borg (archivi, primo/ultimo, dimensione), poi smonta.
# NON cancella e NON scrive niente sui dischi.
# Uso (sudo -i):  bash ~krasty/punto1/dischi/ispeziona-dischi.sh 2>&1 | tee ~krasty/punto1/dischi/ispezione.log
# =====================================================================
set -uo pipefail
set +H
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$HOME" = /root ] || die "usa 'sudo -i' (regola K)"
[ "$(hostname)" = krastserver-01 ] || die "va lanciato su krastserver-01"

# Mai insieme a un backup: stesso lock degli script di backup
exec 9>>/run/krasty-backup.lock
flock -n 9 || die "un backup sta usando i dischi: riprova più tardi"
pgrep -x borg >/dev/null && die "borg in esecuzione"

set -a; source /root/.backup-secrets; set +a   # serve solo BORG_PASSPHRASE (mai stampata)
MNT=/run/ispezione-dischi
declare -A DISCHI=( [completo]=DISK_UUID_FULL [critico]=DISK_UUID_CRITICAL )
cleanup(){ for n in completo critico; do mountpoint -q "$MNT/$n" && umount "$MNT/$n"; done; rmdir "$MNT"/* "$MNT" 2>/dev/null; }
trap cleanup EXIT

for nome in completo critico; do
  uuid=${DISCHI[$nome]}; dev=/dev/disk/by-uuid/$uuid; m=$MNT/$nome
  echo; say "################ DISCO $nome ($uuid)"
  [ -b "$dev" ] || { say "   device assente: salto"; continue; }
  if findmnt -rn -S UUID="$uuid" >/dev/null; then say "   ATTENZIONE: già montato altrove, salto"; continue; fi
  mkdir -p "$m"
  mount -o ro,noload "$dev" "$m" || { say "   mount in sola lettura fallito"; continue; }
  findmnt -rn -o TARGET,OPTIONS "$m" | sed 's/^/   montato: /'
  df -h "$m" | tail -1 | awk '{print "   spazio: " $2 " totale, " $3 " usato, " $4 " libero (" $5 ")"}'
  say "   cartelle e file di primo livello (dimensione, ultima modifica):"
  ( cd "$m" && for e in * .[!.]*; do [ -e "$e" ] || continue; printf '      %8s  %s  %s\n' "$(du -sh -- "$e" 2>/dev/null | cut -f1)" "$(date -r "$e" '+%Y-%m-%d %H:%M')" "$e"; done )
  say "   repository Borg trovati (fino a 3 livelli di profondità):"
  find "$m" -maxdepth 3 -name config -type f 2>/dev/null | while read -r cfg; do
    r=$(dirname "$cfg")
    grep -q '^\[repository\]' "$cfg" 2>/dev/null || continue
    echo "      ---- ${r#$m}"
    echo "      dimensione su disco: $(du -sh "$r" 2>/dev/null | cut -f1)"
    n=$(borg list --bypass-lock --short "$r" 2>/dev/null | wc -l)
    if [ "$n" -gt 0 ]; then
      echo "      archivi: $n   primo: $(borg list --bypass-lock --short "$r" 2>/dev/null | head -1)   ultimo: $(borg list --bypass-lock --short "$r" 2>/dev/null | tail -1)"
      echo "      prefissi degli archivi: $(borg list --bypass-lock --short "$r" 2>/dev/null | sed -E 's/-?[0-9]{4}-[0-9]{2}-[0-9]{2}.*//' | sort | uniq -c | tr '\n' ' ')"
    else
      echo "      (impossibile leggere gli archivi: passphrase diversa o repository danneggiato)"
    fi
  done
  umount "$m" && say "   smontato"
done
echo; say "=== FATTO: nessuna scrittura sui dischi. Puoi spegnere la presa dall'app Tapo quando vuoi."
