#!/bin/bash
# =====================================================================
# check-krasdebi.sh (27/11/2026) — controllo di KrasDebi, SOLA LETTURA tranne:
#   - installa il pacchetto Debian "lynis" se manca (apt, repository ufficiale Debian)
#   - Lynis scrive i suoi report in /var/log/lynis*.{log,dat} (normale)
# Parte 1: i log "[UFW ...]" che si vedono allo spegnimento: quanti, quando, cosa sono.
# Parte 2: audit Lynis (punteggio, warning, suggerimenti) + copia del report per Claude.
# Uso (in un terminale di KrasDebi, NON da Claude: serve sudo con password):
#   sudo bash ~/Krastserver-01-Docs/scripts/krasdebi/check-krasdebi.sh 2>&1 | tee ~/Krastserver-01-Docs/krasdebi/check.log
# =====================================================================
set -uo pipefail
OUT=/home/krasty/lynis-krasdebi          # fuori dal repo git (il report descrive la macchina)
say(){ echo "[$(date +%H:%M:%S)] $*"; }
[ "$(id -u)" -eq 0 ] || { echo "serve sudo"; exit 1; }
[ "$(hostname)" = KrasDebi ] || [ "$(hostname -s)" = krasdebi ] || say "nota: hostname $(hostname)"

say "=== PARTE 1: log di UFW ==="
say "boot disponibili:"; journalctl --list-boots --no-pager | tail -6
# riassunto di una serie di righe UFW: azione, interfaccia, destinazione, protocollo, porta
riassumi(){
  awk '{ a=""; for (i=1;i<=NF;i++) { if ($i ~ /^\[UFW/) a=$i" "$(i+1);
         if ($i ~ /^(IN|DST|PROTO|DPT)=/) a=a" "$i } print a }' \
  | sort | uniq -c | sort -rn | head -15 | sed 's/^/     /'
}
for b in -4 -3 -2 -1 0; do
  R=$(journalctl -k -b "$b" --no-pager -o short-unix 2>/dev/null | grep '\[UFW ' || true)
  [ -n "$R" ] || { say "boot $b: nessuna riga UFW"; continue; }
  tot=$(wc -l <<<"$R")
  fine=$(journalctl -b "$b" -n 1 --no-pager -o short-unix 2>/dev/null | awk 'NR==1{print int($1)}')
  if [ -n "$fine" ] && [ "$fine" -gt 0 ]; then
    ult=$(awk -v f="$fine" 'int($1) >= f-180' <<<"$R")
    nult=$(grep -c . <<<"$ult" || true)
  else ult=""; nult=0; fi
  say "boot $b: $tot righe UFW in tutto, $nult negli ultimi 3 minuti prima dello spegnimento"
  echo "   tutto il boot (prime 15 combinazioni):"; riassumi <<<"$R"
  if [ "$nult" -gt 0 ]; then echo "   ultimi 3 minuti:"; riassumi <<<"$ult"; fi
done
say "esempio di 3 righe complete (ultimo boot con righe UFW):"
journalctl -k -b -1 --no-pager -o short-iso 2>/dev/null | grep '\[UFW ' | tail -3 | sed 's/^/   /'
say "UFW: $(ufw status verbose 2>&1 | grep -E '^(Status|Logging|Default)' | tr '\n' ' ')"
say "printk (console): $(cat /proc/sys/kernel/printk)"

say "=== PARTE 2: Lynis ==="
if ! command -v lynis >/dev/null; then
  say "installo lynis (pacchetto Debian):"
  apt-get install -y lynis </dev/null || { say "installazione fallita"; exit 1; }
fi
say "versione: $(lynis --version 2>&1 | head -1)  — audit in corso (qualche minuto)..."
lynis audit system --quiet --no-colors >/dev/null 2>&1
R=/var/log/lynis-report.dat
[ -r "$R" ] || { say "report mancante"; exit 1; }
say "Hardening index: $(grep -m1 '^hardening_index=' $R | cut -d= -f2)   test eseguiti: $(grep -m1 '^lynis_tests_done=' $R | cut -d= -f2)"
echo "-- WARNING:"; grep '^warning\[\]=' $R | cut -d= -f2- | sed 's/^/   /'
echo "-- SUGGERIMENTI:"; grep '^suggestion\[\]=' $R | cut -d= -f2- | sed 's/^/   /'
install -d -m 700 -o krasty -g krasty "$OUT"
install -m 600 -o krasty -g krasty "$R" "$OUT/lynis-report.dat"
install -m 600 -o krasty -g krasty /var/log/lynis.log "$OUT/lynis.log"
say "copie per Claude in $OUT (600, krasty)"
say "=== FINE ==="
