#!/bin/bash
# ES: Escribe cada minuto el estado público del servidor para el portfolio (status.json): solo datos no sensibles.
# EN: Writes the server's public status for the portfolio every minute (status.json): non-sensitive data only.
# IT: Scrive ogni minuto lo stato pubblico del server per il portfolio (status.json): solo dati non sensibili.
# ----------------------------------------------------------------------
# ============================================================
# Krasty Status Generator — scrive status.json per il portfolio
# Privacy: nessun IP, porta, hostname interno o versione esposta.
# Output: /var/www/krasty-portfolio/api/status.json
# ============================================================
set -euo pipefail

OUT="/var/www/krasty-portfolio/api/status.json"
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

# ── Uptime (giorni e ore) ──
read -r UP_SEC _ < /proc/uptime
UP_SEC=${UP_SEC%.*}
UP_DAYS=$((UP_SEC / 86400))
UP_HOURS=$(((UP_SEC % 86400) / 3600))

# ── Load average 1 min ──
LOAD=$(awk '{print $1}' /proc/loadavg)

# ── Disco root (%) ──
DISK_PCT=$(df -P / | awk 'NR==2 {gsub("%","",$5); print $5}')

# ── Temperatura CPU (°C) — fallback n/a ──
CPU_TEMP="n/a"
if command -v sensors >/dev/null 2>&1; then
  T=$(sensors 2>/dev/null | grep -m1 -oE '\+[0-9]+(\.[0-9]+)?°C' | head -1 | tr -d '+°C' || true)
  [ -n "${T:-}" ] && CPU_TEMP="${T%.*}°C"
fi

# Fallback: leggi direttamente dal kernel (milligradi)
if [ "$CPU_TEMP" = "n/a" ] && [ -f /sys/class/thermal/thermal_zone0/temp ]; then
  RAW_TEMP=$(cat /sys/class/thermal/thermal_zone0/temp || true)
  if [ -n "${RAW_TEMP:-}" ] && [ "$RAW_TEMP" -gt 0 ] 2>/dev/null; then
    CPU_TEMP="$((RAW_TEMP / 1000))°C"
  fi
fi

# ── Fail2ban: totale banned su tutte le jail ──
F2B=0
if command -v fail2ban-client >/dev/null 2>&1; then
  JAILS=$(fail2ban-client status 2>/dev/null \
    | grep 'Jail list' \
    | sed 's/.*: *//' \
    | tr -d ' ' \
    | tr ',' ' ' || true)
  for j in $JAILS; do
    N=$(fail2ban-client status "$j" 2>/dev/null \
      | grep 'Currently banned' \
      | awk -F: '{gsub(/ /,"",$2); print $2}' || true)
    [ -n "$N" ] && F2B=$((F2B + N))
  done
fi

# ── Ultimo backup (marker scritto dagli script Borg) ──
LAST_BACKUP="n/a"
MARKER="/var/log/krasty-backup-last.txt"
if [ -f "$MARKER" ]; then
  LAST_BACKUP=$(head -1 "$MARKER" | tr -d '\n' | cut -c1-40)
fi

# ── Scrivi JSON (atomico via TMP + install) ──
cat > "$TMP" <<EOF
{
  "timestamp": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "uptime": {"days": $UP_DAYS, "hours": $UP_HOURS},
  "load": "$LOAD",
  "disk_used_pct": $DISK_PCT,
  "cpu_temp": "$CPU_TEMP",
  "fail2ban_banned": $F2B,
  "last_backup": "$LAST_BACKUP",
  "hardening_index": 78
}
EOF

install -m 644 "$TMP" "$OUT"
