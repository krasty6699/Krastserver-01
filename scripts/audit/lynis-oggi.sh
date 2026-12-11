#!/bin/bash
# =====================================================================
# lynis-oggi.sh (27/11/2026) — audit Lynis del server DOPO i lavori del 27/11
# (WoL, radio spente, avvisi). Sola lettura: Lynis scrive solo i suoi report in /var/log.
# Copia report e log in ~krasty/punto1/lynis/ (leggibili da krasty e krasty-ro) per l'analisi.
# Uso (sudo -i):
#   bash ~krasty/punto1/lynis/lynis-oggi.sh 2>&1 | tee ~krasty/punto1/lynis/lynis-oggi.log
# =====================================================================
set -uo pipefail
W=/home/krasty/punto1/lynis
say(){ echo "[$(date +%H:%M:%S)] $*"; }
[ "$(id -u)" -eq 0 ] || { echo "serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ] || { echo "usa sudo -i (regola K)"; exit 1; }
[ "$(hostname)" = krastserver-01 ] || { echo "va lanciato su krastserver-01"; exit 1; }
R=/var/log/lynis-report.dat
PRIMA=$(grep -m1 '^hardening_index=' $R 2>/dev/null | cut -d= -f2)
say "punteggio dell'ultimo audit notturno: ${PRIMA:-?} ($(grep -m1 '^report_datetime_start=' $R 2>/dev/null | cut -d= -f2))"
say "versione: $(lynis --version 2>&1 | head -1)  — audit in corso (qualche minuto)..."
lynis audit system --quiet --no-colors >/dev/null 2>&1
say "Hardening index: $(grep -m1 '^hardening_index=' $R | cut -d= -f2)   test eseguiti: $(grep -m1 '^lynis_tests_done=' $R | cut -d= -f2)"
echo "-- WARNING:"; grep '^warning\[\]=' $R | cut -d= -f2- | sed 's/^/   /'
echo "-- SUGGERIMENTI:"; grep '^suggestion\[\]=' $R | cut -d= -f2- | sed 's/^/   /'
echo "-- TEST SALTATI DA custom.prf:"; grep -E '^skip-test' /etc/lynis/custom.prf 2>/dev/null | sed 's/^/   /'
install -m 640 -o root -g krasty "$R" "$W/lynis-report.dat"
install -m 640 -o root -g krasty /var/log/lynis.log "$W/lynis.log"
say "copie in $W (640 root:krasty)"
say "=== FINE ==="
