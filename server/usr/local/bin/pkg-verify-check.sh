#!/bin/bash
# ES: Comprueba que los archivos instalados por los paquetes sean idénticos a los del paquete (dpkg --verify), sin instalar nada más.
# ES: Resumen semanal por Telegram: "ninguna diferencia" como señal de vida, o la lista de archivos alterados.
# EN: Checks that the files installed by packages are identical to the packaged ones (dpkg --verify), without installing anything else.
# EN: Weekly Telegram summary: "no differences" as a heartbeat, or the list of altered files.
# IT: Verifica che i file installati dai pacchetti siano identici a quelli del pacchetto (dpkg --verify), senza installare altro.
# IT: Riassunto settimanale su Telegram: "nessuna differenza" come segno di vita, oppure l'elenco dei file alterati.
# ----------------------------------------------------------------------
# =====================================================================
# pkg-verify-check (krastserver-01, 24/11/2026) - cron: /etc/cron.d/pkg-verify-check (mercoledi' 04:30)
# Verifica che i file installati dai pacchetti siano identici a quelli del pacchetto
# (dpkg --verify: stessa funzione di debsums, senza installare nulla).
# - i file di configurazione (marcati 'c') sono esclusi: si modificano apposta
# - su Telegram: "nessuna differenza" come segno di vita, oppure i file alterati/mancanti
# =====================================================================
set -uo pipefail
umask 077
NOTIFY=/usr/local/bin/notify-telegram.sh
MAXLINES=15
OUT=$(mktemp); trap 'rm -f "$OUT"' EXIT

T0=$(date +%s)
nice -n 10 ionice -c3 dpkg --verify > "$OUT" 2>&1
DUR=$(( $(date +%s) - T0 ))
NPKG=$(dpkg-query -f '${db:Status-Abbrev}\n' -W | grep -c '^ii')

# File di DATI che il programma stesso riscrive (non programmi): percorsi esatti, uno per riga
# (regex sul percorso; [.] = punto letterale, funziona anche dentro awk -v)
IGNORE='^/var/lib/rkhunter/db/mirrors[.]dat$'   # aggiornato da rkhunter (UPDATE_MIRRORS=1)

# Formato dpkg --verify: "??5??????   /percorso" (file) oppure "??5?????? c /percorso" (conffile)
# 1) via i conffile  2) via le righe vuote  3) via i percorsi in IGNORE (confronto solo sull'ultimo campo)
BAD=$(grep -vE '^[^ ]+ +c ' "$OUT" | grep -vE '^\s*$' | awk -v re="$IGNORE" '$NF !~ re' || true)
N=$(printf '%s' "$BAD" | grep -c . || true)
esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

if [ "$N" -eq 0 ]; then
  "$NOTIFY" "📦 <b>Integridad de los paquetes</b> $(date '+%d/%m %H:%M'): ✅ ninguna diferencia
$NPKG paquetes verificados en ${DUR} s (archivos de configuración excluidos)" >/dev/null || true
else
  "$NOTIFY" "⚠️ <b>Integridad de los paquetes</b> $(date '+%d/%m %H:%M'): <b>$N archivos distintos del paquete</b>
<code>$(printf '%s\n' "$BAD" | head -n $MAXLINES | cut -c1-120 | esc)</code>
Comprobar con: dpkg -S &lt;archivo&gt; y dpkg --verify &lt;paquete&gt;" >/dev/null || true
fi
echo "$(date '+%F %T') pacchetti=$NPKG differenze=$N durata=${DUR}s"
[ "$N" -gt 0 ] && printf '%s\n' "$BAD" | head -n $MAXLINES
exit 0
