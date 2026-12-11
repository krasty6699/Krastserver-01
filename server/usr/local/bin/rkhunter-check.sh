#!/bin/bash
# ES: Ejecuta rkhunter cada semana y envía por Telegram solo los avisos reales, o un "todo bien" como señal de vida. Nada en /tmp legible por otros.
# EN: Runs rkhunter weekly and sends only the real warnings via Telegram, or an "all clear" as a heartbeat. Nothing world-readable in /tmp.
# IT: Esegue rkhunter ogni settimana e manda su Telegram solo gli avvisi veri, oppure un "tutto ok" come segno di vita. Niente in /tmp leggibile da altri.
# ----------------------------------------------------------------------
# =====================================================================
# rkhunter-check v2 (krastserver-01, 23/11/2026) - cron: /etc/cron.d/rkhunter-check (dom 04:00)
# - nessun file in /tmp leggibile da altri: output in un temporaneo privato, poi cancellato
# - su Telegram: gli AVVISI veri (non "controlla il file"), oppure un "tutto ok" come segno di vita
# - log completo di rkhunter: /var/log/rkhunter.log (root:adm 640)
# =====================================================================
set -uo pipefail
umask 077

NOTIFY=/usr/local/bin/notify-telegram.sh
LOG=/var/log/rkhunter.log
MAXLINES=15

OUT=$(mktemp)
trap 'rm -f "$OUT"' EXIT

# --cronjob = --check --nocolors --skip-keypress ; --rwo = solo gli avvisi su stdout
nice -n 10 /usr/bin/rkhunter --cronjob --report-warnings-only > "$OUT" 2>&1
RC=$?

val() { grep -m1 -E "$1" "$LOG" | awk -F: '{gsub(/ /,"",$NF); print $NF}'; }
FILES=$(val "Files checked:"); SUSP=$(val "Suspect files:")
RKS=$(val "Rootkits checked"); POSS=$(val "Possible rootkits:")
STATS="📁 archivos: ${FILES:-?} (sospechosos ${SUSP:-?})  🦠 rootkits: ${RKS:-?} (posibles ${POSS:-?})"
NW=$(grep -c "Warning:" "$OUT" || true)

esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

if [ "$RC" -eq 0 ] && [ ! -s "$OUT" ]; then
  "$NOTIFY" "🔍 <b>rkhunter</b> $(date '+%d/%m %H:%M'): ✅ ningún aviso
$STATS" >/dev/null || true
else
  "$NOTIFY" "⚠️ <b>rkhunter</b> $(date '+%d/%m %H:%M'): <b>$NW avisos</b> (rc=$RC)
$STATS
<code>$(grep -v '^[[:space:]]*$' "$OUT" | head -n $MAXLINES | cut -c1-160 | esc)</code>
Detalles: $LOG" >/dev/null || true
fi
exit 0
