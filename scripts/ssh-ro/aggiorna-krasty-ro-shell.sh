#!/bin/bash
# ES: Actualiza el filtro de solo lectura solo si la versión instalada y la nueva tienen el sha256 esperado; repite las pruebas positivas y negativas.
# EN: Updates the read-only filter only if both the installed and the new version have the expected sha256; reruns positive and negative tests.
# IT: Aggiorna il filtro di sola lettura solo se la versione installata e quella nuova hanno lo sha256 atteso; ripete i test positivi e negativi.
# ----------------------------------------------------------------------
# aggiorna-krasty-ro-shell.sh — v1.3 del forced command (24/11/2026): verbi grep-log e journal-range,
# log anche .gz, output troncato tenendo le righe PIÙ RECENTI
set -euo pipefail
SRC=/home/krasty/punto1/ssh-ro/krasty-ro-shell
DST=/usr/local/sbin/krasty-ro-shell
OLD_SHA=05771ffd533734878732dc95835f310748d17ab1bf4670a7bdbeddc1141dccb8
NEW_SHA=55c41b46126df859588e71371c710457608932b540775ded7e874e4f5f2cdc37
TS=$(date +%Y%m%d-%H%M%S); BAK=/root/krasty-ro-shell.bak-$TS
die(){ echo "ERRORE: $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] && [ "$(hostname)" = krastserver-01 ] || die "serve root su krastserver-01"
[ "$(sha256sum $DST | cut -d' ' -f1)" = "$OLD_SHA" ] || die "la versione installata non è quella attesa"
[ "$(sha256sum $SRC | cut -d' ' -f1)" = "$NEW_SHA" ] || die "la nuova versione non è quella attesa"
bash -n "$SRC" || die "sintassi"
cp -p "$DST" "$BAK"; echo "backup: $BAK  (rollback: install -m 755 $BAK $DST)"
install -o root -g root -m 755 "$SRC" "$DST"
T(){ local rc=0; sudo -u krasty-ro env SSH_ORIGINAL_COMMAND="$1" SSH_CLIENT="test 0 0" "$DST" >/dev/null 2>&1 || rc=$?; echo "$rc"; }
for c in help stato "journal ssh 2" "journal-range all 00:00 00:05" "grep-log /var/log/apache2/error.log AH0 3" "log /var/log/apache2/error.log.2.gz 2"; do r=$(T "$c"); echo "atteso 0, ottenuto $r: $c"; [ "$r" = 0 ] || { install -m 755 "$BAK" "$DST"; die "test fallito: ripristinata la versione precedente"; }; done
for c in "id" "cat /etc/shadow" "stato; id" "grep-log /etc/shadow root" "journal-range all yesterday now" "grep-log /home/krasty/.bashrc PS1"; do r=$(T "$c"); echo "atteso 126, ottenuto $r: $c"; [ "$r" = 126 ] || { install -m 755 "$BAK" "$DST"; die "test negativo NON bloccato: ripristinata la versione precedente"; }; done
sudo -u krasty-ro env SSH_ORIGINAL_COMMAND=stato SSH_CLIENT="test 0 0" "$DST" 2>&1 | tail -6
echo "FATTO: $(sha256sum $DST)"
